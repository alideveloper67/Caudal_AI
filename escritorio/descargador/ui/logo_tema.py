# -*- coding: utf-8 -*-
"""El logo de Caudal con el color del tema (igual que LogoCaudal en app/lib/ui/tema.dart).

Con el cian de siempre (#22D3EE) es el logo original; con otro color, la parte azul toma el tono y el
brillo del acento y la nota blanca sigue blanca. Se recolorea una vez por color y tamaño y se guarda."""

import base64
import colorsys

from PySide6.QtCore import Qt
from PySide6.QtGui import QImage, QPixmap

from .estilos import C, _hsv

CIAN_DE_SIEMPRE = "#22D3EE"

_ORIGINAL = {}
_HECHOS = {}       # (acento, lado) -> QPixmap


def logo_original():
    """El logo tal cual, como QImage RGBA (sin premultiplicar)."""
    if "img" not in _ORIGINAL:
        from .logo_png import LOGO_B64
        img = QImage()
        img.loadFromData(base64.b64decode("".join(LOGO_B64)), "PNG")
        _ORIGINAL["img"] = img.convertToFormat(QImage.Format_RGBA8888)
    return _ORIGINAL["img"]


def _canal(v):
    return max(0, min(255, round(v * 255)))


def _luz(r, g, b):
    """Luminancia relativa (sRGB sin linealizar: basta para comparar lo oscuro)."""
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def recolorear(img, acento):
    """Devuelve una copia de `img` (QImage) con lo azul llevado al tono de `acento` (#RRGGBB).
    Lo casi sin color (saturación < 0.18: la nota y los brillos) queda igual."""
    img = img.convertToFormat(QImage.Format_RGBA8888)
    w, h = img.width(), img.height()
    linea = img.bytesPerLine()
    px = bytearray(img.constBits().tobytes())
    mh, ms, mv = _hsv(acento)
    hechos = {}
    for y in range(h):
        base = y * linea
        for i in range(base, base + w * 4, 4):
            if px[i + 3] == 0:
                continue
            rgb = (px[i], px[i + 1], px[i + 2])
            nuevo = hechos.get(rgb)
            if nuevo is None:
                ch, cs, cv = colorsys.rgb_to_hsv(rgb[0] / 255, rgb[1] / 255, rgb[2] / 255)
                if cs < 0.18:
                    nuevo = rgb
                else:
                    ch *= 360.0
                    # el tono pasa al del acento conservando la LUMINANCIA de cada píxel (un azul
                    # marino a V 0.6 se ve oscuro; un rosa a V 0.6 se ve claro)
                    tono = ((mh + (ch - 224.0) * 0.35 + 360.0) % 360.0) / 360.0
                    sat = max(0.0, min(1.0, ms * (0.75 + 0.3 * cs)))
                    pleno = colorsys.hsv_to_rgb(tono, sat, 1.0)
                    antes = _luz(rgb[0] / 255, rgb[1] / 255, rgb[2] / 255)
                    valor = max(antes * 1.25 / max(0.05, _luz(*pleno)), cv * 0.35)
                    r, g, b = colorsys.hsv_to_rgb(tono, sat, max(0.0, min(1.0, valor)))
                    # mezcla según cuánto color tenía (los bordes suaves con la nota no hacen escalón)
                    peso = max(0.0, min(1.0, (cs - 0.18) / 0.25))
                    nuevo = tuple(round(o + (_canal(n) - o) * peso) for o, n in zip(rgb, (r, g, b)))
                hechos[rgb] = nuevo
            px[i], px[i + 1], px[i + 2] = nuevo
    salida = QImage(bytes(px), w, h, linea, QImage.Format_RGBA8888)
    return salida.copy()       # que no dependa del búfer de Python


def logo(lado, acento=None):
    """El logo de `lado` px con el color del tema (el de ahora si no se dice)."""
    acento = str(acento or C["acento"]).upper()
    clave = (acento, int(lado))
    pm = _HECHOS.get(clave)
    if pm is not None:
        return pm
    img = logo_original()
    if acento != CIAN_DE_SIEMPRE:
        # se recolorea al doble del tamaño pedido (nítido en pantallas con escala) y no más grande
        trabajo = max(64, min(img.width(), int(lado) * 2))
        if trabajo < img.width():
            img = img.scaled(trabajo, trabajo, Qt.KeepAspectRatio, Qt.SmoothTransformation)
        img = recolorear(img, acento)
    pm = QPixmap.fromImage(img).scaled(int(lado), int(lado), Qt.KeepAspectRatio, Qt.SmoothTransformation)
    _HECHOS[clave] = pm
    return pm
