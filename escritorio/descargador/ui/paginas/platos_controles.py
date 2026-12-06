# -*- coding: utf-8 -*-
"""Piezas de la página de Platos: perillas, faders, vúmetros y las ondas (la grande que corre y el resumen).

Todas se manejan con el ratón (arrastrar, rueda, doble clic = valor de fábrica) y con el teclado (flechas,
Inicio), tienen nombre accesible y una propiedad `id_midi` para el modo «aprender» del controlador MIDI.
"""

import math

import numpy as np
from PySide6.QtCore import QPointF, QRectF, Qt, Signal
from PySide6.QtGui import QColor, QFont, QImage, QLinearGradient, QPainter, QPen, QPolygonF
from PySide6.QtWidgets import QSizePolicy, QWidget

from ..componentes import fuente
from ..estilos import C

# colores de la onda por bandas (como en los programas de DJ, y los mismos que el teléfono): graves rojos,
# medios verdes, agudos azules
COLOR_GRAVES = (236, 54, 64)
COLOR_MEDIOS = (52, 211, 102)
COLOR_AGUDOS = (66, 142, 255)
COLORES_HOT = ("#FF5C5C", "#FF9F43", "#FFD43B", "#51CF66", "#22D3EE", "#4D7CFF", "#B07CFF", "#FF6BCB")
TILE = 4096                       # columnas por imagen de la onda grande


def _qc(c, a=255):
    q = QColor(c)
    q.setAlpha(a)
    return q


# ================================================================ perilla

class Perilla(QWidget):
    """Perilla giratoria. Unipolar (0..1, el arco crece desde la izquierda) o bipolar (−1..1, desde arriba)."""

    cambiado = Signal(float)

    def __init__(self, nombre, texto="", defecto=0.5, bipolar=False, color=None, diametro=40, id_midi="",
                 formato=None, padre=None):
        super().__init__(padre)
        self.nombre = nombre
        self.texto = texto
        self.bipolar = bipolar
        self.minimo = -1.0 if bipolar else 0.0
        self.maximo = 1.0
        self.defecto = defecto
        self._valor = defecto
        self.color = color or C["acento"]
        self.diametro = diametro
        self.formato = formato
        self.id_midi = id_midi
        self.apagada = False           # p. ej. la banda está cortada: se pinta en gris
        self._arrastre = None
        self.setAccessibleName(nombre)
        self.setFocusPolicy(Qt.StrongFocus)
        self.setCursor(Qt.SizeVerCursor)
        self.setFixedSize(max(diametro + 12, 52), diametro + (20 if texto else 6))
        self._tooltip()

    def valor(self):
        return self._valor

    def poner(self, v, emitir=False):
        v = max(self.minimo, min(self.maximo, float(v)))
        if abs(v - self._valor) < 1e-6:
            return
        self._valor = v
        self._tooltip()
        self.update()
        if emitir:
            self.cambiado.emit(v)

    def _tooltip(self):
        t = self.formato(self._valor) if self.formato else f"{self._valor:+.2f}" if self.bipolar else \
            f"{round(self._valor * 100)} %"
        self.setToolTip(f"{self.nombre}: {t}\nArrastra o usa la rueda · doble clic: al centro")
        self.setAccessibleDescription(t)

    def _paso(self, n, fino=False):
        rango = self.maximo - self.minimo
        self.poner(self._valor + n * rango / (160 if fino else 40), True)

    def wheelEvent(self, e):
        n = e.angleDelta().y() / 120.0
        if n:
            self._paso(n, bool(e.modifiers() & Qt.ShiftModifier))
        e.accept()

    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton:
            self._arrastre = (e.position().y(), self._valor)
            self.setFocus(Qt.MouseFocusReason)

    def mouseMoveEvent(self, e):
        if self._arrastre is None:
            return
        y0, v0 = self._arrastre
        fino = 4.0 if e.modifiers() & Qt.ShiftModifier else 1.0
        self.poner(v0 + (y0 - e.position().y()) * (self.maximo - self.minimo) / (160.0 * fino), True)

    def mouseReleaseEvent(self, _e):
        self._arrastre = None

    def mouseDoubleClickEvent(self, _e):
        self.poner(self.defecto, True)

    def keyPressEvent(self, e):
        k = e.key()
        fino = bool(e.modifiers() & Qt.ShiftModifier)
        if k in (Qt.Key_Up, Qt.Key_Right):
            self._paso(1, fino)
        elif k in (Qt.Key_Down, Qt.Key_Left):
            self._paso(-1, fino)
        elif k == Qt.Key_Home:
            self.poner(self.defecto, True)
        else:
            super().keyPressEvent(e)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        d = self.diametro
        r = QRectF((self.width() - d) / 2, 3, d, d)
        # cuerpo
        g = QLinearGradient(r.topLeft(), r.bottomLeft())
        g.setColorAt(0, QColor(C["superficie3"]))
        g.setColorAt(1, QColor(C["superficie2"]))
        p.setPen(QPen(QColor(C["borde_claro"]), 1))
        p.setBrush(g)
        p.drawEllipse(r.adjusted(5, 5, -5, -5))
        # pista del arco (270°, de las 7 a las 5)
        aro = r.adjusted(1.5, 1.5, -1.5, -1.5)
        p.setBrush(Qt.NoBrush)
        p.setPen(QPen(QColor(C["borde"]), 3, Qt.SolidLine, Qt.RoundCap))
        p.drawArc(aro, -45 * 16, 270 * 16)
        frac = (self._valor - self.minimo) / (self.maximo - self.minimo)
        color = QColor(C["texto3"]) if self.apagada else QColor(self.color)
        p.setPen(QPen(color, 3, Qt.SolidLine, Qt.RoundCap))
        if self.bipolar:
            p.drawArc(aro, 90 * 16, int(-(frac - 0.5) * 270 * 16))
        else:
            p.drawArc(aro, 225 * 16, int(-frac * 270 * 16))
        # aguja
        ang = math.radians(225 - frac * 270)
        c = r.center()
        rad = d / 2 - 9
        p.setPen(QPen(QColor(C["texto"]) if not self.apagada else QColor(C["texto3"]), 2.2, Qt.SolidLine, Qt.RoundCap))
        p.drawLine(QPointF(c.x() + math.cos(ang) * rad * 0.35, c.y() - math.sin(ang) * rad * 0.35),
                   QPointF(c.x() + math.cos(ang) * rad, c.y() - math.sin(ang) * rad))
        if self.hasFocus():
            p.setPen(QPen(_qc(C["acento"], 140), 1, Qt.DotLine))
            p.drawEllipse(r.adjusted(-1, -1, 1, 1))
        if self.texto:
            p.setPen(QColor(C["texto3"]))
            p.setFont(fuente(10, QFont.DemiBold))
            p.drawText(QRectF(0, d + 4, self.width(), 14), Qt.AlignHCenter | Qt.AlignTop, self.texto)
        p.end()


# ================================================================ fader

class Deslizador(QWidget):
    """Fader de canal, de tono o crossfader (pintado: misma estética en todos)."""

    cambiado = Signal(float)

    def __init__(self, nombre, vertical=True, defecto=1.0, bipolar=False, color=None, id_midi="", marcas=0,
                 formato=None, largo=150, padre=None):
        super().__init__(padre)
        self.nombre = nombre
        self.vertical = vertical
        self.bipolar = bipolar
        self.minimo = -1.0 if bipolar else 0.0
        self.maximo = 1.0
        self.defecto = defecto
        self._valor = defecto
        self.color = color or C["acento"]
        self.id_midi = id_midi
        self.marcas = marcas
        self.formato = formato
        self._arrastre = None
        self.setAccessibleName(nombre)
        self.setFocusPolicy(Qt.StrongFocus)
        if vertical:
            self.setMinimumSize(30, 90)
            self.setMaximumWidth(34)
            self.setSizePolicy(QSizePolicy.Fixed, QSizePolicy.Expanding)
            self.setCursor(Qt.SizeVerCursor)
        else:
            self.setFixedHeight(34)
            self.setMinimumWidth(largo)
            self.setCursor(Qt.SizeHorCursor)
        self._tooltip()

    def valor(self):
        return self._valor

    def poner(self, v, emitir=False):
        v = max(self.minimo, min(self.maximo, float(v)))
        if abs(v - self._valor) < 1e-6:
            return
        self._valor = v
        self._tooltip()
        self.update()
        if emitir:
            self.cambiado.emit(v)

    def _tooltip(self):
        t = self.formato(self._valor) if self.formato else f"{round((self._valor - self.minimo) / (self.maximo - self.minimo) * 100)} %"
        self.setToolTip(f"{self.nombre}: {t}\nArrastra o usa la rueda · doble clic: valor inicial")
        self.setAccessibleDescription(t)

    def _largo(self):
        return (self.height() if self.vertical else self.width()) - 24

    def _frac_de(self, pos):
        x = (pos.y() if self.vertical else pos.x()) - 12
        f = max(0.0, min(1.0, x / max(1, self._largo())))
        return 1 - f if self.vertical else f

    def _valor_de(self, frac):
        return self.minimo + frac * (self.maximo - self.minimo)

    def mousePressEvent(self, e):
        if e.button() != Qt.LeftButton:
            return
        self.setFocus(Qt.MouseFocusReason)
        frac = (self._valor - self.minimo) / (self.maximo - self.minimo)
        # si se pincha en la tapa se arrastra desde donde estaba (sin saltos); si no, salta ahí
        pos = e.position()
        actual = (1 - frac) * self._largo() + 12 if self.vertical else frac * self._largo() + 12
        punto = pos.y() if self.vertical else pos.x()
        if abs(punto - actual) > 14:
            self.poner(self._valor_de(self._frac_de(pos)), True)
            frac = (self._valor - self.minimo) / (self.maximo - self.minimo)
        self._arrastre = (punto, frac)

    def mouseMoveEvent(self, e):
        if self._arrastre is None:
            return
        p0, f0 = self._arrastre
        punto = e.position().y() if self.vertical else e.position().x()
        d = (punto - p0) / max(1, self._largo())
        fino = 4.0 if e.modifiers() & Qt.ShiftModifier else 1.0
        f = f0 - d / fino if self.vertical else f0 + d / fino
        self.poner(self._valor_de(max(0.0, min(1.0, f))), True)

    def mouseReleaseEvent(self, _e):
        self._arrastre = None

    def mouseDoubleClickEvent(self, _e):
        self.poner(self.defecto, True)

    def wheelEvent(self, e):
        n = e.angleDelta().y() / 120.0
        if n:
            paso = (self.maximo - self.minimo) / (200 if e.modifiers() & Qt.ShiftModifier else 40)
            self.poner(self._valor + n * paso, True)
        e.accept()

    def keyPressEvent(self, e):
        paso = (self.maximo - self.minimo) / (200 if e.modifiers() & Qt.ShiftModifier else 40)
        k = e.key()
        if k in (Qt.Key_Up, Qt.Key_Right):
            self.poner(self._valor + paso, True)
        elif k in (Qt.Key_Down, Qt.Key_Left):
            self.poner(self._valor - paso, True)
        elif k == Qt.Key_Home:
            self.poner(self.defecto, True)
        else:
            super().keyPressEvent(e)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        frac = (self._valor - self.minimo) / (self.maximo - self.minimo)
        L = self._largo()
        if self.vertical:
            cx = self.width() / 2
            pista = QRectF(cx - 2.5, 12, 5, L)
        else:
            cy = self.height() / 2
            pista = QRectF(12, cy - 2.5, L, 5)
        # marcas de la escala
        p.setPen(QPen(QColor(C["borde_claro"]), 1))
        n = self.marcas or (8 if self.vertical else 10)
        for i in range(n + 1):
            f = i / n
            largo = 7 if i in (0, n) or (self.bipolar and i == n // 2) else 4
            if self.vertical:
                y = 12 + f * L
                p.drawLine(QPointF(2, y), QPointF(2 + largo, y))
                p.drawLine(QPointF(self.width() - 2 - largo, y), QPointF(self.width() - 2, y))
            else:
                x = 12 + f * L
                p.drawLine(QPointF(x, 1), QPointF(x, 1 + largo))
                p.drawLine(QPointF(x, self.height() - 1 - largo), QPointF(x, self.height() - 1))
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(C["fondo"]))
        p.drawRoundedRect(pista, 2.5, 2.5)
        # relleno: desde abajo (o desde el centro, bipolar)
        p.setBrush(_qc(self.color, 200))
        if self.vertical:
            yv = 12 + (1 - frac) * L
            y0 = 12 + 0.5 * L if self.bipolar else 12 + L
            p.drawRoundedRect(QRectF(pista.x(), min(yv, y0), pista.width(), abs(y0 - yv)), 2.5, 2.5)
            tapa = QRectF(cx - 13, yv - 7, 26, 14)
        else:
            xv = 12 + frac * L
            x0 = 12 + 0.5 * L if self.bipolar else 12
            if self.bipolar or not getattr(self, "sin_relleno", False):
                p.drawRoundedRect(QRectF(min(xv, x0), pista.y(), abs(xv - x0), pista.height()), 2.5, 2.5)
            tapa = QRectF(xv - 8, cy - 14, 16, 28)
        g = QLinearGradient(tapa.topLeft(), tapa.bottomLeft())
        g.setColorAt(0, QColor("#E9EDF4"))
        g.setColorAt(1, QColor("#9AA3B4"))
        p.setBrush(g)
        p.setPen(QPen(QColor(C["fondo"]), 1))
        p.drawRoundedRect(tapa, 3, 3)
        p.setPen(QPen(QColor(C["fondo"]), 1.5))
        if self.vertical:
            p.drawLine(QPointF(tapa.left() + 4, tapa.center().y()), QPointF(tapa.right() - 4, tapa.center().y()))
        else:
            p.drawLine(QPointF(tapa.center().x(), tapa.top() + 4), QPointF(tapa.center().x(), tapa.bottom() - 4))
        if self.hasFocus():
            p.setPen(QPen(_qc(C["acento"], 150), 1, Qt.DotLine))
            p.setBrush(Qt.NoBrush)
            p.drawRect(QRectF(self.rect()).adjusted(0.5, 0.5, -0.5, -0.5))
        p.end()


# ================================================================ vúmetro

class Vumetro(QWidget):
    """Barra de nivel (dB de pico y RMS) con el pico retenido un momento. Rojo arriba de −3 dB."""

    MIN_DB = -48.0

    def __init__(self, nombre, padre=None):
        super().__init__(padre)
        self.setAccessibleName(nombre)
        self.setFixedWidth(10)
        self.setMinimumHeight(80)
        self.setSizePolicy(QSizePolicy.Fixed, QSizePolicy.Expanding)
        self.pico = self.rms = self.MIN_DB
        self.retenido = self.MIN_DB
        self._edad = 0

    def poner(self, pico_db, rms_db):
        pico_db = max(self.MIN_DB, pico_db)
        rms_db = max(self.MIN_DB, rms_db)
        # bajada suave (como las agujas): sube al instante, baja ~1 dB por cuadro
        self.pico = pico_db if pico_db > self.pico else max(pico_db, self.pico - 1.2)
        self.rms = rms_db if rms_db > self.rms else max(rms_db, self.rms - 1.0)
        if self.pico >= self.retenido:
            self.retenido, self._edad = self.pico, 0
        else:
            self._edad += 1
            if self._edad > 45:
                self.retenido = max(self.MIN_DB, self.retenido - 0.8)
        self.update()

    def _y(self, db):
        f = (db - self.MIN_DB) / -self.MIN_DB
        return self.height() - 2 - max(0.0, min(1.0, f)) * (self.height() - 4)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.fillRect(self.rect(), QColor(C["fondo"]))
        h = self.height()
        segs = max(8, (h - 4) // 5)
        alto = (h - 4) / segs
        y_pico = self._y(self.pico)
        y_rms = self._y(self.rms)
        for i in range(segs):
            y = h - 2 - (i + 1) * alto
            db = self.MIN_DB + (i + 0.5) / segs * -self.MIN_DB
            base = COLOR_MEDIOS if db < -12 else (245, 165, 36) if db < -3 else (242, 85, 90)
            if y + alto > y_rms:
                c = QColor(*base)
            elif y + alto > y_pico:
                c = QColor(*base, 120)
            else:
                c = QColor(C["superficie2"])
            p.fillRect(QRectF(1, y + 1, self.width() - 2, alto - 1.2), c)
        if self.retenido > self.MIN_DB + 1:
            y = self._y(self.retenido)
            p.fillRect(QRectF(1, y - 1, self.width() - 2, 2),
                       QColor(242, 85, 90) if self.retenido > -3 else QColor(C["texto2"]))
        p.end()


# ================================================================ ondas

def imagenes_onda(onda, alto=96):
    """Tiras de QImage (TILE columnas cada una) con la onda de 3 bandas, simétrica. Graves por fuera, medios
    en medio y agudos en el centro, cada capa tan alta como la energía de su banda."""
    b = np.asarray(onda["bajo"], np.float32)
    m = np.asarray(onda["medio"], np.float32)
    a = np.asarray(onda["agudo"], np.float32)
    n = len(b)
    y = np.abs(np.arange(alto, dtype=np.float32) - (alto - 1) / 2) / ((alto - 1) / 2)
    capas = ((np.maximum(b, m * 0.5) * 0.97 + 0.015, COLOR_GRAVES),
             (m * 0.72, COLOR_MEDIOS),
             (a * 0.45, COLOR_AGUDOS))
    tiras = []
    for i0 in range(0, n, TILE):
        i1 = min(n, i0 + TILE)
        img = np.zeros((alto, i1 - i0, 4), np.uint8)
        for h, (r, g, bl) in capas:
            mascara = y[:, None] <= h[None, i0:i1]
            img[mascara] = (bl, g, r, 255)            # BGRA (QImage ARGB32 en memoria)
        q = QImage(img.tobytes(), i1 - i0, alto, (i1 - i0) * 4, QImage.Format_ARGB32).copy()
        tiras.append((i0, q))
    return tiras


class OndaGrande(QWidget):
    """La onda que corre: la canción pasa por debajo de la aguja central, con los pulsos, las frases, los cues y
    el bucle encima. `segundos` es lo que cabe a lo ancho (zoom con Ctrl + rueda)."""

    soltar = Signal(object)            # QMimeData soltado
    rueda = Signal(int)                # pasos de la rueda (jog)
    rasgar_inicio = Signal()           # la mano (el ratón) toca el disco
    rasgar_mover = Signal(float)       # segundos de canción que se movió (negativo = hacia atrás)
    rasgar_fin = Signal()

    def __init__(self, nombre_plato, color, padre=None):
        super().__init__(padre)
        self.nombre_plato = nombre_plato
        self.color = color
        self.plato = None
        self.tiras = []
        self.columnas_seg = 100
        self.segundos = 8.0
        self.mensaje = ""
        self.progreso = None
        self._x_mano = None
        self.setMinimumHeight(64)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Expanding)
        self.setAcceptDrops(True)
        self.setAccessibleName(f"Onda del plato {nombre_plato}")
        self.setCursor(Qt.OpenHandCursor)
        self.setToolTip("Arrastra la onda: scratch (hacia los lados, también hacia atrás) · Rueda: empuja la "
                        "canción · Ctrl + rueda: acercar o alejar · suelta aquí una canción")

    # scratch con el ratón: la onda es el disco; arrastrarla a la izquierda lo adelanta, a la derecha lo atrasa
    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton and self.plato is not None and self.plato.cargado:
            self._x_mano = e.position().x()
            self.setCursor(Qt.ClosedHandCursor)
            self.rasgar_inicio.emit()
            e.accept()

    def mouseMoveEvent(self, e):
        if self._x_mano is None:
            return
        x = e.position().x()
        dx = x - self._x_mano
        self._x_mano = x
        if dx:
            self.rasgar_mover.emit(-dx * self.segundos / max(1, self.width()))

    def mouseReleaseEvent(self, e):
        if self._x_mano is not None and e.button() == Qt.LeftButton:
            self._x_mano = None
            self.setCursor(Qt.OpenHandCursor)
            self.rasgar_fin.emit()

    def poner_onda(self, onda, columnas_seg):
        self.tiras = imagenes_onda(onda) if onda is not None else []
        self.columnas_seg = columnas_seg
        self.update()

    def dragEnterEvent(self, e):
        md = e.mimeData()
        from ..componentes import MIME_PISTAS
        if md.hasFormat(MIME_PISTAS) or md.hasUrls():
            e.acceptProposedAction()

    def dropEvent(self, e):
        self.soltar.emit(e.mimeData())
        e.acceptProposedAction()

    def wheelEvent(self, e):
        n = int(round(e.angleDelta().y() / 120.0))
        if e.modifiers() & Qt.ControlModifier:
            self.segundos = max(2.0, min(32.0, self.segundos * (0.8 if n > 0 else 1.25)))
            self.update()
        elif n:
            self.rueda.emit(n)
        e.accept()

    def paintEvent(self, _e):
        p = QPainter(self)
        w, h = self.width(), self.height()
        p.fillRect(self.rect(), QColor(C["fondo"]))
        pl = self.plato
        if pl is None or not pl.cargado or not self.tiras:
            p.setPen(QColor(C["texto3"]))
            p.setFont(fuente(12))
            texto = self.mensaje or f"Plato {self.nombre_plato}: arrastra aquí una canción o pulsa «Cargar»"
            p.drawText(self.rect(), Qt.AlignCenter, texto)
            if self.progreso is not None:
                p.fillRect(QRectF(0, h - 3, w * self.progreso, 3), QColor(self.color))
            p.end()
            return
        pos = pl.posicion()
        pps = w / self.segundos
        cx = w / 2
        t0 = pos - cx / pps
        t1 = pos + cx / pps
        # onda: las tiras que caen en la ventana, escaladas al ancho
        cps = self.columnas_seg
        for i0, img in self.tiras:
            a = i0 / cps
            b = (i0 + img.width()) / cps
            if b < t0 or a > t1:
                continue
            ca = max(a, t0)
            cb = min(b, t1)
            src = QRectF((ca - a) * cps, 0, (cb - ca) * cps, img.height())
            dst = QRectF(cx + (ca - pos) * pps, 4, (cb - ca) * pps, h - 8)
            p.drawImage(dst, img, src)
        # lo ya sonado, más apagado
        p.fillRect(QRectF(0, 0, cx, h), QColor(6, 7, 10, 70))
        rej = pl.rejilla
        # bucle
        if pl.bucle:
            a, b = pl.bucle
            p.fillRect(QRectF(cx + (a - pos) * pps, 0, (b - a) * pps, h), _qc(C["exito"], 45))
            p.setPen(QPen(QColor(C["exito"]), 2))
            for t in (a, b):
                x = cx + (t - pos) * pps
                p.drawLine(QPointF(x, 0), QPointF(x, h))
        # pulsos: compás más marcado, frase con su color
        for t, compas, frase in rej.pulsos_entre(t0, t1):
            x = round(cx + (t - pos) * pps) + 0.5
            if frase:
                p.setPen(QPen(_qc(C["aviso"], 230), 2))
                p.drawLine(QPointF(x, 0), QPointF(x, h))
                p.setBrush(QColor(C["aviso"]))
                p.setPen(Qt.NoPen)
                p.drawPolygon(QPolygonF([QPointF(x - 5, 0), QPointF(x + 5, 0), QPointF(x, 6)]))
            elif compas:
                p.setPen(QPen(QColor(255, 255, 255, 150), 1))
                p.drawLine(QPointF(x, 0), QPointF(x, h))
            else:
                p.setPen(QPen(QColor(255, 255, 255, 70), 1))
                p.drawLine(QPointF(x, 0), QPointF(x, 7))
                p.drawLine(QPointF(x, h - 7), QPointF(x, h))
        # cue y hot cues
        p.setFont(fuente(10, QFont.Bold))
        for i, t in sorted(pl.hot.items()):
            if t0 - 1 <= t <= t1 + 1:
                x = cx + (t - pos) * pps
                col = QColor(COLORES_HOT[i % len(COLORES_HOT)])
                p.setPen(QPen(col, 1.5))
                p.drawLine(QPointF(x, 0), QPointF(x, h))
                p.setPen(Qt.NoPen)
                p.setBrush(col)
                p.drawRoundedRect(QRectF(x, 0, 14, 14), 2, 2)
                p.setPen(QColor("#0B0D12"))
                p.drawText(QRectF(x, 0, 14, 14), Qt.AlignCenter, str(i + 1))
        if t0 <= pl.cue.punto <= t1:
            x = cx + (pl.cue.punto - pos) * pps
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(C["aviso"]))
            p.drawPolygon(QPolygonF([QPointF(x - 6, h), QPointF(x + 6, h), QPointF(x, h - 8)]))
        # aguja
        p.setPen(QPen(QColor(255, 255, 255, 60), 5))
        p.drawLine(QPointF(cx, 0), QPointF(cx, h))
        p.setPen(QPen(QColor("#FFFFFF"), 2))
        p.drawLine(QPointF(cx, 0), QPointF(cx, h))
        # letra del plato
        p.setPen(Qt.NoPen)
        p.setBrush(_qc(self.color, 230))
        p.drawRoundedRect(QRectF(6, 6, 20, 18), 4, 4)
        p.setPen(QColor(C["acento_texto"]) if self.color == C["acento"] else QColor("#FFFFFF"))
        p.setFont(fuente(11, QFont.Black))
        p.drawText(QRectF(6, 6, 20, 18), Qt.AlignCenter, self.nombre_plato)
        # cuánto falta para la próxima frase (en compases): donde suelen entrar los cambios
        faltan = compases_a_frase(rej, pos)
        etiqueta = "SCRATCH" if getattr(pl, "rasgando", False) else \
            (f"Frase en {faltan} {'compás' if faltan == 1 else 'compases'}" if faltan else "")
        if etiqueta:
            p.setFont(fuente(10, QFont.Bold))
            ancho = p.fontMetrics().horizontalAdvance(etiqueta) + 14
            caja = QRectF(w - ancho - 6, 6, ancho, 18)
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(6, 7, 10, 170))
            p.drawRoundedRect(caja, 4, 4)
            p.setPen(QColor(C["aviso"]) if faltan == 1 or etiqueta == "SCRATCH" else QColor(C["texto2"]))
            p.drawText(caja, Qt.AlignCenter, etiqueta)
        p.end()


def compases_a_frase(rej, pos):
    """Compases (redondeando hacia arriba) hasta la próxima frase, o 0 si no hay frases medidas."""
    if not rej.frases or rej.bpm <= 0:
        return 0
    import bisect
    i = bisect.bisect_right(rej.frases, pos + 0.05)
    if i >= len(rej.frases):
        return 0
    pulsos = rej.indice(rej.frases[i]) - rej.indice(pos)
    return max(1, int(math.ceil(pulsos / 4 - 1e-6)))


class Resumen(QWidget):
    """La canción entera en una franja: dónde va, lo ya sonado, frases, secciones y cues. Clic = ir ahí."""

    ir = Signal(float)

    def __init__(self, nombre_plato, color, padre=None):
        super().__init__(padre)
        self.color = color
        self.plato = None
        self.onda = None
        self._cache = None
        self.setFixedHeight(30)
        self.setCursor(Qt.PointingHandCursor)
        self.setAccessibleName(f"Resumen de la canción del plato {nombre_plato}")
        self.setToolTip("La canción entera: pincha para ir a ese punto")

    def poner_onda(self, onda):
        self.onda = onda
        self._cache = None
        self.update()

    def _imagen(self, w, h):
        clave = (w, h, id(self.onda))
        if self._cache and self._cache[0] == clave:
            return self._cache[1]
        o = self.onda
        n = len(o["bajo"])
        cortes = np.linspace(0, n, w + 1).astype(int)

        def reducir(v):
            v = np.asarray(v, np.float32)
            return np.array([v[a:max(a + 1, b)].max() if a < n else 0.0 for a, b in zip(cortes[:-1], cortes[1:])],
                            np.float32)
        img = imagenes_onda({"bajo": reducir(o["bajo"]), "medio": reducir(o["medio"]),
                             "agudo": reducir(o["agudo"])}, alto=max(8, h))[0][1]
        self._cache = (clave, img)
        return img

    def mousePressEvent(self, e):
        pl = self.plato
        if pl is not None and pl.cargado and pl.duracion > 0 and e.button() == Qt.LeftButton:
            self.ir.emit(max(0.0, min(1.0, e.position().x() / self.width())) * pl.duracion)

    def paintEvent(self, _e):
        p = QPainter(self)
        w, h = self.width(), self.height()
        p.fillRect(self.rect(), QColor(C["fondo"]))
        pl = self.plato
        if pl is None or not pl.cargado or self.onda is None or pl.duracion <= 0:
            p.end()
            return
        p.drawImage(QRectF(0, 2, w, h - 4), self._imagen(w, h - 4))
        x = pl.posicion() / pl.duracion * w
        p.fillRect(QRectF(0, 0, x, h), QColor(6, 7, 10, 140))
        rej = pl.rejilla
        # secciones (fondo alterno muy tenue) y frases (rayitas abajo)
        for s in rej.secciones:
            try:
                xs = float(s.get("inicio", 0)) / pl.duracion * w
            except (AttributeError, TypeError, ValueError):
                continue
            p.fillRect(QRectF(xs, 0, 1, h), QColor(255, 255, 255, 60))
        p.setPen(QPen(_qc(C["aviso"], 160), 1))
        for f in rej.frases:
            xf = f / pl.duracion * w
            p.drawLine(QPointF(xf, h - 4), QPointF(xf, h))
        if pl.bucle:
            a, b = pl.bucle
            p.fillRect(QRectF(a / pl.duracion * w, 0, max(2, (b - a) / pl.duracion * w), h), _qc(C["exito"], 90))
        for i, t in pl.hot.items():
            xc = t / pl.duracion * w
            p.fillRect(QRectF(xc - 1, 0, 3, 7), QColor(COLORES_HOT[i % len(COLORES_HOT)]))
        xc = pl.cue.punto / pl.duracion * w
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(C["aviso"]))
        p.drawPolygon(QPolygonF([QPointF(xc - 4, h), QPointF(xc + 4, h), QPointF(xc, h - 5)]))
        p.fillRect(QRectF(x - 1, 0, 2, h), QColor("#FFFFFF"))
        p.end()
