# -*- coding: utf-8 -*-
"""El DJ del reproductor: transiciones finas entre canciones y «DJ en vivo» sobre la cola.

Lo hace con los dos motores de audio de siempre (`Reproductor.audio`): la que suena (A)
y la otra (B). La lógica de números está en `transicion_dj.py`; aquí va el tiempo real:

1. **Plan**: cuando se conoce el pulso de las dos (análisis v3) se decide dónde sale A,
   dónde entra B, a qué tempo y con qué estilo (el paso del Mezclador si lo hay; si no,
   según lo que encajan). Si la cola cambia (saltar, reordenar, añadir, quitar), el plan
   se rehace al momento.
2. **Preparar**: unos segundos antes, B se abre EN PAUSA en el otro motor, en el punto
   justo y con su bloque de filtros ya programado; A recibe sus ganancias por
   `af-command` (son expresiones sobre su propio tiempo: hasta que llega la mezcla valen 1).
3. **Entrar**: un compás antes de oírse, B arranca en silencio y se engancha a A: cada
   20 ms se compara dónde va con dónde debería ir según las rejillas y se corrige con la
   velocidad (o saltando, si está lejos y aún no se oye).
4. **Mezclar**: las ganancias (fader, graves, eco) las aplica el filtro con el audio
   (exactas al compás); el temporizador solo mueve los barridos de filtro.
5. **Volver**: A se calla y se detiene; B vuelve a su tempo en 16 compases.

Si algo no está a tiempo (sin análisis, la siguiente sin abrir), se cae con elegancia al
fundido de siempre (`Reproductor._empezar_fundido`)."""

import math
import threading
import time

from PySide6.QtCore import QObject, Qt, QTimer, Signal

from . import mezcla_dj
from . import transicion_dj as T
from .hilos import en_segundo_plano

TIC_MS = 20                 # el enganche y los barridos: 50 veces por segundo
SEG_LATENCIA_SALTO = 0.06   # lo que tarda en sonar B tras un salto (se apunta un poco por delante)
SEG_ADELANTO_FILTRO = 0.15  # el filtro procesa el audio que sonará dentro de ~0,15 s
SEG_REPLANIFICAR = 0.5      # como mucho, un intento de plan cada medio segundo
ANALIZAR_POR_DELANTE = 3    # el DJ en vivo analiza las 3 siguientes
MAX_ORDENAR = 30            # «Ordenar la cola como DJ» mira hasta 30 canciones
SEG_REINTENTO = 120.0       # una canción que no se pudo escuchar se vuelve a intentar a los 2 minutos


class DjFino(QObject):
    """Las transiciones finas de un `Reproductor` (se crea con él: `r.dj`)."""

    cambio = Signal()               # el DJ en vivo se encendió/apagó o cambió lo que prepara
    aviso = Signal(str)

    def __init__(self, reproductor):
        super().__init__(reproductor)
        self.r = reproductor
        self.plan = None
        self.plan_para = None       # (gen, id de la siguiente) del plan
        self.fase = None            # None | preparando | mezclando | volviendo
        self.sale = self.entra = None
        self.pista_b = None
        self.pista_a = None         # la que sale (para rehacer su cadena si hace falta en plena mezcla)
        self.fallo_gen = -1         # en esta canción no se pudo: manda el fundido de siempre
        self.enganche = T.Enganche()
        self._ultimo_intento = 0.0
        self._barridos = {}         # (id motor, objetivo, comando) -> último valor mandado
        self._analizando = set()
        self._fallidas = {}         # clave -> cuándo falló su análisis (no se insiste hasta SEG_REINTENTO)
        self._ordenando = None
        self._orden_previo = None   # (lo que había antes de «Ordenar como DJ», lo que quedó) para deshacer
        self.ultimo_orden = None    # el resumen del último orden (set_dj.resumen_orden)
        self.plantilla_siguiente = None  # {"clave", "para": la siguiente} plantilla para el próximo cambio
        self._precargada = None     # la siguiente para la que ya se pidió la precarga
        self._eq_b = None           # el ecualizador de un cambio grabado para la que entra
        self._medidas = []          # (posA, error) del enganche (diagnóstico y pruebas)
        self._muestreo = _Muestreo()
        self._vuelta = None         # (motor, plan, pista) mientras la que entró vuelve a su tempo
        self._tic = QTimer(self)
        self._tic.setTimerType(Qt.PreciseTimer)
        self._tic.setInterval(TIC_MS)
        self._tic.timeout.connect(self._paso)
        self._arranque = QTimer(self)
        self._arranque.setSingleShot(True)
        self._arranque.setTimerType(Qt.PreciseTimer)
        self._arranque.timeout.connect(self._arrancar_si_toca)
        try:
            reproductor.cola_cambio.connect(self._al_cambiar_cola)
            reproductor.pista_cambio.connect(lambda _p: self._al_cambiar_cola())
        except (AttributeError, RuntimeError):
            pass

    # ================================================================ cuándo aplica
    @property
    def en_vivo(self):
        try:
            return bool(self.r.ajustes["dj_en_vivo"])
        except (KeyError, TypeError):
            return False

    def fijar_en_vivo(self, si):
        """Enciende/apaga el DJ en vivo (lo llama la interfaz)."""
        si = bool(si)
        if si == self.en_vivo:
            return
        self.r.ajustes["dj_en_vivo"] = si
        try:
            self.r.ajustes.guardar()
        except Exception:  # noqa: BLE001
            pass
        if not si and self.fase == "preparando":
            self._soltar_b()
        self.plan = self.plan_para = None
        self.fallo_gen = -1
        # el bloque de filtros entra (o sale) ya en lo que suena: es lo que el usuario acaba de pedir
        if self.fase is None and self.r.actual is not None and self.r.modo == "audio":
            m = self.r.motor_actual()
            if m is not None:
                self.r._poner_af(m, self.r.cadena_para(self.r.actual))
        self.cambio.emit()
        if si:
            self._al_cambiar_cola()
            self.aviso.emit("DJ en vivo: cada canción entra en la siguiente como en una sesión")
        else:
            self.aviso.emit("DJ en vivo apagado")

    def _paso_de(self, pista):
        clave = mezcla_dj._clave_de(pista or {})
        return self.r.plan_mezcla.get(clave) if clave else None

    def mezcla_activa(self, pista=None):
        """¿Esta canción se mezcla con la siguiente? (paso del set, Mezcla DJ o DJ en vivo)."""
        pista = pista if pista is not None else self.r.actual
        if self.r.modo != "audio" or pista is None:
            return False
        if self.r._prueba and self.r._prueba.get("tramo"):
            return False
        return bool(self._paso_de(pista) or self.r.ajustes["mezcla_dj"] or self.en_vivo)

    def bloque_para(self, pista):
        """La entrada `@dj` (neutra) de la cadena de esta canción, o "" si no hace falta."""
        if pista is None or self.r.modo != "audio":
            return ""
        an = self.r._analisis_de(pista)
        if self.en_vivo or (self.mezcla_activa(pista) and T.analisis_util(an)):
            return T.bloque_dj(bpm=(an or {}).get("bpm"))
        return ""

    def con_bloque(self, pista, cadena):
        return T.con_bloque(cadena, self.bloque_para(pista), _limitador())

    # ================================================================ el plan
    def _picos(self, pista):
        """Pico (dBFS) con el que llega esa canción al fader del DJ: el medido más su ganancia (el
        limitador va detrás del fader, así que no cuenta). Sin medir: el techo del limitador si la
        cadena lo lleva (lo típico), o None."""
        from . import sonoridad
        try:
            medida = self.r.medida_de(pista)
            if medida and medida[1] is not None:
                return float(medida[1]) + float(self.r.ganancia_actual(pista))
        except Exception:  # noqa: BLE001
            pass
        try:
            if "alimiter" in (self.r.cadena_filtros(pista) or ""):
                return sonoridad.TECHO_DBTP
        except Exception:  # noqa: BLE001
            pass
        return None

    def _planificar(self, a, b, posA):
        r = self.r
        an_a, an_b = r._analisis_de(a), r._analisis_de(b)
        if not (T.analisis_util(an_a) and T.analisis_util(an_b)):
            return None
        paso = self._paso_de(a)
        paso_n = mezcla_dj.normalizar_paso(paso, r._duracion) if paso else None
        automatico = None
        self._eq_b = None
        pl = self.plantilla_siguiente
        if pl and pl.get("para") is b and not paso_n:
            # la plantilla elegida para este cambio («Subida de fiesta», «Corte seco»…) manda
            from . import set_dj
            paso_n = set_dj.paso_de_plantilla(pl["clave"], an_a, r._duracion)
        elif not paso_n and self.en_vivo:
            # un cambio que afinaste a mano en el Mezclador para una pareja parecida: se repite
            from . import set_dj
            g = set_dj.buscar_grabada(self._grabadas(), an_a, an_b)
            if g:
                paso_n = mezcla_dj.normalizar_paso(g["paso"], r._duracion)
                paso_n["grabada"] = g.get("nombre") or "tu cambio guardado"
                self._eq_b = g.get("eq")
        if not paso_n and r.ajustes["mezcla_dj"] and not self.en_vivo:
            # «Mezcla DJ» de Ajustes: sus segundos y su cambio de graves, a tempo si encaja
            base = mezcla_dj.normalizar_paso(mezcla_dj.paso_por_defecto(
                mezcla_dj.limitar_segundos(r.ajustes["mezcla_dj_seg"]), r.ajustes["mezcla_dj_graves"]),
                r._duracion)
            paso_n = dict(base, tempo=True)
        fin = r._fin_musica() if r.ajustes["transicion_dj"] else None
        if fin is None or fin <= 0 or fin >= (r._duracion or 0) - 0.01:
            fin = float(an_a.get("fin_musica") or r._duracion or 0) or None
        marca_b = r._marcas_de(b).get("entrada")
        entrada_b = float(marca_b) if marca_b is not None else None
        if paso_n and entrada_b is None and r.ajustes["transicion_dj"]:
            ini = r._inicio_dj(b)
            entrada_b = ini if ini > 0.05 else None
        margen = T.margen_de_picos(self._picos(a), self._picos(b))
        plan = T.planificar(an_a, an_b, paso=paso_n, fin_a=fin, entrada_b=entrada_b,
                            desde=posA + 1.5, margen=margen, automatico=automatico)
        if plan is not None:
            plan.grabada = (paso_n or {}).get("grabada", "")
        return plan

    def _grabadas(self):
        """Los cambios grabados (se leen una vez y se refrescan al guardar uno: `olvidar_grabadas`)."""
        if getattr(self, "_cache_grabadas", None) is None:
            from . import set_dj
            try:
                self._cache_grabadas = set_dj.leer_grabadas(self.r.coleccion)
            except Exception:  # noqa: BLE001 - sin colección (pruebas)
                self._cache_grabadas = []
        return self._cache_grabadas

    def olvidar_grabadas(self):
        self._cache_grabadas = None
        if self.fase is None:
            self.plan = self.plan_para = None

    def fijar_plantilla(self, clave):
        """La plantilla para el próximo cambio (None la quita). Solo vale para la siguiente que hay ahora."""
        from . import set_dj
        sig = self.r._mirar_siguiente()
        if clave is None or sig is None:
            self.plantilla_siguiente = None
        else:
            if set_dj.plantilla(clave) is None:
                raise ValueError(clave)
            self.plantilla_siguiente = {"clave": clave, "para": sig}
            if self.fase == "preparando":
                self._soltar_b()
        if self.fase is None:
            self.plan = self.plan_para = None
        self.cambio.emit()
        if clave and sig is not None:
            nombre = set_dj.plantilla(clave)[1]
            self.aviso.emit(f"El próximo cambio será «{nombre}»"
                            + ("" if self.mezcla_activa() else ". Enciende «DJ en vivo» para que se oiga."))

    def vigilar(self, m):
        """Lo llama el reproductor con cada posición de la que suena. True si esta unión la
        lleva el DJ (el fundido de siempre no debe dispararse)."""
        r = self.r
        if self.fase in ("mezclando",):
            return True
        if (r.modo != "audio" or r.estado != "sonando" or r.repetir == "una" or len(r.audio) < 2
                or not self.mezcla_activa() or self.fallo_gen == r._gen or r._apagar_al_final):
            if self.fase == "preparando":
                self._soltar_b()
            return False
        sig = r._mirar_siguiente()
        if sig is None or sig is r.actual:
            if self.fase == "preparando":
                self._soltar_b()
            return False
        posA = _pos(m)
        if self.fase == "preparando" and (self.pista_b is not sig or self.plan_para[0] != r._gen):
            self._soltar_b()          # la cola cambió: se rehace con la nueva siguiente
        if self.plan is None or self.plan_para != (r._gen, id(sig)):
            ahora = time.monotonic()
            if ahora - self._ultimo_intento < SEG_REPLANIFICAR and self.plan_para == (r._gen, id(sig)):
                return False
            self._ultimo_intento = ahora
            self.plan = self._planificar(r.actual, sig, posA)
            self.plan_para = (r._gen, id(sig))
            if self.plan is None:
                return False
            self.cambio.emit()                  # ya se sabe cómo y cuándo entrará la siguiente
        p = self.plan
        if self.fase == "volviendo":
            self._acortar_vuelta(posA, p.tA_preparar - 0.5)   # acabar de volver antes de la próxima
        if posA >= p.tA0 - 0.05 and self.fase in (None, "volviendo"):
            # llegó la hora y no se preparó (la siguiente no estaba lista): fundido de siempre
            self.fallo_gen = r._gen
            self.plan = None
            return False
        if self.fase in (None, "volviendo") and posA >= p.tA_preparar - 20.0:
            self._asegurar_precarga(sig)        # que su audio esté listo cuando toque prepararla
        if self.fase in (None, "volviendo") and posA >= p.tA_preparar:
            if self.fase == "volviendo":
                self._cerrar_vuelta()           # la siguiente mezcla manda: se acaba de volver ya
            self._preparar(sig)
        if self.fase == "preparando":
            falta = (p.tA_lead - posA) / max(0.05, self._vel(self.sale))
            if falta <= 0.02:
                self._arrancar_si_toca()
            elif falta < 0.6 and not self._arranque.isActive():
                self._arranque.start(max(0, int(falta * 1000) - 5))
        return True

    # ================================================================ preparar y arrancar
    def _vel(self, m):
        try:
            return float(getattr(m, "_vel", None) or self.r.velocidad or 1.0)
        except (TypeError, ValueError):
            return 1.0

    def _asegurar_precarga(self, sig):
        """Antes la precarga solo se pedía 4 s después de empezar cada canción: si la cola cambiaba
        luego (reordenar, «a continuación», una ficha), la nueva siguiente no estaba lista a tiempo y el
        cambio caía al fundido de siempre. Ahora se pide (una vez) para la siguiente que haya."""
        if sig is None or self._precargada is sig:
            return
        if self.r._fuente_lista(sig) is not None:
            self._precargada = sig
            return
        self._precargada = sig
        try:
            self.r._precargar()
        except Exception:  # noqa: BLE001 - sin red: el cambio cae al fundido, como antes
            pass

    def _preparar(self, sig):
        r = self.r
        fuente = r._fuente_lista(sig)
        if fuente is None:
            return                              # se vuelve a intentar con la siguiente posición
        p = self.plan
        A = r.audio[r.activo]
        B = r.audio[1 - r.activo]
        self.sale, self.entra, self.pista_b = A, B, sig
        self.pista_a = r.actual
        self.fuente_b = fuente
        # A: sus ganancias (valen 1 hasta la mezcla). Si su cadena no lleva el bloque, se pone.
        ex_a = p.expresiones("a")
        # (el eco largo necesita su propio bloque: los ecos que caen despacio no se cambian con órdenes)
        if "@" + T.ETIQUETA + ":" in (r._af.get(id(A)) or "") and not getattr(p, "eco_largo", False):
            for o in T.ordenes_expresiones(ex_a):
                A.comando_filtro(T.ETIQUETA, *o)
        else:
            r._poner_af(A, self._cadena(r.actual, ex_a, p.rA.an, eco_largo=getattr(p, "eco_largo", False)))
        self._expr = {id(A): ex_a, id(B): p.expresiones("b")}
        # B: en pausa, en su punto, con su bloque ya programado
        B.detener()
        r._af.pop(id(B), None)
        r._poner_af(B, self._cadena(sig, self._expr[id(B)], p.rB.an, estirar=p.estira, eq=self._eq_b))
        B.fijar_volumen(r._vol())
        B.fijar_velocidad(p.velocidad_b(p.tA_lead, self._vel(A)))
        B.cargar(fuente, inicio=p.tB_lead, pausado=True)
        if 0.0 < p.tB_lead <= 1.0:
            B.buscar(p.tB_lead)                 # (mpv solo abre en un segundo si pasa de 1)
        self._barridos.clear()
        self.fase = "preparando"
        self.cambio.emit()

    def _cadena(self, pista, expr, an, estirar=False, eq=None, eco_largo=False):
        """La cadena de esa canción con el bloque DJ y estas ganancias ya escritas (y, si va a sonar
        a otro tempo, con el estirador que respeta los golpes). `eq`: el de un cambio grabado (si no, el
        de las marcas de la canción)."""
        eq = eq if eq else self.r._marcas_de(pista).get("eq")
        base = self.r.cadena_filtros(pista, extra=mezcla_dj.filtros_eq(eq))
        cadena = T.con_bloque(base, T.bloque_dj(expr, bpm=(an or {}).get("bpm"), eco_largo=eco_largo),
                              _limitador())
        return T.con_estirador(cadena) if estirar else cadena

    def _soltar_b(self):
        """Deshace lo preparado (la siguiente cambió o se canceló)."""
        self._arranque.stop()
        if self.fase == "preparando":
            if self.entra is not None and self.entra is not self.r.motor_actual():
                self.entra.detener()
            if self.sale is not None:
                for o in T.ordenes_expresiones(T.NEUTRAS):
                    self.sale.comando_filtro(T.ETIQUETA, *o)
        self.fase = None
        self.plan = self.plan_para = None
        self.sale = self.entra = self.pista_b = None
        self.cambio.emit()

    def _arrancar_si_toca(self):
        if self.fase != "preparando":
            return
        r = self.r
        sig = r._mirar_siguiente()
        if sig is not self.pista_b:
            self._soltar_b()
            return
        A, B, p = self.sale, self.entra, self.plan
        objetivo = r._avanzar()
        if objetivo is not sig:          # (no debería pasar: se miró justo antes)
            self._soltar_b()
            return
        r._gen += 1
        r.activo = 1 - r.activo
        if self.plantilla_siguiente and self.plantilla_siguiente.get("para") is sig:
            self.plantilla_siguiente = None     # la plantilla era para este cambio: ya se usó
        r._fundido = {"fino": True, "saliente": A, "entrante": B, "inicio": time.time(),
                      "dur": max(0.5, (p.tA1 - p.tA0) / self._vel(A)), "tipo": p.tipo, "curva": p.curva,
                      "graves": p.tipo == "graves", "ratio": p.f, "estado_filtros": None,
                      "base_sal": r._af.get(id(A)), "base_ent": r._af.get(id(B)), "plan": p}
        B.fijar_volumen(r._vol())
        B.pausar(False)
        self._muestreo.empezar(A, B)
        self.enganche = T.Enganche()
        self.enganche.reiniciar(time.monotonic())
        self._medidas = []
        self.fase = "mezclando"
        r._fuente = self.fuente_b
        r.actual = objetivo
        r._escucha_registrada = False
        r._segmentos = []
        r._duracion = float(objetivo.get("duracion") or 0) or float(p.rB.duracion)
        r._posicion = p.tB_lead
        r.pista_cambio.emit(objetivo)
        r.duracion_cambio.emit(r._duracion)
        info = dict(self.fuente_b.get("info") or {})
        info["local"] = bool(self.fuente_b.get("local"))
        r.calidad_cambio.emit(info)
        r.cola_cambio.emit()
        r._fijar_estado("sonando")
        r._preparar_extras(r._gen)
        self._tic.start()
        self.cambio.emit()

    # ================================================================ cada 20 ms
    def _paso(self):
        if self.fase == "mezclando":
            self._paso_mezcla()
        elif self.fase == "volviendo":
            self._paso_vuelta()
        else:
            self._tic.stop()

    def _paso_mezcla(self):
        A, B, p = self.sale, self.entra, self.plan
        if A is None or B is None or p is None:
            return self.cancelar()
        if B.en_pausa():
            return                           # en pausa: nada se mueve
        sA = self._vel(A)
        exactas = self._muestreo.posiciones(A, B, sA, self._vel(B))
        if exactas is not None and exactas[0] is not None:
            posA, posB = exactas
        else:
            posA, posB = _pos(A), _pos(B)
        if posA >= p.fin_sale:
            return self._acabar_mezcla()
        # el enganche: mientras se solapan (o, sin estirar, hasta un compás después del arranque)
        sigue = posA < p.tA1 + 0.05 if p.a_golpe else posA < p.tA0 + 4 * p.pulso_a
        if sigue:
            destino = p.destino_b(posA)
            nominal = p.velocidad_b(posA, sA) if p.a_golpe else self.r.velocidad
            error = (posB - destino) / max(0.1, nominal)
            self._medidas.append((posA, error))
            # mientras B apenas se oye (su fader < 0,2) se corrige con más mano y se puede saltar
            audible = p.ganancias("b", posB)["v"] > 0.2
            accion = self.enganche.paso(error, nominal, audible, time.monotonic())
            if accion and accion[0] == "buscar":
                B.buscar(max(0.0, p.destino_b(posA + SEG_LATENCIA_SALTO * sA)))
                _poner_vel(B, nominal)
            elif accion:
                _poner_vel(B, accion[1])
        elif p.a_golpe:
            _poner_vel(B, p.velocidad_b(posA, sA))
        else:
            _poner_vel(B, self.r.velocidad * (p.f if p.estira else 1.0))
        if p.tipo == "filtro":
            self._barrer(A, p.barridos("a", posA + SEG_ADELANTO_FILTRO * sA))
            self._barrer(B, p.barridos("b", posB + SEG_ADELANTO_FILTRO * self._vel(B)))

    def _barrer(self, m, barrido):
        for orden in T.ordenes_barrido(barrido):
            clave = (id(m), orden[2], orden[0])
            antes = self._barridos.get(clave)
            v = float(orden[1])
            if antes is not None and (abs(v - antes) <= 0.015 * max(abs(antes), 1e-3)):
                continue
            self._barridos[clave] = v
            m.comando_filtro(T.ETIQUETA, *orden)

    def _acabar_mezcla(self):
        r, A, B, p = self.r, self.sale, self.entra, self.plan
        A.detener()
        r._af.pop(id(A), None)          # su próxima canción vuelve a montar la cadena entera
        r._fundido = None
        r._aplicar_volumen()
        for o in T.ordenes_expresiones(T.NEUTRAS) + T.ordenes_barrido({"lp": (0.0, 20000.0), "hp": (0.0, 20.0)}):
            B.comando_filtro(T.ETIQUETA, *o)
        self.sale = None
        if p.estira and abs(p.f - 1.0) > 0.0005:
            # la vuelta a su tempo va aparte: mientras, ya se puede ir planeando la siguiente mezcla
            self._vuelta = {"motor": B, "plan": p, "pista": self.pista_b,
                            "desde": (p.tB1, p.f), "hasta": p.fin_vuelta_b}
            self.fase = "volviendo"
            self.plan = self.plan_para = None
            self.entra = self.pista_b = None
            self._muestreo.empezar(None, B)
        else:
            B.fijar_velocidad(r.velocidad)
            self._terminar()
        if r._prueba:
            prueba = r._prueba
            QTimer.singleShot(7000, lambda: r._fin_de_prueba(prueba))
        self.cambio.emit()

    @staticmethod
    def _factor_vuelta(v, pos):
        """Factor de velocidad de la vuelta en `pos`: de f a 1 en curva de coseno."""
        (p0, f0), p1 = v["desde"], v["hasta"]
        if pos >= p1:
            return 1.0
        w = min(1.0, max(0.0, (pos - p0) / max(1e-3, p1 - p0)))
        return f0 + (1.0 - f0) * (1 - math.cos(math.pi * w)) / 2

    def _acortar_vuelta(self, pos, limite):
        """La próxima mezcla llega antes de acabar la vuelta: se termina de volver para `limite`
        (la misma curva, más corta, desde donde va). Si ya no da tiempo, se acaba ahora."""
        v = self._vuelta
        if v is None or limite >= v["hasta"]:
            return
        if limite - pos < 1.0:
            self._cerrar_vuelta()
            return
        v["desde"] = (pos, self._factor_vuelta(v, pos))
        v["hasta"] = limite

    def _paso_vuelta(self):
        v = self._vuelta
        if v is None:
            return self._terminar()
        B = v["motor"]
        if B is not self.r.motor_actual():
            return self._cerrar_vuelta()
        if B.en_pausa():
            return
        exactas = self._muestreo.posiciones(None, B, 1.0, self._vel(B))
        posB = exactas[1] if exactas is not None else _pos(B)
        if posB >= v["hasta"]:
            return self._cerrar_vuelta()
        _poner_vel(B, self.r.velocidad * self._factor_vuelta(v, posB))

    def _cerrar_vuelta(self):
        """Acaba la vuelta a su tempo (al llegar, o de golpe si hay que preparar otra mezcla)."""
        if self._vuelta is not None:
            B = self._vuelta["motor"]
            if B is self.r.motor_actual():
                B.fijar_velocidad(self.r.velocidad)
        self._vuelta = None
        self._tic.stop()
        self._muestreo.parar()
        if self.fase == "volviendo":
            self.fase = None
        self.cambio.emit()

    def _terminar(self):
        self._tic.stop()
        self._muestreo.parar()
        self._vuelta = None
        self.fase = None
        self.plan = self.plan_para = None
        self.entra = self.pista_b = None
        self.cambio.emit()

    # ================================================================ lo que hace el usuario
    def en_mezcla(self):
        f = self.r._fundido
        return bool(f and f.get("fino"))

    def cancelar(self):
        """Saltar, parar, cargar otra cosa: todo vuelve a la normalidad al momento."""
        r = self.r
        self._arranque.stop()
        if self.fase == "preparando":
            self._soltar_b()
            return
        if self.fase == "mezclando":
            A, B = self.sale, self.entra
            if A is not None:
                A.detener()
                r._af.pop(id(A), None)
            r._fundido = None
            if B is not None:
                for o in T.ordenes_expresiones(T.NEUTRAS) + T.ordenes_barrido(
                        {"lp": (0.0, 20000.0), "hp": (0.0, 20.0)}):
                    B.comando_filtro(T.ETIQUETA, *o)
                B.fijar_velocidad(r.velocidad)
            r._aplicar_volumen()
        elif self.fase == "volviendo":
            self._cerrar_vuelta()
        self.sale = None
        self._terminar()

    def al_buscar(self):
        """El usuario movió la barra: lo preparado o la mezcla se dejan."""
        if self.fase in ("preparando", "mezclando", "volviendo"):
            self.cancelar()
        self.plan = self.plan_para = None

    def pausa(self, si):
        """En plena mezcla, pausar/reanudar lleva a las dos."""
        if self.fase == "mezclando" and self.sale is not None:
            self.sale.pausar(si)
            if not si:
                self.enganche.reiniciar(time.monotonic())

    def velocidad_de(self, m, base):
        """La velocidad que toca a un motor si el DJ lo lleva (None si no)."""
        if self.fase == "volviendo" and self._vuelta is not None and m is self._vuelta["motor"]:
            return base * self._factor_vuelta(self._vuelta, _pos(m))
        p = self.plan
        if p is None:
            return None
        if self.fase == "mezclando" and m is self.entra and self.sale is not None:
            if p.a_golpe:
                return p.velocidad_b(_pos(self.sale), self._vel(self.sale))
            return base * (p.f if p.estira else 1.0)
        return None

    def af_de(self, m):
        """Cadena de un motor que el DJ lleva (con sus ganancias), o None."""
        if self.fase == "volviendo" and self._vuelta is not None and m is self._vuelta["motor"]:
            # volviendo a su tempo: ya sin ganancias de mezcla, pero con el mismo estirador
            p, pista = self._vuelta["plan"], self._vuelta["pista"]
            return self._cadena(pista, T.NEUTRAS, p.rB.an, estirar=p.estira) if pista is not None else None
        if self.fase not in ("preparando", "mezclando") or self.plan is None:
            return None
        p = self.plan
        if m is self.sale:
            pista = self.pista_a
            if pista is None:
                return None
            return self._cadena(pista, self._expr.get(id(m)), p.rA.an, eco_largo=getattr(p, "eco_largo", False))
        if m is self.entra and self.pista_b is not None:
            return self._cadena(self.pista_b, self._expr.get(id(m)), p.rB.an, estirar=p.estira, eq=self._eq_b)
        return None

    # ================================================================ DJ en vivo: analizar por delante
    def _proximas(self, n):
        r = self.r
        vistas, salida = set(), []
        for p in list(r.proximas) + list(r.secuencia[r.pos + 1:]):
            if p and id(p) not in vistas:
                vistas.add(id(p))
                salida.append(p)
            if len(salida) >= n:
                break
        return salida

    def _al_cambiar_cola(self):
        # la siguiente ya no es la preparada (saltar, mover, quitar, añadir delante): se suelta al
        # momento y el próximo aviso de posición planea con la nueva
        sig = self.r._mirar_siguiente()
        if self.fase == "preparando" and sig is not self.pista_b:
            self._soltar_b()
        if self.plantilla_siguiente and self.plantilla_siguiente.get("para") is not sig:
            self.plantilla_siguiente = None     # la plantilla era para otra siguiente
        if not self.en_vivo or self.r.modo != "audio":
            return
        for p in [self.r.actual] + self._proximas(ANALIZAR_POR_DELANTE):
            self.pedir_analisis(p)
        self.cambio.emit()                      # «cómo va la siguiente» cambia con la cola

    def pedir_analisis(self, pista, al_terminar=None):
        """Analiza en segundo plano una canción que aún no tiene el análisis v3."""
        from . import analisis_audio as aa
        if not pista:
            return False
        clave = mezcla_dj._clave_de(pista)
        if not clave or clave in self._analizando:
            return False
        if time.monotonic() - self._fallidas.get(clave, -1e9) < SEG_REINTENTO:
            return False                        # falló hace poco (¿sin internet?): no se insiste
        r = self.r
        if T.analisis_util(r._analisis_de(pista)):
            return False                        # ya tiene su pulso medido
        previo = aa.analisis_guardado(r.coleccion, pista)
        if previo and not aa.necesita_analisis(previo):
            return False
        self._analizando.add(clave)
        self.cambio.emit()
        try:
            fuente = aa.fuente_local(r.coleccion, pista)
        except Exception:  # noqa: BLE001
            fuente = None
        if fuente is None and not pista.get("video_id"):
            self._analizando.discard(clave)
            return False

        def listo(datos):
            self._analizando.discard(clave)
            if datos:
                self._fallidas.pop(clave, None)
                aa.guardar_analisis(r.coleccion, pista, datos)
                r.olvidar_analisis()
                self.plan_para = None if self.fase is None else self.plan_para
            else:
                self._fallidas[clave] = time.monotonic()
            self.cambio.emit()
            if al_terminar:
                al_terminar()

        def fallo(_e):
            self._analizando.discard(clave)
            self._fallidas[clave] = time.monotonic()
            self.cambio.emit()
            if al_terminar:
                al_terminar()
        en_segundo_plano(aa.analizar_en_hilo, fuente, dict(pista), r.ajustes, None, aa.bpm_manual(previo),
                         ok=listo, error=fallo, dueno=self)
        return True

    # ================================================================ ordenar la cola como un DJ
    def ordenar_cola(self):
        """Reordena lo que sigue para que cada unión encaje. Lo que pusiste en «Siguiente en
        tu cola» se queda delante y en su orden; se ordena lo demás (hasta 30)."""
        r = self.r
        if r.actual is None:
            return
        resto = r.secuencia[r.pos + 1:r.pos + 1 + MAX_ORDENAR]
        if len(resto) < 2:
            self.aviso.emit("Hacen falta al menos dos canciones por delante para ordenarlas")
            return
        faltan = [p for p in [r.actual] + resto if p is not None]
        pendientes = {"n": 0}

        def uno_menos():
            pendientes["n"] -= 1
            if pendientes["n"] <= 0:
                self._aplicar_orden(resto)
        for p in faltan:
            if self.pedir_analisis(p, al_terminar=uno_menos):
                pendientes["n"] += 1
        self._ordenando = resto
        if pendientes["n"]:
            self.aviso.emit(f"Escuchando {pendientes['n']} "
                            f"{'canción' if pendientes['n'] == 1 else 'canciones'} para ordenarlas como un DJ…")
        else:
            self._aplicar_orden(resto)

    def _aplicar_orden(self, resto):
        r = self.r
        if self._ordenando is not resto:
            return
        self._ordenando = None
        actuales = r.secuencia[r.pos + 1:r.pos + 1 + MAX_ORDENAR]
        if [id(p) for p in actuales] != [id(p) for p in resto]:
            self.aviso.emit("La cola cambió mientras se ordenaba: vuelve a intentarlo")
            return
        ancla = r.proximas[-1] if r.proximas else r.actual
        analisis = {}
        for p in [ancla] + resto:
            an = r._analisis_de(p)
            if an:
                analisis[mezcla_dj._clave_de(p)] = an
        from . import set_dj
        nuevo = T.ordenar_cola(analisis.get(mezcla_dj._clave_de(ancla)), resto, analisis)
        con = sum(1 for p in resto if (analisis.get(mezcla_dj._clave_de(p)) or {}).get("bpm"))
        if con < 2:
            self.ultimo_orden = None
            self.aviso.emit("No se pudo medir el ritmo de esas canciones: la cola sigue igual")
            return
        resumen = set_dj.resumen_orden(resto, nuevo, lambda p: analisis.get(mezcla_dj._clave_de(p)), ancla=ancla)
        resumen["sin_ritmo"] = len(resto) - con
        self.ultimo_orden = resumen
        if [id(p) for p in nuevo] == [id(p) for p in resto]:
            self.aviso.emit("La cola ya estaba en el mejor orden: " + resumen["texto"])
            self.cambio.emit()
            return
        r.secuencia[r.pos + 1:r.pos + 1 + len(resto)] = nuevo
        self._orden_previo = (list(resto), list(nuevo))
        self.plan = self.plan_para = None
        r.cola_cambio.emit()
        extra = f" ({resumen['sin_ritmo']} sin ritmo medido, al final)" if resumen["sin_ritmo"] else ""
        self.aviso.emit(f"Cola ordenada como un DJ: {resumen['texto']}{extra}")
        self.cambio.emit()

    def puede_deshacer_orden(self):
        """¿Sigue la cola como la dejó «Ordenar como DJ»? (si se tocó, ya no se deshace)."""
        if not self._orden_previo:
            return False
        r = self.r
        _antes, despues = self._orden_previo
        actuales = r.secuencia[r.pos + 1:r.pos + 1 + len(despues)]
        return [id(p) for p in actuales] == [id(p) for p in despues]

    def deshacer_orden(self):
        """Devuelve la cola al orden de antes de «Ordenar como DJ». True si se pudo."""
        if not self.puede_deshacer_orden():
            self._orden_previo = None
            self.aviso.emit("La cola cambió desde que se ordenó: ya no se puede deshacer")
            return False
        r = self.r
        antes, despues = self._orden_previo
        r.secuencia[r.pos + 1:r.pos + 1 + len(despues)] = antes
        self._orden_previo = None
        self.ultimo_orden = None
        if self.fase == "preparando":
            self._soltar_b()
        if self.fase is None:
            self.plan = self.plan_para = None
        r.cola_cambio.emit()
        self.aviso.emit("Orden deshecho: la cola vuelve a estar como antes")
        self.cambio.emit()
        return True

    def estado_siguiente(self):
        """Cómo va la siguiente, en una frase para la pantalla (siempre que el DJ mezcle, no solo en los
        últimos segundos): si se está escuchando, si entrará con un fundido y por qué, o cuándo y cómo
        entrará. "" si no hay mezcla."""
        r = self.r
        try:
            if not self.mezcla_activa():
                return ""
        except (KeyError, TypeError, AttributeError):
            return ""
        if self.fase in ("preparando", "mezclando") and self.plan is not None and self.pista_b is not None:
            return self.descripcion()
        sig = r._mirar_siguiente()
        if sig is None or sig is r.actual:
            return "Cuando haya otra canción en la cola, entrará mezclada."
        titulo = sig.get("titulo") or "la siguiente"
        for p, quien in ((r.actual, "la que suena"), (sig, f"«{titulo}»")):
            an = r._analisis_de(p)
            if T.analisis_util(an):
                continue
            clave = mezcla_dj._clave_de(p or {})
            if clave in self._analizando:
                return f"Escuchando {quien} para mezclarla al compás…"
            if clave in self._fallidas:
                return f"No se pudo escuchar {quien} (¿sin internet?): entrará con un fundido."
            if an and (an.get("sin_fase") or float(an.get("bpm") or 0) <= 0):
                return f"{quien[:1].upper()}{quien[1:]} no tiene un pulso claro: entrará con un fundido."
            return f"Falta escuchar {quien}: si no da tiempo, entrará con un fundido."
        if self.fallo_gen == r._gen:
            return f"«{titulo}» entrará con un fundido: no estuvo lista a tiempo para mezclarla."
        p = self.plan if self.plan_para == (r._gen, id(sig)) else None
        if p is None:
            return f"«{titulo}» está lista para mezclarse al compás."
        m, sg = divmod(int(p.tA0), 60)
        texto = f"«{titulo}» entrará a los {m}:{sg:02d} con {p.resumen()}"
        an_a, an_b = p.rA.an, p.rB.an
        ca, cb = an_a.get("camelot") or "", an_b.get("camelot") or ""
        from . import armonia
        if armonia.tono_fiable(an_a) and armonia.tono_fiable(an_b):
            texto += f" ({ca} → {cb}, {float(an_a['bpm']):.0f} → {float(an_b['bpm']):.0f} BPM)"
        else:
            texto += f" ({float(an_a['bpm']):.0f} → {float(an_b['bpm']):.0f} BPM)"
        if getattr(p, "grabada", ""):
            texto += ", como tu cambio guardado"
        elif getattr(p, "plantilla", ""):
            from . import set_dj
            pl = set_dj.plantilla(p.plantilla)
            if pl:
                texto += f", plantilla «{pl[1]}»"
        return texto

    def descripcion(self):
        """Una línea para la interfaz: qué va a hacer con la siguiente."""
        p = self.plan
        if p is None or self.fase not in ("preparando", "mezclando") or self.pista_b is None:
            return ""
        estilos = {"graves": "cambio de graves", "fundido": "fundido", "filtro": "con filtro",
                   "eco": "salida con eco", "corte": "corte a golpe"}
        texto = f"«{self.pista_b.get('titulo') or 'la siguiente'}» entra con {estilos.get(p.tipo, p.tipo)}"
        if p.tipo not in ("eco", "corte"):
            texto += f" en {p.compases} compases"
        if p.estira and abs(p.f - 1.0) > 0.0005:
            texto += f", al tempo de esta ({p.f * 100 - 100:+.1f} %)"
        return texto


class _Muestreo:
    """Un hilo que, mientras dura la mezcla, lee cada 5 ms dónde suenan de verdad A y B (`pts_audio`
    de cada motor, una justo tras la otra). `time-pos` llega a saltos de decenas de ms; esto no."""

    FRESCO = 0.1                # una lectura de hace más de 0,1 s ya no vale

    def __init__(self):
        self._parar = threading.Event()
        self.ultimo = None      # (instante, pos A o None, pos B)

    def empezar(self, A, B):
        self.parar()
        self.ultimo = None
        if B is None or not hasattr(B, "pts_audio") or (A is not None and not hasattr(A, "pts_audio")):
            return              # motores sin esa lectura (pruebas): se usa la posición de siempre
        parar = self._parar = threading.Event()

        def bucle():
            while not parar.wait(0.005):
                try:
                    pa = A.pts_audio() if A is not None else None
                    pb = B.pts_audio()
                except Exception:  # noqa: BLE001 - un motor cerrándose
                    continue
                if pb is not None and (A is None or pa is not None):
                    self.ultimo = (time.monotonic(), pa, pb)
        threading.Thread(target=bucle, name="dj-muestreo", daemon=True).start()

    def parar(self):
        self._parar.set()

    def posiciones(self, A, B, vel_a, vel_b):
        """(posA, posB) de ahora, o None si no hay lectura reciente."""
        u = self.ultimo
        if u is None:
            return None
        pasado = time.monotonic() - u[0]
        if pasado > self.FRESCO or pasado < 0:
            return None
        pa = None if u[1] is None else u[1] + pasado * vel_a
        return pa, u[2] + pasado * vel_b


def _limitador():
    """Cómo acaba la cadena de una canción cuando lleva el limitador de picos (el bloque DJ va antes)."""
    from . import sonoridad
    return ",".join(sonoridad.partes_limitador())


def _poner_vel(m, v):
    """Cambia la velocidad solo si de verdad es otra (cada cambio es una orden a mpv)."""
    try:
        actual = float(getattr(m, "_vel", 0.0) or 0.0)
    except (TypeError, ValueError):
        actual = 0.0
    if abs(float(v) - actual) > 1e-5:
        m.fijar_velocidad(float(v))


def _pos(m):
    """Dónde va un motor, con la cuenta seguida aunque mpv tarde en avisar (el enganche la necesita)."""
    try:
        return m.posicion_actual(tope=3.0)
    except TypeError:            # motores de prueba sin 	ope
        return m.posicion_actual()
