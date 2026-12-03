# -*- coding: utf-8 -*-
"""Modo ensayo: practicar una canción. Tempo sin cambiar el tono, tono sin cambiar el tempo, bucle A–B sobre la
forma de onda (con cuenta previa y metrónomo si se conoce el BPM) y un mezclador de partes (voz, batería, bajo y
resto) con silencio y solo.

- `ControlEnsayo` (sin widgets) habla con el reproductor: su tramo de filtros «@ensayo» (`fijar_ensayo`), los
  cambios al momento con `af-command`, el bucle de mpv (`ab-loop-a/b`), la velocidad y la separación en partes
  (`separacion.Tarea`). Al salir de la pantalla todo vuelve a sonar como siempre.
- `PaginaEnsayo` es la pantalla. Atajos: Espacio (reproducir/pausar), [ y ] (poner A y B), L (repetir el
  tramo), + y − (tempo; con Mayús, de 1 en 1), RePág/AvPág (tono), ← y → (±5 s), Inicio (ir a A), 1–4 (silenciar
  una parte) y Mayús+1–4 (solo).
"""

import os
import time

import shiboken6
from PySide6.QtCore import QObject, QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QFont, QLinearGradient, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import (QComboBox, QFrame, QGridLayout, QHBoxLayout, QLabel, QProgressBar, QPushButton,
                               QSizePolicy, QSlider, QVBoxLayout, QWidget)

from .. import ensayo_audio as EA
from .. import separacion
from .estilos import C

try:                                          # solo Windows; en otro sistema el clic no suena
    import winsound
except ImportError:  # pragma: no cover
    winsound = None

ATAJOS = ("Espacio reproducir · [ ] poner A y B · L repetir tramo · + − tempo (Mayús: fino) · "
          "RePág AvPág tono · ← → 5 s · Inicio ir a A · 1–4 silenciar · Mayús+1–4 solo")
VUELTAS = ((0, "Sin fin"), (2, "2 vueltas"), (4, "4 vueltas"), (8, "8 vueltas"), (16, "16 vueltas"))
EMPUJE_S, EMPUJE_GRANDE_S = 0.05, 0.5


# ======================================================================== control (sin widgets)

class ControlEnsayo(QObject):
    cambio = Signal()                       # algo cambió: repintar
    progreso = Signal(float, str)           # separación en marcha
    separada = Signal(object, object)       # (Separacion | None, error | None), desde el hilo de la tarea
    aviso = Signal(str)
    onda_lista = Signal(object)             # (picos, duración) o None

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.r = ctx.reproductor
        self.mezcla = EA.Mezcla()
        self.tono = 0
        self.tempo = 100
        self.bucle = EA.Bucle()
        self.bucle_activo = False
        self.cuenta_previa = False
        self.metronomo = False
        self.separacion = None
        self.tarea = None
        self.progreso_sep = None             # (fracción, texto) mientras separa
        self.pista = None
        self.activo = False
        self._vel_antes = 1.0
        self._enviado = None
        self._sonando_partes = False
        self._pos_antes = None
        self._contando = []
        self._ultimo_clic = None
        self._clics = {}
        self.sonar = self._sonar_winsound    # se cambia en las pruebas
        self._t_metro = QTimer(self)
        self._t_metro.setInterval(8)
        self._t_metro.setTimerType(Qt.PreciseTimer)
        self._t_metro.timeout.connect(self._tic_metronomo)
        self.separada.connect(self._al_separar)
        self.progreso.connect(self._al_progreso)
        self.r.pista_cambio.connect(self._al_pista)
        self.r.posicion_cambio.connect(self._al_posicion)
        self.r.estado_cambio.connect(self._al_estado)

    # ------------------------------------------------------------ entrar y salir
    def entrar(self):
        self.activo = True
        self._vel_antes = float(getattr(self.r, "velocidad", 1.0) or 1.0)
        self.tempo = EA.tempo_de(self._vel_antes)
        self._preparar_pista(self.r.actual)
        self._fijar_velocidad()
        if self.metronomo:
            self._t_metro.start()

    def salir(self):
        if not self.activo:
            return
        self.activo = False
        self._cancelar_cuenta()
        self._t_metro.stop()
        if self.tarea is not None and self.tarea.activa:
            self.tarea.cancelar()
        self.bucle_activo = False
        self._poner_ab()
        f = getattr(self.r, "fijar_ensayo", None)
        if f is not None:
            f(None, recargar=self._sonando_partes)
        self._sonando_partes = False
        self._enviado = None
        if abs(float(getattr(self.r, "velocidad", 1.0) or 1.0) - self._vel_antes) > 1e-6:
            self.r.fijar_velocidad(self._vel_antes, guardar=False)

    def _preparar_pista(self, pista):
        self.pista = pista
        self.bucle = EA.Bucle(float((pista or {}).get("duracion") or getattr(self.r, "_duracion", 0) or 0))
        self.bucle_activo = False
        self.progreso_sep = None
        self.separacion = None
        if pista is not None:
            try:
                self.separacion = separacion.buscar_en_cache(pista)
            except OSError:
                self.separacion = None
        self._aplicar(recargar=self.puede_partes() and not self._sonando_partes)
        self._poner_ab()
        self.cambio.emit()
        self.pedir_onda()

    def _al_pista(self, pista):
        if not self.activo or pista is self.pista:
            return
        if self.tarea is not None and self.tarea.activa:
            self.tarea.cancelar()
        self._cancelar_cuenta()
        self._sonando_partes = False          # la otra canción ya no es el archivo de partes
        self._enviado = None
        self._preparar_pista(pista)

    # ------------------------------------------------------------ partes, tono y tempo
    def puede_partes(self):
        """¿Suenan las partes separadas? (hay separación y el reproductor está en solo audio)."""
        return self.separacion is not None and getattr(self.r, "modo", "audio") == "audio"

    def ganancias(self):
        return self.mezcla.ganancias()

    def _filtros(self):
        g = self.ganancias()
        return EA.filtro_al_momento(g, self.tono), EA.filtro_separado(g, self.tono)

    def _estado(self):
        return (self.ganancias(), self.tono, self.puede_partes())

    def _aplicar(self, recargar=False):
        if not self.activo or self.pista is None:
            return
        af, af_partes = self._filtros()
        archivo = self.separacion.archivo if self.separacion is not None else None
        f = getattr(self.r, "fijar_ensayo", None)
        if f is None:
            return
        f(self.pista, af, af_partes, archivo, recargar=recargar)
        self._sonando_partes = self.puede_partes()
        self._enviado = self._estado()

    def _cambiar(self):
        """Lleva al reproductor lo que se tocó: con af-command si se puede (sin cortes), o rehaciendo la cadena."""
        if not self.activo or self.pista is None:
            self.cambio.emit()
            return
        nuevo = self._estado()
        ordenes = None
        if self._enviado is not None and self._enviado[2] == nuevo[2]:
            ordenes = EA.ordenes_cambio(self._enviado[:2], nuevo[:2], nuevo[2])
        if ordenes is None:
            self._aplicar()
        else:
            m = self.r.motor_actual() if hasattr(self.r, "motor_actual") else None
            for orden in ordenes:
                if m is not None:
                    m.orden(lambda mpv, o=orden: mpv.command("af-command", EA.ETIQUETA, *o), f"ensayo-{orden[2]}")
            af, af_partes = self._filtros()
            archivo = self.separacion.archivo if self.separacion is not None else None
            self.r.fijar_ensayo(self.pista, af, af_partes, archivo, aplicar=False)   # para cuando se rehaga
            self._enviado = nuevo
        self.cambio.emit()

    def poner_volumen(self, parte, v):
        self.mezcla.poner_volumen(parte, v)
        self._cambiar()

    def alternar_silencio(self, parte):
        self.mezcla.alternar_silencio(parte)
        self._cambiar()

    def alternar_solo(self, parte):
        self.mezcla.alternar_solo(parte)
        self._cambiar()

    def quitar(self, parte):
        self.mezcla.quitar(parte)
        self._cambiar()

    def todo_normal(self):
        self.mezcla.reiniciar()
        self._cambiar()

    def poner_tono(self, n):
        n = EA.tono_valido(n)
        if n != self.tono:
            self.tono = n
            self._cambiar()

    def poner_tempo(self, pct):
        pct = EA.tempo_valido(pct)
        if pct != self.tempo:
            self.tempo = pct
            self._fijar_velocidad()
        self.cambio.emit()

    def _fijar_velocidad(self):
        if not self.activo:
            return
        v = EA.velocidad_de(self.tempo)
        if abs(float(getattr(self.r, "velocidad", 1.0) or 1.0) - v) > 1e-6:
            self.r.fijar_velocidad(v, guardar=False)

    def parte_disponible(self, parte):
        """La batería solo se puede tocar con las partes separadas."""
        return parte != "bateria" or self.puede_partes()

    # ------------------------------------------------------------ posición y bucle A–B
    def duracion(self):
        d = float(getattr(self.r, "_duracion", 0) or 0) or float((self.pista or {}).get("duracion") or 0)
        if d and d != self.bucle.duracion:
            self.bucle.duracion = d
        return d

    def posicion(self):
        m = self.r.motor_actual() if hasattr(self.r, "motor_actual") else None
        try:
            if m is not None and getattr(m, "fuente", None):
                return float(m.posicion_actual())
        except Exception:  # noqa: BLE001
            pass
        return float(getattr(self.r, "_posicion", 0.0) or 0.0)

    def _poner_ab(self):
        m = self.r.motor_actual() if hasattr(self.r, "motor_actual") else None
        if m is None:
            return
        if self.activo and self.bucle_activo and self.bucle.listo:
            a, b = round(self.bucle.a, 3), round(self.bucle.b, 3)
        else:
            a = b = "no"

        def hacer(mpv):
            mpv["ab-loop-a"] = a
            mpv["ab-loop-b"] = b
        m.orden(hacer, "ensayo-ab")

    def poner_a(self, t=None):
        self.bucle.poner_a(self.posicion() if t is None else t)
        self._bucle_cambio()

    def poner_b(self, t=None):
        self.bucle.poner_b(self.posicion() if t is None else t)
        if self.bucle.listo:
            self.bucle_activo = True
        self._bucle_cambio()

    def poner_tramo(self, a, b):
        if self.bucle.poner_tramo(a, b):
            self.bucle_activo = True
        self._bucle_cambio()

    def empujar(self, cual, s):
        self.bucle.empujar(cual, s)
        self._bucle_cambio()

    def alternar_bucle(self):
        if not self.bucle.listo:
            self.aviso.emit("Marca primero el tramo: A con [ y B con ] (o arrastra sobre la onda)")
            self.bucle_activo = False
        else:
            self.bucle_activo = not self.bucle_activo
            self.bucle.hechas = 0
        self._bucle_cambio()

    def limpiar_bucle(self):
        self.bucle.limpiar()
        self.bucle_activo = False
        self._bucle_cambio()

    def poner_vueltas(self, n):
        self.bucle.vueltas = max(0, int(n))
        self.bucle.hechas = 0
        self.cambio.emit()

    def _bucle_cambio(self):
        self._poner_ab()
        self.cambio.emit()

    def ir_a_a(self):
        if self.bucle.a is not None:
            self.r.buscar(self.bucle.a)

    def _al_posicion(self, t):
        if not self.activo:
            return
        antes, self._pos_antes = self._pos_antes, float(t)
        if not self.bucle_activo:
            return
        r = self.bucle.al_avanzar(antes, float(t))
        if r == "fin":
            self.bucle_activo = False
            self._poner_ab()
            self.aviso.emit(f"Listo: {self.bucle.vueltas} vueltas")
            self.bucle.hechas = 0
            self.cambio.emit()
        elif r == "vuelta":
            self.cambio.emit()

    def _al_estado(self, estado):
        if self.activo and estado == "sonando":
            self._poner_ab()                  # tras volver a abrir la canción (partes) el bucle sigue

    # ------------------------------------------------------------ pulso: cuenta previa y metrónomo
    def pulso(self):
        pista = self.pista
        if pista is None:
            return None
        an = None
        f = getattr(self.r, "_analisis_de", None)
        try:
            if f is not None:
                an = f(pista)
            else:
                from .. import analisis_audio
                an = analisis_audio.analisis_guardado(self.r.coleccion, pista)
        except Exception:  # noqa: BLE001
            an = None
        p = EA.pulso_de(an)
        if p is None:
            return None
        uno = float((an or {}).get("uno") or p[1])
        return p[0], p[1], uno

    def alternar_cuenta_previa(self):
        self.cuenta_previa = not self.cuenta_previa
        self.cambio.emit()

    def alternar_metronomo(self):
        self.metronomo = not self.metronomo
        if self.metronomo and self.activo:
            self._ultimo_clic = None
            self._t_metro.start()
        else:
            self._t_metro.stop()
        self.cambio.emit()

    def reproducir_pausar(self):
        """Espacio: con «Cuenta previa» y la música en pausa, cuenta cuatro tiempos y entra (en A si hay bucle)."""
        if self._contando:
            self._cancelar_cuenta()
            return
        estado = getattr(self.r, "estado", "")
        if estado != "sonando" and self.cuenta_previa and self.pulso() is not None:
            self.contar_y_entrar()
            return
        self.r.alternar()

    def contar_y_entrar(self):
        p = self.pulso()
        if p is None:
            self.r.alternar()
            return
        bpm, _fase, _uno = p
        if self.bucle_activo and self.bucle.listo:
            self.r.buscar(self.bucle.a)
        if getattr(self.r, "estado", "") == "sonando":
            self.r.pausar()
        clics = EA.cuenta_previa(bpm, EA.velocidad_de(self.tempo), 4)
        paso = EA.intervalo_s(bpm, EA.velocidad_de(self.tempo))
        self._cancelar_cuenta()
        for i, t in enumerate(clics):
            tm = QTimer(self)
            tm.setSingleShot(True)
            tm.setTimerType(Qt.PreciseTimer)
            tm.timeout.connect(lambda i=i: self.sonar(i == 0))
            tm.start(int(t * 1000))
            self._contando.append(tm)
        fin = QTimer(self)
        fin.setSingleShot(True)
        fin.setTimerType(Qt.PreciseTimer)
        fin.timeout.connect(self._entrar_tras_cuenta)
        fin.start(int(len(clics) * paso * 1000))
        self._contando.append(fin)
        self.cambio.emit()

    def _entrar_tras_cuenta(self):
        self._contando = []
        self._ultimo_clic = None
        self.r.reanudar()
        self.cambio.emit()

    def _cancelar_cuenta(self):
        for tm in self._contando:
            tm.stop()
        self._contando = []

    @property
    def contando(self):
        return bool(self._contando)

    def _tic_metronomo(self):
        if not self.activo or not self.metronomo:
            return
        if getattr(self.r, "estado", "") != "sonando" or self._contando:
            self._ultimo_clic = None
            return
        p = self.pulso()
        if p is None:
            return
        bpm, fase, uno = p
        ahora = self.posicion() + 0.03 * EA.velocidad_de(self.tempo)     # el clic tarda un poco en sonar
        previo = EA.tiempo_anterior(ahora, bpm, fase)             # el último tiempo que ya llegó
        if self._ultimo_clic is None or abs(ahora - self._ultimo_clic) > 2.0:
            self._ultimo_clic = previo                             # al empezar o tras un salto no suena el viejo
            return
        if previo > self._ultimo_clic + 1e-3 and ahora - previo < 0.06:
            self._ultimo_clic = previo
            self.sonar(EA.es_primero_del_compas(previo, bpm, uno))

    def _ruta_clic(self, agudo):
        if agudo not in self._clics:
            from ..config import carpeta_datos
            ruta = os.path.join(str(carpeta_datos()), "ensayo", "clic_uno.wav" if agudo else "clic.wav")
            if not os.path.exists(ruta):
                EA.escribir_clic(ruta, agudo)
            self._clics[agudo] = ruta
        return self._clics[agudo]

    def _sonar_winsound(self, agudo=False):
        if winsound is None:
            return
        try:
            winsound.PlaySound(self._ruta_clic(agudo),
                               winsound.SND_FILENAME | winsound.SND_ASYNC | winsound.SND_NODEFAULT)
        except Exception:  # noqa: BLE001
            pass

    # ------------------------------------------------------------ separar en partes
    def separando(self):
        return self.tarea is not None and self.tarea.activa

    def separar(self):
        if self.pista is None or self.separando():
            return
        if self.separacion is not None:
            return
        objetivo = None
        f = getattr(self.r, "fuente_sonando", None)
        sonando = f() if f is not None else None
        if sonando and sonando[0] == "audio" and sonando[1] and not self._sonando_partes:
            objetivo = sonando[1]                # el mismo audio que suena: las partes quedan a tiempo
        if objetivo is None:
            objetivo = self.pista
        clave = separacion.clave_de(self.pista)
        if not clave:
            self.aviso.emit("Esta canción no se puede separar")
            return
        self.progreso_sep = (0.0, "Preparando…")
        self.tarea = separacion.Tarea(
            objetivo, al_progreso=lambda fr, tx: self.progreso.emit(float(fr), str(tx)),
            al_terminar=lambda s, e: self.separada.emit(s, e), clave=clave,
            duracion=float(self.pista.get("duracion") or self.duracion() or 0),
            coleccion=getattr(self.r, "coleccion", None), ajustes=getattr(self.ctx, "ajustes", None))
        self.tarea.pista = self.pista
        self.tarea.empezar()
        self.cambio.emit()

    def cancelar_separacion(self):
        if self.separando():
            self.tarea.cancelar()

    def _al_progreso(self, f, texto):
        if self.separando():
            self.progreso_sep = (f, texto)
            self.cambio.emit()

    def _al_separar(self, sep, error):
        tarea = self.tarea
        self.progreso_sep = None
        if tarea is None:
            return
        if sep is not None and getattr(tarea, "pista", None) is self.pista and self.activo:
            self.separacion = sep
            self._aplicar(recargar=self.puede_partes())
            self.aviso.emit("Partes listas: ya puedes quitar la batería")
        elif isinstance(error, separacion.Cancelado):
            pass
        elif error is not None:
            self.aviso.emit(str(error) or "No se pudo separar")
        self.cambio.emit()

    # ------------------------------------------------------------ forma de onda
    def pedir_onda(self):
        pista = self.pista
        if pista is None:
            return
        cache = self.__dict__.setdefault("_ondas", {})
        clave = separacion.clave_de(pista)
        if clave in cache:
            self.onda_lista.emit(cache[clave])
            return
        origen, cab = None, {}
        f = getattr(self.r, "fuente_sonando", None)
        sonando = f() if f is not None else None
        if sonando and sonando[1]:
            fu = sonando[1]
            origen = fu.get("archivo") or fu.get("audio_url") or fu.get("url")
            cab = dict(fu.get("cabeceras") or {})
        elif pista.get("archivo") and os.path.exists(pista["archivo"]):
            origen = pista["archivo"]
        if not origen:
            self.onda_lista.emit(None)
            return
        from ..hilos import en_segundo_plano

        def listo(res, clave=clave, pista=pista):
            if res:
                cache[clave] = res
            if pista is self.pista:
                self.onda_lista.emit(res)
        en_segundo_plano(EA.forma_de_onda, origen, cab, ok=listo, error=lambda _e: None, dueno=self, lento=False)


# ======================================================================== forma de onda con el tramo A–B

class OndaEnsayo(QWidget):
    buscar = Signal(float)
    tramo = Signal(float, float)
    mover = Signal(str, float)              # ("a"|"b", segundo)

    def __init__(self, padre=None):
        super().__init__(padre)
        self.picos = []
        self.duracion = 0.0
        self.pos = 0.0
        self.a = self.b = None
        self.bucle_activo = False
        self.tiempos = []                   # (segundo, es_uno) de los tiempos a dibujar
        self.texto_vacio = "Dibujando la canción…"
        self._arrastre = None
        self.setMinimumHeight(140)
        self.setMouseTracking(True)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setAccessibleName("Forma de onda: clic para ir, arrastra para marcar el tramo A–B")

    def _x(self, t):
        return 12 + (self.width() - 24) * (t / self.duracion if self.duracion > 0 else 0.0)

    def _t(self, x):
        if self.duracion <= 0:
            return 0.0
        return max(0.0, min(self.duracion, (x - 12) / max(1.0, self.width() - 24) * self.duracion))

    def mousePressEvent(self, e):
        if e.button() != Qt.LeftButton or self.duracion <= 0:
            return
        x = e.position().x()
        for cual, t in (("a", self.a), ("b", self.b)):
            if t is not None and abs(self._x(t) - x) <= 8:
                self._arrastre = ("borde", cual, x)
                return
        self._arrastre = ("nuevo", self._t(x), x)

    def mouseMoveEvent(self, e):
        x = e.position().x()
        if self._arrastre is None:
            cerca = any(t is not None and abs(self._x(t) - x) <= 8 for t in (self.a, self.b))
            self.setCursor(Qt.SizeHorCursor if cerca else Qt.PointingHandCursor)
            return
        tipo, dato, x0 = self._arrastre
        if tipo == "borde":
            self.mover.emit(dato, self._t(x))
        elif abs(x - x0) > 4:
            self._arrastre = ("tramo", dato, x0)
            self._previa = (dato, self._t(x))
            self.update()
        if self._arrastre[0] == "tramo":
            self._previa = (self._arrastre[1], self._t(x))
            self.update()

    def mouseReleaseEvent(self, e):
        if self._arrastre is None:
            return
        tipo, dato, _x0 = self._arrastre
        self._arrastre = None
        if tipo == "nuevo":
            self.buscar.emit(dato)
        elif tipo == "tramo":
            a, b = getattr(self, "_previa", (dato, dato))
            self._previa = None
            self.tramo.emit(min(a, b), max(a, b))
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        r = QRectF(0, 0, self.width(), self.height())
        camino = QPainterPath()
        camino.addRoundedRect(r, 14, 14)
        p.fillPath(camino, QColor(C["superficie"]))
        acento = QColor(C["acento"])
        medio = self.height() / 2
        alto = self.height() / 2 - 14
        # tramo A–B
        previa = getattr(self, "_previa", None)
        tramo = previa if previa else ((self.a, self.b) if self.a is not None and self.b is not None else None)
        if tramo and self.duracion > 0:
            xa, xb = sorted((self._x(tramo[0]), self._x(tramo[1])))
            c = QColor(acento)
            c.setAlpha(60 if (self.bucle_activo or previa) else 30)
            p.fillRect(QRectF(xa, 6, xb - xa, self.height() - 12), c)
        # tiempos (metrónomo)
        if self.tiempos and self.duracion > 0:
            for t, uno in self.tiempos:
                x = self._x(t)
                c = QColor(C["texto3"])
                c.setAlpha(90 if uno else 35)
                p.setPen(QPen(c, 1))
                p.drawLine(QPointF(x, 8), QPointF(x, 8 + (10 if uno else 5)))
        # la onda
        if self.picos and self.duracion > 0:
            n = len(self.picos)
            ancho = max(1.0, self.width() - 24)
            columnas = int(ancho / 3)
            hecho = self._x(self.pos)
            for i in range(columnas):
                a = int(i * n / columnas)
                b = max(a + 1, int((i + 1) * n / columnas))
                v = max(self.picos[a:b])
                x = 12 + i * 3
                h = max(1.5, v * alto)
                c = QColor(acento) if x <= hecho else QColor(C["texto3"])
                if x > hecho:
                    c.setAlpha(150)
                p.fillRect(QRectF(x, medio - h, 2, 2 * h), c)
        else:
            p.setPen(QColor(C["texto3"]))
            f = QFont("Segoe UI")
            f.setPixelSize(13)
            p.setFont(f)
            p.drawText(r, Qt.AlignCenter, self.texto_vacio)
        # marcas A y B
        f = QFont("Segoe UI")
        f.setPixelSize(12)
        f.setWeight(QFont.Black)
        p.setFont(f)
        for letra, t in (("A", self.a), ("B", self.b)):
            if t is None or self.duracion <= 0:
                continue
            x = self._x(t)
            p.setPen(QPen(acento, 2))
            p.drawLine(QPointF(x, 6), QPointF(x, self.height() - 6))
            etiqueta = QRectF(x - 10, self.height() - 26, 20, 20)
            p.setBrush(acento)
            p.setPen(Qt.NoPen)
            p.drawRoundedRect(etiqueta, 6, 6)
            p.setPen(QColor(C["acento_texto"]))
            p.drawText(etiqueta, Qt.AlignCenter, letra)
        # cabezal
        if self.duracion > 0:
            x = self._x(self.pos)
            p.setPen(QPen(QColor(C["texto"]), 2))
            p.drawLine(QPointF(x, 4), QPointF(x, self.height() - 4))
        p.end()


# ======================================================================== piezas de la pantalla

def _qss():
    return f"""
    QWidget#ensayo {{ background:{C['panel']}; }}
    QFrame#tarjeta {{ background:{C['superficie']}; border-radius:14px; }}
    QLabel {{ color:{C['texto']}; background:transparent; }}
    QLabel#titulo {{ font-size:24px; font-weight:900; }}
    QLabel#sub {{ color:{C['texto2']}; font-size:13px; font-weight:600; }}
    QLabel#cab {{ color:{C['texto2']}; font-size:12px; font-weight:800; letter-spacing:1px; }}
    QLabel#grande {{ font-size:30px; font-weight:900; }}
    QLabel#ayuda {{ color:{C['texto3']}; font-size:12px; }}
    QPushButton {{ border:none; border-radius:10px; padding:7px 12px; font-size:13px; font-weight:800;
                  color:{C['texto']}; background:{C['superficie3']}; }}
    QPushButton:hover {{ background:{C['borde_claro']}; }}
    QPushButton:checked {{ background:{C['acento']}; color:{C['acento_texto']}; }}
    QPushButton:disabled {{ color:{C['texto3']}; background:{C['superficie2']}; }}
    QPushButton#principal {{ background:{C['acento']}; color:{C['acento_texto']}; }}
    QPushButton#principal:hover {{ background:{C['acento_alto']}; }}
    QPushButton#redondo {{ border-radius:28px; font-size:20px; background:{C['acento']}; color:{C['acento_texto']}; }}
    QSlider::groove:horizontal {{ height:6px; border-radius:3px; background:{C['superficie3']}; }}
    QSlider::sub-page:horizontal {{ border-radius:3px; background:{C['acento']}; }}
    QSlider::handle:horizontal {{ width:18px; height:18px; margin:-6px 0; border-radius:9px; background:{C['texto']}; }}
    QSlider::groove:vertical {{ width:6px; border-radius:3px; background:{C['superficie3']}; }}
    QSlider::add-page:vertical {{ border-radius:3px; background:{C['acento']}; }}
    QSlider::handle:vertical {{ width:18px; height:18px; margin:0 -6px; border-radius:9px; background:{C['texto']}; }}
    QSlider::add-page:vertical:disabled {{ background:{C['superficie3']}; }}
    QComboBox {{ border:none; border-radius:10px; padding:6px 10px; font-size:13px; font-weight:700;
                color:{C['texto']}; background:{C['superficie3']}; }}
    QProgressBar {{ border:none; border-radius:5px; background:{C['superficie3']}; height:10px; }}
    QProgressBar::chunk {{ border-radius:5px; background:{C['acento']}; }}
    """


def _boton(texto, ayuda="", marcable=False, nombre=None, al_pulsar=None, minimo=0):
    b = QPushButton(texto)
    b.setCheckable(marcable)
    b.setCursor(Qt.PointingHandCursor)
    b.setFocusPolicy(Qt.NoFocus)
    if ayuda:
        b.setToolTip(ayuda)
        b.setAccessibleName(ayuda)
    if nombre:
        b.setObjectName(nombre)
    if minimo:
        b.setMinimumWidth(minimo)
    if al_pulsar is not None:
        b.clicked.connect(lambda _m=False: al_pulsar())
    return b


def _etiqueta(texto, nombre=None):
    e = QLabel(texto)
    if nombre:
        e.setObjectName(nombre)
    return e


def _tarjeta(titulo):
    t = QFrame()
    t.setObjectName("tarjeta")
    v = QVBoxLayout(t)
    v.setContentsMargins(16, 14, 16, 14)
    v.setSpacing(10)
    v.addWidget(_etiqueta(titulo.upper(), "cab"))
    return t, v


class TiraParte(QWidget):
    """Una parte del mezclador: nombre, volumen (vertical), Silenciar y Solo."""

    def __init__(self, parte, control, padre=None):
        super().__init__(padre)
        self.parte = parte
        self.control = control
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(6)
        self.nombre = _etiqueta(EA.NOMBRES[parte])
        self.nombre.setAlignment(Qt.AlignCenter)
        self.nombre.setStyleSheet("font-size:14px;font-weight:800;")
        v.addWidget(self.nombre)
        self.vol = QSlider(Qt.Vertical)
        self.vol.setRange(0, 100)
        self.vol.setValue(100)
        self.vol.setMinimumHeight(96)
        self.vol.setFocusPolicy(Qt.NoFocus)
        self.vol.setAccessibleName(f"Volumen de {EA.NOMBRES[parte]}")
        self.vol.valueChanged.connect(lambda n: control.poner_volumen(parte, n / 100.0))
        v.addWidget(self.vol, 1, Qt.AlignHCenter)
        n = EA.PARTES.index(parte) + 1
        fila = QHBoxLayout()
        fila.setSpacing(4)
        self.bt_silencio = _boton("M", f"Silenciar {EA.NOMBRES[parte].lower()} ({n})", True,
                                  al_pulsar=lambda: control.alternar_silencio(parte))
        self.bt_solo = _boton("S", f"Solo {EA.NOMBRES[parte].lower()} (Mayús+{n})", True,
                              al_pulsar=lambda: control.alternar_solo(parte))
        for b in (self.bt_silencio, self.bt_solo):
            b.setFixedSize(38, 32)
            fila.addWidget(b)
        v.addLayout(fila)

    def pintar(self):
        m = self.control.mezcla
        disponible = self.control.parte_disponible(self.parte)
        self.setEnabled(disponible)
        self.vol.blockSignals(True)
        self.vol.setValue(int(round(m.volumen[self.parte] * 100)))
        self.vol.blockSignals(False)
        self.bt_silencio.setChecked(m.silencio[self.parte])
        self.bt_solo.setChecked(m.solo[self.parte])
        suena = self.control.ganancias()[self.parte] > 0
        # callada (por M o por el solo de otra): la barra se apaga, el volumen elegido se conserva
        self.vol.setStyleSheet("" if suena else f"QSlider::add-page:vertical{{background:{C['borde_claro']};}}")
        self.nombre.setStyleSheet("font-size:14px;font-weight:800;" + ("" if suena else f"color:{C['texto3']};"))
        if not disponible:
            self.setToolTip("Para quitar la batería hay que separar las partes (botón «Separar partes»)")
        else:
            self.setToolTip("")


# ======================================================================== la pantalla

class PaginaEnsayo(QWidget):
    volver = Signal()

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.r = ctx.reproductor
        self.setObjectName("ensayo")
        self.setAttribute(Qt.WA_StyledBackground, True)
        self.setFocusPolicy(Qt.StrongFocus)
        self.control = ControlEnsayo(ctx, self)
        self.control.cambio.connect(self.pintar)
        self.control.aviso.connect(self._aviso)
        self.control.onda_lista.connect(self._al_onda)
        self._construir()
        self.r.pista_cambio.connect(self._al_pista_textos)
        self.r.posicion_cambio.connect(self._al_posicion)
        self.r.estado_cambio.connect(self._al_estado)
        self._reloj = QTimer(self)                     # el cabezal se mueve suave entre avisos del reproductor
        self._reloj.setInterval(50)
        self._reloj.timeout.connect(self._tic)
        self.setStyleSheet(_qss())

    # ------------------------------------------------------------ construir
    def _construir(self):
        raiz = QVBoxLayout(self)
        raiz.setContentsMargins(28, 22, 28, 20)
        raiz.setSpacing(14)

        cab = QHBoxLayout()
        cab.setSpacing(12)
        textos = QVBoxLayout()
        textos.setSpacing(2)
        textos.addWidget(_etiqueta("Modo ensayo", "titulo"))
        self.et_cancion = _etiqueta("", "sub")
        textos.addWidget(self.et_cancion)
        cab.addLayout(textos, 1)
        self.bt_volver = _boton("Volver  (Esc)", "Volver al reproductor (Esc)", al_pulsar=self.volver.emit)
        cab.addWidget(self.bt_volver, 0, Qt.AlignTop)
        raiz.addLayout(cab)

        self.onda = OndaEnsayo()
        self.onda.buscar.connect(self.r.buscar)
        self.onda.tramo.connect(self.control.poner_tramo)
        self.onda.mover.connect(self._mover_borde)
        raiz.addWidget(self.onda, 0)

        trans = QHBoxLayout()
        trans.setSpacing(10)
        self.et_tiempo = _etiqueta("0:00,0 / 0:00,0", "sub")
        self.et_tiempo.setMinimumWidth(150)
        trans.addWidget(self.et_tiempo)
        trans.addStretch(1)
        self.bt_ir_a = _boton("Ir a A", "Volver al punto A (Inicio)", al_pulsar=self.control.ir_a_a)
        self.bt_menos5 = _boton("−5 s", "Atrás 5 segundos (←)", al_pulsar=lambda: self._saltar(-5))
        self.bt_play = _boton("▶", "Reproducir / pausar (Espacio)", nombre="redondo",
                              al_pulsar=self.control.reproducir_pausar)
        self.bt_play.setFixedSize(56, 56)
        self.bt_mas5 = _boton("+5 s", "Adelante 5 segundos (→)", al_pulsar=lambda: self._saltar(5))
        for b in (self.bt_ir_a, self.bt_menos5, self.bt_play, self.bt_mas5):
            trans.addWidget(b, 0, Qt.AlignVCenter)
        trans.addStretch(1)
        self.et_bucle = _etiqueta("Sin bucle", "sub")
        self.et_bucle.setMinimumWidth(150)
        self.et_bucle.setAlignment(Qt.AlignRight | Qt.AlignVCenter)
        trans.addWidget(self.et_bucle)
        raiz.addLayout(trans)

        rejilla = QGridLayout()
        rejilla.setHorizontalSpacing(14)
        rejilla.setVerticalSpacing(14)
        rejilla.addWidget(self._tarjeta_tempo(), 0, 0)
        rejilla.addWidget(self._tarjeta_tono(), 1, 0)
        rejilla.addWidget(self._tarjeta_bucle(), 0, 1, 2, 1)
        rejilla.addWidget(self._tarjeta_partes(), 0, 2, 2, 1)
        rejilla.setColumnStretch(0, 3)
        rejilla.setColumnStretch(1, 3)
        rejilla.setColumnStretch(2, 4)
        raiz.addLayout(rejilla, 1)

        self.et_atajos = _etiqueta(ATAJOS, "ayuda")
        self.et_atajos.setWordWrap(True)
        raiz.addWidget(self.et_atajos)
        self.et_aviso = _etiqueta("", "sub")
        self.et_aviso.setStyleSheet(f"color:{C['acento']};font-size:13px;font-weight:700;")
        raiz.addWidget(self.et_aviso)
        self._t_aviso = QTimer(self)
        self._t_aviso.setSingleShot(True)
        self._t_aviso.setInterval(4500)
        self._t_aviso.timeout.connect(lambda: self.et_aviso.setText(""))

    def _tarjeta_tempo(self):
        t, v = _tarjeta("Tempo")
        fila = QHBoxLayout()
        self.et_tempo = _etiqueta("100 %", "grande")
        fila.addWidget(self.et_tempo)
        fila.addStretch(1)
        self.bt_tempo_menos = _boton("−", "Más lento (−; con Mayús, de 1 en 1)", minimo=40,
                                     al_pulsar=lambda: self.control.poner_tempo(self.control.tempo - EA.TEMPO_PASO))
        self.bt_tempo_mas = _boton("+", "Más rápido (+; con Mayús, de 1 en 1)", minimo=40,
                                   al_pulsar=lambda: self.control.poner_tempo(self.control.tempo + EA.TEMPO_PASO))
        fila.addWidget(self.bt_tempo_menos)
        fila.addWidget(self.bt_tempo_mas)
        v.addLayout(fila)
        self.sl_tempo = QSlider(Qt.Horizontal)
        self.sl_tempo.setRange(EA.TEMPO_MIN, EA.TEMPO_MAX)
        self.sl_tempo.setValue(100)
        self.sl_tempo.setFocusPolicy(Qt.NoFocus)
        self.sl_tempo.setAccessibleName("Tempo en porcentaje")
        self.sl_tempo.valueChanged.connect(self.control.poner_tempo)
        v.addWidget(self.sl_tempo)
        fila = QHBoxLayout()
        for pct in (50, 75, 90, 100):
            fila.addWidget(_boton(f"{pct} %", f"Tempo al {pct} %", al_pulsar=lambda pct=pct: self.control.poner_tempo(pct)))
        v.addLayout(fila)
        v.addWidget(_etiqueta("Más lento o más rápido sin cambiar el tono", "ayuda"))
        return t

    def _tarjeta_tono(self):
        t, v = _tarjeta("Tono")
        fila = QHBoxLayout()
        self.et_tono = _etiqueta("0", "grande")
        fila.addWidget(self.et_tono)
        self.et_tono_texto = _etiqueta("", "sub")
        fila.addWidget(self.et_tono_texto, 1)
        self.bt_tono_menos = _boton("−", "Bajar un semitono (AvPág)", minimo=40,
                                    al_pulsar=lambda: self.control.poner_tono(self.control.tono - 1))
        self.bt_tono_mas = _boton("+", "Subir un semitono (RePág)", minimo=40,
                                  al_pulsar=lambda: self.control.poner_tono(self.control.tono + 1))
        fila.addWidget(self.bt_tono_menos)
        fila.addWidget(self.bt_tono_mas)
        v.addLayout(fila)
        fila = QHBoxLayout()
        for n, txt in ((-12, "−1 octava"), (0, "Original"), (12, "+1 octava")):
            fila.addWidget(_boton(txt, txt, al_pulsar=lambda n=n: self.control.poner_tono(n)))
        v.addLayout(fila)
        v.addWidget(_etiqueta("Cambia la tonalidad sin cambiar el tempo", "ayuda"))
        return t

    def _tarjeta_bucle(self):
        t, v = _tarjeta("Bucle A–B")
        for cual, letra, tecla in (("a", "A", "["), ("b", "B", "]")):
            fila = QHBoxLayout()
            fila.setSpacing(6)
            poner = _boton(f"Poner {letra}  {tecla}", f"Poner {letra} donde suena ahora ({tecla})",
                           al_pulsar=(self.control.poner_a if cual == "a" else self.control.poner_b))
            fila.addWidget(poner, 1)
            et = _etiqueta("—", "sub")
            et.setMinimumWidth(64)
            et.setAlignment(Qt.AlignCenter)
            setattr(self, f"et_{cual}", et)
            fila.addWidget(et)
            for signo, flecha in ((-1, "◀"), (1, "▶")):
                b = _boton(flecha, f"Mover {letra} un poco ({'atrás' if signo < 0 else 'adelante'})", minimo=34,
                           al_pulsar=lambda c=cual, s=signo: self._empujar(c, s))
                fila.addWidget(b)
            v.addLayout(fila)
        fila = QHBoxLayout()
        self.bt_bucle = _boton("Repetir tramo  (L)", "Repetir el tramo A–B (L)", True, al_pulsar=self.control.alternar_bucle)
        fila.addWidget(self.bt_bucle, 1)
        self.cb_vueltas = QComboBox()
        self.cb_vueltas.setFocusPolicy(Qt.NoFocus)
        for n, txt in VUELTAS:
            self.cb_vueltas.addItem(txt, n)
        self.cb_vueltas.currentIndexChanged.connect(lambda i: self.control.poner_vueltas(self.cb_vueltas.itemData(i)))
        fila.addWidget(self.cb_vueltas)
        v.addLayout(fila)
        v.addWidget(_boton("Quitar el tramo", "Borrar A y B", al_pulsar=self.control.limpiar_bucle))
        fila = QHBoxLayout()
        self.bt_cuenta = _boton("Cuenta previa", "Cuatro clics antes de entrar (al pulsar reproducir)", True,
                                al_pulsar=self.control.alternar_cuenta_previa)
        self.bt_metro = _boton("Metrónomo", "Un clic en cada tiempo mientras suena", True,
                               al_pulsar=self.control.alternar_metronomo)
        fila.addWidget(self.bt_cuenta)
        fila.addWidget(self.bt_metro)
        v.addLayout(fila)
        self.et_bpm = _etiqueta("", "ayuda")
        self.et_bpm.setWordWrap(True)
        v.addWidget(self.et_bpm)
        v.addStretch(1)
        return t

    def _tarjeta_partes(self):
        t, v = _tarjeta("Partes")
        fila = QHBoxLayout()
        fila.setSpacing(10)
        self.tiras = {}
        for p in EA.PARTES:
            tira = TiraParte(p, self.control)
            self.tiras[p] = tira
            fila.addWidget(tira, 1)
        v.addLayout(fila, 1)
        fila = QHBoxLayout()
        fila.setSpacing(6)
        for parte, txt in (("voz", "Sin voz"), ("bateria", "Sin batería"), ("bajo", "Sin bajo")):
            b = _boton(txt, f"Quitar {EA.NOMBRES[parte].lower()}", al_pulsar=lambda p=parte: self.control.quitar(p))
            setattr(self, f"bt_sin_{parte}", b)
            fila.addWidget(b)
        fila.addWidget(_boton("Todo", "Todas las partes al 100 %", al_pulsar=self.control.todo_normal))
        v.addLayout(fila)
        self.et_modo = _etiqueta("", "ayuda")
        self.et_modo.setWordWrap(True)
        v.addWidget(self.et_modo)
        fila = QHBoxLayout()
        self.bt_separar = _boton("Separar partes", "Separar voz, batería, bajo y resto (tarda un poco la "
                                 "primera vez; queda guardado)", nombre="principal", al_pulsar=self.control.separar)
        fila.addWidget(self.bt_separar)
        self.barra_sep = QProgressBar()
        self.barra_sep.setRange(0, 1000)
        self.barra_sep.setTextVisible(False)
        self.barra_sep.setFixedHeight(10)
        fila.addWidget(self.barra_sep, 1)
        self.bt_cancelar = _boton("Cancelar", "Parar la separación", al_pulsar=self.control.cancelar_separacion)
        fila.addWidget(self.bt_cancelar)
        v.addLayout(fila)
        return t

    # ------------------------------------------------------------ pintar
    def pintar(self):
        if not shiboken6.isValid(self):
            return
        c = self.control
        self.et_tempo.setText(f"{c.tempo} %")
        self.sl_tempo.blockSignals(True)
        self.sl_tempo.setValue(c.tempo)
        self.sl_tempo.blockSignals(False)
        self.bt_tempo_menos.setEnabled(c.tempo > EA.TEMPO_MIN)
        self.bt_tempo_mas.setEnabled(c.tempo < EA.TEMPO_MAX)
        self.et_tono.setText(f"{c.tono:+d}" if c.tono else "0")
        self.et_tono_texto.setText(EA.texto_tono(c.tono))
        self.bt_tono_menos.setEnabled(c.tono > -EA.TONO_MAX)
        self.bt_tono_mas.setEnabled(c.tono < EA.TONO_MAX)
        b = c.bucle
        self.et_a.setText(EA.tiempo(b.a) if b.a is not None else "—")
        self.et_b.setText(EA.tiempo(b.b) if b.b is not None else "—")
        self.bt_bucle.setChecked(c.bucle_activo)
        self.et_bucle.setText(b.texto() if c.bucle_activo else ("Tramo listo (L para repetir)" if b.listo
                                                                  else "Sin bucle"))
        self.bt_ir_a.setEnabled(b.a is not None)
        i = self.cb_vueltas.findData(b.vueltas)
        if i >= 0 and i != self.cb_vueltas.currentIndex():
            self.cb_vueltas.blockSignals(True)
            self.cb_vueltas.setCurrentIndex(i)
            self.cb_vueltas.blockSignals(False)
        pulso = c.pulso()
        self.bt_cuenta.setEnabled(pulso is not None)
        self.bt_metro.setEnabled(pulso is not None)
        self.bt_cuenta.setChecked(c.cuenta_previa and pulso is not None)
        self.bt_metro.setChecked(c.metronomo and pulso is not None)
        if pulso is None:
            self.et_bpm.setText("Sin BPM: analiza la canción en el Mezclador para tener cuenta previa y metrónomo.")
        else:
            self.et_bpm.setText(f"{pulso[0]:.0f} BPM · al {c.tempo} %: {pulso[0] * c.tempo / 100:.0f} BPM"
                                + (" · contando…" if c.contando else ""))
        for tira in self.tiras.values():
            tira.pintar()
        self.bt_sin_bateria.setEnabled(c.parte_disponible("bateria"))
        sep = c.separando()
        if sep:
            fr, tx = c.progreso_sep or (0.0, "Separando…")
            self.et_modo.setText(f"{tx} {int(fr * 100)} %")
        elif c.separacion is not None and not c.puede_partes():
            self.et_modo.setText("Partes separadas listas. Cambia a «solo audio» para usarlas (con video suena "
                                 "el ajuste aproximado).")
        elif c.separacion is not None:
            self.et_modo.setText("Partes separadas: cada parte suena por su lado.")
        else:
            self.et_modo.setText("Al momento (aproximado): voz del centro y bajo por frecuencias. Para la batería y "
                                 "un resultado más limpio, separa las partes.")
        self.bt_separar.setVisible(c.separacion is None and not sep)
        self.bt_separar.setEnabled(c.pista is not None)
        self.barra_sep.setVisible(sep)
        self.bt_cancelar.setVisible(sep)
        if sep and c.progreso_sep:
            self.barra_sep.setValue(int(c.progreso_sep[0] * 1000))
        self.onda.a, self.onda.b = b.a, b.b
        self.onda.bucle_activo = c.bucle_activo
        self._tiempos_onda(pulso)
        self.onda.update()
        self._pintar_play()

    def _tiempos_onda(self, pulso):
        d = self.control.duracion()
        if pulso is None or d <= 0 or self.onda.width() <= 0:
            self.onda.tiempos = []
            return
        bpm, fase, uno = pulso
        # solo si caben (al menos 6 px entre tiempos); si no, solo los «unos»
        ts = EA.tiempos_entre(0.0, d, bpm, fase)
        px = (self.onda.width() - 24) / max(1, len(ts))
        self.onda.tiempos = [(t, EA.es_primero_del_compas(t, bpm, uno)) for t in ts
                             if px >= 6 or EA.es_primero_del_compas(t, bpm, uno)]

    def _pintar_play(self):
        suena = getattr(self.r, "estado", "") == "sonando"
        self.bt_play.setText("❚❚" if suena else "▶")

    def _al_pista_textos(self, p=None):
        p = p or getattr(self.r, "actual", None) or {}
        artistas = ", ".join(a.get("nombre", "") for a in p.get("artistas") or [] if a.get("nombre"))
        artista = artistas or p.get("artista") or ""
        self.et_cancion.setText(f"{p.get('titulo') or 'Nada sonando'}" + (f" · {artista}" if artista else ""))
        self.onda.picos = []
        self.onda.texto_vacio = "Dibujando la canción…"
        self.onda.duracion = self.control.duracion()
        self.onda.update()

    def _al_onda(self, res):
        if res:
            self.onda.picos, d = res[0], res[1]
            if not self.onda.duracion:
                self.onda.duracion = d
        else:
            self.onda.picos = []
            self.onda.texto_vacio = "No se pudo dibujar la canción (igual puedes marcar A y B)"
        self.onda.update()

    def _al_posicion(self, t):
        if self.isVisible():
            self.onda.pos = float(t)
            self._pintar_tiempo()

    def _tic(self):
        if not self.isVisible():
            return
        self.onda.duracion = self.control.duracion() or self.onda.duracion
        self.onda.pos = self.control.posicion()
        self._pintar_tiempo()
        self.onda.update()

    def _pintar_tiempo(self):
        self.et_tiempo.setText(f"{EA.tiempo(self.onda.pos)} / {EA.tiempo(self.onda.duracion)}")

    def _al_estado(self, _e=None):
        if self.isVisible():
            self._pintar_play()

    def _aviso(self, texto):
        self.et_aviso.setText(texto)
        self._t_aviso.start()

    # ------------------------------------------------------------ acciones
    def _saltar(self, s):
        d = self.control.duracion()
        t = max(0.0, self.control.posicion() + s)
        self.r.buscar(min(t, d - 0.5) if d > 1 else t)

    def _empujar(self, cual, signo, grande=False):
        self.control.empujar(cual, signo * (EMPUJE_GRANDE_S if grande else EMPUJE_S))

    def _mover_borde(self, cual, t):
        b = self.control.bucle
        if cual == "a" and b.b is not None:
            self.control.poner_tramo(min(t, b.b - EA.BUCLE_MIN_S), b.b)
        elif cual == "b" and b.a is not None:
            self.control.poner_tramo(b.a, max(t, b.a + EA.BUCLE_MIN_S))

    # ------------------------------------------------------------ mostrar, ocultar y teclas
    def showEvent(self, e):
        super().showEvent(e)
        self.setStyleSheet(_qss())                   # el tema pudo cambiar
        self.control.entrar()
        self._al_pista_textos(self.r.actual)
        self._reloj.start()
        self.pintar()
        self.setFocus()

    def hideEvent(self, e):
        super().hideEvent(e)
        self._reloj.stop()
        self.control.salir()

    def keyPressEvent(self, e):
        k = e.key()
        mayus = bool(e.modifiers() & Qt.ShiftModifier)
        c = self.control
        numeros = {Qt.Key_1: 0, Qt.Key_2: 1, Qt.Key_3: 2, Qt.Key_4: 3}
        con_mayus = {Qt.Key_Exclam: 0, Qt.Key_At: 1, Qt.Key_QuoteDbl: 1, Qt.Key_NumberSign: 2,
                     Qt.Key_periodcentered: 2, Qt.Key_Dollar: 3}        # Mayús+1..4 (teclados EE. UU. y español)
        if k in con_mayus:
            k, mayus = list(numeros)[con_mayus[k]], True
        if k == Qt.Key_Escape:
            self.volver.emit()
        elif k == Qt.Key_Space:
            c.reproducir_pausar()
        elif k == Qt.Key_BracketLeft:
            c.poner_a()
        elif k == Qt.Key_BracketRight:
            c.poner_b()
        elif k == Qt.Key_L:
            c.alternar_bucle()
        elif k in (Qt.Key_Plus, Qt.Key_Equal, Qt.Key_Asterisk):
            fino = mayus or k == Qt.Key_Asterisk                 # en teclado español Mayús++ es «*»
            c.poner_tempo(c.tempo + (EA.TEMPO_PASO_FINO if fino else EA.TEMPO_PASO))
        elif k in (Qt.Key_Minus, Qt.Key_Underscore):
            fino = mayus or k == Qt.Key_Underscore
            c.poner_tempo(c.tempo - (EA.TEMPO_PASO_FINO if fino else EA.TEMPO_PASO))
        elif k == Qt.Key_PageUp:
            c.poner_tono(c.tono + 1)
        elif k == Qt.Key_PageDown:
            c.poner_tono(c.tono - 1)
        elif k == Qt.Key_Left:
            self._saltar(-5)
        elif k == Qt.Key_Right:
            self._saltar(5)
        elif k in (Qt.Key_Home, Qt.Key_Backspace):
            c.ir_a_a()
        elif k in numeros:
            parte = EA.PARTES[numeros[k]]
            if mayus:
                c.alternar_solo(parte)
            elif c.parte_disponible(parte):
                c.alternar_silencio(parte)
        else:
            super().keyPressEvent(e)
            return
        e.accept()

    def resizeEvent(self, e):
        super().resizeEvent(e)
        self._tiempos_onda(self.control.pulso() if self.control.pista is not None else None)
