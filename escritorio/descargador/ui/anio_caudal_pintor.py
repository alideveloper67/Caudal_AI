# -*- coding: utf-8 -*-
"""El dibujo de «Tu año en Caudal»: cada capítulo de la historia pintado a mano con QPainter.

Un capítulo se diseña sobre un lienzo de 360 de ancho: 360×640 para historias (sale a 1080×1920) o 360×360
para la tarjeta cuadrada (sale a 1080×1080). La misma función pinta la pantalla (con la entrada animada,
`t` de 0 a 1), las imágenes que se comparten y cada cuadro del video de donadores. Sin widgets: se puede usar
desde un hilo para el video. Mismo diseño que app/lib/ui/paginas/resumen_anual_capitulos.dart."""

import math
import os
import subprocess

from PySide6.QtCore import QPointF, QRectF, Qt
from PySide6.QtGui import (QBrush, QColor, QFont, QFontMetricsF, QImage, QLinearGradient, QPainter,
                           QPainterPath, QPen, QRadialGradient)

from .. import resumen_anual as RA

ANCHO = 360
ALTO_HISTORIA = 640
ALTO_CUADRADA = 360
ESCALA_EXPORTAR = 3                                   # 360 → 1080

BASE = QColor("#0B0E14")
# (brillo de arriba, brillo de abajo) de cada capítulo
COLORES = {
    "portada": ("#22D3EE", "#7C5CFF"), "minutos": ("#22D3EE", "#0EA5C6"), "primera": ("#FFB443", "#FF7A45"),
    "meses": ("#2BD576", "#22D3EE"), "horas": ("#7C5CFF", "#22D3EE"), "canciones": ("#FF5C8A", "#7C5CFF"),
    "repetida": ("#FF7A45", "#FF5C8A"), "artistas": ("#7C5CFF", "#FF5C8A"), "descubiertos": ("#2BD576", "#7C5CFF"),
    "estaciones": ("#FFB443", "#2BD576"), "animos": ("#C4B5FD", "#F472B6"), "racha": ("#FFB443", "#FF7A45"),
    "tipo": ("#F472B6", "#22D3EE"), "comunidad": ("#22D3EE", "#2BD576"), "mezcla": ("#FF5C8A", "#FFB443"),
    "cierre": ("#22D3EE", "#F472B6"),
}
ORO = ("#F6E7B0", "#C9A24A", "#8C6A1F", "#E9D18A")
ANIMO_COLOR = {"triste": "#67E8F9", "fiesta": "#FFB443", "romantica": "#F472B6"}
ANIMO_NOMBRE = {"triste": "Melancolía", "fiesta": "Fiesta", "romantica": "Amor"}
ESTACION_COLOR = {"verano": "#FFB443", "otono": "#FF7A45", "invierno": "#67E8F9", "primavera": "#2BD576"}
BLANCO = QColor(255, 255, 255)


def _suave(x):
    x = max(0.0, min(1.0, x))
    return 1 - (1 - x) ** 3


def _entra(t, i, paso=0.08, largo=0.45):
    """Progreso del elemento i: entran uno detrás de otro."""
    return _suave((t - i * paso) / largo)


def fuente(px, peso=QFont.Bold, espacio=0.0):
    f = QFont("Segoe UI")
    f.setPixelSize(max(1, int(round(px))))
    f.setWeight(peso)
    if espacio:
        f.setLetterSpacing(QFont.AbsoluteSpacing, espacio)
    return f


def _plural(n, uno, varios):
    return uno if n == 1 else varios


class Portadas:
    """Carátulas de la historia: se piden una vez (imagenes.imagen) y se dibujan recortadas."""

    def __init__(self, al_llegar=None):
        self.al_llegar = al_llegar
        self.imgs = {}

    def pedir(self, url):
        if not url or url in self.imgs:
            return
        self.imgs[url] = None
        try:
            from . import imagenes
        except Exception:  # noqa: BLE001
            return

        def listo(img, url=url):
            self.imgs[url] = img if img is not None and not img.isNull() else None
            if self.al_llegar:
                try:
                    self.al_llegar()
                except RuntimeError:
                    pass
        imagenes.imagen(url, listo)

    def get(self, url):
        return self.imgs.get(url) if url else None


class PintorAnio:
    """Pinta un capítulo del año en un lienzo de 360 × `alto` (en lógico)."""

    def __init__(self, res, donador=False, usuario="", comunidad=None, portadas=None):
        self.res = res
        self.donador = bool(donador)
        self.usuario = usuario or ""
        self.comunidad = comunidad
        self.portadas = portadas or Portadas()
        self.exportando = False

    # ------------------------------------------------------------ piezas

    def _txt(self, p, rect, texto, px, peso=QFont.Normal, color=BLANCO, alfa=1.0, alin=Qt.AlignLeft | Qt.AlignVCenter,
             envolver=False, espacio=0.0):
        f = fuente(px, peso, espacio)
        p.setFont(f)
        c = QColor(color)
        c.setAlphaF(max(0.0, min(1.0, c.alphaF() * alfa)))
        p.setPen(c)
        texto = str(texto)
        if envolver:
            p.drawText(rect, int(alin) | Qt.TextWordWrap, texto)
        else:
            corto = QFontMetricsF(f).elidedText(texto, Qt.ElideRight, rect.width())
            p.drawText(rect, int(alin), corto)

    def _alto_texto(self, texto, px, peso, ancho):
        m = QFontMetricsF(fuente(px, peso))
        return m.boundingRect(QRectF(0, 0, ancho, 2000), Qt.TextWordWrap, str(texto)).height()

    def _fondo(self, p, cap, alto, reloj):
        a, b = COLORES.get(cap, COLORES["portada"])
        p.fillRect(QRectF(0, 0, ANCHO, alto), BASE)
        p.setPen(Qt.NoPen)
        for (cx, cy, rad, color, alfa, fase) in ((0.86, 0.10, 0.78, a, 92, 0.0), (0.08, 0.92, 0.86, b, 70, 2.1)):
            x = ANCHO * cx + math.sin(reloj * 0.35 + fase) * 10
            y = alto * cy + math.cos(reloj * 0.28 + fase) * 8
            r = ANCHO * rad
            g = QRadialGradient(QPointF(x, y), r)
            c0 = QColor(color)
            c0.setAlpha(alfa)
            c1 = QColor(color)
            c1.setAlpha(0)
            g.setColorAt(0, c0)
            g.setColorAt(1, c1)
            p.setBrush(g)
            p.drawEllipse(QPointF(x, y), r, r)
        # un velo suave arriba y abajo para que el texto se lea siempre
        v = QLinearGradient(0, 0, 0, alto)
        v.setColorAt(0, QColor(11, 14, 20, 70))
        v.setColorAt(0.5, QColor(11, 14, 20, 0))
        v.setColorAt(1, QColor(11, 14, 20, 110))
        p.fillRect(QRectF(0, 0, ANCHO, alto), v)

    def _oro(self, x0, y0, x1, y1, alfa=255):
        g = QLinearGradient(x0, y0, x1, y1)
        for i, c in enumerate(ORO):
            q = QColor(c)
            q.setAlpha(alfa)
            g.setColorAt(i / (len(ORO) - 1), q)
        return g

    def _marco_oro(self, p, alto):
        """El acabado de donador: un filo dorado finito, casi un susurro."""
        p.setBrush(Qt.NoBrush)
        p.setPen(QPen(QBrush(self._oro(0, 0, ANCHO, alto, 140)), 1.2))
        p.drawRoundedRect(QRectF(8, 8, ANCHO - 16, alto - 16), 16, 16)

    def _cabecera(self, p, alto):
        anio = self.res.get("anio", "")
        self._txt(p, QRectF(24, 18, 220, 16), f"TU AÑO EN CAUDAL · {anio}", 9, QFont.Bold, BLANCO, 0.6,
                  espacio=1.4)
        if self.donador:
            f = fuente(7.5, QFont.Bold, 1.2)
            texto = "EDICIÓN DONADOR"
            w = QFontMetricsF(f).horizontalAdvance(texto) + 16
            caja = QRectF(ANCHO - 24 - w, 17, w, 18)
            p.setBrush(QColor(201, 162, 74, 28))
            p.setPen(QPen(QBrush(self._oro(caja.left(), 0, caja.right(), 0, 200)), 0.9))
            p.drawRoundedRect(caja, 9, 9)
            p.setFont(f)
            p.setPen(QColor(ORO[0]))
            p.drawText(caja, Qt.AlignCenter, texto)

    def _pie(self, p, alto):
        y = alto - 32
        try:
            from . import iconos
            pm = iconos.icono_app(64)
            p.drawPixmap(QRectF(24, y + 1, 14, 14), pm, QRectF(pm.rect()))
        except Exception:  # noqa: BLE001
            pass
        self._txt(p, QRectF(42, y, 100, 16), "Caudal", 11, QFont.Black, BLANCO, 0.85)
        if self.usuario:
            self._txt(p, QRectF(ANCHO - 24 - 200, y, 200, 16), f"@{self.usuario}", 10, QFont.DemiBold, BLANCO,
                      0.55, Qt.AlignRight | Qt.AlignVCenter)

    def _kicker(self, p, y, texto, color, a=1.0):
        p.setOpacity(a)
        self._txt(p, QRectF(24, y + 6 * (1 - a), ANCHO - 48, 16), texto.upper(), 10, QFont.Bold, QColor(color), 1.0,
                  espacio=1.6)
        p.setOpacity(1.0)

    def _titulo(self, p, y, texto, px, a=1.0, ancho=ANCHO - 48, x=24, alin=Qt.AlignLeft):
        """Título que puede ocupar dos líneas. Devuelve el alto usado."""
        h = min(self._alto_texto(texto, px, QFont.Black, ancho), px * 2.5)
        p.setOpacity(a)
        self._txt(p, QRectF(x, y + 8 * (1 - a), ancho, h), texto, px, QFont.Black, BLANCO, 1.0,
                  alin | Qt.AlignTop, envolver=True)
        p.setOpacity(1.0)
        return h

    def _pastilla(self, p, x, y, texto, px=11, color=BLANCO, fondo_alfa=34, centrar=False, alto=24):
        f = fuente(px, QFont.Bold)
        w = QFontMetricsF(f).horizontalAdvance(texto) + 22
        if centrar:
            x = x - w / 2
        caja = QRectF(x, y, w, alto)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(255, 255, 255, fondo_alfa))
        p.drawRoundedRect(caja, alto / 2, alto / 2)
        p.setFont(f)
        p.setPen(QColor(color))
        p.drawText(caja, Qt.AlignCenter, texto)
        return w

    def _portada(self, p, url, rect, radio=8, redonda=False):
        ruta = QPainterPath()
        if redonda:
            ruta.addEllipse(rect)
        else:
            ruta.addRoundedRect(rect, radio, radio)
        img = self.portadas.get(url)
        if img is not None:
            p.save()
            p.setClipPath(ruta, Qt.IntersectClip)
            lado = min(img.width(), img.height())
            fuente_r = QRectF((img.width() - lado) / 2, (img.height() - lado) / 2, lado, lado)
            p.drawImage(rect, img, fuente_r)
            p.restore()
            return
        g = QLinearGradient(rect.topLeft(), rect.bottomRight())
        g.setColorAt(0, QColor(255, 255, 255, 40))
        g.setColorAt(1, QColor(255, 255, 255, 14))
        p.fillPath(ruta, g)
        # una nota musical sencilla en el centro
        c = rect.center()
        s = min(rect.width(), rect.height()) * 0.18
        p.setPen(QPen(QColor(255, 255, 255, 150), max(1.0, s * 0.22), Qt.SolidLine, Qt.RoundCap))
        p.drawLine(QPointF(c.x() + s * 0.5, c.y() - s * 1.2), QPointF(c.x() + s * 0.5, c.y() + s * 0.6))
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(255, 255, 255, 150))
        p.drawEllipse(QPointF(c.x() - s * 0.05, c.y() + s * 0.7), s * 0.6, s * 0.48)

    def _anio_degradado(self, p, rect, px, a=1.0):
        f = fuente(px, QFont.Black)
        texto = str(self.res.get("anio", ""))
        w = QFontMetricsF(f).horizontalAdvance(texto)
        ruta = QPainterPath()
        base = rect.top() + QFontMetricsF(f).ascent() * 0.92
        ruta.addText(QPointF(rect.center().x() - w / 2, base), f, texto)
        if self.donador:
            br = QBrush(self._oro(rect.center().x() - w / 2, rect.top(), rect.center().x() + w / 2, rect.bottom()))
        else:
            g = QLinearGradient(rect.center().x() - w / 2, rect.top(), rect.center().x() + w / 2, rect.bottom())
            g.setColorAt(0.0, QColor("#34D399"))
            g.setColorAt(0.5, QColor("#22D3EE"))
            g.setColorAt(1.0, QColor("#F472B6"))
            br = QBrush(g)
        p.setOpacity(a)
        p.fillPath(ruta, br)
        p.setOpacity(1.0)

    # ------------------------------------------------------------ pintar

    def pintar(self, p, cap, alto=ALTO_HISTORIA, t=1.0, reloj=0.0):
        """Pinta el capítulo `cap` en (0, 0, 360, alto)."""
        p.save()
        p.setRenderHint(QPainter.Antialiasing, True)
        p.setRenderHint(QPainter.TextAntialiasing, True)
        p.setRenderHint(QPainter.SmoothPixmapTransform, True)
        ruta = QPainterPath()
        ruta.addRect(QRectF(0, 0, ANCHO, alto))
        p.setClipPath(ruta)
        self._fondo(p, cap, alto, reloj)
        if self.donador:
            self._marco_oro(p, alto)
        self._cabecera(p, alto)
        compacto = alto < 500
        metodo = getattr(self, "_c_" + cap, None)
        if metodo is not None and self.res.get("hay_datos"):
            metodo(p, t, alto, compacto)
        elif metodo is not None and cap == "cierre":
            metodo(p, t, alto, compacto)
        self._pie(p, alto)
        p.restore()

    # ------------------------------------------------------------ capítulos

    def _c_portada(self, p, t, alto, compacto):
        r = self.res
        cy = alto * (0.46 if not compacto else 0.42)
        if not compacto:
            # ondas suaves abajo, como el agua del logo de Caudal
            p.setBrush(Qt.NoBrush)
            for k in range(5):
                c = QColor(COLORES["portada"][k % 2])
                c.setAlpha(int((46 - k * 7) * _entra(t, 2 + k * 0.4)))
                p.setPen(QPen(c, 1.4))
                ruta = QPainterPath()
                y0 = alto - 150 + k * 16
                ruta.moveTo(-10, y0)
                for i in range(0, 400, 10):
                    ruta.lineTo(i, y0 + math.sin(i / 46.0 + k * 0.9) * (7 - k))
                p.drawPath(ruta)
        a = _entra(t, 0)
        p.setOpacity(a)
        self._txt(p, QRectF(24, cy - (118 if not compacto else 86), ANCHO - 48, 30), "Tu año en Caudal", 20,
                  QFont.Bold, BLANCO, 0.85, Qt.AlignCenter)
        p.setOpacity(1.0)
        b = _entra(t, 1, largo=0.6)
        px = 116 if not compacto else 86
        self._anio_degradado(p, QRectF(0, cy - px * 0.62 + 14 * (1 - b), ANCHO, px), px, b)
        c = _entra(t, 3)
        p.setOpacity(c)
        frase = (f"{RA.miles(r['minutos'])} minutos, {RA.miles(r['canciones_distintas'])} canciones y "
                 f"{RA.miles(r['artistas_distintos'])} artistas. Esta es tu historia.")
        self._txt(p, QRectF(40, cy + px * 0.55, ANCHO - 80, 60), frase, 14 if not compacto else 12.5,
                  QFont.DemiBold, BLANCO, 0.8, Qt.AlignHCenter | Qt.AlignTop, envolver=True)
        p.setOpacity(1.0)
        if not self.exportando and not compacto:
            d = _entra(t, 6)
            p.setOpacity(d * 0.6)
            self._txt(p, QRectF(24, alto - 196, ANCHO - 48, 18), "Toca para seguir  →", 11, QFont.DemiBold, BLANCO,
                      1.0, Qt.AlignCenter)
            p.setOpacity(1.0)

    def _c_minutos(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["minutos"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Minutos", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Este año escuchaste", 24 if not compacto else 20, _entra(t, 1)) + 6
        a = _entra(t, 2, largo=0.8)
        p.setOpacity(_entra(t, 2))
        n = int(round(r["minutos"] * a))
        px = 84 if not compacto else 62
        if r["minutos"] >= 100000:
            px = int(px * 0.8)
        self._txt(p, QRectF(20, y, ANCHO - 40, px * 1.15), RA.miles(n), px, QFont.Black, BLANCO)
        y += px * 1.15
        self._txt(p, QRectF(24, y, ANCHO - 48, 24), _plural(r["minutos"], "minuto de música", "minutos de música"),
                  18 if not compacto else 15, QFont.Bold, QColor(acento))
        p.setOpacity(1.0)
        y += 30
        if r["minutos"] >= 120:
            self._pastilla(p, 24, y, f"Son {RA.texto_horas(r['minutos'])}", 11.5)
            y += 34
        datos = [(r["escuchas"], "reproducciones"), (r["canciones_distintas"], "canciones"),
                 (r["artistas_distintos"], "artistas"), (r["dias_con_musica"], "días con música")]
        if compacto:
            datos = datos[:3]
            ancho = (ANCHO - 48) / 3
            for i, (v, rot) in enumerate(datos):
                c = _entra(t, 4 + i)
                p.setOpacity(c)
                x = 24 + i * ancho
                yy = alto - 96 + 8 * (1 - c)
                self._txt(p, QRectF(x, yy, ancho - 6, 30), RA.miles(v), 24, QFont.Black)
                self._txt(p, QRectF(x, yy + 28, ancho - 6, 16), rot, 10.5, QFont.DemiBold, BLANCO, 0.7)
            p.setOpacity(1.0)
            return
        ancho = (ANCHO - 48 - 12) / 2
        y0 = max(y + 10, alto - 216)
        for i, (v, rot) in enumerate(datos):
            c = _entra(t, 4 + i)
            p.setOpacity(c)
            x = 24 + (i % 2) * (ancho + 12)
            yy = y0 + (i // 2) * 84 + 8 * (1 - c)
            caja = QRectF(x, yy, ancho, 74)
            p.setPen(QPen(QColor(255, 255, 255, 30), 1))
            p.setBrush(QColor(255, 255, 255, 16))
            p.drawRoundedRect(caja, 14, 14)
            self._txt(p, QRectF(x + 14, yy + 10, ancho - 28, 32), RA.miles(v), 26, QFont.Black)
            self._txt(p, QRectF(x + 14, yy + 44, ancho - 28, 18), rot, 11.5, QFont.DemiBold, BLANCO, 0.7)
        p.setOpacity(1.0)

    def _c_primera(self, p, t, alto, compacto):
        c = self.res.get("primera")
        acento = COLORES["primera"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tu primera escucha", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Así empezó tu año", 24 if not compacto else 20, _entra(t, 1)) + 14
        if not c:
            return
        a = _entra(t, 2, largo=0.6)
        lado = 190 if not compacto else 120
        if compacto:
            rect = QRectF(24, y + 6, lado, lado)
            p.setOpacity(a)
            self._portada(p, c["miniatura"], rect, 12)
            x = 24 + lado + 16
            h = min(self._alto_texto(c["titulo"], 17, QFont.Black, ANCHO - x - 24), 46)
            yy = y + 6 + (lado - (h + 52)) / 2
            self._txt(p, QRectF(x, yy, ANCHO - x - 24, h), c["titulo"], 17, QFont.Black, envolver=True,
                      alin=Qt.AlignLeft | Qt.AlignTop)
            self._txt(p, QRectF(x, yy + h + 4, ANCHO - x - 24, 20), c["artista"], 12.5, QFont.DemiBold, BLANCO, 0.75)
            self._txt(p, QRectF(x, yy + h + 30, ANCHO - x - 24, 20), f"{c['texto']} · {c['hora']}", 11.5, QFont.Bold,
                      QColor(acento))
            p.setOpacity(1.0)
            return
        p.save()
        p.setOpacity(a)
        p.translate(ANCHO / 2, y + lado / 2 + 10)
        p.rotate(-4 * (1 - a))
        p.scale(0.9 + 0.1 * a, 0.9 + 0.1 * a)
        rect = QRectF(-lado / 2, -lado / 2, lado, lado)
        p.setPen(Qt.NoPen)
        for k in range(3):
            p.setBrush(QColor(0, 0, 0, 34))
            p.drawRoundedRect(rect.adjusted(-k * 2, k * 4, k * 2, k * 6), 16, 16)
        self._portada(p, c["miniatura"], rect, 16)
        p.restore()
        y += lado + 34
        b = _entra(t, 4)
        p.setOpacity(b)
        self._txt(p, QRectF(24, y, ANCHO - 48, 30), c["titulo"], 22, QFont.Black, alin=Qt.AlignCenter)
        self._txt(p, QRectF(24, y + 30, ANCHO - 48, 22), c["artista"], 14, QFont.DemiBold, BLANCO, 0.75,
                  Qt.AlignCenter)
        p.setOpacity(1.0)
        d = _entra(t, 6)
        p.setOpacity(d)
        self._pastilla(p, ANCHO / 2, y + 66, f"{c['texto']} · {c['hora']}", 12, QColor(acento), centrar=True)
        p.setOpacity(1.0)

    def _c_meses(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["meses"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Mes a mes", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Tu año, mes a mes", 24 if not compacto else 20, _entra(t, 1)) + 10
        por_mes = r.get("por_mes") or [0] * 12
        maximo = max(por_mes) or 1
        top = (r.get("mes_top") or {}).get("mes")
        alto_area = (alto - 44 - 70) - (y + 30) if not compacto else (alto - 44 - 46) - (y + 18)
        area = QRectF(24, y + (30 if not compacto else 18), ANCHO - 48, max(60, alto_area))
        paso = area.width() / 12
        p.setPen(QPen(QColor(255, 255, 255, 36), 1, Qt.DashLine))
        p.drawLine(QPointF(area.left(), area.bottom()), QPointF(area.right(), area.bottom()))
        for i, m in enumerate(por_mes):
            b = _entra(t, 2 + i * 0.35, largo=0.5)
            h = max(3.0, (area.height() - 22) * (m / maximo)) * b
            barra = QRectF(area.left() + i * paso + paso * 0.18, area.bottom() - h, paso * 0.64, h)
            es_top = (i + 1) == top
            p.setPen(Qt.NoPen)
            if es_top:
                g = QLinearGradient(barra.topLeft(), barra.bottomLeft())
                g.setColorAt(0, QColor(acento))
                g.setColorAt(1, QColor(acento).darker(160))
                p.setBrush(g)
            else:
                p.setBrush(QColor(255, 255, 255, 70 if m else 26))
            p.drawRoundedRect(barra, paso * 0.22, paso * 0.22)
            if es_top and b > 0.6:
                p.setOpacity((b - 0.6) / 0.4)
                self._txt(p, QRectF(barra.center().x() - 40, barra.top() - 20, 80, 16), RA.miles(m), 10.5,
                          QFont.Black, QColor(acento), alin=Qt.AlignCenter)
                p.setOpacity(1.0)
            self._txt(p, QRectF(area.left() + i * paso, area.bottom() + 4, paso, 16),
                      RA.MESES_CORTOS[i][0].upper(), 10, QFont.Bold, BLANCO, 1.0 if es_top else 0.55, Qt.AlignCenter)
        mt = r.get("mes_top")
        if mt:
            c = _entra(t, 7)
            p.setOpacity(c)
            texto = f"Tu mes fue {mt['nombre']}: {RA.miles(mt['minutos'])} min"
            self._txt(p, QRectF(24, alto - 44 - (40 if not compacto else 26), ANCHO - 48, 20), texto,
                      13.5 if not compacto else 12, QFont.Bold, BLANCO, 0.9)
            p.setOpacity(1.0)

    def _c_horas(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["horas"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tus horas", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Cuándo suena tu música", 24 if not compacto else 20, _entra(t, 1)) + 14
        m = r.get("horas_semana") or [[0] * 24 for _ in range(7)]
        maximo = max(max(f) for f in m) or 1
        x0 = 24 + 16
        ancho = ANCHO - 24 - x0
        lado = ancho / 24
        hueco = 1.4
        if compacto:
            alto_celda = min(lado * 1.25, 26)
        else:
            libre = (alto - 44 - 120) - (y + 16)
            alto_celda = max(lado, min(40, (libre - 6 * hueco) / 7))
        letras = ["L", "M", "X", "J", "V", "S", "D"]
        for fila in range(7):
            yy = y + 16 + fila * (alto_celda + hueco)
            self._txt(p, QRectF(24, yy, 14, alto_celda), letras[fila], 9.5, QFont.Bold, BLANCO, 0.6)
            for h in range(24):
                c = _entra(t, 2 + (fila * 24 + h) / 168 * 4, largo=0.3)
                if c <= 0:
                    continue
                v = m[fila][h]
                col = QColor(acento)
                col.setAlpha(int((22 if v == 0 else 60 + 195 * (v / maximo) ** 0.7) * c))
                p.setPen(Qt.NoPen)
                p.setBrush(col)
                p.drawRoundedRect(QRectF(x0 + h * lado + hueco / 2, yy, lado - hueco, alto_celda), 2.5, 2.5)
        yy = y + 16 + 7 * (alto_celda + hueco) + 4
        for h in (0, 6, 12, 18):
            self._txt(p, QRectF(x0 + h * lado - 2, yy, 30, 14), f"{h:02d}", 9.5, QFont.DemiBold, BLANCO, 0.55)
        if not compacto:
            # las cuatro partes del día, como una regla debajo de las horas
            yy += 18
            for (desde, hasta, nombre) in ((0, 6, "madrugada"), (6, 12, "mañana"), (12, 19, "tarde"), (19, 24, "noche")):
                caja = QRectF(x0 + desde * lado + 1, yy, (hasta - desde) * lado - 2, 3)
                p.setPen(Qt.NoPen)
                p.setBrush(QColor(255, 255, 255, 40))
                p.drawRoundedRect(caja, 1.5, 1.5)
                self._txt(p, QRectF(caja.left(), yy + 5, caja.width(), 14), nombre, 9, QFont.DemiBold, BLANCO, 0.55,
                          Qt.AlignCenter)
            yy += 8
        mejor = max(((f, h) for f in range(7) for h in range(24)), key=lambda x: (m[x[0]][x[1]], -x[0], -x[1]))
        c = _entra(t, 7)
        p.setOpacity(c)
        if m[mejor[0]][mejor[1]]:
            dia = RA.DIAS_SEMANA[mejor[0]]
            texto = f"Tu momento: los {dia if dia.endswith('s') else dia + 's'} a las {mejor[1]:02d}:00"
            self._txt(p, QRectF(24, yy + (34 if not compacto else 18), ANCHO - 48, 50), texto,
                      18 if not compacto else 12.5, QFont.Black if not compacto else QFont.Bold, envolver=True,
                      alin=Qt.AlignLeft | Qt.AlignTop)
        p.setOpacity(1.0)

    def _fila_cancion(self, p, y, i, c, a, alto_fila=54, destacada=False, mostrar_rango=True):
        dx = 24 * (1 - a)
        p.setOpacity(a)
        if destacada:
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(255, 255, 255, 22))
            p.drawRoundedRect(QRectF(16 + dx, y - 4, ANCHO - 32, alto_fila + 8), 12, 12)
        x = 24 + dx
        if mostrar_rango:
            self._txt(p, QRectF(x, y, 26, alto_fila), str(i + 1), 20, QFont.Black, alin=Qt.AlignCenter)
            x += 32
        lado = alto_fila - 8
        self._portada(p, c.get("miniatura", ""), QRectF(x, y + 4, lado, lado), 7)
        x += lado + 12
        ancho = ANCHO - x - 24 - 64
        self._txt(p, QRectF(x, y + 7, ancho, 22), c.get("titulo", ""), 14.5, QFont.Bold)
        self._txt(p, QRectF(x, y + 28, ancho, 18), c.get("artista", ""), 12, QFont.Normal, BLANCO, 0.7)
        v = c.get("veces", 0)
        self._txt(p, QRectF(ANCHO - 24 - 70 + dx, y, 70, alto_fila), f"{v} {_plural(v, 'vez', 'veces')}", 11.5,
                  QFont.Bold, BLANCO, 0.8, Qt.AlignRight | Qt.AlignVCenter)
        p.setOpacity(1.0)

    def _c_canciones(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["canciones"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tus canciones", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Las que más sonaron", 24 if not compacto else 20, _entra(t, 1)) + 16
        lista = r.get("top_canciones") or []
        n = 5 if not compacto else 3
        alto_fila = 68 if not compacto else 50
        hueco = 14 if not compacto else 10
        for i, c in enumerate(lista[:n]):
            self._fila_cancion(p, y + i * (alto_fila + hueco), i, c, _entra(t, 2 + i), alto_fila, destacada=i == 0)

    def _c_repetida(self, p, t, alto, compacto):
        c = self.res.get("repetida_dia")
        acento = COLORES["repetida"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "En repetición", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Un día no pudiste parar", 24 if not compacto else 20, _entra(t, 1)) + 14
        if not c:
            return
        a = _entra(t, 2, largo=0.6)
        if not compacto:
            self._repetida_alta(p, t, alto, y, c, acento, a)
            return
        lado = 104
        p.setOpacity(a)
        self._portada(p, c["miniatura"], QRectF(24, y + 8 * (1 - a), lado, lado), 12)
        x = 24 + lado + 18
        n = int(round(c["veces"] * _entra(t, 3, largo=0.8)))
        self._txt(p, QRectF(x, y + 4, ANCHO - x - 20, 70 if not compacto else 52), str(n), 64 if not compacto else 46,
                  QFont.Black, QColor(acento))
        self._txt(p, QRectF(x, y + (72 if not compacto else 54), ANCHO - x - 20, 20), "veces en un solo día", 13,
                  QFont.Bold, BLANCO, 0.85)
        self._txt(p, QRectF(x, y + (96 if not compacto else 76), ANCHO - x - 20, 20), f"el {c['texto']}", 12,
                  QFont.DemiBold, BLANCO, 0.65)
        p.setOpacity(1.0)
        y += lado + 22
        b = _entra(t, 5)
        p.setOpacity(b)
        self._txt(p, QRectF(24, y, ANCHO - 48, 28), c["titulo"], 20 if not compacto else 16, QFont.Black)
        self._txt(p, QRectF(24, y + 28, ANCHO - 48, 20), c["artista"], 13, QFont.DemiBold, BLANCO, 0.75)
        p.setOpacity(1.0)
        if not compacto:
            d = _entra(t, 7)
            p.setOpacity(d)
            self._txt(p, QRectF(24, y + 70, ANCHO - 48, 60),
                      "Hay canciones que se piden otra vez apenas terminan. Esta fue la tuya.", 13.5, QFont.DemiBold,
                      BLANCO, 0.8, Qt.AlignLeft | Qt.AlignTop, envolver=True)
            p.setOpacity(1.0)

    def _repetida_alta(self, p, t, alto, y, c, acento, a):
        lado = 200
        p.save()
        p.setOpacity(a)
        p.translate(ANCHO / 2, y + 10 + lado / 2)
        p.scale(0.92 + 0.08 * a, 0.92 + 0.08 * a)
        rect = QRectF(-lado / 2, -lado / 2, lado, lado)
        p.setPen(Qt.NoPen)
        for k in range(3):
            p.setBrush(QColor(0, 0, 0, 34))
            p.drawRoundedRect(rect.adjusted(-k * 2, k * 4, k * 2, k * 6), 16, 16)
        self._portada(p, c["miniatura"], rect, 16)
        p.restore()
        y += lado + 30
        b = _entra(t, 3, largo=0.8)
        p.setOpacity(_entra(t, 3))
        n = str(int(round(c["veces"] * b)))
        f = fuente(72, QFont.Black)
        w = QFontMetricsF(f).horizontalAdvance(n)
        f2 = fuente(17, QFont.Bold)
        texto = _plural(c["veces"], "vez en un solo día", "veces en un solo día")
        w2 = QFontMetricsF(f2).horizontalAdvance(texto)
        x = ANCHO / 2 - (w + 12 + w2) / 2
        self._txt(p, QRectF(x, y, w + 4, 84), n, 72, QFont.Black, QColor(acento))
        self._txt(p, QRectF(x + w + 12, y + 30, w2 + 4, 30), texto, 17, QFont.Bold)
        p.setOpacity(1.0)
        y += 92
        d = _entra(t, 5)
        p.setOpacity(d)
        self._txt(p, QRectF(24, y, ANCHO - 48, 30), c["titulo"], 22, QFont.Black, alin=Qt.AlignCenter)
        self._txt(p, QRectF(24, y + 30, ANCHO - 48, 22), c["artista"], 14, QFont.DemiBold, BLANCO, 0.75,
                  Qt.AlignCenter)
        p.setOpacity(1.0)
        e = _entra(t, 7)
        p.setOpacity(e)
        self._pastilla(p, ANCHO / 2, y + 66, f"el {c['texto']}", 12, QColor(acento), centrar=True)
        p.setOpacity(1.0)

    def _c_artistas(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["artistas"][0]
        arts = r.get("top_artistas") or []
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tus artistas", acento, _entra(t, 0))
        y += 22
        self._txt(p, QRectF(24, y, ANCHO - 48, 22), "Tu artista del año", 15, QFont.Bold, BLANCO,
                  _entra(t, 1) * 0.8)
        y += 26
        if not arts:
            return
        a = _entra(t, 2, largo=0.6)
        px = 46 if not compacto else 28
        if not compacto:
            y += 10
        h = min(self._alto_texto(arts[0]["nombre"], px, QFont.Black, ANCHO - 48), px * 2.6)
        p.setOpacity(a)
        self._txt(p, QRectF(24, y + 10 * (1 - a), ANCHO - 48, h), arts[0]["nombre"], px, QFont.Black,
                  envolver=True, alin=Qt.AlignLeft | Qt.AlignTop)
        y += h + 4
        self._txt(p, QRectF(24, y, ANCHO - 48, 20), f"{RA.miles(arts[0]['veces'])} escuchas", 13, QFont.Bold,
                  QColor(acento))
        p.setOpacity(1.0)
        y += 54 if not compacto else 26
        tope = max(1, arts[0]["veces"])
        n = 5 if not compacto else 4
        alto_fila = 64 if not compacto else 34
        for i, ar in enumerate(arts[1:n]):
            b = _entra(t, 4 + i)
            p.setOpacity(b)
            yy = y + i * alto_fila
            self._txt(p, QRectF(24, yy, 24, 22), str(i + 2), 15, QFont.Black, BLANCO, 0.75)
            self._txt(p, QRectF(52, yy, ANCHO - 52 - 24 - 80, 22), ar["nombre"], 14.5, QFont.Bold)
            self._txt(p, QRectF(ANCHO - 24 - 80, yy, 80, 22), RA.miles(ar["veces"]), 12, QFont.Bold, BLANCO, 0.7,
                      Qt.AlignRight | Qt.AlignVCenter)
            if not compacto:
                pista = QRectF(52, yy + 26, ANCHO - 52 - 24, 4)
                p.setPen(Qt.NoPen)
                p.setBrush(QColor(255, 255, 255, 26))
                p.drawRoundedRect(pista, 2, 2)
                p.setBrush(QColor(acento))
                p.drawRoundedRect(QRectF(pista.left(), pista.top(), pista.width() * (ar["veces"] / tope) * b, 4), 2, 2)
        p.setOpacity(1.0)

    def _c_descubiertos(self, p, t, alto, compacto):
        d = self.res.get("descubiertos") or {}
        acento = COLORES["descubiertos"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Descubrimientos", acento, _entra(t, 0))
        y += 22
        total = d.get("total", 0)
        if d.get("primer_anio"):
            titulo, sub = "Tu primer año en Caudal", "Todo fue nuevo. Estos fueron los que más sonaron."
        else:
            titulo = f"{total} {_plural(total, 'artista nuevo', 'artistas nuevos')}"
            sub = _plural(total, "llegó a tu vida este año.", "llegaron a tu vida este año.")
        y += self._titulo(p, y, titulo, 28 if not compacto else 20, _entra(t, 1)) + 2
        p.setOpacity(_entra(t, 1))
        self._txt(p, QRectF(24, y, ANCHO - 48, 22), sub, 14 if not compacto else 12, QFont.DemiBold, BLANCO, 0.75)
        p.setOpacity(1.0)
        y += 40 if not compacto else 26
        lista = (d.get("artistas") or [])[: (6 if not compacto else 4)]
        for i, ar in enumerate(lista):
            a = _entra(t, 2 + i)
            p.setOpacity(a)
            yy = y + i * (58 if not compacto else 38) + 8 * (1 - a)
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(acento))
            p.drawEllipse(QPointF(30, yy + 11), 3.5, 3.5)
            self._txt(p, QRectF(44, yy, ANCHO - 44 - 24 - 90, 22), ar["nombre"], 16 if not compacto else 14,
                      QFont.Bold)
            self._txt(p, QRectF(ANCHO - 24 - 90, yy, 90, 22), f"{RA.miles(ar['minutos'])} min", 12, QFont.Bold,
                      BLANCO, 0.7, Qt.AlignRight | Qt.AlignVCenter)
        p.setOpacity(1.0)
        if not compacto and not d.get("primer_anio"):
            c = _entra(t, 9)
            p.setOpacity(c)
            self._txt(p, QRectF(24, alto - 44 - 52, ANCHO - 48, 44),
                      "Artistas que no sonaron en tu Caudal el año anterior.", 12, QFont.DemiBold, BLANCO,
                      0.6, Qt.AlignLeft | Qt.AlignTop, envolver=True)
            p.setOpacity(1.0)

    def _c_estaciones(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["estaciones"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tus estaciones", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "La canción de cada estación", 24 if not compacto else 19, _entra(t, 1)) + 14
        ests = r.get("estaciones") or []
        if compacto:
            ancho = (ANCHO - 48 - 10) / 2
            altoc = (alto - 44 - 8 - y - 10) / 2
            for i, e in enumerate(ests[:4]):
                a = _entra(t, 2 + i)
                p.setOpacity(a)
                x = 24 + (i % 2) * (ancho + 10)
                yy = y + (i // 2) * (altoc + 10)
                p.setPen(QPen(QColor(255, 255, 255, 28), 1))
                p.setBrush(QColor(255, 255, 255, 14))
                p.drawRoundedRect(QRectF(x, yy, ancho, altoc), 12, 12)
                self._txt(p, QRectF(x + 12, yy + 8, ancho - 24, 16), e["nombre"].upper(), 9.5, QFont.Bold,
                          QColor(ESTACION_COLOR.get(e["clave"], acento)), espacio=1.2)
                self._txt(p, QRectF(x + 12, yy + 26, ancho - 24, 20), e["cancion"]["titulo"], 13, QFont.Black)
                self._txt(p, QRectF(x + 12, yy + 46, ancho - 24, 16), e["cancion"]["artista"], 11, QFont.Normal,
                          BLANCO, 0.7)
            p.setOpacity(1.0)
            return
        alto_fila = 84
        for i, e in enumerate(ests[:4]):
            a = _entra(t, 2 + i)
            p.setOpacity(a)
            yy = y + i * (alto_fila + 10)
            dx = 20 * (1 - a)
            color = QColor(ESTACION_COLOR.get(e["clave"], acento))
            caja = QRectF(24 + dx, yy, ANCHO - 48, alto_fila)
            p.setPen(QPen(QColor(255, 255, 255, 26), 1))
            p.setBrush(QColor(255, 255, 255, 14))
            p.drawRoundedRect(caja, 14, 14)
            p.setPen(Qt.NoPen)
            p.setBrush(color)
            p.drawRoundedRect(QRectF(caja.left(), caja.top() + 14, 3, alto_fila - 28), 1.5, 1.5)
            lado = alto_fila - 24
            self._portada(p, e["cancion"]["miniatura"], QRectF(caja.left() + 14, yy + 12, lado, lado), 8)
            x = caja.left() + 14 + lado + 12
            meses = e["meses"]
            rango = f"{RA.MESES_CORTOS[meses[0] - 1]} – {RA.MESES_CORTOS[meses[-1] - 1]}"
            self._txt(p, QRectF(x, yy + 10, 200, 16), f"{e['nombre'].upper()}  ·  {rango}", 9.5, QFont.Bold, color,
                      espacio=1.1)
            self._txt(p, QRectF(x, yy + 28, caja.right() - x - 12, 22), e["cancion"]["titulo"], 15, QFont.Black)
            self._txt(p, QRectF(x, yy + 50, caja.right() - x - 12, 18), e["cancion"]["artista"], 12, QFont.Normal,
                      BLANCO, 0.7)
        p.setOpacity(1.0)
        if len(ests) and r.get("hemisferio"):
            c = _entra(t, 8)
            p.setOpacity(c * 0.55)
            texto = ("Estaciones del hemisferio sur" if r["hemisferio"] == "sur"
                     else "Estaciones del hemisferio norte")
            self._txt(p, QRectF(24, alto - 44 - 22, ANCHO - 48, 16), texto, 10.5, QFont.DemiBold)
            p.setOpacity(1.0)

    def _c_animos(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["animos"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tu ánimo", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Cómo cambió tu ánimo", 24 if not compacto else 20, _entra(t, 1)) + 12
        meses = r.get("animos_mes") or []
        totales = [sum(m.values()) for m in meses] or [0]
        maximo = max(totales) or 1
        x = 24
        for k in ("triste", "fiesta", "romantica"):
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(ANIMO_COLOR[k]))
            p.drawEllipse(QPointF(x + 4, y + 9), 4, 4)
            f = fuente(11, QFont.DemiBold)
            self._txt(p, QRectF(x + 12, y, 100, 18), ANIMO_NOMBRE[k], 11, QFont.DemiBold, BLANCO, 0.8)
            x += 12 + QFontMetricsF(f).horizontalAdvance(ANIMO_NOMBRE[k]) + 18
        y += 30
        area = QRectF(24, y, ANCHO - 48, (alto - 44 - 34) - y - (60 if not compacto else 10))
        paso = area.width() / 12
        for i, m in enumerate(meses[:12]):
            b = _entra(t, 2 + i * 0.3, largo=0.5)
            total = sum(m.values())
            ancho_b = paso * 0.46
            hx = area.left() + i * paso + (paso - ancho_b) / 2
            base = area.bottom()
            if total == 0:
                p.setPen(Qt.NoPen)
                p.setBrush(QColor(255, 255, 255, 22))
                p.drawRoundedRect(QRectF(hx, base - 3, ancho_b, 3), 1.5, 1.5)
            else:
                alto_barra = (area.height() - 4) * (total / maximo) * b
                yy = base
                for k in ("triste", "fiesta", "romantica"):
                    h = alto_barra * (m[k] / total)
                    if h <= 0:
                        continue
                    col = QColor(ANIMO_COLOR[k])
                    col.setAlpha(190)
                    p.setPen(Qt.NoPen)
                    p.setBrush(col)
                    # un hilo de aire entre los tramos, para que no parezca un bloque
                    p.drawRoundedRect(QRectF(hx, yy - h + 1.2, ancho_b, max(0.0, h - 2.4)),
                                      min(ancho_b / 2, 4), min(ancho_b / 2, 4))
                    yy -= h
            self._txt(p, QRectF(area.left() + i * paso, area.bottom() + 4, paso, 16), RA.MESES_CORTOS[i][0].upper(),
                      10, QFont.Bold, BLANCO, 0.55, Qt.AlignCenter)
        an = r.get("animo")
        if an and not compacto:
            c = _entra(t, 7)
            p.setOpacity(c)
            self._txt(p, QRectF(24, alto - 44 - 52, ANCHO - 48, 40), f"{an['frase']}: {an['porcentaje']} % de las "
                      "canciones que lo dicen en el título.", 12.5, QFont.DemiBold, BLANCO, 0.8,
                      Qt.AlignLeft | Qt.AlignTop, envolver=True)
            p.setOpacity(1.0)

    def _c_racha(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["racha"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tu racha", acento, _entra(t, 0))
        y += 24 if compacto else 70
        a = _entra(t, 1, largo=0.8)
        n = int(round((r.get("racha") or 0) * a))
        px = 132 if not compacto else 72
        p.setOpacity(_entra(t, 1))
        self._txt(p, QRectF(20, y, ANCHO - 40, px * 1.1), str(n), px, QFont.Black, QColor(acento))
        y += px * 1.1
        self._txt(p, QRectF(24, y, ANCHO - 48, 26),
                  _plural(r.get("racha") or 0, "día seguido con música", "días seguidos con música"),
                  19 if not compacto else 15, QFont.Bold)
        p.setOpacity(1.0)
        y += 44 if not compacto else 30
        d = r.get("dia_top")
        if d:
            b = _entra(t, 3)
            p.setOpacity(b)
            alto_caja = 96 if not compacto else 64
            caja = QRectF(24, y + 8 * (1 - b), ANCHO - 48, alto_caja)
            p.setPen(QPen(QColor(255, 255, 255, 30), 1))
            p.setBrush(QColor(255, 255, 255, 16))
            p.drawRoundedRect(caja, 16, 16)
            self._txt(p, QRectF(caja.left() + 16, caja.top() + 10, caja.width() - 32, 16), "TU DÍA MÁS MUSICAL", 9.5,
                      QFont.Bold, QColor(acento), espacio=1.2)
            self._txt(p, QRectF(caja.left() + 16, caja.top() + 28, caja.width() - 32, 30),
                      f"{d['dia_semana'].capitalize()} {d['texto']}", 20 if not compacto else 16, QFont.Black)
            if not compacto:
                self._txt(p, QRectF(caja.left() + 16, caja.top() + 60, caja.width() - 32, 20),
                          f"{d['escuchas']} {_plural(d['escuchas'], 'canción', 'canciones')} ese día", 12.5,
                          QFont.DemiBold, BLANCO, 0.75)
            p.setOpacity(1.0)
            y += alto_caja + 16
        if not compacto:
            c = _entra(t, 5)
            p.setOpacity(c)
            self._txt(p, QRectF(24, y, ANCHO - 48, 40),
                      f"Hubo música en {r.get('dias_con_musica', 0)} días de {r.get('anio')}.", 13.5, QFont.DemiBold,
                      BLANCO, 0.8, Qt.AlignLeft | Qt.AlignTop, envolver=True)
            p.setOpacity(1.0)

    def _c_tipo(self, p, t, alto, compacto):
        tipo = self.res.get("tipo") or {}
        a0, b0 = COLORES["tipo"]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tu tipo de oyente", a0, _entra(t, 0))
        if not compacto:
            # el bloque (eres + nombre + descripción + señales) va centrado en lo que queda de tarjeta
            px_n = 44
            f_n = QFontMetricsF(fuente(px_n, QFont.Black))
            lineas_n = 1 if f_n.horizontalAdvance(tipo.get("nombre", "")) <= ANCHO - 48 else 2
            h_desc = self._alto_texto(tipo.get("descripcion", ""), 15, QFont.DemiBold, ANCHO - 72)
            bloque = 30 + px_n * 1.05 * lineas_n + 14 + h_desc + 26 + 34 * len((tipo.get("senales") or [])[:3])
            y = max(y + 40, 76 + ((alto - 44) - 76 - bloque) / 2 - 20)
        else:
            y += 30
        a = _entra(t, 1)
        p.setOpacity(a)
        self._txt(p, QRectF(24, y, ANCHO - 48, 24), "Eres", 18 if not compacto else 15, QFont.Bold, BLANCO, 0.8,
                  Qt.AlignCenter)
        p.setOpacity(1.0)
        y += 30
        b = _entra(t, 2, largo=0.6)
        px = 44 if not compacto else 32
        nombre = tipo.get("nombre", "")
        f = fuente(px, QFont.Black)
        m = QFontMetricsF(f)
        lineas = [nombre] if m.horizontalAdvance(nombre) <= ANCHO - 48 else nombre.split(" ", 1)
        for k, linea in enumerate(lineas):
            w = m.horizontalAdvance(linea)
            ruta = QPainterPath()
            ruta.addText(QPointF(ANCHO / 2 - w / 2, y + m.ascent() + k * px * 1.05 + 10 * (1 - b)), f, linea)
            g = QLinearGradient(ANCHO / 2 - w / 2, 0, ANCHO / 2 + w / 2, 0)
            if self.donador:
                g = self._oro(ANCHO / 2 - w / 2, 0, ANCHO / 2 + w / 2, 0)
            else:
                g.setColorAt(0, QColor(a0))
                g.setColorAt(1, QColor(b0))
            p.setOpacity(b)
            p.fillPath(ruta, QBrush(g))
            p.setOpacity(1.0)
        y += px * 1.05 * len(lineas) + 14
        c = _entra(t, 4)
        p.setOpacity(c)
        h = self._alto_texto(tipo.get("descripcion", ""), 15 if not compacto else 12.5, QFont.DemiBold, ANCHO - 72)
        self._txt(p, QRectF(36, y, ANCHO - 72, h + 4), tipo.get("descripcion", ""), 15 if not compacto else 12.5,
                  QFont.DemiBold, BLANCO, 0.85, Qt.AlignHCenter | Qt.AlignTop, envolver=True)
        p.setOpacity(1.0)
        y += h + (26 if not compacto else 12)
        for i, s in enumerate((tipo.get("senales") or [])[: (3 if not compacto else 2)]):
            d = _entra(t, 6 + i)
            p.setOpacity(d)
            self._pastilla(p, ANCHO / 2, y + i * 34, s, 12 if not compacto else 11, BLANCO, 30, centrar=True,
                           alto=26 if not compacto else 22)
        p.setOpacity(1.0)

    def _c_comunidad(self, p, t, alto, compacto):
        com = self.comunidad or {}
        acento = COLORES["comunidad"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "El año de Caudal", acento, _entra(t, 0))
        y += 22
        y += self._titulo(p, y, "Lo que más sonó entre todos", 24 if not compacto else 19, _entra(t, 1)) + 12
        puestos = com.get("puestos") or []
        if puestos:
            a = _entra(t, 2)
            p.setOpacity(a)
            alto_caja = 74 if not compacto else 56
            caja = QRectF(24, y, ANCHO - 48, alto_caja)
            g = QLinearGradient(caja.topLeft(), caja.bottomRight())
            g.setColorAt(0, QColor(34, 211, 238, 60))
            g.setColorAt(1, QColor(43, 213, 118, 40))
            p.setPen(Qt.NoPen)
            p.setBrush(g)
            p.drawRoundedRect(caja, 14, 14)
            pu = puestos[0]
            self._txt(p, QRectF(caja.left() + 14, caja.top() + 6, 90, alto_caja - 12), f"{pu['top']} %",
                      30 if not compacto else 24, QFont.Black, QColor(acento))
            self._txt(p, QRectF(caja.left() + 104, caja.top() + 6, caja.width() - 118, alto_caja - 12),
                      f"Estás en el {pu['top']} % que más escuchó a {pu['artista']}", 12.5 if not compacto else 11.5,
                      QFont.Bold, BLANCO, 0.95, Qt.AlignLeft | Qt.AlignVCenter, envolver=True)
            p.setOpacity(1.0)
            y += alto_caja + 16
        self._txt(p, QRectF(24, y, ANCHO - 48, 16), "ARTISTAS", 9.5, QFont.Bold, BLANCO, 0.55 * _entra(t, 3),
                  espacio=1.4)
        y += 20
        n = 5 if not compacto else 3
        if puestos and not compacto:
            n = 4
        for i, ar in enumerate((com.get("artistas") or [])[:n]):
            b = _entra(t, 3 + i * 0.6)
            p.setOpacity(b)
            yy = y + i * (28 if not compacto else 22)
            self._txt(p, QRectF(24, yy, 22, 22), str(i + 1), 13, QFont.Black, QColor(acento))
            self._txt(p, QRectF(48, yy, ANCHO - 48 - 24 - 100, 22), ar["nombre"], 14 if not compacto else 12.5,
                      QFont.Bold)
            self._txt(p, QRectF(ANCHO - 24 - 100, yy, 100, 22), f"{RA.miles(ar['oyentes'])} oyentes", 11, QFont.DemiBold,
                      BLANCO, 0.6, Qt.AlignRight | Qt.AlignVCenter)
        p.setOpacity(1.0)
        y += n * (28 if not compacto else 22) + 10
        canciones = (com.get("canciones") or [])[: (3 if not compacto else 0)]
        if canciones and y + 20 + len(canciones) * 40 < alto - 50:
            self._txt(p, QRectF(24, y, ANCHO - 48, 16), "CANCIONES", 9.5, QFont.Bold, BLANCO, 0.55 * _entra(t, 6),
                      espacio=1.4)
            y += 20
            for i, c in enumerate(canciones):
                b = _entra(t, 6 + i * 0.6)
                p.setOpacity(b)
                yy = y + i * 40
                self._txt(p, QRectF(24, yy, ANCHO - 48, 20), c["titulo"], 14, QFont.Bold)
                self._txt(p, QRectF(24, yy + 19, ANCHO - 48, 16), c["artista"], 11.5, QFont.Normal, BLANCO, 0.65)
            p.setOpacity(1.0)

    def _c_mezcla(self, p, t, alto, compacto):
        r = self.res
        acento = COLORES["mezcla"][0]
        y = 54 if not compacto else 46
        self._kicker(p, y, "Tu año mezclado", acento, _entra(t, 0))
        y += 22
        n = len(RA.pistas_para_mezcla(r))
        y += self._titulo(p, y, f"Tus {n} canciones del año, en una sola mezcla", 24 if not compacto else 19,
                          _entra(t, 1)) + 16
        pistas = RA.pistas_para_mezcla(r)[:9]
        cols = 3
        hueco = 8
        lado = ((ANCHO - 48 - hueco * (cols - 1)) / cols) if not compacto else 62
        for i, pi in enumerate(pistas if not compacto else pistas[:4]):
            a = _entra(t, 2 + i * 0.4)
            p.setOpacity(a)
            if compacto:
                rect = QRectF(24 + i * (lado + hueco), y + 6 * (1 - a), lado, lado)
            else:
                rect = QRectF(24 + (i % cols) * (lado + hueco), y + (i // cols) * (lado + hueco) + 6 * (1 - a), lado,
                              lado)
            self._portada(p, str(pi.get("miniatura") or ""), rect, 10)
        p.setOpacity(1.0)
        filas = 1 if compacto else math.ceil(len(pistas) / cols)
        y += filas * (lado + hueco) + 10
        c = _entra(t, 6)
        p.setOpacity(c)
        self._txt(p, QRectF(24, y, ANCHO - 48, 44),
                  "El DJ de Caudal las ordena por ritmo y las une sin cortes, como una sesión hecha para ti.",
                  13 if not compacto else 11.5, QFont.DemiBold, BLANCO, 0.8, Qt.AlignLeft | Qt.AlignTop, envolver=True)
        p.setOpacity(1.0)

    def _c_cierre(self, p, t, alto, compacto):
        r = self.res
        y = 52 if not compacto else 44
        a = _entra(t, 0)
        px = 64 if not compacto else 44
        self._anio_degradado(p, QRectF(0, y + 6 * (1 - a), ANCHO, px), px, a)
        y += px + (30 if not compacto else 14)
        if not r.get("hay_datos"):
            self._txt(p, QRectF(24, y + 40, ANCHO - 48, 80), "Todavía hay pocas escuchas este año.", 16, QFont.Bold,
                      BLANCO, 0.8, Qt.AlignCenter | Qt.AlignTop, envolver=True)
            return
        c = r.get("cancion_top") or {}
        ar = r.get("artista_top") or {}
        tipo = r.get("tipo") or {}
        mt = r.get("mes_top") or {}
        celdas = [("Minutos", RA.miles(r.get("minutos", 0)), "de música"),
                  ("Tu tipo", tipo.get("nombre", ""), "de oyente"),
                  ("Tu canción", c.get("titulo", "—"), c.get("artista", "")),
                  ("Tu artista", ar.get("nombre", "—"), f"{RA.miles(ar.get('veces', 0))} escuchas"),
                  ("Tu racha", f"{r.get('racha', 0)} días", "seguidos"),
                  ("Tu mes", (mt.get("nombre") or "—").capitalize(), f"{RA.miles(mt.get('minutos', 0))} min")]
        if compacto:
            celdas = celdas[:4]
        ancho = (ANCHO - 48 - 10) / 2
        alto_celda = 112 if not compacto else 80
        for i, (rot, valor, sub) in enumerate(celdas):
            b = _entra(t, 1 + i * 0.7)
            p.setOpacity(b)
            x = 24 + (i % 2) * (ancho + 10)
            yy = y + (i // 2) * (alto_celda + 10) + 8 * (1 - b)
            caja = QRectF(x, yy, ancho, alto_celda)
            p.setPen(QPen(QColor(255, 255, 255, 30), 1))
            p.setBrush(QColor(255, 255, 255, 16))
            p.drawRoundedRect(caja, 14, 14)
            color = COLORES["cierre"][i % 2]
            self._txt(p, QRectF(x + 12, yy + 8, ancho - 24, 16), rot.upper(), 9, QFont.Bold, QColor(color),
                      espacio=1.2)
            px_v = 18 if not compacto else 14
            if compacto:
                self._txt(p, QRectF(x + 12, yy + 30, ancho - 24, 22), valor, px_v + 2, QFont.Black)
                self._txt(p, QRectF(x + 12, yy + 54, ancho - 24, 16), sub, 10.5, QFont.Normal, BLANCO, 0.65)
            else:
                h = min(self._alto_texto(valor, px_v, QFont.Black, ancho - 24), px_v * 2.6)
                self._txt(p, QRectF(x + 12, yy + 26, ancho - 24, h), valor, px_v, QFont.Black, envolver=True,
                          alin=Qt.AlignLeft | Qt.AlignTop)
                self._txt(p, QRectF(x + 12, yy + 28 + h, ancho - 24, 16), sub, 11, QFont.Normal, BLANCO, 0.65)
        p.setOpacity(1.0)
        if not compacto:
            d = _entra(t, 6)
            p.setOpacity(d)
            filas = math.ceil(len(celdas) / 2)
            yy = y + filas * (alto_celda + 10) + 12
            self._txt(p, QRectF(24, yy, ANCHO - 48, 40), "Gracias por escuchar con Caudal.", 14, QFont.Bold, BLANCO,
                      0.8, Qt.AlignHCenter | Qt.AlignTop, envolver=True)
            p.setOpacity(1.0)


# ---------------------------------------------------------------- exportar

def crear_tarjeta(pintor, cap, formato="historia", t=1.0, reloj=1.2):
    """El capítulo como QImage: 1080×1920 («historia») o 1080×1080 («cuadrada»)."""
    alto = ALTO_HISTORIA if formato == "historia" else ALTO_CUADRADA
    img = QImage(ANCHO * ESCALA_EXPORTAR, alto * ESCALA_EXPORTAR, QImage.Format_RGB32)
    img.fill(BASE)
    p = QPainter(img)
    p.scale(ESCALA_EXPORTAR, ESCALA_EXPORTAR)
    antes = pintor.exportando
    pintor.exportando = True
    try:
        pintor.pintar(p, cap, alto, t, reloj)
    finally:
        pintor.exportando = antes
        p.end()
    return img


class VideoCancelado(Exception):
    pass


def _ffmpeg_exe():
    from ..config import ruta_ffmpeg
    carpeta = ruta_ffmpeg()
    if not carpeta:
        raise RuntimeError("Falta ffmpeg: comprueba que exista la carpeta bin junto a Caudal.")
    exe = os.path.join(carpeta, "ffmpeg.exe")
    return exe if os.path.exists(exe) else os.path.join(carpeta, "ffmpeg")


def plan_video(capitulos, segundos=2.6, fps=30, entrada=0.9, fundido=0.3):
    """El guion del video (puro): [(capítulo, cuadros de entrada, cuadros quietos, cuadros de fundido)]."""
    plan = []
    total = max(1, int(round(segundos * fps)))
    n_entrada = min(total, max(1, int(round(entrada * fps))))
    n_fundido = min(n_entrada, max(0, int(round(fundido * fps))))
    for i, c in enumerate(capitulos):
        plan.append((c, n_entrada, total - n_entrada, n_fundido if i else 0))
    return plan


def exportar_video(pintor, capitulos, ruta, segundos=2.6, fps=30, avance=None, cancelado=None):
    """Video vertical 1080×1920 (H.264, sin audio) con los capítulos: cada uno entra animado y se queda quieto
    un momento; entre uno y otro, un fundido corto. Los cuadros se dibujan aquí (sin ventana) y se le pasan a
    ffmpeg por la tubería. Bloquea: llamarlo en segundo plano. Devuelve la ruta."""
    if not capitulos:
        raise ValueError("No hay capítulos para el video.")
    w, h = ANCHO * ESCALA_EXPORTAR, ALTO_HISTORIA * ESCALA_EXPORTAR
    plan = plan_video(capitulos, segundos, fps)
    total = sum(a + b for _c, a, b, _f in plan)
    orden = [_ffmpeg_exe(), "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", f"{w}x{h}",
             "-r", str(fps), "-i", "-", "-c:v", "libx264", "-preset", "veryfast", "-crf", "20",
             "-pix_fmt", "yuv420p", "-profile:v", "high", "-movflags", "+faststart", "-an", ruta]
    proc = subprocess.Popen(orden, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    hechos = 0
    previa = None
    antes = pintor.exportando
    pintor.exportando = True

    def cuadro(cap, t, reloj, encima=None, opacidad=0.0):
        img = QImage(w, h, QImage.Format_RGB32)
        img.fill(BASE)
        p = QPainter(img)
        p.scale(ESCALA_EXPORTAR, ESCALA_EXPORTAR)
        pintor.pintar(p, cap, ALTO_HISTORIA, t, reloj)
        if encima is not None and opacidad > 0:
            p.resetTransform()
            p.setOpacity(opacidad)
            p.drawImage(0, 0, encima)
        p.end()
        return img

    def escribir(img, veces=1):
        nonlocal hechos
        datos = bytes(img.constBits())[: w * h * 4]
        for _ in range(veces):
            if cancelado and cancelado():
                raise VideoCancelado()
            proc.stdin.write(datos)
            hechos += 1
            if avance and hechos % 6 == 0:
                avance(min(1.0, hechos / total))

    try:
        reloj = 0.0
        for cap, n_entrada, n_quieto, n_fundido in plan:
            ultima = None
            for k in range(n_entrada):
                t = (k + 1) / n_entrada
                encima, op = None, 0.0
                if previa is not None and k < n_fundido:
                    encima, op = previa, 1.0 - (k + 1) / (n_fundido + 1)
                ultima = cuadro(cap, t, reloj, encima, op)
                escribir(ultima)
                reloj += 1.0 / fps
            if n_quieto:
                escribir(ultima, n_quieto)
                reloj += n_quieto / fps
            previa = ultima
        proc.stdin.close()
        error = proc.stderr.read().decode("utf-8", "replace")
        if proc.wait() != 0 or not os.path.exists(ruta):
            raise RuntimeError("No se pudo crear el video." + (f" {error.strip().splitlines()[-1][:160]}" if error.strip() else ""))
        if avance:
            avance(1.0)
        return ruta
    except BaseException:
        try:
            proc.kill()
        except OSError:
            pass
        try:
            proc.wait(5)
        except Exception:  # noqa: BLE001
            pass
        try:
            if os.path.exists(ruta):
                os.remove(ruta)
        except OSError:
            pass
        raise
    finally:
        pintor.exportando = antes
