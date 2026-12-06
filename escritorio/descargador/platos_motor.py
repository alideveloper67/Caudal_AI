# -*- coding: utf-8 -*-
"""Platos: el motor de los dos platos (A y B) y la mesa que los mezcla.

Arquitectura (decidida midiendo, ver el informe de las pruebas `test_platos_audio.py`):

* **Un libmpv por plato**, cada uno con su cadena de filtros con etiqueta (`@pl` antes del fader, `@pg` después)
  y todo lo que se toca en vivo va por `af-command`, sin rehacer la cadena. Se descartó un solo mpv con
  `lavfi-complex`: ahí las dos canciones comparten una única posición (no se puede saltar a un hot cue en un plato
  sin mover el otro) y cargar una canción nueva rehace el grafo entero y corta la que está sonando.
* Los dos mpv salen por la misma tarjeta, así que avanzan con el mismo reloj: una vez en fase no se separan. Aun
  así, cada 0,1 s se mide la fase con la rejilla de pulsos y, si se aparta más de 4 ms, se corrige con un toque de
  velocidad pasajero (nunca con un salto, que se oiría).
* Latencia de los mandos: `audio-buffer` de 10 ms (medido: ~55 ms de la orden al oído con WASAPI compartido).
* Todo cambio de ganancia va por un `volume` que se acerca al valor nuevo de a poco (ver `platos_dsp.suave`).
* Un salto (`seek`) hace que mpv rehaga la cadena desde su texto: justo antes de cada salto se le pone el texto con
  los valores actuales, para que un corte de graves no «vuelva» al saltar a un hot cue. Los bucles de mpv
  (`ab-loop`) no rehacen la cadena (comprobado).
* Cada cambio (transporte, perillas, faders) se anota con su instante en `Grabadora` si se está grabando: así se
  vuelve a calcular la mezcla exacta (ver `platos_grabar.py`).
"""

import math
import statistics
import threading
import time
from collections import deque

from PySide6.QtCore import QObject, Qt, QTimer, Signal

from . import mpv_carga
from . import platos_dsp as D
from . import platos_mezclador as MZ
from . import puntos_dj as PDJ

PULSOS_GIRO = 2                # el giro hacia atrás dura 2 pulsos (en lo que se oye)
DIVISION_ECO_SALIDA = 1.0      # el eco de salida repite cada pulso
TOMA_ECO_SALIDA = 1            # pulsos que el eco «recoge» antes de que la canción se calle

LATENCIA_BUFFER = 0.01
UMBRAL_FASE = 0.004            # s: más que esto y se corrige
VENTANA_CORRECCION = 0.5       # s que dura cada corrección de fase
LECTURAS_IGNORADAS = 0.12      # s tras un cambio de transporte en que las lecturas de mpv aún son de antes
# Enganche al arrancar en SYNC: lo que tarda en sonar un PLAY varía ±50 ms de una vez a otra (el retardo
# aprendido es solo una media). Si tras el arranque la fase queda más lejos que esto, se salta UNA vez
# (como hacen los programas de DJ) en vez de tardar ~8 s en arreglarlo con empujones del 2 %.
# Saltar con la canción sonando también cuesta (~25 ms medidos el 02/12): se compensa y se aprende.
SALTO_ENGANCHE = 0.03          # s
VENTANA_ENGANCHE = 4.0         # s tras el PLAY en que aún se permite saltar
SALTOS_ENGANCHE = 3            # como mucho, por arranque


def _ordenes_cls():
    from .reproduccion import _Ordenes
    return _Ordenes


# ================================================================ grabadora (solo el registro)

class Grabadora:
    """Lo que pasó en la mesa, con su instante: lo usa `platos_grabar.renderizar` para rehacer la mezcla."""

    def __init__(self, reloj=time.monotonic):
        self.reloj = reloj
        self.eventos = []
        self.activa = False
        self.inicio = None
        self.fin = None

    def empezar(self, mesa):
        self.eventos = []
        self.inicio = self.reloj()
        self.fin = None
        self.activa = True
        for p in mesa.platos.values():
            if p.ruta:
                self.anotar(p.nombre, "carga", p.datos_carga())
            self.anotar(p.nombre, "estado", p.estado.copia())
            self.anotar(p.nombre, "transporte", p.transporte())

    def anotar(self, plato, tipo, datos):
        if self.activa:
            self.eventos.append((self.reloj() - self.inicio, plato, tipo, datos))

    def parar(self):
        if self.activa:
            self.fin = self.reloj() - self.inicio
            self.activa = False
        return self.fin

    @property
    def segundos(self):
        if self.inicio is None:
            return 0.0
        return (self.reloj() - self.inicio) if self.activa else float(self.fin or 0.0)


# ================================================================ un plato

class Plato(QObject):
    cambio = Signal()                 # transporte, carga o perillas: repintar
    posicion_lista = Signal()         # mpv avisó de una posición nueva (para la onda)
    aviso = Signal(str)

    def __init__(self, nombre, mesa, opciones_mpv=None, padre=None):
        super().__init__(padre)
        self.nombre = nombre
        self.mesa = mesa
        self.opciones_mpv = dict(opciones_mpv or {})
        self.mpv = None
        self._ordenes = None
        self.pista = None
        self.analisis = {}
        self.ruta = ""
        self.duracion = 0.0
        self.rejilla = D.Rejilla()
        self.estado = D.EstadoPlato()
        self._enviado = None
        self.cue = D.Cue()
        self.hot = {}                       # índice -> segundos
        self.sonando = False
        self.pitch = 0.0                    # fader de tono −1..1
        self.rango = D.RANGOS_PITCH[0]
        self.keylock = True
        self.empuje = 1.0                   # jog / empuje pasajero
        self.corr = 1.0                     # corrección de fase del SYNC
        self.correcciones = 0               # cuántas veces corrigió el SYNC (para medir)
        self._aprender_desde = None
        self._enganche_hasta = 0.0          # hasta cuándo puede saltar para engancharse (SYNC)
        self._saltos_arranque = 0           # saltos hechos en este arranque
        self.armado = False                 # PLAY en SYNC esperando su golpe (arranque a compás)
        self._gen_armado = 0
        self._comp_salto = None             # compensación usada en el último salto (para aprender)
        self.saltos_enganche = 0            # cuántas veces lo hizo (para medir)
        self.sync = False
        self.cuantizar = True
        self.bucle = None                   # (a, b) o None
        self.tam_bucle = 4
        self.desliz = None                  # (pos, instante) de un bucle «roll»
        self.fader = 1.0
        self.nivel_pre = (-120.0, -120.0)   # (pico, rms) dB antes del fader
        self.nivel_post = (-120.0, -120.0)
        # modelo de posición: ancla (instante, segundo) + velocidad; las lecturas de mpv corrigen el ancla
        self._cerrojo = threading.Lock()
        self._ancla = (time.monotonic(), 0.0)
        self._residuos = deque(maxlen=60)
        self._ignorar_hasta = 0.0
        self._pos_parado = 0.0
        self.lecturas = deque(maxlen=30000)  # (instante, time-pos) crudas (para medir)
        self._t_barrido = QTimer(self)
        self._t_barrido.setInterval(25)
        self._t_barrido.timeout.connect(self._paso_barrido)
        self._barrido_sube = False
        self._t_corr = QTimer(self)
        self._t_corr.setSingleShot(True)
        self._t_corr.timeout.connect(self._fin_correccion)
        # lo que sale por el mezclador propio (scratch y giro) y el eco de salida
        self.ruta_original = ""             # el WAV de 2 canales (la onda y el scratch sin separar salen de aquí)
        self._stems_pendiente = None        # WAV separado listo, a la espera de que el plato pare
        self._disco = None
        self._rasgado = None                # Rasgado mientras la mano está en el disco
        self._rasgado_sonaba = False
        self.vinilo = True                  # la rueda del controlador rasga si se toca por arriba
        self._toque_jog = False
        self.eco_saliendo = False
        self._gen_salida = 0
        self.girando = False
        self._gen_giro = 0

    # ------------------------------------------------------------ mpv
    def _abrir_mpv(self):
        if self.mpv is not None:
            return
        mpv = mpv_carga.modulo()
        if mpv is None:
            raise RuntimeError(mpv_carga.error() or "Falta el motor de reproducción (libmpv).")
        import locale
        try:
            locale.setlocale(locale.LC_NUMERIC, "C")
        except locale.Error:
            pass
        op = dict(vo="null", video="no", audio_display="no", idle="yes", keep_open="always", cache="no",
                  demuxer_readahead_secs=2, audio_buffer=LATENCIA_BUFFER, hr_seek="yes", gapless_audio="no",
                  input_default_bindings=False, input_vo_keyboard=False, osc=False, msg_level="all=no",
                  audio_client_name="Caudal Platos", volume=100, volume_max=100,
                  audio_pitch_correction="yes" if self.keylock else "no", af=D.cadena_af(self.estado))
        op.update(self.opciones_mpv)
        try:
            op.setdefault("media_controls", "no")
            self.mpv = mpv.MPV(**op)
        except Exception:
            op.pop("media_controls", None)
            self.mpv = mpv.MPV(**op)
        self._enviado = self.estado.copia()
        self._ordenes = _ordenes_cls()(f"plato-{self.nombre}")
        self.mpv.observe_property("time-pos", self._llego_pos)
        self.mpv.observe_property("eof-reached", self._llego_fin)
        self.mpv.observe_property("af-metadata/pl", lambda _n, m: self._medir(m, True))
        self.mpv.observe_property("af-metadata/pg", lambda _n, m: self._medir(m, False))

    def _orden(self, funcion, clave=None):
        if self._ordenes is not None:
            self._ordenes.dar(lambda: funcion(self.mpv), clave)

    def esperar_ordenes(self, s=2.0):
        return self._ordenes.esperar(s) if self._ordenes is not None else True

    def _medir(self, md, pre):
        if not md:
            return
        try:
            v = (float(md["lavfi.astats.Overall.Peak_level"]), float(md["lavfi.astats.Overall.RMS_level"]))
        except (KeyError, TypeError, ValueError):
            return
        v = tuple(-120.0 if not math.isfinite(x) else x for x in v)
        if pre:
            self.nivel_pre = v
        else:
            self.nivel_post = v

    def _llego_pos(self, _n, v):
        if v is None:
            return
        ahora = time.monotonic()
        v = float(v)
        self.lecturas.append((ahora, v))
        with self._cerrojo:
            if not self.sonando:
                if ahora >= self._ignorar_hasta:
                    self._pos_parado = v
                return
            if ahora < self._ignorar_hasta:
                return
            r = v - self._predecir(ahora)
            if self.bucle:
                largo = self.bucle[1] - self.bucle[0]
                if largo > 0:
                    r = (r + largo / 2) % largo - largo / 2
            if abs(r) < 0.5:
                self._residuos.append(r)
                # lo que se atrasó el arranque (ya estable): para que el próximo PLAY en sync salga en fase
                if self._aprender_desde is not None and ahora > self._aprender_desde + 0.8 \
                        and len(self._residuos) >= 12:
                    atraso = D.limitar(-statistics.median(self._residuos), 0.0, 0.25)
                    self.mesa.retardo = 0.5 * self.mesa.retardo + 0.5 * atraso
                    self._aprender_desde = None
            else:                          # algo saltó (fin del bucle, fin de canción): se vuelve a anclar
                self._ancla = (ahora, v)
                self._residuos.clear()

    def _llego_fin(self, _n, v):
        if v and self.sonando:
            self.sonando = False
            with self._cerrojo:
                self._pos_parado = self.duracion
            self._anotar_transporte()
            try:
                self.cambio.emit()
            except RuntimeError:
                pass

    # ------------------------------------------------------------ posición
    @property
    def tasa(self):
        return (1.0 + self.pitch * self.rango) * self.empuje * self.corr

    @property
    def tasa_base(self):
        return 1.0 + self.pitch * self.rango

    def _predecir(self, ahora):
        t, p = self._ancla
        pos = p + (ahora - t) * self.tasa
        if self.bucle:
            a, b = self.bucle
            if pos >= b > a:
                pos = a + (pos - a) % (b - a)
        return pos

    def posicion(self, ahora=None):
        """Segundo de la canción que se oye ahora (estimado con las lecturas de mpv)."""
        ahora = time.monotonic() if ahora is None else ahora
        if self._rasgado is not None:
            return max(0.0, min(self._rasgado.segundos, self.duracion or self._rasgado.segundos))
        with self._cerrojo:
            if not self.sonando:
                return self._pos_parado
            corr = statistics.median(self._residuos) if len(self._residuos) >= 3 else 0.0
            pos = self._predecir(ahora) + corr
        if self.bucle:
            a, b = self.bucle
            if pos >= b > a:
                pos = a + (pos - a) % (b - a)
        return max(0.0, min(pos, self.duracion or pos))

    def _reanclar(self, pos=None, ignorar=True):
        ahora = time.monotonic()
        with self._cerrojo:
            if pos is None:
                corr = statistics.median(self._residuos) if len(self._residuos) >= 3 else 0.0
                pos = self._predecir(ahora) + corr if self.sonando else self._pos_parado
            self._ancla = (ahora, pos)
            self._pos_parado = pos
            self._residuos.clear()
            if ignorar:
                self._ignorar_hasta = ahora + LECTURAS_IGNORADAS

    def bpm_efectivo(self):
        return self.rejilla.bpm * self.tasa_base if self.rejilla.bpm > 0 else 0.0

    # ------------------------------------------------------------ carga
    def cargar(self, pista, ruta, analisis=None, duracion=0.0, stems=None):
        """Carga el WAV ya preparado de la canción (parado en su primer pulso, o en su cue guardado).
        `stems`: el WAV de 4 canales con la voz y la música separadas (si ya se separó): suena igual con las dos
        encendidas y deja apagar cada una con calidad."""
        self._abrir_mpv()
        self._cancelar_extras()
        if self._rasgado is not None:
            self.mesa.mezclador.quitar(self._rasgado)
            self._rasgado = None
        self._cerrar_disco()
        self.pista = dict(pista or {})
        self.analisis = dict(analisis or {})        # tono y tempo («¿Qué sigue?» lo usa para la que suena)
        self.ruta_original = ruta
        self._stems_pendiente = None
        ruta = stems or ruta
        self.ruta = ruta
        self.duracion = float(duracion or (analisis or {}).get("duracion") or self.pista.get("duracion") or 0.0)
        self.rejilla = D.Rejilla(analisis, self.duracion)
        self.sonando = False
        self.bucle = None
        self.desliz = None
        self.empuje = self.corr = 1.0
        self.sync = False
        nuevo = self.estado.copia()
        nuevo.periodo = self.rejilla.periodo()
        nuevo.ancla = self.rejilla.uno
        nuevo.eco = nuevo.reverb = nuevo.flanger = nuevo.compuerta = False
        nuevo.barrido = 0.0
        nuevo.entrada = 1.0
        nuevo.stems = bool(stems)
        nuevo.voz = nuevo.musica = True
        self.estado = nuevo
        guardado = self.mesa.cues_guardados(self.pista)
        self.hot = self.mesa.puntos_guardados(self.pista)
        inicio = guardado.get("cue")
        if inicio is None:
            inicio = self.rejilla.pulsos[0] if self.rejilla.pulsos else 0.0
        self.cue = D.Cue()
        self.cue.punto = float(inicio)
        af = D.cadena_af(self.estado)
        self._enviado = self.estado.copia()

        def hacer(m):
            m["ab-loop-a"] = "no"
            m["ab-loop-b"] = "no"
            m.pause = True
            m.speed = self.tasa
            m.af = af
            m.loadfile(ruta, "replace", start=f"{inicio:.4f}")
        self._orden(hacer)
        self._reanclar(float(inicio))
        self.mesa._al_cargar(self)
        self.mesa.grabadora.anotar(self.nombre, "carga", self.datos_carga())
        self.mesa.grabadora.anotar(self.nombre, "estado", self.estado.copia())
        self._anotar_transporte()
        self.cambio.emit()

    def datos_carga(self):
        return {"ruta": self.ruta, "duracion": self.duracion, "titulo": self.pista.get("titulo") or "",
                "artista": self.pista.get("artista") or "", "clave": self.pista.get("clave") or ""}

    def transporte(self):
        return {"sonando": self.sonando, "pos": self.posicion(), "tasa": self.tasa, "keylock": self.keylock,
                "bucle": tuple(self.bucle) if self.bucle else None}

    def _anotar_transporte(self):
        self.mesa.grabadora.anotar(self.nombre, "transporte", self.transporte())

    # ------------------------------------------------------------ transporte
    @property
    def cargado(self):
        return bool(self.ruta)

    def reproducir(self, si=None):
        if not self.cargado:
            return
        si = (not self.sonando) if si is None else bool(si)
        if self.armado:                     # otro toque mientras esperaba su golpe: se desarma
            self.armado = False
            self._gen_armado += 1
            self.cambio.emit()
            if not si:
                return
        if self.eco_saliendo or self.girando:   # tocar PLAY o pausa corta el eco de salida o el giro
            self._cancelar_extras()
        if si == self.sonando:
            return
        pos = self.posicion()
        if si and self.sync:
            espera = self.mesa.espera_en_fase(self)
            if espera is not None:
                # Arranque a compás (como «quantize» en los programas de DJ): no se mueve la canción,
                # se espera (≤ 1 tiempo) al instante en que el otro llega a su fase y se quita la pausa.
                # Saltar rehace la cadena de mpv y cuesta 25–110 ms según la vez (medido el 02/12);
                # quitar la pausa cuesta siempre lo mismo (`mesa.retardo`, aprendido).
                self.armado = True
                self._gen_armado += 1
                gen = self._gen_armado
                QTimer.singleShot(max(0, int((espera - 0.045) * 1000)), self,
                                  lambda: self._arrancar_armado(gen))
                self.cambio.emit()
                return
            self.mesa.alinear_al_arrancar(self)
            pos = self._pos_parado
        self.sonando = si
        self._reanclar(pos)
        self._aprender_desde = time.monotonic() if si else None
        self._enganche_hasta = (time.monotonic() + VENTANA_ENGANCHE) if si else 0.0
        self._saltos_arranque = 0
        self._comp_salto = None
        self._orden(lambda m: setattr(m, "pause", not si), "pausa")
        if si:
            self.cue.play()
        self._anotar_transporte()
        if not si and self._stems_pendiente:
            ruta, self._stems_pendiente = self._stems_pendiente, None
            self._cambiar_archivo(ruta, True)
        self.cambio.emit()

    def _arrancar_armado(self, gen):
        if not self.armado or gen != self._gen_armado or not self.cargado:
            return
        espera = self.mesa.espera_en_fase(self, tolerancia=0.02)
        if espera is None:                  # el otro paró mientras tanto: arranca ya, sin más
            espera = 0.0
        if espera > 0.06:                   # el temporizador llegó demasiado pronto: otra vuelta
            QTimer.singleShot(max(0, int((espera - 0.045) * 1000)), self,
                              lambda: self._arrancar_armado(gen))
            return
        if espera > 0:
            time.sleep(espera)              # los últimos ms, a mano (el temporizador no es tan fino)
        self.armado = False
        pos = self._pos_parado
        self.sonando = True
        self._reanclar(pos)
        self._aprender_desde = time.monotonic()
        self._enganche_hasta = time.monotonic() + VENTANA_ENGANCHE
        self._saltos_arranque = 0
        self._comp_salto = None
        self._orden(lambda m: setattr(m, "pause", False), "pausa")
        self.cue.play()
        self._anotar_transporte()
        self.cambio.emit()

    def ir_a(self, segundos, anotar=True):
        """Salto: antes se pone la cadena con los valores de ahora (mpv la rehace al saltar)."""
        s = max(0.0, min(float(segundos), max(0.0, self.duracion - 0.05) if self.duracion else float(segundos)))
        af = D.cadena_af(self.estado)
        self._enviado = self.estado.copia()

        def hacer(m):
            m.af = af
            m.command("seek", s, "absolute+exact")
        self._orden(hacer, "ir")
        self._reanclar(s)
        if anotar:
            self._anotar_transporte()
        self.cambio.emit()

    def cue_pulsar(self):
        for accion in self.cue.pulsar(self.posicion(), self.sonando, self.rejilla, self.cuantizar):
            self._accion(accion)
        self.mesa.guardar_cues(self)

    def cue_soltar(self):
        for accion in self.cue.soltar():
            self._accion(accion)

    def _accion(self, accion):
        tipo, v = accion
        if tipo == "pausa":
            self.reproducir(not v)
        elif tipo == "ir":
            self.ir_a(v)

    def hot_cue(self, i, borrar=False):
        if not self.cargado:
            return
        if borrar:
            self.hot.pop(i, None)
        elif i in self.hot:
            if self.sync and self.sonando:
                # en sync, el salto conserva la fase: se cae en el hot cue más el trozo de pulso que llevamos
                pos = self.posicion()
                frac = self.rejilla.indice(pos) - math.floor(self.rejilla.indice(pos))
                destino = self.rejilla.tiempo(self.rejilla.indice(self.hot[i]) + frac)
                self.ir_a(destino)
            else:
                self.ir_a(self.hot[i])
        else:
            pos = self.posicion()
            if self.cuantizar and (self.rejilla.valida or self.rejilla.bpm > 0):
                c = self.rejilla.cercano(pos)
                pos = c if abs(c - pos) < 0.25 * self.rejilla.periodo(pos) else pos
            self.hot[i] = round(pos, 4)
        self.mesa.guardar_cues(self)
        self.cambio.emit()

    def saltar_pulsos(self, n):
        """Salto de n pulsos (adelante o atrás) sin perder la fase."""
        if not self.cargado:
            return
        pos = self.posicion()
        self.ir_a(self.rejilla.tiempo(self.rejilla.indice(pos) + n))

    # ------------------------------------------------------------ bucles
    def _poner_bucle(self, a, b):
        self.bucle = (a, b) if a is not None else None
        va = f"{a:.5f}" if a is not None else "no"
        vb = f"{b:.5f}" if b is not None else "no"

        def hacer(m):
            m["ab-loop-a"] = va
            m["ab-loop-b"] = vb
        self._orden(hacer, "bucle")
        self._anotar_transporte()
        self.cambio.emit()

    def bucle_activar(self, pulsos=None):
        if not self.cargado:
            return
        if pulsos is not None:
            self.tam_bucle = pulsos
        if self.bucle and pulsos is None:
            self.bucle_quitar()
            return
        pos = self.posicion()
        a, b = D.bucle_desde(self.rejilla, pos, self.tam_bucle, self.cuantizar)
        self._reanclar(pos, ignorar=False)
        self._poner_bucle(a, b)
        if pos >= b:
            self.ir_a(a)

    def bucle_quitar(self):
        if self.bucle:
            pos = self.posicion()
            self._reanclar(pos, ignorar=False)
            self._poner_bucle(None, None)

    def bucle_mitad(self):
        self.tam_bucle = max(D.TAMANOS_BUCLE[0], self.tam_bucle / 2)
        if self.bucle:
            pos = self.posicion()
            a, b = D.bucle_mitad(self.rejilla, *self.bucle)
            self._reanclar(pos, ignorar=False)
            self._poner_bucle(a, b)
            if pos >= b:
                self.ir_a(a + (pos - a) % (b - a))
        self.cambio.emit()

    def bucle_doble(self):
        self.tam_bucle = min(D.TAMANOS_BUCLE[-1], self.tam_bucle * 2)
        if self.bucle:
            self._reanclar(self.posicion(), ignorar=False)
            self._poner_bucle(*D.bucle_doble(self.rejilla, *self.bucle))
        self.cambio.emit()

    def roll(self, pulsado, pulsos=None):
        """Bucle mientras se mantiene; al soltar la canción sigue donde habría ido (desliz)."""
        if not self.cargado or not self.sonando:
            return
        if pulsado:
            pos = self.posicion()
            self.desliz = (pos, time.monotonic())
            a, b = D.bucle_desde(self.rejilla, pos, pulsos or self.tam_bucle, self.cuantizar)
            self._reanclar(pos, ignorar=False)
            self._poner_bucle(a, b)
        elif self.desliz:
            pos, t = self.desliz
            self.desliz = None
            destino = D.posicion_desliz(pos, t, time.monotonic(), self.tasa)
            self.bucle = None
            self._orden(lambda m: (m.__setitem__("ab-loop-a", "no"), m.__setitem__("ab-loop-b", "no")), "bucle")
            self.ir_a(destino)

    # ------------------------------------------------------------ tono y velocidad
    def _poner_velocidad(self, anotar=True):
        v = self.tasa
        self._reanclar(ignorar=False)
        self._orden(lambda m: setattr(m, "speed", v), "velocidad")
        if anotar:
            self._anotar_transporte()

    def fijar_pitch(self, valor):
        self.pitch = D.limitar(float(valor), -1.0, 1.0)
        self._poner_velocidad()
        if self.mesa.maestro_de(self) is None:
            self.mesa.maestro_cambio(self)
        self.cambio.emit()

    def fijar_rango(self, rango):
        tasa = self.tasa_base
        self.rango = rango
        self.pitch = D.limitar((tasa - 1.0) / rango, -1.0, 1.0)
        self._poner_velocidad()
        self.cambio.emit()

    def fijar_tasa(self, tasa):
        """Pone el fader de tono para una velocidad concreta (si cabe en el rango; si no, abre a ±16 %)."""
        if abs(tasa - 1.0) > self.rango + 1e-9 and self.rango < D.RANGOS_PITCH[-1]:
            self.rango = D.RANGOS_PITCH[-1]
        self.pitch = D.limitar((tasa - 1.0) / self.rango, -1.0, 1.0)
        self._poner_velocidad()
        self.cambio.emit()

    def fijar_keylock(self, si):
        self.keylock = bool(si)
        v = "yes" if self.keylock else "no"
        self._orden(lambda m: m.__setitem__("audio-pitch-correction", v), "keylock")
        self._anotar_transporte()
        self.cambio.emit()

    def empujar(self, direccion):
        """Empuje mientras se mantiene (−1, 0 o 1): un 4 % más lento o más rápido."""
        self.empuje = 1.0 + D.EMPUJE * D.limitar(direccion, -1, 1)
        self._poner_velocidad()
        self.cambio.emit()

    def jog(self, pasos):
        """Rueda: cada paso empuja un poco durante 60 ms (sin parar la música)."""
        self.empuje = 1.0 + D.limitar(pasos * 0.01, -0.08, 0.08)
        self._poner_velocidad()
        QTimer.singleShot(60, self, lambda: self.empujar(0))

    def corregir(self, ajuste, segundos=VENTANA_CORRECCION):
        """Corrección de fase del SYNC: velocidad × (1 + ajuste) durante `segundos`."""
        self.corr = 1.0 + ajuste
        self.correcciones += 1
        self._poner_velocidad()
        self._t_corr.start(int(segundos * 1000))

    def _fin_correccion(self):
        if self.corr != 1.0:
            self.corr = 1.0
            self._poner_velocidad()

    @property
    def corrigiendo(self):
        return self._t_corr.isActive()

    # ------------------------------------------------------------ sonido (perillas y efectos)
    def _aplicar(self):
        nuevo = self.estado.copia()
        ords = D.ordenes(self._enviado, nuevo)
        if ords is None:
            af = D.cadena_af(nuevo)
            self._orden(lambda m: setattr(m, "af", af), "af")
        else:
            for etq, cmd, arg, filtro in ords:
                self._orden(lambda m, e=etq, c=cmd, a=arg, f=filtro: m.command("af-command", e, c, a, f),
                            f"cmd-{filtro}-{cmd}")
        self._enviado = nuevo
        self.mesa.grabadora.anotar(self.nombre, "estado", nuevo)

    def fijar_eq(self, banda, valor):
        self.estado.eq[banda] = D.limitar(float(valor), 0.0, 1.0)
        self._aplicar()
        self.cambio.emit()

    def alternar_corte(self, banda, si=None):
        self.estado.corte[banda] = (not self.estado.corte[banda]) if si is None else bool(si)
        self._aplicar()
        self.cambio.emit()

    def fijar_filtro(self, valor):
        self.estado.filtro = D.limitar(float(valor), -1.0, 1.0)
        self._aplicar()
        self.cambio.emit()

    def fijar_mezcla_fx(self, valor):
        self.estado.mezcla_fx = D.limitar(float(valor), 0.0, 1.0)
        self._aplicar()
        self.cambio.emit()

    def efecto(self, nombre, si, division=None):
        """eco | reverb | flanger | compuerta | barrido."""
        st = self.estado
        if nombre == "eco":
            if division is not None:
                st.division_eco = division
            st.eco = bool(si)
        elif nombre == "reverb":
            st.reverb = bool(si)
        elif nombre == "flanger":
            st.flanger = bool(si)
        elif nombre == "compuerta":
            if division is not None:
                st.division_compuerta = division
            if si:
                pos = self.posicion()
                st.ancla = round(self.rejilla.cercano(pos), 5) if (self.rejilla.valida or self.rejilla.bpm) else pos
            st.compuerta = bool(si)
        elif nombre == "barrido":
            self._barrido_sube = bool(si)
            if not self._t_barrido.isActive():
                self._t_barrido.start()
            self._t_barrido_inicio = time.monotonic()
            self.cambio.emit()
            return
        self._aplicar()
        self.cambio.emit()

    def efecto_activo(self, nombre):
        st = self.estado
        return {"eco": st.eco, "reverb": st.reverb, "flanger": st.flanger, "compuerta": st.compuerta,
                "barrido": self._barrido_sube or st.barrido > 0}.get(nombre, False)

    def _paso_barrido(self):
        st = self.estado
        if self._barrido_sube:
            # sube en 8 pulsos (lo que dura en lo que se oye)
            paso = 0.025 / max(0.5, 8 * st.periodo / max(0.2, self.tasa))
            st.barrido = min(1.0, st.barrido + paso) if st.barrido > 0 else max(paso, 0.001)
        else:
            st.barrido = max(0.0, st.barrido - 0.18)
            if st.barrido <= 0.0:
                self._t_barrido.stop()
        self._aplicar()
        self.cambio.emit()

    def poner_ganancia(self, ganancia, techo):
        if abs(ganancia - self.estado.ganancia) < 1e-5 and abs(techo - self.estado.techo) < 1e-4:
            return
        self.estado.ganancia = ganancia
        self.estado.techo = techo
        self._aplicar()

    # ------------------------------------------------------------ voz y música (acapella e instrumental)
    def voz_musica(self, voz=None, musica=None):
        """Enciende o apaga la voz y la música. Con la canción separada es de calidad; sin separar, rápido
        (aproximado: ver `platos_dsp.ganancias_voz`)."""
        if voz is not None:
            self.estado.voz = bool(voz)
        if musica is not None:
            self.estado.musica = bool(musica)
        if self._disco is not None:
            self._disco.voz, self._disco.musica = self.estado.voz, self.estado.musica
        self._aplicar()
        self.cambio.emit()

    @property
    def separada(self):
        return bool(self.estado.stems)

    def usar_stems(self, ruta):
        """El WAV separado ya está: se usa al momento si el plato está parado; si suena, al pararlo (cambiar de
        archivo con la canción sonando dejaría un hueco de sonido). Devuelve si se usó ya."""
        if not self.cargado or not ruta:
            return False
        if self.sonando or self._rasgado is not None:
            self._stems_pendiente = ruta
            return False
        self._cambiar_archivo(ruta, True)
        return True

    @property
    def stems_pendiente(self):
        return bool(self._stems_pendiente)

    def _cambiar_archivo(self, ruta, stems):
        pos = self.posicion()
        nuevo = self.estado.copia()
        nuevo.stems = bool(stems)
        self.estado = nuevo
        af = D.cadena_af(nuevo)
        self._enviado = nuevo.copia()
        self.ruta = ruta
        self._cerrar_disco()
        bucle = self.bucle

        def hacer(m):
            m.pause = True
            m.af = af
            m.loadfile(ruta, "replace", start=f"{pos:.4f}")
            if bucle:
                m["ab-loop-a"] = f"{bucle[0]:.5f}"
                m["ab-loop-b"] = f"{bucle[1]:.5f}"
        self._orden(hacer)
        self._reanclar(pos)
        g = self.mesa.grabadora
        g.anotar(self.nombre, "carga", self.datos_carga())
        g.anotar(self.nombre, "estado", self.estado.copia())
        self._anotar_transporte()
        self.cambio.emit()

    # ------------------------------------------------------------ a ritmo
    def segundos_al_pulso(self, pos=None):
        """Segundos (de lo que se oye) hasta el próximo pulso; 0 si no hay ritmo o no se cuantiza."""
        if not self.cuantizar or not (self.rejilla.valida or self.rejilla.bpm > 0):
            return 0.0
        pos = self.posicion() if pos is None else pos
        i = self.rejilla.indice(pos)
        siguiente = math.ceil(i - 0.02)          # un toque justo después del golpe cuenta como en él
        if siguiente < i:
            return 0.0
        return max(0.0, (self.rejilla.tiempo(siguiente) - pos) / max(0.2, self.tasa))

    def _pulso_salida(self):
        """Lo que dura un pulso en lo que se oye."""
        return self.rejilla.periodo(self.posicion()) / max(0.2, self.tasa)

    # ------------------------------------------------------------ eco de salida (echo out)
    def eco_salida(self):
        """Echo out: en el próximo pulso se enciende el eco (cada pulso), recoge un pulso más de canción, la
        canción se calla y las repeticiones se apagan solas; al acabar, el plato se para. Otro toque lo cancela."""
        if self.eco_saliendo:
            self._cancelar_extras()
            self.cambio.emit()
            return
        if not self.cargado or not self.sonando:
            return
        self._gen_salida += 1
        gen = self._gen_salida
        self.eco_saliendo = True
        self._antes_salida = (self.estado.eco, self.estado.division_eco)
        espera = self.segundos_al_pulso()
        QTimer.singleShot(int(espera * 1000), self, lambda: self._salida_paso(gen, 1))
        self.cambio.emit()

    def _salida_paso(self, gen, paso):
        if gen != self._gen_salida or not self.eco_saliendo:
            return
        pulso = self._pulso_salida()
        if paso == 1:                      # en el pulso: eco encendido, la canción aún entra
            self.estado.division_eco = DIVISION_ECO_SALIDA
            self.estado.eco = True
            self._aplicar()
            QTimer.singleShot(int(TOMA_ECO_SALIDA * pulso * 1000), self, lambda: self._salida_paso(gen, 2))
        elif paso == 2:                    # la canción se calla: solo quedan las repeticiones
            self.estado.entrada = 0.0
            self._aplicar()
            cola = D.TAPS_ECO * DIVISION_ECO_SALIDA * pulso + 0.15
            QTimer.singleShot(int(cola * 1000), self, lambda: self._salida_paso(gen, 3))
        else:                              # todo sonó: se para y la mesa queda como estaba
            self.eco_saliendo = False
            self._gen_salida += 1
            if self.sonando:
                self.reproducir(False)
            self._restaurar_salida()
        self.cambio.emit()

    def _restaurar_salida(self):
        eco, div = getattr(self, "_antes_salida", (False, self.estado.division_eco))
        self.estado.entrada = 1.0
        self.estado.eco = eco
        self.estado.division_eco = div
        self._aplicar()

    # ------------------------------------------------------------ giro hacia atrás (backspin)
    def _abrir_disco(self):
        if self._disco is None and self.ruta:
            self._disco = MZ.Disco(self.ruta)
            self._disco.voz, self._disco.musica = self.estado.voz, self.estado.musica
        return self._disco

    def _cerrar_disco(self):
        if self._disco is not None:
            self._disco.cerrar()
            self._disco = None

    def _ganancia_canal(self):
        ga, gb = self.mesa.ganancias()
        return ga if self.nombre == "A" else gb

    def giro_atras(self, pulsos=PULSOS_GIRO):
        """Backspin: en el próximo pulso la canción gira hacia atrás (de −3× a parada en `pulsos` pulsos) y el
        plato queda parado donde terminó el giro. Sale por el mezclador propio (mpv no va hacia atrás)."""
        if not self.cargado or not self.sonando or self.girando or self._rasgado is not None:
            return
        self._gen_giro += 1
        gen = self._gen_giro
        self.girando = True
        espera = self.segundos_al_pulso()
        QTimer.singleShot(max(0, int((espera - self.mesa.retardo * 0.5) * 1000)), self,
                          lambda: self._girar(gen, pulsos))
        self.cambio.emit()

    def _girar(self, gen, pulsos):
        if gen != self._gen_giro or not self.girando:
            return
        try:
            disco = self._abrir_disco()
        except (OSError, EOFError, ValueError):
            self.girando = False
            self.cambio.emit()
            return
        pos = self.posicion()
        dur = max(0.25, pulsos * self._pulso_salida())
        posiciones, env, final = MZ.trayectoria_giro(pos, dur)
        self._fuente_giro = self.mesa.mezclador.agregar(
            MZ.Recorrido(disco, posiciones, env, ganancia=self._ganancia_canal))
        # mpv se para (tarda lo mismo en callarse que el mezclador en sonar: ~50 ms los dos)
        self.sonando = False
        self._reanclar(pos, ignorar=True)
        self._orden(lambda m: setattr(m, "pause", True), "pausa")
        self._anotar_transporte()
        QTimer.singleShot(int(dur * 1000), self, lambda: self._fin_giro(gen, final))
        self.cambio.emit()

    def _fin_giro(self, gen, final):
        if gen != self._gen_giro:
            return
        self.girando = False
        self._fuente_giro = None
        self.ir_a(final)
        if self._stems_pendiente:
            ruta, self._stems_pendiente = self._stems_pendiente, None
            self._cambiar_archivo(ruta, True)
        self.cambio.emit()

    def _cancelar_extras(self):
        """Corta el eco de salida y el giro a medias (al tocar PLAY, cargar otra canción...)."""
        if self.eco_saliendo:
            self.eco_saliendo = False
            self._gen_salida += 1
            self._restaurar_salida()
        if self.girando:
            self.girando = False
            self._gen_giro += 1
            f = getattr(self, "_fuente_giro", None)
            if f is not None:
                self.mesa.mezclador.quitar(f)
            self._fuente_giro = None

    # ------------------------------------------------------------ scratch (la mano en el disco)
    @property
    def rasgando(self):
        return self._rasgado is not None

    def rasgar_empezar(self):
        """La mano toca el disco: mpv se para y el sonido sale del mezclador propio, siguiendo a la mano."""
        if not self.cargado or self._rasgado is not None:
            return False
        self._cancelar_extras()
        try:
            disco = self._abrir_disco()
        except (OSError, EOFError, ValueError):
            return False
        pos = self.posicion()
        self._rasgado_sonaba = self.sonando
        self._rasgado = self.mesa.mezclador.agregar(MZ.Rasgado(disco, pos, ganancia=self._ganancia_canal))
        if self.sonando:
            self.sonando = False
            self._orden(lambda m: setattr(m, "pause", True), "pausa")
            self._anotar_transporte()
        with self._cerrojo:
            self._pos_parado = pos
        self.cambio.emit()
        return True

    def rasgar_mover(self, delta_segundos):
        """La mano se mueve `delta_segundos` de canción (negativo = hacia atrás)."""
        if self._rasgado is not None:
            self._rasgado.mover(delta_segundos)

    def rasgar_soltar(self):
        """La mano suelta el disco: si sonaba, sigue desde donde quedó (el mezclador cubre el arranque de mpv)."""
        r = self._rasgado
        if r is None:
            return
        self._rasgado = None
        pos = max(0.0, min(r.objetivo / r.disco.sr, self.duracion or r.objetivo / r.disco.sr))
        if self._rasgado_sonaba:
            retardo = self.mesa.retardo
            r.soltar(self.tasa, retardo + 0.03)
            destino = pos + retardo * self.tasa
            self.ir_a(destino, anotar=False)
            self.reproducir(True)
            if self.sync and self.mesa.otro(self).sonando:
                self._enganche_hasta = time.monotonic() + VENTANA_ENGANCHE   # vuelve a fase solo
        else:
            r.soltar(0.0, 0.01)
            self.ir_a(pos)
        if self._stems_pendiente and not self.sonando:
            ruta, self._stems_pendiente = self._stems_pendiente, None
            self._cambiar_archivo(ruta, True)
        self.cambio.emit()

    def jog_toque(self, pulsado):
        """El sensor de arriba de la rueda (en los controladores que lo tienen): con «vinilo», tocarla rasga."""
        self._toque_jog = bool(pulsado)
        if self.vinilo and pulsado:
            self.rasgar_empezar()
        elif not pulsado:
            self.rasgar_soltar()

    def jog_mover(self, pasos):
        """La rueda del controlador: si la mano está encima (vinilo), rasga; si no, empuja (como siempre)."""
        if self._rasgado is not None:
            self.rasgar_mover(pasos * MZ.SEG_POR_PASO_JOG)
        else:
            self.jog(pasos)

    # ------------------------------------------------------------ cierre
    def cerrar(self):
        self._t_barrido.stop()
        self._t_corr.stop()
        self._cancelar_extras()
        self._rasgado = None
        self._cerrar_disco()
        if self._ordenes is None:
            return
        listo = threading.Event()
        m = self.mpv

        def apagar():
            try:
                m.terminate()
            except Exception:  # noqa: BLE001
                pass
            listo.set()
        self._ordenes.acabar(apagar)
        listo.wait(1.5)
        self.mpv = None
        self._ordenes = None


# ================================================================ la mesa

class Mesa(QObject):
    cambio = Signal()

    def __init__(self, coleccion=None, opciones_mpv=None, padre=None, salida_mezclador=True):
        super().__init__(padre)
        self.col = coleccion
        self.grabadora = Grabadora()
        # scratch, giro hacia atrás y sampler (lo que mpv no puede hacer): ver platos_mezclador
        self.mezclador = MZ.Mezclador(self.grabadora, salida=salida_mezclador, padre=self)
        # opciones_mpv: None, un dict para los dos, o una función nombre -> dict (las pruebas capturan cada plato)
        self.platos = {n: Plato(n, self, opciones_mpv(n) if callable(opciones_mpv) else opciones_mpv, self)
                       for n in ("A", "B")}
        self.cruce = 0.5
        self.curva = "potencia"
        self.master = 0.85
        self.retardo = 0.08               # s que tarda en oírse un PLAY (la misma tarjeta para los dos; se aprende)
        self.perdida_salto = 0.025        # s que se pierden al saltar con la canción sonando (se aprende)
        self.historial_fase = {n: deque(maxlen=5) for n in self.platos}
        self.mediciones = []              # (instante, plato, error s) de cada revisión de fase (para medir)
        self._t_sync = QTimer(self)
        self._t_sync.setInterval(100)
        self._t_sync.setTimerType(Qt.PreciseTimer)
        self._t_sync.timeout.connect(self._revisar_sync)
        self._t_sync.start()
        self._ganancias()

    def otro(self, plato):
        return self.platos["B" if plato.nombre == "A" else "A"]

    # ------------------------------------------------------------ mezcla
    def ganancias(self):
        ga, gb = D.curva_cruce(self.cruce, self.curva)
        A, B = self.platos["A"], self.platos["B"]
        gA = D.ganancia_fader(A.fader) * ga * self.master
        gB = D.ganancia_fader(B.fader) * gb * self.master
        return gA, gB

    def _ganancias(self):
        gA, gB = self.ganancias()
        la, lb = D.techos(gA if self.platos["A"].cargado else 0.0, gB if self.platos["B"].cargado else 0.0)
        self.platos["A"].poner_ganancia(gA, la)
        self.platos["B"].poner_ganancia(gB, lb)
        self.cambio.emit()

    def fijar_fader(self, nombre, v):
        self.platos[nombre].fader = D.limitar(float(v), 0.0, 1.0)
        self._ganancias()

    def fijar_cruce(self, x):
        self.cruce = D.limitar(float(x), 0.0, 1.0)
        self._ganancias()

    def fijar_curva(self, curva):
        if curva in D.CURVAS:
            self.curva = curva
            self._ganancias()

    def fijar_master(self, v):
        self.master = D.limitar(float(v), 0.0, 1.0)
        self._ganancias()

    def _al_cargar(self, plato):
        self._ganancias()

    # ------------------------------------------------------------ cues guardados (por canción)
    def cues_guardados(self, pista):
        if self.col is None:
            return {}
        clave = str((pista or {}).get("clave") or "")
        return dict((self.col.estado("platos_cues", None) or {}).get(clave) or {})

    def puntos_guardados(self, pista):
        """Los 8 puntos rápidos de la canción ({índice: segundos}), compartidos con el teléfono (puntos_dj)."""
        if self.col is None:
            return {}
        return PDJ.a_hot(PDJ.leer(self.col, (pista or {}).get("clave")))

    def guardar_cues(self, plato):
        if self.col is None or not plato.pista:
            return
        clave = str(plato.pista.get("clave") or "")
        if not clave:
            return
        todo = dict(self.col.estado("platos_cues", None) or {})
        todo.pop(clave, None)
        todo[clave] = {"cue": round(plato.cue.punto, 4)}
        while len(todo) > 400:
            todo.pop(next(iter(todo)))
        self.col.guardar_estado("platos_cues", todo)
        nuevos = PDJ.de_hot(plato.hot)
        if nuevos != PDJ.leer(self.col, clave):
            PDJ.guardar(self.col, clave, nuevos)

    # ------------------------------------------------------------ SYNC
    def maestro_de(self, plato):
        o = self.otro(plato)
        return o if (o.cargado and o.rejilla.bpm > 0) else None

    def activar_sync(self, plato, si=True):
        if not si:
            plato.sync = False
            plato.cambio.emit()
            return True
        m = self.maestro_de(plato)
        if m is None or plato.rejilla.bpm <= 0:
            plato.aviso.emit("Para sincronizar, los dos platos necesitan una canción con el ritmo medido.")
            return False
        tasa = D.tasa_sync(m.bpm_efectivo(), plato.rejilla.bpm, D.RANGOS_PITCH[-1])
        if tasa is None:
            plato.aviso.emit("Los tempos están demasiado lejos (más de un 16 %): no se pueden igualar sin "
                             "deformar la canción.")
            return False
        m.sync = False
        plato.sync = True
        plato.fijar_tasa(tasa)
        if plato.sonando and m.sonando:
            self.alinear(plato, saltar=True)
        plato.cambio.emit()
        return True

    def maestro_cambio(self, maestro):
        """El maestro cambió de tempo: los que lo siguen, también."""
        o = self.otro(maestro)
        if o.sync and o.rejilla.bpm > 0 and maestro.rejilla.bpm > 0:
            tasa = D.tasa_sync(maestro.bpm_efectivo(), o.rejilla.bpm, D.RANGOS_PITCH[-1])
            if tasa is not None:
                o.fijar_tasa(tasa)

    def error_de(self, plato, ahora=None):
        """Error de fase (s de lo que se oye) del plato respecto al otro, o None."""
        m = self.otro(plato)
        if not (plato.cargado and m.cargado and plato.rejilla.bpm > 0 and m.rejilla.bpm > 0):
            return None
        ahora = time.monotonic() if ahora is None else ahora
        f = D.razon_tempo(m.rejilla.bpm, plato.rejilla.bpm)
        return D.error_fase_segundos(m.rejilla, m.posicion(ahora), plato.rejilla, plato.posicion(ahora),
                                     plato.tasa_base, 1.0 / f if f != 1 else 1.0)

    def alinear(self, plato, saltar=False):
        err = self.error_de(plato)
        if err is None:
            return
        if saltar and abs(err) > 0.03:
            plato.ir_a(plato.posicion() - err * plato.tasa_base)
        else:
            plato.corregir(D.correccion(err, VENTANA_CORRECCION))

    def espera_en_fase(self, plato, tolerancia=0.005):
        """Segundos hasta quitar la pausa a `plato` para que se oiga en fase con el otro, que suena.
        `plato` está parado, así que su adelanto de fase baja 1 s por segundo de espera; se busca la
        espera (≥ 0) con la que, al oírse (tras `retardo`), el adelanto sea 0 módulo su pulso.
        None si no aplica (el otro no suena o falta el ritmo)."""
        m = self.otro(plato)
        if not m.sonando or plato.sonando:
            return None
        err = self.error_de(plato)
        if err is None:
            return None
        pulso = plato.rejilla.periodo(plato._pos_parado) / max(0.2, plato.tasa)
        if pulso <= 0.05:
            return None
        espera = (err - self.retardo) % pulso
        if espera > pulso - tolerancia:       # ya pasó por un pelo: se arranca ahora (error ≤ tolerancia)
            espera = 0.0
        return espera

    def alinear_al_arrancar(self, plato):
        """Al darle PLAY en sync con el otro sonando: arranca ya en fase (se mueve lo justo el punto de salida)."""
        m = self.otro(plato)
        if not m.sonando:
            return
        err = self.error_de(plato)
        if err is not None:
            # y se adelanta lo que tarda en oírse el arranque (mientras tanto el otro sigue avanzando)
            destino = max(0.0, plato.posicion() - err * plato.tasa_base + self.retardo * plato.tasa)
            plato.ir_a(destino, anotar=False)

    def _revisar_sync(self):
        ahora = time.monotonic()
        for p in self.platos.values():
            if not (p.sync and p.sonando and self.otro(p).sonando):
                self.historial_fase[p.nombre].clear()
                continue
            if p.bucle or self.otro(p).bucle or p.corrigiendo or ahora - p._ancla[0] < 0.6:
                continue
            err = self.error_de(p, ahora)
            if err is None:
                continue
            self.mediciones.append((ahora, p.nombre, err))
            del self.mediciones[:-5000]
            h = self.historial_fase[p.nombre]
            h.append(err)
            if len(h) >= 3:
                med = statistics.median(h)
                if p._comp_salto is not None:
                    # lo que quedó tras el último salto dice cuánto costó saltar: se aprende
                    perdida = p._comp_salto - med / max(p.tasa, 1e-6)
                    self.perdida_salto = D.limitar(0.5 * self.perdida_salto + 0.5 * perdida, 0.0, 0.15)
                    p._comp_salto = None
                if abs(med) > SALTO_ENGANCHE and ahora < p._enganche_hasta \
                        and p._saltos_arranque < SALTOS_ENGANCHE:
                    # recién arrancado y lejos: salto de fase compensado; después, empujones finos
                    p._saltos_arranque += 1
                    p.saltos_enganche += 1
                    p._comp_salto = self.perdida_salto
                    p.ir_a(p.posicion(ahora) - med * p.tasa_base + self.perdida_salto * p.tasa, anotar=False)
                    h.clear()
                    continue
                if abs(med) > UMBRAL_FASE:
                    # siempre ≤ 2 %: con empujones del 5 % se probó (02/12) y la fase llegó a oscilar ±150 ms
                    # (mpv tarda en aplicar el cambio de velocidad y la medida se pasa de largo)
                    p.corregir(D.correccion(med, VENTANA_CORRECCION))
                    h.clear()

    # ------------------------------------------------------------ grabar
    def empezar_grabacion(self):
        self.grabadora.empezar(self)

    def parar_grabacion(self):
        return self.grabadora.parar()

    def cerrar(self):
        self._t_sync.stop()
        self.grabadora.parar()
        for p in self.platos.values():
            p.cerrar()
        self.mezclador.cerrar()
