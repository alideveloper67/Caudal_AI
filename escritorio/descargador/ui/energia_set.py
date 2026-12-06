# -*- coding: utf-8 -*-
"""Medidor de energía del set: la curva de energía de la cola (o de un set del Mezclador), dónde se
estanca o cae de golpe y qué canción la levantaría sin chocar, aplicable con un toque.

    abrir_energia(ctx, padre, pistas, analisis_de, al_aplicar=None, extras=())

`al_aplicar(sugerencia, pistas)` hace el cambio (mover o añadir la canción; `pistas` es la lista tal como
se ve ahora) y puede devolver la lista nueva; sin él, solo se muestra. La lógica
está en `set_dj.py` (`curva_energia`, `problemas_energia`, `sugerir_subidas`)."""

from PySide6.QtCore import QPointF, QRectF, Qt, Signal
from PySide6.QtGui import QColor, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import (QDialog, QFrame, QHBoxLayout, QLabel, QPushButton, QScrollArea, QVBoxLayout,
                               QWidget)

from .. import set_dj
from .estilos import C


def mover_en_cola(r, pista, despues_de):
    """Pone `pista` justo detrás de `despues_de` en la cola (si es la que suena, «a continuación»).
    Si `pista` ya estaba en la cola, se mueve."""
    from .que_sigue import poner_a_continuacion
    if despues_de is None or despues_de is r.actual:
        poner_a_continuacion(r, pista)
        return
    for lista in (r.proximas, r.secuencia):
        for i in range(len(lista)):
            if lista[i] is pista and (lista is r.proximas or i > r.pos):
                lista.pop(i)
                break
    if any(p is despues_de for p in r.proximas):
        i = next(k for k, p in enumerate(r.proximas) if p is despues_de)
        r.proximas.insert(i + 1, pista)
    else:
        i = next((k for k in range(r.pos + 1, len(r.secuencia)) if r.secuencia[k] is despues_de), None)
        if i is None:
            r.proximas.append(pista)
        else:
            r.secuencia.insert(i + 1, pista)
    r.cola_cambio.emit()
    r.aviso.emit(f"«{pista.get('titulo') or 'Esa canción'}» movida para levantar la energía")


class CurvaEnergia(QWidget):
    """La curva: un punto por canción (más alto, más energía); en rojo donde cae de golpe y en ámbar
    donde se queda plana. Las que aún no se escucharon, como huecos grises abajo."""

    def __init__(self, padre=None):
        super().__init__(padre)
        self.energias = []
        self.problemas = []
        self.setMinimumHeight(150)
        self.setAccessibleName("Curva de energía del set")

    def poner(self, energias, problemas):
        self.energias, self.problemas = list(energias), list(problemas)
        conocidas = [e for e in self.energias if e is not None]
        self.setToolTip(f"{len(conocidas)} de {len(self.energias)} canciones con su energía medida"
                        if self.energias else "")
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        m = 14
        area = QRectF(m, m, max(1, self.width() - 2 * m), max(1, self.height() - 2 * m - 10))
        p.setPen(QPen(QColor(C["texto2"]), 1, Qt.DotLine))
        for k in (0.25, 0.5, 0.75):
            y = area.bottom() - k * area.height()
            p.drawLine(QPointF(area.left(), y), QPointF(area.right(), y))
        n = len(self.energias)
        if n == 0:
            p.end()
            return

        def x(i):
            return area.left() + (area.width() * (i / (n - 1)) if n > 1 else area.width() / 2)

        def y(e):
            return area.bottom() - float(e) * area.height()
        for prob in self.problemas:
            color = QColor("#FF5C5C" if prob["tipo"] == "cae" else "#F5C542")
            color.setAlpha(45)
            x0, x1 = x(prob["desde"]), x(prob["hasta"])
            p.fillRect(QRectF(min(x0, x1) - 6, area.top(), abs(x1 - x0) + 12, area.height()), color)
        camino, abierto = QPainterPath(), False
        for i, e in enumerate(self.energias):
            if e is None:
                abierto = False
                continue
            pt = QPointF(x(i), y(e))
            if abierto:
                camino.lineTo(pt)
            else:
                camino.moveTo(pt)
                abierto = True
        p.setPen(QPen(QColor(C["acento"]), 2.6))
        p.setBrush(Qt.NoBrush)
        p.drawPath(camino)
        for i, e in enumerate(self.energias):
            if e is None:
                p.setPen(Qt.NoPen)
                p.setBrush(QColor("#6B7385"))
                p.drawEllipse(QPointF(x(i), area.bottom()), 3, 3)
            else:
                p.setPen(QPen(QColor(C["fondo"]), 1.5))
                p.setBrush(QColor(C["acento"]))
                p.drawEllipse(QPointF(x(i), y(e)), 4, 4)
        p.end()


class HojaEnergia(QDialog):
    aplicado = Signal()

    def __init__(self, ctx, pistas, analisis_de, al_aplicar=None, extras=(), titulo="Energía del set",
                 padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.pistas = list(pistas)
        self.analisis_de = analisis_de
        self.al_aplicar = al_aplicar
        self.extras = list(extras or ())
        self.setWindowTitle(titulo)
        self.setMinimumSize(620, 460)
        v = QVBoxLayout(self)
        v.setContentsMargins(22, 18, 22, 16)
        v.setSpacing(10)
        t = QLabel(titulo)
        t.setStyleSheet("font-size:20px;font-weight:800;")
        v.addWidget(t)
        self.et = QLabel("")
        self.et.setObjectName("secundario")
        self.et.setWordWrap(True)
        v.addWidget(self.et)
        self.curva = CurvaEnergia()
        v.addWidget(self.curva)
        self.caja = QVBoxLayout()
        self.caja.setSpacing(6)
        interior = QWidget()
        interior.setLayout(self.caja)
        zona = QScrollArea()
        zona.setWidgetResizable(True)
        zona.setFrameShape(QFrame.NoFrame)
        zona.setWidget(interior)
        v.addWidget(zona, 1)
        abajo = QHBoxLayout()
        abajo.addStretch(1)
        cerrar = QPushButton("Cerrar")
        cerrar.clicked.connect(self.accept)
        abajo.addWidget(cerrar)
        v.addLayout(abajo)
        self.pintar()

    def pintar(self):
        energias = set_dj.curva_energia(self.pistas, self.analisis_de)
        titulos = [p.get("titulo") or "" for p in self.pistas]
        problemas = set_dj.problemas_energia(energias, titulos)
        self.curva.poner(energias, problemas)
        while self.caja.count():
            w = self.caja.takeAt(0).widget()
            if w is not None:
                w.deleteLater()
        conocidas = sum(1 for e in energias if e is not None)
        if conocidas < 2:
            self.et.setText("Aún no se sabe la energía de estas canciones. Enciende «DJ en vivo» o analiza el "
                            "ritmo en el Mezclador y vuelve a mirar.")
            return
        sin = len(energias) - conocidas
        self.et.setText(f"Arriba, más energía. {conocidas} canciones medidas"
                        + (f" y {sin} sin escuchar (puntos grises)." if sin else "."))
        if not problemas:
            self.caja.addWidget(self._texto("La energía va bien: no se estanca ni cae de golpe."))
        for prob in problemas:
            self.caja.addWidget(self._texto("• " + prob["texto"]))
        for sug in set_dj.sugerir_subidas(self.pistas, self.analisis_de, self.extras):
            self.caja.addWidget(self._sugerencia(sug))
        self.caja.addStretch(1)

    def _texto(self, t):
        et = QLabel(t)
        et.setWordWrap(True)
        return et

    def _sugerencia(self, sug):
        fila = QFrame()
        fila.setObjectName("tarjeta")
        h = QHBoxLayout(fila)
        h.setContentsMargins(10, 8, 10, 8)
        et = QLabel(sug["texto"])
        et.setWordWrap(True)
        h.addWidget(et, 1)
        if self.al_aplicar is not None:
            bt = QPushButton("Hacerlo")
            bt.setObjectName("principal")
            bt.setCursor(Qt.PointingHandCursor)
            bt.setAccessibleName("Hacerlo: " + sug["texto"])
            bt.clicked.connect(lambda: self._aplicar(sug))
            h.addWidget(bt)
        return fila

    def _aplicar(self, sug):
        nueva = self.al_aplicar(sug, list(self.pistas))
        if isinstance(nueva, list):
            self.pistas = nueva
        else:
            self.pistas = set_dj.mover_detras(self.pistas, sug["pista"], sug["despues_de"])
        self.aplicado.emit()
        self.pintar()


def abrir_energia(ctx, padre, pistas, analisis_de, al_aplicar=None, extras=(), titulo="Energía del set"):
    hoja = HojaEnergia(ctx, pistas, analisis_de, al_aplicar, extras, titulo, padre)
    hoja.exec()
    return hoja
