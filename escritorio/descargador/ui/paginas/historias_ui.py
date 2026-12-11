# -*- coding: utf-8 -*-
"""Historias musicales de 24 horas en el escritorio (ver descargador/historias.py).

Igual que app/lib/ui/paginas/historias_ui.dart:
- el aro de color alrededor de la foto cuando hay historias sin ver (gris si ya se vieron), en la fila
  de notas y en el perfil, con el «+» para crear la mía;
- el visor: barra de progreso por historia, clic a la derecha = siguiente y a la izquierda = anterior,
  mantener pulsado = pausa, arrastrar hacia abajo (o Esc) = cerrar, flechas del teclado; la letra del
  tramo animada sobre la carátula y sus colores; responder con un emoji o un mensaje (llega por el
  chat); en las mías, «Visto por» y borrar;
- el creador: buscar la canción, elegir el tramo con la onda (con las marcas de la letra), vista previa
  en vivo, escuchar el fragmento, texto, emoji y colores.

El fragmento suena con el reproductor de la app: al abrir el visor se pausa lo que sonaba y al cerrar
vuelve tal cual (si sonaba, sigue sonando en su segundo).
"""

import math
import time

from PySide6.QtCore import QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import (QColor, QConicalGradient, QFont, QFontMetrics, QLinearGradient, QPainter, QPainterPath, QPen,
                           QRadialGradient)
from PySide6.QtWidgets import (QDialog, QFrame, QGridLayout, QHBoxLayout, QLabel, QLineEdit, QPushButton,
                               QScrollArea, QSizePolicy, QVBoxLayout, QWidget)

from ... import chat as CH
from ... import historias as H
from ... import perfil_social as PS
from ... import social as S
from ...hilos import en_segundo_plano
from .. import iconos, imagenes
from ..estilos import C
from . import perfil_comun as PC
from . import perfil_social_ui as PSU
from .perfil_social_ui import _FilaCancion, _Vivo, _dialogo_base, elegir_cancion, qc, quieto, secundario, \
    titulo_dialogo

COLORES_ARO = ["#FFC857", "#FF7A45", "#FF4FA3", "#7C5CFF", "#FFC857"]
GRIS_VISTO = "#5B6475"


# ============================================================ colores
def colores_de(estilo, paleta=None):
    """(arriba, abajo, acento) del fondo de una historia. «portada» usa la paleta de la carátula
    (dominante, segundo, brillo) oscurecida para que la letra se lea."""
    if estilo in H.COLORES_ESTILO:
        return H.COLORES_ESTILO[estilo]
    if estilo in H.COLORES_EXCLUSIVOS:
        return H.COLORES_EXCLUSIVOS[estilo]
    dom, seg, brillo = paleta or ("#2A3550", "#1A1F2C", C["acento"])
    return PC.mezclar(dom, "#000000", 0.5), PC.mezclar(seg, "#000000", 0.7), brillo


def _fuente(px, peso=QFont.Normal):
    f = QFont()
    f.setPixelSize(max(6, int(round(px))))
    f.setWeight(peso)
    return f


def hace_corto(t, ahora=None):
    """«ahora», «12 min», «3 h» (para la cabecera del visor)."""
    if t is None:
        return ""
    seg = ((ahora or PS._ahora()) - t).total_seconds()
    m = int(seg // 60)
    if m < 1:
        return "ahora"
    return f"{m} min" if m < 60 else f"{m // 60} h"


# ============================================================ el aro y el «+»
def pintar_aro_historias(p, centro, radio, sin_ver, giro=0.0, grosor=3.0):
    """De colores (y con brillo) si hay alguna sin ver; fino y gris si ya se vieron todas."""
    p.save()
    p.setRenderHint(QPainter.Antialiasing, True)
    p.setBrush(Qt.NoBrush)
    if not sin_ver:
        p.setPen(QPen(qc(GRIS_VISTO, 0.9), max(1.5, grosor * 0.6)))
        p.drawEllipse(centro, radio, radio)
        p.restore()
        return
    n = len(COLORES_ARO) - 1
    for extra, alfa in ((6, 0.12), (3, 0.22)):
        g = QConicalGradient(centro, giro)
        for i, c in enumerate(COLORES_ARO):
            g.setColorAt(i / n, qc(c, alfa))
        p.setPen(QPen(g, grosor + extra))
        p.drawEllipse(centro, radio, radio)
    g = QConicalGradient(centro, giro)
    for i, c in enumerate(COLORES_ARO):
        g.setColorAt(i / n, QColor(c))
    p.setPen(QPen(g, grosor))
    p.drawEllipse(centro, radio, radio)
    p.restore()


class AroHistorias(_Vivo):
    """El aro alrededor de una foto de `lado` px. Se coloca encima con `centrar_en(foto)`. Sin
    historias no se ve. Con `clicable`, un clic emite `pulsado` (en el perfil la foto no recibe clics)."""

    pulsado = Signal()

    def __init__(self, lado, hay=False, sin_ver=False, grosor=3.0, separacion=3, clicable=False, animar=True,
                 padre=None):
        super().__init__(padre, animar)
        self.lado, self.grosor, self.separacion = lado, grosor, separacion
        self.margen = int(math.ceil(grosor + separacion + 3))
        self.clicable = clicable
        self.setFixedSize(lado + 2 * self.margen, lado + 2 * self.margen)
        self.poner(hay, sin_ver)

    def poner(self, hay, sin_ver):
        self.hay, self.sin_ver = bool(hay), bool(sin_ver)
        self.setVisible(self.hay)
        self.setAttribute(Qt.WA_TransparentForMouseEvents, not (self.clicable and self.hay))
        self.setCursor(Qt.PointingHandCursor if self.clicable and self.hay else Qt.ArrowCursor)
        self.setToolTip("Ver sus historias" if self.clicable and self.hay else "")
        self.sincronizar()
        self.update()

    def se_mueve(self):
        return self.hay and self.sin_ver

    def centrar_en(self, w):
        self.move(w.x() + (w.width() - self.width()) // 2, w.y() + (w.height() - self.height()) // 2)

    def mousePressEvent(self, e):
        if self.clicable and self.hay and e.button() == Qt.LeftButton:
            self.pulsado.emit()
            return
        super().mousePressEvent(e)

    def paintEvent(self, _e):
        if not self.hay:
            return
        p = QPainter(self)
        c = QPointF(self.width() / 2, self.height() / 2)
        pintar_aro_historias(p, c, self.lado / 2 + self.separacion + self.grosor / 2, self.sin_ver,
                             (self.t() * 40) % 360, self.grosor)
        p.end()


class BotonNuevaHistoria(QPushButton):
    """El «+» redondo de colores para crear una historia."""

    def __init__(self, lado=24, padre=None):
        super().__init__(padre)
        self.setFixedSize(lado, lado)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setToolTip("Crear una historia musical")
        self.setAccessibleName("Crear una historia musical")
        self.setStyleSheet("QPushButton{background:transparent;border:none;}")

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        r = QRectF(1.5, 1.5, self.width() - 3, self.height() - 3)
        g = QLinearGradient(r.topLeft(), r.bottomRight())
        g.setColorAt(0, QColor("#FF4FA3"))
        g.setColorAt(1, QColor("#FF7A45"))
        p.setPen(QPen(QColor(C["panel"]), 2.2))
        p.setBrush(g)
        p.drawEllipse(r)
        p.setPen(QPen(QColor("#FFFFFF"), max(1.6, self.width() * 0.09), Qt.SolidLine, Qt.RoundCap))
        c, m = r.center(), r.width() * 0.24
        p.drawLine(QPointF(c.x() - m, c.y()), QPointF(c.x() + m, c.y()))
        p.drawLine(QPointF(c.x(), c.y() - m), QPointF(c.x(), c.y() + m))
        p.end()


# ============================================================ el lienzo (una historia dibujada)
class LienzoHistoria(QWidget):
    """Dibuja una historia a los `ms` de su fragmento: el fondo de su estilo, la carátula que late, la
    canción, la letra del tramo (la línea que toca, grande y con brillo) y la pegatina del texto. Abajo
    y arriba deja sitio para los controles del visor (que van como hijos encima)."""

    def __init__(self, historia=None, animar=True, con_paleta=True, padre=None, ctx=None):
        super().__init__(padre)
        self.h = None
        self.ms = 0
        self.ctx = ctx                # con él, la traducción del verso (ajuste «Traducir la letra»)
        self.traduccion = []
        self.animar = animar
        self.con_paleta = con_paleta
        self.paleta = None
        self.pm = None
        self._clave_pm = None
        self.setMinimumSize(160, 280)
        self.setAttribute(Qt.WA_OpaquePaintEvent, True)
        self.poner(historia)

    def poner(self, h):
        self.h = h
        self.ms = 0
        self._pedir_traduccion(h)
        self.pm = None
        self._clave_pm = None
        self.paleta = None
        if h is not None and h["estilo"] == "portada" and self.con_paleta:
            from ... import paleta_caratula
            url = h["cancion"]["miniatura"]
            yo = self

            def llego(pal, u=url):
                try:
                    if yo.h is not None and yo.h["cancion"]["miniatura"] == u:
                        yo.paleta = pal
                        yo.update()
                except RuntimeError:
                    pass
            hecha = paleta_caratula.paleta_en_cache(url)
            if hecha is not None:
                self.paleta = hecha
            else:
                paleta_caratula.paleta_de_url(url, llego)
        self.update()

    def poner_ms(self, ms):
        self.ms = int(ms)
        self.update()

    def _pedir_traduccion(self, h):
        """La traducción de la letra del tramo, como en la letra del reproductor (queda guardada en el disco)."""
        self.traduccion = []
        letra = (h or {}).get("letra") or []
        if self.ctx is None or not letra:
            return
        from ... import traductor
        from ..letra_idiomas import capas, destino
        if not capas(self.ctx.ajustes)[2]:
            return
        textos = [str(x[1] or "") for x in letra]
        yo = self

        def llego(t, hh=h):
            try:
                if yo.h is hh and isinstance(t, list) and len(t) == len(textos):
                    yo.traduccion = t
                    yo.update()
            except RuntimeError:
                pass
        en_segundo_plano(traductor.traducir, "historia|" + traductor.huella(textos), textos,
                         destino(self.ctx.ajustes), ok=llego, dueno=self)

    def colores(self):
        return colores_de((self.h or {}).get("estilo", "portada"), self.paleta)

    def _portada(self, lado, radio):
        url = (self.h or {}).get("cancion", {}).get("miniatura") or ""
        clave = (url, lado)
        if clave != self._clave_pm:
            self._clave_pm = clave
            yo = self

            def listo(pm, c=clave):
                try:
                    if yo._clave_pm == c:
                        yo.pm = pm
                        yo.update()
                except RuntimeError:
                    pass
            self.pm = imagenes.pedir(url, lado, lado, "cuadrada", radio, listo) if url else None
        return self.pm

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.setRenderHint(QPainter.TextAntialiasing)
        w, h = self.width(), self.height()
        k = max(0.45, min(w / 390, h / 760))
        arriba, abajo, acento = self.colores()
        g = QLinearGradient(0, 0, w * 0.3, h)
        g.setColorAt(0, QColor(arriba))
        g.setColorAt(1, QColor(abajo))
        p.fillRect(self.rect(), g)
        t = self.ms / 1000.0 if self.animar else 0.0
        brillo = QRadialGradient(QPointF(w * (0.5 + 0.18 * math.sin(t * 0.7)), h * 0.3), max(w, h) * 0.6)
        brillo.setColorAt(0, qc(acento, 0.28))
        brillo.setColorAt(1, qc(acento, 0.0))
        p.fillRect(self.rect(), brillo)
        if self.h is None:
            p.end()
            return
        # la carátula, latiendo suave
        lado = int(min(w * 0.6, h * 0.34))
        latido = 1.0 + (0.018 * math.sin(t * 4.2) if self.animar else 0.0)
        x0, y0 = (w - lado) / 2, 92 * k
        estilo = self.h.get("estilo", "portada")
        # los exclusivos de donadores: sus colores y el adorno de su pariente sencillo
        estilo = H.RESPALDO_EXCLUSIVO.get(estilo, estilo)
        redonda = estilo in ("vinilo", "ondas")
        if estilo in H.ESTILOS_DISENO:
            # una versión sencilla del diseño de la app (el disco, el marco de neón, las ondas…)
            self._adorno(p, estilo, w, h, k, t, acento, QRectF(x0, y0, lado, lado))
        p.save()
        p.translate(x0 + lado / 2, y0 + lado / 2)
        p.scale(latido, latido)
        if estilo == "vinilo":
            p.rotate((t * 192.0) % 360.0 if self.animar else 0.0)
            p.scale(0.6, 0.6)
        r = QRectF(-lado / 2, -lado / 2, lado, lado)
        if redonda:
            camino = QPainterPath()
            camino.addEllipse(r)
            p.setClipPath(camino)
        for i, alfa in enumerate((0.10, 0.16, 0.22)):
            if redonda:
                break
            d = (3 - i) * 7 * k
            p.setPen(Qt.NoPen)
            p.setBrush(qc(acento, alfa))
            p.drawRoundedRect(r.adjusted(-d, -d, d, d), 22 * k + d, 22 * k + d)
        pm = self._portada(lado, int(22 * k))
        if pm is not None and not pm.isNull():
            p.drawPixmap(r.toRect(), pm)
        else:
            p.setBrush(QColor(C["superficie2"]))
            p.drawRoundedRect(r, 22 * k, 22 * k)
            p.setPen(qc("#FFFFFF", 0.55))
            p.setFont(_fuente(lado * 0.36, QFont.Bold))
            p.drawText(r, Qt.AlignCenter, "♪")
        p.restore()
        # la canción
        y = y0 + lado + 14 * k
        c = self.h["cancion"]
        p.setPen(QColor("#FFFFFF"))
        f = _fuente(19 * k, QFont.Black)
        p.setFont(f)
        fm = QFontMetrics(f)
        p.drawText(QRectF(18 * k, y, w - 36 * k, fm.height()), Qt.AlignHCenter,
                   fm.elidedText(c["titulo"], Qt.ElideRight, int(w - 36 * k)))
        y += fm.height()
        if c["artista"]:
            f2 = _fuente(13.5 * k, QFont.DemiBold)
            p.setFont(f2)
            p.setPen(qc("#FFFFFF", 0.72))
            fm2 = QFontMetrics(f2)
            p.drawText(QRectF(18 * k, y, w - 36 * k, fm2.height()), Qt.AlignHCenter,
                       fm2.elidedText(c["artista"], Qt.ElideRight, int(w - 36 * k)))
            y += fm2.height()
        # la letra (o unas barras que bailan si no tiene)
        zona = QRectF(24 * k, y + 16 * k, w - 48 * k, max(40.0, h - 130 * k - (y + 16 * k)))
        self._letra(p, zona, k, acento, t)
        # la pegatina del texto, sobre la esquina de la carátula
        if self.h["texto"] or self.h["emoji"]:
            self._pegatina(p, QPointF(18 * k, y0 - 14 * k), w - 78 * k, k, t)
        p.end()

    def _adorno(self, p, estilo, w, h, k, t, acento, car):
        """Lo que distingue a cada diseño nuevo, dibujado detrás de la carátula. Sencillo a propósito:
        la versión completa está en la app (historias_disenos.dart)."""
        p.save()
        c = car.center()
        mover = self.animar
        if estilo == "vinilo":
            rr = car.width() * 0.62
            p.setPen(Qt.NoPen)
            p.setBrush(QColor("#0B0B0D"))
            p.drawEllipse(c, rr, rr)
            p.setBrush(Qt.NoBrush)
            for i in range(14):
                p.setPen(QPen(qc("#FFFFFF", 0.05 if i % 2 else 0.09), 1))
                rad = rr * (0.4 + 0.042 * i)
                p.drawEllipse(c, rad, rad)
            p.setPen(QPen(qc("#FFFFFF", 0.22), 3 * k))
            p.drawArc(QRectF(c.x() - rr * 0.85, c.y() - rr * 0.85, rr * 1.7, rr * 1.7), 120 * 16, 40 * 16)
        elif estilo == "neon":
            marco = QRectF(16 * k, 70 * k, w - 32 * k, h - 190 * k)
            pulso = 0.8 + 0.2 * math.sin(t * 2.4) if mover else 1.0
            for ancho, alfa in ((12, 0.12), (7, 0.25), (3, 0.6)):
                p.setPen(QPen(qc(acento, alfa * pulso), ancho * k))
                p.drawRoundedRect(marco, 28 * k, 28 * k)
            p.setPen(QPen(qc("#FFFFFF", 0.85 * pulso), 1.4 * k))
            p.drawRoundedRect(marco, 28 * k, 28 * k)
        elif estilo == "cristal":
            vidrio = car.adjusted(-16 * k, -16 * k, 16 * k, 72 * k)
            p.setPen(QPen(qc("#FFFFFF", 0.38), 1.2 * k))
            p.setBrush(qc("#FFFFFF", 0.12))
            p.drawRoundedRect(vidrio, 28 * k, 28 * k)
        elif estilo == "polaroid":
            marco = car.adjusted(-12 * k, -12 * k, 12 * k, 12 * k)
            p.setPen(Qt.NoPen)
            p.setBrush(qc("#000000", 0.35))
            p.drawRect(marco.translated(4 * k, 8 * k))
            p.setBrush(QColor("#FBFAF6"))
            p.drawRect(marco)
        elif estilo == "ecualizador":
            n = 24
            base = h - 128 * k
            paso = (w - 40 * k) / n
            for i in range(n):
                v = 0.3 + 0.7 * abs(math.sin(t * 3.1 + i * 0.55) * math.cos(t * 1.7 + i * 0.3)) if mover else 0.4
                alto = v * 70 * k
                p.setPen(Qt.NoPen)
                p.setBrush(qc(acento, 0.35))
                p.drawRoundedRect(QRectF(20 * k + i * paso + paso * 0.2, base - alto, paso * 0.6, alto), 2 * k, 2 * k)
        elif estilo == "cassette":
            giro = (t * 160.0) % 360.0 if mover else 0.0
            for cx in (car.left() - 30 * k, car.right() + 30 * k):
                cx = max(26 * k, min(w - 26 * k, cx))
                o = QPointF(cx, c.y())
                p.setPen(Qt.NoPen)
                p.setBrush(QColor("#3B2A20"))
                p.drawEllipse(o, 24 * k, 24 * k)
                p.setBrush(QColor("#F1F1F3"))
                p.drawEllipse(o, 11 * k, 11 * k)
                p.save()
                p.translate(o)
                p.rotate(giro)
                p.setBrush(QColor("#1B1A20"))
                for d in range(6):
                    p.rotate(60)
                    p.drawRect(QRectF(3 * k, -1.5 * k, 6 * k, 3 * k))
                p.restore()
        elif estilo == "minimal":
            avance = min(1.0, max(0.0, self.ms / 15000.0))
            p.fillRect(QRectF(32 * k, 78 * k, w - 64 * k, 1.5 * k), qc("#FFFFFF", 0.15))
            p.fillRect(QRectF(32 * k, 78 * k, (w - 64 * k) * avance, 1.5 * k), qc(acento, 0.9))
        elif estilo == "holograma":
            g = QLinearGradient(0, 0, w, h)
            fase = (t * 0.08) % 1.0 if mover else 0.0
            for i, col in enumerate(("#FF9AE6", "#9AD8FF", "#B9FFCF", "#FFF59A", "#C7A6FF")):
                g.setColorAt((i / 4.0 + fase) % 1.0, qc(col, 0.22))
            p.fillRect(QRectF(0, 0, w, h), g)
        elif estilo == "revista":
            f = QFont("Georgia")
            f.setPixelSize(max(10, int(54 * k)))
            f.setWeight(QFont.Black)
            p.setFont(f)
            p.setPen(QColor("#FFFFFF"))
            p.drawText(QRectF(18 * k, 40 * k, w - 36 * k, 60 * k), int(Qt.AlignHCenter | Qt.AlignVCenter), "CAUDAL")
            p.fillRect(QRectF(18 * k, 100 * k, w - 36 * k, 1.2 * k), qc("#FFFFFF", 0.8))
        elif estilo == "ondas":
            alcance = max(w, h) * 0.7
            p.setBrush(Qt.NoBrush)
            for i in range(6):
                fase = ((t * 0.3 if mover else 0.15) + i / 6.0) % 1.0
                rad = car.width() / 2 + fase * (alcance - car.width() / 2)
                vida = (1 - fase) ** 1.6
                p.setPen(QPen(qc(acento, 0.6 * vida), (0.8 + 3.2 * vida) * k))
                p.drawEllipse(c, rad, rad)
        p.restore()

    def _letra(self, p, zona, k, acento, t):
        letra = self.h["letra"]
        if not letra:
            n = 9
            ancho = min(zona.width(), 220 * k)
            x = zona.center().x() - ancho / 2
            paso = ancho / n
            for i in range(n):
                v = 0.35 + 0.65 * abs(math.sin(t * 3.1 + i * 0.9)) if self.animar else 0.5
                alto = max(6.0, v * 64 * k)
                p.setPen(Qt.NoPen)
                p.setBrush(qc(acento, 0.85))
                p.drawRoundedRect(QRectF(x + i * paso + paso * 0.2, zona.center().y() - alto / 2, paso * 0.6, alto),
                                  3 * k, 3 * k)
            return
        i = H.linea_activa(letra, self.ms)
        grande = _fuente(25 * k, QFont.Black)
        chica = _fuente(14.5 * k, QFont.DemiBold)
        fm = QFontMetrics(grande)
        fmc = QFontMetrics(chica)
        bloques = []
        if i - 1 >= 0:
            bloques.append((letra[i - 1][1], chica, fmc, 0.5))
        if i >= 0:
            desde = self.ms - letra[i][0]
            entrar = min(1.0, max(0.0, desde / 350.0)) if self.animar else 1.0
            bloques.append((letra[i][1], grande, fm, -entrar))      # negativo = la activa
            if i < len(self.traduccion) and self.traduccion[i]:
                bloques.append((self.traduccion[i], chica, fmc, 0.82 * entrar))   # su traducción, debajo
        if i + 1 < len(letra):
            bloques.append((letra[i + 1][1], chica, fmc, 0.62))
        flags = int(Qt.AlignHCenter | Qt.TextWordWrap)
        altos = [fmx.boundingRect(QRectF(0, 0, zona.width(), 2000).toRect(), flags, tx).height() + 8 * k
                 for tx, _f, fmx, _a in bloques]
        total = sum(altos)
        y = zona.center().y() - total / 2
        if total > zona.height():
            y = zona.top()
        p.save()
        p.setClipRect(zona.adjusted(-10, -10, 10, 10))
        for (tx, fu, _fmx, alfa), alto in zip(bloques, altos):
            r = QRectF(zona.left(), y, zona.width(), alto)
            p.setFont(fu)
            if alfa < 0:
                entrar = -alfa
                for d, a in ((3.0, 0.16), (1.6, 0.26)):
                    p.setPen(qc(acento, a * entrar))
                    for dx, dy in ((-d, 0), (d, 0), (0, -d), (0, d)):
                        p.drawText(r.translated(dx * k, dy * k + (1 - entrar) * 10 * k), flags, tx)
                p.setPen(qc("#FFFFFF", 0.35 + 0.65 * entrar))
                p.drawText(r.translated(0, (1 - entrar) * 10 * k), flags, tx)
            else:
                p.setPen(qc("#FFFFFF", alfa))
                p.drawText(r, flags, tx)
            y += alto
        p.restore()

    def _pegatina(self, p, donde, ancho_max, k, t):
        texto = self.h["texto"]
        emoji = self.h["emoji"] or ""
        f = _fuente(15 * k, QFont.Bold)
        fe = _fuente(19 * k)
        fm, fme = QFontMetrics(f), QFontMetrics(fe)
        pad = 12 * k
        ancho_emoji = fme.horizontalAdvance(emoji) + (6 * k if texto else 0) if emoji else 0
        libre = max(40.0, ancho_max - 2 * pad - ancho_emoji)
        tx = fm.elidedText(texto, Qt.ElideRight, int(libre)) if texto else ""
        ancho = 2 * pad + ancho_emoji + (fm.horizontalAdvance(tx) if tx else 0)
        alto = max(fm.height(), fme.height()) + 14 * k
        p.save()
        p.translate(donde.x(), donde.y() + alto / 2)
        p.rotate(-4.0 + (0.7 * math.sin(t * 1.6) if self.animar else 0.0))
        r = QRectF(0, -alto / 2, ancho, alto)
        p.setPen(Qt.NoPen)
        p.setBrush(qc("#000000", 0.25))
        p.drawRoundedRect(r.translated(0, 4 * k), alto / 2, alto / 2)
        p.setBrush(QColor("#FFFFFF"))
        p.drawRoundedRect(r, alto / 2, alto / 2)
        x = pad
        if emoji:
            p.setFont(fe)
            p.setPen(QColor("#111111"))
            p.drawText(QRectF(x, -alto / 2, ancho_emoji, alto), Qt.AlignVCenter | Qt.AlignLeft, emoji)
            x += ancho_emoji
        if tx:
            p.setFont(f)
            p.setPen(QColor("#15161A"))
            p.drawText(QRectF(x, -alto / 2, ancho - x, alto), Qt.AlignVCenter | Qt.AlignLeft, tx)
        p.restore()


class BarrasProgreso(QWidget):
    """Una barrita por historia de la persona: las pasadas llenas, la actual a medias."""

    def __init__(self, padre=None):
        super().__init__(padre)
        self.total, self.actual, self.fraccion = 1, 0, 0.0
        self.setFixedHeight(4)
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)

    def poner(self, total, actual, fraccion):
        self.total, self.actual, self.fraccion = max(1, total), actual, max(0.0, min(1.0, fraccion))
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        hueco = 4
        ancho = (self.width() - hueco * (self.total - 1)) / self.total
        for i in range(self.total):
            r = QRectF(i * (ancho + hueco), 0, ancho, self.height())
            p.setPen(Qt.NoPen)
            p.setBrush(qc("#FFFFFF", 0.3))
            p.drawRoundedRect(r, 2, 2)
            lleno = 1.0 if i < self.actual else (self.fraccion if i == self.actual else 0.0)
            if lleno > 0:
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(QRectF(r.x(), 0, r.width() * lleno, r.height()), 2, 2)
        p.end()


# ============================================================ el visor
_BOTON_CLARO = ("QPushButton{background:rgba(0,0,0,0.28);color:white;border:none;border-radius:16px;"
                "padding:6px 12px;font-weight:800;}QPushButton:hover{background:rgba(0,0,0,0.45);}")


class VisorHistorias(QDialog):
    """Las historias a pantalla de teléfono. `grupos`: las de cada persona (de `H.grupo_limpio`).
    Al cerrar, `grupos_final` trae lo visto marcado (para el aro) y `cambio` avisa si se borró alguna."""

    cambio = Signal()
    HOLD_MS = 260

    def __init__(self, ctx, grupos, api, grupo=0, puede_responder=None, con_sonido=True, con_paleta=True,
                 padre=None):
        super().__init__(padre)
        self.ctx, self.api = ctx, api
        self.setWindowTitle("Historias · Caudal")
        self.setObjectName("visor_historias")
        self.sec = H.Secuencia(grupos, grupo)
        self.puede_responder = puede_responder or (lambda _g: False)
        self.sonido = H.SonadorHistorias(getattr(ctx, "reproductor", None)) if con_sonido else None
        self.ms = 0
        self.pausado = False
        self._motivos = set()
        self._espera = 0
        self._sono = False
        self._ultimo = time.monotonic()
        self._pulsado = None
        self.borradas = 0
        self.aviso_texto = None
        alto = 760
        try:
            pantalla = (padre.screen() if padre is not None else None) or self.screen()
            alto = min(760, pantalla.availableGeometry().height() - 70)
        except Exception:  # noqa: BLE001
            pass
        alto = max(560, alto)
        self.setFixedSize(int(alto * 9 / 16.3), alto)
        self.lienzo = LienzoHistoria(animar=not quieto(ctx), con_paleta=con_paleta, padre=self, ctx=ctx)
        fuera = QVBoxLayout(self)
        fuera.setContentsMargins(0, 0, 0, 0)
        fuera.addWidget(self.lienzo)
        v = QVBoxLayout(self.lienzo)
        v.setContentsMargins(12, 10, 12, 12)
        v.setSpacing(8)
        self.barras = BarrasProgreso()
        v.addWidget(self.barras)
        cab = QHBoxLayout()
        cab.setSpacing(8)
        self.cab_foto = QWidget()
        self.cab_foto.setFixedSize(34, 34)
        self.cab_foto.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        cab.addWidget(self.cab_foto)
        col = QVBoxLayout()
        col.setSpacing(0)
        self.et_nombre = QLabel()
        self.et_nombre.setStyleSheet("color:white;font-weight:900;font-size:14px;background:transparent;")
        self.et_cancion = QLabel()
        self.et_cancion.setStyleSheet("color:rgba(255,255,255,0.75);font-size:11.5px;font-weight:600;"
                                      "background:transparent;")
        for w in (self.et_nombre, self.et_cancion):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
            w.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
            col.addWidget(w)
        cab.addLayout(col, 1)
        self.bt_pausa = PC.boton_redondo("pausa", "Pausar (espacio)", self.alternar_pausa, 32, "#FFFFFF",
                                         "rgba(0,0,0,0.25)")
        cab.addWidget(self.bt_pausa)
        self.bt_borrar = PC.boton_redondo("papelera", "Borrar esta historia", self.borrar, 32, "#FFFFFF",
                                          "rgba(0,0,0,0.25)")
        cab.addWidget(self.bt_borrar)
        cab.addWidget(PC.boton_redondo("cerrar", "Cerrar (Esc)", self.reject, 32, "#FFFFFF", "rgba(0,0,0,0.25)"))
        v.addLayout(cab)
        v.addStretch(1)
        # con quién (amigos etiquetados), solo lectura, encima del pie
        self.et_etiquetas = QLabel()
        self.et_etiquetas.setWordWrap(True)
        self.et_etiquetas.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.et_etiquetas.setStyleSheet("background:rgba(0,0,0,0.45);color:white;font-weight:800;font-size:12.5px;"
                                        "border-radius:12px;padding:5px 10px;")
        self.et_etiquetas.hide()
        self.et_aviso = QLabel()
        self.et_aviso.setWordWrap(True)
        self.et_aviso.setAlignment(Qt.AlignCenter)
        self.et_aviso.setStyleSheet("background:rgba(0,0,0,0.72);color:white;font-weight:700;border-radius:14px;"
                                    "padding:10px 14px;")
        self.et_aviso.hide()
        v.addWidget(self.et_aviso, 0, Qt.AlignHCenter)
        v.addWidget(self.et_etiquetas, 0, Qt.AlignLeft)
        # abajo: responder (amigos) o «Visto por» (las mías)
        self.pie_responder = QWidget()
        self.pie_responder.setStyleSheet("background:transparent;")
        pr = QVBoxLayout(self.pie_responder)
        pr.setContentsMargins(0, 0, 0, 0)
        pr.setSpacing(8)
        # (ya no hay fila de emojis: me gusta con el corazón y responder con un mensaje)
        self.likes = {}
        fila = QHBoxLayout()
        fila.setSpacing(8)
        self.campo = QLineEdit()
        self.campo.setMaxLength(H.MAX_RESPUESTA)
        self.campo.setFocusPolicy(Qt.ClickFocus)
        self.campo.setStyleSheet("QLineEdit{background:rgba(0,0,0,0.3);color:white;border:1px solid "
                                 "rgba(255,255,255,0.45);border-radius:20px;padding:9px 14px;font-size:13.5px;}")
        self.campo.returnPressed.connect(lambda: self.responder(self.campo.text()))
        self.campo.focusInEvent = self._foco_entra
        self.campo.focusOutEvent = self._foco_sale
        fila.addWidget(self.campo, 1)
        self.bt_me_gusta = PSU.BotonMeGusta(False, self.dar_me_gusta, "#FFFFFF")
        self.bt_me_gusta.hide()
        fila.addWidget(self.bt_me_gusta)
        self.bt_enviar = QPushButton("Enviar")
        self.bt_enviar.setCursor(Qt.PointingHandCursor)
        self.bt_enviar.setToolTip("Enviar")
        self.bt_enviar.setStyleSheet(_BOTON_CLARO)
        self.bt_enviar.clicked.connect(lambda _=False: self.responder(self.campo.text()))
        fila.addWidget(self.bt_enviar)
        pr.addLayout(fila)
        v.addWidget(self.pie_responder)
        # quien no puede responder (perfil público que no es su amigo) solo ve el corazón
        self.pie_like = QWidget()
        self.pie_like.setStyleSheet("background:transparent;")
        pl = QHBoxLayout(self.pie_like)
        pl.setContentsMargins(0, 0, 0, 0)
        pl.addStretch(1)
        self.bt_me_gusta_solo = PSU.BotonMeGusta(False, self.dar_me_gusta, "#FFFFFF")
        pl.addWidget(self.bt_me_gusta_solo)
        self.pie_like.hide()
        v.addWidget(self.pie_like)
        self.pie_mio = QWidget()
        self.pie_mio.setStyleSheet("background:transparent;")
        pm = QHBoxLayout(self.pie_mio)
        pm.setContentsMargins(0, 0, 0, 0)
        self.bt_vistas = QPushButton()
        self.bt_vistas.setCursor(Qt.PointingHandCursor)
        self.bt_vistas.setStyleSheet(_BOTON_CLARO)
        self.bt_vistas.clicked.connect(lambda _=False: self.ver_vistas())
        pm.addWidget(self.bt_vistas)
        self.bt_likes = QPushButton()
        self.bt_likes.setCursor(Qt.PointingHandCursor)
        self.bt_likes.setStyleSheet(_BOTON_CLARO)
        self.bt_likes.setIcon(iconos.icono("corazon_lleno", 16, PSU.COLOR_ME_GUSTA))
        self.bt_likes.clicked.connect(lambda _=False: self.ver_likes())
        self.bt_likes.hide()
        pm.addWidget(self.bt_likes)
        pm.addStretch(1)
        self.et_quedan = QLabel()
        self.et_quedan.setStyleSheet("color:rgba(255,255,255,0.75);font-weight:700;font-size:12px;"
                                     "background:transparent;")
        pm.addWidget(self.et_quedan)
        v.addWidget(self.pie_mio)
        self._reloj_aviso = QTimer(self)
        self._reloj_aviso.setSingleShot(True)
        self._reloj_aviso.timeout.connect(self._quitar_aviso)
        self._hold = QTimer(self)
        self._hold.setSingleShot(True)
        self._hold.timeout.connect(lambda: self.pausar(True, "mantener"))
        self.reloj = QTimer(self)
        self.reloj.setInterval(40)
        self.reloj.timeout.connect(self._tic)
        self.lienzo.mousePressEvent = self._presion
        self.lienzo.mouseReleaseEvent = self._suelta
        self.setFocusPolicy(Qt.StrongFocus)
        if self.sonido is not None:
            self.sonido.abrir()
        if not self.sec.vacia:
            self.mostrar()
            self.reloj.start()

    # ---- lo que se ve
    @property
    def actual(self):
        return None if self.sec.vacia else self.sec.actual

    @property
    def grupos_final(self):
        return self.sec.grupos

    def mostrar(self):
        g, h = self.sec.actual_grupo, self.sec.actual
        self.ms = 0
        self._espera = 0
        self._sono = False
        self._ultimo = time.monotonic()
        self.lienzo.poner(h)
        mio = g["es_mio"] or h["es_mia"]
        pe = g["persona"]
        for x in self.cab_foto.findChildren(QWidget):
            x.deleteLater()
        av = PC.Avatar(34, PS.visible(pe), None, pe.get("foto_url"), padre=self.cab_foto)
        av.show()
        cuando = "" if h.get("destacada") else hace_corto(h["creado"])
        titulo = g.get("titulo") or ("Tu historia" if mio else PS.visible(pe))   # una destacada: su nombre
        self.et_nombre.setText(titulo + (f"   <span style='font-weight:600;"
                                                                              f"color:rgba(255,255,255,0.7)'>"
                                                                              f"{cuando}</span>" if cuando else ""))
        c = h["cancion"]
        self.et_cancion.setText(c["titulo"] + (f" · {c['artista']}" if c["artista"] else ""))
        frase = PS.frase_etiquetas(h.get("etiquetas"))
        self.et_etiquetas.setText(frase)
        self.et_etiquetas.setVisible(bool(frase))
        self.bt_borrar.setVisible(mio)
        responder = not mio and bool(self.puede_responder(g))
        self.pie_responder.setVisible(responder)
        self.campo.setPlaceholderText(f"Responder a {PS.visible(pe)}…")
        self.pie_mio.setVisible(mio)
        if mio:
            n = h.get("vistas")
            self.bt_vistas.setText("Visto por " + str(n or 0))
            self.et_quedan.setText(PS.texto_horas(H.horas_restantes(h)))
        self._pintar_like()
        self._cargar_likes(h["id"])
        self._barras()
        if not mio and not h["vista"]:
            self.sec.marcar_vista()
            if self.api is not None:
                en_segundo_plano(self.api.ver, h["id"], ok=lambda _r: None, error=lambda _e: None)
        if self.sonido is not None:
            self._sono = self.sonido.sonar(h)
            if self._sono and self.pausado:
                self.sonido.pausar()

    def _barras(self):
        if self.sec.vacia:
            return
        largo = self.sec.actual["largo"] * 1000
        self.barras.poner(len(self.sec.actual_grupo["historias"]), self.sec.indice, self.ms / max(1, largo))

    def _tic(self):
        ahora = time.monotonic()
        dt = int((ahora - self._ultimo) * 1000)
        self._ultimo = ahora
        if self.pausado or self.sec.vacia:
            return
        # espera a que suene de verdad (cargar el audio tarda); sin sonido o si tarda mucho, avanza igual
        if self._sono and self.sonido is not None and not self.sonido.sonando() and self._espera < 5000:
            self._espera += dt
            return
        self.avanzar(dt)

    def avanzar(self, dt):
        """Mueve el reloj de la historia `dt` ms (las pruebas lo llaman directo)."""
        if self.sec.vacia:
            return
        self.ms += dt
        largo = self.sec.actual["largo"] * 1000
        if self.ms >= largo:
            self.siguiente()
            return
        self.lienzo.poner_ms(self.ms)
        self._barras()

    # ---- moverse
    def siguiente(self):
        if self.sec.siguiente():
            self.mostrar()
        else:
            self.accept()

    def anterior(self):
        if self.sec.anterior():
            self.mostrar()
        else:
            self.ms = 0
            self.mostrar()

    def siguiente_persona(self):
        if self.sec.siguiente_persona():
            self.mostrar()
        else:
            self.accept()

    def anterior_persona(self):
        if self.sec.anterior_persona():
            self.mostrar()

    def pausar(self, si, motivo="boton"):
        if si:
            self._motivos.add(motivo)
        else:
            self._motivos.discard(motivo)
        nuevo = bool(self._motivos)
        if nuevo == self.pausado:
            return
        self.pausado = nuevo
        self._ultimo = time.monotonic()
        self.bt_pausa.setIcon(iconos.icono("reproducir" if nuevo else "pausa", 17, "#FFFFFF"))
        self.bt_pausa.setToolTip("Seguir (espacio)" if nuevo else "Pausar (espacio)")
        if self.sonido is not None:
            if nuevo:
                self.sonido.pausar()
            else:
                self.sonido.reanudar()

    def alternar_pausa(self):
        self.pausar("boton" not in self._motivos, "boton")

    # ---- el ratón: clic = pasar, mantener = pausa, arrastrar abajo = cerrar, a un lado = otra persona
    def _presion(self, e):
        if e.button() != Qt.LeftButton:
            return
        self._pulsado = (e.position(), time.monotonic())
        self._hold.start(self.HOLD_MS)

    def _suelta(self, e):
        if self._pulsado is None or e.button() != Qt.LeftButton:
            return
        inicio, _t = self._pulsado
        self._pulsado = None
        self._hold.stop()
        if "mantener" in self._motivos:
            self.pausar(False, "mantener")
            return
        d = e.position() - inicio
        if d.y() > 110 and abs(d.y()) > abs(d.x()):
            self.reject()
        elif abs(d.x()) > 110:
            self.anterior_persona() if d.x() > 0 else self.siguiente_persona()
        elif inicio.x() < self.lienzo.width() * 0.3:
            self.anterior()
        else:
            self.siguiente()

    def keyPressEvent(self, e):
        k = e.key()
        if self.campo.hasFocus() and k != Qt.Key_Escape:
            return super().keyPressEvent(e)
        if k == Qt.Key_Right:
            self.siguiente()
        elif k == Qt.Key_Left:
            self.anterior()
        elif k == Qt.Key_Down:
            self.siguiente_persona()
        elif k == Qt.Key_Up:
            self.anterior_persona()
        elif k == Qt.Key_Space:
            self.alternar_pausa()
        else:
            super().keyPressEvent(e)

    def _foco_entra(self, e):
        QLineEdit.focusInEvent(self.campo, e)
        self.pausar(True, "escribiendo")

    def _foco_sale(self, e):
        QLineEdit.focusOutEvent(self.campo, e)
        self.pausar(False, "escribiendo")

    # ---- avisos dentro del visor (los de la app quedarían detrás)
    def avisar(self, texto):
        self.aviso_texto = texto
        self.et_aviso.setText(texto)
        self.et_aviso.show()
        self._reloj_aviso.start(2600)

    def _quitar_aviso(self):
        self.aviso_texto = None
        self.et_aviso.hide()

    # ---- me gusta (likes_respuestas.sql). Sin la función en el servidor, el corazón no sale.
    def _cargar_likes(self, hid):
        if self.api is None or hid in self.likes or not hasattr(self.api, "likes"):
            return
        self.likes[hid] = None

        def ok(r, hid=hid):
            if r is not None:
                self.likes[hid] = r
                self._pintar_like()
        en_segundo_plano(self.api.likes, hid, ok=ok, error=lambda _e: None, dueno=self)

    def _pintar_like(self):
        """Pone el corazón (en las de otros) o el contador (en las mías) según lo que se sabe."""
        h = self.actual
        if h is None:
            return
        g = self.sec.actual_grupo
        mio = g["es_mio"] or h["es_mia"]
        estado = self.likes.get(h["id"])
        responder = not mio and bool(self.puede_responder(g))
        hay = estado is not None and not mio
        self.bt_me_gusta.setVisible(hay and responder)
        self.pie_like.setVisible(hay and not responder)
        if hay:
            self.bt_me_gusta.poner(estado["me_gusta"])
            self.bt_me_gusta_solo.poner(estado["me_gusta"])
        total = (estado or {}).get("total") if mio else None
        self.bt_likes.setVisible(total is not None)
        if total is not None:
            self.bt_likes.setText(f"  {total}")
            self.bt_likes.setToolTip(H.resumen_me_gusta(estado))

    def dar_me_gusta(self):
        """El corazón: se pinta al momento; si el servidor no lo acepta, vuelve como estaba (sin avisos)."""
        h = self.actual
        if h is None or self.api is None:
            return
        hid = h["id"]
        antes = self.likes.get(hid)
        if antes is None or getattr(self, "_dando_like", False):
            return
        si = not antes["me_gusta"]
        self._dando_like = True
        self.likes[hid] = dict(antes, me_gusta=si)
        self._pintar_like()

        def ok(r):
            self._dando_like = False
            if r is not None:
                self.likes[hid] = r
            self._pintar_like()

        def fallo(_e):
            self._dando_like = False
            self.likes[hid] = antes
            self._pintar_like()
        en_segundo_plano(self.api.me_gusta, hid, si, ok=ok, error=fallo, dueno=self, urgente=True)

    def ver_likes(self):
        h = self.actual
        if h is None or self.api is None:
            return
        self.pausar(True, "ventana")
        d = DialogoMeGusta(self.ctx, lambda: self.api.likes(h["id"]), self)
        d.exec()
        self.pausar(False, "ventana")

    # ---- responder, vistas, borrar
    def responder(self, texto):
        h = self.actual
        texto = H.limpiar_respuesta(texto)
        if h is None or not texto or self.api is None:
            return
        nombre = PS.visible(self.sec.actual_grupo["persona"])
        self.campo.clear()
        self.campo.clearFocus()
        self.setFocus()

        def ok(_chat):
            self.avisar(f"Enviado. A {nombre} le llega por el chat.")

        def fallo(e):
            self.avisar(S.explicar(e, "responder a la historia"))
        en_segundo_plano(self.api.responder, h["id"], texto, ok=ok, error=fallo, dueno=self, urgente=True)

    def ver_vistas(self):
        h = self.actual
        if h is None or self.api is None:
            return
        self.pausar(True, "ventana")
        d = DialogoVistoPor(self.ctx, lambda: self.api.vistas(h["id"]), self)
        d.exec()
        self.pausar(False, "ventana")

    def borrar(self, confirmado=False):
        h = self.actual
        if h is None or self.api is None:
            return
        self.pausar(True, "ventana")
        if not confirmado and not PC.confirmar(self, "Borrar tu historia", "¿Borrar esta historia? Dejará de "
                                               "verse ahora mismo.", "Borrar"):
            self.pausar(False, "ventana")
            return

        def ok(_r):
            self.borradas += 1
            self.cambio.emit()
            self.pausar(False, "ventana")
            if self.sec.quitar_actual():
                self.mostrar()
                self.avisar("Borraste tu historia.")
            else:
                PC.aviso(self.ctx, "Borraste tu historia.")
                self.accept()

        def fallo(e):
            self.pausar(False, "ventana")
            self.avisar(S.explicar(e, "borrar tu historia"))
        en_segundo_plano(self.api.borrar, h["id"], ok=ok, error=fallo, dueno=self, urgente=True)

    def done(self, r):
        self.reloj.stop()
        self._hold.stop()
        if self.sonido is not None:
            self.sonido.cerrar()
            self.sonido = None
        super().done(r)


class DialogoMeGusta(QDialog):
    """A quién le gustó una historia mía."""

    def __init__(self, ctx, cargar, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Me gusta", 440)
        self.ctx = ctx
        self.likes = None
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(24, 20, 24, 18)
        self.v.setSpacing(8)
        self.v.addWidget(titulo_dialogo("Me gusta"))
        self.et_resumen = secundario("Cargando…")
        self.v.addWidget(self.et_resumen)
        self.lista = QVBoxLayout()
        self.lista.setSpacing(2)
        self.v.addLayout(self.lista)
        self.v.addWidget(PC.boton("Cerrar", "contorno", al_pulsar=self.accept), 0, Qt.AlignRight)
        en_segundo_plano(cargar, ok=self.poner, error=lambda _e: self.poner(None), dueno=self, urgente=True)

    def poner(self, likes):
        self.likes = likes
        if likes is None:
            self.et_resumen.setText("Ahora no se pudo ver. Prueba en un momento.")
            return
        self.et_resumen.setText(H.resumen_me_gusta(likes))
        for pe in likes["personas"][:100]:
            f = QHBoxLayout()
            f.setSpacing(10)
            f.addWidget(PC.Avatar(36, PS.visible(pe), None, pe.get("foto_url"), marco=pe.get("marco")))
            f.addWidget(PC.etiqueta(PS.visible(pe), "font-weight:800;", False), 1)
            corazon = QLabel()
            corazon.setPixmap(iconos.pixmap("corazon_lleno", 16, PSU.COLOR_ME_GUSTA))
            f.addWidget(corazon)
            self.lista.addLayout(f)


class DialogoVistoPor(QDialog):
    """Quién vio una historia mía: con nombre solo los amigos que no esconden sus visitas."""

    def __init__(self, ctx, cargar, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Visto por", 440)
        self.ctx = ctx
        self.vistas = None
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(24, 20, 24, 18)
        self.v.setSpacing(8)
        self.v.addWidget(titulo_dialogo("Visto por"))
        self.et_resumen = secundario("Cargando…")
        self.v.addWidget(self.et_resumen)
        self.lista = QVBoxLayout()
        self.lista.setSpacing(2)
        self.v.addLayout(self.lista)
        self.et_sin_nombre = secundario("", 12)
        self.et_sin_nombre.hide()
        self.v.addWidget(self.et_sin_nombre)
        self.v.addWidget(PC.etiqueta("Solo ves los nombres de tus amigos, y solo de quienes no escondieron sus "
                                     "visitas.", f"color:{C['texto3']};font-size:11.5px;"))
        self.v.addWidget(PC.boton("Cerrar", "contorno", al_pulsar=self.accept), 0, Qt.AlignRight)
        en_segundo_plano(cargar, ok=self.poner, error=lambda e: self.et_resumen.setText(
            S.explicar(e, "ver quién la vio")), dueno=self, urgente=True)

    def poner(self, vistas):
        self.vistas = vistas
        if vistas is None:
            self.et_resumen.setText("Ahora no se puede ver quién la vio. Prueba en un rato.")
            return
        self.et_resumen.setText(H.resumen_vistas(vistas))
        for pe, cuando in vistas["personas"][:60]:
            f = QHBoxLayout()
            f.setSpacing(10)
            f.addWidget(PC.Avatar(36, PS.visible(pe), None, pe.get("foto_url"), marco=pe.get("marco")))
            f.addWidget(PC.etiqueta(PS.visible(pe), "font-weight:800;", False), 1)
            hace = PS.hace_cuanto(cuando)
            if hace:
                f.addWidget(PC.etiqueta(hace, f"color:{C['texto2']};font-size:12px;", False))
            self.lista.addLayout(f)
        nota = H.nota_sin_nombre(vistas)
        self.et_sin_nombre.setText(nota)
        self.et_sin_nombre.setVisible(bool(nota))


def abrir_historias(ctx, grupos, api, grupo=0, puede_responder=None, padre=None, con_sonido=True):
    """Abre el visor. Devuelve (grupos con lo visto marcado, ¿se borró alguna?)."""
    grupos = [g for g in grupos or [] if g and g.get("historias")]
    if not grupos:
        return grupos, False
    d = VisorHistorias(ctx, grupos, api, grupo, puede_responder, con_sonido=con_sonido, padre=padre)
    d.exec()
    return d.grupos_final, d.borradas > 0


# ============================================================ historias destacadas
class _SoloVer:
    """Para el visor de las destacadas: ni se anotan vistas ni llevan me gusta (no son historias de 24 h)."""

    def ver(self, _id):
        return None


class FilaDestacadas(QWidget):
    """Las destacadas de una persona (beneficio de donador) como círculos bajo el encabezado del perfil.
    Se piden en segundo plano; sin ninguna que enseñar no ocupa nada. Se crean y se editan en la app."""

    LADO = 64

    def __init__(self, ctx, usuario, color=None, api=None, datos=None, cargar=True, padre=None):
        super().__init__(padre)
        from ... import historias_destacadas as HD
        self.HD = HD
        self.ctx, self.usuario, self.color = ctx, usuario, color
        self.api = api if api is not None else HD.api_de(ctx)
        self.datos = None
        self.botones = []
        self.caja = QHBoxLayout(self)
        self.caja.setContentsMargins(6, 4, 6, 4)
        self.caja.setSpacing(10)
        self.hide()
        if datos is not None:
            self.poner(datos)
        elif cargar and self.api is not None and usuario:
            en_segundo_plano(self.api.de, usuario, ok=self.poner, error=lambda _e: None, dueno=self)

    def poner(self, d):
        self.datos = d
        while self.caja.count():
            it = self.caja.takeAt(0)
            if it.widget() is not None:
                it.widget().deleteLater()
        self.botones = []
        cols = [c for c in (d or {}).get("colecciones", []) if c["historias"]]
        apagadas = bool(d and d["es_mio"] and not d["activas"])
        for c in cols:
            b = QPushButton()
            b.setObjectName("destacada")
            b.setCursor(Qt.PointingHandCursor)
            b.setFlat(True)
            b.setToolTip(f"Ver la destacada «{c['nombre']}»")
            b.setAccessibleName(f"Destacada {c['nombre']}")
            b.setFixedWidth(self.LADO + 18)
            v = QVBoxLayout(b)
            v.setContentsMargins(0, 0, 0, 0)
            v.setSpacing(4)
            portada = (c["portada"] or {}).get("cancion") or {}
            av = PC.Avatar(self.LADO, c["nombre"], self.color, portada.get("miniatura") or None,
                           anillo="#8A8F99" if apagadas else "#FFCF5A")
            av.setAttribute(Qt.WA_TransparentForMouseEvents, True)
            v.addWidget(av, 0, Qt.AlignHCenter)
            et = QLabel(QFontMetrics(_fuente(11)).elidedText(c["nombre"], Qt.ElideRight, self.LADO + 14))
            et.setAlignment(Qt.AlignHCenter)
            et.setStyleSheet(f"color:{C['texto']};font-size:11px;font-weight:700;background:transparent;")
            et.setAttribute(Qt.WA_TransparentForMouseEvents, True)
            v.addWidget(et)
            b.setFixedHeight(self.LADO + 26)
            b.clicked.connect(lambda _=False, clave=c["id"]: self.abrir(clave))
            self.caja.addWidget(b)
            self.botones.append(b)
        self.caja.addStretch(1)
        if apagadas:
            self.caja.addWidget(PC.etiqueta("Ocultas para los demás: vuelven si donas de nuevo.",
                                            f"color:{C['texto3']};font-size:11px;", False))
        self.setVisible(bool(cols))

    def abrir(self, clave):
        gs = self.HD.grupos(self.datos)
        i = next((n for n, g in enumerate(gs) if g["clave"] == clave), 0)
        if gs:
            abrir_historias(self.ctx, gs, _SoloVer(), i, padre=self.window())


# ============================================================ el creador
class BarraTramo(QWidget):
    """La onda de la canción (de adorno, siempre la misma para cada canción) con la ventana de 15 s que
    se arrastra, y una marca por cada línea de la letra. Flechas del teclado: de 1 en 1 s."""

    def __init__(self, semilla, total, inicio, lineas=(), al_elegir=None, padre=None):
        super().__init__(padre)
        self.barras = CH.forma_de_onda(semilla, 64)
        self.total, self.inicio = max(H.LARGO + 1, int(total)), int(inicio)
        self.lineas = list(lineas or [])
        self.al_elegir = al_elegir
        self.setFixedHeight(56)
        self.setMinimumWidth(200)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Fixed)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.StrongFocus)
        self.setAccessibleName("Tramo de la canción")

    def poner(self, inicio=None, total=None, lineas=None):
        if inicio is not None:
            self.inicio = int(inicio)
        if total is not None:
            self.total = max(H.LARGO + 1, int(total))
        if lineas is not None:
            self.lineas = list(lineas)
        self.setAccessibleDescription(f"Desde {PS.tiempo(self.inicio)} hasta {PS.tiempo(self.inicio + H.LARGO)}")
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        w, h = self.width(), self.height()
        acento = QColor(C["acento"])
        a, b = self.inicio / self.total, min(1.0, (self.inicio + H.LARGO) / self.total)
        n = len(self.barras)
        paso = w / n
        for i, v in enumerate(self.barras):
            medio = (i + 0.5) / n
            alto = max(3.0, v * (h - 16))
            p.setPen(Qt.NoPen)
            p.setBrush(acento if a <= medio <= b else qc(C["texto3"], 0.45))
            p.drawRoundedRect(QRectF(i * paso + paso * 0.2, (h - alto) / 2, max(1.5, paso * 0.6), alto), 2, 2)
        p.setPen(QPen(qc("#FFFFFF", 0.55), 1.2))
        for ms, _t in self.lineas:
            x = ms / 1000 / self.total * w
            p.drawLine(QPointF(x, h - 6), QPointF(x, h - 1))
        ventana = QRectF(a * w, 1, max(10.0, (b - a) * w), h - 9)
        p.setPen(QPen(acento, 2))
        p.setBrush(qc(C["acento"], 0.14))
        p.drawRoundedRect(ventana, 8, 8)
        if self.hasFocus():
            p.setPen(QPen(qc("#FFFFFF", 0.7), 1, Qt.DashLine))
            p.setBrush(Qt.NoBrush)
            p.drawRoundedRect(ventana.adjusted(-3, -3, 3, 3), 10, 10)
        p.end()

    def _elegir(self, x):
        seg = int(max(0.0, min(1.0, x / max(1, self.width()))) * self.total - H.LARGO / 2)
        if self.al_elegir:
            self.al_elegir(seg)

    def mousePressEvent(self, e):
        self.setFocus()
        self._elegir(e.position().x())

    def mouseMoveEvent(self, e):
        if e.buttons() & Qt.LeftButton:
            self._elegir(e.position().x())

    def keyPressEvent(self, e):
        if self.al_elegir and e.key() in (Qt.Key_Left, Qt.Key_Right):
            self.al_elegir(self.inicio + (-1 if e.key() == Qt.Key_Left else 1))
            return
        super().keyPressEvent(e)


def _letra_de_catalogo(cancion):
    """La letra con tiempos de la canción ([(ms, texto)]) o [] (bloquea: en segundo plano)."""
    from ... import catalogo
    d = catalogo.letras(PS.pista_de_cancion(cancion)) or {}
    return [(int(ms), str(t)) for ms, t in (d.get("lineas") or [])] if d.get("sincronizada") else []


class _Ficha(QPushButton):
    def __init__(self, texto, ayuda, tam=18, padre=None):
        super().__init__(texto, padre)
        self.setCheckable(True)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.TabFocus)
        self.setToolTip(ayuda)
        self.setAccessibleName(ayuda)
        self.setFixedSize(40, 40)
        self.setStyleSheet(f"QPushButton{{background:{C['superficie']};border:1px solid {C['borde']};"
                           f"border-radius:12px;font-size:{tam}px;}}"
                           f"QPushButton:checked{{border:2px solid {C['acento']};background:{C['superficie2']};}}"
                           f"QPushButton:hover{{background:{C['superficie2']};}}")


class _MuestraEstilo(QPushButton):
    def __init__(self, estilo, padre=None):
        super().__init__(padre)
        self.estilo = estilo
        self.setCheckable(True)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.TabFocus)
        self.setFixedSize(70, 70)
        self.setToolTip(H.NOMBRES_ESTILO[estilo])
        self.setAccessibleName(H.NOMBRES_ESTILO[estilo])
        self.setStyleSheet("QPushButton{background:transparent;border:none;}")
        self.paleta = None

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        arriba, abajo, acento = colores_de(self.estilo, self.paleta)
        r = QRectF(15, 4, 40, 40)
        g = QLinearGradient(r.topLeft(), r.bottomRight())
        g.setColorAt(0, QColor(arriba))
        g.setColorAt(1, QColor(abajo))
        p.setPen(QPen(QColor(C["acento"] if self.isChecked() else C["borde"]), 2.5 if self.isChecked() else 1))
        p.setBrush(g)
        p.drawEllipse(r)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(acento))
        p.drawEllipse(r.center(), 6, 6)
        p.setPen(QColor(C["texto"] if self.isChecked() else C["texto2"]))
        p.setFont(_fuente(11, QFont.Bold if self.isChecked() else QFont.DemiBold))
        p.drawText(QRectF(0, 48, self.width(), 18), Qt.AlignHCenter, H.NOMBRES_ESTILO[self.estilo])
        p.end()


class DialogoCrearHistoria(QDialog):
    """Crear una historia: canción, tramo de 15 s, texto, emoji y colores, con la vista previa en vivo.
    `historia`: la publicada (o None)."""

    def __init__(self, ctx, api, cancion, duracion=0, cargar_letra=None, con_sonido=True, con_paleta=True,
                 padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Nueva historia", 860)
        self.ctx, self.api = ctx, api
        self.cancion = PS.cancion_limpia(cancion)
        self.duracion = int(duracion or 0)
        self.cargar_letra = cargar_letra or _letra_de_catalogo
        self.con_sonido = con_sonido
        self.lineas = []
        self.letra_lista = False
        self.inicio = 0
        self.emoji = None
        self.estilo = "portada"
        self.historia = None
        self._ocupado = False
        self._sonido = None
        self._ms = 0
        self._ultimo = time.monotonic()
        raiz = QHBoxLayout(self)
        raiz.setContentsMargins(22, 20, 22, 18)
        raiz.setSpacing(22)
        # la vista previa (9:16)
        izq = QVBoxLayout()
        self.vista = LienzoHistoria(animar=not quieto(ctx), con_paleta=con_paleta, ctx=ctx)
        self.vista.setFixedSize(270, 494)
        izq.addWidget(self.vista)
        izq.addWidget(PC.etiqueta("Así la verán tus amigos", f"color:{C['texto3']};font-size:11.5px;", False),
                      0, Qt.AlignHCenter)
        izq.addStretch(1)
        raiz.addLayout(izq)
        # los controles, con desplazamiento por si la ventana es baja
        area = QScrollArea()
        area.setWidgetResizable(True)
        area.setFrameShape(QFrame.NoFrame)
        area.setHorizontalScrollBarPolicy(Qt.ScrollBarAlwaysOff)
        area.setStyleSheet("QScrollArea{background:transparent;border:none;}")
        area.viewport().setAutoFillBackground(False)
        cuerpo = QWidget()
        cuerpo.setObjectName("cuerpo_crear")
        cuerpo.setStyleSheet("QWidget#cuerpo_crear{background:transparent;}")
        v = QVBoxLayout(cuerpo)
        v.setContentsMargins(0, 0, 8, 0)
        v.setSpacing(9)
        v.addWidget(titulo_dialogo("Nueva historia musical"))
        v.addWidget(secundario("Dura 24 horas. La ven tus amigos y, si tu perfil es público, cualquiera con "
                               "Caudal. No se sube ningún video: cada equipo la reproduce en vivo."))
        self.fila = _FilaCancion("Elegir la canción")
        self.fila.clicked.connect(self._cambiar_cancion)
        v.addWidget(self.fila)
        cab = QHBoxLayout()
        cab.addWidget(PC.etiqueta("El fragmento", "font-weight:900;font-size:15px;", False), 1)
        self.et_tramo = PC.etiqueta("", f"font-weight:900;font-size:15px;color:{C['acento']};", False)
        cab.addWidget(self.et_tramo)
        v.addLayout(cab)
        v.addWidget(PC.etiqueta("Arrastra la ventana a la parte que más te guste. Las marcas son las líneas de "
                                "la letra.", f"color:{C['texto2']};font-size:12px;"))
        self.barra = BarraTramo((self.cancion or {}).get("video_id", ""), self._total(), 0,
                                al_elegir=self.poner_inicio)
        v.addWidget(self.barra)
        pasos = QHBoxLayout()
        pasos.setSpacing(6)
        def paso(t, d):
            b = PC.boton(t, "contorno", ayuda=f"Mover el fragmento {abs(d)} s {'antes' if d < 0 else 'después'}",
                         al_pulsar=lambda: self.poner_inicio(self.inicio + d))
            b.setFixedWidth(58)
            pasos.addWidget(b)
        for t, d in (("−5 s", -5), ("−1 s", -1)):
            paso(t, d)
        self.bt_escuchar = PC.boton("Escuchar", "principal", "reproducir", al_pulsar=self.escuchar)
        pasos.addWidget(self.bt_escuchar)
        for t, d in (("+1 s", 1), ("+5 s", 5)):
            paso(t, d)
        pasos.addStretch(1)
        v.addLayout(pasos)
        self.et_letra = PC.etiqueta("Buscando la letra…", f"color:{C['texto2']};font-size:12px;")
        v.addWidget(self.et_letra)
        v.addSpacing(4)
        v.addWidget(PC.etiqueta("Tu texto", "font-weight:900;font-size:15px;", False))
        self.texto = QLineEdit()
        self.texto.setMaxLength(H.MAX_TEXTO)
        self.texto.setPlaceholderText("Escribe algo (si quieres)")
        self.texto.textChanged.connect(self._cambio_texto)
        v.addWidget(self.texto)
        self.cuenta = PC.etiqueta("", f"color:{C['texto3']};font-size:11px;", False)
        self.cuenta.setAlignment(Qt.AlignRight)
        v.addWidget(self.cuenta)
        v.addWidget(PC.etiqueta("Un emoji", "font-weight:900;font-size:15px;", False))
        rejilla = QGridLayout()
        rejilla.setSpacing(6)
        self.fichas = {}
        sin = _Ficha("⊘", "Sin emoji", 16)
        sin.setChecked(True)
        sin.clicked.connect(lambda _=False: self.poner_emoji(None))
        self.fichas[None] = sin
        rejilla.addWidget(sin, 0, 0)
        for i, e in enumerate(H.EMOJIS, start=1):
            f = _Ficha(e, f"Emoji {e}")
            f.clicked.connect(lambda _=False, x=e: self.poner_emoji(x))
            self.fichas[e] = f
            rejilla.addWidget(f, i // 9, i % 9)
        v.addLayout(rejilla)
        v.addWidget(PC.etiqueta("Diseño", "font-weight:900;font-size:15px;", False))
        # 17 diseños: en filas de 9 para que el diálogo no se ensanche
        estilos = QGridLayout()
        estilos.setSpacing(2)
        self.muestras = {}
        for i, e in enumerate(H.ESTILOS):
            m = _MuestraEstilo(e)
            m.setChecked(e == self.estilo)
            m.clicked.connect(lambda _=False, x=e: self.poner_estilo(x))
            self.muestras[e] = m
            estilos.addWidget(m, i // 9, i % 9)
        estilos.setColumnStretch(9, 1)
        v.addLayout(estilos)
        self.error = PC.etiqueta("", f"color:{C['error']};font-weight:600;")
        self.error.hide()
        v.addWidget(self.error)
        v.addStretch(1)
        area.setWidget(cuerpo)
        der = QVBoxLayout()
        der.addWidget(area, 1)
        pie = QHBoxLayout()
        pie.addStretch(1)
        pie.addWidget(PC.boton("Cancelar", "contorno", al_pulsar=self.reject))
        self.bt = PC.boton("Compartir", "principal", "listo", al_pulsar=self.publicar)
        pie.addWidget(self.bt)
        der.addLayout(pie)
        raiz.addLayout(der, 1)
        self.resize(900, 640)
        self.reloj = QTimer(self)
        self.reloj.setInterval(50)
        self.reloj.timeout.connect(self._tic)
        self.reloj.start()
        self.poner_cancion(self.cancion, self.duracion)
        self._cambio_texto()

    # ---- la canción y su letra
    def _total(self):
        if self.duracion > 0:
            return self.duracion
        fin = max([ms // 1000 for ms, _t in self.lineas] or [0])
        return max(240, fin + 20)

    def _cambiar_cancion(self):
        r = elegir_cancion(self.ctx, self, "La canción de tu historia")
        if r is not None:
            self.poner_cancion(*r)

    def poner_cancion(self, c, duracion=0):
        self._callar()
        self.cancion = PS.cancion_limpia(c)
        self.duracion = int(duracion or 0)
        self.lineas, self.letra_lista = [], False
        self.fila.poner(self.cancion)
        self.barra.poner(0, self._total(), [])
        self.barra.barras = CH.forma_de_onda((self.cancion or {}).get("video_id", ""), 64)
        self.inicio = H.inicio_sugerido(self._total(), [])
        self.vista.poner(self._historia_previa())
        self._pintar_tramo()
        if self.cancion is None:
            self.et_letra.setText("Elige una canción para empezar.")
            return
        self.et_letra.setText("Buscando la letra…")
        c = self.cancion

        def ok(lineas, c=c):
            if c is not self.cancion:
                return
            self.poner_letra(lineas)

        def fallo(_e, c=c):
            if c is self.cancion:
                self.poner_letra([])
        en_segundo_plano(self.cargar_letra, c, ok=ok, error=fallo, dueno=self)

    def poner_letra(self, lineas):
        self.lineas = [(int(ms), str(t)) for ms, t in lineas or []]
        self.letra_lista = True
        self.barra.poner(total=self._total(), lineas=self.lineas)
        self.inicio = H.inicio_sugerido(self._total(), self.lineas)
        self._pintar_tramo()

    def letra_tramo(self):
        return H.letra_del_tramo(self.lineas, self.inicio)

    def poner_inicio(self, s):
        tope = max(0, min(H.MAX_INICIO, self._total() - H.LARGO))
        s = max(0, min(int(s), tope))
        if s == self.inicio:
            return
        self.inicio = s
        self._callar()
        self._pintar_tramo()

    def _pintar_tramo(self):
        self.et_tramo.setText(f"{PS.tiempo(self.inicio)} – {PS.tiempo(self.inicio + H.LARGO)}")
        self.barra.poner(self.inicio)
        if self.cancion is not None and self.letra_lista:
            n = len(self.letra_tramo())
            if not self.lineas:
                self.et_letra.setText("Esta canción no tiene letra con tiempos: saldrá la carátula con sus "
                                      "colores y unas barras que bailan.")
            elif n == 0:
                self.et_letra.setText("En este tramo no se canta nada. Mueve la ventana a una marca si quieres "
                                      "que salga la letra.")
            else:
                self.et_letra.setText(f"En tu historia saldrán {n} línea{'s' if n != 1 else ''} de la letra, "
                                      "a su tiempo.")
        self._ms = 0
        self.vista.poner(self._historia_previa())
        self.bt.setEnabled(self.cancion is not None and not self._ocupado)

    def _cambio_texto(self, *_):
        self.cuenta.setText(f"{len(self.texto.text())}/{H.MAX_TEXTO}")
        self._refrescar()

    def poner_emoji(self, e):
        self.emoji = H.emoji_valido(e)
        for k, f in self.fichas.items():
            f.setChecked(k == self.emoji)
        self._refrescar()

    def poner_estilo(self, e):
        self.estilo = H.estilo_valido(e)
        for k, m in self.muestras.items():
            m.setChecked(k == self.estilo)
            m.update()
        self.vista.poner(self._historia_previa())

    def _historia_previa(self):
        if self.cancion is None:
            return None
        return {"id": 1, "cancion": self.cancion, "inicio": self.inicio, "largo": H.LARGO,
                "texto": H.limpiar_texto(self.texto.text()) if hasattr(self, "texto") else "",
                "emoji": self.emoji, "estilo": self.estilo, "letra": self.letra_tramo(), "creado": None,
                "vence": None, "es_mia": True, "vista": True, "vistas": None}

    def _refrescar(self):
        h = self._historia_previa()
        if h is not None and self.vista.h is not None and self.vista.h["estilo"] == h["estilo"]:
            self.vista.h = h          # sin pedir otra vez la carátula ni la paleta
            self.vista.update()
        else:
            self.vista.poner(h)

    def _tic(self):
        ahora = time.monotonic()
        dt = int((ahora - self._ultimo) * 1000)
        self._ultimo = ahora
        if self.vista.h is None:
            return
        self._ms = (self._ms + dt) % (H.LARGO * 1000)
        self.vista.poner_ms(self._ms)

    # ---- escuchar el fragmento
    def escuchar(self):
        if self._sonido is not None:
            self._callar()
            return
        if self.cancion is None or not self.con_sonido:
            return
        s = H.SonadorHistorias(getattr(self.ctx, "reproductor", None))
        s.abrir()
        if not s.sonar(self._historia_previa()):
            s.cerrar()
            self.error.setText("Ahora no se puede escuchar aquí (¿estás enviando la música a otro aparato?).")
            self.error.show()
            return
        self._sonido = s
        self._ms = 0
        self.bt_escuchar.setText("  Parar")
        QTimer.singleShot(H.LARGO * 1000 + 400, lambda s=s: self._callar() if self._sonido is s else None)

    def _callar(self):
        s, self._sonido = self._sonido, None
        if s is not None:
            s.cerrar()
        if hasattr(self, "bt_escuchar"):
            self.bt_escuchar.setText("  Escuchar")

    # ---- publicar
    def publicar(self):
        if self.cancion is None or self._ocupado or self.api is None:
            return
        self._ocupado = True
        self._callar()
        self.bt.setEnabled(False)
        self.bt.setText("  Compartiendo…")
        self.error.hide()

        def listo(h):
            self.historia = h
            self.accept()

        def fallo(e):
            self._ocupado = False
            self.bt.setText("  Compartir")
            self.bt.setEnabled(True)
            self.error.setText(S.explicar(e, "compartir tu historia"))
            self.error.show()
        en_segundo_plano(self.api.publicar, self.cancion, self.inicio, self.texto.text(), self.emoji, self.estilo,
                         self.letra_tramo(), ok=listo, error=fallo, dueno=self, urgente=True)

    def done(self, r):
        self.reloj.stop()
        self._callar()
        super().done(r)


def crear_historia(ctx, api, padre=None):
    """Elegir la canción y crear la historia. Devuelve la publicada o None."""
    if api is None:
        return None
    r = elegir_cancion(ctx, padre, "La canción de tu historia")
    if r is None:
        return None
    d = DialogoCrearHistoria(ctx, api, r[0], r[1], padre=padre)
    if d.exec() == QDialog.Accepted and d.historia is not None:
        PC.aviso(ctx, "Tu historia ya está arriba durante 24 horas.")
        return d.historia
    return None


# ============================================================ en la foto del perfil
class HistoriasEnAvatar(QWidget):
    """Pone el aro de historias alrededor de la foto del perfil (y el «+» si es el mío). Pide las
    historias de esa persona en segundo plano; sin historias (o sin el SQL) no se ve nada."""

    def __init__(self, ctx, avatar, usuario, propio=False, puede_responder=False, api=None, grupo=None,
                 cargar=True):
        padre = avatar.parentWidget()
        super().__init__(padre)
        self.hide()                   # solo coordina; lo que se ve son el aro y el «+»
        self.ctx, self.avatar, self.usuario = ctx, avatar, usuario
        self.propio, self.responde = bool(propio), bool(puede_responder)
        self.api = api if api is not None else H.api_de(ctx)
        self.grupo = grupo
        # con un adorno de temporada la foto queda algo más chica dentro de su cuadro: el aro va a la foto
        foto = avatar.rect_foto() if hasattr(avatar, "rect_foto") else None
        if foto is None:
            from PySide6.QtCore import QRectF
            foto = QRectF(0, 0, avatar.width(), avatar.height())
        ancho = int(round(foto.width()))
        self.aro = AroHistorias(ancho, grosor=4.0, separacion=4, clicable=True,
                                animar=not quieto(ctx), padre=padre)
        self.aro.move(int(round(avatar.x() + foto.center().x() - self.aro.width() / 2)),
                      int(round(avatar.y() + foto.center().y() - self.aro.height() / 2)))
        self.aro.pulsado.connect(self.ver)
        self.mas = None
        if self.propio and self.api is not None:
            lado = max(24, ancho // 5)
            self.mas = BotonNuevaHistoria(lado, padre)
            self.mas.move(int(avatar.x() + foto.right()) - lado - max(2, ancho // 20),
                          int(avatar.y() + foto.bottom()) - lado - max(2, ancho // 20))
            self.mas.clicked.connect(lambda _=False: self.crear())
            self.mas.show()
            self.mas.raise_()
        self._pintar()
        if grupo is None and cargar:
            self.cargar()

    def cargar(self):
        if self.api is None or not self.usuario:
            return
        en_segundo_plano(self.api.de, self.usuario, ok=self.poner, error=lambda _e: None, dueno=self)

    def poner(self, g):
        self.grupo = g
        self._pintar()

    def _pintar(self):
        g = self.grupo
        hay = bool(g and g["historias"])
        self.aro.poner(hay, hay and (H.hay_sin_ver(g) or self.propio))
        if hay:
            self.aro.raise_()
            if self.mas is not None:
                self.mas.raise_()

    def ver(self):
        if not self.grupo or not self.grupo["historias"]:
            return
        grupos, borro = abrir_historias(self.ctx, [self.grupo], self.api,
                                        puede_responder=lambda _g: self.responde, padre=self.window())
        self.grupo = grupos[0] if grupos else None
        self._pintar()
        if borro:
            self.cargar()

    def crear(self):
        if crear_historia(self.ctx, self.api, self.window()) is not None:
            self.cargar()
