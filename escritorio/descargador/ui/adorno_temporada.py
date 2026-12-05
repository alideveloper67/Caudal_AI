# -*- coding: utf-8 -*-
"""Adornos de temporada para la foto de perfil: gorro de Papá Noel en Navidad, sombrero de copa en
Año Nuevo, sombrero de paja en verano, vincha de corazones en San Valentín, escarapela en Fiestas
Patrias, sombrero de bruja en Halloween y flor de la canela en el Día de la Canción Criolla.

Igual que app/lib/ui/adorno_temporada.dart: las mismas formas y colores, dibujados en unidades del
radio con el centro del avatar en (0, 0). El gorrito de cumpleaños manda sobre estos, y en fotos con
radio menor de 12 px no se pone (no se distinguiría y taparía la cara).

Los adornos sobresalen de la foto (por arriba o por un lado). Para que no se corten dentro del cuadro
del avatar, `encuadre` dice cuánto achicar la foto y dónde ponerla (ver perfil_comun.Avatar)."""

import math

from PySide6.QtCore import QPointF, QRectF, Qt
from PySide6.QtGui import (QBrush, QColor, QLinearGradient, QPainter, QPainterPath, QPen,
                           QRadialGradient)

from .. import temporadas as T

# Interruptor global (Ajustes › Aspecto › «Adornos de temporada en las fotos»; clave 'adornos_temporada').
ACTIVOS = {"si": True}

# Los que sabemos pintar.
CONOCIDOS = ("navidad", "anio_nuevo", "verano", "san_valentin", "fiestas_patrias", "halloween",
             "cancion_criolla")

# Hasta dónde llega cada adorno, en unidades del radio (izquierda, arriba, derecha, abajo), con la foto
# (de -1 a 1) incluida. Medido pintándolos (pruebas/test_tema_adornos.py comprueba que caben).
EXTENSION = {
    "navidad": (-1.0, -1.77, 1.15, 1.0),
    "anio_nuevo": (-1.0, -1.62, 1.0, 1.0),
    "verano": (-1.07, -1.28, 1.07, 1.0),
    "san_valentin": (-1.01, -1.56, 1.01, 1.0),
    "fiestas_patrias": (-1.0, -1.0, 1.04, 1.23),
    "halloween": (-1.0, -2.01, 1.0, 1.0),
    "cancion_criolla": (-1.16, -1.06, 1.0, 1.0),
}


def activos():
    return bool(ACTIVOS["si"])


def poner_activos(si):
    ACTIVOS["si"] = bool(si)


def adorno_de_hoy(ahora=None):
    """Qué adorno toca hoy (hora de Lima), o None si no hay temporada o están apagados."""
    if not activos():
        return None
    try:
        a = T.activas(ahora if ahora is not None else T.ESTADO.reloj())
    except Exception:  # noqa: BLE001 - un reloj raro no debe romper ninguna foto
        return None
    tid = a[0]["id"] if a else None
    return tid if tid in CONOCIDOS else None


def adorno_para(radio, ahora=None):
    """El adorno para una foto de `radio` px (None si es muy chica)."""
    return None if radio < 12 else adorno_de_hoy(ahora)


def encuadre(adorno, lado):
    """(dx, dy, escala) para dibujar una foto de `lado` px y su adorno dentro del mismo cuadro sin
    cortarse: la foto se achica lo justo y queda centrada a lo ancho, con el adorno en el margen."""
    iz, ar, de, ab = EXTENSION.get(adorno, (-1.0, -1.0, 1.0, 1.0))
    medio = max(-iz, de)                   # simétrico: la foto sigue centrada a lo ancho
    alto = ab - ar
    escala = min(2.0 / (2.0 * medio), 2.0 / alto, 1.0)
    r = lado / 2.0
    centro_x = r
    # todo lo alto que ocupa, centrado en el cuadro
    centro_y = (lado - alto * r * escala) / 2.0 - ar * r * escala
    dx = centro_x - r * escala
    dy = centro_y - r * escala
    return dx, dy, escala


def rect_foto(adorno, lado):
    """Dónde queda la foto (QRectF) dentro de su cuadro de `lado` px con ese adorno."""
    if not adorno:
        return QRectF(0, 0, lado, lado)
    dx, dy, s = encuadre(adorno, lado)
    return QRectF(dx, dy, lado * s, lado * s)


def pintar(p, adorno, centro, radio):
    """Pinta el adorno `adorno` sobre un avatar redondo de `radio` con centro en `centro` (QPointF)."""
    f = _PINTORES.get(adorno)
    if f is None or radio <= 0:
        return
    p.save()
    p.setRenderHint(QPainter.Antialiasing, True)
    p.translate(centro)
    p.scale(radio, radio)
    p.setPen(Qt.NoPen)
    f(p)
    p.restore()


# ------------------------------------------------------------ utilidades
def _c(argb):
    """Un color de Flutter (0xAARRGGBB)."""
    return QColor((argb >> 16) & 255, (argb >> 8) & 255, argb & 255, (argb >> 24) & 255)


def _relleno(p, ruta, color):
    p.setPen(Qt.NoPen)
    p.setBrush(QBrush(color))
    p.drawPath(ruta)


def _trazo(color, ancho):
    pl = QPen(color)
    pl.setWidthF(ancho)
    pl.setCapStyle(Qt.RoundCap)
    return pl


def _sombra(p, ruta):
    """Una sombra suave bajo el adorno, para que se despegue de cualquier foto."""
    p.save()
    p.translate(0, 0.035)
    _relleno(p, ruta, QColor(0, 0, 0, 70))
    p.restore()


def _circulo(cx, cy, r):
    ruta = QPainterPath()
    ruta.addEllipse(QPointF(cx, cy), r, r)
    return ruta


def _lineal(x1, y1, x2, y2, colores):
    g = QLinearGradient(x1, y1, x2, y2)
    n = len(colores) - 1
    for i, c in enumerate(colores):
        g.setColorAt(i / n if n else 0, c)
    return QBrush(g)


def _horizontal(rect, colores):
    """El LinearGradient por defecto de Flutter: de la mitad izquierda a la mitad derecha del rect."""
    return _lineal(rect.left(), rect.center().y(), rect.right(), rect.center().y(), colores)


def _arco(rect, inicio, barrido):
    """Un arco como el de Flutter (ángulos en radianes, en el sentido del reloj)."""
    ruta = QPainterPath()
    a0, ab = -math.degrees(inicio), -math.degrees(barrido)
    ruta.arcMoveTo(rect, a0)
    ruta.arcTo(rect, a0, ab)
    return ruta


def _estrella(p, cx, cy, t, color):
    ruta = QPainterPath()
    for i in range(8):
        a = i * math.pi / 4 - math.pi / 2
        rr = t if i % 2 == 0 else t * 0.32
        x, y = cx + math.cos(a) * rr, cy + math.sin(a) * rr
        if i == 0:
            ruta.moveTo(x, y)
        else:
            ruta.lineTo(x, y)
    ruta.closeSubpath()
    _relleno(p, ruta, color)


# ------------------------------------------------------------ Navidad
def _gorro_navidad(p):
    p.save()
    p.translate(0, -0.78)
    p.rotate(math.degrees(-0.22))
    cuerpo = QPainterPath()
    cuerpo.moveTo(-0.70, 0.02)
    cuerpo.cubicTo(-0.62, -0.55, -0.10, -0.92, 0.42, -0.88)
    cuerpo.cubicTo(0.78, -0.86, 0.98, -0.62, 1.02, -0.30)
    cuerpo.cubicTo(0.86, -0.50, 0.64, -0.52, 0.48, -0.40)
    cuerpo.cubicTo(0.62, -0.25, 0.68, -0.10, 0.70, 0.02)
    cuerpo.closeSubpath()
    _sombra(p, cuerpo)
    p.setBrush(_lineal(-0.7, -0.9, 1.05, 0.05, [_c(0xFFFF4D5E), _c(0xFFC8102E), _c(0xFF8E0B20)]))
    p.drawPath(cuerpo)
    # brillo
    brillo = QPainterPath()
    brillo.moveTo(-0.45, -0.18)
    brillo.quadTo(-0.30, -0.60, 0.20, -0.75)
    p.setBrush(Qt.NoBrush)
    p.setPen(_trazo(_c(0x66FFFFFF), 0.06))
    p.drawPath(brillo)
    p.setPen(Qt.NoPen)
    # ribete blanco de piel
    ribete = QPainterPath()
    ribete.addRoundedRect(QRectF(-0.80, -0.08, 1.60, 0.28), 0.14, 0.14)
    _sombra(p, ribete)
    _relleno(p, ribete, _c(0xFFF7FBFF))
    for i in range(7):
        _relleno(p, _circulo(-0.66 + i * 0.22, 0.06 + (-0.03 if i % 2 == 0 else 0.02), 0.07), _c(0xFFE3EDF7))
    # pompón
    _relleno(p, _circulo(1.02, -0.27, 0.19), _c(0xFFF7FBFF))
    _relleno(p, _circulo(0.97, -0.32, 0.07), QColor("#FFFFFF"))
    p.restore()


# ------------------------------------------------------------ Año Nuevo
def _sombrero_copa(p):
    p.save()
    p.translate(0.08, -0.80)
    p.rotate(math.degrees(0.18))
    copa = QPainterPath()
    copa.moveTo(-0.40, 0.0)
    copa.lineTo(-0.36, -0.72)
    copa.quadTo(0, -0.80, 0.36, -0.72)
    copa.lineTo(0.40, 0.0)
    copa.closeSubpath()
    _sombra(p, copa)
    p.setBrush(_horizontal(QRectF(-0.4, -0.8, 0.8, 0.8), [_c(0xFF2A2340), _c(0xFF0E0B18), _c(0xFF3A3258)]))
    p.drawPath(copa)
    # cinta dorada
    cinta = QPainterPath()
    cinta.addRect(QRectF(-0.395, -0.22, 0.79, 0.14))
    _relleno(p, cinta, _c(0xFFFFC857))
    # ala
    ala = QPainterPath()
    ala.addEllipse(QRectF(-0.72, -0.10, 1.44, 0.22))
    _relleno(p, ala, _c(0xFF1A1528))
    p.setBrush(Qt.NoBrush)
    p.setPen(_trazo(_c(0x55FFC857), 0.03))
    p.drawPath(ala)
    p.setPen(Qt.NoPen)
    p.restore()
    # destellos
    _estrella(p, -0.62, -1.20, 0.12, _c(0xFFFFE08A))
    _estrella(p, 0.78, -1.40, 0.09, _c(0xFFFFF4D6))
    _estrella(p, -0.32, -1.52, 0.07, _c(0xFFB9A6FF))


# ------------------------------------------------------------ Verano
def _sombrero_paja(p):
    p.save()
    p.translate(0, -0.78)
    p.rotate(math.degrees(-0.14))
    paja, paja_oscura = _c(0xFFF2CF7A), _c(0xFFC99A3E)
    r_ala = QRectF(-1.05, -0.16, 2.10, 0.34)
    ala = QPainterPath()
    ala.addEllipse(r_ala)
    _sombra(p, ala)
    rad = QRadialGradient(r_ala.center(), 0.8 * min(r_ala.width(), r_ala.height()))
    rad.setColorAt(0, paja)
    rad.setColorAt(1, paja_oscura)
    p.setBrush(QBrush(rad))
    p.drawPath(ala)
    copa = QPainterPath()
    copa.moveTo(-0.50, 0.0)
    copa.cubicTo(-0.50, -0.62, 0.50, -0.62, 0.50, 0.0)
    copa.closeSubpath()
    _relleno(p, copa, paja)
    # tejido
    p.setBrush(Qt.NoBrush)
    p.setPen(_trazo(_c(0x33A0702A), 0.025))
    for i in range(1, 4):
        w, h = 1.0 - i * 0.18, 0.9 - i * 0.18
        p.drawPath(_arco(QRectF(-w / 2, -h / 2, w, h), math.pi, math.pi))
    p.setPen(Qt.NoPen)
    # cinta
    cinta = QPainterPath()
    cinta.moveTo(-0.50, -0.06)
    cinta.quadTo(0, -0.16, 0.50, -0.06)
    cinta.lineTo(0.50, -0.18)
    cinta.quadTo(0, -0.28, -0.50, -0.18)
    cinta.closeSubpath()
    _relleno(p, cinta, _c(0xFFFF7A3D))
    # flor de la cinta
    _relleno(p, _circulo(0.34, -0.17, 0.09), _c(0xFF22D3EE))
    _relleno(p, _circulo(0.34, -0.17, 0.035), _c(0xFFFFF1A8))
    p.restore()


# ------------------------------------------------------------ San Valentín
def _corazon(ox, oy, t):
    ruta = QPainterPath()
    ruta.moveTo(ox, oy + t * 0.85)
    ruta.cubicTo(ox - t * 1.25, oy + t * 0.05, ox - t * 0.75, oy - t * 0.95, ox, oy - t * 0.35)
    ruta.cubicTo(ox + t * 0.75, oy - t * 0.95, ox + t * 1.25, oy + t * 0.05, ox, oy + t * 0.85)
    ruta.closeSubpath()
    return ruta


def _vincha_corazones(p):
    morado = _c(0xFFB5179E)
    p.setBrush(Qt.NoBrush)
    p.setPen(_trazo(morado, 0.10))
    p.drawPath(_arco(QRectF(-0.96, -0.98, 1.92, 1.92), math.pi * 1.08, math.pi * 0.84))
    p.setPen(Qt.NoPen)

    def con_muelle(bx, by, px, py, t):
        p.setPen(_trazo(morado, 0.04))
        p.drawLine(QPointF(bx, by), QPointF(px, py))
        p.setPen(Qt.NoPen)
        h = _corazon(px, py, t)
        _sombra(p, h)
        p.setBrush(_horizontal(QRectF(px - t, py - t, 2 * t, 2 * t),
                               [_c(0xFFFF8FB5), _c(0xFFFF4F8B), _c(0xFFD61F69)]))
        p.drawPath(h)
        _relleno(p, _circulo(px - t * 0.35, py - t * 0.25, t * 0.13), _c(0x99FFFFFF))

    con_muelle(-0.52, -0.78, -0.70, -1.30, 0.27)
    con_muelle(0.52, -0.78, 0.70, -1.30, 0.27)
    con_muelle(0, -0.95, 0, -1.42, 0.20)


# ------------------------------------------------------------ Fiestas Patrias
def _escarapela(p):
    ox, oy = 0.66, 0.62
    rojo = _c(0xFFD91023)
    blanco = QColor("#FFFFFF")
    # cintas
    for dx, giro in ((-0.10, 0.25), (0.10, -0.25)):
        p.save()
        p.translate(ox + dx, oy + 0.10)
        p.rotate(math.degrees(giro))
        cinta = QPainterPath()
        cinta.moveTo(-0.08, 0)
        cinta.lineTo(0.08, 0)
        cinta.lineTo(0.08, 0.48)
        cinta.lineTo(0, 0.40)
        cinta.lineTo(-0.08, 0.48)
        cinta.closeSubpath()
        _relleno(p, cinta, rojo)
        franja = QPainterPath()
        franja.addRect(QRectF(-0.027, 0, 0.054, 0.42))
        _relleno(p, franja, blanco)
        p.restore()
    # la roseta: plisado rojo, blanco, rojo
    plisado = QPainterPath()
    for i in range(25):
        a = i * math.pi * 2 / 24
        rr = 0.36 if i % 2 == 0 else 0.31
        x, y = ox + math.cos(a) * rr, oy + math.sin(a) * rr
        if i == 0:
            plisado.moveTo(x, y)
        else:
            plisado.lineTo(x, y)
    plisado.closeSubpath()
    _sombra(p, plisado)
    _relleno(p, plisado, rojo)
    _relleno(p, _circulo(ox, oy, 0.24), blanco)
    _relleno(p, _circulo(ox, oy, 0.13), rojo)
    _relleno(p, _circulo(ox - 0.04, oy - 0.04, 0.04), _c(0x88FFFFFF))


# ------------------------------------------------------------ Halloween
def _sombrero_bruja(p):
    p.save()
    p.translate(0, -0.80)
    p.rotate(math.degrees(-0.16))
    ala = QPainterPath()
    ala.addEllipse(QRectF(-0.95, -0.14, 1.90, 0.30))
    _sombra(p, ala)
    _relleno(p, ala, _c(0xFF2B1747))
    cono = QPainterPath()
    cono.moveTo(-0.52, 0.0)
    cono.cubicTo(-0.36, -0.55, -0.12, -0.95, 0.10, -1.12)
    cono.quadTo(0.30, -1.22, 0.52, -1.00)
    cono.quadTo(0.30, -1.02, 0.22, -0.88)
    cono.cubicTo(0.30, -0.55, 0.42, -0.25, 0.52, 0.0)
    cono.closeSubpath()
    p.setBrush(_horizontal(QRectF(-0.52, -1.22, 1.04, 1.22), [_c(0xFF7C3AED), _c(0xFF3B1A70), _c(0xFF22103F)]))
    p.drawPath(cono)
    # cinta naranja con hebilla
    cinta = QPainterPath()
    cinta.moveTo(-0.49, -0.04)
    cinta.lineTo(0.49, -0.04)
    cinta.lineTo(0.45, -0.20)
    cinta.lineTo(-0.44, -0.20)
    cinta.closeSubpath()
    _relleno(p, cinta, _c(0xFFFF7A1A))
    p.setBrush(Qt.NoBrush)
    pl = QPen(_c(0xFFFFD08A))
    pl.setWidthF(0.04)
    p.setPen(pl)
    p.drawRect(QRectF(-0.10, -0.22, 0.20, 0.20))
    p.setPen(Qt.NoPen)
    p.restore()
    # estrellita
    _estrella(p, 0.80, -1.30, 0.09, _c(0xFFFFD08A))


# ------------------------------------------------------------ Canción Criolla
def _flor_canela(p):
    ox, oy = -0.70, -0.66
    # hojas
    for a in (2.3, 3.5):
        p.save()
        p.translate(ox, oy)
        p.rotate(math.degrees(a))
        hoja = QPainterPath()
        hoja.moveTo(0, 0)
        hoja.quadTo(0.20, -0.12, 0.46, 0)
        hoja.quadTo(0.20, 0.12, 0, 0)
        hoja.closeSubpath()
        _relleno(p, hoja, _c(0xFF3F8F3A))
        p.restore()
    # pétalos
    r_petalo = QRectF(0.04, -0.11, 0.34, 0.22)
    for i in range(6):
        p.save()
        p.translate(ox, oy)
        p.rotate(math.degrees(i * math.pi / 3 + 0.3))
        petalo = QPainterPath()
        petalo.addEllipse(r_petalo)
        if i == 0:
            _sombra(p, petalo)
        p.setBrush(_horizontal(r_petalo, [_c(0xFFF4C430), _c(0xFFFFE8C7)]))
        p.drawPath(petalo)
        p.restore()
    _relleno(p, _circulo(ox, oy, 0.12), _c(0xFFB5651D))
    _relleno(p, _circulo(ox - 0.03, oy - 0.03, 0.04), _c(0xFFE0A060))


_PINTORES = {
    "navidad": _gorro_navidad,
    "anio_nuevo": _sombrero_copa,
    "verano": _sombrero_paja,
    "san_valentin": _vincha_corazones,
    "fiestas_patrias": _escarapela,
    "halloween": _sombrero_bruja,
    "cancion_criolla": _flor_canela,
}
