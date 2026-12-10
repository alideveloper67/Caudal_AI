# -*- coding: utf-8 -*-
"""Widget del reproductor para el escritorio de Windows: el mismo diseño que el widget de Android.

Una tarjetita sin marco (380×190, esquinas de 24 px transparentes) que se arrastra y recuerda dónde la dejaste.
Puede ir normal, «siempre encima» o «pegada al escritorio» (por debajo de las demás ventanas), y achicarse a una
sola fila (versión pequeña: desde su menú del clic derecho o arrastrando su borde de abajo).

- Fondo: degradado diagonal con el color dominante de la carátula (lo decide `widget_reproductor.colores_fondo`,
  en un hilo aparte) y un brillo suave arriba a la izquierda.
- Carátula, título, artista y los controles (anterior, play/pausa en un círculo blanco, siguiente).
- Arriba a la derecha «Caudal» y la mascotita elegida, bailando mientras suena y quieta en pausa.
- Abajo «A continuación» y las 5 próximas de la cola: un clic hace sonar esa.
- Sin nada sonando: «Abrir Caudal» y el lema.

REGLA: el widget solo lee el estado del reproductor y usa sus órdenes de siempre (alternar, siguiente, anterior,
saltar_a_proxima, saltar_a). Cualquier fallo se queda aquí dentro: como mucho el widget se esconde.
"""

import threading
import traceback

from PySide6.QtCore import QObject, QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import (QColor, QFont, QFontMetrics, QImage, QLinearGradient, QPainter, QPainterPath,
                           QRadialGradient)
from PySide6.QtWidgets import QMenu, QWidget

from .. import widget_reproductor as L
from . import iconos, imagenes
from .componentes import a_la_vista, fuente

GRANDE = (380, 190)
COMPACTO = (380, 76)
RADIO = 24
MARGEN = 16
LADO_CARATULA = 76
LADO_MINI = 52
LEMA = "Tu música, tus letras y tu mascotita en un solo lugar"
OSCURO = "#14161C"
MS_BAILE = 170                    # el mismo paso que la mascota de la barra del reproductor
MAX_FALLOS = 3

_COLORES = {}                     # url de la carátula -> (hex, hex)


def _registrar(donde):
    """Un fallo del widget se anota (consola y registro de fallos si existe) y no sale de aquí."""
    texto = f"widget del reproductor ({donde}): {traceback.format_exc(limit=4)}"
    print(texto)
    try:
        from .. import registro_fallos
        anotar = getattr(registro_fallos, "anotar", None)
        if callable(anotar):
            anotar(f"Widget del reproductor: {donde}", texto)
    except Exception:  # noqa: BLE001
        pass


def pixeles_de(img, lado=24):
    """Los píxeles (r, g, b) de la imagen reducida a `lado`×`lado` (vale en cualquier hilo)."""
    if img is None or img.isNull():
        return []
    peq = img.scaled(lado, lado, Qt.IgnoreAspectRatio, Qt.SmoothTransformation).convertToFormat(QImage.Format_RGB32)
    salida = []
    for y in range(peq.height()):
        for x in range(peq.width()):
            c = peq.pixel(x, y)
            salida.append(((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF))
    return salida


def _icono(p, nombre, tam, color, centro):
    """Dibuja un ícono de la app centrado en `centro` (respeta la densidad de la pantalla)."""
    pm = iconos.pixmap(nombre, int(tam), color)
    p.drawPixmap(QRectF(centro.x() - tam / 2, centro.y() - tam / 2, tam, tam), pm, QRectF(pm.rect()))


class _Mensajero(QObject):
    """Trae de vuelta al hilo de la interfaz lo que se calcula en segundo plano."""
    colores = Signal(str, str, str)       # url, arriba, abajo


class WidgetReproductor(QWidget):
    cerrado = Signal()

    def __init__(self, ctx, padre=None):
        super().__init__(padre, self._banderas(ctx))
        self.ctx = ctx
        self.r = ctx.reproductor
        self.setWindowTitle("Caudal · widget")
        self.setAttribute(Qt.WA_TranslucentBackground, True)
        self.setAttribute(Qt.WA_ShowWithoutActivating, True)
        self.setMouseTracking(True)
        self.compacto = bool(self._ajuste("widget_compacto", False))
        self.setFixedSize(*(COMPACTO if self.compacto else GRANDE))

        self._pista = None
        self._url = ""
        self._caratula = None             # QPixmap redondeada
        self._colores = L.colores_fondo([])
        self._proximas = []
        self._minis = {}                  # url -> QPixmap
        self._zonas = []                  # [(QRectF, accion)]
        self._encima = None               # acción bajo el ratón
        self._pulsado = None              # (pos global, pos de la ventana, accion, borde)
        self._arrastrando = False
        self._alto_arrastre = None
        self._tic = 0
        self._fallos = 0
        self._mascota_cache = {}

        self._mensajero = _Mensajero(self)
        self._mensajero.colores.connect(self._llegaron_colores)

        self._baile = QTimer(self)
        self._baile.setInterval(MS_BAILE)
        self._baile.timeout.connect(self._paso_baile)
        self._t_cola = QTimer(self)
        self._t_cola.setSingleShot(True)
        self._t_cola.setInterval(120)
        self._t_cola.timeout.connect(self._rehacer_cola)

        self.r.pista_cambio.connect(self._al_pista)
        self.r.estado_cambio.connect(self._al_estado)
        self.r.cola_cambio.connect(self._t_cola.start)
        mascota = getattr(ctx, "mascota", None)
        if mascota is not None and hasattr(mascota, "cambiada"):
            mascota.cambiada.connect(self._al_mascota)

    # ------------------------------------------------------------ ajustes

    def _ajuste(self, clave, defecto=None):
        try:
            v = self.ctx.ajustes[clave]
            return defecto if v is None else v
        except Exception:  # noqa: BLE001
            return defecto

    def _guardar(self, **valores):
        try:
            for k, v in valores.items():
                self.ctx.ajustes[k] = v
            self.ctx.ajustes.guardar()
        except Exception:  # noqa: BLE001
            pass

    @staticmethod
    def _banderas(ctx):
        flags = Qt.Window | Qt.FramelessWindowHint | Qt.Tool
        try:
            capa = ctx.ajustes["widget_capa"]
        except Exception:  # noqa: BLE001
            capa = "normal"
        if capa == "encima":
            flags |= Qt.WindowStaysOnTopHint
        elif capa == "escritorio":
            flags |= Qt.WindowStaysOnBottomHint
        return flags

    def poner_capa(self, capa):
        """normal | encima | escritorio (pegado al escritorio, por debajo de las ventanas)."""
        if capa not in ("normal", "encima", "escritorio"):
            capa = "normal"
        self._guardar(widget_capa=capa)
        flags = self._banderas(self.ctx)
        if self.windowFlags() != flags:
            visible = self.isVisible()
            pos = self.pos()
            self.setWindowFlags(flags)
            self.setAttribute(Qt.WA_TranslucentBackground, True)
            self.move(pos)
            if visible:
                self.show()

    def poner_compacto(self, si):
        self.compacto = bool(si)
        self._guardar(widget_compacto=self.compacto)
        self.setFixedSize(*(COMPACTO if self.compacto else GRANDE))
        self._rehacer_cola()
        self._revisar_baile()
        self.update()

    # ------------------------------------------------------------ abrir / cerrar

    def abrir(self):
        self._lugar_inicial()
        self._url = None                  # que vuelva a pedir la carátula aunque sea la misma de antes
        self._seguro("pista", self._poner_pista, getattr(self.r, "actual", None), True)
        self._rehacer_cola()
        self.show()
        self._revisar_baile()
        self._guardar(widget_abierto=True)

    def cerrar(self, recordar=True):
        """Cierra el widget. Con `recordar` (lo eligió la persona) ya no vuelve a abrirse al arrancar Caudal."""
        if recordar:
            self._guardar(widget_abierto=False)
        self._baile.stop()
        self.hide()
        self.cerrado.emit()

    def _zonas_pantallas(self):
        from PySide6.QtGui import QGuiApplication
        zonas = []
        for pantalla in QGuiApplication.screens():
            g = pantalla.availableGeometry()
            zonas.append((g.x(), g.y(), g.width(), g.height()))
        return zonas

    def _lugar_inicial(self):
        guardada = self._ajuste("widget_pos", None)
        pos = L.posicion_valida(guardada, self._zonas_pantallas(), self.width(), self.height()) if guardada else None
        if pos is None:
            from PySide6.QtGui import QGuiApplication
            pantalla = QGuiApplication.primaryScreen()
            if pantalla is None:
                return
            g = pantalla.availableGeometry()
            pos = (g.right() - self.width() - 24, g.top() + 24)
        self.move(*pos)

    def closeEvent(self, e):
        self._baile.stop()
        super().closeEvent(e)

    def hideEvent(self, e):
        self._baile.stop()
        super().hideEvent(e)

    def showEvent(self, e):
        super().showEvent(e)
        self._revisar_baile()

    # ------------------------------------------------------------ estado del reproductor

    def _seguro(self, donde, funcion, *args):
        try:
            return funcion(*args)
        except Exception:  # noqa: BLE001 - el widget nunca tumba Caudal
            _registrar(donde)
            return None

    def _al_pista(self, p):
        self._seguro("pista", self._poner_pista, p)

    def _poner_pista(self, p, forzar=False):
        self._pista = p if isinstance(p, dict) else None
        if not forzar and not self.isVisible():
            return                        # cerrado no se pide nada: al abrirlo se pone al día
        url = (self._pista or {}).get("miniatura") or ""
        if url != self._url:
            self._url = url
            self._caratula = None
            self._colores = _COLORES.get(url) or L.colores_fondo([])
            if url:
                pm = imagenes.pedir(url, LADO_CARATULA, LADO_CARATULA, "cuadrada", 14, callback=self._llego_caratula)
                if pm is not None:
                    self._caratula = pm
                if url not in _COLORES:
                    imagenes.imagen(url, lambda img, u=url: self._llego_imagen(u, img))
        self._t_cola.start()
        self._revisar_baile()
        self.update()

    def _llego_caratula(self, pm):
        try:
            if self._url:
                self._caratula = pm
                self.update()
        except RuntimeError:
            pass

    def _llego_imagen(self, url, img):
        """La carátula original ya bajó: el color se calcula en un hilo aparte (nada pesado en la interfaz)."""
        if img is None or img.isNull():
            return
        copia = QImage(img)
        mensajero = self._mensajero

        def trabajo():
            try:
                arriba, abajo = L.colores_fondo(pixeles_de(copia))
                mensajero.colores.emit(url, arriba, abajo)
            except Exception:  # noqa: BLE001
                pass
        threading.Thread(target=trabajo, name="widget-color", daemon=True).start()

    def _llegaron_colores(self, url, arriba, abajo):
        _COLORES[url] = (arriba, abajo)
        while len(_COLORES) > 64:
            _COLORES.pop(next(iter(_COLORES)))
        if url == self._url:
            self._colores = (arriba, abajo)
            self.update()

    def _al_estado(self, _e=None):
        self._seguro("estado", self._revisar_baile)
        self.update()

    def _rehacer_cola(self):
        self._seguro("cola", self._poner_cola)

    def _poner_cola(self):
        self._proximas = L.proximas(self.r, L.CUANTAS_PROXIMAS) if self._pista else []
        if self.compacto or not self.isVisible():
            self.update()
            return
        for e in self._proximas:
            url = e["pista"].get("miniatura") or ""
            if url and url not in self._minis:
                pm = imagenes.pedir(url, LADO_MINI, LADO_MINI, "cuadrada", 12,
                                    callback=lambda pm, u=url: self._llego_mini(u, pm))
                if pm is not None:
                    self._minis[url] = pm
        if len(self._minis) > 40:
            vivas = {(e["pista"].get("miniatura") or "") for e in self._proximas}
            self._minis = {u: pm for u, pm in self._minis.items() if u in vivas}
        self.update()

    def _llego_mini(self, url, pm):
        try:
            self._minis[url] = pm
            self.update()
        except RuntimeError:
            pass

    # ------------------------------------------------------------ mascota

    def _datos_mascota(self):
        try:
            gestor = getattr(self.ctx, "mascota", None)
            return gestor.datos() if gestor is not None else None
        except Exception:  # noqa: BLE001
            return None

    def _al_mascota(self, *_a):
        self._mascota_cache.clear()
        self._seguro("mascota", self._revisar_baile)
        self.update()

    def _estado(self):
        return getattr(self.r, "estado", "parado")

    def bailando(self):
        return self._baile.isActive()

    def _revisar_baile(self):
        quiere = (self.isVisible() and self._pista is not None and L.baila(self._estado())
                  and self._datos_mascota() is not None)
        if quiere and not self._baile.isActive():
            self._baile.start()
        elif not quiere:
            if self._baile.isActive():
                self._baile.stop()
            self._tic = 0

    def _paso_baile(self):
        if not a_la_vista(self):
            return
        self._tic += 1
        self.update(self._rect_mascota().toAlignedRect().adjusted(-2, -8, 2, 2))

    def _rect_mascota(self):
        if self.compacto:
            return QRectF(self.width() - 12 - 100 - 40, 18, 36, 40)
        return QRectF(self.width() - MARGEN - 60, 34, 60, 56)

    def _cuadros_mascota(self, datos, w, h):
        """Los cuadros de la mascota ya reducidos a la caja (se hace una vez por mascota y tamaño)."""
        from .. import mascotas
        clave = (datos.get("clave"), round(w), round(h), self.devicePixelRatioF())
        if clave in self._mascota_cache:
            return self._mascota_cache[clave]
        hojas = mascotas.cuadros(datos.get("clave")) or ()
        dpr = self.devicePixelRatioF()
        res = []
        for pm in hojas:
            esc = pm.scaled(int(w * dpr), int(h * dpr), Qt.KeepAspectRatio, Qt.SmoothTransformation)
            esc.setDevicePixelRatio(dpr)
            res.append(esc)
        self._mascota_cache = {clave: tuple(res)}
        return self._mascota_cache[clave]

    # ------------------------------------------------------------ pintar

    def paintEvent(self, _e):
        p = QPainter(self)
        try:
            self._pintar(p)
            self._fallos = 0
        except Exception:  # noqa: BLE001
            self._fallos += 1
            _registrar("pintar")
            if self._fallos >= MAX_FALLOS:
                QTimer.singleShot(0, lambda: self.cerrar(recordar=False))
        finally:
            p.end()

    def _pintar(self, p):
        p.setRenderHint(QPainter.Antialiasing, True)
        p.setRenderHint(QPainter.SmoothPixmapTransform, True)
        w, h = self.width(), self.height()
        forma = QPainterPath()
        forma.addRoundedRect(QRectF(0, 0, w, h), RADIO, RADIO)
        p.setClipPath(forma)
        arriba, abajo = self._colores
        deg = QLinearGradient(QPointF(0, 0), QPointF(w, h))
        deg.setColorAt(0.0, QColor(arriba))
        deg.setColorAt(1.0, QColor(abajo))
        p.fillPath(forma, deg)
        brillo = QRadialGradient(QPointF(w * 0.12, h * 0.05), max(w, h) * 0.75)
        brillo.setColorAt(0.0, QColor(255, 255, 255, 46))      # blanco al ~18 %
        brillo.setColorAt(1.0, QColor(255, 255, 255, 0))
        p.fillPath(forma, brillo)
        self._zonas = []
        if self._pista is None:
            self._pintar_vacio(p, w, h)
        elif self.compacto:
            self._pintar_compacto(p, w, h)
        else:
            self._pintar_grande(p, w, h)
        p.setClipping(False)
        p.setPen(QColor(255, 255, 255, 28))
        p.setBrush(Qt.NoBrush)
        p.drawRoundedRect(QRectF(0.5, 0.5, w - 1, h - 1), RADIO, RADIO)

    def _texto(self, p, rect, texto, px, peso=QFont.Normal, alfa=255, alinear=Qt.AlignLeft | Qt.AlignVCenter):
        f = fuente(px, peso)
        p.setFont(f)
        p.setPen(QColor(255, 255, 255, alfa))
        corto = QFontMetrics(f).elidedText(str(texto or ""), Qt.ElideRight, int(rect.width()))
        p.drawText(rect, alinear, corto)

    def _pintar_caratula(self, p, rect, radio):
        if self._caratula is not None and not self._caratula.isNull():
            p.drawPixmap(rect, self._caratula, QRectF(self._caratula.rect()))
            return
        ruta = QPainterPath()
        ruta.addRoundedRect(rect, radio, radio)
        p.fillPath(ruta, QColor(255, 255, 255, 30))
        _icono(p, "musica", int(rect.width() * 0.42), "#FFFFFF", rect.center())

    def _boton_icono(self, p, rect, nombre, accion, tam=20):
        if self._encima == accion:
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(255, 255, 255, 30))
            p.drawEllipse(rect)
        _icono(p, nombre, tam, "#FFFFFF", rect.center())
        self._zonas.append((rect, accion))

    def _boton_play(self, p, rect):
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#FFFFFF") if self._encima != "play" else QColor("#E9ECF2"))
        p.drawEllipse(rect)
        estado = self._estado()
        nombre = "pausa" if estado in ("sonando", "cargando") else "reproducir"
        _icono(p, nombre, int(rect.width() * 0.52), OSCURO, rect.center())
        self._zonas.append((rect, "play"))

    def _pintar_mascota(self, p, rect):
        datos = self._datos_mascota()
        if not datos:
            return
        from .. import mascotas
        cuadros = self._cuadros_mascota(datos, rect.width(), rect.height())
        if not cuadros:
            return
        estado = self._estado()
        i = L.cuadro_mascota(estado, self._tic, len(cuadros))
        sube = L.salto_mascota(estado, self._tic)
        pm = cuadros[i]
        dpr = pm.devicePixelRatio() or 1.0
        pw, ph = pm.width() / dpr, pm.height() / dpr
        x = rect.center().x() - pw / 2
        y = rect.bottom() - ph - sube
        if L.baila(estado) and mascotas.num_cuadros(datos) <= 2:
            # pocas poses: un vaivén de lado a lado para que se note el baile
            x += (-2, 0, 2, 0)[self._tic % 4]
        # sombrita en el suelo, más chica cuando salta
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(0, 0, 0, 60))
        ancho_sombra = pw * (0.55 - sube * 0.03)
        p.drawEllipse(QRectF(rect.center().x() - ancho_sombra / 2, rect.bottom() - 3, ancho_sombra, 5))
        p.drawPixmap(QRectF(x, y, pw, ph), pm, QRectF(pm.rect()))

    def _pintar_grande(self, p, w, h):
        m = MARGEN
        car = QRectF(m, m, LADO_CARATULA, LADO_CARATULA)
        self._pintar_caratula(p, car, 14)
        self._zonas.append((car, "abrir"))
        x = car.right() + 12
        ancho_txt = w - x - m - 66
        self._texto(p, QRectF(x, m - 1, ancho_txt, 22), self._pista.get("titulo") or "Sin título", 16, QFont.Bold)
        self._texto(p, QRectF(x, m + 21, ancho_txt, 18), self._pista.get("artista") or "", 13, alfa=178)
        cy = m + 59
        self._boton_icono(p, QRectF(x - 4, cy - 16, 32, 32), "anterior", "anterior")
        self._boton_play(p, QRectF(x + 34, cy - 18, 36, 36))
        self._boton_icono(p, QRectF(x + 76, cy - 16, 32, 32), "siguiente", "siguiente")
        self._texto(p, QRectF(w - m - 70, m - 4, 70, 16), "Caudal", 11, QFont.DemiBold, alfa=200,
                    alinear=Qt.AlignRight | Qt.AlignVCenter)
        self._pintar_mascota(p, self._rect_mascota())
        # «A continuación»
        y0 = car.bottom() + 10
        self._texto(p, QRectF(m, y0, 200, 16), "A continuación", 11, QFont.DemiBold, alfa=153)
        fila_y = y0 + 20
        hueco = (w - 2 * m - 5 * LADO_MINI) / 4
        if not self._proximas:
            self._texto(p, QRectF(m, fila_y, w - 2 * m, LADO_MINI), "No hay más canciones en la cola", 12, alfa=140)
            return
        for k, entrada in enumerate(self._proximas[:L.CUANTAS_PROXIMAS]):
            r = QRectF(m + k * (LADO_MINI + hueco), fila_y, LADO_MINI, LADO_MINI)
            url = entrada["pista"].get("miniatura") or ""
            pm = self._minis.get(url)
            ruta = QPainterPath()
            ruta.addRoundedRect(r, 12, 12)
            if pm is not None and not pm.isNull():
                p.drawPixmap(r, pm, QRectF(pm.rect()))
            else:
                p.fillPath(ruta, QColor(255, 255, 255, 28))
                _icono(p, "musica", 20, QColor(255, 255, 255, 170), r.center())
            if self._encima == ("cola", k):
                p.fillPath(ruta, QColor(0, 0, 0, 90))
                _icono(p, "reproducir", 20, "#FFFFFF", r.center())
            self._zonas.append((r, ("cola", k)))

    def _pintar_compacto(self, p, w, h):
        car = QRectF(12, 12, 52, 52)
        self._pintar_caratula(p, car, 12)
        self._zonas.append((car, "abrir"))
        x = car.right() + 10
        ancho_txt = w - x - 12 - 100 - 46
        self._texto(p, QRectF(x, 15, ancho_txt, 22), self._pista.get("titulo") or "Sin título", 14, QFont.Bold)
        self._texto(p, QRectF(x, 37, ancho_txt, 20), self._pista.get("artista") or "", 12, alfa=178)
        self._pintar_mascota(p, self._rect_mascota())
        cy = h / 2
        bx = w - 12 - 100
        self._boton_icono(p, QRectF(bx, cy - 15, 30, 30), "anterior", "anterior", 18)
        self._boton_play(p, QRectF(bx + 33, cy - 17, 34, 34))
        self._boton_icono(p, QRectF(bx + 70, cy - 15, 30, 30), "siguiente", "siguiente", 18)

    def _pildora(self, p, rect):
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#FFFFFF") if self._encima != "abrir" else QColor("#E9ECF2"))
        p.drawRoundedRect(rect, rect.height() / 2, rect.height() / 2)
        f = fuente(13, QFont.Bold)
        p.setFont(f)
        p.setPen(QColor(OSCURO))
        p.drawText(rect, Qt.AlignCenter, "Abrir Caudal")
        self._zonas.append((rect, "abrir"))

    def _pintar_vacio(self, p, w, h):
        if self.compacto:
            self._pildora(p, QRectF(14, (h - 36) / 2, 126, 36))
            self._texto(p, QRectF(152, 0, w - 152 - 60, h), LEMA, 12, alfa=200)
            self._pintar_mascota(p, QRectF(w - 52, 18, 36, 40))
            return
        m = MARGEN
        self._texto(p, QRectF(w - m - 70, m - 4, 70, 16), "Caudal", 11, QFont.DemiBold, alfa=200,
                    alinear=Qt.AlignRight | Qt.AlignVCenter)
        self._pintar_mascota(p, self._rect_mascota())
        f = fuente(18, QFont.Bold)
        p.setFont(f)
        p.setPen(QColor("#FFFFFF"))
        p.drawText(QRectF(m + 4, m + 6, w - 2 * m - 80, 86), Qt.AlignLeft | Qt.AlignVCenter | Qt.TextWordWrap, LEMA)
        self._pildora(p, QRectF(m + 4, h - m - 44, 140, 40))

    # ------------------------------------------------------------ ratón

    def _accion_en(self, pos):
        for rect, accion in reversed(self._zonas):
            if rect.contains(QPointF(pos)):
                return accion
        return None

    def _en_borde_abajo(self, pos):
        return pos.y() >= self.height() - 8

    def _hacer(self, accion):
        r = self.r
        if accion == "play":
            r.alternar()
        elif accion == "anterior":
            r.anterior()
        elif accion == "siguiente":
            r.siguiente()
        elif accion == "abrir":
            self._abrir_caudal()
        elif isinstance(accion, tuple) and accion[0] == "cola":
            k = accion[1]
            if 0 <= k < len(self._proximas):
                L.saltar_a(r, self._proximas[k])

    def _abrir_caudal(self):
        ventana = getattr(self.ctx, "ventana", None)
        if ventana is not None and hasattr(ventana, "traer_al_frente"):
            ventana.traer_al_frente()

    def mousePressEvent(self, e):
        if e.button() != Qt.LeftButton:
            return
        pos = e.position().toPoint()
        self._pulsado = (e.globalPosition().toPoint(), self.pos(), self._accion_en(pos), self._en_borde_abajo(pos))
        self._arrastrando = False
        self._alto_arrastre = None

    def mouseMoveEvent(self, e):
        pos = e.position().toPoint()
        if self._pulsado is not None and e.buttons() & Qt.LeftButton:
            inicio, pos_ventana, _accion, borde = self._pulsado
            delta = e.globalPosition().toPoint() - inicio
            if not self._arrastrando and delta.manhattanLength() >= 5:
                self._arrastrando = True
            if self._arrastrando:
                if borde:
                    # achicar/agrandar desde el borde de abajo: se decide al soltar
                    alto_base = COMPACTO[1] if self.compacto else GRANDE[1]
                    self._alto_arrastre = alto_base + delta.y()
                else:
                    self.move(pos_ventana + delta)
            return
        accion = self._accion_en(pos)
        if accion != self._encima:
            self._encima = accion
            self.update()
        if self._en_borde_abajo(pos):
            self.setCursor(Qt.SizeVerCursor)
        else:
            self.setCursor(Qt.PointingHandCursor if accion is not None else Qt.ArrowCursor)

    def mouseReleaseEvent(self, e):
        if e.button() != Qt.LeftButton or self._pulsado is None:
            return
        _inicio, _pos, accion, borde = self._pulsado
        self._pulsado = None
        if self._arrastrando:
            self._arrastrando = False
            if borde and self._alto_arrastre is not None:
                corte = (GRANDE[1] + COMPACTO[1]) / 2
                self.poner_compacto(self._alto_arrastre < corte)
                self._alto_arrastre = None
            self._guardar(widget_pos=[self.x(), self.y()])
            return
        if accion is not None and accion == self._accion_en(e.position().toPoint()):
            self._seguro("orden", self._hacer, accion)

    def leaveEvent(self, e):
        if self._encima is not None:
            self._encima = None
            self.update()
        super().leaveEvent(e)

    def contextMenuEvent(self, e):
        self._seguro("menú", self._menu, e.globalPos())

    def _menu(self, donde):
        menu = QMenu(self)
        menu.addAction("Abrir Caudal", self._abrir_caudal)
        menu.addSeparator()
        if self.compacto:
            menu.addAction("Versión grande", lambda: self.poner_compacto(False))
        else:
            menu.addAction("Versión pequeña (una fila)", lambda: self.poner_compacto(True))
        capa = self._ajuste("widget_capa", "normal")
        for valor, texto in (("normal", "Como una ventana más"), ("encima", "Siempre encima"),
                             ("escritorio", "Pegado al escritorio")):
            a = menu.addAction(texto, lambda v=valor: self.poner_capa(v))
            a.setCheckable(True)
            a.setChecked(capa == valor)
        menu.addSeparator()
        menu.addAction("Cerrar el widget", self.cerrar)
        menu.exec(donde)


# ------------------------------------------------------------ para el resto de Caudal

def widget_de(ctx):
    """El widget de esta aplicación (se crea la primera vez)."""
    w = getattr(ctx, "widget_reproductor", None)
    if w is None:
        w = WidgetReproductor(ctx)
        ctx.widget_reproductor = w
    return w


def esta_abierto(ctx):
    w = getattr(ctx, "widget_reproductor", None)
    try:
        return w is not None and w.isVisible()
    except RuntimeError:
        return False


def abrir(ctx):
    try:
        widget_de(ctx).abrir()
        return True
    except Exception:  # noqa: BLE001 - si no se puede, Caudal sigue como estaba
        _registrar("abrir")
        return False


def cerrar(ctx, recordar=True):
    w = getattr(ctx, "widget_reproductor", None)
    if w is None:
        if recordar:
            try:
                ctx.ajustes["widget_abierto"] = False
                ctx.ajustes.guardar()
            except Exception:  # noqa: BLE001
                pass
        return
    try:
        w.cerrar(recordar=recordar)
    except Exception:  # noqa: BLE001
        _registrar("cerrar")


def alternar(ctx):
    if esta_abierto(ctx):
        cerrar(ctx)
    else:
        abrir(ctx)


def abrir_si_estaba(ctx):
    """Al arrancar Caudal: si la persona lo dejó abierto, vuelve a aparecer donde estaba."""
    try:
        if ctx.ajustes["widget_abierto"]:
            abrir(ctx)
    except Exception:  # noqa: BLE001
        _registrar("arranque")

