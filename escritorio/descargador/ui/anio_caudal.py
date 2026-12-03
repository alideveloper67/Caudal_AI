# -*- coding: utf-8 -*-
"""«Tu año en Caudal»: tu año contado como una historia, capítulo a capítulo.

Para todos: minutos, el año mes a mes, tus canciones y artistas, la canción de cada estación, tu racha, tu día,
tu tipo de oyente y, si la nube lo tiene, «El año de Caudal». Los donadores ven además sus horas, su primera
escucha, sus descubrimientos, la canción que más repitieron en un día, cómo cambió su ánimo y «Tu año
mezclado», con un acabado dorado discreto y la opción de guardarlo en video.

Se pasa con un clic (o con las flechas), avanza solo como las historias y se pausa manteniendo pulsado. Cada
capítulo se guarda como imagen vertical (1080×1920) o cuadrada (1080×1080). El dibujo está en
`anio_caudal_pintor`; las cuentas, en `resumen_anual`."""

import os
import re
import threading

from PySide6.QtCore import QElapsedTimer, QEvent, QObject, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QFont, QFontMetricsF, QPainter, QPen
from PySide6.QtWidgets import (QApplication, QDialog, QFrame, QHBoxLayout, QLabel, QPushButton, QVBoxLayout,
                               QWidget)

from .. import resumen_anual as RA
from .. import resumen_comunidad as RC
from ..hilos import en_segundo_plano
from . import anio_caudal_pintor as AP
from .letra_viva import carpeta_imagenes

W, H = 1080, 1920


# ---------------------------------------------------------------- piezas que usa también la tarjeta semanal

def _fuente(px, peso=QFont.Bold):
    f = QFont("Segoe UI")
    f.setPixelSize(int(px))
    f.setWeight(peso)
    return f


def _texto(p, rect, texto, px, peso, color, alinear=Qt.AlignLeft):
    """Una línea de texto dentro de `rect`, con puntos suspensivos si no cabe."""
    f = _fuente(px, peso)
    p.setFont(f)
    p.setPen(color)
    corto = QFontMetricsF(f).elidedText(str(texto), Qt.ElideRight, rect.width())
    p.drawText(rect, int(alinear) | Qt.AlignVCenter, corto)


def _tarjeta(p, rect):
    p.setPen(QPen(QColor(255, 255, 255, 50), 2))
    p.setBrush(QColor(255, 255, 255, 22))
    p.drawRoundedRect(rect, 44, 44)


def difuminar(img, factor=22):
    """La imagen borrosa (para vistas previas bloqueadas): se reduce y se estira, sin efectos pesados."""
    chica = img.scaled(max(1, img.width() // factor), max(1, img.height() // factor), Qt.IgnoreAspectRatio,
                       Qt.SmoothTransformation)
    return chica.scaled(img.width(), img.height(), Qt.IgnoreAspectRatio, Qt.SmoothTransformation)


def crear_imagen_anio(res, usuario="", donador=False):
    """El cierre del año (todo en una tarjeta) como QImage 1080×1920."""
    return AP.crear_tarjeta(AP.PintorAnio(res, donador, usuario), "cierre", "historia")


def _nombre_archivo(anio, cap="", formato=""):
    base = f"Tu-anio-en-Caudal-{anio}" + (f"-{cap}" if cap else "") + (f"-{formato}" if formato else "")
    return re.sub(r"[^0-9A-Za-z_-]+", "", base) or "anio-caudal"


def _ruta_libre(carpeta, nombre, ext):
    ruta = os.path.join(carpeta, f"{nombre}.{ext}")
    n = 2
    while os.path.exists(ruta):
        ruta = os.path.join(carpeta, f"{nombre} ({n}).{ext}")
        n += 1
    return ruta


def carpeta_videos():
    base = os.path.join(os.path.expanduser("~"), "Videos")
    try:
        from PySide6.QtCore import QStandardPaths
        base = QStandardPaths.writableLocation(QStandardPaths.MoviesLocation) or base
    except Exception:  # noqa: BLE001
        pass
    ruta = os.path.join(base, "Caudal")
    os.makedirs(ruta, exist_ok=True)
    return ruta


def _quieto(ctx):
    """¿Sin animaciones? (modo ligero / quitar animaciones, si la app los tiene)."""
    aj = getattr(ctx, "ajustes", None)
    if aj is None:
        return False
    for clave in ("quitar_animaciones", "modo_ligero"):
        try:
            if aj[clave]:
                return True
        except Exception:  # noqa: BLE001
            pass
    return False


def _es_donador(ctx):
    g = getattr(ctx, "premium", None)
    return bool(g is not None and g.premium)


# ---------------------------------------------------------------- la historia

class HistoriaAnio(QWidget):
    """Los capítulos como historias: barras de progreso arriba, avanza solo, clic a la derecha para seguir y a
    la izquierda para volver, mantener pulsado para pausar."""

    cambio = Signal(int)
    DURACION_MS = 6500
    ENTRADA_MS = 1150
    MANTENER_MS = 260
    ESCALA = 0.95                       # 360×640 → 342×608 en pantalla

    def __init__(self, padre=None, quieto=False):
        super().__init__(padre)
        self.setFixedSize(int(AP.ANCHO * self.ESCALA), int(AP.ALTO_HISTORIA * self.ESCALA))
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.StrongFocus)
        self.setAccessibleName("Tu año en Caudal")
        self.quieto = bool(quieto)
        self.pintor = None
        self.caps = []
        self.i = 0
        self.pausado = False
        self._sostenido = False
        self.reloj = QElapsedTimer()
        self.reloj.start()
        self._inicio = 0                 # cuándo empezó el capítulo actual (ms del reloj)
        self._pausa_desde = None
        self._apretado = None
        self.timer = QTimer(self)
        self.timer.setInterval(16)
        self.timer.timeout.connect(self._tic)

    # --- datos

    def poner(self, pintor, caps, i=0):
        self.pintor = pintor
        self.caps = list(caps)
        self.i = max(0, min(i, len(self.caps) - 1)) if self.caps else 0
        self._reiniciar()

    def cambiar_capitulos(self, caps):
        """Cambia la lista (llegó «El año de Caudal», o cambió el donador) sin perder dónde estabas."""
        actual = self.caps[self.i] if self.caps else None
        self.caps = list(caps)
        self.i = self.caps.index(actual) if actual in self.caps else min(self.i, max(0, len(self.caps) - 1))
        self.update()

    def actual(self):
        return self.caps[self.i] if self.caps else None

    # --- tiempo

    def _ahora(self):
        return self.reloj.elapsed()

    def _reiniciar(self):
        self._inicio = self._ahora()
        self._pausa_desde = self._ahora() if self.pausado else None
        self._ajustar_timer()
        self.update()
        self.cambio.emit(self.i)

    def transcurrido(self):
        fin = self._pausa_desde if self._pausa_desde is not None else self._ahora()
        return max(0, fin - self._inicio)

    def progreso(self):
        """(entrada 0..1, avance del capítulo 0..1)."""
        if self.quieto:
            return 1.0, 1.0
        ms = self.transcurrido()
        return min(1.0, ms / self.ENTRADA_MS), min(1.0, ms / self.DURACION_MS)

    def pausar(self, si=True):
        if si == self.pausado:
            return
        self.pausado = si
        if si:
            self._pausa_desde = self._ahora()
        elif self._pausa_desde is not None:
            self._inicio += self._ahora() - self._pausa_desde
            self._pausa_desde = None
        self._ajustar_timer()
        self.update()

    def _ajustar_timer(self):
        if self.quieto or not self.caps or not self.isVisible():
            self.timer.stop()
            return
        if not self.timer.isActive():
            self.timer.start()

    def _tic(self):
        if not self.caps or self.quieto:
            return
        if not self.pausado and self.transcurrido() >= self.DURACION_MS and self.i < len(self.caps) - 1:
            self.ir(self.i + 1)
            return
        entrada, avance = self.progreso()
        # quieta y con la barra llena (último capítulo o en pausa), basta con 20 cuadros por segundo
        self.timer.setInterval(16 if (entrada < 1.0 or (avance < 1.0 and not self.pausado)) else 50)
        self.update()

    # --- navegación

    def ir(self, i):
        if not self.caps:
            return
        i = max(0, min(len(self.caps) - 1, i))
        if i == self.i:
            self._reiniciar()
            return
        self.i = i
        self._reiniciar()

    def siguiente(self):
        self.ir(self.i + 1)

    def previa(self):
        self.ir(self.i - 1)

    def showEvent(self, e):
        super().showEvent(e)
        self._ajustar_timer()

    def hideEvent(self, e):
        super().hideEvent(e)
        self.timer.stop()

    def mousePressEvent(self, e):
        if e.button() != Qt.LeftButton:
            return
        self._apretado = (self._ahora(), e.position().x())
        if not self.pausado:
            self._sostenido = True
            QTimer.singleShot(self.MANTENER_MS, self._pausa_por_mantener)

    def _pausa_por_mantener(self):
        if self._apretado is not None and self._sostenido:
            self.pausar(True)

    def mouseReleaseEvent(self, e):
        if e.button() != Qt.LeftButton or self._apretado is None:
            return
        t0, x = self._apretado
        self._apretado = None
        largo = self._ahora() - t0 >= self.MANTENER_MS
        if self._sostenido:
            self._sostenido = False
            if largo:
                self.pausar(False)              # soltar después de mantener: sigue donde estaba
                return
        if x < self.width() * 0.3:
            self.previa()
        else:
            self.siguiente()

    def event(self, e):
        # las flechas sueltas son atajos de la ventana: con el foco aquí, pasan los capítulos
        if (e.type() == QEvent.ShortcutOverride and e.key() in (Qt.Key_Left, Qt.Key_Right, Qt.Key_Space)
                and not e.modifiers()):
            e.accept()
            return True
        return super().event(e)

    def keyPressEvent(self, e):
        if e.key() == Qt.Key_Right:
            self.siguiente()
        elif e.key() == Qt.Key_Left:
            self.previa()
        elif e.key() == Qt.Key_Space:
            self.pausar(not self.pausado)
        else:
            super().keyPressEvent(e)

    # --- pintado

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        p.scale(self.ESCALA, self.ESCALA)
        if self.pintor is None or not self.caps:
            p.fillRect(QRectF(0, 0, AP.ANCHO, AP.ALTO_HISTORIA), AP.BASE)
            p.end()
            return
        entrada, avance = self.progreso()
        reloj = 0.0 if self.quieto else self._ahora() / 1000.0
        self.pintor.pintar(p, self.caps[self.i], AP.ALTO_HISTORIA, entrada, reloj)
        # barras de las historias
        n = len(self.caps)
        x0, x1, y = 18.0, AP.ANCHO - 18.0, 12.5         # dentro del filo dorado (que pasa por y=8)
        hueco = 3.0
        ancho = (x1 - x0 - hueco * (n - 1)) / n
        p.setPen(Qt.NoPen)
        for k in range(n):
            caja = QRectF(x0 + k * (ancho + hueco), y, ancho, 2.4)
            p.setBrush(QColor(255, 255, 255, 60))
            p.drawRoundedRect(caja, 1.2, 1.2)
            lleno = 1.0 if k < self.i else (avance if k == self.i else 0.0)
            if lleno > 0:
                p.setBrush(QColor(255, 255, 255, 230))
                p.drawRoundedRect(QRectF(caja.left(), caja.top(), caja.width() * lleno, caja.height()), 1.2, 1.2)
        if self.pausado and not self.quieto:
            p.setBrush(QColor(0, 0, 0, 90))
            p.drawRoundedRect(QRectF(AP.ANCHO / 2 - 26, AP.ALTO_HISTORIA / 2 - 26, 52, 52), 26, 26)
            p.setBrush(QColor(255, 255, 255, 220))
            p.drawRoundedRect(QRectF(AP.ANCHO / 2 - 10, AP.ALTO_HISTORIA / 2 - 11, 6, 22), 2, 2)
            p.drawRoundedRect(QRectF(AP.ANCHO / 2 + 4, AP.ALTO_HISTORIA / 2 - 11, 6, 22), 2, 2)
        p.end()


class _Avance(QObject):
    """Para contar el avance del video desde el hilo que lo dibuja."""
    paso = Signal(float)


# ---------------------------------------------------------------- el cuadro

class DialogoAnio(QDialog):
    def __init__(self, ctx, padre=None, anio=None):
        super().__init__(padre)
        self.ctx = ctx
        self.anio = anio
        self.res = None
        self.comunidad = None
        self.portadas = AP.Portadas(self._repintar)
        self.pintor = None
        self._cancelar_video = threading.Event()
        self._haciendo_video = False
        self.ultimo_video = None
        self.setWindowTitle("Tu año en Caudal")
        fila = QHBoxLayout(self)
        fila.setContentsMargins(18, 18, 18, 18)
        fila.setSpacing(20)
        self.historia = HistoriaAnio(self, quieto=_quieto(ctx))
        self.historia.cambio.connect(self._al_cambiar)
        fila.addWidget(self.historia, 0, Qt.AlignTop)

        lado = QVBoxLayout()
        lado.setSpacing(10)
        t = QLabel("Tu año en Caudal")
        t.setObjectName("titulo_seccion")
        lado.addWidget(t)
        self.estado = QLabel("Calculando tu año…")
        self.estado.setObjectName("secundario")
        self.estado.setWordWrap(True)
        lado.addWidget(self.estado)
        self.et_capitulo = QLabel("")
        self.et_capitulo.setObjectName("secundario")
        lado.addWidget(self.et_capitulo)

        # lo propio de algunos capítulos: la mezcla y «El año de Caudal»
        self.caja_mezcla = QFrame()
        v = QVBoxLayout(self.caja_mezcla)
        v.setContentsMargins(0, 4, 0, 4)
        self.bt_mezclar = QPushButton("Mezclar mi año")
        self.bt_mezclar.setObjectName("principal")
        self.bt_mezclar.clicked.connect(self._mezclar)
        v.addWidget(self.bt_mezclar)
        ayuda = QLabel("Tu top 25 pasa al Mezclador y el DJ arma una sesión continua.")
        ayuda.setObjectName("ayuda")
        ayuda.setWordWrap(True)
        v.addWidget(ayuda)
        lado.addWidget(self.caja_mezcla)

        self.caja_comunidad = QFrame()
        v = QVBoxLayout(self.caja_comunidad)
        v.setContentsMargins(0, 4, 0, 4)
        self.et_permiso = QLabel(RC.TEXTO_PERMISO)
        self.et_permiso.setObjectName("ayuda")
        self.et_permiso.setWordWrap(True)
        v.addWidget(self.et_permiso)
        f = QHBoxLayout()
        self.bt_sumar = QPushButton("Sumar mi año")
        self.bt_sumar.setObjectName("principal")
        self.bt_sumar.clicked.connect(self._sumar_mi_anio)
        self.bt_no_sumar = QPushButton("Ahora no")
        self.bt_no_sumar.setObjectName("contorno")
        self.bt_no_sumar.clicked.connect(lambda: (RC.guardar_eleccion(False), self._pintar_lado()))
        f.addWidget(self.bt_sumar)
        f.addWidget(self.bt_no_sumar)
        f.addStretch(1)
        v.addLayout(f)
        self.bt_dejar = QPushButton("Dejar de compartir mi año")
        self.bt_dejar.setObjectName("contorno")
        self.bt_dejar.clicked.connect(self._dejar_de_compartir)
        v.addWidget(self.bt_dejar, 0, Qt.AlignLeft)
        lado.addWidget(self.caja_comunidad)

        lado.addStretch(1)
        compartir = QLabel("Compartir este capítulo")
        compartir.setObjectName("secundario")
        lado.addWidget(compartir)
        self.bt_guardar = QPushButton("Guardar para historias  (vertical)")
        self.bt_guardar.clicked.connect(lambda: self._guardar("historia"))
        self.bt_cuadrada = QPushButton("Guardar cuadrada")
        self.bt_cuadrada.setObjectName("contorno")
        self.bt_cuadrada.clicked.connect(lambda: self._guardar("cuadrada"))
        self.bt_copiar = QPushButton("Copiar imagen")
        self.bt_copiar.setObjectName("contorno")
        self.bt_copiar.clicked.connect(self._copiar)
        self.bt_video = QPushButton("Guardar en video")
        self.bt_video.clicked.connect(self._video)
        for b in (self.bt_guardar, self.bt_cuadrada, self.bt_copiar, self.bt_video):
            b.setCursor(Qt.PointingHandCursor)
            lado.addWidget(b)
        self.et_donar = QLabel("Los donadores ven 6 capítulos más, con un acabado dorado, y lo guardan en video.")
        self.et_donar.setObjectName("ayuda")
        self.et_donar.setWordWrap(True)
        lado.addWidget(self.et_donar)
        from .donar import boton_donar
        self.bt_donar = boton_donar(texto="Donar aquí")
        lado.addWidget(self.bt_donar, 0, Qt.AlignLeft)
        self.msg = QLabel("")
        self.msg.setObjectName("secundario")
        self.msg.setWordWrap(True)
        lado.addWidget(self.msg)
        cerrar = QPushButton("Cerrar")
        cerrar.setObjectName("contorno")
        cerrar.clicked.connect(self.accept)
        lado.addWidget(cerrar, 0, Qt.AlignRight)
        caja = QWidget()
        caja.setLayout(lado)
        caja.setFixedWidth(270)
        fila.addWidget(caja)

        self._avance = _Avance(self)
        self._avance.paso.connect(self._paso_video)
        g = getattr(ctx, "premium", None)
        if g is not None:
            try:
                g.cambiado.connect(self._cambio_donador)
            except Exception:  # noqa: BLE001
                pass
        self._pintar_lado()
        self._cargar()

    # --- datos

    def _region(self):
        try:
            return self.ctx.ajustes["region"] or RA.REGION_POR_DEFECTO
        except Exception:  # noqa: BLE001
            return RA.REGION_POR_DEFECTO

    def _cargar(self):
        col = self.ctx.coleccion
        region = self._region()
        anio = self.anio
        copiar = getattr(col, "copia_de_lectura", None)

        def leer():
            if copiar is not None:
                with copiar() as c:
                    return RA.leer(c, anio, None, region)
            return RA.leer(col, anio, None, region)
        en_segundo_plano(leer, ok=self._listo, error=self._fallo, dueno=self)

    def _usuario(self):
        return (getattr(self.ctx, "cuenta", None) or {}).get("usuario") or ""

    def _listo(self, res):
        self.res = res
        self.pintor = AP.PintorAnio(res, _es_donador(self.ctx), self._usuario(), None, self.portadas)
        for c in res.get("top_canciones") or []:
            self.portadas.pedir(c.get("miniatura"))
        for e in res.get("estaciones") or []:
            self.portadas.pedir(e["cancion"].get("miniatura"))
        for k in ("primera", "repetida_dia"):
            if res.get(k):
                self.portadas.pedir(res[k].get("miniatura"))
        for pista in (res.get("top_pistas") or [])[:9]:
            self.portadas.pedir(str(pista.get("miniatura") or ""))
        self.historia.poner(self.pintor, self.capitulos())
        self.historia.setFocus()
        self._pintar_lado()
        sesion = RC._sesion(self.ctx)
        if sesion is not None and res.get("hay_datos"):
            compartir = RC.eligio_compartir() is True
            en_segundo_plano(RC.leer_comunidad, sesion, res, compartir, ok=self._llego_comunidad,
                             error=lambda _e: None, dueno=self)

    def _fallo(self, _e):
        self.estado.setText("No se pudo leer tu historial. Vuelve a intentarlo en un momento.")

    def _llego_comunidad(self, datos):
        if not datos:
            return
        self.comunidad = datos
        if self.pintor is not None:
            self.pintor.comunidad = datos
        self.historia.cambiar_capitulos(self.capitulos())
        self._pintar_lado()

    def capitulos(self):
        return RA.capitulos_de(self.res, _es_donador(self.ctx), self.comunidad is not None)

    def _cambio_donador(self, *_a):
        if self.pintor is None:
            self._pintar_lado()
            return
        self.pintor.donador = _es_donador(self.ctx)
        self.historia.cambiar_capitulos(self.capitulos())
        self._pintar_lado()

    def _repintar(self):
        try:
            self.historia.update()
        except RuntimeError:
            pass

    # --- lado derecho

    def _al_cambiar(self, _i):
        self._pintar_lado()

    def _pintar_lado(self):
        res = self.res
        donador = _es_donador(self.ctx)
        hay = bool(res and res.get("hay_datos"))
        cap = self.historia.actual()
        if res is not None and not hay:
            self.estado.setText(f"Todavía hay pocas escuchas este año. Con unas {RA.MINIMO_ESCUCHAS} escuchas en "
                                f"{RA.MINIMO_DIAS} días distintos ya podemos contarte tu año.")
        elif hay:
            self.estado.setText("Haz clic para avanzar, a la izquierda para volver. Mantén pulsado para pausar.")
        if hay and cap:
            n = len(self.historia.caps)
            self.et_capitulo.setText(f"Capítulo {self.historia.i + 1} de {n} · {RA.NOMBRES_CAPITULO.get(cap, '')}")
        else:
            self.et_capitulo.setText("")
        self.caja_mezcla.setVisible(hay and cap == "mezcla" and donador)
        en_comunidad = hay and cap == "comunidad"
        eleccion = RC.eligio_compartir()
        self.caja_comunidad.setVisible(en_comunidad)
        self.et_permiso.setVisible(en_comunidad and eleccion is not True)
        self.bt_sumar.setVisible(en_comunidad and eleccion is not True)
        self.bt_no_sumar.setVisible(en_comunidad and eleccion is None)
        self.bt_dejar.setVisible(en_comunidad and eleccion is True)
        for b in (self.bt_guardar, self.bt_cuadrada, self.bt_copiar):
            b.setEnabled(hay)
        self.bt_video.setVisible(donador)
        self.bt_video.setEnabled(hay and not self._haciendo_video)
        self.et_donar.setVisible(hay and not donador)
        self.bt_donar.setVisible(hay and not donador)

    # --- acciones

    def tarjeta(self, formato="historia", cap=None):
        cap = cap or self.historia.actual()
        if self.pintor is None or not cap:
            return None
        return AP.crear_tarjeta(self.pintor, cap, formato)

    def _guardar(self, formato="historia"):
        img = self.tarjeta(formato)
        if img is None:
            return None
        ruta = _ruta_libre(carpeta_imagenes(), _nombre_archivo(self.res["anio"], self.historia.actual(), formato),
                           "png")
        img.save(ruta, "PNG")
        self.msg.setText("Guardada en Imágenes › Caudal.")
        return ruta

    def _copiar(self):
        img = self.tarjeta("historia")
        if img is None:
            return
        QApplication.clipboard().setImage(img)
        self.msg.setText("Copiada: pégala donde quieras.")

    def _mezclar(self):
        if not self.res or not _es_donador(self.ctx):
            return
        pistas = RA.pistas_para_mezcla(self.res)
        funcion = getattr(self.ctx, "mezclar_con_dj", None)
        if funcion is None:
            return
        if funcion(pistas, f"Tu año mezclado {self.res['anio']}", "suave", False):
            self.accept()

    def _sumar_mi_anio(self):
        RC.guardar_eleccion(True)
        self._pintar_lado()
        sesion = RC._sesion(self.ctx)
        if sesion is not None and self.res:
            self.msg.setText("Sumando tu año…")
            en_segundo_plano(RC.leer_comunidad, sesion, self.res, True, ok=self._sumado,
                             error=lambda _e: self.msg.setText("No se pudo sumar ahora. Se intentará otra vez."),
                             dueno=self)

    def _sumado(self, datos):
        self.msg.setText("Listo: tu año ya suma." if datos else "No se pudo sumar ahora. Se intentará otra vez.")
        if datos:
            self._llego_comunidad(datos)

    def _dejar_de_compartir(self):
        sesion = RC._sesion(self.ctx)
        anio = self.res["anio"] if self.res else None
        RC.guardar_eleccion(False)
        if self.comunidad is not None:
            self.comunidad["puestos"] = []
        self._pintar_lado()
        self.historia.update()
        self.msg.setText("Ya no compartes tu año. Se borra lo que habías sumado.")
        en_segundo_plano(RC.dejar_de_compartir, sesion, anio, ok=lambda _r: None, error=lambda _e: None, dueno=self)

    def _video(self):
        if self._haciendo_video:
            self._cancelar_video.set()
            return
        if not self.res or not _es_donador(self.ctx):
            return
        caps = RA.capitulos_video(self.capitulos())
        pintor = AP.PintorAnio(self.res, True, self._usuario(), self.comunidad, self.portadas)
        ruta = _ruta_libre(carpeta_videos(), _nombre_archivo(self.res["anio"]), "mp4")
        self._cancelar_video.clear()
        self._haciendo_video = True
        self.bt_video.setText("Cancelar video")
        self.msg.setText("Preparando tu video…")
        en_segundo_plano(AP.exportar_video, pintor, caps, ruta, avance=self._avance.paso.emit,
                         cancelado=self._cancelar_video.is_set, ok=self._video_listo, error=self._video_fallo,
                         dueno=self, lento=True)

    def _paso_video(self, x):
        if self._haciendo_video:
            self.msg.setText(f"Creando tu video… {int(x * 100)} %")

    def _video_listo(self, ruta):
        self._haciendo_video = False
        self.ultimo_video = ruta
        self.bt_video.setText("Guardar en video")
        self.msg.setText("Video guardado en Videos › Caudal.")
        self._pintar_lado()

    def _video_fallo(self, e):
        self._haciendo_video = False
        self.bt_video.setText("Guardar en video")
        self.msg.setText("Se canceló el video." if isinstance(e, AP.VideoCancelado) else f"No se pudo crear el video. {e}")
        self._pintar_lado()

    def done(self, r):
        self._cancelar_video.set()
        super().done(r)

    def keyPressEvent(self, e):
        if e.key() in (Qt.Key_Left, Qt.Key_Right, Qt.Key_Space):
            self.historia.keyPressEvent(e)
        else:
            super().keyPressEvent(e)


def abrir_anio(ctx, padre=None):
    DialogoAnio(ctx, padre).exec()
