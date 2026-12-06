# -*- coding: utf-8 -*-
"""Pantalla de cabina: los Platos en grande para la tele o el proyector.

A pantalla completa (en el segundo monitor si hay uno; si no, en el mismo): un visualizador que baila con lo que
suena de verdad, la canción que suena, la que sigue, el nombre del DJ, el tempo y en qué pulso del compás va, y
cuánto falta para la próxima frase. El fondo late en cada pulso.

El visualizador no escucha la tarjeta: lee el audio de cada plato en el punto exacto que suena (el WAV que ya está
en el disco) y lo pesa por lo que se oye de cada uno (fader × crossfader). Así va en tiempo con la música y no
depende de la tarjeta ni de permisos de grabación.

Esc, doble clic o el botón «Cabina» otra vez la cierran. Clic derecho: cambiar el nombre del DJ.
"""

import math

import numpy as np
from PySide6.QtCore import QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QFont, QGuiApplication, QLinearGradient, QPainter, QRadialGradient
from PySide6.QtWidgets import QInputDialog, QMenu, QWidget

from ..componentes import fuente
from ..estilos import C
from .platos_controles import COLOR_AGUDOS, COLOR_GRAVES, COLOR_MEDIOS, compases_a_frase

BARRAS = 48
VENTANA = 2048
CLAVE_NOMBRE = "platos_nombre_dj"


def bandas_espectro(x, sr=44100, barras=BARRAS):
    """x [n, 2] → `barras` niveles 0..1 en bandas logarítmicas de 40 Hz a 16 kHz."""
    if x is None or not len(x):
        return np.zeros(barras, np.float32)
    mono = x.mean(axis=1) * np.hanning(len(x))
    esp = np.abs(np.fft.rfft(mono)) / (len(x) / 4)
    fr = np.fft.rfftfreq(len(x), 1 / sr)
    bordes = np.geomspace(40, 16000, barras + 1)
    salida = np.zeros(barras, np.float32)
    for i in range(barras):
        sel = (fr >= bordes[i]) & (fr < bordes[i + 1])
        v = float(esp[sel].max()) if sel.any() else 0.0
        db = 20 * math.log10(v + 1e-9)
        salida[i] = min(1.0, max(0.0, (db + 60) / 60))
    return salida


def pantalla_para(ventana):
    """El monitor donde va la cabina: otro distinto del de la ventana de Caudal si lo hay."""
    pantallas = QGuiApplication.screens()
    propia = ventana.screen() if ventana is not None else QGuiApplication.primaryScreen()
    for s in pantallas:
        if s is not propia:
            return s, True
    return propia, False


class Cabina(QWidget):
    def __init__(self, pagina):
        super().__init__(None, Qt.Window | Qt.FramelessWindowHint)
        self.pagina = pagina
        self.mesa = pagina.mesa
        self.setWindowTitle("Caudal · Cabina")
        self.setAccessibleName("Pantalla de cabina")
        self.setCursor(Qt.BlankCursor)
        self.niveles = np.zeros(BARRAS, np.float32)
        self.picos = np.zeros(BARRAS, np.float32)
        self._ultimo_pulso = None
        self._destello = 0.0
        self.otra_pantalla = False
        self.t = QTimer(self)
        self.t.setInterval(33)
        self.t.timeout.connect(self._cuadro)

    # ------------------------------------------------------------ abrir y cerrar
    def mostrar(self):
        pantalla, otra = pantalla_para(self.pagina.window())
        self.otra_pantalla = otra
        if pantalla is not None:
            self.setScreen(pantalla)
            self.setGeometry(pantalla.geometry())
        self.showFullScreen()
        self.t.start()

    def cerrar(self):
        self.t.stop()
        self.hide()

    def keyPressEvent(self, e):
        if e.key() in (Qt.Key_Escape, Qt.Key_T):
            self.cerrar()
            self.pagina.cabina_cerrada()
        else:
            super().keyPressEvent(e)

    def mouseDoubleClickEvent(self, _e):
        self.cerrar()
        self.pagina.cabina_cerrada()

    def contextMenuEvent(self, e):
        self.setCursor(Qt.ArrowCursor)
        m = QMenu(self)
        m.addAction("Cambiar el nombre del DJ…", self.cambiar_nombre)
        m.addAction("Cerrar la cabina", lambda: (self.cerrar(), self.pagina.cabina_cerrada()))
        m.exec(e.globalPos())
        self.setCursor(Qt.BlankCursor)

    def cambiar_nombre(self):
        nombre, ok = QInputDialog.getText(self, "Nombre del DJ", "¿Qué nombre sale en la cabina?",
                                          text=self.nombre_dj())
        if ok:
            self.pagina.col.guardar_estado(CLAVE_NOMBRE, nombre.strip()[:40])
            self.update()

    # ------------------------------------------------------------ datos
    def nombre_dj(self):
        try:
            propio = self.pagina.col.estado(CLAVE_NOMBRE, "") or ""
        except Exception:  # noqa: BLE001
            propio = ""
        return propio or self.pagina._usuario()

    def dominante(self):
        """(plato que más se oye, el otro) entre los que suenan; el que más se oye manda."""
        ga, gb = self.mesa.ganancias()
        A, B = self.mesa.platos["A"], self.mesa.platos["B"]
        pa = ga if (A.sonando or A.rasgando) else -1
        pb = gb if (B.sonando or B.rasgando) else -1
        if pa < 0 and pb < 0:
            return (A if A.cargado else B if B.cargado else None), None
        return (A, B) if pa >= pb else (B, A)

    def siguiente(self, actual):
        """La que sigue: la del otro plato si está cargada; si no, la que eligió «¿Qué sigue?»."""
        if actual is not None:
            otro = self.mesa.otro(actual)
            if otro.cargado and otro.pista is not actual.pista:
                return otro.pista
        return getattr(self.pagina, "elegida_que_sigue", None)

    def _cuadro(self):
        ga, gb = self.mesa.ganancias()
        mezcla = np.zeros(BARRAS, np.float32)
        for pl, g in ((self.mesa.platos["A"], ga), (self.mesa.platos["B"], gb)):
            if not (pl.cargado and (pl.sonando or pl.rasgando)) or g <= 0.01:
                continue
            try:
                disco = pl._abrir_disco()
                inicio = pl.posicion() * disco.sr
                x = disco.leer(inicio + np.arange(VENTANA))
            except Exception:  # noqa: BLE001 - archivo que se está cambiando: este cuadro sin datos
                continue
            mezcla = np.maximum(mezcla, bandas_espectro(x) * min(1.0, g * 1.2))
        # subida al instante, bajada suave (como los vúmetros)
        self.niveles = np.where(mezcla > self.niveles, mezcla, self.niveles * 0.86)
        self.picos = np.where(self.niveles > self.picos, self.niveles, np.maximum(0, self.picos - 0.012))
        actual, _otro = self.dominante()
        if actual is not None and actual.sonando and actual.rejilla.bpm > 0:
            pulso = math.floor(actual.rejilla.indice(actual.posicion()))
            if pulso != self._ultimo_pulso:
                self._ultimo_pulso = pulso
                self._destello = 1.0
        self._destello *= 0.85
        self.update()

    # ------------------------------------------------------------ dibujo
    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        w, h = self.width(), self.height()
        actual, _otro = self.dominante()
        color = QColor(self.pagina.colores.get(actual.nombre if actual else "A", C["acento"]))
        # fondo: oscuro, con un halo del color del plato que late en cada pulso
        g = QLinearGradient(0, 0, 0, h)
        g.setColorAt(0, QColor("#07080C"))
        g.setColorAt(1, QColor("#10131C"))
        p.fillRect(self.rect(), g)
        halo = QRadialGradient(w / 2, h * 0.62, max(w, h) * 0.6)
        c1 = QColor(color)
        c1.setAlpha(int(30 + 70 * self._destello))
        halo.setColorAt(0, c1)
        halo.setColorAt(1, QColor(0, 0, 0, 0))
        p.fillRect(self.rect(), halo)

        u = h / 100.0                                   # todo escala con el alto de la pantalla
        # visualizador: barras simétricas, graves rojos, medios verdes, agudos azules
        zona = QRectF(w * 0.06, h * 0.34, w * 0.88, h * 0.42)
        ancho = zona.width() / BARRAS
        for i in range(BARRAS):
            f = i / (BARRAS - 1)
            base = COLOR_GRAVES if f < 0.3 else COLOR_MEDIOS if f < 0.68 else COLOR_AGUDOS
            alto = max(u * 0.4, self.niveles[i] * zona.height())
            x = zona.x() + i * ancho
            col = QColor(*base)
            col.setAlpha(225)
            p.setPen(Qt.NoPen)
            p.setBrush(col)
            p.drawRoundedRect(QRectF(x + ancho * 0.15, zona.center().y() - alto / 2, ancho * 0.7, alto),
                              ancho * 0.2, ancho * 0.2)
            yp = zona.center().y() - self.picos[i] * zona.height() / 2 - u * 0.6
            p.setBrush(QColor(255, 255, 255, 150))
            p.drawRect(QRectF(x + ancho * 0.15, yp, ancho * 0.7, u * 0.35))

        # arriba: el nombre del DJ
        p.setPen(QColor(C["texto3"]))
        p.setFont(fuente(max(10, int(2.0 * u)), QFont.Bold))
        p.drawText(QRectF(w * 0.06, h * 0.05, w * 0.6, u * 4), Qt.AlignLeft | Qt.AlignVCenter, "EN LA CABINA")
        p.setPen(QColor("#F4F6FA"))
        p.setFont(fuente(max(16, int(6.5 * u)), QFont.Black, titulo=True))
        p.drawText(QRectF(w * 0.06, h * 0.085, w * 0.6, u * 10), Qt.AlignLeft | Qt.AlignVCenter, self.nombre_dj())

        # arriba a la derecha: tempo y pulso del compás
        bpm = actual.bpm_efectivo() if actual is not None else 0.0
        p.setFont(fuente(max(16, int(8 * u)), QFont.Black))
        p.setPen(QColor("#F4F6FA"))
        p.drawText(QRectF(w * 0.55, h * 0.06, w * 0.39, u * 11), Qt.AlignRight | Qt.AlignVCenter,
                   f"{bpm:.1f}" if bpm > 0 else "—")
        p.setPen(QColor(C["texto3"]))
        p.setFont(fuente(max(10, int(2.0 * u)), QFont.Bold))
        p.drawText(QRectF(w * 0.55, h * 0.17, w * 0.39, u * 3.5), Qt.AlignRight | Qt.AlignVCenter, "BPM")
        if actual is not None and actual.rejilla.bpm > 0:
            idx = actual.rejilla.indice(actual.posicion())
            lugar = actual.rejilla.numero_en_compas(math.floor(idx))
            r = u * 1.3
            for k in range(4):
                cx = w * 0.94 - (3 - k) * r * 3.2 - r
                p.setPen(Qt.NoPen)
                p.setBrush(color if k == lugar and actual.sonando else QColor(255, 255, 255, 40))
                p.drawEllipse(QRectF(cx - r, h * 0.225, 2 * r, 2 * r))
            faltan = compases_a_frase(actual.rejilla, actual.posicion())
            if faltan:
                p.setPen(QColor(C["aviso"]) if faltan <= 2 else QColor(C["texto3"]))
                p.setFont(fuente(max(9, int(1.8 * u)), QFont.Bold))
                p.drawText(QRectF(w * 0.5, h * 0.255, w * 0.44, u * 4), Qt.AlignRight | Qt.AlignVCenter,
                           f"Frase nueva en {faltan} {'compás' if faltan == 1 else 'compases'}")

        # abajo: lo que suena y lo que sigue
        def pista_texto(pista):
            if not pista:
                return "—", ""
            return pista.get("titulo") or "Sin título", pista.get("artista") or ""
        tit, art = pista_texto(actual.pista if actual is not None and actual.cargado else None)
        y0 = h * 0.8
        p.setPen(color)
        p.setFont(fuente(max(10, int(2.0 * u)), QFont.Bold))
        p.drawText(QRectF(w * 0.06, y0, w * 0.55, u * 3.5), Qt.AlignLeft | Qt.AlignVCenter, "SONANDO")
        p.setPen(QColor("#F4F6FA"))
        p.setFont(fuente(max(14, int(4.6 * u)), QFont.Black, titulo=True))
        fm = p.fontMetrics()
        p.drawText(QRectF(w * 0.06, y0 + u * 3.5, w * 0.55, u * 7), Qt.AlignLeft | Qt.AlignVCenter,
                   fm.elidedText(tit, Qt.ElideRight, int(w * 0.55)))
        p.setPen(QColor(C["texto2"]))
        p.setFont(fuente(max(10, int(2.6 * u)), QFont.DemiBold))
        p.drawText(QRectF(w * 0.06, y0 + u * 10.5, w * 0.55, u * 4), Qt.AlignLeft | Qt.AlignVCenter, art)
        sig_t, sig_a = pista_texto(self.siguiente(actual))
        p.setPen(QColor(C["texto3"]))
        p.setFont(fuente(max(10, int(2.0 * u)), QFont.Bold))
        p.drawText(QRectF(w * 0.62, y0, w * 0.32, u * 3.5), Qt.AlignRight | Qt.AlignVCenter, "LUEGO")
        p.setPen(QColor(C["texto2"]))
        p.setFont(fuente(max(12, int(3.2 * u)), QFont.Bold))
        fm = p.fontMetrics()
        p.drawText(QRectF(w * 0.62, y0 + u * 3.5, w * 0.32, u * 6), Qt.AlignRight | Qt.AlignVCenter,
                   fm.elidedText(sig_t, Qt.ElideRight, int(w * 0.32)))
        p.setPen(QColor(C["texto3"]))
        p.setFont(fuente(max(9, int(2.2 * u)), QFont.DemiBold))
        p.drawText(QRectF(w * 0.62, y0 + u * 9.5, w * 0.32, u * 4), Qt.AlignRight | Qt.AlignVCenter, sig_a)
        # marca de agua
        p.setPen(QColor(255, 255, 255, 50))
        p.setFont(fuente(max(8, int(1.5 * u)), QFont.Bold))
        p.drawText(QRectF(0, h - u * 4, w - w * 0.03, u * 3), Qt.AlignRight | Qt.AlignVCenter, "Caudal · Platos")
        p.end()

    def closeEvent(self, e):
        self.t.stop()
        super().closeEvent(e)
