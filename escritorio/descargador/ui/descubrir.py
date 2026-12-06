# -*- coding: utf-8 -*-
"""La ventana de «Descubrir»: fragmentos de 15 s de canciones nuevas para ti, una tarjeta tras otra.

Con el teclado: → me gusta, ← saltar, ↑ guardar (en la cola o en una lista), espacio pausa y Esc sale. Con el
ratón: arrastrar la tarjeta (a la derecha, a la izquierda o hacia arriba) o los tres botones de abajo. Suena
con el mismo sistema que las historias (historias.SonadorHistorias): al entrar se guarda lo que sonaba y al
salir vuelve tal cual; lo que se mandó a la cola se añade entonces. El mazo está en descubrir.py."""

import math
import time

from PySide6.QtCore import QEasingCurve, QPoint, QPointF, QRectF, QSize, Qt, QTimer, QVariantAnimation
from PySide6.QtGui import QColor, QFont, QLinearGradient, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import QDialog, QHBoxLayout, QLabel, QMenu, QPushButton, QVBoxLayout, QWidget

from .. import descubrir as D
from ..historias import SonadorHistorias
from ..hilos import en_segundo_plano
from . import iconos, imagenes
from .estilos import C

ROSA, VERDE, ROJO, CELESTE = "#FF4D8D", "#4ADE80", "#FF6B6B", "#7DD3FC"


def _fuente(px, peso=QFont.Bold):
    f = QFont()
    f.setPixelSize(max(1, int(px)))
    f.setWeight(peso)
    return f


class Tarjetas(QWidget):
    """Dibuja la tarjeta de arriba (que se arrastra) y la siguiente detrás."""

    def __init__(self, ventana):
        super().__init__(ventana)
        self.v = ventana
        self.desplazamiento = QPointF(0, 0)
        self._agarre = None
        self._pm = {}
        self.setMinimumSize(360, 460)
        self.setCursor(Qt.OpenHandCursor)
        self.setFocusPolicy(Qt.NoFocus)

    # ------------------------------------------------------------ medidas
    def caja(self):
        w = min(self.width() - 40, 420)
        h = min(self.height() - 20, w * 1.38)
        return QRectF((self.width() - w) / 2, (self.height() - h) / 2, w, h)

    def _portada(self, p, lado):
        url = (p or {}).get("miniatura") or ""
        if not url:
            return None
        clave = (url, int(lado))
        if clave in self._pm and self._pm[clave] is not None:
            return self._pm[clave]
        yo = self

        def listo(pm, c=clave):
            try:
                yo._pm[c] = pm
                yo.update()
            except RuntimeError:
                pass
        pm = imagenes.pedir(url, int(lado), int(lado), "cuadrada", 0, listo)
        self._pm[clave] = pm
        if len(self._pm) > 24:
            self._pm.pop(next(iter(self._pm)))
        return pm

    # ------------------------------------------------------------ ratón
    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton and self.v.mazo.actual is not None and not self.v.ocupada:
            self._agarre = (e.position(), QPointF(self.desplazamiento), time.monotonic())
            self.setCursor(Qt.ClosedHandCursor)

    def mouseMoveEvent(self, e):
        if self._agarre is None:
            return
        inicio, base, _t = self._agarre
        self.desplazamiento = base + (e.position() - inicio)
        self.update()

    def mouseReleaseEvent(self, e):
        if self._agarre is None:
            return
        inicio, _base, t0 = self._agarre
        self._agarre = None
        self.setCursor(Qt.OpenHandCursor)
        movido = e.position() - inicio
        if abs(movido.x()) < 4 and abs(movido.y()) < 4:
            self.v.pausar(not self.v.pausado)          # un clic: pausa o sigue
            return
        dt = max(0.05, time.monotonic() - t0)
        self.v.soltar(self.desplazamiento, QPointF(movido.x() / dt, movido.y() / dt))

    # ------------------------------------------------------------ dibujo
    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.setRenderHint(QPainter.SmoothPixmapTransform)
        caja = self.caja()
        mazo = self.v.mazo
        d = self.desplazamiento
        ida = min(1.0, math.hypot(d.x(), d.y()) / max(1.0, self.width() * 0.5))
        sig = mazo.siguiente
        if sig is not None:
            p.save()
            esc = 0.93 + 0.07 * ida
            p.translate(caja.center() + QPointF(0, 14 * (1 - ida)))
            p.scale(esc, esc)
            p.translate(-caja.center())
            p.setOpacity(0.55 + 0.45 * ida)
            self._tarjeta(p, caja, sig, arriba=False)
            p.restore()
        act = mazo.actual
        if act is not None:
            p.save()
            p.translate(caja.center() + d)
            p.rotate(math.degrees(d.x() / max(1.0, self.width()) * 0.32))
            p.translate(-caja.center())
            self._tarjeta(p, caja, act, arriba=True)
            p.restore()
        p.end()

    def _tarjeta(self, p, r, pista, arriba):
        ruta = QPainterPath()
        ruta.addRoundedRect(r, 28, 28)
        p.save()
        p.setClipPath(ruta)
        p.fillRect(r, QColor("#15131F"))
        pm = self._portada(pista, max(r.width(), r.height()))
        if pm is not None and not pm.isNull():
            lado = max(r.width(), r.height())
            p.drawPixmap(QRectF(r.center().x() - lado / 2, r.center().y() - lado / 2, lado, lado), pm,
                         QRectF(pm.rect()))
        else:
            p.setPen(QColor(255, 255, 255, 60))
            p.setFont(_fuente(70))
            p.drawText(r, Qt.AlignCenter, "♪")
        g = QLinearGradient(r.topLeft(), r.bottomLeft())
        g.setColorAt(0.0, QColor(0, 0, 0, 50))
        g.setColorAt(0.42, QColor(0, 0, 0, 0))
        g.setColorAt(1.0, QColor(0, 0, 0, 235))
        p.fillRect(r, g)
        # «Nueva para ti»
        chip = QRectF(r.left() + 16, r.top() + 16, 128, 28)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(0, 0, 0, 115))
        p.drawRoundedRect(chip, 14, 14)
        p.setPen(QColor("#FDE68A"))
        p.setFont(_fuente(13, QFont.ExtraBold))
        p.drawText(chip, Qt.AlignCenter, "✦ Nueva para ti")
        # la canción
        m = 20
        p.setPen(QColor("#FFFFFF"))
        p.setFont(_fuente(25, QFont.Black))
        fm = p.fontMetrics()
        titulo = fm.elidedText(str(pista.get("titulo") or ""), Qt.ElideRight, int(r.width() - 2 * m))
        p.drawText(QRectF(r.left() + m, r.bottom() - 110, r.width() - 2 * m, 34), Qt.AlignLeft | Qt.AlignVCenter,
                   titulo)
        p.setPen(QColor(255, 255, 255, 215))
        p.setFont(_fuente(15.5, QFont.Bold))
        fm = p.fontMetrics()
        p.drawText(QRectF(r.left() + m, r.bottom() - 76, r.width() - 2 * m, 24), Qt.AlignLeft | Qt.AlignVCenter,
                   fm.elidedText(str(pista.get("artista") or ""), Qt.ElideRight, int(r.width() - 2 * m)))
        if arriba:
            barra = QRectF(r.left() + m, r.bottom() - 34, r.width() - 2 * m - 40, 5)
            if self.v.sin_sonido:
                p.setPen(QColor("#FCA5A5"))
                p.setFont(_fuente(12.5, QFont.DemiBold))
                p.drawText(QRectF(r.left() + m, r.bottom() - 44, r.width() - 2 * m, 24), Qt.AlignLeft,
                           "No se pudo sonar este fragmento. Puedes decidir igual.")
            else:
                p.setPen(Qt.NoPen)
                p.setBrush(QColor(255, 255, 255, 46))
                p.drawRoundedRect(barra, 2.5, 2.5)
                t = max(0.0, min(1.0, self.v.progreso))
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(QRectF(barra.left(), barra.top(), barra.width() * t, barra.height()), 2.5, 2.5)
                p.setPen(QColor("#FFFFFF"))
                p.setFont(_fuente(12, QFont.ExtraBold))
                p.drawText(QRectF(barra.right() + 6, barra.top() - 8, 40, 20), Qt.AlignRight | Qt.AlignVCenter,
                           f"{math.ceil(D.SEGUNDOS * (1 - t))} s")
            if self.v.pausado:
                p.setPen(Qt.NoPen)
                p.setBrush(QColor(0, 0, 0, 150))
                p.drawEllipse(r.center(), 34, 34)
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(QRectF(r.center().x() - 11, r.center().y() - 14, 8, 28), 2, 2)
                p.drawRoundedRect(QRectF(r.center().x() + 3, r.center().y() - 14, 8, 28), 2, 2)
            d = self.desplazamiento
            gusta = d.x() / (self.width() * 0.26)
            salta = -d.x() / (self.width() * 0.26)
            guarda = -d.y() / (self.height() * 0.18) - abs(d.x()) / (self.width() * 0.3)
            self._sello(p, QPointF(r.left() + 80, r.top() + 82), "ME GUSTA", VERDE, gusta, -12)
            self._sello(p, QPointF(r.right() - 76, r.top() + 82), "SALTAR", ROJO, salta, 12)
            self._sello(p, QPointF(r.center().x(), r.top() + r.height() * 0.38), "GUARDAR", CELESTE, guarda, 0)
        p.restore()

    def _sello(self, p, centro, texto, color, opacidad, grados):
        a = max(0.0, min(1.0, opacidad))
        if a <= 0:
            return
        p.save()
        p.setOpacity(a)
        p.translate(centro)
        p.rotate(grados)
        f = _fuente(25, QFont.Black)
        f.setLetterSpacing(QFont.AbsoluteSpacing, 2)
        p.setFont(f)
        w = p.fontMetrics().horizontalAdvance(texto) + 30
        caja = QRectF(-w / 2, -21, w, 42)
        p.setBrush(QColor(0, 0, 0, 64))
        p.setPen(QPen(QColor(color), 3.5))
        p.drawRoundedRect(caja, 12, 12)
        p.setPen(QColor(color))
        p.drawText(caja, Qt.AlignCenter, texto)
        p.restore()


class VentanaDescubrir(QDialog):
    def __init__(self, ctx, padre=None, fuentes=None, sonador=None):
        super().__init__(padre)
        self.ctx = ctx
        self.setWindowTitle("Descubrir")
        self.setModal(True)
        self.resize(560, 820)
        self.setFocusPolicy(Qt.StrongFocus)
        self.setStyleSheet("QDialog{background:qlineargradient(x1:0,y1:0,x2:0,y2:1,stop:0 #1A1430,stop:1 #07060D);}"
                           "QLabel{background:transparent;}")
        self.mazo = D.Mazo(fuentes or D.Fuentes(ctx.coleccion))
        self.sonador = sonador or SonadorHistorias(getattr(ctx, "reproductor", None))
        self.para_la_cola = []
        self.ocupada = False
        self.pausado = False
        self.sin_sonido = False
        self.progreso = 0.0
        self._desde = None
        self._pausado_en = None
        self._esperando_sonido = None
        self._anim = None
        self.estado = "cargando"

        v = QVBoxLayout(self)
        v.setContentsMargins(18, 14, 18, 14)
        v.setSpacing(8)
        cab = QHBoxLayout()
        cajit = QVBoxLayout()
        cajit.setSpacing(0)
        t = QLabel("Descubrir")
        t.setStyleSheet("font-size:22px;font-weight:900;color:#FFFFFF;")
        cajit.addWidget(t)
        s = QLabel("Canciones nuevas para ti, 15 segundos cada una")
        s.setStyleSheet("font-size:12px;font-weight:600;color:rgba(255,255,255,0.7);")
        cajit.addWidget(s)
        cab.addLayout(cajit, 1)
        self.contador = QLabel("")
        self.contador.setStyleSheet(f"font-size:13px;font-weight:900;color:#FFFFFF;background:rgba(255,77,141,0.22);"
                                    "border-radius:12px;padding:4px 10px;")
        self.contador.hide()
        cab.addWidget(self.contador, 0, Qt.AlignVCenter)
        cerrar = QPushButton()
        cerrar.setIcon(iconos.icono("cerrar", 18, "#FFFFFF"))
        cerrar.setToolTip("Salir de Descubrir (Esc)")
        cerrar.setFixedSize(36, 36)
        cerrar.setCursor(Qt.PointingHandCursor)
        cerrar.setFocusPolicy(Qt.NoFocus)
        cerrar.setStyleSheet("QPushButton{border:none;border-radius:18px;background:rgba(255,255,255,0.1);}"
                             "QPushButton:hover{background:rgba(255,255,255,0.2);}")
        cerrar.clicked.connect(self.reject)
        cab.addWidget(cerrar, 0, Qt.AlignVCenter)
        v.addLayout(cab)

        self.tarjetas = Tarjetas(self)
        v.addWidget(self.tarjetas, 1)
        self.mensaje = QLabel("Buscando canciones nuevas para ti…")
        self.mensaje.setAlignment(Qt.AlignCenter)
        self.mensaje.setWordWrap(True)
        self.mensaje.setStyleSheet("font-size:16px;font-weight:800;color:#FFFFFF;padding:30px;")
        v.addWidget(self.mensaje, 1)
        self.bt_reintentar = QPushButton("Intentar otra vez")
        self.bt_reintentar.setCursor(Qt.PointingHandCursor)
        self.bt_reintentar.setFocusPolicy(Qt.NoFocus)
        self.bt_reintentar.clicked.connect(self._reintentar)
        self.bt_reintentar.hide()
        v.addWidget(self.bt_reintentar, 0, Qt.AlignHCenter)

        fila = QHBoxLayout()
        fila.addStretch(1)
        self.botones = {}
        for como, icono, color, lado, ayuda in (("saltar", "cerrar", ROJO, 64, "Saltar (←)"),
                                                ("guardar", "anadir_lista", CELESTE, 52,
                                                 "Guardar en la cola o en una lista (↑)"),
                                                ("me_gusta", "corazon_lleno", ROSA, 64, "Me gusta (→)")):
            b = QPushButton()
            b.setIcon(iconos.icono(icono, int(lado * 0.42), color))
            b.setIconSize(QSize(int(lado * 0.42), int(lado * 0.42)))
            b.setFixedSize(lado, lado)
            b.setToolTip(ayuda)
            b.setCursor(Qt.PointingHandCursor)
            b.setFocusPolicy(Qt.NoFocus)
            b.setStyleSheet(f"QPushButton{{border:2px solid {color};border-radius:{lado // 2}px;"
                            "background:rgba(255,255,255,0.08);}"
                            "QPushButton:hover{background:rgba(255,255,255,0.18);}"
                            "QPushButton:disabled{border-color:rgba(255,255,255,0.15);}")
            b.clicked.connect(lambda _=False, c=como: self.decidir(c))
            self.botones[como] = b
            fila.addWidget(b)
            fila.addSpacing(18)
        fila.addStretch(1)
        v.addLayout(fila)
        ayuda = QLabel("Arrastra o usa las flechas: → me gusta · ← saltar · ↑ guardar · espacio pausa")
        ayuda.setAlignment(Qt.AlignCenter)
        ayuda.setStyleSheet("font-size:12px;font-weight:600;color:rgba(255,255,255,0.6);")
        v.addWidget(ayuda)

        self.reloj = QTimer(self)
        self.reloj.setInterval(100)
        self.reloj.timeout.connect(self._tic)
        self._pintar_estado()
        self.sonador.abrir()
        en_segundo_plano(self.mazo.preparar, ok=self._preparado, error=lambda _e: self._preparado(False), dueno=self)

    # ------------------------------------------------------------ estado
    def _pintar_estado(self):
        hay = self.mazo.actual is not None
        listo = self.estado == "listo" and hay
        self.tarjetas.setVisible(listo)
        self.mensaje.setVisible(not listo)
        if self.estado == "cargando":
            self.mensaje.setText("Buscando canciones nuevas para ti…")
        elif not hay:
            self.mensaje.setText("No hay canciones nuevas ahora.\n\nDescubrir necesita internet y algo de lo que "
                                 "escuchas para saber qué te puede gustar. Escucha un poco más o revisa tu conexión.")
        self.bt_reintentar.setVisible(self.estado == "vacio")
        for b in self.botones.values():
            b.setEnabled(listo and not self.ocupada)
        if self.mazo.gustadas:
            self.contador.setText(f"♥ {self.mazo.gustadas}")
            self.contador.show()
        self.tarjetas.update()

    def _preparado(self, hay):
        self.estado = "listo" if hay and self.mazo.actual is not None else "vacio"
        self._pintar_estado()
        self.reloj.start()
        if self.estado == "listo":
            self._sonar_actual()

    def _reintentar(self):
        self.estado = "cargando"
        self._pintar_estado()
        tarea = self.mazo.preparar if not self.mazo.preparado else (lambda: (self.mazo.rellenar(),
                                                                              bool(self.mazo.mazo))[1])
        en_segundo_plano(tarea, ok=self._preparado, error=lambda _e: self._preparado(False), dueno=self)

    # ------------------------------------------------------------ sonido
    def _sonar_actual(self):
        p = self.mazo.actual
        self._desde = None
        self.progreso = 0.0
        self.pausado = False
        if p is None:
            return
        ok = self.sonador.sonar_pista(p, D.inicio(p), D.SEGUNDOS, titulo="Descubrir")
        self.sin_sonido = not ok
        self._esperando_sonido = time.monotonic() if ok else None
        self.tarjetas.update()

    def _tic(self):
        if self._esperando_sonido is not None:
            # el reloj empieza cuando de verdad suena (puede tardar en cargar)
            if self.sonador.sonando():
                self._esperando_sonido = None
                self._desde = time.monotonic()
                if self.pausado:                       # se pausó mientras cargaba
                    self._pausado_en = self._desde
                    self.sonador.pausar()
            elif time.monotonic() - self._esperando_sonido > 15:
                self._esperando_sonido = None
                self.sin_sonido = True
                self.tarjetas.update()
            return
        if self._desde is None or self.pausado:
            return
        t = (time.monotonic() - self._desde) / D.SEGUNDOS
        if t >= 1:
            p = self.mazo.actual
            r = getattr(self.ctx, "reproductor", None)
            if p is not None and self.sonador.es_nuestra() and r is not None and hasattr(r, "buscar"):
                r.buscar(D.inicio(p))                  # vuelve al inicio del fragmento
                self._desde = time.monotonic()
                t = 0.0
            else:
                self._sonar_actual()
                return
        self.progreso = t
        self.tarjetas.update()

    def pausar(self, si):
        if self.mazo.actual is None:
            return
        if si and not self.pausado:
            self.pausado = True
            self._pausado_en = time.monotonic()
            self.sonador.pausar()
        elif not si and self.pausado:
            if self._pausado_en is not None and self._desde is not None:
                self._desde += time.monotonic() - self._pausado_en
            self.pausado = False
            self.sonador.reanudar()
        self.tarjetas.update()

    # ------------------------------------------------------------ decidir
    def soltar(self, d, velocidad):
        w, h = self.tarjetas.width(), self.tarjetas.height()
        x, y = d.x(), d.y()
        if (-y > h * 0.18 and -y > abs(x)) or (velocidad.y() < -1400 and abs(velocidad.y()) > abs(velocidad.x())):
            self.decidir("guardar")
        elif x > w * 0.26 or velocidad.x() > 1100:
            self.decidir("me_gusta")
        elif x < -w * 0.26 or velocidad.x() < -1100:
            self.decidir("saltar")
        else:
            self._animar_a(QPointF(0, 0), 320, QEasingCurve.OutBack)

    def _animar_a(self, destino, ms, curva, al_terminar=None):
        a = QVariantAnimation(self)
        a.setStartValue(QPointF(self.tarjetas.desplazamiento))
        a.setEndValue(QPointF(destino))
        a.setDuration(ms)
        a.setEasingCurve(curva)

        def paso(valor):
            self.tarjetas.desplazamiento = valor
            self.tarjetas.update()
        a.valueChanged.connect(paso)
        if al_terminar is not None:
            a.finished.connect(al_terminar)
        self._anim = a
        a.start()

    def _donde_guardar(self):
        """«Añadir a la cola» o «Añadir a una lista…» (con su cuadro). Devuelve 'cola', 'lista' o None."""
        menu = QMenu(self)
        menu.setStyleSheet(f"QMenu{{background:{C['superficie2']};color:{C['texto']};border:1px solid "
                           f"{C['borde_claro']};border-radius:10px;padding:6px;font-size:13px;}}"
                           "QMenu::item{padding:8px 20px;border-radius:6px;}"
                           f"QMenu::item:selected{{background:{C['superficie3']};}}")
        cola = menu.addAction(iconos.icono("cola", 16, C["texto2"]), "Añadir a la cola (suena al salir)")
        lista = menu.addAction(iconos.icono("anadir_lista", 16, C["texto2"]), "Añadir a una lista…")
        b = self.botones["guardar"]
        elegida = menu.exec(b.mapToGlobal(b.rect().topLeft()) - QPoint(40, 80))
        if elegida is cola:
            return "cola"
        if elegida is lista:
            p = self.mazo.actual
            try:
                from .dialogos_listas import DialogoAnadirALista
                d = DialogoAnadirALista(self.ctx, [p], self)
                if d.exec() and (d.ids or d.compartidas):
                    self.ctx.anadir_a_listas([p], d.ids, d.compartidas)
                    return "lista"
            except Exception:  # noqa: BLE001 - sin el cuadro (pruebas): como «Añadir a una lista» de siempre
                self.ctx.elegir_listas([p])
                return "lista"
        return None

    def decidir(self, como):
        p = self.mazo.actual
        if p is None or self.ocupada or self.estado != "listo":
            return
        self.ocupada = True
        self._pintar_estado()
        if como == "guardar":
            donde = self._donde_guardar()
            if donde is None:
                self.ocupada = False
                self._pintar_estado()
                self._animar_a(QPointF(0, 0), 320, QEasingCurve.OutBack)
                return
            if donde == "cola":
                self.para_la_cola.append(p)
                avisar = getattr(self.ctx, "avisar", None)
                if avisar is not None:
                    avisar("Se añadirá a tu cola al salir de Descubrir")
        if como == "me_gusta":
            col = getattr(self.ctx, "coleccion", None)
            try:
                if col is not None and not col.me_gusta(p.get("clave")):
                    self.ctx.alternar_me_gusta(p, avisar=False)
            except Exception:  # noqa: BLE001
                pass
        w, h = self.tarjetas.width(), self.tarjetas.height()
        d = self.tarjetas.desplazamiento
        destino = {"me_gusta": QPointF(w * 1.4, d.y() + 40), "saltar": QPointF(-w * 1.4, d.y() + 40)}.get(
            como, QPointF(d.x(), -h * 1.1))
        self._animar_a(destino, 240, QEasingCurve.InCubic, lambda: self._pasar(como))

    def _pasar(self, como):
        p = self.mazo.quitar(como)
        self.tarjetas.desplazamiento = QPointF(0, 0)
        self.ocupada = False
        if self.mazo.actual is None:
            self.estado = "cargando"
        self._pintar_estado()
        if self.mazo.actual is not None:
            self._sonar_actual()
        en_segundo_plano(self.mazo.despues_de_quitar, p, como, ok=self._tras_buscar, dueno=self)

    def _tras_buscar(self, _n):
        sonaba = self.estado == "listo"
        self.estado = "listo" if self.mazo.actual is not None else "vacio"
        self._pintar_estado()
        if not sonaba and self.estado == "listo":
            self._sonar_actual()

    # ------------------------------------------------------------ teclado y salida
    def keyPressEvent(self, e):
        k = e.key()
        if k == Qt.Key_Right:
            self.decidir("me_gusta")
        elif k == Qt.Key_Left:
            self.decidir("saltar")
        elif k == Qt.Key_Up:
            self.decidir("guardar")
        elif k == Qt.Key_Space:
            self.pausar(not self.pausado)
        else:
            super().keyPressEvent(e)

    def done(self, r):
        self.reloj.stop()
        try:
            self.sonador.cerrar()
            if self.para_la_cola:
                rep = getattr(self.ctx, "reproductor", None)
                if rep is not None:
                    rep.agregar_a_cola(list(self.para_la_cola))
                self.para_la_cola = []
        except RuntimeError:
            pass
        super().done(r)


def abrir_descubrir(ctx, padre=None):
    VentanaDescubrir(ctx, padre).exec()
