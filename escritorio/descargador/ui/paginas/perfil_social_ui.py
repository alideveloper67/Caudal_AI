# -*- coding: utf-8 -*-
"""Lo social del perfil que es para todos (ver descargador/perfil_social.py), en el escritorio.

Igual que app/lib/ui/paginas/perfil_social_ui.dart: la burbuja de la nota sobre la foto, el Aro
Caudal, la llamita de la racha, el ánimo, la canción de presentación, la vitrina musical, la barra
de «completa tu perfil», las visitas de la semana y la fiesta del cumpleaños, más sus ventanas
(publicar o ver una nota, elegir ánimo, presentación y vitrina, quién pasó por tu perfil) y los
ajustes de privacidad que van en «Editar perfil».

Las piezas que solo dibujan reciben todo por parámetro (así se prueban sin servidor); las ventanas
que guardan reciben la API. Todo lo que se mueve usa el reloj único de los marcos (premium_estilos)
y se queda quieto con el modo ligero o «quitar animaciones».
"""

import html
import math

from PySide6.QtCore import QPointF, QRectF, QSize, Qt, QTimer, QVariantAnimation, Signal
from PySide6.QtGui import (QBrush, QColor, QConicalGradient, QFont, QFontMetrics, QLinearGradient,
                           QPainter, QPainterPath, QPen, QRadialGradient)
from PySide6.QtWidgets import (QAbstractItemView, QCheckBox, QComboBox, QDialog, QFrame, QGridLayout, QHBoxLayout,
                               QLabel, QLineEdit, QListWidget, QListWidgetItem, QPushButton, QSizePolicy,
                               QSlider, QVBoxLayout, QWidget)

from ... import perfil_social as PS
from ... import social as S
from ...hilos import en_segundo_plano
from .. import iconos, imagenes
from ..componentes import Portada
from ..estilos import C
from ..premium_estilos import reloj
from . import perfil_comun as PC

DORADO = "#FFC857"
CORAL = "#FF7A45"
ROSA_CUMPLE = "#FF4FA3"
VIOLETA = "#7C5CFF"
COLOR_ME_GUSTA = "#FF3B5C"


class BotonMeGusta(QPushButton):
    """El corazón de «me gusta» (notas e historias): lleno y rojo si ya le di, solo el contorno si no.
    `poner(si)` lo cambia sin volver a pintar toda la ventana."""

    def __init__(self, activo=False, al_pulsar=None, color=None, lado=38, padre=None):
        super().__init__(padre)
        self._color = color or C["texto"]
        self.setFixedSize(lado, lado)
        self.setIconSize(QSize(24, 24))
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setStyleSheet(f"QPushButton{{background:transparent;border:none;border-radius:{lado // 2}px;}}"
                           f"QPushButton:hover{{background:rgba(255,255,255,0.08);}}")
        self.activo = None
        self.poner(activo)
        if al_pulsar:
            self.clicked.connect(lambda _=False: al_pulsar())

    def poner(self, activo):
        activo = bool(activo)
        if activo == self.activo:
            return
        self.activo = activo
        self.setIcon(iconos.icono("corazon_lleno" if activo else "corazon", 24,
                                  COLOR_ME_GUSTA if activo else self._color))
        self.setToolTip("Quitar me gusta" if activo else "Me gusta")
        self.setAccessibleName(self.toolTip())


# ============================================================ ayudas
def quieto(ctx):
    """¿Sin animaciones? (modo ligero o «quitar animaciones», si la app los tiene)."""
    aj = getattr(ctx, "ajustes", None)
    if aj is None:
        return False
    for clave in ("quitar_animaciones", "modo_ligero"):
        try:
            if aj[clave]:
                return True
        except Exception:  # noqa: BLE001
            pass
    return False


def qc(color, alfa=1.0):
    c = QColor(color)
    if not c.isValid():
        c = QColor(C["acento"])
    c.setAlphaF(max(0.0, min(1.0, alfa)))
    return c


def _fuente(px, peso=QFont.Normal, cursiva=False):
    f = QFont()
    f.setPixelSize(max(6, int(round(px))))
    f.setWeight(peso)
    f.setItalic(cursiva)
    return f


def _envolver(texto, fm, ancho, max_lineas):
    from ...tarjeta_perfil import envolver
    return envolver(texto, fm, ancho, max_lineas)


def _dialogo_base(dialogo, titulo, ancho=520):
    from .perfil_editar import _dialogo_base as base
    base(dialogo, titulo, ancho)


def titulo_dialogo(texto, tam=21):
    t = QLabel(texto)
    t.setWordWrap(True)
    t.setStyleSheet(f"font-size:{tam}px;font-weight:900;background:transparent;")
    return t


def secundario(texto, tam=12.5):
    return PC.etiqueta(texto, f"color:{C['texto2']};font-size:{tam}px;")


def elegir_cancion(ctx, padre, titulo):
    """Abre el buscador de canciones. Devuelve (cancion, duracion) o None."""
    from .perfil_editar import DialogoElegirCancion
    d = DialogoElegirCancion(ctx, padre, titulo=titulo, ventana="Elegir canción")
    if d.exec() != QDialog.Accepted or not d.elegida:
        return None
    c = PS.cancion_limpia(d.elegida)
    return (c, d.duracion) if c else None


class _Vivo(QWidget):
    """Base de lo que se mueve: se apunta al reloj único solo mientras se ve y si hay que animar."""

    def __init__(self, padre=None, animar=True):
        super().__init__(padre)
        self.siempre = True            # el reloj lo anima aunque haya muchos marcos a la vista
        self.animar = bool(animar)

    def se_mueve(self):
        return True

    def sincronizar(self):
        try:
            if self.animar and self.isVisible() and self.se_mueve():
                reloj().registrar(self)
            else:
                reloj().quitar(self)
        except RuntimeError:
            pass

    def t(self):
        return reloj().t if self.animar and self.se_mueve() else 0.0

    def showEvent(self, e):
        super().showEvent(e)
        self.sincronizar()

    def hideEvent(self, e):
        super().hideEvent(e)
        reloj().quitar(self)


# ============================================================ burbuja de la nota
# Los diseños de la burbuja (una versión sencilla de los de la app): (fondo, texto, «♪ título», borde, brillo).
# «clasica» es la blanca de siempre; uno desconocido se dibuja como ella.
ASPECTO_NOTA = {
    "degradado": (("#FF7A45", "#FF4FA3", "#7C5CFF"), "#FFFFFF", "#FFF1F7", None, "#FF4FA3"),
    "neon": (("#0F0F17", "#15141E"), "#F4F6FA", "#B5F3F8", "#CC5CE8F2", "#5CE8F2"),
    "cristal": (("#3DFFFFFF", "#1AFFFFFF"), "#FFFFFF", "#CCFFFFFF", "#4DFFFFFF", None),
    "vinilo": (("#26262E", "#111115"), "#FFFFFF", "#FFC56B", "#1FFFFFFF", None),
    "pastel": (("#FFD6E8", "#E3D9FF", "#D4F5EC"), "#3A2E4F", "#7A6C8F", None, "#E3B5FF"),
    "noche": (("#0B1033", "#1B2366", "#2B1B5C"), "#FFFFFF", "#C9D4FF", "#268FA2FF", "#4B5CFF"),
    "fuego": (("#B3141F", "#FF4A1C", "#FF9A1F", "#FFC23D"), "#FFFFFF", "#FFF3D6", None, "#FF5A1F"),
    "holograma": (("#F1E6FF", "#DDEBFF", "#E2F7EE", "#F6E8F3"), "#1B1530", "#4A4060", "#80FFFFFF", "#B9A6E6"),
    "minimal": (("#F7F7F5", "#F7F7F5"), "#15161A", "#77787C", "#1F15161A", None),
    # exclusivos de donadores (en la app, animados)
    "aurora_boreal": (("#03101F", "#0A2A3A", "#0B1530"), "#FFFFFF", "#B8FFE6", "#663DFFB0", "#3DFFB0"),
    "cosmos": (("#0A0320", "#2A0B4F", "#0A0320"), "#FFFFFF", "#E3C8FF", "#66C77DFF", "#9D4EDD"),
    "oro": (("#2B1A04", "#6B450A", "#2B1A04"), "#FFF1C9", "#F2CD6B", "#FFCF5A", "#FFB800"),
    "prisma": (("#0E1226", "#181634", "#0E1226"), "#FFFFFF", "#D2E6F5", "#47FFFFFF", "#8FB8E8"),
    # exclusivos sobrios, de color entero (supabase/disenos_donador_notas.sql)
    "duotono": (("#163F45", "#1D4C8A"), "#FFFFFF", "#BDFFFFFF", "#14FFFFFF", None),
    "papel": (("#F5F3EE", "#EBE7DF"), "#221F1B", "#6E6A64", "#1A221F1B", None),
    "atardecer": (("#3F2A63", "#8E3F60", "#B5573F"), "#FFFFFF", "#F2E6EA", None, None),
    "marmol": (("#F3F3F1", "#E3E3E0"), "#1D1E21", "#6B6C6F", "#1F1D1E21", None),
    "seda": (("#3A1020", "#5A1A2E", "#3A1020"), "#F7EADF", "#D9C9C0", "#1AF7EADF", None),
    "tinta": (("#0D121C", "#1B2440", "#12302F"), "#EDEFF5", "#C9D2E6", "#14EDEFF5", None),
}


def aspecto_nota(estilo):
    """El aspecto de un diseño de nota. Un exclusivo que aquí no se conozca se dibuja como su pariente de
    siempre; uno desconocido (o «clasica»), como la clásica (None)."""
    e = (estilo or "clasica").strip().lower()
    return ASPECTO_NOTA.get(e) or ASPECTO_NOTA.get(PS.RESPALDO_NOTA_EXCLUSIVO.get(e, ""))


class BurbujaNota(_Vivo):
    """La burbuja de la nota (como las notas de Instagram): carátula que gira, el texto y la canción.
    Flota despacito. Sin nota y con `invitar`, es la burbuja de «+ Tu nota»."""

    pulsado = Signal()

    def __init__(self, nota=None, invitar=False, color=None, ancho=170, animar=True, clicable=True, padre=None):
        super().__init__(padre, animar)
        self.nota = nota
        self.invitar = invitar
        self.color = color or C["acento"]
        self.ancho = int(ancho)
        self.k = self.ancho / 150.0
        self.clicable = clicable
        self.pm = None
        self._url = ""
        self.setAttribute(Qt.WA_TranslucentBackground, True)
        if clicable:
            self.setCursor(Qt.PointingHandCursor)
        if nota is None:
            self.setToolTip("Publicar una nota musical" if invitar else "")
        else:
            self.setToolTip(f"Nota: {nota['texto']} · {nota['cancion']['titulo']}" if nota["texto"]
                            else f"Nota: {nota['cancion']['titulo']}")
        self._medir()
        self._pedir_portada()
        self.setVisible(nota is not None or invitar)

    def se_mueve(self):
        return self.nota is not None

    def _pedir_portada(self):
        if self.nota is None:
            return
        url = self.nota["cancion"]["miniatura"]
        lado = int(26 * self.k)
        self._url = url
        yo = self

        def listo(pm):
            try:
                if yo._url == url:
                    yo.pm = pm
                    yo.update()
            except RuntimeError:
                pass
        self.pm = imagenes.pedir(url, lado, lado, "redonda", 0, listo)

    def _lineas(self):
        k = self.k
        f1 = _fuente(12 * k, QFont.Bold)
        f2 = _fuente(10 * k, QFont.DemiBold)
        n = self.nota
        ancho_texto = self.ancho - int(20 * k) - int(26 * k) - int(6 * k)
        texto = n["texto"] or n["cancion"]["titulo"]
        l1 = _envolver(texto, QFontMetrics(f1), ancho_texto, 2) or [""]
        l2 = QFontMetrics(f2).elidedText("♪ " + n["cancion"]["titulo"], Qt.ElideRight, ancho_texto)
        return f1, f2, l1, l2, ancho_texto

    def _medir(self):
        k = self.k
        if self.nota is None:
            alto_b = int(32 * k)
        else:
            f1, f2, l1, _l2, _w = self._lineas()
            alto_txt = QFontMetrics(f1).height() * len(l1) + QFontMetrics(f2).height()
            alto_b = int(max(26 * k, alto_txt) + 14 * k)
        self.alto_burbuja = alto_b
        self.setFixedSize(self.ancho + int(16 * k), alto_b + int(30 * k))

    def mousePressEvent(self, e):
        if self.clicable and e.button() == Qt.LeftButton:
            self.pulsado.emit()
        super().mousePressEvent(e)

    def paintEvent(self, _e):
        k = self.k
        p = QPainter(self)
        p.setRenderHints(QPainter.Antialiasing | QPainter.TextAntialiasing | QPainter.SmoothPixmapTransform)
        t = self.t()
        dy = math.sin(t * 2 * math.pi / 4.0) * 2.5 * k if self.nota is not None else 0.0
        x0 = 8 * k
        y0 = 4 * k + dy
        w = float(self.ancho)
        h = float(self.alto_burbuja)
        r = QRectF(x0, y0, w, h)
        vacia = self.nota is None
        aspecto = None if vacia else aspecto_nota(self.nota.get("estilo"))
        relleno = QColor(255, 255, 255, 242)
        if not vacia:
            # resplandor del color del perfil (o del diseño) y una sombra corta
            brillo = self.color if aspecto is None else (aspecto[4] or "#000000")
            for i, (ancho, alfa) in enumerate(((9, 0.10), (6, 0.14), (3, 0.20))):
                p.setPen(Qt.NoPen)
                p.setBrush(qc(brillo, alfa))
                p.drawRoundedRect(r.adjusted(-ancho * k * 0.6, -ancho * k * 0.3 + 2 * k,
                                             ancho * k * 0.6, ancho * k * 0.9 + 2 * k), 20 * k, 20 * k)
            if aspecto is None:
                p.setBrush(relleno)
            else:
                g = QLinearGradient(r.topLeft(), r.bottomRight())
                colores = aspecto[0]
                for i, c in enumerate(colores):
                    g.setColorAt(i / max(1, len(colores) - 1), QColor(c))
                p.setBrush(g)
                relleno = QColor(colores[len(colores) // 2])
                if aspecto[3]:
                    p.setPen(QPen(QColor(aspecto[3]), max(1.0, 1.2 * k)))
            p.drawRoundedRect(r, 18 * k, 18 * k)
            if self.nota.get("estilo") == "noche":
                # unas estrellitas
                p.setPen(Qt.NoPen)
                for i, (fx, fy) in enumerate(((0.2, 0.25), (0.55, 0.2), (0.82, 0.35), (0.38, 0.78), (0.7, 0.72), (0.9, 0.82))):
                    alfa = 0.35 + 0.6 * abs(math.sin(t * 1.5 + i)) if self.animar else 0.7
                    p.setBrush(qc("#FFFFFF", alfa))
                    p.drawEllipse(QPointF(r.left() + r.width() * fx, r.top() + r.height() * fy), 0.9 * k, 0.9 * k)
        else:
            p.setPen(QPen(QColor(C["texto3"]), 1.2))
            p.setBrush(qc(C["superficie2"], 0.92))
            p.drawRoundedRect(r, 18 * k, 18 * k)
        # la colita de burbujas de pensamiento
        cx = x0 + w / 2 - w * 0.14
        for (lado, dx, dyy) in ((9 * k, 0, h + 2 * k), (5 * k, 8 * k - w * 0.0, h + 13 * k)):
            rr = QRectF(cx - lado / 2 + (dx - 4 * k if lado < 6 * k else 0), y0 + dyy, lado, lado)
            if vacia:
                p.setPen(QPen(QColor(C["texto3"]), 1))
                p.setBrush(QColor(C["superficie2"]))
            else:
                p.setPen(Qt.NoPen)
                p.setBrush(relleno)
            p.drawEllipse(rr)
        if vacia:
            f = _fuente(12.5 * k, QFont.Bold)
            p.setFont(f)
            p.setPen(QColor(C["texto2"]))
            p.drawText(r, int(Qt.AlignCenter), "+  Tu nota")
            return
        # la carátula, que gira dentro de un aro del color
        lado = 26 * k
        cc = QPointF(x0 + 10 * k + lado / 2, y0 + h / 2)
        p.save()
        p.translate(cc)
        p.rotate((t * 90.0) % 360.0)
        if self.pm is not None and not self.pm.isNull():
            p.drawPixmap(QRectF(-lado / 2, -lado / 2, lado, lado), self.pm, QRectF(self.pm.rect()))
        else:
            g = QLinearGradient(-lado / 2, -lado / 2, lado / 2, lado / 2)
            g.setColorAt(0, qc(self.color))
            g.setColorAt(1, qc("#111318"))
            p.setPen(Qt.NoPen)
            p.setBrush(g)
            p.drawEllipse(QRectF(-lado / 2, -lado / 2, lado, lado))
        p.restore()
        p.setPen(QPen(qc(self.color, 0.85), 1.5 * k))
        p.setBrush(Qt.NoBrush)
        p.drawEllipse(cc, lado / 2, lado / 2)
        f1, f2, l1, l2, ancho_texto = self._lineas()
        fm1, fm2 = QFontMetrics(f1), QFontMetrics(f2)
        tx = x0 + 10 * k + lado + 6 * k
        total = fm1.height() * len(l1) + fm2.height()
        ty = y0 + (h - total) / 2
        p.setFont(f1)
        p.setPen(QColor("#111318") if aspecto is None else QColor(aspecto[1]))
        for i, linea in enumerate(l1):
            p.drawText(QRectF(tx, ty + i * fm1.height(), ancho_texto, fm1.height()),
                       int(Qt.AlignLeft | Qt.AlignVCenter), linea)
        p.setFont(f2)
        p.setPen(QColor(17, 19, 24, 150) if aspecto is None else QColor(aspecto[2]))
        p.drawText(QRectF(tx, ty + len(l1) * fm1.height(), ancho_texto, fm2.height()),
                   int(Qt.AlignLeft | Qt.AlignVCenter), l2)


# ============================================================ Aro Caudal
def pintar_aro(p, centro, radio, giro_grados, grosor=3.5, brillo=True):
    """El aro de los colores de Caudal (degradado que gira, resplandor y una chispa)."""
    p.save()
    p.setRenderHint(QPainter.Antialiasing, True)
    g = QConicalGradient(centro, giro_grados)
    n = len(PS.COLORES_ARO) - 1
    for i, c in enumerate(PS.COLORES_ARO):
        g.setColorAt(i / n, QColor(c))
    if brillo:
        for extra, alfa in ((10, 0.10), (7, 0.16), (4, 0.24)):
            col = QConicalGradient(centro, giro_grados)
            for i, c in enumerate(PS.COLORES_ARO):
                col.setColorAt(i / n, qc(c, alfa))
            p.setPen(QPen(QBrush(col), grosor + extra))
            p.setBrush(Qt.NoBrush)
            p.drawEllipse(centro, radio, radio)
    p.setPen(QPen(QBrush(g), grosor))
    p.setBrush(Qt.NoBrush)
    p.drawEllipse(centro, radio, radio)
    ang = math.radians(-giro_grados * 2 - 90)
    chispa = QPointF(centro.x() + math.cos(ang) * radio, centro.y() + math.sin(ang) * radio)
    p.setPen(Qt.NoPen)
    p.setBrush(QColor(255, 255, 255, 230))
    p.drawEllipse(chispa, grosor * 0.9, grosor * 0.9)
    p.restore()


class AroCaudal(_Vivo):
    """El aro que se desbloquea al completar el perfil. Va DETRÁS de la foto (la rodea por fuera);
    `lado` es el de la foto. Se coloca con `centrar_en(avatar)`."""

    def __init__(self, lado, grosor=3.5, animar=True, padre=None):
        super().__init__(padre, animar)
        self.lado = int(lado)
        self.grosor = grosor
        self.margen = int(grosor + 12)
        self.setFixedSize(self.lado + 2 * self.margen, self.lado + 2 * self.margen)
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setAttribute(Qt.WA_TranslucentBackground, True)
        self.setToolTip("Aro Caudal: perfil completo")

    def centrar_en(self, w):
        self.move(w.x() - self.margen, w.y() - self.margen)

    def paintEvent(self, _e):
        p = QPainter(self)
        c = QPointF(self.width() / 2, self.height() / 2)
        pintar_aro(p, c, self.lado / 2 + self.grosor / 2 + 2, (self.t() * 60.0) % 360.0, self.grosor)


# ============================================================ racha
def camino_llama(w, h, ancho, alto, vaiven, x0=0.0, y0=0.0):
    cx = x0 + w / 2 + vaiven
    base = y0 + h * 0.98
    punta = base - h * alto
    ruta = QPainterPath()
    ruta.moveTo(cx, punta)
    ruta.cubicTo(cx + w * 0.42 * ancho, base - h * alto * 0.55, cx + w * 0.4 * ancho, base, cx, base)
    ruta.cubicTo(cx - w * 0.4 * ancho, base, cx - w * 0.42 * ancho, base - h * alto * 0.55, cx, punta)
    ruta.closeSubpath()
    return ruta


def pintar_llama(p, rect, t=0.0, viva=True, fuerza=0.0):
    """La llamita: tiembla y respira; con más días, más dorada. `t` va de 0 a 1 (un ciclo)."""
    w, h = rect.width(), rect.height()
    a = t * 2 * math.pi
    vaiven = math.sin(a) * w * 0.05
    latido = 0.92 + 0.08 * math.sin(a * 2)
    p.save()
    p.setRenderHint(QPainter.Antialiasing, True)
    p.setPen(Qt.NoPen)
    if not viva:
        p.setBrush(QColor(C["texto3"]))
        p.drawPath(camino_llama(w, h, 0.9, 0.85, 0, rect.x(), rect.y()))
        p.restore()
        return
    arriba = QColor(PC.mezclar(CORAL, DORADO, max(0.0, min(1.0, fuerza))))
    g = QLinearGradient(0, rect.bottom(), 0, rect.top())
    g.setColorAt(0, QColor("#FF3D2E"))
    g.setColorAt(1, arriba)
    p.setBrush(g)
    p.drawPath(camino_llama(w, h, 1.0, 0.95 * latido, vaiven, rect.x(), rect.y()))
    g2 = QLinearGradient(0, rect.bottom(), 0, rect.top())
    g2.setColorAt(0, QColor(DORADO))
    g2.setColorAt(1, QColor("#FFF4C2"))
    p.setBrush(g2)
    p.drawPath(camino_llama(w, h, 0.55, 0.55 * (2 - latido), -vaiven * 0.6, rect.x(), rect.y()))
    p.restore()


class LlamaRacha(_Vivo):
    """La racha con su llamita animada: «🔥 12 días». Sin racha, una llama gris y «0»."""

    def __init__(self, racha, compacta=False, animar=True, padre=None):
        super().__init__(padre, animar)
        self.racha = racha or {"actual": 0, "record": 0}
        self.compacta = compacta
        n = self.racha["actual"]
        self.viva = n > 0
        self.setToolTip(f"Racha: {PS.texto_racha(self.racha)}" + (f" · récord: {self.racha['record']}"
                                                                    if self.racha.get("record", 0) > n else "")
                        if self.viva else "Sin racha ahora: escucha música hoy para empezar una")
        self.f_num = _fuente(13.5 if compacta else 15.5, QFont.Black)
        self.f_txt = _fuente(12.5, QFont.Bold)
        lado = 18 if compacta else 22
        self.lado_llama = lado
        ancho = (9 if compacta else 11) * 2 + lado + 5 + QFontMetrics(self.f_num).horizontalAdvance(str(n))
        if not compacta:
            ancho += 4 + QFontMetrics(self.f_txt).horizontalAdvance("día" if n == 1 else "días")
        self.setFixedSize(ancho + 2, lado + (8 if compacta else 12))
        self.setAttribute(Qt.WA_TranslucentBackground, True)

    def se_mueve(self):
        return self.viva

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHints(QPainter.Antialiasing | QPainter.TextAntialiasing)
        r = QRectF(0.5, 0.5, self.width() - 1, self.height() - 1)
        if self.viva:
            g = QLinearGradient(0, 0, r.width(), 0)
            g.setColorAt(0, qc(CORAL, 0.28))
            g.setColorAt(1, qc(DORADO, 0.16))
            p.setBrush(g)
            p.setPen(QPen(qc("#FF9A3C", 0.55), 1))
        else:
            p.setBrush(QColor(C["superficie2"]))
            p.setPen(QPen(QColor(C["borde"]), 1))
        p.drawRoundedRect(r, r.height() / 2, r.height() / 2)
        pad = 9 if self.compacta else 11
        lado = self.lado_llama
        y = (self.height() - lado) / 2
        ciclo = (self.t() / 1.4) % 1.0
        pintar_llama(p, QRectF(pad, y, lado, lado), ciclo, self.viva, min(1.0, self.racha["actual"] / 30.0))
        x = pad + lado + 5
        n = self.racha["actual"]
        p.setFont(self.f_num)
        p.setPen(QColor("#FFD08A") if self.viva else QColor(C["texto3"]))
        fm = QFontMetrics(self.f_num)
        p.drawText(QRectF(x, 0, fm.horizontalAdvance(str(n)) + 2, self.height()),
                   int(Qt.AlignLeft | Qt.AlignVCenter), str(n))
        if not self.compacta:
            x += fm.horizontalAdvance(str(n)) + 4
            p.setFont(self.f_txt)
            p.setPen(QColor(C["texto2"]))
            p.drawText(QRectF(x, 0, self.width() - x, self.height()), int(Qt.AlignLeft | Qt.AlignVCenter),
                       "día" if n == 1 else "días")


# ============================================================ ánimo
class ChipAnimo(QPushButton):
    """El ánimo del momento: el emoji con su color. En el mío, sin ánimo, invita a elegirlo."""

    def __init__(self, animo=None, propio=False, al_pulsar=None, padre=None):
        super().__init__(padre)
        self.animo = animo
        tono = (animo or {}).get("color") or C["texto3"]
        if animo is None:
            texto, fondo, borde, color = "🙂  Tu ánimo", C["superficie2"], C["borde"], C["texto2"]
        else:
            texto = f"{animo['emoji']}  {PS.nombre_animo(animo)}"
            fondo, borde, color = PC.rgba(tono, 0.2), PC.rgba(tono, 0.6), PC.mezclar(tono, "#FFFFFF", 0.55)
        self.setText(texto)
        self.setFocusPolicy(Qt.NoFocus)
        self.setStyleSheet(f"QPushButton{{background:{fondo};border:1px solid {borde};border-radius:14px;"
                           f"color:{color};padding:0 12px;font-size:12.5px;font-weight:800;}}"
                           f"QPushButton:hover{{border-color:{PC.mezclar(borde if animo is None else tono, '#FFFFFF', 0.3)};}}")
        self.setToolTip("Elegir mi ánimo" if animo is None else
                        (f"Ánimo: {PS.nombre_animo(animo)}" + (" · toca para cambiarlo" if propio else "")))
        if al_pulsar is not None:
            self.setCursor(Qt.PointingHandCursor)
            self.clicked.connect(lambda _=False: al_pulsar())
        else:
            self.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setFixedHeight(28)
        self.setSizePolicy(QSizePolicy.Maximum, QSizePolicy.Fixed)
        self.setVisible(animo is not None or propio)


def emojis_dibujables(lista, siempre=None):
    """Los emojis que la fuente de emojis del sistema sabe dibujar (Windows 10 no trae 🫶, por ejemplo).
    `siempre` se deja aunque no (es el que ya tiene elegido)."""
    try:
        from PySide6.QtGui import QFontDatabase, QRawFont
        if "Segoe UI Emoji" not in QFontDatabase.families():
            return list(lista)
        fuente = QRawFont.fromFont(QFont("Segoe UI Emoji"))
        if not fuente.isValid():
            return list(lista)
        return [e for e in lista if e == siempre or all(fuente.supportsCharacter(ord(ch)) for ch in e
                                                         if ord(ch) > 0xFFFF or ord(ch) > 0x2000)]
    except Exception:  # noqa: BLE001
        return list(lista)


class _Muestra(QWidget):
    """La vista previa del ánimo: un círculo que brilla con el color y el emoji en medio."""

    def __init__(self, padre=None):
        super().__init__(padre)
        self.emoji, self.color = "😊", "#A78BFA"
        self.setFixedSize(120, 120)

    def poner(self, emoji, color):
        self.emoji, self.color = emoji, color
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHints(QPainter.Antialiasing | QPainter.TextAntialiasing)
        c = QPointF(60, 60)
        g = QRadialGradient(c, 58)
        g.setColorAt(0, qc(self.color, 0.6))
        g.setColorAt(0.7, qc(self.color, 0.18))
        g.setColorAt(1, qc(self.color, 0.0))
        p.setPen(Qt.NoPen)
        p.setBrush(g)
        p.drawEllipse(c, 58, 58)
        p.setFont(_fuente(46))
        p.setPen(QColor(C["texto"]))
        p.drawText(QRectF(0, 0, 120, 120), int(Qt.AlignCenter), self.emoji)


class DialogoAnimo(QDialog):
    """Elegir el ánimo: emoji + color de la paleta curada. `resultado`: el ánimo, o None para quitarlo."""

    def __init__(self, actual=None, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Tu ánimo", 480)
        self.actual = actual
        self.emoji = (actual or {}).get("emoji") or PS.EMOJIS_ANIMO[0]
        self.color = (actual or {}).get("color") or PS.COLORES_ANIMO[6][1]
        self.resultado = None
        self.quitar = False
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(10)
        v.addWidget(titulo_dialogo("¿Cómo te sientes?"))
        v.addWidget(secundario("Tu ánimo tiñe tu perfil con su color. Lo ve quien puede ver tu perfil."))
        self.muestra = _Muestra()
        v.addWidget(self.muestra, 0, Qt.AlignHCenter)
        self.nombre = PC.etiqueta("", "font-weight:800;font-size:14px;", False)
        self.nombre.setAlignment(Qt.AlignHCenter)
        v.addWidget(self.nombre)
        rejilla = QGridLayout()
        rejilla.setSpacing(8)
        self.bt_emojis = {}
        for i, e in enumerate(emojis_dibujables(PS.EMOJIS_ANIMO, self.emoji)):
            b = QPushButton(e)
            b.setFixedSize(48, 48)
            b.setCursor(Qt.PointingHandCursor)
            b.setFocusPolicy(Qt.NoFocus)
            b.setToolTip(PS.NOMBRES_ANIMO.get(e, ""))
            b.clicked.connect(lambda _=False, e=e: self.elegir_emoji(e))
            self.bt_emojis[e] = b
            rejilla.addWidget(b, i // 8, i % 8)
        v.addLayout(rejilla)
        v.addWidget(PC.etiqueta("Color", "font-weight:800;", False))
        fila = QHBoxLayout()
        fila.setSpacing(10)
        self.bt_colores = {}
        for nombre, hexa in PS.COLORES_ANIMO:
            b = QPushButton()
            b.setFixedSize(34, 34)
            b.setCursor(Qt.PointingHandCursor)
            b.setFocusPolicy(Qt.NoFocus)
            b.setToolTip(nombre)
            b.clicked.connect(lambda _=False, h=hexa: self.elegir_color(h))
            self.bt_colores[hexa] = b
            fila.addWidget(b)
        fila.addStretch(1)
        v.addLayout(fila)
        v.addSpacing(6)
        pie = QHBoxLayout()
        if actual is not None:
            q = PC.boton("Quitar mi ánimo", "contorno", al_pulsar=self._quitar)
            pie.addWidget(q)
        pie.addStretch(1)
        cancelar = PC.boton("Cancelar", "contorno", al_pulsar=self.reject)
        pie.addWidget(cancelar)
        self.bt_listo = PC.boton("Listo", "principal", al_pulsar=self._listo)
        pie.addWidget(self.bt_listo)
        v.addLayout(pie)
        self._repintar()

    def elegir_emoji(self, e):
        self.emoji = e
        self._repintar()

    def elegir_color(self, hexa):
        self.color = hexa
        self._repintar()

    def _repintar(self):
        self.muestra.poner(self.emoji, self.color)
        self.nombre.setText(PS.NOMBRES_ANIMO.get(self.emoji, ""))
        for e, b in self.bt_emojis.items():
            sel = e == self.emoji
            b.setStyleSheet(f"QPushButton{{font-size:22px;border-radius:24px;background:"
                            f"{PC.rgba(self.color, 0.25) if sel else C['superficie2']};"
                            f"border:2px solid {self.color if sel else 'transparent'};}}"
                            f"QPushButton:hover{{background:{C['superficie3']};}}")
        for h, b in self.bt_colores.items():
            sel = h == self.color
            b.setStyleSheet(f"QPushButton{{background:{h};border-radius:17px;"
                            f"border:3px solid {'#FFFFFF' if sel else 'transparent'};}}")
        self.bt_listo.setStyleSheet(f"QPushButton{{background:{self.color};color:#101114;border:none;"
                                    "border-radius:16px;padding:7px 20px;font-weight:900;}")

    def _quitar(self):
        self.quitar = True
        self.resultado = None
        self.accept()

    def _listo(self):
        self.resultado = {"emoji": self.emoji, "color": self.color}
        self.accept()


# ============================================================ notas: publicar y ver
class _FilaCancion(QPushButton):
    """La fila para elegir (o cambiar) una canción: carátula, título y artista."""

    def __init__(self, texto_vacio="Elegir una canción", padre=None):
        super().__init__(padre)
        self.texto_vacio = texto_vacio
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setFixedHeight(76)
        self.setStyleSheet(f"QPushButton{{background:{C['superficie']};border:1px solid {C['borde']};"
                           f"border-radius:14px;text-align:left;}}"
                           f"QPushButton:hover{{border-color:{C['borde_claro']};background:{C['superficie2']};}}")
        h = QHBoxLayout(self)
        h.setContentsMargins(12, 10, 14, 10)
        h.setSpacing(12)
        self.portada = Portada(54, radio=10)
        h.addWidget(self.portada)
        col = QVBoxLayout()
        col.setSpacing(1)
        self.t1 = PC.etiqueta(texto_vacio, f"font-weight:700;color:{C['texto2']};font-size:13.5px;", False)
        self.t2 = PC.etiqueta("", f"color:{C['texto2']};font-size:12px;", False)
        for t in (self.t1, self.t2):
            t.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
            t.setAttribute(Qt.WA_TransparentForMouseEvents, True)
            col.addWidget(t)
        h.addLayout(col, 1)
        self.ic = QLabel()
        self.ic.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.ic.setStyleSheet("background:transparent;")
        h.addWidget(self.ic)
        self.poner(None)

    def poner(self, c):
        if c is None:
            self.portada.set_url("")
            self.t1.setText(self.texto_vacio)
            self.t1.setStyleSheet(f"background:transparent;font-weight:700;color:{C['texto2']};font-size:13.5px;")
            self.t2.setText("")
            self.t2.hide()
            self.ic.setPixmap(iconos.pixmap("lupa", 18, C["texto2"]))
        else:
            self.portada.set_url(c["miniatura"])
            self.t1.setText(c["titulo"])
            self.t1.setStyleSheet(f"background:transparent;font-weight:800;color:{C['texto']};font-size:13.5px;")
            self.t2.setText(c["artista"])
            self.t2.setVisible(bool(c["artista"]))
            self.ic.setPixmap(iconos.pixmap("editar", 18, C["texto2"]))


class DialogoPublicarNota(QDialog):
    """Publicar (o cambiar) mi nota: una canción del buscador y un texto corto opcional."""

    def __init__(self, ctx, api, publico=False, actual=None, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Tu nota musical", 500)
        self.ctx, self.api, self.actual = ctx, api, actual
        self.cancion = (actual or {}).get("cancion")
        self.nota = None
        self._ocupado = False
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(10)
        v.addWidget(titulo_dialogo("Tu nota musical" if actual is None else "Cambiar tu nota"))
        v.addWidget(secundario("Dura 24 horas. La ven tus amigos y cualquiera que abra tu perfil, porque es público."
                               if publico else
                               "Dura 24 horas. La ven tus amigos, arriba de tu foto y en su fila de notas."))
        self.caja_vista = QHBoxLayout()
        self.caja_vista.addStretch(1)
        self.vista = None
        self.caja_vista.addStretch(1)
        v.addSpacing(4)
        v.addLayout(self.caja_vista)
        self.fila = _FilaCancion()
        self.fila.clicked.connect(self._elegir)
        v.addWidget(self.fila)
        v.addWidget(PC.etiqueta("Algo corto (si quieres)", f"color:{C['texto2']};font-size:12px;font-weight:700;"))
        self.texto = QLineEdit((actual or {}).get("texto") or "")
        self.texto.setMaxLength(PS.MAX_TEXTO_NOTA)
        self.texto.setPlaceholderText("¿Qué te hace sentir esta canción?")
        self.texto.textChanged.connect(self._cambio_texto)
        v.addWidget(self.texto)
        self.cuenta = PC.etiqueta("", f"color:{C['texto3']};font-size:11px;", False)
        self.cuenta.setAlignment(Qt.AlignRight)
        v.addWidget(self.cuenta)
        # el diseño de la burbuja (al cambiar la nota se parte del que tenía)
        v.addWidget(PC.etiqueta("Diseño", f"color:{C['texto2']};font-size:12px;font-weight:700;"))
        self.diseno = QComboBox()
        for clave in PS.ESTILOS_NOTA:
            self.diseno.addItem(PS.NOMBRES_ESTILO_NOTA[clave], clave)
        previo = PS.estilo_nota_valido((actual or {}).get("estilo"))
        if previo in PS.ESTILOS_NOTA_EXCLUSIVOS:
            # el exclusivo que ya tenía (de la app): se puede conservar; sin beneficios el servidor lo cambia
            self.diseno.addItem(f"{PS.NOMBRES_NOTA_EXCLUSIVOS[previo]} (donadores)", previo)
        self.diseno.setCurrentIndex(max(0, self.diseno.findData(previo)))
        self.diseno.currentIndexChanged.connect(lambda *_: self._vista_previa())
        v.addWidget(self.diseno)
        self.error = PC.etiqueta("", f"color:{C['error']};font-weight:600;")
        self.error.hide()
        v.addWidget(self.error)
        pie = QHBoxLayout()
        pie.addStretch(1)
        pie.addWidget(PC.boton("Cancelar", "contorno", al_pulsar=self.reject))
        self.bt = PC.boton("Publicar nota" if actual is None else "Cambiar nota", "principal", "listo",
                           al_pulsar=self.publicar)
        pie.addWidget(self.bt)
        v.addLayout(pie)
        self._cambio_texto()

    def _cambio_texto(self, *_):
        self.cuenta.setText(f"{len(self.texto.text())} de {PS.MAX_TEXTO_NOTA}")
        self._vista_previa()

    def _vista_previa(self):
        if self.vista is not None:
            self.caja_vista.removeWidget(self.vista)
            self.vista.deleteLater()
        c = self.cancion
        nota = None if c is None else {"id": 1, "cancion": c, "texto": self.texto.text().strip(),
                                       "creado": None, "vence": None, "es_mia": True, "estilo": self.estilo()}
        self.vista = BurbujaNota(nota, invitar=True, ancho=200 if nota else 170, animar=False)
        self.vista.pulsado.connect(self._elegir)
        self.caja_vista.insertWidget(1, self.vista)
        self.fila.poner(c)
        self.bt.setEnabled(c is not None and not self._ocupado)

    def estilo(self):
        d = getattr(self, "diseno", None)
        return PS.estilo_nota_valido(d.currentData() if d is not None else None)

    def _elegir(self):
        r = elegir_cancion(self.ctx, self, "La canción de tu nota")
        if r is None:
            return
        self.poner_cancion(r[0])

    def poner_cancion(self, c):
        self.cancion = PS.cancion_limpia(c)
        self.error.hide()
        self._vista_previa()

    def publicar(self):
        if self.cancion is None or self._ocupado:
            return
        self._ocupado = True
        self.bt.setEnabled(False)
        self.bt.setText("Publicando…")

        def listo(n):
            self.nota = n
            self.accept()

        def fallo(e):
            self._ocupado = False
            self.bt.setText("Publicar nota" if self.actual is None else "Cambiar nota")
            self.bt.setEnabled(True)
            self.error.setText(S.explicar(e, "publicar tu nota"))
            self.error.show()
        en_segundo_plano(self.api.publicar_nota, self.cancion, self.texto.text(), self.estilo(), ok=listo, error=fallo,
                         dueno=self, urgente=True)


class Vinilo(_Vivo):
    """El disco de la nota: la carátula en el centro de un vinilo que gira."""

    def __init__(self, url, color, lado=190, animar=True, padre=None):
        super().__init__(padre, animar)
        self.color = color
        self.lado = lado
        self.setFixedSize(lado + 40, lado + 40)
        self.pm = None
        yo, centro = self, int(lado * 0.55)

        def listo(pm):
            try:
                yo.pm = pm
                yo.update()
            except RuntimeError:
                pass
        if url:
            self.pm = imagenes.pedir(url, centro, centro, "redonda", 0, listo)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHints(QPainter.Antialiasing | QPainter.SmoothPixmapTransform)
        c = QPointF(self.width() / 2, self.height() / 2)
        r = self.lado / 2
        halo = QRadialGradient(c, r + 20)
        halo.setColorAt(0.7, qc(self.color, 0.30))
        halo.setColorAt(1, qc(self.color, 0.0))
        p.setPen(Qt.NoPen)
        p.setBrush(halo)
        p.drawEllipse(c, r + 20, r + 20)
        g = QRadialGradient(c, r)
        g.setColorAt(0.3, QColor("#2A2D35"))
        g.setColorAt(1, QColor("#0B0C10"))
        p.setBrush(g)
        p.drawEllipse(c, r, r)
        p.setBrush(Qt.NoBrush)
        p.setPen(QPen(QColor(255, 255, 255, 16), 1))
        for f in (0.92, 0.8, 0.68):
            p.drawEllipse(c, r * f, r * f)
        p.save()
        p.translate(c)
        p.rotate((self.t() * 45.0) % 360.0)
        cr = self.lado * 0.55 / 2
        if self.pm is not None and not self.pm.isNull():
            p.drawPixmap(QRectF(-cr, -cr, 2 * cr, 2 * cr), self.pm, QRectF(self.pm.rect()))
        else:
            gg = QLinearGradient(-cr, -cr, cr, cr)
            gg.setColorAt(0, qc(self.color))
            gg.setColorAt(1, QColor("#111318"))
            p.setPen(Qt.NoPen)
            p.setBrush(gg)
            p.drawEllipse(QPointF(0, 0), cr, cr)
        # un brillo que delata el giro
        p.setPen(QPen(QColor(255, 255, 255, 60), 2))
        p.drawArc(QRectF(-r * 0.86, -r * 0.86, r * 1.72, r * 1.72), 30 * 16, 40 * 16)
        p.restore()
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#0B0C10"))
        p.drawEllipse(c, 6, 6)


class DialogoVerNota(QDialog):
    """Ver una nota: la canción en grande, el texto, escucharla y reaccionar (amigos) o ver quién
    reaccionó y cambiarla o borrarla (la mía). `cambio(nota | None)` avisa cómo quedó."""

    cambio = Signal(object)

    def __init__(self, ctx, api, nota, usuario="", nombre="", puede_reaccionar=False, publico=False, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Nota musical", 440)
        self.ctx, self.api, self.n = ctx, api, nota
        self.usuario, self.nombre, self.puede = usuario, nombre, puede_reaccionar
        self.publico = publico
        self._ocupado = False
        self._enviando = False
        self.campo = None
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(24, 20, 24, 18)
        self.v.setSpacing(8)
        self._pintar()

    def _pintar(self):
        PC.limpiar(self.v)
        n = self.n
        quien = self.nombre or (f"@{self.usuario}" if self.usuario else "")
        t = titulo_dialogo("Tu nota" if n["es_mia"] else f"Nota de {quien}", 18)
        t.setAlignment(Qt.AlignHCenter)
        self.v.addWidget(t)
        horas = PS.horas_restantes(n)
        if horas > 0:
            h = PC.etiqueta(PS.texto_horas(horas), f"color:{C['texto3']};font-size:11.5px;", False)
            h.setAlignment(Qt.AlignHCenter)
            self.v.addWidget(h)
        self.vinilo = Vinilo(n["cancion"]["miniatura"], C["acento"], 190, animar=not quieto(self.ctx))
        self.v.addWidget(self.vinilo, 0, Qt.AlignHCenter)
        if n["texto"]:
            q = PC.etiqueta(f"“{n['texto']}”", "font-size:19px;font-weight:800;font-style:italic;")
            q.setAlignment(Qt.AlignHCenter)
            self.v.addWidget(q)
        tt = PC.etiqueta(n["cancion"]["titulo"], "font-size:16px;font-weight:800;")
        tt.setAlignment(Qt.AlignHCenter)
        self.v.addWidget(tt)
        if n["cancion"]["artista"]:
            a = PC.etiqueta(n["cancion"]["artista"], f"color:{C['texto2']};")
            a.setAlignment(Qt.AlignHCenter)
            self.v.addWidget(a)
        if n.get("etiquetas"):
            # con quién: cada @ abre su perfil
            enlaces = [f"<a href='{html.escape(p['usuario'])}' style='color:{C['acento']};text-decoration:none;"
                       f"font-weight:800'>@{html.escape(p['usuario'])}</a>" for p in n["etiquetas"]]
            lista = enlaces[0] if len(enlaces) == 1 else ", ".join(enlaces[:-1]) + " y " + enlaces[-1]
            et = QLabel(f"<span style='color:{C['texto2']}'>con </span>{lista}")
            et.setObjectName("etiquetas_nota")
            et.setTextFormat(Qt.RichText)
            et.setWordWrap(True)
            et.setAlignment(Qt.AlignHCenter)
            et.setToolTip(PS.frase_etiquetas(n["etiquetas"]))
            et.linkActivated.connect(self._abrir_perfil)
            self.v.addWidget(et)
        self.bt_escuchar = PC.boton("Escuchar", "principal", "reproducir", al_pulsar=self.escuchar)
        self.v.addWidget(self.bt_escuchar, 0, Qt.AlignHCenter)
        if not n["es_mia"] and self.puede:
            # me gusta (corazón) y responder con un mensaje que llega por el chat; sin emojis
            fila = QHBoxLayout()
            fila.setSpacing(6)
            self.bt_me_gusta = BotonMeGusta(PS.me_gusta(n), self.dar_me_gusta)
            fila.addWidget(self.bt_me_gusta)
            texto_antes = self.campo.text() if getattr(self, "campo", None) is not None else ""
            self.campo = QLineEdit()
            self.campo.setPlaceholderText("Responder…")
            self.campo.setMaxLength(PS.MAX_RESPUESTA_NOTA)
            self.campo.setText(texto_antes)
            self.campo.setMinimumHeight(38)
            self.campo.setStyleSheet(f"QLineEdit{{background:{C['superficie2']};border:none;border-radius:19px;"
                                     f"padding:0 14px;color:{C['texto']};}}")
            self.campo.returnPressed.connect(self.responder)
            fila.addWidget(self.campo, 1)
            self.bt_enviar = PC.boton("Enviar", "principal", ayuda="Enviar", al_pulsar=self.responder)
            fila.addWidget(self.bt_enviar)
            self.v.addSpacing(6)
            self.v.addLayout(fila)
        if n["es_mia"]:
            self.v.addSpacing(8)
            rs = n.get("reacciones") or []
            self.v.addWidget(PC.etiqueta("Aún no hay me gusta" if not rs else
                                         ("Le gustó a 1 persona" if len(rs) == 1 else f"Le gustó a {len(rs)} personas"),
                                         "font-weight:800;", False))
            for r in rs[:30]:
                self.v.addWidget(self._fila_reaccion(r))
            pie = QHBoxLayout()
            pie.addWidget(PC.boton("Borrar", "contorno", "papelera", al_pulsar=self.borrar))
            pie.addWidget(PC.boton("Cambiar", "contorno", "editar", al_pulsar=self.cambiar))
            pie.addStretch(1)
            pie.addWidget(PC.boton("Cerrar", "contorno", al_pulsar=self.accept))
            self.v.addLayout(pie)
        else:
            self.v.addSpacing(6)
            self.v.addWidget(PC.boton("Cerrar", "contorno", al_pulsar=self.accept), 0, Qt.AlignRight)

    def _fila_reaccion(self, r):
        f = QFrame()
        f.setObjectName("fila_reaccion")
        f.setCursor(Qt.PointingHandCursor)
        f.setStyleSheet(f"QFrame#fila_reaccion{{background:transparent;border-radius:10px;}}"
                        f"QFrame#fila_reaccion:hover{{background:{C['superficie2']};}}")
        h = QHBoxLayout(f)
        h.setContentsMargins(6, 4, 8, 4)
        pe = r["persona"]
        h.addWidget(PC.Avatar(36, PS.visible(pe), None, pe.get("foto_url"), marco=pe.get("marco")))
        h.addWidget(PC.etiqueta(PS.visible(pe), "font-weight:700;", False), 1)
        corazon = QLabel()
        corazon.setPixmap(iconos.pixmap("corazon_lleno", 18, COLOR_ME_GUSTA))
        corazon.setToolTip("Le gustó")
        h.addWidget(corazon)
        f.mousePressEvent = lambda _e, u=pe["usuario"]: self._abrir_perfil(u)
        return f

    def _abrir_perfil(self, usuario):
        self.accept()
        try:
            self.ctx.navegar({"pagina": "perfil", "usuario": usuario})
        except Exception:  # noqa: BLE001
            pass

    def escuchar(self):
        if not self.n["es_mia"] and self.usuario:
            en_segundo_plano(self.api.registrar_escucha, self.usuario, "nota", urgente=True)
        pista = PS.pista_de_cancion(self.n["cancion"])
        if pista and hasattr(self.ctx, "reproducir_pista"):
            self.ctx.reproducir_pista(pista)

    def dar_me_gusta(self):
        """El corazón: se pinta al momento; si el servidor no lo acepta, vuelve como estaba (sin avisos)."""
        if self._ocupado:
            return
        antes = self.n
        si = not PS.me_gusta(antes)
        self._ocupado = True
        self.n = PS.con_me_gusta(antes, si)
        self.bt_me_gusta.poner(si)

        def listo(r):
            self._ocupado = False
            if r is not None:
                self.n = r
                self.bt_me_gusta.poner(PS.me_gusta(r))
            self.cambio.emit(self.n)

        def fallo(_err):
            self._ocupado = False
            self.n = antes
            self.bt_me_gusta.poner(PS.me_gusta(antes))
        en_segundo_plano(self.api.me_gusta_nota, self.n["id"], si, ok=listo, error=fallo, dueno=self, urgente=True)

    def responder(self):
        """Responder: llega como mensaje al chat con su autor, con la nota citada."""
        texto = PS.limpiar_respuesta_nota(self.campo.text())
        if not texto or self._enviando:
            return
        self._enviando = True
        self.bt_enviar.setEnabled(False)
        api, nota, usuario = self.api, self.n, self.usuario

        def mandar():
            try:
                return api.responder_nota(nota["id"], texto)
            except Exception as e:  # noqa: BLE001
                # el servidor aún no tiene responder_nota: por el chat de siempre
                if not PS.falta_en_servidor(e):
                    raise
                from ... import chat as CH
                ch = CH.Chat(api.sesion)
                p = ch.buscar(usuario)
                if not p or p.get("relacion") != "amigo":
                    raise PS.ErrorNube("Solo sus amigos pueden responder a su nota.") from None
                chat_id = ch.abrir(p["id"])
                ch.enviar(chat_id, pista=PS.tarjeta_respuesta_nota(nota))
                ch.enviar(chat_id, texto=texto)
                return chat_id

        def listo(_r):
            self._enviando = False
            self.bt_enviar.setEnabled(True)
            self.campo.clear()
            quien = self.nombre or f"@{self.usuario}"
            PC.aviso(self.ctx, f"Enviado. A {quien} le llega por el chat.")

        def fallo(err):
            self._enviando = False
            self.bt_enviar.setEnabled(True)
            PC.aviso(self.ctx, S.explicar(err, "responder a la nota"))
        en_segundo_plano(mandar, ok=listo, error=fallo, dueno=self, urgente=True)

    def borrar(self, confirmado=False):
        if not confirmado and not PC.confirmar(self, "Borrar tu nota", "¿Borrar tu nota? Dejará de verse en tu "
                                               "perfil y en la fila de tus amigos.", "Borrar"):
            return

        def listo(_r):
            self.cambio.emit(None)
            PC.aviso(self.ctx, "Borraste tu nota.")
            self.accept()
        en_segundo_plano(self.api.borrar_nota, ok=listo,
                         error=lambda e: PC.aviso(self.ctx, S.explicar(e, "borrar tu nota")),
                         dueno=self, urgente=True)

    def cambiar(self):
        d = DialogoPublicarNota(self.ctx, self.api, self.publico, self.n, self)
        if d.exec() == QDialog.Accepted and d.nota is not None:
            self.cambio.emit(d.nota)
            self.accept()


# ============================================================ canción de presentación
class SonadorPresentacion:
    """Hace sonar ~15 s de la canción de presentación con el reproductor de la app, SIN pisar lo que
    suena: solo arranca si no hay música sonando ni cargando. Se calla sola al cumplir el tiempo (contado
    desde que de verdad empieza a sonar), con `callar()` o si la persona pone otra cosa."""

    def __init__(self, ctx, presentacion, largo=PS.DURACION_PRESENTACION, al_terminar=None, titulo=""):
        self.ctx = ctx
        self.pr = presentacion
        self.largo = largo
        self.al_terminar = al_terminar
        self.titulo = titulo
        self.activo = False
        self._reloj = QTimer()
        self._reloj.setSingleShot(True)
        self._reloj.timeout.connect(self.callar)
        self._conectado = False
        self.foto = None

    @property
    def r(self):
        return getattr(self.ctx, "reproductor", None)

    def puede_sonar(self):
        r = self.r
        if r is None or not hasattr(r, "probar_tramo") or self.pr is None:
            return False
        cast = getattr(r, "cast", None)
        if cast is not None and getattr(cast, "activo", False):
            return False
        return getattr(r, "estado", "parado") not in ("sonando", "cargando")

    def es_nuestra(self):
        a = getattr(self.r, "actual", None) or {}
        return isinstance(a, dict) and a.get("video_id") == self.pr["cancion"]["video_id"]

    def iniciar(self):
        if not self.puede_sonar():
            return False
        r = self.r
        pista = PS.pista_de_cancion(self.pr["cancion"])
        # lo que había en la cola (parado o en pausa) se devuelve tal cual al callarse
        self.foto = r.recordar_cola() if hasattr(r, "recordar_cola") else None
        r.probar_tramo(pista, self.pr.get("inicio", 0), segundos=self.largo + 45,
                       contexto={"tipo": "perfil", "id": "presentacion",
                                 "titulo": self.titulo or "Canción de presentación"},
                       aviso_fin="")
        self.activo = True
        try:
            r.estado_cambio.connect(self._al_estado)
            r.pista_cambio.connect(self._al_pista)
            self._conectado = True
        except Exception:  # noqa: BLE001
            self._conectado = False
        if getattr(r, "estado", "") == "sonando" and self.es_nuestra():
            self._reloj.start(int(self.largo * 1000))
        return True

    def _desconectar(self):
        if not self._conectado:
            return
        self._conectado = False
        try:
            self.r.estado_cambio.disconnect(self._al_estado)
            self.r.pista_cambio.disconnect(self._al_pista)
        except (RuntimeError, TypeError):
            pass

    def _al_estado(self, estado):
        if self.activo and estado == "sonando" and self.es_nuestra() and not self._reloj.isActive():
            self._reloj.start(int(self.largo * 1000))

    def _al_pista(self, _pista):
        if self.activo and not self.es_nuestra():
            self.soltar()             # la persona puso otra cosa: no se toca

    def _fin(self):
        self.activo = False
        self._reloj.stop()
        self._desconectar()
        if self.al_terminar:
            try:
                self.al_terminar()
            except RuntimeError:
                pass

    def callar(self):
        """Pausa el fragmento si lo que suena sigue siendo él."""
        if not self.activo:
            return
        r = self.r
        self._desconectar()           # lo que emita el reproductor al devolver la cola ya no nos toca
        try:
            if self.es_nuestra():
                if hasattr(r, "devolver_cola"):
                    r.devolver_cola(self.foto)
                else:
                    if getattr(r, "estado", "") in ("sonando", "cargando"):
                        r.pausar()
                    if hasattr(r, "soltar_tramo"):
                        r.soltar_tramo()
        except RuntimeError:
            pass
        self._fin()

    def soltar(self):
        """Deja de vigilarlo sin pausar (se va a escuchar completa o ya suena otra cosa)."""
        if not self.activo:
            return
        try:
            if hasattr(self.r, "soltar_tramo") and self.es_nuestra():
                self.r.soltar_tramo()
        except RuntimeError:
            pass
        self._fin()


class _Ecualizador(_Vivo):
    def __init__(self, color, padre=None):
        super().__init__(padre, True)
        self.color = color
        self.setFixedSize(14, 12)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(self.color))
        t = self.t() / 0.9
        for i in range(3):
            alto = 4 + 7 * abs(0.5 + 0.5 * math.sin((t + i * 0.33) * 2 * math.pi))
            p.drawRoundedRect(QRectF(i * 4.5, 12 - alto, 3, alto), 1.5, 1.5)


class Invitacion(QPushButton):
    """Una invitación punteada: «Canción de presentación · Elige un fragmento…»."""

    def __init__(self, icono, titulo, texto, color, al_pulsar=None, padre=None):
        super().__init__(padre)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setObjectName("invitacion_social")
        self.setStyleSheet(f"QPushButton#invitacion_social{{background:{PC.mezclar(C['panel'], color, 0.06)};"
                           f"border:1.5px dashed {PC.mezclar(C['panel'], color, 0.6)};border-radius:16px;"
                           f"text-align:left;}}QPushButton#invitacion_social:hover{{"
                           f"background:{PC.mezclar(C['panel'], color, 0.12)};}}")
        h = QHBoxLayout(self)
        h.setContentsMargins(14, 12, 14, 12)
        h.setSpacing(12)
        ic = QLabel()
        ic.setFixedSize(40, 40)
        ic.setAlignment(Qt.AlignCenter)
        ic.setPixmap(iconos.pixmap(icono, 20, color))
        ic.setStyleSheet(f"background:{PC.rgba(color, 0.16)};border-radius:20px;")
        h.addWidget(ic)
        col = QVBoxLayout()
        col.setSpacing(1)
        col.addWidget(PC.etiqueta(titulo, "font-weight:800;font-size:13.5px;", False))
        col.addWidget(PC.etiqueta(texto, f"color:{C['texto2']};font-size:12px;"))
        h.addLayout(col, 1)
        mas = QLabel()
        mas.setPixmap(iconos.pixmap("mas", 20, color))
        mas.setStyleSheet("background:transparent;")
        h.addWidget(mas)
        for w in self.findChildren(QLabel):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setMinimumHeight(66)
        if al_pulsar:
            self.clicked.connect(lambda _=False: al_pulsar())


class FranjaPresentacion(QWidget):
    """La franja de la canción de presentación. En el perfil de otra persona suena sola un fragmento
    (≈15 s) si no hay música sonando y no se apagó en este equipo; un clic la calla. En el mío solo
    se ve (y se cambia con el lápiz)."""

    def __init__(self, ctx, presentacion, usuario, color, api=None, propia=False, al_editar=None,
                 sonar_sola=True, sonador=None, padre=None):
        super().__init__(padre)
        self.ctx, self.pr, self.usuario, self.color = ctx, presentacion, usuario, color
        self.api, self.propia, self.al_editar = api, propia, al_editar
        self.sonador = None
        self.sonando = False
        if sonador is not None and sonador.activo:
            # la página se volvió a pintar con el fragmento sonando: esta franja lo hereda
            self.sonador = sonador
            sonador.al_terminar = self._termino
            self.sonando = True
            sonar_sola = False
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(0, 0, 0, 0)
        self.v.setSpacing(4)
        self._pintar()
        if not propia and sonar_sola and presentacion is not None:
            QTimer.singleShot(350, self, self.quizas_sonar)

    def _pintar(self):
        PC.limpiar(self.v)
        pr = self.pr
        if pr is None:
            self.setVisible(self.propia)
            if self.propia:
                self.v.addWidget(Invitacion("lista", "Canción de presentación",
                                            "Elige un fragmento que suene cuando alguien abra tu perfil.",
                                            self.color, self.al_editar))
            return
        tono = self.color
        f = QFrame()
        f.setObjectName("franja_presentacion")
        alfa = 0.32 if self.sonando else 0.18
        f.setStyleSheet(f"QFrame#franja_presentacion{{background:qlineargradient(x1:0,y1:0,x2:1,y2:0,"
                        f"stop:0 {PC.mezclar(C['panel'], tono, alfa)},stop:0.7 {C['panel']},stop:1 {C['panel']});"
                        f"border:1px solid {PC.rgba(tono, 0.6 if self.sonando else 0.3)};border-radius:29px;}}")
        h = QHBoxLayout(f)
        h.setContentsMargins(9, 8, 8, 8)
        h.setSpacing(10)
        por = Portada(40, forma="redonda")
        por.set_url(pr["cancion"]["miniatura"])
        h.addWidget(por)
        col = QVBoxLayout()
        col.setSpacing(0)
        arriba = QHBoxLayout()
        arriba.setSpacing(6)
        if self.sonando:
            arriba.addWidget(_Ecualizador(PC.mezclar(tono, "#FFFFFF", 0.4)))
        rot = ("SONANDO SU PRESENTACIÓN" if self.sonando else
               ("TU PRESENTACIÓN" if self.propia else "SU PRESENTACIÓN"))
        arriba.addWidget(PC.etiqueta(rot, f"color:{PC.mezclar(tono, '#FFFFFF', 0.5)};font-size:10.5px;"
                                          "font-weight:800;letter-spacing:0.6px;", False))
        arriba.addStretch(1)
        col.addLayout(arriba)
        c = pr["cancion"]
        t = PC.etiqueta(f"{c['titulo']} · {c['artista']}" if c["artista"] else c["titulo"],
                        "font-size:13.5px;font-weight:700;", False)
        t.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        col.addWidget(t)
        h.addLayout(col, 1)
        if self.sonando:
            self.bt_silenciar = PC.boton_redondo("altavoz_mute", "Silenciar", self.callar, 36)
            h.addWidget(self.bt_silenciar)
        else:
            self.bt_escuchar = PC.boton_redondo("reproducir", "Escuchar completa", self.escuchar_completa, 36,
                                                color=PC.texto_sobre(tono), fondo=tono)
            h.addWidget(self.bt_escuchar)
        if self.propia and self.al_editar is not None:
            h.addWidget(PC.boton_redondo("editar", "Cambiar mi presentación", self.al_editar, 36))
        self.v.addWidget(f)
        self.setVisible(True)

    def ofrecer_apagar(self):
        fila = QHBoxLayout()
        fila.setContentsMargins(12, 0, 0, 0)
        fila.addWidget(PC.etiqueta("¿Prefieres que no suenen solas al abrir perfiles?",
                                   f"color:{C['texto3']};font-size:11.5px;", False), 1)
        self.bt_no_sonar = PC.boton("No volver a sonar", "contorno", al_pulsar=self.no_volver_a_sonar)
        fila.addWidget(self.bt_no_sonar)
        self.v.addLayout(fila)

    def no_volver_a_sonar(self):
        PS.poner_presentaciones_suenan(getattr(self.ctx, "ajustes", None), False)
        PC.aviso(self.ctx, "Listo: las presentaciones ya no sonarán solas.")
        self._pintar()

    def quizas_sonar(self):
        if self.pr is None or self.propia or not self.isVisible():
            return False
        if not PS.presentaciones_suenan(getattr(self.ctx, "ajustes", None)):
            return False
        s = SonadorPresentacion(self.ctx, self.pr, al_terminar=self._termino,
                                titulo=f"Presentación de @{self.usuario}")
        if not s.puede_sonar():
            return False
        self.sonador = s
        if not s.iniciar():
            self.sonador = None
            return False
        self.sonando = True
        self._pintar()
        if self.api is not None:
            en_segundo_plano(self.api.registrar_escucha, self.usuario, "presentacion", urgente=True)
        return True

    def _termino(self):
        try:
            if self.sonando:
                self.sonando = False
                self._pintar()
        except RuntimeError:
            pass

    def callar(self):
        s = self.sonador
        if s is None:
            return
        self.sonador = None
        s.al_terminar = None
        s.callar()
        self.sonando = False
        self._pintar()
        self.ofrecer_apagar()

    def escuchar_completa(self):
        if self.pr is None:
            return
        s = self.sonador
        if s is not None:
            s.al_terminar = None
            s.soltar()              # que no la pause al cumplir los 15 s
            self.sonador = None
        self.sonando = False
        self._pintar()
        if not self.propia and self.api is not None:
            en_segundo_plano(self.api.registrar_escucha, self.usuario, "presentacion", urgente=True)
        pista = PS.pista_de_cancion(self.pr["cancion"])
        if pista and hasattr(self.ctx, "reproducir_pista"):
            self.ctx.reproducir_pista(pista)

    def salir(self):
        """Al dejar el perfil, el fragmento se calla (si lo que suena sigue siendo él)."""
        s = self.sonador
        if s is not None:
            self.sonador = None
            s.al_terminar = None
            s.callar()
            self.sonando = False


class DialogoPresentacion(QDialog):
    """Elegir la canción de presentación y desde qué segundo suena. `resultado`: la nueva o None (quitar)."""

    def __init__(self, ctx, actual=None, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Canción de presentación", 500)
        self.ctx = ctx
        self.actual = actual
        self.cancion = None if (actual or {}).get("de_portada") else (actual or {}).get("cancion")
        self.resultado = None
        self.quitar = False
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(10)
        v.addWidget(titulo_dialogo("Canción de presentación"))
        v.addWidget(secundario("Cuando alguien abra tu perfil sonarán unos 15 segundos (si no está escuchando otra "
                               "cosa). Puede silenciarla con un clic."))
        self.fila = _FilaCancion()
        self.fila.clicked.connect(self._elegir)
        v.addWidget(self.fila)
        self.zona_inicio = QWidget()
        zi = QVBoxLayout(self.zona_inicio)
        zi.setContentsMargins(0, 6, 0, 0)
        zi.setSpacing(4)
        cab = QHBoxLayout()
        cab.addWidget(PC.etiqueta("Empieza en", "font-weight:800;", False), 1)
        self.et_inicio = PC.etiqueta("0:00", f"font-weight:900;font-size:16px;color:{C['acento']};", False)
        cab.addWidget(self.et_inicio)
        zi.addLayout(cab)
        self.deslizador = QSlider(Qt.Horizontal)
        self.deslizador.setRange(0, PS.MAX_INICIO // 5)
        self.deslizador.setValue(int((actual or {}).get("inicio", 0)) // 5)
        self.deslizador.valueChanged.connect(self._cambio_inicio)
        zi.addWidget(self.deslizador)
        zi.addWidget(PC.etiqueta("Consejo: empieza en el estribillo, es lo que más engancha.",
                                 f"color:{C['texto3']};font-size:11.5px;"))
        v.addWidget(self.zona_inicio)
        pie = QHBoxLayout()
        if actual is not None and not actual.get("de_portada"):
            pie.addWidget(PC.boton("Quitar", "contorno", al_pulsar=self._quitar))
        pie.addStretch(1)
        pie.addWidget(PC.boton("Cancelar", "contorno", al_pulsar=self.reject))
        self.bt_guardar = PC.boton("Guardar", "principal", al_pulsar=self._guardar)
        pie.addWidget(self.bt_guardar)
        v.addLayout(pie)
        self._repintar()

    @property
    def inicio(self):
        return self.deslizador.value() * 5

    def _cambio_inicio(self, *_):
        self.et_inicio.setText(PS.tiempo(self.inicio))

    def _repintar(self):
        self.fila.poner(self.cancion)
        self.zona_inicio.setVisible(self.cancion is not None)
        self.bt_guardar.setEnabled(self.cancion is not None)
        self._cambio_inicio()

    def _elegir(self):
        r = elegir_cancion(self.ctx, self, "Tu canción de presentación")
        if r is not None:
            self.poner_cancion(*r)

    def poner_cancion(self, c, duracion=0):
        self.cancion = PS.cancion_limpia(c)
        # por defecto, cerca del estribillo: un tercio de la canción (si se sabe cuánto dura)
        dur = int(duracion or 0)
        self.deslizador.setValue(min(PS.MAX_INICIO, round(dur / 3)) // 5 if dur > 60 else 0)
        self._repintar()

    def _quitar(self):
        self.quitar = True
        self.resultado = None
        self.accept()

    def _guardar(self):
        if self.cancion is None:
            return
        self.resultado = {"cancion": self.cancion, "inicio": self.inicio, "de_portada": False}
        self.accept()


# ============================================================ vitrina musical
class _PiezaVista(QPushButton):
    def __init__(self, pieza, color, lado=150, padre=None):
        super().__init__(padre)
        self.pieza = pieza
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setStyleSheet("QPushButton{background:transparent;border:none;text-align:left;}")
        self.setToolTip(("Lista: " if pieza["tipo"] == "lista" else "Canción: ") + PS.titulo_pieza(pieza))
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(6)
        caja = QWidget()
        caja.setFixedSize(lado, lado)
        caja.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        por = Portada(lado, radio=16, icono="lista" if pieza["tipo"] == "lista" else "musica", padre=caja)
        por.set_url(PS.imagen_pieza(pieza))
        from PySide6.QtWidgets import QGraphicsDropShadowEffect
        sombra = QGraphicsDropShadowEffect(por)
        sombra.setBlurRadius(30)
        sombra.setOffset(0, 8)
        sombra.setColor(qc(color, 0.55))
        por.setGraphicsEffect(sombra)
        marca = QLabel(caja)
        marca.setPixmap(iconos.pixmap("lista" if pieza["tipo"] == "lista" else "estrella", 12, "#FFFFFF"))
        marca.setText("")
        marca.setFixedSize(26 if not (pieza["tipo"] == "lista" and not pieza.get("publica", True)) else 40, 20)
        marca.setAlignment(Qt.AlignCenter)
        marca.setStyleSheet("background:rgba(0,0,0,0.6);border-radius:10px;")
        marca.move(7, lado - 27)
        if pieza["tipo"] == "lista" and not pieza.get("publica", True):
            marca.setToolTip("Privada: solo tú la ves")
            candado = QLabel(caja)
            candado.setPixmap(iconos.pixmap("candado", 11, "#DDDDDD"))
            candado.setStyleSheet("background:transparent;")
            candado.move(29, lado - 23)
        v.addWidget(caja)
        t = PC.etiqueta(PS.titulo_pieza(pieza), "font-size:13px;font-weight:800;", False)
        t.setFixedWidth(lado)
        t.setText(QFontMetrics(_fuente(13, QFont.ExtraBold)).elidedText(PS.titulo_pieza(pieza), Qt.ElideRight, lado))
        v.addWidget(t)
        d = PC.etiqueta(PS.detalle_pieza(pieza), f"color:{C['texto3']};font-size:11.5px;", False)
        d.setFixedWidth(lado)
        d.setText(QFontMetrics(_fuente(11.5)).elidedText(PS.detalle_pieza(pieza), Qt.ElideRight, lado))
        v.addWidget(d)
        for w in self.findChildren(QWidget):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setFixedSize(lado, lado + 46)


class VitrinaMusical(QFrame):
    """Hasta 3 listas o canciones fijas para presumir, con carátulas grandes que brillan."""

    abrir = Signal(dict)

    def __init__(self, piezas, color, propia=False, al_editar=None, padre=None):
        super().__init__(padre)
        self.setObjectName("tarjeta_social")
        self.setStyleSheet(f"QFrame#tarjeta_social{{background:{C['panel']};border:1px solid {C['borde']};"
                           "border-radius:16px;}")
        v = QVBoxLayout(self)
        v.setContentsMargins(20, 16, 20, 18)
        v.setSpacing(12)
        cab = QHBoxLayout()
        cab.addWidget(PC.titulo_seccion("Mi vitrina" if propia else "Su vitrina",
                                        "Las listas y canciones que me representan." if propia else
                                        "Las listas y canciones que eligió para presumir."), 1)
        if propia and al_editar is not None:
            self.bt_elegir = PC.boton("Elegir", "contorno", "editar", al_pulsar=al_editar)
            cab.addWidget(self.bt_elegir, 0, Qt.AlignTop)
        v.addLayout(cab)
        if not piezas:
            v.addWidget(Invitacion("estrella", "Presume tu música", "Fija hasta 3 listas o canciones que te representen.",
                                   color, al_editar))
        else:
            fila = QHBoxLayout()
            fila.setSpacing(18)
            self.vistas = []
            for x in piezas[:PS.MAX_VITRINA]:
                b = _PiezaVista(x, color)
                b.clicked.connect(lambda _=False, x=x: self.abrir.emit(x))
                fila.addWidget(b)
                self.vistas.append(b)
            fila.addStretch(1)
            v.addLayout(fila)
        self.setVisible(bool(piezas) or propia)


class DialogoVitrina(QDialog):
    """Elegir la vitrina: mis listas (las privadas solo las veo yo) y canciones del buscador. Hasta 3,
    ordenables (arrastrando o con las flechas)."""

    def __init__(self, ctx, actual, mis_listas, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Tu vitrina", 540)
        self.resize(560, 600)
        self.ctx = ctx
        self.v_piezas = [dict(x) for x in (actual or [])][:PS.MAX_VITRINA]
        self.listas = [l for l in (mis_listas or []) if isinstance(l, dict) and l.get("id")]
        self.resultado = None
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(10)
        cab = QHBoxLayout()
        cab.addWidget(titulo_dialogo("Tu vitrina"), 1)
        self.contador = PC.etiqueta("", f"font-weight:900;color:{C['acento']};font-size:15px;", False)
        cab.addWidget(self.contador)
        v.addLayout(cab)
        v.addWidget(secundario("Elige hasta 3 cosas para presumir. Una lista privada solo la ves tú: hazla pública "
                               "para que la vean los demás."))
        self.lista = QListWidget()
        self.lista.setDragDropMode(QAbstractItemView.InternalMove)
        self.lista.setDefaultDropAction(Qt.MoveAction)
        self.lista.setFixedHeight(3 * 60 + 14)
        self.lista.setUniformItemSizes(True)
        self.lista.setVerticalScrollBarPolicy(Qt.ScrollBarAlwaysOff)
        self.lista.setIconSize(QSize(40, 40))
        self.lista.setStyleSheet(f"QListWidget{{background:{C['superficie']};border:1px solid {C['borde']};"
                                 f"border-radius:12px;padding:4px;}}QListWidget::item{{border-radius:8px;"
                                 f"padding-left:6px;}}QListWidget::item:selected{{background:{C['superficie3']};}}")
        self.lista.model().rowsMoved.connect(lambda *_: self._leer_orden())
        v.addWidget(self.lista)
        botones = QHBoxLayout()
        botones.setSpacing(6)
        botones.addWidget(PC.boton("Subir", "contorno", al_pulsar=lambda: self.mover(-1)))
        botones.addWidget(PC.boton("Bajar", "contorno", al_pulsar=lambda: self.mover(1)))
        botones.addWidget(PC.boton("Quitar", "contorno", "cerrar", al_pulsar=self.quitar_elegida))
        botones.addStretch(1)
        self.bt_cancion = PC.boton("Fijar una canción…", "contorno", "musica", al_pulsar=self._agregar_cancion)
        botones.addWidget(self.bt_cancion)
        v.addLayout(botones)
        self.aviso = PC.etiqueta("", f"color:{C['texto3']};font-size:11.5px;", False)
        v.addWidget(self.aviso)
        if self.listas:
            v.addWidget(PC.etiqueta("MIS LISTAS", f"color:{C['texto3']};font-size:11px;font-weight:800;"
                                                  "letter-spacing:1px;", False))
        from PySide6.QtWidgets import QScrollArea
        area = QScrollArea()
        area.setWidgetResizable(True)
        area.setFrameShape(QFrame.NoFrame)
        area.setStyleSheet("QScrollArea{background:transparent;border:none;}")
        area.viewport().setAutoFillBackground(False)
        interior = QWidget()
        interior.setStyleSheet("background:transparent;")
        il = QVBoxLayout(interior)
        il.setContentsMargins(0, 0, 4, 0)
        il.setSpacing(2)
        self.casillas = {}
        for l in self.listas:
            total = int(l.get("total") or 0)
            detalle = ("1 canción" if total == 1 else f"{total} canciones") if l.get("publica") else "Privada: solo tú la ves"
            chk = QCheckBox(f"{l.get('nombre') or 'Lista'}  ·  {detalle}")
            chk.setCursor(Qt.PointingHandCursor)
            chk.toggled.connect(lambda si, l=l: self._alternar_lista(l, si))
            self.casillas[str(l["id"])] = chk
            il.addWidget(chk)
        il.addStretch(1)
        area.setWidget(interior)
        v.addWidget(area, 1)
        pie = QHBoxLayout()
        pie.addStretch(1)
        pie.addWidget(PC.boton("Cancelar", "contorno", al_pulsar=self.reject))
        pie.addWidget(PC.boton("Guardar vitrina", "principal", al_pulsar=self._guardar))
        v.addLayout(pie)
        self._repintar()

    def _tiene(self, clave):
        return any(PS.clave_pieza(x) == clave for x in self.v_piezas)

    def _repintar(self):
        self.lista.blockSignals(True)
        self.lista.clear()
        for x in self.v_piezas:
            det = PS.detalle_pieza(x)
            if x["tipo"] == "lista" and not x.get("publica", True):
                det += " · solo tú la ves"
            it = QListWidgetItem(f"{PS.titulo_pieza(x)}\n{det}")
            it.setIcon(iconos.icono("lista" if x["tipo"] == "lista" else "musica", 22, C["texto2"]))
            it.setData(Qt.UserRole, PS.clave_pieza(x))
            it.setSizeHint(QSize(0, 60))
            self.lista.addItem(it)
        self.lista.blockSignals(False)
        lleno = len(self.v_piezas) >= PS.MAX_VITRINA
        self.contador.setText(f"{len(self.v_piezas)}/{PS.MAX_VITRINA}")
        self.bt_cancion.setEnabled(not lleno)
        self.aviso.setText("Ya tienes 3: quita una para añadir otra." if lleno else
                           ("Arrastra para ordenarlas: la primera sale a la izquierda." if self.v_piezas else
                            "Aún no elegiste nada."))
        for lid, chk in self.casillas.items():
            tiene = self._tiene(f"l:{lid}")
            chk.blockSignals(True)
            chk.setChecked(tiene)
            chk.setEnabled(tiene or not lleno)
            chk.blockSignals(False)

    def _leer_orden(self):
        por_clave = {PS.clave_pieza(x): x for x in self.v_piezas}
        nuevo = []
        for i in range(self.lista.count()):
            x = por_clave.get(self.lista.item(i).data(Qt.UserRole))
            if x is not None:
                nuevo.append(x)
        if len(nuevo) == len(self.v_piezas):
            self.v_piezas = nuevo
        QTimer.singleShot(0, self, self._repintar)

    def mover(self, paso):
        i = self.lista.currentRow()
        j = i + paso
        if i < 0 or not 0 <= j < len(self.v_piezas):
            return
        self.v_piezas.insert(j, self.v_piezas.pop(i))
        self._repintar()
        self.lista.setCurrentRow(j)

    def quitar_elegida(self):
        i = self.lista.currentRow()
        if 0 <= i < len(self.v_piezas):
            self.v_piezas.pop(i)
            self._repintar()

    def _alternar_lista(self, l, si):
        clave = f"l:{l['id']}"
        if si and not self._tiene(clave) and len(self.v_piezas) < PS.MAX_VITRINA:
            canciones = l.get("canciones") or []
            mini = next((c.get("miniatura") for c in canciones if isinstance(c, dict) and c.get("miniatura")), "")
            self.v_piezas.append({"tipo": "lista", "id": str(l["id"]), "nombre": l.get("nombre") or "Lista",
                                  "total": int(l.get("total") or 0), "miniatura": mini or "",
                                  "publica": bool(l.get("publica"))})
        elif not si:
            self.v_piezas = [x for x in self.v_piezas if PS.clave_pieza(x) != clave]
        self._repintar()

    def agregar_cancion(self, c):
        c = PS.cancion_limpia(c)
        if c is None or len(self.v_piezas) >= PS.MAX_VITRINA or self._tiene(f"c:{c['video_id']}"):
            return False
        self.v_piezas.append({"tipo": "cancion", "cancion": c})
        self._repintar()
        return True

    def _agregar_cancion(self):
        if len(self.v_piezas) >= PS.MAX_VITRINA:
            return
        r = elegir_cancion(self.ctx, self, "Una canción para tu vitrina")
        if r is not None:
            self.agregar_cancion(r[0])

    def _guardar(self):
        self.resultado = list(self.v_piezas)
        self.accept()


# ============================================================ completa tu perfil
class BarraDegradado(QWidget):
    """La barra de progreso con los colores de Caudal; se llena con una animación corta."""

    def __init__(self, porcentaje, animar=True, padre=None):
        super().__init__(padre)
        self.objetivo = max(0, min(100, int(porcentaje)))
        self.valor = 0.0 if animar else float(self.objetivo)
        self.setFixedHeight(10)
        if animar:
            self.anim = QVariantAnimation(self)
            self.anim.setStartValue(0.0)
            self.anim.setEndValue(float(self.objetivo))
            self.anim.setDuration(900)
            self.anim.valueChanged.connect(self._paso)
            QTimer.singleShot(120, self, self.anim.start)

    def _paso(self, v):
        self.valor = float(v)
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(C["superficie3"]))
        h = self.height()
        p.drawRoundedRect(QRectF(0, 0, self.width(), h), h / 2, h / 2)
        w = self.width() * self.valor / 100.0
        if w > 1:
            g = QLinearGradient(0, 0, self.width(), 0)
            g.setColorAt(0, QColor("#22D3EE"))
            g.setColorAt(0.5, QColor("#7C5CFF"))
            g.setColorAt(1, QColor("#FF4FA3"))
            p.setBrush(g)
            p.drawRoundedRect(QRectF(0, 0, w, h), h / 2, h / 2)


class _AroMini(_Vivo):
    def __init__(self, lado=28, animar=False, check=False, padre=None):
        super().__init__(padre, animar)
        self.check = check
        self.setFixedSize(lado, lado)
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        c = QPointF(self.width() / 2, self.height() / 2)
        pintar_aro(p, c, self.width() / 2 - 5, (self.t() * 60.0) % 360.0, 2.5, brillo=self.animar)
        if self.check:
            p.setPen(QPen(QColor("#FFFFFF"), 2.2, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
            s = self.width() / 28
            ruta = QPainterPath()
            ruta.moveTo(c.x() - 5 * s, c.y())
            ruta.lineTo(c.x() - 1.5 * s, c.y() + 3.5 * s)
            ruta.lineTo(c.x() + 5 * s, c.y() - 4 * s)
            p.drawPath(ruta)


ICONOS_PASOS = {"foto": "usuario", "descripcion": "editar", "nota": "chat", "vitrina": "estrella",
                "presentacion": "lista", "animo": "corazon"}


class ProgresoPerfil(QFrame):
    """«Tu perfil al 67 %»: la barra con sus pasos. Al completarlo, el Aro Caudal (con su interruptor)."""

    paso = Signal(str)
    cambiar_aro = Signal(bool)

    def __init__(self, pasos, completo, usando_aro=True, animar=True, padre=None):
        super().__init__(padre)
        self.setObjectName("progreso_perfil")
        v = QVBoxLayout(self)
        v.setSpacing(8)
        pasos = pasos or {}
        self.chips = {}
        if completo:
            colores = PS.COLORES_ARO
            self.setStyleSheet(f"QFrame#progreso_perfil{{background:qlineargradient(x1:0,y1:0,x2:1,y2:0,"
                               f"stop:0 {PC.mezclar(C['panel'], colores[0], 0.16)},"
                               f"stop:0.5 {PC.mezclar(C['panel'], colores[1], 0.16)},"
                               f"stop:1 {PC.mezclar(C['panel'], colores[2], 0.16)});"
                               f"border:1px solid {PC.mezclar(C['panel'], colores[1], 0.5)};"
                               "border-radius:16px;}")
            v.setContentsMargins(18, 14, 18, 14)
            h = QHBoxLayout()
            h.setSpacing(12)
            h.addWidget(_AroMini(34, animar, check=True))
            col = QVBoxLayout()
            col.setSpacing(0)
            col.addWidget(PC.etiqueta("Perfil completo", "font-weight:900;font-size:14.5px;", False))
            col.addWidget(PC.etiqueta("Desbloqueaste el Aro Caudal para tu foto.", f"color:{C['texto2']};font-size:12px;"))
            h.addLayout(col, 1)
            self.chk_aro = QCheckBox("Usar el Aro Caudal")
            self.chk_aro.setChecked(bool(usando_aro))
            self.chk_aro.setCursor(Qt.PointingHandCursor)
            self.chk_aro.toggled.connect(self.cambiar_aro.emit)
            h.addWidget(self.chk_aro)
            v.addLayout(h)
            return
        self.setStyleSheet(f"QFrame#progreso_perfil{{background:{C['panel']};border:1px solid {C['borde']};"
                           "border-radius:16px;}")
        v.setContentsMargins(20, 16, 20, 16)
        pct = PS.porcentaje_pasos(pasos)
        cab = QHBoxLayout()
        cab.addWidget(PC.etiqueta(f"Tu perfil al {pct} %", "font-size:16px;font-weight:900;", False), 1)
        cab.addWidget(_AroMini(26, False))
        v.addLayout(cab)
        v.addWidget(PC.etiqueta("Complétalo y gana el Aro Caudal para tu foto.", f"color:{C['texto2']};font-size:12.5px;"))
        self.barra = BarraDegradado(pct, animar)
        v.addWidget(self.barra)
        flujo = PC.FlujoChips()
        for k in PS.PASOS:
            hecho = bool(pasos.get(k))
            b = QPushButton(("✓  " if hecho else "") + PS.NOMBRES_PASOS[k])
            if not hecho:
                b.setIcon(iconos.icono(ICONOS_PASOS[k], 14, C["texto2"]))
            b.setCursor(Qt.ArrowCursor if hecho else Qt.PointingHandCursor)
            b.setFocusPolicy(Qt.NoFocus)
            b.setToolTip(f"{PS.NOMBRES_PASOS[k]}: {'listo' if hecho else 'pendiente, haz clic para hacerlo'}")
            exito = C.get("exito", "#2BD576")
            b.setStyleSheet(
                f"QPushButton{{border-radius:13px;padding:5px 12px;font-size:12.5px;font-weight:700;"
                f"background:{PC.rgba(exito, 0.14) if hecho else C['superficie2']};"
                f"border:1px solid {PC.rgba(exito, 0.5) if hecho else C['borde']};"
                f"color:{C['texto2'] if hecho else C['texto']};"
                f"{'text-decoration:line-through;' if hecho else ''}}}"
                + ("" if hecho else f"QPushButton:hover{{border-color:{C['acento']};}}"))
            if not hecho:
                b.clicked.connect(lambda _=False, k=k: self.paso.emit(k))
            self.chips[k] = b
            flujo.agregar(b)
        v.addWidget(flujo)


# ============================================================ visitas de la semana
class TarjetaVisitas(QFrame):
    """Mi semana: visitas, quién escuchó mi música y a quién le gustó mi nota. Clic: quién fue."""

    pulsado = Signal()

    def __init__(self, actividad, color, padre=None):
        super().__init__(padre)
        a = actividad
        self.setObjectName("tarjeta_visitas")
        self.setCursor(Qt.PointingHandCursor)
        self.setStyleSheet(f"QFrame#tarjeta_visitas{{background:{C['panel']};border:1px solid {PC.rgba(color, 0.35)};"
                           f"border-radius:16px;}}QFrame#tarjeta_visitas:hover{{border-color:{PC.rgba(color, 0.7)};}}")
        self.setToolTip("Ver quién pasó por tu perfil")
        v = QVBoxLayout(self)
        v.setContentsMargins(20, 14, 16, 14)
        v.setSpacing(10)
        cab = QHBoxLayout()
        cab.setSpacing(8)
        cab.addWidget(PC.etiqueta("Tu semana en Caudal", "font-weight:900;font-size:14.5px;", False), 1)
        caras = QWidget()
        n = min(4, len(a["personas"]))
        caras.setFixedSize(26 + 16 * max(0, n - 1), 26)
        caras.setStyleSheet("background:transparent;")
        for i, x in enumerate(a["personas"][:4]):
            av = PC.Avatar(26, PS.visible(x["persona"]), color, x["persona"].get("foto_url"), anillo=C["panel"],
                           padre=caras)
            av.move(i * 16, 0)
        caras.setVisible(n > 0)
        cab.addWidget(caras)
        flecha = QLabel()
        flecha.setPixmap(iconos.pixmap("siguiente", 16, C["texto3"]))
        flecha.setStyleSheet("background:transparent;")
        cab.addWidget(flecha)
        v.addLayout(cab)
        fila = QHBoxLayout()
        fila.setSpacing(6)
        for num, rot, ic in ((a["visitas"], "visita" if a["visitas"] == 1 else "visitas", "ojo"),
                             (a["escuchas"], "escuchó" if a["escuchas"] == 1 else "escucharon", "sonando"),
                             (a["reacciones"], "les gustó tu nota", "corazon_lleno")):
            col = QVBoxLayout()
            col.setSpacing(0)
            arriba = QHBoxLayout()
            arriba.addStretch(1)
            i = QLabel()
            i.setPixmap(iconos.pixmap(ic, 16, color))
            i.setStyleSheet("background:transparent;")
            arriba.addWidget(i)
            arriba.addWidget(PC.etiqueta(str(num), "font-size:21px;font-weight:900;", False))
            arriba.addStretch(1)
            col.addLayout(arriba)
            r = PC.etiqueta(rot, f"color:{C['texto3']};font-size:11.5px;", False)
            r.setAlignment(Qt.AlignHCenter)
            col.addWidget(r)
            fila.addLayout(col, 1)
        v.addLayout(fila)
        for w in self.findChildren(QWidget):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)

    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton:
            self.pulsado.emit()
        super().mousePressEvent(e)


class DialogoVisitas(QDialog):
    """Quién de mis amigos pasó por mi perfil esta semana."""

    def __init__(self, ctx, actividad, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Quién pasó por tu perfil", 480)
        self.ctx = ctx
        a = actividad or {}
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(8)
        v.addWidget(titulo_dialogo("Quién pasó por tu perfil"))
        v.addWidget(secundario(PS.frase_actividad(a) or "Esta semana todavía no pasó nadie."))
        personas = a.get("personas") or []
        if not personas:
            v.addWidget(PC.etiqueta("Aquí aparecerán tus amigos cuando visiten tu perfil o escuchen tu nota.",
                                    f"color:{C['texto3']};padding:14px 0;"))
        for x in personas[:30]:
            v.addWidget(self._fila(x))
        aviso = QFrame()
        aviso.setObjectName("aviso_privacidad")
        aviso.setStyleSheet(f"QFrame#aviso_privacidad{{background:{C['superficie']};border-radius:12px;}}")
        h = QHBoxLayout(aviso)
        h.setContentsMargins(12, 10, 12, 10)
        ic = QLabel()
        ic.setPixmap(iconos.pixmap("candado", 16, C["texto2"]))
        ic.setStyleSheet("background:transparent;")
        h.addWidget(ic, 0, Qt.AlignTop)
        h.addWidget(PC.etiqueta("Solo ves los nombres de tus amigos, y solo de quienes no escondieron sus visitas. "
                                "Tú también puedes esconder las tuyas en Editar perfil › Privacidad.",
                                f"color:{C['texto2']};font-size:12px;"), 1)
        v.addSpacing(6)
        v.addWidget(aviso)
        v.addWidget(PC.boton("Cerrar", "contorno", al_pulsar=self.accept), 0, Qt.AlignRight)

    def _fila(self, x):
        pe = x["persona"]
        f = QFrame()
        f.setObjectName("fila_visita")
        f.setCursor(Qt.PointingHandCursor)
        f.setStyleSheet(f"QFrame#fila_visita{{background:transparent;border-radius:10px;}}"
                        f"QFrame#fila_visita:hover{{background:{C['superficie2']};}}")
        h = QHBoxLayout(f)
        h.setContentsMargins(6, 5, 8, 5)
        h.setSpacing(10)
        h.addWidget(PC.Avatar(40, PS.visible(pe), None, pe.get("foto_url"), marco=pe.get("marco")))
        col = QVBoxLayout()
        col.setSpacing(0)
        col.addWidget(PC.etiqueta(PS.visible(pe), "font-weight:800;", False))
        cuando = PS.hace_cuanto(x.get("ultimo"))
        col.addWidget(PC.etiqueta(PS.resumen_visita(x) + (f" · {cuando}" if cuando else ""),
                                  f"color:{C['texto2']};font-size:12px;", False))
        h.addLayout(col, 1)
        for w in f.findChildren(QWidget):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        f.mousePressEvent = lambda _e, u=pe["usuario"]: self._abrir(u)
        return f

    def _abrir(self, usuario):
        self.accept()
        try:
            self.ctx.navegar({"pagina": "perfil", "usuario": usuario})
        except Exception:  # noqa: BLE001
            pass


# ============================================================ cumpleaños
class FiestaCumple(_Vivo):
    """Confeti y globos que caen despacio sobre la cabecera el día del cumpleaños. No tapa los clics."""

    COLORES = ["#FF4FA3", "#7C5CFF", "#FFC857", "#3DDCFF", "#7CFFB2"]

    def __init__(self, animar=True, padre=None):
        super().__init__(padre, animar)
        import random
        r = random.Random(21)
        self.piezas = [(r.random(), r.random(), r.random(), r.randrange(len(self.COLORES))) for _ in range(40)]
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setAttribute(Qt.WA_TranslucentBackground, True)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        w, h = self.width(), self.height()
        t = (self.t() / 9.0) if self.animar else 0.35
        for x, fase, vel, ci in self.piezas:
            avance = (t * (0.6 + vel * 0.8) + fase) % 1.0
            px = x * w + math.sin((avance + fase) * 2 * math.pi) * 12
            py = avance * (h + 20) - 10
            p.save()
            p.translate(px, py)
            p.rotate((avance * 6 + fase * 3) * 180)
            p.setPen(Qt.NoPen)
            p.setBrush(qc(self.COLORES[ci], 0.85 * (1 - avance * 0.5)))
            if ci % 2 == 0:
                p.drawRoundedRect(QRectF(-4, -2, 8, 4), 1, 1)
            else:
                p.drawEllipse(QPointF(0, 0), 2.6, 2.6)
            p.restore()
        for i, lado in ((0, 0.06), (1, 0.93), (2, 0.85)):
            sube = (t + i * 0.37) % 1.0
            c = QPointF(lado * w + math.sin((sube + i) * 2 * math.pi) * 6, h * (1.05 - sube * 1.15))
            color = self.COLORES[i]
            p.setPen(QPen(QColor(255, 255, 255, 90), 1))
            p.drawLine(c + QPointF(0, 15), c + QPointF(math.sin(sube * 9) * 3, 38))
            p.setPen(Qt.NoPen)
            p.setBrush(qc(color, 0.85))
            p.drawEllipse(c, 13, 16)
            p.setBrush(QColor(255, 255, 255, 115))
            p.drawEllipse(c + QPointF(-4.5, -6.5), 3, 5)


class BotonCumple(QPushButton):
    """«¡Hoy cumple Bea! · Dedícale una canción en su mural» (amigos, el día del cumpleaños)."""

    def __init__(self, nombre, al_pulsar=None, padre=None):
        super().__init__(padre)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setObjectName("boton_cumple")
        self.setStyleSheet(f"QPushButton#boton_cumple{{background:qlineargradient(x1:0,y1:0,x2:1,y2:0,"
                           f"stop:0 {ROSA_CUMPLE},stop:1 {VIOLETA});border:none;border-radius:16px;text-align:left;}}"
                           f"QPushButton#boton_cumple:hover{{background:qlineargradient(x1:0,y1:0,x2:1,y2:0,"
                           f"stop:0 #FF6BB5,stop:1 #8F74FF);}}")
        h = QHBoxLayout(self)
        h.setContentsMargins(16, 10, 16, 10)
        h.setSpacing(12)
        h.addWidget(PC.etiqueta("🎂", "font-size:26px;", False))
        col = QVBoxLayout()
        col.setSpacing(0)
        col.addWidget(PC.etiqueta(f"¡Hoy cumple {nombre}!", "font-size:15.5px;font-weight:900;color:#FFFFFF;", False))
        col.addWidget(PC.etiqueta("Dedícale una canción en su mural",
                                  "font-size:12.5px;font-weight:600;color:rgba(255,255,255,0.8);", False))
        h.addLayout(col, 1)
        ic = QLabel()
        ic.setPixmap(iconos.pixmap("corazon_lleno", 20, "#FFFFFF"))
        ic.setStyleSheet("background:transparent;")
        h.addWidget(ic)
        for w in self.findChildren(QLabel):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setMinimumHeight(64)
        if al_pulsar:
            self.clicked.connect(lambda _=False: al_pulsar())



# ============================================================ privacidad (en «Editar perfil»)
class AjustesPerfilSocial(QWidget):
    """Los ajustes de lo social que se guardan al momento: esconder mis visitas, abrir o cerrar mi
    mural (si la nube ya los tiene) y si las presentaciones de otros suenan solas en este equipo."""

    def __init__(self, ctx, api, usuario, padre=None):
        super().__init__(padre)
        self.ctx, self.api, self.usuario = ctx, api, usuario
        self.ps = None
        self._ocupado = False
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(4)
        self.chk_visitas = QCheckBox("Que no se vea que visité perfiles")
        self.nota_visitas = PC.etiqueta(
            "Tus amigos no verán tu nombre cuando visites su perfil o escuches su nota (la visita se cuenta igual, "
            "sin nombre).", f"color:{C['texto3']};font-size:11.5px;")
        self.chk_mural = QCheckBox("Mural abierto")
        self.nota_mural = PC.etiqueta(
            "Tus amigos pueden dejarte canciones dedicadas en tu perfil. Si lo cierras, nadie más lo ve.",
            f"color:{C['texto3']};font-size:11.5px;")
        self.chk_suenan = QCheckBox("Presentaciones que suenan solas")
        self.nota_suenan = PC.etiqueta(
            "Al abrir un perfil suena unos segundos su canción de presentación (nunca si ya estás escuchando algo).",
            f"color:{C['texto3']};font-size:11.5px;")
        for w in (self.chk_visitas, self.nota_visitas, self.chk_mural, self.nota_mural, self.chk_suenan,
                  self.nota_suenan):
            v.addWidget(w)
        from .chat_musical import InterruptorMostrarEscuchando
        v.addWidget(InterruptorMostrarEscuchando(ctx))     # «Mostrar lo que escucho» (se ve si la nube lo tiene)
        from .chat_musical import InterruptorConfirmaciones
        v.addWidget(InterruptorConfirmaciones(ctx))        # «Confirmaciones de lectura» (el «Visto» de los chats)
        for w in (self.chk_visitas, self.nota_visitas, self.chk_mural, self.nota_mural):
            w.setVisible(False)
        self.chk_suenan.setChecked(PS.presentaciones_suenan(getattr(ctx, "ajustes", None)))
        self.chk_suenan.toggled.connect(lambda si: PS.poner_presentaciones_suenan(getattr(ctx, "ajustes", None), si))
        self.chk_visitas.toggled.connect(lambda si: self._guardar({"ocultar_visitas": bool(si)}))
        self.chk_mural.toggled.connect(lambda si: self._guardar({"mural_abierto": bool(si)}))
        if api is not None and usuario:
            en_segundo_plano(api.de, usuario, ok=self.poner, error=lambda _e: None, dueno=self, urgente=True)

    def poner(self, ps):
        self.ps = ps
        hay = ps is not None
        for w in (self.chk_visitas, self.nota_visitas, self.chk_mural, self.nota_mural):
            w.setVisible(hay)
        if not hay:
            return
        for chk, clave in ((self.chk_visitas, "ocultar_visitas"), (self.chk_mural, "mural_abierto")):
            chk.blockSignals(True)
            chk.setChecked(bool(ps.get(clave)))
            chk.blockSignals(False)

    def _guardar(self, cambio):
        if self.api is None or self.ps is None:
            return
        self._ocupado = True
        for chk in (self.chk_visitas, self.chk_mural):
            chk.setEnabled(False)

        def fin(ps=None):
            self._ocupado = False
            for chk in (self.chk_visitas, self.chk_mural):
                chk.setEnabled(True)
            if ps is not None:
                self.poner(ps)

        def fallo(e):
            fin(self.ps)          # vuelve a como estaba
            PC.aviso(self.ctx, S.explicar(e, "guardar ese ajuste"))
        en_segundo_plano(self.api.guardar, cambio, ok=fin, error=fallo, dueno=self, urgente=True)


# ============================================================ redes sociales (supabase/redes_perfil.sql)
# Íconos sobrios, de un solo color (el del texto secundario), dibujados aquí como en la app
# (app/lib/ui/paginas/redes_perfil_ui.dart). El enlace se abre AFUERA, en el navegador del equipo.

def _pixmap_red(red, color, lado=18):
    """El ícono de la red dibujado en una caja de 24×24 y escalado a [lado] (nítido en pantallas HiDPI)."""
    from PySide6.QtGui import QGuiApplication, QPainter, QPainterPath, QPen, QPixmap
    escala = 2.0
    pantalla = QGuiApplication.primaryScreen()
    if pantalla is not None:
        escala = max(1.0, float(pantalla.devicePixelRatio()))
    pm = QPixmap(int(lado * escala), int(lado * escala))
    pm.setDevicePixelRatio(escala)
    pm.fill(Qt.transparent)
    p = QPainter(pm)
    p.setRenderHint(QPainter.Antialiasing)
    p.scale(lado / 24.0, lado / 24.0)
    col = QColor(color)

    def trazo(ancho=1.8):
        pen = QPen(col, ancho)
        pen.setCapStyle(Qt.RoundCap)
        pen.setJoinStyle(Qt.RoundJoin)
        p.setPen(pen)
        p.setBrush(Qt.NoBrush)

    def relleno():
        p.setPen(Qt.NoPen)
        p.setBrush(col)

    def curva(x0, y0, cx, cy, x1, y1, ancho):
        c = QPainterPath(QPointF(x0, y0))
        c.quadTo(QPointF(cx, cy), QPointF(x1, y1))
        trazo(ancho)
        p.drawPath(c)

    if red == "instagram":
        trazo()
        p.drawRoundedRect(QRectF(3.5, 3.5, 17, 17), 5.5, 5.5)
        p.drawEllipse(QPointF(12, 12), 4, 4)
        relleno()
        p.drawEllipse(QPointF(16.9, 7.1), 1.1, 1.1)
    elif red == "tiktok":
        trazo()
        p.drawEllipse(QPointF(9, 15.6), 3.6, 3.6)
        c = QPainterPath(QPointF(12.6, 15.6))
        c.lineTo(12.6, 3.6)
        c.quadTo(QPointF(13.6, 8), QPointF(18.4, 8.4))
        p.drawPath(c)
    elif red == "x":
        trazo(2.2)
        p.drawLine(QPointF(5, 4.5), QPointF(19, 19.5))
        trazo(1.6)
        p.drawLine(QPointF(18.8, 4.5), QPointF(13.4, 10.4))
        p.drawLine(QPointF(10.6, 13.6), QPointF(5.2, 19.5))
    elif red == "facebook":
        trazo()
        p.drawEllipse(QPointF(12, 12), 8.8, 8.8)
        c = QPainterPath(QPointF(12.8, 20.6))
        c.lineTo(12.8, 10.6)
        c.quadTo(QPointF(12.8, 7.6), QPointF(16, 7.6))
        p.drawPath(c)
        p.drawLine(QPointF(10, 12.8), QPointF(15.6, 12.8))
    elif red == "youtube":
        trazo()
        p.drawRoundedRect(QRectF(2.5, 5.5, 19, 13), 4.5, 4.5)
        relleno()
        t = QPainterPath(QPointF(10, 9))
        t.lineTo(15.4, 12)
        t.lineTo(10, 15)
        t.closeSubpath()
        p.drawPath(t)
    elif red == "spotify":
        trazo()
        p.drawEllipse(QPointF(12, 12), 8.8, 8.8)
        curva(7.2, 9.6, 12, 8, 16.8, 10.2, 1.7)
        curva(7.8, 12.6, 12, 11.4, 16, 13.2, 1.5)
        curva(8.4, 15.4, 11.8, 14.6, 15.2, 16, 1.3)
    elif red == "soundcloud":
        nube = QPainterPath()
        nube.addEllipse(QPointF(14.6, 12.6), 4.4, 4.4)
        otra = QPainterPath()
        otra.addEllipse(QPointF(19.2, 14.4), 2.6, 2.6)
        base = QPainterPath()
        base.addRect(QRectF(10.6, 13.2, 8.6, 3.8))
        trazo(1.6)
        p.drawPath(nube.united(otra).united(base))
        trazo(1.5)
        for x, y in ((3, 14), (5.6, 12), (8.2, 10.4)):
            p.drawLine(QPointF(x, y), QPointF(x, 17))
    else:  # web
        trazo()
        p.drawEllipse(QPointF(12, 12), 8.8, 8.8)
        trazo(1.5)
        p.drawEllipse(QPointF(12, 12), 4, 8.8)
        p.drawLine(QPointF(3.4, 12), QPointF(20.6, 12))
    p.end()
    return pm


def abrir_red(red):
    """Abre el enlace en el navegador del equipo, solo si sigue siendo un enlace válido de su red."""
    from PySide6.QtCore import QUrl
    from PySide6.QtGui import QDesktopServices
    if PS.red_url_valida(red.get("red"), red.get("url")):
        return QDesktopServices.openUrl(QUrl(red["url"]))
    return False


class FilaRedes(QWidget):
    """Los íconos de las redes del perfil, con su @usuario al lado; un clic abre la red afuera."""

    def __init__(self, redes, padre=None):
        super().__init__(padre)
        from PySide6.QtGui import QIcon
        flujo = PC.FlujoChips(self)
        caja = QVBoxLayout(self)
        caja.setContentsMargins(0, 4, 0, 0)
        caja.addWidget(flujo)
        self.botones = []
        for r in (redes or [])[:PS.MAX_REDES]:
            texto = r["visible"] if r["visible"] != r["nombre"] else r["nombre"]
            b = QPushButton(texto)
            b.setIcon(QIcon(_pixmap_red(r["red"], C["texto2"])))
            b.setIconSize(QSize(18, 18))
            b.setCursor(Qt.PointingHandCursor)
            b.setToolTip(f"Abrir {r['nombre']}: {r['visible']}")
            b.setAccessibleName(f"Abrir {r['nombre']}: {r['visible']}")
            b.setFlat(True)
            b.setStyleSheet(
                f"QPushButton{{color:{C['texto2']};background:transparent;border:none;padding:4px 8px;"
                f"font-size:12.5px;text-align:left;}}"
                f"QPushButton:hover{{color:{C['texto']};background:{C['superficie2']};border-radius:10px;}}")
            b.clicked.connect(lambda _=False, red=r: abrir_red(red))
            flujo.agregar(b)
            self.botones.append(b)
