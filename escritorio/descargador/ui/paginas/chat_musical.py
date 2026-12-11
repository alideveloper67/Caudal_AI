"""Lo musical del chat (igual que app/lib/ui/paginas/chat_musical_ui.dart):

- FRAGMENTOS: elegir un tramo de hasta 30 s de una canción (con la onda o tocando un verso de la letra) y
  mandarlo; quien lo recibe ve la tarjeta con el tramo y el verso y, al pulsarla, suena SOLO ese tramo y
  luego vuelve lo que estaba escuchando (si sonaba, sigue sonando).
- «ESCUCHANDO AHORA»: qué suena cada amigo (en la lista de chats y en la cabecera de la conversación) y
  «Escuchar con…», que abre o une una sala de «Escuchar juntos» y manda la invitación por el chat.
- «LO QUE LOS DOS AMAN»: hasta 5 canciones en común y «Escuchar nuestra mezcla».

Todo lo de la nube está en supabase/chat_musical.sql; con una base vieja, lo nuevo simplemente no aparece.
"""

import time

from PySide6.QtCore import QObject, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QPainter, QPainterPath
from PySide6.QtWidgets import (QButtonGroup, QDialog, QFrame, QHBoxLayout, QLabel, QListWidget, QListWidgetItem,
                               QPushButton, QScrollArea, QSizePolicy, QVBoxLayout, QWidget)

from ... import chat as CH
from ...hilos import en_segundo_plano
from .. import iconos
from ..componentes import Portada
from ..estilos import C
from . import perfil_comun as PC
from .perfil_social_ui import SonadorPresentacion


def _h(t):
    return (str(t or "").replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


def _chat_de(ctx):
    from .mensajes import chat_de
    return chat_de(ctx)


def _r(ctx):
    return getattr(ctx, "reproductor", None)


# ================================================================ sonar un tramo
class SonadorFragmento(SonadorPresentacion):
    """Suena un tramo con el reproductor de la app y, al terminar, devuelve la cola como estaba. A
    diferencia de la presentación de un perfil, SÍ puede sonar con música puesta: la pausa y, al acabar,
    la vuelve a poner en su segundo."""

    def __init__(self, ctx, pista, inicio, duracion, al_terminar=None):
        limpia = CH.pista_limpia(pista)
        super().__init__(ctx, {"cancion": limpia, "inicio": int(inicio)}, largo=int(duracion),
                         al_terminar=al_terminar, titulo="Fragmento del chat")
        self.sonaba = False

    def puede_sonar(self):
        r = self.r
        if r is None or not hasattr(r, "probar_tramo") or not (self.pr or {}).get("cancion", {}).get("video_id"):
            return False
        cast = getattr(r, "cast", None)
        return not (cast is not None and getattr(cast, "activo", False))

    def iniciar(self):
        r = self.r
        self.sonaba = getattr(r, "estado", "parado") in ("sonando", "cargando") and bool(getattr(r, "actual", None))
        return super().iniciar()

    def callar(self):
        if not self.activo:
            return
        nuestra = self.es_nuestra()
        foto = self.foto
        super().callar()
        if nuestra and self.sonaba and foto and foto.get("actual") and hasattr(self.r, "reanudar"):
            try:
                self.r.reanudar()          # lo que sonaba sigue sonando, en su segundo
            except RuntimeError:
                pass


class SonadorChat(QObject):
    """Un solo fragmento a la vez en toda la app; `cambio(clave)` avisa cuál suena ('' = ninguno)."""
    cambio = Signal(str)

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.clave = ""
        self.actual = None
        self.fabrica = SonadorFragmento       # las pruebas ponen otra

    def sonar(self, clave, pista):
        f = CH.fragmento_de(pista)
        if f is None:
            return False
        self.parar()
        s = self.fabrica(self.ctx, pista, f["inicio"], f["duracion"], al_terminar=lambda: self._acabo(s))
        if not s.iniciar():
            self.ctx.aviso.emit("Ahora no se puede escuchar el fragmento (¿estás enviando la música a otro "
                                "aparato?).")
            return False
        self.actual, self.clave = s, clave
        self.cambio.emit(clave)
        return True

    def _acabo(self, s):
        if s is self.actual:
            self.actual, self.clave = None, ""
            self.cambio.emit("")

    def parar(self):
        s = self.actual
        if s is not None:
            s.callar()
        self._acabo(s)


def sonador(ctx):
    s = getattr(ctx, "_sonador_chat", None)
    if s is None:
        s = SonadorChat(ctx, ctx if isinstance(ctx, QObject) else None)
        ctx._sonador_chat = s
    return s


# ================================================================ la onda
class OndaTramo(QWidget):
    """Barras de adorno de la canción con el tramo resaltado. Con `al_elegir`, se toca o arrastra para
    mover el inicio (y con las flechas del teclado, de 1 en 1 s)."""

    def __init__(self, semilla, total, inicio, duracion, color=None, al_elegir=None, alto=46, padre=None):
        super().__init__(padre)
        self.barras = CH.forma_de_onda(semilla, 56)
        self.total, self.inicio, self.duracion = max(1, int(total)), int(inicio), int(duracion)
        self.color = QColor(color or C["acento"])
        self.al_elegir = al_elegir
        self.setFixedHeight(alto)
        self.setMinimumWidth(120)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Fixed)
        if al_elegir:
            self.setCursor(Qt.PointingHandCursor)
            self.setFocusPolicy(Qt.StrongFocus)
            self.setAccessibleName("Inicio del fragmento")

    def poner(self, inicio=None, duracion=None, total=None):
        if inicio is not None:
            self.inicio = int(inicio)
        if duracion is not None:
            self.duracion = int(duracion)
        if total is not None:
            self.total = max(1, int(total))
        self.setAccessibleDescription(f"Desde {CH.tiempo(self.inicio)} durante {self.duracion} segundos")
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        n = len(self.barras)
        ancho = self.width() / n
        a, b = self.inicio / self.total, (self.inicio + self.duracion) / self.total
        apagado = QColor(self.color)
        apagado.setAlphaF(0.28)
        for i, v in enumerate(self.barras):
            x = i * ancho
            medio = (i + 0.5) / n
            h = max(3.0, v * (self.height() - 6))
            p.setPen(Qt.NoPen)
            p.setBrush(self.color if a <= medio <= b or (b - a) * n < 1 and abs(medio - a) < 1 / n else apagado)
            p.drawRoundedRect(QRectF(x + ancho * 0.18, (self.height() - h) / 2, max(1.5, ancho * 0.64), h), 2, 2)
        if self.al_elegir:
            marco = QPainterPath()
            marco.addRoundedRect(QRectF(a * self.width(), 1, max(4.0, (b - a) * self.width()), self.height() - 2),
                                 6, 6)
            borde = QColor(self.color)
            borde.setAlphaF(0.9)
            p.setPen(borde)
            p.setBrush(Qt.NoBrush)
            p.drawPath(marco)
        p.end()

    def _elegir(self, x):
        if not self.al_elegir:
            return
        seg = int(max(0.0, min(1.0, x / max(1, self.width()))) * self.total - self.duracion / 2)
        self.al_elegir(CH.ajustar_inicio(seg, self.duracion, self.total))

    def mousePressEvent(self, e):
        self._elegir(e.position().x())

    def mouseMoveEvent(self, e):
        if e.buttons() & Qt.LeftButton:
            self._elegir(e.position().x())

    def keyPressEvent(self, e):
        if self.al_elegir and e.key() in (Qt.Key_Left, Qt.Key_Right):
            paso = -1 if e.key() == Qt.Key_Left else 1
            self.al_elegir(CH.ajustar_inicio(self.inicio + paso, self.duracion, self.total))
            return
        super().keyPressEvent(e)


class BarrasSonando(QWidget):
    """Tres barritas que bailan (como un ecualizador)."""

    def __init__(self, color=None, alto=12, padre=None):
        super().__init__(padre)
        self.color = QColor(color or C["acento"])
        self.setFixedSize(int(alto * 1.2), alto)
        self.t = 0
        self._reloj = QTimer(self)
        self._reloj.setInterval(140)
        self._reloj.timeout.connect(self._paso)
        self._reloj.start()

    def _paso(self):
        self.t += 1
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.setPen(Qt.NoPen)
        p.setBrush(self.color)
        w = self.width() / 3
        for i, fases in enumerate(((0.4, 1.0, 0.6, 0.8), (1.0, 0.5, 0.9, 0.3), (0.6, 0.8, 0.3, 1.0))):
            h = max(2.0, fases[(self.t + i) % 4] * self.height())
            p.drawRoundedRect(QRectF(i * w + w * 0.15, self.height() - h, w * 0.7, h), 1.5, 1.5)
        p.end()


# ================================================================ tarjetas dentro de la burbuja
class TarjetaFragmento(QWidget):
    """El fragmento recibido (o enviado): portada, título, tramo, verso y la onda. Al pulsar suena el tramo."""

    def __init__(self, ctx, pista, mio, clave, padre=None):
        super().__init__(padre)
        self.ctx, self.pista, self.clave = ctx, pista, str(clave)
        self.f = CH.fragmento_de(pista) or {"inicio": 0, "duracion": CH.FRAG_DEFECTO, "verso": ""}
        color = C["acento_texto"] if mio else C["texto"]
        fuerte = C["acento_texto"] if mio else C["acento"]
        self.setStyleSheet("background:transparent;")
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 2, 0, 0)
        v.setSpacing(6)
        fila = QHBoxLayout()
        fila.setSpacing(10)
        port = Portada(52, radio=8)
        port.set_url(pista.get("miniatura") or "")
        fila.addWidget(port)
        col = QVBoxLayout()
        col.setSpacing(1)
        et = QLabel("🎵 FRAGMENTO")
        et.setStyleSheet(f"color:{fuerte};font-size:10px;font-weight:900;letter-spacing:1px;background:transparent;")
        col.addWidget(et)
        t = QLabel(f"<b>{_h(pista.get('titulo') or 'Una canción')}</b>")
        t.setWordWrap(True)
        t.setStyleSheet(f"color:{color};background:transparent;")
        col.addWidget(t)
        self.et_tramo = QLabel(f"{CH.tramo(self.f)} · {self.f['duracion']} s")
        self.et_tramo.setStyleSheet(f"color:{color};font-size:11px;background:transparent;")
        col.addWidget(self.et_tramo)
        fila.addLayout(col, 1)
        self.play = QPushButton()
        self.play.setFixedSize(36, 36)
        self.play.setCursor(Qt.PointingHandCursor)
        self.play.setStyleSheet(f"background:{C['acento'] if not mio else C['acento_texto']};border:none;"
                                "border-radius:18px;")
        self._icono_play = lambda nombre: self.play.setIcon(
            iconos.icono(nombre, 18, C["acento_texto"] if not mio else C["acento"]))
        self.play.clicked.connect(self._pulsar)
        fila.addWidget(self.play)
        v.addLayout(fila)
        if self.f["verso"]:
            verso = QLabel(f"«{_h(self.f['verso'])}»")
            verso.setWordWrap(True)
            verso.setStyleSheet(f"color:{color};font-style:italic;font-size:12.5px;background:transparent;")
            v.addWidget(verso)
        total = CH.segundos_de(pista.get("duracion")) or max(self.f["inicio"] + self.f["duracion"] + 30, 180)
        self.onda = OndaTramo(pista.get("video_id") or pista.get("titulo") or "", total, self.f["inicio"],
                              self.f["duracion"], color=fuerte, alto=28)
        v.addWidget(self.onda)
        self.son = sonador(ctx)
        self.son.cambio.connect(self._al_cambio)
        self._al_cambio(self.son.clave)

    def _al_cambio(self, clave):
        try:
            suena = clave == self.clave
            self._icono_play("pausa" if suena else "reproducir")
            self.play.setToolTip("Parar el fragmento" if suena else f"Escuchar {CH.tramo(self.f)}")
            self.et_tramo.setText(("Sonando… · " if suena else "") + f"{CH.tramo(self.f)} · {self.f['duracion']} s")
        except RuntimeError:
            pass

    def _pulsar(self):
        if self.son.clave == self.clave:
            self.son.parar()
        else:
            self.son.sonar(self.clave, self.pista)

    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton:
            self._pulsar()


class TarjetaInvitacion(QWidget):
    """La invitación a «Escuchar juntos» dentro de la burbuja, con «Unirme» (o «Abrir la sala» si es tuya)."""

    def __init__(self, ctx, inv, mio, otro, padre=None):
        super().__init__(padre)
        self.ctx, self.inv = ctx, inv
        color = C["acento_texto"] if mio else C["texto"]
        self.setStyleSheet("background:transparent;")
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 2, 0, 0)
        v.setSpacing(6)
        fila = QHBoxLayout()
        fila.setSpacing(10)
        ic = QLabel("🎧")
        ic.setAlignment(Qt.AlignCenter)
        ic.setFixedSize(40, 40)
        ic.setStyleSheet(f"background:{PC.rgba(C['acento_texto'] if mio else C['acento'], 0.16)};"
                         "border-radius:20px;font-size:20px;")
        fila.addWidget(ic)
        quien = "Tu invitación" if mio else f"{_h(otro)} te invita"
        cancion = f"<br><span style='font-size:11.5px'>«{_h(inv['titulo'])}»</span>" if inv.get("titulo") else ""
        t = QLabel(f"<b>{quien} a escuchar juntos</b>{cancion}<br>"
                   f"<span style='font-size:11px'>Sala {inv['codigo']}</span>")
        t.setWordWrap(True)
        t.setStyleSheet(f"color:{color};background:transparent;")
        fila.addWidget(t, 1)
        v.addLayout(fila)
        b = QPushButton("Abrir la sala" if mio else "Unirme")
        b.setCursor(Qt.PointingHandCursor)
        b.setFixedHeight(32)
        b.setStyleSheet(f"QPushButton{{background:{C['acento_texto'] if mio else C['acento']};"
                        f"color:{C['acento'] if mio else C['acento_texto']};border:none;border-radius:16px;"
                        "padding:0 16px;font-weight:800;}")
        b.clicked.connect(self._unirse)
        v.addWidget(b, 0, Qt.AlignLeft)

    def _unirse(self):
        unirse_a_sala(self.ctx, self.inv["codigo"])


def unirse_a_sala(ctx, codigo):
    from .juntos import _nombre_por_defecto, abrir_ventana, gestor
    g = gestor(ctx)
    sala = g.sala
    if sala is None or getattr(sala, "codigo", None) != codigo:
        ctx.aviso.emit("Entrando en la sala…")
        g.unirse(codigo, _nombre_por_defecto(ctx))
    abrir_ventana(ctx)


# ================================================================ elegir el fragmento
class DialogoFragmento(QDialog):
    """Elegir el tramo: la onda (tocar o arrastrar), ±1 s, la duración y, si hay letra sincronizada, los
    versos (tocar uno fija el inicio en ese segundo). «Escuchar el tramo» lo prueba sin perder lo que suena.
    Al aceptar, `pista_resultado` es la canción con su fragmento."""

    def __init__(self, ctx, para, pista, lineas=None, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.pista = CH.pista_limpia(pista)
        self.pista_resultado = None
        self.setWindowTitle("Enviar un fragmento · Caudal")
        self.setMinimumWidth(460)
        r = _r(ctx)
        mismo = bool(r is not None and (getattr(r, "actual", None) or {}).get("video_id") == self.pista.get("video_id"))
        total = CH.segundos_de(self.pista.get("duracion"))
        if mismo and not total:
            total = int(getattr(r, "_duracion", 0) or 0)
        self.total = total
        self.duracion = CH.FRAG_DEFECTO
        inicio = int(getattr(r, "_posicion", 0) or 0) if mismo else 0
        self.inicio = CH.ajustar_inicio(inicio, self.duracion, total)
        if lineas is None:
            lineas = _lineas_de(self.pista)
        self.lineas = lineas or []
        self.verso_elegido = None          # el verso que se tocó (si luego se mueve el inicio, se recalcula)
        self.prueba = None

        v = QVBoxLayout(self)
        v.setContentsMargins(20, 18, 20, 18)
        v.setSpacing(10)
        v.addWidget(PC.etiqueta(f"Un fragmento para {_h(para)}", "font-size:18px;font-weight:800;"))
        cab = QHBoxLayout()
        port = Portada(48, radio=8)
        port.set_url(self.pista.get("miniatura") or "")
        cab.addWidget(port)
        cab.addWidget(PC.etiqueta(f"<b>{_h(self.pista.get('titulo'))}</b><br><span style='color:{C['texto2']}'>"
                                  f"{_h(self.pista.get('artista'))}</span>"), 1)
        v.addLayout(cab)
        self.onda = OndaTramo(self.pista.get("video_id") or "", total or max(300, self.inicio + 120), self.inicio,
                              self.duracion, al_elegir=self._poner_inicio, alto=56)
        v.addWidget(self.onda)
        fila = QHBoxLayout()
        fila.addWidget(PC.boton_redondo("anterior", "Un segundo antes", lambda: self._poner_inicio(self.inicio - 1)))
        self.et_tramo = QLabel()
        self.et_tramo.setAlignment(Qt.AlignCenter)
        self.et_tramo.setStyleSheet("font-size:15px;font-weight:800;")
        fila.addWidget(self.et_tramo, 1)
        fila.addWidget(PC.boton_redondo("siguiente", "Un segundo después",
                                        lambda: self._poner_inicio(self.inicio + 1)))
        v.addLayout(fila)
        dur = QHBoxLayout()
        dur.addWidget(PC.etiqueta("Dura", f"color:{C['texto2']};"))
        self.grupo = QButtonGroup(self)
        self.botones_dur = {}
        for s in CH.FRAG_DURACIONES:
            b = QPushButton(f"{s} s")
            b.setCheckable(True)
            b.setCursor(Qt.PointingHandCursor)
            b.setStyleSheet(f"QPushButton{{background:{C['superficie2']};border:none;border-radius:14px;"
                            f"padding:5px 14px;font-weight:700;}}QPushButton:checked{{background:{C['acento']};"
                            f"color:{C['acento_texto']};}}")
            b.setChecked(s == self.duracion)
            b.clicked.connect(lambda _=False, s=s: self._poner_duracion(s))
            self.grupo.addButton(b)
            self.botones_dur[s] = b
            dur.addWidget(b)
        dur.addStretch(1)
        v.addLayout(dur)
        self.versos = None
        tocables = CH.versos_tocables(self.lineas)
        if tocables:
            v.addWidget(PC.etiqueta("Toca un verso para que empiece ahí",
                                    f"color:{C['texto3']};font-size:11.5px;"))
            self.versos = QListWidget()
            self.versos.setMaximumHeight(170)
            self.versos.setStyleSheet(f"QListWidget{{background:{C['superficie']};border:none;border-radius:10px;}}"
                                      f"QListWidget::item{{padding:5px 8px;}}"
                                      f"QListWidget::item:selected{{background:{C['acento']};"
                                      f"color:{C['acento_texto']};border-radius:8px;}}")
            for seg, texto in tocables:
                it = QListWidgetItem(f"{CH.tiempo(seg)}   {texto}")
                it.setData(Qt.UserRole, (seg, texto))
                self.versos.addItem(it)
            self.versos.itemClicked.connect(self._al_verso)
            v.addWidget(self.versos)
        self.et_verso = PC.etiqueta("", f"color:{C['texto2']};font-style:italic;")
        v.addWidget(self.et_verso)
        abajo = QHBoxLayout()
        self.bt_probar = PC.boton("Escuchar el tramo", icono="reproducir", al_pulsar=self._probar)
        abajo.addWidget(self.bt_probar)
        abajo.addStretch(1)
        cancelar = PC.boton("Cancelar", al_pulsar=self.reject)
        abajo.addWidget(cancelar)
        self.bt_enviar = PC.boton("Enviar", nombre="principal", al_pulsar=self._enviar)
        abajo.addWidget(self.bt_enviar)
        v.addLayout(abajo)
        self._refrescar()

    def verso(self):
        if self.verso_elegido and self.verso_elegido[0] == self.inicio:
            return self.verso_elegido[1]
        return CH.verso_en(self.lineas, self.inicio) if self.lineas else ""

    def _refrescar(self):
        f = {"inicio": self.inicio, "duracion": self.duracion}
        self.et_tramo.setText(CH.tramo(f))
        self.bt_enviar.setText(f"Enviar {CH.tramo(f)}")
        self.onda.poner(self.inicio, self.duracion)
        verso = self.verso()
        self.et_verso.setText(f"«{_h(verso)}»" if verso else "")
        self.et_verso.setVisible(bool(verso))

    def _poner_inicio(self, s):
        self.inicio = CH.ajustar_inicio(s, self.duracion, self.total)
        self._refrescar()

    def _poner_duracion(self, s):
        self.duracion = s
        self.inicio = CH.ajustar_inicio(self.inicio, s, self.total)
        self._refrescar()

    def _al_verso(self, it):
        seg, texto = it.data(Qt.UserRole)
        self._poner_inicio(seg)
        self.verso_elegido = (self.inicio, texto)
        self._refrescar()

    def _pista(self):
        return CH.con_fragmento(self.pista, self.inicio, self.duracion, self.verso())

    def _probar(self):
        sonador(self.ctx).sonar("prueba", self._pista())

    def _enviar(self):
        self.pista_resultado = self._pista()
        self.accept()

    def done(self, r):
        s = sonador(self.ctx)
        if s.clave == "prueba":
            s.parar()
        super().done(r)


def _lineas_de(pista):
    """Las líneas de la letra sincronizada guardada de esa canción ([(ms, texto)]) o []."""
    try:
        from ... import letras_cache
        d = letras_cache.leer(pista, caducada=True) or {}
    except Exception:  # noqa: BLE001
        return []
    return list(d.get("lineas") or []) if d.get("sincronizada") else []


def elegir_fragmento(ctx, para, pista, padre=None):
    """Abre el diálogo; devuelve la pista con su fragmento o None."""
    if not (pista or {}).get("video_id"):
        ctx.aviso.emit("Solo se pueden mandar fragmentos de canciones de YouTube Music.")
        return None
    d = DialogoFragmento(ctx, para, pista, padre=padre)
    return d.pista_resultado if d.exec() == QDialog.Accepted else None


# ================================================================ escuchando ahora
class EscuchandoAmigos(QObject):
    """Lo que suenan mis amigos (se pide como mucho cada 45 s). `cambio` al llegar."""
    cambio = Signal()
    VIGENTE = 10 * 60

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.datos = {}
        self._ultima = 0.0
        self._en_camino = False

    def refrescar(self, chat=None, forzar=False):
        chat = chat or _chat_de(self.ctx)
        if chat is None or self._en_camino or (not forzar and time.time() - self._ultima < 45):
            return
        self._en_camino = True
        self._ultima = time.time()

        def ok(d):
            self._en_camino = False
            self.datos = d or {}
            self.cambio.emit()

        def fallo(_e):
            self._en_camino = False          # base vieja o sin red: no se muestra nada nuevo
        en_segundo_plano(chat.escuchando_amigos, ok=ok, error=fallo, dueno=self, urgente=False)

    def de(self, persona_id):
        e = self.datos.get(str(persona_id or ""))
        if e and time.time() - e["actualizado"] <= self.VIGENTE:
            return e
        return None


def escuchando(ctx):
    e = getattr(ctx, "_escuchando_amigos", None)
    if e is None:
        e = EscuchandoAmigos(ctx, ctx if isinstance(ctx, QObject) else None)
        ctx._escuchando_amigos = e
    return e


class LineaEscuchando(QWidget):
    """Para la lista de chats: barritas + «Título · Artista» en el color de acento."""

    def __init__(self, e, padre=None):
        super().__init__(padre)
        h = QHBoxLayout(self)
        h.setContentsMargins(0, 0, 0, 0)
        h.setSpacing(6)
        h.addWidget(BarrasSonando(C["acento"], 11))
        t = QLabel(e["cancion"])
        t.setStyleSheet(f"color:{C['acento']};font-size:12px;font-weight:700;background:transparent;")
        t.setMinimumWidth(10)
        h.addWidget(t, 1)
        self.setToolTip(f"{e['visible']} está escuchando {e['cancion']}")
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)


class BarraEscuchando(QFrame):
    """La franja bajo la cabecera de la conversación: qué suena tu amigo y «Escuchar con…»."""

    def __init__(self, e, al_escuchar_con, padre=None):
        super().__init__(padre)
        self.setObjectName("barra_escuchando")
        self.setStyleSheet(f"QFrame#barra_escuchando{{background:{PC.rgba(C['acento'], 0.10)};"
                           f"border:1px solid {PC.rgba(C['acento'], 0.35)};border-radius:12px;}}")
        h = QHBoxLayout(self)
        h.setContentsMargins(10, 6, 8, 6)
        h.setSpacing(10)
        port = Portada(36, radio=6)
        port.set_url(e["pista"].get("miniatura") or "")
        h.addWidget(port)
        col = QVBoxLayout()
        col.setSpacing(0)
        arriba = QHBoxLayout()
        arriba.setSpacing(6)
        arriba.addWidget(BarrasSonando(C["acento"], 10))
        quien = QLabel(f"{e['visible']} está escuchando" + (" en una sala" if e.get("sala") else ""))
        quien.setStyleSheet(f"color:{C['acento']};font-size:11px;font-weight:800;background:transparent;")
        arriba.addWidget(quien, 1)
        col.addLayout(arriba)
        cancion = QLabel(e["cancion"])
        cancion.setStyleSheet("font-weight:700;background:transparent;")
        cancion.setMinimumWidth(10)
        col.addWidget(cancion)
        h.addLayout(col, 1)
        nombre = e["visible"].split()[0] if e["visible"].split() else e["visible"]
        self.boton = PC.boton(f"Escuchar con {nombre}", nombre="principal", al_pulsar=al_escuchar_con,
                              ayuda="Oír lo mismo a la vez en una sala de «Escuchar juntos»")
        h.addWidget(self.boton)


def escuchar_con(ctx, e, mandar, padre=None):
    """Si tu amigo ya está en una sala, te unes; si no, se crea una con lo que escucha, empieza a sonar y se
    le manda la invitación por el chat (`mandar(texto)`)."""
    from .juntos import _nombre_por_defecto, abrir_ventana, gestor
    g = gestor(ctx)
    activa = g.sala
    if activa is not None and e.get("sala") and getattr(activa, "codigo", None) == e["sala"]:
        abrir_ventana(ctx)
        return
    unirse = bool(e.get("sala"))
    texto = (f"{e['visible']} está en una sala de «Escuchar juntos». Entrarás y oirán lo mismo a la vez."
             if unirse else
             f"Empezará a sonar «{e['pista'].get('titulo') or 'su canción'}» en una sala de «Escuchar juntos» y le "
             "mandaremos la invitación por este chat. Cuando entre, oirán lo mismo a la vez.")
    if activa is not None:
        texto += "\n\nSaldrás de la sala en la que estás."
    if not PC.confirmar(padre, f"Escuchar con {e['visible']}", texto, si="Entrar" if unirse else "Invitar y escuchar"):
        return
    if unirse:
        unirse_a_sala(ctx, e["sala"])
        return
    ctx.aviso.emit("Preparando la sala…")
    titulo = e["pista"].get("titulo") or ""

    def al_cambio():
        if g.abriendo:
            return
        try:
            g.cambio.disconnect(al_cambio)
        except (RuntimeError, TypeError):
            pass
        sala = g.sala
        if sala is None:
            return                         # el error ya lo avisa la sala
        r = _r(ctx)
        if r is not None:
            r.reproducir_pista(dict(e["pista"]), contexto={"tipo": "juntos", "id": sala.codigo,
                                                           "titulo": "Escuchar juntos"})
        mandar(CH.texto_invitacion(sala.codigo, titulo))
        abrir_ventana(ctx)
    g.cambio.connect(al_cambio)
    g.crear(_nombre_por_defecto(ctx))


class InterruptorMostrarEscuchando(QWidget):
    """«Mostrar lo que escucho» (en la privacidad del perfil): se guarda en la nube al momento."""

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        from PySide6.QtWidgets import QCheckBox
        self.ctx = ctx
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(4)
        self.chk = QCheckBox("Mostrar lo que escucho")
        self.chk.setChecked(True)
        v.addWidget(self.chk)
        v.addWidget(PC.etiqueta("Tus amigos ven en el chat, en tu perfil y en su lista de amigos la canción que suena "
                                "(como mucho 10 minutos después de parar). Nadie más la ve.", f"color:{C['texto3']};font-size:11.5px;"))
        self.setVisible(False)                # hasta saber si la nube lo tiene
        self.chat = _chat_de(ctx)
        if self.chat is not None:
            en_segundo_plano(self.chat.ajuste_escuchando, ok=self._poner, error=lambda _e: None, dueno=self,
                             urgente=True)
        self.chk.toggled.connect(self._guardar)

    def _poner(self, si):
        self.chk.blockSignals(True)
        self.chk.setChecked(bool(si))
        self.chk.blockSignals(False)
        self.setVisible(True)

    def _guardar(self, si):
        self.chk.setEnabled(False)

        def ok(r):
            self.chk.setEnabled(True)
            self._poner(r)
            pub = getattr(self.ctx, "_publicador_escuchando", None)
            if pub is not None:
                pub.ajuste_cambiado(bool(r))

        def fallo(e):
            self.chk.setEnabled(True)
            self._poner(not si)
            PC.aviso(self.ctx, "No se pudo guardar ese ajuste. Revisa tu conexión a internet.")
        en_segundo_plano(self.chat.ajustar_escuchando, bool(si), ok=ok, error=fallo, dueno=self, urgente=True)


class InterruptorConfirmaciones(QWidget):
    """«Confirmaciones de lectura» (el «Visto» de los chats; supabase/visto_mensajes.sql). Se guarda en la nube
    al momento y solo aparece si la nube lo tiene."""

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        from PySide6.QtWidgets import QCheckBox
        self.ctx = ctx
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(4)
        self.chk = QCheckBox("Confirmaciones de lectura")
        self.chk.setChecked(True)
        v.addWidget(self.chk)
        v.addWidget(PC.etiqueta("Tus amigos ven «Visto» cuando lees sus mensajes. Si lo apagas, nadie sabrá cuándo "
                                "los leíste y tú tampoco verás si leyeron los tuyos. En los grupos siempre se cuenta "
                                "quién vio cada mensaje.", f"color:{C['texto3']};font-size:11.5px;"))
        self.setVisible(False)                # hasta saber si la nube lo tiene
        self.chat = _chat_de(ctx)
        if self.chat is not None:
            en_segundo_plano(self.chat.ajuste_confirmaciones, ok=self._poner, error=lambda _e: None, dueno=self,
                             urgente=True)
        self.chk.toggled.connect(self._guardar)

    def _poner(self, si):
        self.chk.blockSignals(True)
        self.chk.setChecked(bool(si))
        self.chk.blockSignals(False)
        self.setVisible(True)

    def _guardar(self, si):
        self.chk.setEnabled(False)

        def ok(r):
            self.chk.setEnabled(True)
            self._poner(r)

        def fallo(_e):
            self.chk.setEnabled(True)
            self._poner(not si)
            PC.aviso(self.ctx, "No se pudo guardar ese ajuste. Revisa tu conexión a internet.")
        en_segundo_plano(self.chat.ajustar_confirmaciones, bool(si), ok=ok, error=fallo, dueno=self, urgente=True)


class PublicaEscuchando(QObject):
    """Mira el reproductor y sube lo que suena cuando toca (lógica en `chat.PublicadorEscuchando`)."""

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.decide = CH.PublicadorEscuchando()
        self._en_camino = False
        self._apagado_hasta = 0.0
        self._sesion = None
        r = _r(ctx)
        for senal in ("pista_cambio", "estado_cambio"):
            try:
                getattr(r, senal).connect(lambda *_: QTimer.singleShot(1500, self.mirar))
            except AttributeError:
                pass
        self.reloj = QTimer(self)
        self.reloj.setInterval(30000)
        self.reloj.timeout.connect(self.mirar)
        self.reloj.start()

    def ajuste_cambiado(self, mostrar):
        self._apagado_hasta = 0.0 if mostrar else time.time() + 86400
        self.decide.reiniciar()
        if mostrar:
            self.mirar()

    def _sala(self):
        g = getattr(self.ctx, "_gestor_juntos", None)
        s = getattr(g, "sala", None) if g is not None else None
        return getattr(s, "codigo", None)

    def mirar(self):
        chat = _chat_de(self.ctx)
        sesion = getattr(chat, "sesion", None)
        if sesion is not self._sesion:           # otra cuenta (o ninguna): se empieza de cero
            self._sesion = sesion
            self.decide.reiniciar()
            self._apagado_hasta = 0.0
        if chat is None or self._en_camino or time.time() < self._apagado_hasta:
            return
        r = _r(self.ctx)
        pista = getattr(r, "actual", None)
        sonando = getattr(r, "estado", "") == "sonando"
        sala = self._sala()
        accion = self.decide.decidir(pista, sonando, sala)
        if accion == self.decide.NADA:
            return
        self._en_camino = True
        ahora = time.time()

        def ok(mostrando=True):
            self._en_camino = False
            if accion == self.decide.PUBLICAR:
                self.decide.hecho(accion, pista, sala, ahora)
                if mostrando is False:
                    self._apagado_hasta = ahora + 1800
            else:
                self.decide.hecho(accion, ahora=ahora)

        def fallo(_e):
            self._en_camino = False              # se reintenta en el próximo repaso
            self.decide.hecho(self.decide.PUBLICAR, pista, sala, ahora)
        if accion == self.decide.PUBLICAR:
            en_segundo_plano(chat.poner_escuchando, pista, sala, ok=ok, error=fallo, dueno=self, urgente=False)
        else:
            en_segundo_plano(chat.quitar_escuchando, ok=lambda _r=None: ok(), error=fallo, dueno=self, urgente=False)


def enganchar_publicador(ctx):
    """Una vez al abrir la ventana principal."""
    if getattr(ctx, "_publicador_escuchando", None) is None:
        ctx._publicador_escuchando = PublicaEscuchando(ctx, ctx if isinstance(ctx, QObject) else None)
    return ctx._publicador_escuchando


# ================================================================ lo que los dos aman
class LoQueLosDosAman(QFrame):
    """Hasta 5 canciones que les gustan a los dos y «Escuchar nuestra mezcla». Si no se puede comparar,
    lo explica sin jerga; con una base vieja (o nada en común), no se ve."""

    def __init__(self, ctx, otro, nombre, chat_id=None, cargar=None, padre=None):
        super().__init__(padre)
        self.ctx, self.otro, self.nombre, self.chat_id = ctx, otro, nombre, chat_id
        self.setObjectName("tarjeta_social")
        self.setStyleSheet(f"QFrame#tarjeta_social{{background:{C['panel']};border:1px solid {C['borde']};"
                           "border-radius:16px;}")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(20, 16, 20, 16)
        self.v.setSpacing(10)
        self.hide()
        chat = _chat_de(ctx)
        cargar = cargar or (chat.lo_que_los_dos_aman if chat is not None else None)
        if cargar is not None:
            en_segundo_plano(cargar, otro, ok=self.poner, error=lambda _e: None, dueno=self, urgente=False)

    def poner(self, r):
        r = r if isinstance(r, dict) and "canciones" in r else CH.en_comun_de(r)
        self.v.addWidget(PC.etiqueta("Lo que los dos aman", "font-size:16px;font-weight:800;"))
        if not r["permitido"]:
            if not r["motivo"] or r["motivo"] == "no_disponible":
                return
            self.v.addWidget(PC.etiqueta(CH.explicacion_en_comun(r["motivo"], self.nombre),
                                         f"color:{C['texto2']};"))
            self.show()
            return
        if not r["canciones"]:
            return
        fila = QHBoxLayout()
        fila.setSpacing(12)
        for p in r["canciones"]:
            fila.addWidget(self._cancion(p))
        fila.addStretch(1)
        caja = QWidget()
        caja.setLayout(fila)
        sc = QScrollArea()
        sc.setWidget(caja)
        sc.setWidgetResizable(True)
        sc.setFrameShape(QFrame.NoFrame)
        sc.setFixedHeight(172)
        sc.setVerticalScrollBarPolicy(Qt.ScrollBarAlwaysOff)
        sc.setStyleSheet("QScrollArea{background:transparent;border:none;}")
        sc.viewport().setAutoFillBackground(False)
        caja.setStyleSheet("background:transparent;")
        self.v.addWidget(sc)
        self.bt_mezcla = PC.boton("Escuchar nuestra mezcla", nombre="principal", icono="reproducir",
                                  al_pulsar=self._mezcla)
        self.v.addWidget(self.bt_mezcla, 0, Qt.AlignLeft)
        self.show()

    def _cancion(self, p):
        b = QPushButton()
        b.setCursor(Qt.PointingHandCursor)
        b.setFocusPolicy(Qt.NoFocus)
        b.setFixedSize(124, 164)
        b.setToolTip(f"Escuchar «{p.get('titulo')}»")
        b.setStyleSheet(f"QPushButton{{background:transparent;border:none;border-radius:12px;text-align:left;}}"
                        f"QPushButton:hover{{background:{C['superficie']};}}")
        v = QVBoxLayout(b)
        v.setContentsMargins(4, 4, 4, 4)
        v.setSpacing(4)
        port = Portada(116, radio=10)
        port.set_url(p.get("miniatura") or "")
        v.addWidget(port)
        t = QLabel(f"<b>{_h(p.get('titulo'))}</b><br><span style='color:{C['texto2']};font-size:11px'>"
                   f"{_h(p.get('artista'))}</span>")
        t.setWordWrap(False)
        t.setStyleSheet("background:transparent;font-size:12px;")
        v.addWidget(t)
        for w in b.findChildren(QWidget):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        b.clicked.connect(lambda _=False, p=p: self.ctx.reproducir_pista(p))
        return b

    def _mezcla(self):
        escuchar_mezcla(self.ctx, self.otro, self.nombre, self.chat_id)


def escuchar_mezcla(ctx, otro, nombre, chat_id=None, ver=False):
    """«Escuchar nuestra mezcla»: lo común primero y luego por turnos. Con `ver`, se abre como lista."""
    chat = _chat_de(ctx)
    if chat is None:
        ctx.aviso.emit("La mezcla necesita internet y tu cuenta de Caudal.")
        return
    ctx.aviso.emit("Preparando su mezcla…")

    def listo(m):
        if m.get("permitido") is False:
            ctx.aviso.emit(CH.explicacion_en_comun(m.get("motivo") or "no_disponible", nombre))
            return
        mix = CH.mix_de_mezcla_con(m, nombre, chat_id or otro)
        if not mix["pistas"]:
            ctx.aviso.emit("Aún no hay suficiente: escuchen un poco más de música los dos.")
            return
        if ver:
            ctx.navegar({"pagina": "mix", "id": mix["id"], "el": mix})
            return
        r = _r(ctx)
        if r is not None:
            r.reproducir_lista(mix["pistas"], 0, contexto={"tipo": "mix", "id": mix["id"], "titulo": mix["titulo"]},
                               aleatorio=False)

    def fallo(e):
        from .mensajes import _motivo
        ctx.aviso.emit(_motivo(e, "crear la mezcla"))
    en_segundo_plano(chat.mezcla_con, otro, chat_id, ok=listo, error=fallo, dueno=ctx if isinstance(ctx, QObject)
                     else None, urgente=True)


class DialogoUstedesDos(QDialog):
    """«Tú y X»: cuánto se parecen, lo que los dos aman y la mezcla (desde el botón «Mezcla» del chat)."""

    def __init__(self, ctx, c, padre=None, cargar=None):
        super().__init__(padre)
        self.ctx, self.c = ctx, c
        nombre = c.get("visible") or "tu amigo"
        self.setWindowTitle(f"Tú y {nombre} · Caudal")
        self.setMinimumWidth(560)
        v = QVBoxLayout(self)
        v.setContentsMargins(18, 16, 18, 16)
        v.setSpacing(12)
        v.addWidget(PC.etiqueta(f"Tú y {_h(nombre)}", "font-size:20px;font-weight:900;"))
        # la compatibilidad con su porqué (sin botón propio: abajo ya está «Ver la mezcla como lista»)
        from ..compatibilidad_ui import TarjetaCompatibilidad
        self.compat = TarjetaCompatibilidad(ctx, c.get("otro"), nombre, chat_id=c.get("id"), con_lista=False,
                                            cargar=None if cargar is None else (lambda: {"permitido": False,
                                                                                         "motivo": "no_disponible"}))
        v.addWidget(self.compat)
        self.en_comun = LoQueLosDosAman(ctx, c.get("otro"), nombre, c.get("id"), cargar=cargar)
        v.addWidget(self.en_comun)
        abajo = QHBoxLayout()
        abajo.addWidget(PC.boton("Ver la mezcla como lista", icono="lista", al_pulsar=self._ver))
        abajo.addStretch(1)
        abajo.addWidget(PC.boton("Escuchar nuestra mezcla", nombre="principal", icono="reproducir",
                                 al_pulsar=self._escuchar))
        v.addLayout(abajo)

    def _ver(self):
        escuchar_mezcla(self.ctx, self.c.get("otro"), self.c.get("visible") or "", self.c.get("id"), ver=True)
        self.accept()

    def _escuchar(self):
        escuchar_mezcla(self.ctx, self.c.get("otro"), self.c.get("visible") or "", self.c.get("id"))
        self.accept()
