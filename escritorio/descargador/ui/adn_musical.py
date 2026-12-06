# -*- coding: utf-8 -*-
"""La tarjeta «Tu ADN musical»: una imagen vertical 1080×1920 con cómo es tu música (géneros, energía, horas,
artistas y época), para guardarla o copiarla y compartirla. Se abre desde tu perfil y desde Tu biblioteca.

El cálculo está en `adn_musical` (el mismo que en el teléfono). Mismo diseño que la tarjeta del teléfono
(app/lib/ui/paginas/adn_musical_pagina.dart), a 3 veces su tamaño."""

import math
import os
import re

from PySide6.QtCore import QPointF, QRectF, Qt
from PySide6.QtGui import QBrush, QColor, QFont, QImage, QLinearGradient, QPainter, QPainterPath, QPen, QPixmap
from PySide6.QtWidgets import QApplication, QDialog, QHBoxLayout, QLabel, QPushButton, QVBoxLayout

from .. import adn_musical as A
from ..hilos import en_segundo_plano
from . import iconos
from .anio_caudal import _fuente, _texto
from .letra_viva import carpeta_imagenes

W, H = 1080, 1920
K = 3.0                                # la tarjeta del teléfono mide 360×640

COLORES_GENERO = {
    "urbano": "#A855F7", "pop": "#EC4899", "rock": "#EF4444", "hiphop": "#F97316", "cumbia": "#FACC15",
    "salsa": "#FB7185", "bachata": "#F472B6", "balada": "#60A5FA", "regional": "#84CC16",
    "electronica": "#22D3EE", "folclore": "#A3E635", "clasica": "#C4B5FD", "kpop": "#F0ABFC",
    "vallenato": "#FCD34D",
}
COLOR_OTRO = "#94A3B8"


def color_genero(g):
    return QColor(COLORES_GENERO.get(g, COLOR_OTRO))


def _mezcla(a, b, t):
    return QColor(round(a.red() + (b.red() - a.red()) * t), round(a.green() + (b.green() - a.green()) * t),
                  round(a.blue() + (b.blue() - a.blue()) * t))


def _helice(p, caja, a, b):
    """La doble hélice de ADN con los dos colores principales."""
    vueltas, pasos = 3.2, 90
    cx, amp = caja.center().x(), caja.width() * 0.36
    for i in range(0, pasos + 1, 3):
        t = i / pasos
        ang = t * vueltas * 2 * math.pi
        y = caja.top() + t * caja.height()
        prof = (math.cos(ang) + 1) / 2
        p.setPen(QPen(QColor(255, 255, 255, int(255 * (0.05 + 0.08 * prof))), 2 * K, Qt.SolidLine, Qt.RoundCap))
        p.drawLine(QPointF(cx + amp * math.sin(ang), y), QPointF(cx - amp * math.sin(ang), y))
    p.setPen(Qt.NoPen)
    for color, signo in ((a, 1.0), (b, -1.0)):
        for i in range(pasos + 1):
            t = i / pasos
            ang = t * vueltas * 2 * math.pi
            prof = (signo * math.cos(ang) + 1) / 2
            c = QColor(color)
            c.setAlphaF(0.18 + 0.32 * prof)
            p.setBrush(c)
            r = (2.2 + 2.2 * prof) * K
            p.drawEllipse(QPointF(cx + signo * amp * math.sin(ang), caja.top() + t * caja.height()), r, r)


def _etiqueta(p, x, y, texto, ancho=900):
    f = _fuente(10.5 * K, QFont.Black)
    f.setLetterSpacing(QFont.AbsoluteSpacing, 1.8 * K)
    p.setFont(f)
    p.setPen(QColor(255, 255, 255, 179))
    p.drawText(QRectF(x, y, ancho, 14 * K), Qt.AlignLeft | Qt.AlignVCenter, texto.upper())


def crear_imagen_adn(res, usuario=""):
    """La tarjeta (de `adn_musical.calcular`) como QImage 1080×1920."""
    img = QImage(W, H, QImage.Format_RGB32)
    p = QPainter(img)
    p.setRenderHint(QPainter.Antialiasing)
    p.setRenderHint(QPainter.TextAntialiasing)
    gen = res.get("generos") or []
    principal = color_genero(gen[0]["clave"]) if gen else QColor("#7C5CFF")
    segundo = color_genero(gen[1]["clave"]) if len(gen) > 1 else QColor("#22D3EE")
    g = QLinearGradient(0, 0, W, H)
    g.setColorAt(0.0, _mezcla(QColor("#120B2E"), principal, 0.42))
    g.setColorAt(0.5, QColor("#0E0A24"))
    g.setColorAt(1.0, _mezcla(QColor("#071A2C"), segundo, 0.30))
    p.fillRect(QRectF(0, 0, W, H), QBrush(g))
    _helice(p, QRectF(W - 120 * K, 20 * K, 150 * K, H - 40 * K), principal, segundo)

    blanco, tenue = QColor(255, 255, 255), QColor(255, 255, 255, 179)
    m = 24 * K
    ancho = W - 2 * m
    y = 24 * K
    _etiqueta(p, m, y + 2 * K, "Mi ADN musical")
    chip = QRectF(W - m - 110 * K, y, 110 * K, 22 * K)
    p.setPen(Qt.NoPen)
    p.setBrush(QColor(255, 255, 255, 36))
    p.drawRoundedRect(chip, 11 * K, 11 * K)
    _texto(p, chip, f"Últimos {A.DIAS} días", 10.5 * K, QFont.ExtraBold, blanco, Qt.AlignHCenter)
    y += 36 * K
    # el titular, en hasta tres líneas
    f = _fuente(29 * K, QFont.Black)
    p.setFont(f)
    p.setPen(blanco)
    caja_tit = QRectF(m, y, 270 * K, 100 * K)
    p.drawText(caja_tit, int(Qt.AlignLeft | Qt.AlignTop | Qt.TextWordWrap), res["titular"])
    alto_tit = p.boundingRect(caja_tit, int(Qt.AlignLeft | Qt.AlignTop | Qt.TextWordWrap), res["titular"]).height()
    y += min(100 * K, alto_tit) + 6 * K
    _texto(p, QRectF(m, y, ancho, 18 * K), f"{res['escuchas']} escuchas · {res['artistas_distintos']} artistas",
           12.5 * K, QFont.Bold, tenue)
    y += 34 * K

    # géneros: una barra de colores y la leyenda
    _etiqueta(p, m, y, "Tus géneros")
    y += 22 * K
    barra = QRectF(m, y, ancho, 16 * K)
    ruta = QPainterPath()
    ruta.addRoundedRect(barra, 8 * K, 8 * K)
    p.save()
    p.setClipPath(ruta)
    p.fillRect(barra, QColor(255, 255, 255, 26))
    x = barra.left()
    for it in gen:
        w = barra.width() * it["porcentaje"] / 100
        p.fillRect(QRectF(x, barra.top(), max(0.0, w - 2 * K), barra.height()), color_genero(it["clave"]))
        x += w
    p.restore()
    y += 25 * K
    if not gen:
        _texto(p, QRectF(m, y, ancho, 18 * K), "Aún no sabemos tus géneros: escucha un poco más.", 12.5 * K,
               QFont.DemiBold, tenue)
        y += 20 * K
    else:
        x = m
        fila_y = y
        f = _fuente(12.5 * K, QFont.ExtraBold)
        p.setFont(f)
        for it in gen[:4]:
            texto = f"{it['nombre']} {it['porcentaje']}%"
            w = p.fontMetrics().horizontalAdvance(texto) + 14 * K
            if x + w > m + ancho:
                x = m
                fila_y += 20 * K
            p.setPen(Qt.NoPen)
            p.setBrush(color_genero(it["clave"]))
            p.drawEllipse(QPointF(x + 4.5 * K, fila_y + 8 * K), 4.5 * K, 4.5 * K)
            p.setPen(blanco)
            p.setFont(f)
            p.drawText(QRectF(x + 14 * K, fila_y, w, 16 * K), Qt.AlignLeft | Qt.AlignVCenter, texto)
            x += w + 12 * K
        y = fila_y + 20 * K
    y += 16 * K

    # energía
    _etiqueta(p, m, y, "Energía")
    _texto(p, QRectF(m, y - 2 * K, ancho, 18 * K), str(res["energia"]), 15 * K, QFont.Black, blanco, Qt.AlignRight)
    y += 22 * K
    barra = QRectF(m, y, ancho, 10 * K)
    gr = QLinearGradient(barra.topLeft(), barra.topRight())
    for t, c in ((0.0, "#60A5FA"), (0.33, "#34D399"), (0.66, "#FACC15"), (1.0, "#F43F5E")):
        gr.setColorAt(t, QColor(c))
    p.setPen(Qt.NoPen)
    p.setBrush(QBrush(gr))
    p.drawRoundedRect(barra, 5 * K, 5 * K)
    cx = barra.left() + 8 * K + (barra.width() - 16 * K) * res["energia"] / 100
    p.setBrush(QColor(0, 0, 0, 80))
    p.drawEllipse(QPointF(cx, barra.center().y() + 1.5 * K), 8.5 * K, 8.5 * K)
    p.setBrush(blanco)
    p.drawEllipse(QPointF(cx, barra.center().y()), 8 * K, 8 * K)
    y += 16 * K
    _texto(p, QRectF(m, y, ancho, 18 * K), res["energia_nombre"], 13 * K, QFont.ExtraBold, blanco)
    y += 32 * K

    # horas
    _etiqueta(p, m, y, "Cuándo escuchas")
    y += 22 * K
    horas = res.get("horas") or [0] * 24
    tope = max(horas + [1])
    paso = ancho / 24
    base = y + 46 * K
    for i, v in enumerate(horas):
        alto = max(3 * K, 44 * K * v / tope)
        if A.franja_de_hora(i) == res["franja"]:
            c = _mezcla(principal, blanco, 0.2)
        else:
            c = QColor(255, 255, 255, 107 if v else 36)
        p.setBrush(c)
        p.drawRoundedRect(QRectF(m + i * paso + 1.2 * K, base - alto, paso - 2.4 * K, alto), 3 * K, 3 * K)
    y = base + 4 * K
    for texto, al, x0 in (("0 h", Qt.AlignLeft, 0.0), ("6 h", Qt.AlignHCenter, 0.25), ("12 h", Qt.AlignHCenter, 0.5),
                          ("18 h", Qt.AlignHCenter, 0.75), ("23 h", Qt.AlignRight, 1.0)):
        w = 60 * K
        x = m + ancho * x0 - (0 if al == Qt.AlignLeft else w if al == Qt.AlignRight else w / 2)
        _texto(p, QRectF(x, y, w, 13 * K), texto, 9.5 * K, QFont.Bold, QColor(255, 255, 255, 153), al)
    y += 17 * K
    _texto(p, QRectF(m, y, ancho, 18 * K), f"Sobre todo {res['franja_texto']} · más a las {res['hora_pico']} h",
           12.5 * K, QFont.Bold, blanco)
    y += 34 * K

    # artistas
    _etiqueta(p, m, y, "Tus artistas")
    y += 21 * K
    x = m
    f = _fuente(12 * K, QFont.ExtraBold)
    p.setFont(f)
    for i, a in enumerate((res.get("artistas") or [])[:4]):
        nombre = p.fontMetrics().elidedText(a["nombre"], Qt.ElideRight, int(ancho - 20 * K))
        w = p.fontMetrics().horizontalAdvance(nombre) + 20 * K
        if x + w > m + ancho:
            x = m
            y += 30 * K
        r = QRectF(x, y, w, 24 * K)
        p.setPen(Qt.NoPen)
        c = QColor(principal) if i == 0 else QColor(255, 255, 255, 31)
        if i == 0:
            c.setAlphaF(0.85)
        p.setBrush(c)
        p.drawRoundedRect(r, 12 * K, 12 * K)
        p.setPen(blanco)
        p.setFont(f)
        p.drawText(r, Qt.AlignCenter, nombre)
        x += w + 6 * K

    # época y cómo exploras, abajo
    epoca = res.get("epoca")
    mitad = (ancho - 10 * K) / 2
    abajo = H - 18 * K - 28 * K - 70 * K
    for i, (titulo, valor, detalle, color) in enumerate((
            ("Tu época", epoca["nombre"] if epoca else "De todo un poco",
             f"{epoca['porcentaje']}% de lo que tiene año" if epoca else "Poca música con año", "#FDE68A"),
            ("Cómo exploras", res["variedad_nombre"], f"{res['artistas_distintos']} artistas distintos", "#99F6E4"))):
        r = QRectF(m + i * (mitad + 10 * K), abajo, mitad, 66 * K)
        p.setPen(QPen(QColor(255, 255, 255, 26), 1 * K))
        p.setBrush(QColor(255, 255, 255, 23))
        p.drawRoundedRect(r, 14 * K, 14 * K)
        f = _fuente(9.5 * K, QFont.Black)
        f.setLetterSpacing(QFont.AbsoluteSpacing, 1.4 * K)
        p.setFont(f)
        p.setPen(QColor(color))
        p.drawText(QRectF(r.left() + 12 * K, r.top() + 9 * K, r.width() - 24 * K, 13 * K),
                   Qt.AlignLeft | Qt.AlignVCenter, titulo.upper())
        _texto(p, QRectF(r.left() + 12 * K, r.top() + 23 * K, r.width() - 24 * K, 22 * K), valor, 17 * K,
               QFont.Black, blanco)
        _texto(p, QRectF(r.left() + 12 * K, r.top() + 45 * K, r.width() - 24 * K, 14 * K), detalle, 10.5 * K,
               QFont.DemiBold, tenue)

    pie = f"@{usuario} · Caudal" if usuario else "Caudal"
    p.drawPixmap(QRectF(W / 2 - 60 * K, H - 18 * K - 18 * K, 16 * K, 16 * K).toRect(), iconos.icono_app(110))
    _texto(p, QRectF(W / 2 - 40 * K, H - 18 * K - 19 * K, 200 * K, 18 * K), pie, 12.5 * K, QFont.Black,
           QColor(255, 255, 255, 217))
    p.end()
    return img


def _nombre_archivo(res):
    return re.sub(r"[^0-9A-Za-z_-]+", "", f"Mi-ADN-musical-{res['hasta']:%Y-%m-%d}") or "adn-musical"


class DialogoAdn(QDialog):
    def __init__(self, ctx, padre=None, ahora=None):
        super().__init__(padre)
        self.ctx = ctx
        self.ahora = ahora
        self.res = None
        self.imagen = None
        self.setWindowTitle("Tu ADN musical")
        self.setMinimumWidth(420)
        v = QVBoxLayout(self)
        v.setContentsMargins(22, 18, 22, 16)
        v.setSpacing(10)
        t = QLabel("Tu ADN musical")
        t.setObjectName("titulo_seccion")
        t.setAlignment(Qt.AlignCenter)
        v.addWidget(t)
        self.estado = QLabel("Leyendo lo que escuchas…")
        self.estado.setObjectName("secundario")
        self.estado.setWordWrap(True)
        self.estado.setAlignment(Qt.AlignCenter)
        v.addWidget(self.estado)
        self.vista = QLabel()
        self.vista.setAlignment(Qt.AlignCenter)
        self.vista.setFixedSize(288, 512)
        v.addWidget(self.vista, 0, Qt.AlignHCenter)
        fila = QHBoxLayout()
        fila.addStretch(1)
        self.bt_guardar = QPushButton("Guardar imagen")
        self.bt_guardar.clicked.connect(self._guardar)
        self.bt_copiar = QPushButton("Copiar")
        self.bt_copiar.setObjectName("contorno")
        self.bt_copiar.clicked.connect(self._copiar)
        cerrar = QPushButton("Cerrar")
        cerrar.setObjectName("contorno")
        cerrar.clicked.connect(self.accept)
        for b in (self.bt_guardar, self.bt_copiar, cerrar):
            fila.addWidget(b)
        fila.addStretch(1)
        v.addLayout(fila)
        self.msg = QLabel("")
        self.msg.setObjectName("secundario")
        self.msg.setAlignment(Qt.AlignCenter)
        self.msg.setWordWrap(True)
        v.addWidget(self.msg)
        self._pintar()
        en_segundo_plano(self._leer, ok=self._listo, error=self._fallo, dueno=self)

    def _leer(self):
        copiar = getattr(self.ctx.coleccion, "copia_de_lectura", None)
        if copiar is None:
            return A.leer(self.ctx.coleccion, self.ahora)
        with copiar() as c:
            return A.leer(c, self.ahora)

    def _listo(self, res):
        self.res = res
        usuario = (getattr(self.ctx, "cuenta", None) or {}).get("usuario") or ""
        self.imagen = crear_imagen_adn(res, usuario) if res["hay_datos"] else None
        self._pintar()

    def _fallo(self, _e):
        self.estado.setText("No se pudo leer lo que escuchaste. Vuelve a intentarlo en un momento.")

    def _pintar(self):
        hay = self.imagen is not None
        if self.res is not None and not self.res["hay_datos"]:
            self.estado.setText(f"Tu ADN aún se está formando: llevas {self.res['escuchas']} escuchas en los "
                                f"últimos {A.DIAS} días. Con unas {A.MINIMO_ESCUCHAS} ya se ve cómo es tu música.")
        elif hay:
            extra = ("" if self.res["energia_medida"] >= 50 else
                     " La energía se calcula por el género y el ánimo de cada canción cuando aún no se midió.")
            self.estado.setText("Así es tu música. Es una imagen vertical, lista para un estado." + extra)
        self.bt_guardar.setEnabled(hay)
        self.bt_copiar.setEnabled(hay)
        if hay:
            self.vista.setPixmap(QPixmap.fromImage(self.imagen).scaled(288, 512, Qt.KeepAspectRatio,
                                                                       Qt.SmoothTransformation))
        else:
            self.vista.clear()

    def _guardar(self):
        if self.imagen is None:
            return
        base = _nombre_archivo(self.res)
        ruta = os.path.join(carpeta_imagenes(), base + ".png")
        n = 2
        while os.path.exists(ruta):
            ruta = os.path.join(carpeta_imagenes(), f"{base} ({n}).png")
            n += 1
        self.imagen.save(ruta, "PNG")
        self.msg.setText("Guardada en Imágenes › Caudal.")

    def _copiar(self):
        if self.imagen is None:
            return
        QApplication.clipboard().setImage(self.imagen)
        self.msg.setText("Copiada: pégala donde quieras.")


def abrir_adn(ctx, padre=None):
    DialogoAdn(ctx, padre).exec()
