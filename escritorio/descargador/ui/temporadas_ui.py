# -*- coding: utf-8 -*-
"""Las temporadas en pantalla (ver descargador/temporadas.py), en el escritorio. Igual que
app/lib/ui/temporadas_ui.dart: el marco animado de la foto, las insignias, la decoración suave del perfil
(nieve, corazones, calabazas...), el aviso de Inicio, la sección del perfil, el calendario y el vigía
que cuenta lo que suena.

Todo se dibuja con QPainter (sin imágenes) y se mueve con el reloj único de los marcos
(premium_estilos); con el modo ligero o «quitar animaciones» se queda quieto.
"""

import math
import random
import time

from PySide6.QtCore import QObject, QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import (QBrush, QColor, QConicalGradient, QLinearGradient, QPainter, QPainterPath, QPen,
                           QRadialGradient)
from PySide6.QtWidgets import (QDialog, QFrame, QHBoxLayout, QLabel, QProgressBar, QPushButton, QScrollArea,
                               QVBoxLayout, QWidget)

from .. import temporadas as T
from .estilos import C
from .paginas.perfil_social_ui import _Vivo, qc, quieto

SEGUNDOS_PARA_CONTAR = 20
TIC_MS = 5000
NUBE_MS = 10 * 60 * 1000


def _col(t, i):
    return QColor(t["colores"][i])


def _mezcla(a, b, k):
    a, b = QColor(a), QColor(b)
    return QColor(round(a.red() + (b.red() - a.red()) * k), round(a.green() + (b.green() - a.green()) * k),
                  round(a.blue() + (b.blue() - a.blue()) * k))


# ============================================================ figuritas
def camino_corazon(c, s):
    w, h = s, s * 0.92
    p = QPainterPath()
    p.moveTo(c.x(), c.y() + h * 0.42)
    p.cubicTo(c.x() - w * 0.62, c.y() - h * 0.02, c.x() - w * 0.38, c.y() - h * 0.62, c.x(), c.y() - h * 0.2)
    p.cubicTo(c.x() + w * 0.38, c.y() - h * 0.62, c.x() + w * 0.62, c.y() - h * 0.02, c.x(), c.y() + h * 0.42)
    p.closeSubpath()
    return p


def copo(p, c, r, color, giro):
    p.setPen(QPen(color, max(1.0, r * 0.2), Qt.SolidLine, Qt.RoundCap))
    for i in range(6):
        a = giro + i * math.pi / 3
        d = QPointF(math.cos(a), math.sin(a))
        p.drawLine(c, c + d * r)
        m = c + d * (r * 0.58)
        for s in (-1, 1):
            b = a + s * 0.75
            p.drawLine(m, m + QPointF(math.cos(b), math.sin(b)) * (r * 0.36))


def chispa(p, c, r, color):
    q = QPainterPath()
    q.moveTo(c.x(), c.y() - r)
    q.quadTo(c, QPointF(c.x() + r, c.y()))
    q.quadTo(c, QPointF(c.x(), c.y() + r))
    q.quadTo(c, QPointF(c.x() - r, c.y()))
    q.quadTo(c, QPointF(c.x(), c.y() - r))
    p.setPen(Qt.NoPen)
    p.setBrush(color)
    p.drawPath(q)


def calabaza(p, c, r, cara=True):
    p.setPen(Qt.NoPen)
    p.setBrush(QColor("#D9530B"))
    p.drawEllipse(QPointF(c.x() - r * 0.42, c.y()), r * 0.55, r * 0.78)
    p.drawEllipse(QPointF(c.x() + r * 0.42, c.y()), r * 0.55, r * 0.78)
    p.setBrush(QColor("#FF7A1A"))
    p.drawEllipse(c, r * 0.62, r * 0.82)
    p.setBrush(QColor("#2E8B3A"))
    p.drawRoundedRect(QRectF(c.x() + r * 0.06 - r * 0.14, c.y() - r * 0.88 - r * 0.21, r * 0.28, r * 0.42),
                      r * 0.1, r * 0.1)
    if not cara:
        return
    p.setBrush(QColor("#FFE066"))
    for s in (-1, 1):
        ojo = QPainterPath()
        ojo.moveTo(c.x() + s * r * 0.42, c.y() - r * 0.05)
        ojo.lineTo(c.x() + s * r * 0.16, c.y() - r * 0.05)
        ojo.lineTo(c.x() + s * r * 0.29, c.y() - r * 0.32)
        ojo.closeSubpath()
        p.drawPath(ojo)
    boca = QPainterPath()
    boca.moveTo(c.x() - r * 0.45, c.y() + r * 0.2)
    for i in range(1, 7):
        boca.lineTo(c.x() - r * 0.45 + i * r * 0.15, c.y() + r * (0.42 if i % 2 else 0.24))
    boca.lineTo(c.x() + r * 0.3, c.y() + r * 0.5)
    boca.lineTo(c.x() - r * 0.3, c.y() + r * 0.5)
    boca.closeSubpath()
    p.drawPath(boca)


def murcielago(p, c, r, aleteo, color):
    y = r * (0.25 + 0.55 * aleteo)
    q = QPainterPath()
    for s in (1, -1):
        q.moveTo(c.x(), c.y())
        q.quadTo(c.x() + s * r * 0.6, c.y() - y * 1.4, c.x() + s * r * 1.4, c.y() - y)
        q.quadTo(c.x() + s * r * 1.1, c.y() - y * 0.2, c.x() + s * r * 0.95, c.y() + r * 0.1)
        q.quadTo(c.x() + s * r * 0.7, c.y() - r * 0.05, c.x() + s * r * 0.5, c.y() + r * 0.2)
        q.quadTo(c.x() + s * r * 0.3, c.y(), c.x(), c.y() + r * 0.25)
        q.closeSubpath()
    q.addEllipse(c, r * 0.25, r * 0.35)
    p.setPen(Qt.NoPen)
    p.setBrush(color)
    p.drawPath(q)


def flor(p, c, r, giro, petalo, centro):
    p.setPen(Qt.NoPen)
    p.setBrush(QColor(petalo))
    for i in range(5):
        a = giro + i * 2 * math.pi / 5
        p.save()
        p.translate(c.x() + math.cos(a) * r * 0.5, c.y() + math.sin(a) * r * 0.5)
        p.rotate(math.degrees(a))
        p.drawEllipse(QPointF(0, 0), r * 0.475, r * 0.31)
        p.restore()
    p.setBrush(QColor(centro))
    p.drawEllipse(c, r * 0.3, r * 0.3)


def nota(p, c, r, color):
    p.save()
    p.setPen(Qt.NoPen)
    p.setBrush(color)
    p.translate(c)
    p.rotate(-20)
    p.drawEllipse(QPointF(0, 0), r * 0.55, r * 0.39)
    p.restore()
    p.setPen(QPen(color, max(1.0, r * 0.18)))
    p.drawLine(c + QPointF(r * 0.48, -r * 0.1), c + QPointF(r * 0.48, -r * 1.7))
    q = QPainterPath()
    q.moveTo(c.x() + r * 0.48, c.y() - r * 1.7)
    q.quadTo(c.x() + r * 1.2, c.y() - r * 1.3, c.x() + r * 1.0, c.y() - r * 0.75)
    p.setBrush(Qt.NoBrush)
    p.drawPath(q)


def escarapela(p, c, r):
    rojo = QColor("#D91023")
    p.setPen(Qt.NoPen)
    for s in (-1, 1):
        p.save()
        p.translate(c.x() + s * r * 0.3, c.y() + r * 0.6)
        p.rotate(math.degrees(s * 0.28))
        cinta = QPainterPath()
        cinta.moveTo(-r * 0.22, 0)
        cinta.lineTo(r * 0.22, 0)
        cinta.lineTo(r * 0.22, r * 1.05)
        cinta.lineTo(0, r * 0.82)
        cinta.lineTo(-r * 0.22, r * 1.05)
        cinta.closeSubpath()
        p.setBrush(rojo if s < 0 else QColor("white"))
        p.drawPath(cinta)
        p.restore()
    p.setBrush(rojo)
    for i in range(14):
        a = i * 2 * math.pi / 14
        p.drawEllipse(c + QPointF(math.cos(a), math.sin(a)) * r * 0.82, r * 0.26, r * 0.26)
    p.drawEllipse(c, r * 0.86, r * 0.86)
    p.setBrush(QColor("white"))
    p.drawEllipse(c, r * 0.6, r * 0.6)
    p.setBrush(rojo)
    p.drawEllipse(c, r * 0.32, r * 0.32)


def bandera(p, c, w, ondea):
    h = w * 0.66
    ancho = w / 3
    p.setPen(Qt.NoPen)
    for i in range(3):
        x0 = c.x() - w / 2 + i * ancho
        y0 = c.y() - h / 2 + math.sin(ondea + i) * w * 0.06
        p.setBrush(QColor("white") if i == 1 else QColor("#D91023"))
        p.drawRect(QRectF(x0, y0, ancho + 0.5, h))
    p.setPen(QPen(QColor("#6B4A2E"), max(1.0, w * 0.08)))
    p.drawLine(QPointF(c.x() - w / 2, c.y() - h / 2 - 1), QPointF(c.x() - w / 2, c.y() + h))


def sol(p, c, r, giro, color):
    p.setPen(Qt.NoPen)
    p.setBrush(QColor(color))
    for i in range(10):
        a = giro + i * 2 * math.pi / 10
        d = QPointF(math.cos(a), math.sin(a))
        n = QPointF(-d.y(), d.x())
        q = QPainterPath()
        q.moveTo(c + d * (r * 1.15) + n * (r * 0.2))
        q.lineTo(c + d * (r * 1.65))
        q.lineTo(c + d * (r * 1.15) - n * (r * 0.2))
        q.closeSubpath()
        p.drawPath(q)
    g = QRadialGradient(c, r)
    g.setColorAt(0, QColor("#FFF1A8"))
    g.setColorAt(1, QColor(color))
    p.setBrush(QBrush(g))
    p.drawEllipse(c, r, r)


# ============================================================ marco de la foto
def pintar_aro_temporada(p, t, c, r, giro, grosor):
    """El aro de color de la temporada (por fuera de la foto)."""
    p.setBrush(Qt.NoBrush)
    if t["id"] == "fiestas_patrias":
        for extra, alfa in ((8, 0.10), (5, 0.18)):
            p.setPen(QPen(qc("#D91023", alfa), grosor + extra))
            p.drawEllipse(c, r, r)
        rect = QRectF(c.x() - r, c.y() - r, 2 * r, 2 * r)
        n = 12
        for i in range(n):
            p.setPen(QPen(QColor("#D91023") if i % 2 == 0 else QColor("white"), grosor + 1, Qt.SolidLine, Qt.FlatCap))
            ini = -math.degrees(giro * 0.3 + i * 2 * math.pi / n)
            p.drawArc(rect, int(ini * 16), int(-(360 / n + 0.5) * 16))
        return
    if t["id"] == "navidad":
        colores = ["#EAF6FF", "#8FD3FF", "#FFFFFF", "#E53950", "#EAF6FF"]
    else:
        colores = [t["colores"][0], t["colores"][1], t["colores"][2], t["colores"][1], t["colores"][0]]
    deg = math.degrees(giro)
    for extra, alfa in ((10, 0.10), (7, 0.16), (4, 0.24)):
        g = QConicalGradient(c, -deg)
        for i, col in enumerate(colores):
            g.setColorAt(i / (len(colores) - 1), qc(col, alfa))
        p.setPen(QPen(QBrush(g), grosor + extra))
        p.drawEllipse(c, r, r)
    g = QConicalGradient(c, -deg)
    for i, col in enumerate(colores):
        g.setColorAt(i / (len(colores) - 1), QColor(col))
    p.setPen(QPen(QBrush(g), grosor))
    p.drawEllipse(c, r, r)


def pintar_adornos(p, t, c, r, fase):
    """Los adornos que asoman alrededor de la foto (copos, corazones, calabazas...)."""
    giro = fase * 2 * math.pi
    s = r / 60.0
    tid = t["id"]
    if tid == "navidad":
        for i in range(6):
            a = giro * 0.5 + i * math.pi / 3
            q = c + QPointF(math.cos(a), math.sin(a)) * (r + 2 * s)
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(191, 230, 255, 90))
            p.drawEllipse(q, 7 * s, 7 * s)
            copo(p, q, (7 if i % 2 == 0 else 5) * s, QColor("white"), giro * 2 + i)
        h = c + QPointF(math.cos(math.pi * 0.3), math.sin(math.pi * 0.3)) * r
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#2BB673"))
        for a in (-0.5, 0.7):
            p.save()
            p.translate(h)
            p.rotate(math.degrees(a))
            p.drawEllipse(QPointF(9 * s, 0), 8 * s, 3.5 * s)
            p.restore()
        p.setBrush(QColor("#E53950"))
        for o in ((-2, -2), (3, -1), (0, 3)):
            p.drawEllipse(h + QPointF(o[0] * s, o[1] * s), 3 * s, 3 * s)
    elif tid == "anio_nuevo":
        colores = [_col(t, 0), QColor("#FF4FA3"), _col(t, 2), QColor("#7CFFB2")]
        p.setPen(Qt.NoPen)
        for i in range(4):
            k = (fase * 3 + i / 4) % 1.0
            a = i * math.pi / 2 + math.pi / 4
            centro = c + QPointF(math.cos(a), math.sin(a)) * (r + 4 * s)
            col = QColor(colores[i])
            col.setAlphaF(max(0.0, min(1.0, 1 - k)))
            p.setBrush(col)
            for j in range(8):
                b = j * math.pi / 4 + i
                q = centro + QPointF(math.cos(b), math.sin(b)) * ((3 + k * 11) * s)
                rr = (1.8 - k) * s + 0.4
                p.drawEllipse(q, rr, rr)
        for i in range(5):
            a = -giro + i * 2 * math.pi / 5
            brillo = (math.sin(giro * 3 + i * 1.7) + 1) / 2
            chispa(p, c + QPointF(math.cos(a), math.sin(a)) * r, (2.5 + 3 * brillo) * s,
                   qc("#FFFFFF", 0.5 + 0.5 * brillo))
    elif tid == "verano":
        p.setPen(Qt.NoPen)
        p.setBrush(qc(t["colores"][0], 0.9))
        for i in range(12):
            a = giro * 0.25 + i * math.pi / 6
            d = QPointF(math.cos(a), math.sin(a))
            n = QPointF(-d.y(), d.x())
            base = c + d * (r + 3 * s)
            q = QPainterPath()
            q.moveTo(base + n * (3 * s))
            q.lineTo(base + d * ((9 if i % 2 == 0 else 6) * s))
            q.lineTo(base - n * (3 * s))
            q.closeSubpath()
            p.drawPath(q)
        sol(p, c + QPointF(r * 0.72, -r * 0.72), 7 * s, giro, "#FFB627")
    elif tid == "san_valentin":
        p.setPen(Qt.NoPen)
        for i in range(5):
            a = giro * 0.6 + i * 2 * math.pi / 5
            pulso = 1 + 0.18 * math.sin(giro * 4 + i)
            q = c + QPointF(math.cos(a), math.sin(a)) * (r + 1 * s)
            col = t["colores"][0] if i % 2 == 0 else "#FF8FB8"
            p.setBrush(qc(col, 0.35))
            p.drawPath(camino_corazon(q, 15 * s * pulso))
            p.setBrush(QColor(col))
            p.drawPath(camino_corazon(q, 11 * s * pulso))
            p.setBrush(QColor(255, 255, 255, 205))
            p.drawEllipse(q + QPointF(-2.5 * s, -2 * s), 1.4 * s, 1.4 * s)
    elif tid == "fiestas_patrias":
        escarapela(p, c + QPointF(0, r), 10 * s)
        bandera(p, c + QPointF(-r * 0.92, -r * 0.5), 16 * s, giro * 3)
        bandera(p, c + QPointF(r * 0.92, -r * 0.5), 16 * s, giro * 3 + 1)
    elif tid == "halloween":
        for i in range(3):
            a = giro * 0.35 + i * 2 * math.pi / 3 + math.pi / 2
            calabaza(p, c + QPointF(math.cos(a), math.sin(a)) * (r + 1 * s), 8 * s)
        for i in range(2):
            a = -giro * 0.5 + i * math.pi + 0.4
            murcielago(p, c + QPointF(math.cos(a), math.sin(a)) * (r + 10 * s), 6 * s,
                       (math.sin(giro * 10 + i * 2) + 1) / 2, QColor("#2A1840"))
    elif tid == "cancion_criolla":
        for i in range(4):
            a = giro * 0.3 + i * math.pi / 2
            flor(p, c + QPointF(math.cos(a), math.sin(a)) * (r + 1 * s), 9 * s, giro + i, "#FFD6E0",
                 t["colores"][1])
        for i in range(2):
            sube = math.sin(giro * 2 + i * math.pi) * 4 * s
            nota(p, c + QPointF(-r * 0.95 if i == 0 else r * 0.95, -r * 0.55 + sube), 5 * s, _col(t, 1))


class MarcoTemporada(_Vivo):
    """El marco animado de temporada. Va ENCIMA de la foto (el aro queda por fuera de ella y los adornos
    asoman un poco); `lado` es el de la foto. Se coloca con `centrar_en(avatar)`."""

    def __init__(self, lado, temporada, animar=True, grosor=4, padre=None):
        super().__init__(padre, animar)
        self.t = T.POR_ID.get(temporada) or T.CALENDARIO[0]
        self.lado = int(lado)
        self.grosor = grosor
        self.margen = int(grosor + 22 * self.lado / 148 + 6)
        self.setFixedSize(self.lado + 2 * self.margen, self.lado + 2 * self.margen)
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setAttribute(Qt.WA_TranslucentBackground, True)
        self.setToolTip(self.t["marco"])

    def centrar_en(self, w):
        self.move(w.x() - self.margen, w.y() - self.margen)

    def fase(self):
        return (self.t_reloj() / 12.0) % 1.0 if self.animar else 0.35

    def t_reloj(self):
        return _Vivo.t(self)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        c = QPointF(self.width() / 2, self.height() / 2)
        r = self.lado / 2 + self.grosor / 2 + 2
        f = self.fase()
        pintar_aro_temporada(p, self.t, c, r, f * 2 * math.pi, self.grosor)
        pintar_adornos(p, self.t, c, r, f)


# ============================================================ insignias
def pintar_insignia(p, t, c, r, apagada=False):
    """La medalla de la temporada con su dibujo; `apagada`: en grises (aún no ganada)."""
    s = r / 30.0
    p.save()
    p.setRenderHint(QPainter.Antialiasing, True)
    if apagada:
        p.setOpacity(0.55)
    base = _col(t, 0)
    if apagada:
        g0 = int(0.3 * base.red() + 0.59 * base.green() + 0.11 * base.blue())
        base = QColor(g0, g0, g0 + 8 if g0 < 247 else g0)
    oro = QLinearGradient(c.x(), c.y() - r, c.x(), c.y() + r)
    oro.setColorAt(0, QColor("#FFE9A8") if not apagada else QColor("#BBBBBB"))
    oro.setColorAt(1, QColor("#C8912E") if not apagada else QColor("#777777"))
    p.setPen(Qt.NoPen)
    p.setBrush(QBrush(oro))
    p.drawEllipse(c, r * 0.98, r * 0.98)
    fondo = QRadialGradient(c + QPointF(-0.3 * r * 0.86, -0.4 * r * 0.86), r * 0.86 * 1.3)
    fondo.setColorAt(0, _mezcla(base, "#FFFFFF", 0.25))
    fondo.setColorAt(1, _mezcla(base, "#000000", 0.35))
    p.setBrush(QBrush(fondo))
    p.drawEllipse(c, r * 0.86, r * 0.86)
    p.setPen(QPen(QColor(255, 255, 255, 90), 1.2 * s))
    p.setBrush(Qt.NoBrush)
    p.drawEllipse(c, r * 0.86, r * 0.86)
    if apagada:
        # en grises: el dibujo con un solo tono claro
        p.setOpacity(0.45)
    tid = t["id"]
    if tid == "navidad":
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#1F9D5C"))
        for i in range(3):
            y = c.y() - 10 * s + i * 7 * s
            w = (8 + i * 4) * s
            q = QPainterPath()
            q.moveTo(c.x(), y - 6 * s)
            q.lineTo(c.x() + w, y + 6 * s)
            q.lineTo(c.x() - w, y + 6 * s)
            q.closeSubpath()
            p.drawPath(q)
        p.setBrush(QColor("#7A4B2A"))
        p.drawRect(QRectF(c.x() - 2.5 * s, c.y() + 13.5 * s, 5 * s, 5 * s))
        chispa(p, c + QPointF(0, -17 * s), 5 * s, QColor("#FFD84D"))
        for ox, oy in ((-5, -3), (6, 3), (-8, 9), (3, 11)):
            p.setBrush(QColor("#FFD84D") if ox < 0 else QColor("#E53950"))
            p.drawEllipse(c + QPointF(ox * s, oy * s), 1.8 * s, 1.8 * s)
    elif tid == "anio_nuevo":
        for lado in (-1, 1):
            p.save()
            p.translate(c.x() + lado * 6 * s, c.y() + 2 * s)
            p.rotate(math.degrees(-lado * 0.22))
            copa = QPainterPath()
            copa.moveTo(-5 * s, -14 * s)
            copa.lineTo(5 * s, -14 * s)
            copa.quadTo(5 * s, -1 * s, 0, 1 * s)
            copa.quadTo(-5 * s, -1 * s, -5 * s, -14 * s)
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(255, 255, 255, 230))
            p.drawPath(copa)
            vino = QPainterPath()
            vino.moveTo(-4.3 * s, -9 * s)
            vino.lineTo(4.3 * s, -9 * s)
            vino.quadTo(4.3 * s, -1.5 * s, 0, 0)
            vino.quadTo(-4.3 * s, -1.5 * s, -4.3 * s, -9 * s)
            p.setBrush(QColor("#FFC857"))
            p.drawPath(vino)
            p.setPen(QPen(QColor("white"), 1.5 * s, Qt.SolidLine, Qt.RoundCap))
            p.drawLine(QPointF(0, 1 * s), QPointF(0, 11 * s))
            p.drawLine(QPointF(-4 * s, 11 * s), QPointF(4 * s, 11 * s))
            p.restore()
        chispa(p, c + QPointF(0, -17 * s), 5 * s, QColor("white"))
        chispa(p, c + QPointF(-14 * s, -12 * s), 3 * s, QColor("#FFE08A"))
        chispa(p, c + QPointF(14 * s, -10 * s), 3 * s, QColor("#FFE08A"))
    elif tid == "verano":
        sol(p, c + QPointF(0, -4 * s), 8 * s, 0.2, "#FFB627")
        p.setBrush(Qt.NoBrush)
        for i in range(2):
            y = c.y() + (12 + i * 6) * s
            ola = QPainterPath()
            ola.moveTo(c.x() - 20 * s, y)
            for x in range(-20, 20, 8):
                ola.quadTo(c.x() + (x + 2) * s, y - 4 * s, c.x() + (x + 4) * s, y)
                ola.quadTo(c.x() + (x + 6) * s, y + 4 * s, c.x() + (x + 8) * s, y)
            p.setPen(QPen(QColor("#22D3EE" if i == 0 else "#7CE7FF"), 2.6 * s, Qt.SolidLine, Qt.RoundCap))
            p.drawPath(ola)
    elif tid == "san_valentin":
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#FF4F8B"))
        p.drawPath(camino_corazon(c + QPointF(0, 1 * s), 30 * s))
        p.setBrush(QColor(255, 255, 255, 64))
        p.drawPath(camino_corazon(c + QPointF(-3 * s, -2 * s), 12 * s))
        a, b = c + QPointF(-18 * s, 12 * s), c + QPointF(18 * s, -12 * s)
        p.setPen(QPen(QColor("#FFE08A"), 2 * s, Qt.SolidLine, Qt.RoundCap))
        p.drawLine(a, b)
        for k in (0.0, 3.5):
            p.drawLine(a + QPointF(k * s, -k * 0.66 * s), a + QPointF((k - 3) * s, (-k * 0.66 - 4) * s))
        punta = QPainterPath()
        punta.moveTo(b.x() + 2 * s, b.y() - 1.5 * s)
        punta.lineTo(b.x() - 5 * s, b.y() - 1 * s)
        punta.lineTo(b.x() - 1 * s, b.y() + 5 * s)
        punta.closeSubpath()
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#FFE08A"))
        p.drawPath(punta)
    elif tid == "fiestas_patrias":
        escarapela(p, c + QPointF(0, -4 * s), 13 * s)
    elif tid == "halloween":
        calabaza(p, c + QPointF(0, 3 * s), 15 * s)
        murcielago(p, c + QPointF(13 * s, -15 * s), 5 * s, 0.6, QColor("#1B0F2B"))
    elif tid == "cancion_criolla":
        p.save()
        p.translate(c)
        p.rotate(math.degrees(-0.55))
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#5A3418"))
        p.drawRoundedRect(QRectF(-2 * s, -24 * s, 4 * s, 22 * s), 1 * s, 1 * s)
        p.setBrush(QColor("#3E2410"))
        p.drawRoundedRect(QRectF(-3.2 * s, -27 * s, 6.4 * s, 6 * s), 1.5 * s, 1.5 * s)
        p.setBrush(QColor("#D08A3C"))
        p.drawEllipse(QPointF(0, 1 * s), 8 * s, 8 * s)
        p.drawEllipse(QPointF(0, 11 * s), 10.5 * s, 10.5 * s)
        p.setBrush(QColor("#3E2410"))
        p.drawEllipse(QPointF(0, 5 * s), 3.4 * s, 3.4 * s)
        p.drawRect(QRectF(-4 * s, 14 * s, 8 * s, 2 * s))
        p.setPen(QPen(QColor(255, 255, 255, 150), 0.5 * s))
        for x in (-1, 0, 1):
            p.drawLine(QPointF(x * s, -26 * s), QPointF(x * s, 15 * s))
        p.restore()
        flor(p, c + QPointF(12 * s, 10 * s), 7 * s, 0.3, "#FFD6E0", "#F4C430")
    p.restore()


class InsigniaTemporada(QWidget):
    def __init__(self, temporada, lado=56, conseguida=True, padre=None):
        super().__init__(padre)
        self.t = T.POR_ID.get(temporada) or T.CALENDARIO[0]
        self.conseguida = conseguida
        self.setFixedSize(lado, lado)
        self.setAttribute(Qt.WA_TranslucentBackground, True)
        self.setToolTip(f"{self.t['insignia']}: {self.t['como']}")

    def paintEvent(self, _e):
        p = QPainter(self)
        if self.conseguida:
            pintar_insignia(p, self.t, QPointF(self.width() / 2, self.height() / 2), self.width() / 2)
            return
        # aún no ganada: el mismo dibujo en grises (se pinta aparte y se le quita el color)
        from PySide6.QtGui import QImage
        img = QImage(self.size(), QImage.Format_ARGB32)
        img.fill(Qt.transparent)
        q = QPainter(img)
        pintar_insignia(q, self.t, QPointF(self.width() / 2, self.height() / 2), self.width() / 2, apagada=True)
        q.end()
        for y in range(img.height()):
            for x in range(img.width()):
                c = img.pixelColor(x, y)
                if c.alpha():
                    g = int(40 + (0.30 * c.red() + 0.59 * c.green() + 0.11 * c.blue()) * 0.55)
                    img.setPixelColor(x, y, QColor(g, g, min(255, g + 8), c.alpha()))
        p.drawImage(0, 0, img)


# ============================================================ decoración del perfil
class DecoracionTemporada(_Vivo):
    """La decoración suave de la cabecera durante la temporada. No tapa los clics."""

    def __init__(self, temporada, animar=True, cantidad=22, padre=None):
        super().__init__(padre, animar)
        self.t = T.POR_ID.get(temporada) or T.CALENDARIO[0]
        r = random.Random(sum(ord(ch) for ch in self.t["id"]))
        self.piezas = [(r.random(), r.random(), r.random()) for _ in range(cantidad)]
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.setAttribute(Qt.WA_TranslucentBackground, True)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        pintar_decoracion(p, self.t, self.width(), self.height(),
                          (_Vivo.t(self) / 14.0) % 1.0 if self.animar else 0.35, self.piezas)


def pintar_decoracion(p, t, w, h, fase, piezas):
    tid = t["id"]
    for i, (x, f, v) in enumerate(piezas):
        av = (fase * (0.6 + v * 0.8) * (1 if i % 2 == 0 else 1.3) + f) % 1.0
        vaiven = math.sin((av * 2 + f) * 2 * math.pi)
        p.setPen(Qt.NoPen)
        if tid == "navidad":
            q = QPointF(x * w + vaiven * 10, av * (h + 12) - 6)
            r = 1.4 + v * 2.4
            if i % 5 == 0:
                copo(p, q, r * 2.2, qc("#FFFFFF", 0.55), av * 6)
            else:
                p.setBrush(qc("#FFFFFF", 0.35 + v * 0.35))
                p.drawEllipse(q, r, r)
        elif tid == "anio_nuevo":
            brillo = (math.sin((fase * 6 + f) * 2 * math.pi) + 1) / 2
            col = [t["colores"][0], t["colores"][2], "#FF8FD0"][i % 3]
            chispa(p, QPointF(x * w, (f * 0.85 + 0.05) * h + vaiven * 4), 2 + 4 * brillo * v,
                   qc(col, 0.25 + 0.55 * brillo))
        elif tid == "verano":
            q = QPointF(((x + fase * 0.1 * (v + 0.3)) % 1.0) * w, (f * 0.9 + 0.05) * h + vaiven * 6)
            r = 4 + v * 10
            g = QRadialGradient(q, r)
            col = "#FFE08A" if i % 2 == 0 else "#7CE7FF"
            g.setColorAt(0, qc(col, 0.12 + v * 0.14))
            g.setColorAt(1, qc(col, 0.0))
            p.setBrush(QBrush(g))
            p.drawEllipse(q, r, r)
        elif tid == "san_valentin":
            q = QPointF(x * w + vaiven * 9, h + 10 - av * (h + 24))
            alfa = max(0.0, min(1.0, math.sin(av * math.pi))) * 0.6
            p.setBrush(qc(t["colores"][0] if i % 2 == 0 else "#FF9EC4", alfa))
            p.drawPath(camino_corazon(q, 7 + v * 8))
        elif tid == "fiestas_patrias":
            q = QPointF(x * w + vaiven * 8, av * (h + 12) - 6)
            p.save()
            p.translate(q)
            p.rotate((av * 5 + f) * 180)
            p.setBrush(qc("#D91023" if i % 2 == 0 else "#FFFFFF", 0.7))
            p.drawRoundedRect(QRectF(-3.5, -1.75, 7, 3.5), 1, 1)
            p.restore()
        elif tid == "halloween":
            if i % 6 == 0:
                q = QPointF(((x + fase * (0.5 + v)) % 1.0) * (w + 40) - 20, (f * 0.6 + 0.08) * h + vaiven * 8)
                murcielago(p, q, 6 + v * 4, (math.sin(fase * 60 * (0.6 + v) + i) + 1) / 2, qc("#1B0F2B", 0.75))
            else:
                brillo = (math.sin((fase * 5 + f) * 2 * math.pi) + 1) / 2
                p.setBrush(qc(t["colores"][0] if i % 2 == 0 else t["colores"][2], 0.2 + 0.5 * brillo))
                rr = 1.5 + v * 1.5
                p.drawEllipse(QPointF(x * w + vaiven * 6, (f * 0.9 + 0.05) * h), rr, rr)
        elif tid == "cancion_criolla":
            if i % 4 == 0:
                nota(p, QPointF(x * w + vaiven * 6, h + 8 - av * (h + 20)), 3.5 + v * 2,
                     qc(t["colores"][1], max(0.0, min(1.0, math.sin(av * math.pi))) * 0.7))
            else:
                q = QPointF(x * w + vaiven * 10, av * (h + 12) - 6)
                p.save()
                p.translate(q)
                p.rotate((av * 3 + f) * 180)
                p.setPen(Qt.NoPen)
                p.setBrush(qc("#FFD6E0", 0.6))
                p.drawEllipse(QPointF(0, 0), (7 + v * 4) / 2, (4 + v * 2) / 2)
                p.restore()


# ============================================================ aviso en Inicio
def _textos_banner(t, ganada):
    marco = t["marco"].replace("Marco", "marco", 1)
    if ganada:
        return f"¡Ya tienes el {marco}!", f"Póntelo en tu perfil mientras dure {t['nombre']}."
    return f"{t['llegada']} Gana el {marco}", t["como"]


class BannerTemporada(QFrame):
    """«¡Llegó Navidad! Gana el marco de nieve»: sale una vez por temporada en Inicio hasta que se cierra."""

    abrir = Signal()
    cerrar = Signal()

    def __init__(self, temporada, ganada=False, animar=True, padre=None):
        super().__init__(padre)
        t = self.temporada = temporada
        self.setObjectName("banner_temporada")
        self.setCursor(Qt.PointingHandCursor)
        oscuro = _mezcla(t["colores"][0], "#000000", 0.45).name()
        oscuro2 = _mezcla(t["colores"][1], "#000000", 0.4).name()
        self.setStyleSheet(f"QFrame#banner_temporada{{border-radius:18px;border:1px solid {qc(t['colores'][2], 0.35).name(QColor.HexArgb)};"
                           f"background:qlineargradient(x1:0,y1:0,x2:1,y2:0,stop:0 {oscuro},stop:1 {oscuro2});}}"
                           "QFrame#banner_temporada QLabel{background:transparent;border:none;color:white;}")
        self.deco = DecoracionTemporada(t["id"], animar, 14, padre=self)
        h = QHBoxLayout(self)
        h.setContentsMargins(12, 12, 8, 12)
        h.setSpacing(12)
        h.addWidget(InsigniaTemporada(t["id"], 46))
        col = QVBoxLayout()
        col.setSpacing(3)
        titulo, texto = _textos_banner(t, ganada)
        self.titulo = QLabel(titulo)
        self.titulo.setWordWrap(True)
        self.titulo.setStyleSheet("font-size:15.5px;font-weight:900;")
        self.texto = QLabel(texto)
        self.texto.setWordWrap(True)
        self.texto.setStyleSheet("font-size:12.5px;color:rgba(255,255,255,0.85);")
        col.addWidget(self.titulo)
        col.addWidget(self.texto)
        h.addLayout(col, 1)
        x = QPushButton("✕")
        x.setToolTip("Cerrar")
        x.setCursor(Qt.PointingHandCursor)
        x.setFixedSize(30, 30)
        x.setStyleSheet("QPushButton{background:transparent;color:rgba(255,255,255,0.8);border:none;font-size:15px;}"
                        "QPushButton:hover{color:white;}")
        x.clicked.connect(self.cerrar.emit)
        h.addWidget(x, 0, Qt.AlignTop)
        self.deco.lower()

    def resizeEvent(self, e):
        super().resizeEvent(e)
        self.deco.setGeometry(0, 0, self.width(), self.height())

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.LeftButton:
            self.abrir.emit()
        super().mouseReleaseEvent(e)


class TemporadaInicio(QWidget):
    """Contenedor del aviso en Inicio: se rehace cuando cambia el estado y no ocupa nada sin aviso."""

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(0, 0, 0, 0)
        T.ESTADO.cambiado.connect(self._rehacer)
        self._rehacer()

    def _rehacer(self):
        try:
            while self.v.count():
                w = self.v.takeAt(0).widget()
                if w is not None:
                    w.setParent(None)
                    w.deleteLater()
        except RuntimeError:
            return
        t = T.ESTADO.banner_pendiente()
        if t is not None:
            ed = T.ESTADO.edicion_activa(t) or 0
            b = BannerTemporada(t, T.ESTADO.progreso.tiene_edicion(t["id"], ed), not quieto(self.ctx))
            b.abrir.connect(lambda: DialogoTemporadas(self.ctx, self.window()).exec())
            b.cerrar.connect(lambda t=t: T.ESTADO.cerrar_banner(t))
            self.v.addWidget(b)
        self.setVisible(t is not None)


# ============================================================ en el perfil
def _etiqueta(texto, estilo):
    e = QLabel(texto)
    e.setWordWrap(True)
    color = "" if "color:" in estilo else f"color:{C['texto']};"
    e.setStyleSheet(f"background:transparent;{color}{estilo}")
    return e


def proxima_texto(ahora=None):
    t = T.proxima(ahora)
    if t is None:
        return ""
    return (f"La próxima temporada es {t['nombre']}, {T.fechas_texto(t)}. "
            "Ese día podrás ganar su insignia y su marco.")


class TarjetaTemporadaActiva(QFrame):
    """La temporada activa en mi perfil: su insignia, cómo se gana (con la barra) y el botón del marco."""

    def __init__(self, ctx, temporada, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        t = self.temporada = temporada
        est = T.ESTADO
        ed = est.edicion_activa(t) or 0
        ganada = est.progreso.tiene_edicion(t["id"], ed) or est.progreso.tiene(t["id"])
        self.puesto = est.marco_mio() == t["id"]
        self.setObjectName("tarjeta_temporada")
        a = _mezcla(t["colores"][0], C["superficie"], 0.78).name()
        b = _mezcla(t["colores"][1], C["superficie"], 0.82).name()
        self.setStyleSheet(f"QFrame#tarjeta_temporada{{border-radius:18px;border:1px solid "
                           f"{qc(t['colores'][0], 0.45).name(QColor.HexArgb)};background:qlineargradient("
                           f"x1:0,y1:0,x2:1,y2:0,stop:0 {a},stop:1 {b});}}")
        h = QHBoxLayout(self)
        h.setContentsMargins(14, 14, 14, 14)
        h.setSpacing(14)
        caja = QWidget()
        caja.setFixedSize(84, 84)
        caja.setStyleSheet("background:transparent;")
        ins = InsigniaTemporada(t["id"], 48, ganada, padre=caja)
        ins.move(18, 18)
        self.marco = MarcoTemporada(48, t["id"], not quieto(ctx), 3, padre=caja)
        self.marco.centrar_en(ins)
        h.addWidget(caja)
        col = QVBoxLayout()
        col.setSpacing(4)
        col.addWidget(_etiqueta(f"{t['nombre']} · {t['insignia']}", "font-size:15px;font-weight:900;"))
        col.addWidget(_etiqueta(
            f"¡La ganaste! Ya puedes ponerte el {t['marco'].lower()} hasta que termine la temporada." if ganada
            else t["como"], f"color:{C['texto2']};font-size:12.5px;"))
        self.boton = None
        if not ganada and t["criterio"] != T.DEDICAR:
            valor = min(t["meta"], est.progreso.valor(t, ed))
            barra = QProgressBar()
            barra.setRange(0, t["meta"])
            barra.setValue(valor)
            barra.setTextVisible(False)
            barra.setFixedHeight(7)
            barra.setStyleSheet(f"QProgressBar{{background:{C['borde']};border:none;border-radius:3px;}}"
                                f"QProgressBar::chunk{{background:{t['colores'][0]};border-radius:3px;}}")
            col.addWidget(barra)
            col.addWidget(_etiqueta(f"{valor} de {t['meta']}", f"color:{C['texto3']};font-size:11.5px;"))
        if ganada:
            self.boton = QPushButton("Quitar el marco" if self.puesto else "Ponerme el marco")
            self.boton.setCursor(Qt.PointingHandCursor)
            self.boton.setStyleSheet(f"QPushButton{{background:{t['colores'][0]};color:white;border:none;"
                                     "border-radius:14px;padding:7px 16px;font-weight:800;}"
                                     "QPushButton:disabled{opacity:0.6;}")
            self.boton.clicked.connect(self._marco)
            fila = QHBoxLayout()
            fila.addWidget(self.boton)
            fila.addStretch(1)
            col.addLayout(fila)
        h.addLayout(col, 1)

    def _marco(self):
        sesion = (getattr(self.ctx, "cuenta", None) or {}).get("sesion")
        aviso = getattr(self.ctx, "aviso", None)
        if sesion is None:
            if aviso is not None:
                aviso.emit("Necesitas iniciar sesión con internet para ponerte un marco.")
            return
        poner = not self.puesto
        t = self.temporada
        from ..hilos import en_segundo_plano
        self.boton.setEnabled(False)

        def hacer():
            return T.ESTADO.elegir_marco(sesion, t["id"] if poner else None)

        def listo(r):
            T.ESTADO.aplicar(r)
            if aviso is not None:
                aviso.emit(f"Listo: tu foto lleva el {t['marco'].lower()}." if poner else "Quitaste el marco de temporada.")

        def fallo(e):
            try:
                self.boton.setEnabled(True)
            except RuntimeError:
                pass
            if aviso is not None:
                from .. import social as S
                aviso.emit(str(e) if isinstance(e, ValueError) else S.explicar(e, "poner el marco"))
        en_segundo_plano(hacer, ok=listo, error=fallo, dueno=self, urgente=True)


class SeccionTemporadas(QFrame):
    """Las temporadas en el perfil: en el mío, la activa con su progreso y el marco, más mis insignias;
    en el de otra persona, sus insignias (sin insignias no se ve)."""

    def __init__(self, ctx, propio, datos=None, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.propio = propio
        self.datos = datos
        self.setObjectName("tarjeta_social")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(18, 16, 18, 16)
        self.v.setSpacing(10)
        if propio:
            T.ESTADO.cambiado.connect(self._rehacer)
        self._rehacer()

    def _rehacer(self):
        try:
            while self.v.count():
                it = self.v.takeAt(0)
                w = it.widget()
                if w is not None:
                    w.setParent(None)
                    w.deleteLater()
        except RuntimeError:
            return
        premios = T.ESTADO.progreso.todas() if self.propio else ((self.datos or {}).get("premios") or [])
        if not self.propio and not premios:
            self.setVisible(False)
            return
        fila = QHBoxLayout()
        fila.addWidget(_etiqueta("Temporadas", "font-size:19px;font-weight:900;"), 1)
        if self.propio:
            b = QPushButton("Calendario")
            b.setCursor(Qt.PointingHandCursor)
            b.setStyleSheet(f"QPushButton{{background:transparent;color:{C['acento']};border:none;font-weight:800;}}")
            b.clicked.connect(lambda: DialogoTemporadas(self.ctx, self.window()).exec())
            fila.addWidget(b)
        cab = QWidget()
        cab.setStyleSheet("background:transparent;")
        cab.setLayout(fila)
        self.v.addWidget(cab)
        if self.propio:
            activa = T.ESTADO.principal()
            if activa is not None:
                self.v.addWidget(TarjetaTemporadaActiva(self.ctx, activa))
            else:
                self.v.addWidget(_etiqueta(proxima_texto(T.ESTADO.reloj()), f"color:{C['texto2']};font-size:12.5px;"))
        if premios:
            tira = QWidget()
            tira.setStyleSheet("background:transparent;")
            h = QHBoxLayout(tira)
            h.setContentsMargins(0, 4, 0, 0)
            h.setSpacing(14)
            for pr in premios[:12]:
                caja = QVBoxLayout()
                caja.setSpacing(5)
                caja.addWidget(InsigniaTemporada(pr["temporada"], 58), 0, Qt.AlignHCenter)
                n = _etiqueta(T.titulo_premio(pr), "font-size:11.5px;font-weight:700;")
                n.setAlignment(Qt.AlignHCenter)
                n.setFixedWidth(92)
                caja.addWidget(n, 0, Qt.AlignHCenter)
                h.addLayout(caja)
            h.addStretch(1)
            self.v.addWidget(tira)
        self.setVisible(True)


# ============================================================ el calendario
class DialogoTemporadas(QDialog):
    """Todas las temporadas: fechas, cómo se gana cada insignia y cómo se ve cada marco."""

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.setWindowTitle("Temporadas de Caudal")
        self.setMinimumSize(620, 640)
        self.setStyleSheet(f"QDialog{{background:{C['panel']};}}")
        v = QVBoxLayout(self)
        v.setContentsMargins(22, 20, 22, 18)
        v.setSpacing(8)
        v.addWidget(_etiqueta("Temporadas de Caudal", "font-size:21px;font-weight:900;"))
        v.addWidget(_etiqueta("En cada fecha especial hay una insignia que se gana escuchando música y un marco "
                              "animado para tu foto. El marco solo se puede usar mientras dura su temporada; la "
                              "insignia se queda para siempre.", f"color:{C['texto2']};font-size:13px;"))
        area = QScrollArea()
        area.setWidgetResizable(True)
        area.setFrameShape(QFrame.NoFrame)
        area.setStyleSheet("QScrollArea{background:transparent;}")
        dentro = QWidget()
        dentro.setStyleSheet("background:transparent;")
        lista = QVBoxLayout(dentro)
        lista.setSpacing(10)
        activas = {t["id"] for t in T.ESTADO.activas()}
        animar = not quieto(ctx)
        for t in sorted(T.CALENDARIO, key=lambda t: 0 if t["id"] in activas else 1):
            lista.addWidget(self._fila(t, t["id"] in activas, animar))
        lista.addStretch(1)
        area.setWidget(dentro)
        v.addWidget(area, 1)
        cerrar = QPushButton("Cerrar")
        cerrar.setCursor(Qt.PointingHandCursor)
        cerrar.clicked.connect(self.accept)
        fila = QHBoxLayout()
        fila.addStretch(1)
        fila.addWidget(cerrar)
        v.addLayout(fila)

    def _fila(self, t, activa, animar):
        f = QFrame()
        f.setObjectName("fila_temporada")
        fondo = _mezcla(t["colores"][0], C["superficie"], 0.82).name() if activa else C["superficie"]
        borde = qc(t["colores"][0], 0.6).name(QColor.HexArgb) if activa else C["borde"]
        f.setStyleSheet(f"QFrame#fila_temporada{{background:{fondo};border:1px solid {borde};border-radius:16px;}}")
        h = QHBoxLayout(f)
        h.setContentsMargins(12, 12, 12, 12)
        h.setSpacing(12)
        ganada = T.ESTADO.progreso.tiene(t["id"])
        h.addWidget(InsigniaTemporada(t["id"], 54, ganada), 0, Qt.AlignTop)
        col = QVBoxLayout()
        col.setSpacing(2)
        cab = _etiqueta(t["nombre"] + ("   · Ahora" if activa else ""), "font-size:15px;font-weight:900;")
        col.addWidget(cab)
        col.addWidget(_etiqueta(T.fechas_texto(t), f"color:{C['texto3']};font-size:12px;"))
        col.addWidget(_etiqueta(f"Insignia «{t['insignia']}»: {t['como']}", f"color:{C['texto2']};font-size:12.5px;"))
        col.addWidget(_etiqueta(f"Premio: {t['marco'].lower()} para tu foto.", f"color:{C['texto2']};font-size:12.5px;"))
        anios = sorted(p["edicion"] for p in T.ESTADO.progreso.todas() if p["temporada"] == t["id"])
        if anios:
            col.addWidget(_etiqueta("La ganaste en " + ", ".join(str(a) for a in anios) + ".",
                                    f"color:{t['colores'][2]};font-size:12px;font-weight:700;"))
        h.addLayout(col, 1)
        caja = QWidget()
        caja.setFixedSize(84, 84)
        caja.setStyleSheet("background:transparent;")
        foto = QLabel(caja)
        foto.setFixedSize(40, 40)
        foto.move(22, 22)
        foto.setStyleSheet(f"background:{C['fondo']};border-radius:20px;")
        m = MarcoTemporada(40, t["id"], animar and activa, 3, padre=caja)
        m.centrar_en(foto)
        h.addWidget(caja, 0, Qt.AlignTop)
        return f


# ============================================================ el vigía
class VigiaTemporadas(QObject):
    """Cuenta lo que suena para las insignias de temporada (sin tocar el reproductor: solo escucha sus
    señales), guarda en disco, habla con la nube y avisa al ganar una insignia. Uno por ventana."""

    def __init__(self, ctx, ruta=None, tic_ms=TIC_MS, nube_ms=NUBE_MS):
        super().__init__(ctx)
        self.ctx = ctx
        if ruta is None:
            from ..config import carpeta_perfil
            ruta = str(carpeta_perfil() / "temporadas.json")
        T.ESTADO.abrir(ruta)
        T.ESTADO.ganada.connect(self._avisar)
        ctx.vigia_temporadas = self
        self._marca = time.monotonic()
        self._pista = None
        self._sonada = 0.0
        self._sincronizando = False
        r = getattr(ctx, "reproductor", None)
        if r is not None:
            r.pista_cambio.connect(self._al_pista)
            r.estado_cambio.connect(lambda *_: self._al_tic())
        self.tic = QTimer(self)
        self.tic.setInterval(tic_ms)
        self.tic.timeout.connect(self._al_tic)
        self.tic.start()
        self.reloj_nube = QTimer(self)
        self.reloj_nube.setInterval(nube_ms)
        self.reloj_nube.timeout.connect(self.sincronizar)
        self.reloj_nube.start()
        QTimer.singleShot(6000, self.sincronizar)

    def _avisar(self, t):
        aviso = getattr(self.ctx, "aviso", None)
        if aviso is not None:
            aviso.emit(f"¡Ganaste la insignia «{t['insignia']}»! Ya puedes ponerte el {t['marco'].lower()} en tu perfil.")
        QTimer.singleShot(3000, self.sincronizar)

    def _al_pista(self, pista):
        self._al_tic()
        self._pista = pista if isinstance(pista, dict) else None
        self._sonada = 0.0

    def _al_tic(self):
        ahora = time.monotonic()
        paso = min(ahora - self._marca, 3 * self.tic.interval() / 1000.0)
        self._marca = ahora
        r = getattr(self.ctx, "reproductor", None)
        if r is None or getattr(r, "estado", "") != "sonando" or paso <= 0 or self._pista is None:
            return
        self._sonada += paso
        if self._sonada >= SEGUNDOS_PARA_CONTAR:
            pista, self._pista = self._pista, None
            if T.ESTADO.activas():
                T.ESTADO.anotar_pista(pista)

    def sincronizar(self):
        sesion = (getattr(self.ctx, "cuenta", None) or {}).get("sesion")
        if self._sincronizando or sesion is None:
            return
        self._sincronizando = True
        from ..hilos import en_segundo_plano

        def fin(ganadas=None):
            self._sincronizando = False
            T.ESTADO.guardar()
            T.ESTADO.cambiado.emit()
            for t in ganadas or []:
                self._avisar(t)
        en_segundo_plano(T.ESTADO.sincronizar, sesion, ok=fin, error=lambda _e: fin(None), dueno=self)
