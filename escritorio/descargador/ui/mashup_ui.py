# -*- coding: utf-8 -*-
"""Ventana «Mashup automático» (se abre desde el Mezclador).

1. Se elige de dónde salen las canciones: las del set, Tus me gusta o una lista.
2. Caudal enseña las parejas que mejor encajan («voz de X sobre la música de Y · 8A→8A · 124→126 BPM»), con su
   nota. Si a alguna canción le falta el ritmo o el tono, se mide aquí; cuánto canta cada candidata se estima con
   un trozo (unos segundos cada una, en segundo plano).
3. «Escuchar 20 s» hace una prueba corta; «Crear mashup» lo hace entero (separar las dos tarda ~25 s por
   canción la primera vez; luego queda en caché). Se puede cancelar.
4. El resultado se guarda en la carpeta «Mashups» (FLAC + MP3), entra en «En tu disco» como una canción más y se
   puede reproducir, guardar una copia, abrir la carpeta o compartir en la Comunidad (con la página de subir de
   siempre, ya rellenada).

    DialogoMashup(ctx, pistas_del_set, padre).exec()
"""

import os
import re
import shutil
from pathlib import Path

from PySide6.QtCore import QRectF, Qt, QUrl, Signal
from PySide6.QtGui import QColor, QDesktopServices, QFont, QImage, QLinearGradient, QPainter, QPen, \
    QRadialGradient
from PySide6.QtWidgets import (QComboBox, QDialog, QFileDialog, QFrame, QHBoxLayout, QLabel, QMessageBox,
                               QProgressBar, QPushButton, QScrollArea, QVBoxLayout, QWidget)

from .. import analisis_audio as aa
from .. import mashup as M
from . import iconos
from .componentes import formato_tiempo
from .estilos import C

MAX_CANCIONES = 40
MAX_ESTIMAR = 6            # cuántas candidatas a voz se escuchan (un trozo) para saber cuánto cantan


def _clave(p):
    return str((p or {}).get("clave") or "")


def _color_nota(puntos):
    if puntos >= 80:
        return C["exito"]
    if puntos >= 65:
        return C["acento"]
    return C["aviso"]


# ================================================================ carátula del mashup

def dibujar_portada(ruta, titulo_a, titulo_b, lado=600):
    """Carátula cuadrada para el mashup (la Comunidad pide una): dos discos que se cruzan, «MASHUP» y los dos
    títulos. Devuelve la ruta."""
    img = QImage(lado, lado, QImage.Format_ARGB32)
    img.fill(QColor("#0c0c10"))
    p = QPainter(img)
    p.setRenderHint(QPainter.Antialiasing, True)
    p.setRenderHint(QPainter.TextAntialiasing, True)
    fondo = QLinearGradient(0, 0, lado, lado)
    fondo.setColorAt(0.0, QColor(C["acento_bajo"]).darker(260))
    fondo.setColorAt(1.0, QColor("#07070a"))
    p.fillRect(0, 0, lado, lado, fondo)
    for cx, cy, color in ((0.40, 0.42, C["acento"]), (0.62, 0.50, C["acento_alto"])):
        g = QRadialGradient(cx * lado, cy * lado, lado * 0.30)
        c1 = QColor(color)
        c1.setAlpha(210)
        c2 = QColor(color)
        c2.setAlpha(0)
        g.setColorAt(0.0, c1)
        g.setColorAt(0.72, QColor(c1.red(), c1.green(), c1.blue(), 90))
        g.setColorAt(1.0, c2)
        p.setPen(Qt.NoPen)
        p.setBrush(g)
        p.drawEllipse(QRectF((cx - 0.30) * lado, (cy - 0.30) * lado, 0.60 * lado, 0.60 * lado))
        p.setPen(QPen(QColor(255, 255, 255, 40), 1.2))
        p.setBrush(Qt.NoBrush)
        for r in (0.10, 0.17, 0.24):
            p.drawEllipse(QRectF((cx - r) * lado, (cy - r) * lado, 2 * r * lado, 2 * r * lado))
    f = QFont("Segoe UI", int(lado * 0.034))
    f.setWeight(QFont.Weight.Black)
    f.setLetterSpacing(QFont.AbsoluteSpacing, lado * 0.012)
    p.setFont(f)
    p.setPen(QColor(255, 255, 255, 220))
    p.drawText(QRectF(0, lado * 0.06, lado, lado * 0.08), Qt.AlignCenter, "MASHUP")
    f2 = QFont("Segoe UI", int(lado * 0.042))
    f2.setWeight(QFont.Weight.Bold)
    p.setFont(f2)
    p.setPen(QColor("#ffffff"))
    caja = QRectF(lado * 0.08, lado * 0.74, lado * 0.84, lado * 0.09)
    p.drawText(caja, Qt.AlignCenter | Qt.TextSingleLine,
               p.fontMetrics().elidedText(titulo_a, Qt.ElideRight, int(caja.width())))
    f3 = QFont("Segoe UI", int(lado * 0.03))
    p.setFont(f3)
    p.setPen(QColor(255, 255, 255, 170))
    caja2 = QRectF(lado * 0.08, lado * 0.83, lado * 0.84, lado * 0.08)
    p.drawText(caja2, Qt.AlignCenter | Qt.TextSingleLine,
               p.fontMetrics().elidedText(f"× {titulo_b}", Qt.ElideRight, int(caja2.width())))
    p.end()
    img.save(str(ruta), "PNG")
    return str(ruta)


# ================================================================ una pareja

class TarjetaPar(QFrame):
    elegida = Signal(int)

    def __init__(self, indice, par, padre=None):
        super().__init__(padre)
        self.indice = indice
        self.par = par
        self.setObjectName("tarjeta_par")
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.StrongFocus)
        titulo, detalle = M.texto_par(par)
        self.setAccessibleName(f"{titulo}. {detalle}. Nota {par['puntos']:.0f} de 100")
        h = QHBoxLayout(self)
        h.setContentsMargins(14, 10, 14, 10)
        h.setSpacing(14)
        nota = QLabel(f"{par['puntos']:.0f}")
        nota.setFixedSize(44, 44)
        nota.setAlignment(Qt.AlignCenter)
        color = _color_nota(par["puntos"])
        nota.setStyleSheet(f"background:transparent;border:2px solid {color};border-radius:22px;"
                           f"color:{color};font-size:15px;font-weight:900;")
        nota.setToolTip("Nota de 0 a 100: tono, tempo, cuánto canta y si la música tiene sitio para la voz")
        h.addWidget(nota)
        v = QVBoxLayout()
        v.setSpacing(2)
        t = QLabel(titulo)
        t.setWordWrap(True)
        t.setStyleSheet("background:transparent;font-size:13.5px;font-weight:700;")
        d = QLabel(detalle)
        d.setWordWrap(True)
        d.setStyleSheet(f"background:transparent;color:{C['texto2']};font-size:12px;")
        v.addWidget(t)
        v.addWidget(d)
        h.addLayout(v, 1)
        self.setToolTip(self._por_que())
        self.poner_elegida(False)

    def _por_que(self):
        par = self.par
        tono = par["tono"]
        if tono["relacion"] == "desconocido":
            t = "Tono: sin medir (no se sabe si encaja)."
        else:
            nombres = {"misma": "la misma tonalidad", "relativa": "su relativa", "adyacente": "una vecina",
                       "impulso": "un salto con energía", "diagonal": "una diagonal", "choca": "una que choca"}
            t = f"Tono: la voz queda en {nombres.get(tono['relacion'], tono['relacion'])} de la música."
            if tono["semitonos"]:
                t += f" Se mueve {abs(tono['semitonos'])} semitono(s) sin cambiar la velocidad."
        tempo = par["tempo"]
        tt = f"Tempo: la voz se estira un {tempo['dif'] * 100:.1f} % para ir al de la música."
        voz = ("Voz: aún sin medir." if par.get("voz") is None
               else f"Voz: canta en el {int(round(par['voz'] * 100))} % de la canción.")
        return "\n".join((t, tt, voz))

    def poner_elegida(self, si):
        self.elegida_ahora = si
        borde = C["acento"] if si else C["borde"]
        fondo = C["superficie2"] if si else C["superficie"]
        self.setStyleSheet(f"QFrame#tarjeta_par{{background:{fondo};border:1.5px solid {borde};"
                           "border-radius:14px;}"
                           f"QFrame#tarjeta_par:hover{{border-color:{C['acento_alto']};}}"
                           f"QFrame#tarjeta_par:focus{{border:2px solid {C['acento']};}}")

    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton:
            self.elegida.emit(self.indice)
        super().mousePressEvent(e)

    def keyPressEvent(self, e):
        if e.key() in (Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space):
            self.elegida.emit(self.indice)
            return
        super().keyPressEvent(e)


# ================================================================ la ventana

class DialogoMashup(QDialog):
    progreso = Signal(float, str)
    terminado = Signal(object, object, bool)          # resultado, error, ¿prueba?
    voz_lista = Signal(str, object)                   # clave, parte cantada (o None)

    def __init__(self, ctx, pistas_set=(), padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.pistas_set = [p for p in pistas_set if _clave(p)]
        self.pistas = []
        self.analisis = {}
        self.voces = {}
        self.pares = []
        self.elegido = None
        self.tarjetas = []
        self.tarea = None
        self._cola_analisis = []
        self._analizando = None
        self._cola_voz = []
        self._probadas = set()
        self._midiendo_voz = None
        self.resultado = None
        self.pista_resultado = None
        self.setWindowTitle("Mashup automático")
        self.setMinimumSize(760, 640)
        self.resize(860, 760)
        self.progreso.connect(self._al_progreso)
        self.terminado.connect(self._al_terminar)
        self.voz_lista.connect(self._voz_medida)
        self._construir()
        self._llenar_fuentes()
        self._cambio_fuente()

    @property
    def col(self):
        return self.ctx.coleccion

    # ------------------------------------------------------------ construcción

    def _construir(self):
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(12)
        cab = QHBoxLayout()
        cab.setSpacing(12)
        icono = QLabel()
        icono.setPixmap(iconos.icono("letras", 30, C["acento"]).pixmap(30, 30))
        icono.setStyleSheet("background:transparent;")
        cab.addWidget(icono, 0, Qt.AlignTop)
        tv = QVBoxLayout()
        tv.setSpacing(2)
        t = QLabel("Mashup automático")
        t.setStyleSheet("font-size:21px;font-weight:900;background:transparent;")
        sub = QLabel("La voz de una canción sobre la música de otra. Caudal busca las parejas que encajan en tono "
                     "y tempo, separa la voz y la coloca a compás.")
        sub.setWordWrap(True)
        sub.setObjectName("secundario")
        tv.addWidget(t)
        tv.addWidget(sub)
        cab.addLayout(tv, 1)
        v.addLayout(cab)

        fila = QHBoxLayout()
        fila.setSpacing(10)
        et = QLabel("Canciones de")
        et.setStyleSheet("font-size:13px;font-weight:700;background:transparent;")
        fila.addWidget(et)
        self.c_fuente = QComboBox()
        self.c_fuente.setMinimumWidth(280)
        self.c_fuente.setAccessibleName("De dónde salen las canciones")
        self.c_fuente.currentIndexChanged.connect(lambda _i: self._cambio_fuente())
        fila.addWidget(self.c_fuente, 1)
        self.bt_medir = QPushButton("Medir ritmo y tono")
        self.bt_medir.setObjectName("contorno")
        self.bt_medir.setCursor(Qt.PointingHandCursor)
        self.bt_medir.setToolTip("Escucha las canciones a las que aún les falta el ritmo o el tono")
        self.bt_medir.clicked.connect(self._medir_faltan)
        fila.addWidget(self.bt_medir)
        v.addLayout(fila)

        self.et_estado = QLabel("")
        self.et_estado.setWordWrap(True)
        self.et_estado.setObjectName("secundario")
        self.et_estado.setAccessibleName("Estado de la búsqueda de parejas")
        v.addWidget(self.et_estado)

        self.area = QScrollArea()
        self.area.setWidgetResizable(True)
        self.area.setFrameShape(QFrame.NoFrame)
        self.area.setStyleSheet("QScrollArea{background:transparent;border:none;}")
        self.lienzo = QWidget()
        self.lienzo.setObjectName("lienzo_pares")
        self.lienzo.setStyleSheet("QWidget#lienzo_pares{background:transparent;}")
        self.v_pares = QVBoxLayout(self.lienzo)
        self.v_pares.setContentsMargins(0, 0, 6, 0)
        self.v_pares.setSpacing(8)
        self.area.setWidget(self.lienzo)
        self.area.viewport().setStyleSheet("background:transparent;")
        v.addWidget(self.area, 1)

        # ---- trabajo en marcha
        self.caja_trabajo = QFrame()
        self.caja_trabajo.setObjectName("caja_trabajo")
        self.caja_trabajo.setStyleSheet(f"QFrame#caja_trabajo{{background:{C['superficie']};border-radius:12px;}}"
                                        "QFrame#caja_trabajo QLabel{background:transparent;}")
        vt = QVBoxLayout(self.caja_trabajo)
        vt.setContentsMargins(16, 12, 12, 12)
        vt.setSpacing(8)
        ft = QHBoxLayout()
        self.et_trabajo = QLabel("")
        self.et_trabajo.setStyleSheet("font-size:12.5px;font-weight:600;")
        self.et_trabajo.setWordWrap(True)
        ft.addWidget(self.et_trabajo, 1)
        self.bt_cancelar = QPushButton("Cancelar")
        self.bt_cancelar.setCursor(Qt.PointingHandCursor)
        self.bt_cancelar.clicked.connect(self.cancelar)
        ft.addWidget(self.bt_cancelar)
        vt.addLayout(ft)
        self.barra = QProgressBar()
        self.barra.setRange(0, 1000)
        self.barra.setTextVisible(False)
        self.barra.setFixedHeight(6)
        self.barra.setAccessibleName("Progreso del mashup")
        vt.addWidget(self.barra)
        self.caja_trabajo.hide()
        v.addWidget(self.caja_trabajo)

        # ---- resultado
        self.caja_resultado = QFrame()
        self.caja_resultado.setObjectName("caja_resultado")
        self.caja_resultado.setStyleSheet(
            f"QFrame#caja_resultado{{background:{C['superficie']};border-radius:14px;"
            f"border:1.5px solid {C['exito']};}}QFrame#caja_resultado QLabel{{background:transparent;}}")
        hr = QHBoxLayout(self.caja_resultado)
        hr.setContentsMargins(14, 12, 14, 12)
        hr.setSpacing(14)
        self.portada_res = QLabel()
        self.portada_res.setFixedSize(72, 72)
        hr.addWidget(self.portada_res)
        vr = QVBoxLayout()
        vr.setSpacing(3)
        self.et_res_titulo = QLabel("")
        self.et_res_titulo.setWordWrap(True)
        self.et_res_titulo.setStyleSheet("font-size:14px;font-weight:800;")
        self.et_res_detalle = QLabel("")
        self.et_res_detalle.setWordWrap(True)
        self.et_res_detalle.setStyleSheet(f"color:{C['texto2']};font-size:12px;")
        vr.addWidget(self.et_res_titulo)
        vr.addWidget(self.et_res_detalle)
        br = QHBoxLayout()
        br.setSpacing(8)
        self.bt_res_play = self._boton("  Reproducir", "principal", "reproducir", self._reproducir_resultado)
        self.bt_res_guardar = self._boton("  Guardar una copia…", "contorno", "descargar", self._guardar_copia)
        self.bt_res_compartir = self._boton("  Compartir", "contorno", "compartir", self._compartir)
        self.bt_res_compartir.setToolTip("Súbelo a la Comunidad de Caudal (con la página de subir música)")
        self.bt_res_compartir.setAccessibleName("Compartir en la Comunidad")
        self.bt_res_carpeta = self._boton("  Abrir carpeta", "contorno", "carpeta", self._abrir_carpeta)
        for b in (self.bt_res_play, self.bt_res_guardar, self.bt_res_compartir, self.bt_res_carpeta):
            br.addWidget(b)
        br.addStretch(1)
        vr.addLayout(br)
        hr.addLayout(vr, 1)
        self.caja_resultado.hide()
        v.addWidget(self.caja_resultado)

        # ---- pie
        pie = QHBoxLayout()
        pie.setSpacing(10)
        self.et_pie = QLabel("Elige una pareja.")
        self.et_pie.setObjectName("ayuda")
        self.et_pie.setWordWrap(True)
        pie.addWidget(self.et_pie, 1)
        self.bt_cerrar = QPushButton("Cerrar")
        self.bt_cerrar.setCursor(Qt.PointingHandCursor)
        self.bt_cerrar.clicked.connect(self.reject)
        self.bt_previa = self._boton("  Escuchar 20 s", "contorno", "reproducir", lambda: self.empezar(previa=True))
        self.bt_previa.setToolTip("Hace una prueba corta justo donde entra la voz")
        self.bt_crear = self._boton("  Crear mashup", "principal", "letras", lambda: self.empezar(previa=False))
        pie.addWidget(self.bt_cerrar)
        pie.addWidget(self.bt_previa)
        pie.addWidget(self.bt_crear)
        v.addLayout(pie)
        self._botones()

    def _boton(self, texto, estilo, icono, al_pulsar):
        b = QPushButton(texto)
        b.setObjectName(estilo)
        b.setCursor(Qt.PointingHandCursor)
        b.setIcon(iconos.icono(icono, 15, C["acento_texto"] if estilo == "principal" else C["texto"]))
        b.clicked.connect(al_pulsar)
        return b

    # ------------------------------------------------------------ de dónde salen las canciones

    def _llenar_fuentes(self):
        self.c_fuente.blockSignals(True)
        self.c_fuente.clear()
        if len(self.pistas_set) >= 2:
            self.c_fuente.addItem(f"El set del Mezclador ({len(self.pistas_set)})", "set")
        self.c_fuente.addItem("Tus me gusta", "gusta")
        try:
            listas = self.col.listas()
        except Exception:  # noqa: BLE001
            listas = []
        for l in listas[:30]:
            self.c_fuente.addItem(f"Lista: {l['nombre']} ({l['n']})", f"lista:{l['id']}")
        self.c_fuente.blockSignals(False)

    def _pistas_de_fuente(self, dato):
        if dato == "set":
            return list(self.pistas_set)
        if dato == "gusta":
            return list(self.col.lista_me_gusta(limite=MAX_CANCIONES * 3))
        if dato and dato.startswith("lista:"):
            try:
                return list(self.col.pistas_de_lista(int(dato.split(":", 1)[1])))
            except (ValueError, TypeError):
                return []
        return []

    def _cambio_fuente(self):
        if self.trabajando():
            return
        pistas = [p for p in self._pistas_de_fuente(self.c_fuente.currentData()) if _clave(p)]
        vistos, salida = set(), []
        for p in pistas:
            if _clave(p) not in vistos:
                vistos.add(_clave(p))
                salida.append(dict(p))
        self.pistas = salida[:MAX_CANCIONES]
        self._cola_analisis = []
        self._cola_voz = []
        self._cargar_analisis()
        self.elegido = None
        self._clasificar()

    def _cargar_analisis(self):
        self.analisis = {}
        for p in self.pistas:
            a = aa.analisis_guardado(self.col, p)
            if a:
                self.analisis[_clave(p)] = a
        self.voces = M.leer_voces(self.col)

    def _faltan(self):
        return [p for p in self.pistas
                if not (self.analisis.get(_clave(p)) or {}).get("bpm")
                or aa.necesita_analisis(self.analisis.get(_clave(p)))]

    # ------------------------------------------------------------ parejas

    def _clasificar(self):
        claves_antes = None
        if self.elegido is not None and self.elegido < len(self.pares):
            p = self.pares[self.elegido]
            claves_antes = (_clave(p["a"]), _clave(p["b"]))
        listos = {k: a for k, a in self.analisis.items() if float(a.get("bpm") or 0) > 0}
        self.pares = M.mejores_pares(self.pistas, listos, self.voces, maximo=8)
        self.elegido = None
        if claves_antes:
            for i, p in enumerate(self.pares):
                if (_clave(p["a"]), _clave(p["b"])) == claves_antes:
                    self.elegido = i
        self._pintar_pares()
        self._texto_estado()
        self._pedir_voces()

    def _pintar_pares(self):
        while self.v_pares.count():
            it = self.v_pares.takeAt(0)
            w = it.widget()
            if w is not None:
                w.hide()                 # que no se vea ni un instante junto a las nuevas
                w.setParent(None)
                w.deleteLater()
        self.tarjetas = []
        if not self.pares:
            vacio = QLabel(self._texto_sin_pares())
            vacio.setWordWrap(True)
            vacio.setAlignment(Qt.AlignCenter)
            vacio.setStyleSheet(f"background:{C['superficie']};border-radius:14px;color:{C['texto2']};"
                                "padding:28px 22px;font-size:13px;")
            self.v_pares.addWidget(vacio)
        for i, par in enumerate(self.pares):
            t = TarjetaPar(i, par)
            t.elegida.connect(self._elegir)
            t.poner_elegida(i == self.elegido)
            self.tarjetas.append(t)
            self.v_pares.addWidget(t)
        self.v_pares.addStretch(1)
        self._botones()

    def _texto_sin_pares(self):
        n = len(self.pistas)
        if n < 2:
            return "Hacen falta al menos dos canciones. Elige otra fuente o añade canciones al set."
        con = sum(1 for p in self.pistas if (self.analisis.get(_clave(p)) or {}).get("bpm"))
        if con < 2:
            return ("Aún no se sabe el ritmo ni el tono de estas canciones. Pulsa «Medir ritmo y tono»: "
                    "Caudal las escucha una a una (con la canción descargada es más rápido).")
        return ("Ninguna pareja encaja: los tempos están a más de un 8 % o los tonos chocan incluso moviendo la "
                "voz dos semitonos. Prueba con otra lista o con más canciones.")

    def _texto_estado(self):
        n = len(self.pistas)
        faltan = self._faltan()
        partes = [f"{n} {'canción' if n == 1 else 'canciones'}"]
        if self._analizando is not None:
            partes.append(f"midiendo el ritmo y el tono de «{self._analizando.get('titulo') or 'Sin título'}»… "
                          f"(faltan {len(self._cola_analisis) + 1})")
        elif faltan:
            partes.append(f"a {len(faltan)} les falta medir el ritmo o el tono")
        if self._midiendo_voz is not None:
            partes.append(f"escuchando cuánto canta «{self._midiendo_voz.get('titulo') or 'Sin título'}»…")
        if self.pares:
            partes.append(f"{len(self.pares)} {'pareja' if len(self.pares) == 1 else 'parejas'} que encajan")
        self.et_estado.setText(" · ".join(partes))
        self.bt_medir.setVisible(bool(faltan) and self._analizando is None)
        self.bt_medir.setText(f"Medir ritmo y tono ({len(faltan)})")

    def _elegir(self, i):
        if self.trabajando():
            return
        self.elegido = i
        for j, t in enumerate(self.tarjetas):
            t.poner_elegida(j == i)
        self._botones()

    def par_elegido(self):
        if self.elegido is None or self.elegido >= len(self.pares):
            return None
        return self.pares[self.elegido]

    def _botones(self):
        ocupado = self.trabajando()
        hay = self.par_elegido() is not None
        self.bt_previa.setEnabled(hay and not ocupado)
        self.bt_crear.setEnabled(hay and not ocupado)
        self.c_fuente.setEnabled(not ocupado)
        if ocupado:
            return
        if hay:
            t = M.explicacion(self.par_elegido())
            self.et_pie.setText(t[:1].upper() + t[1:])           # no .capitalize(): bajaría «8B» y «BPM»
        elif self.pares:
            self.et_pie.setText("Elige una pareja para escucharla o crear el mashup.")
        else:
            self.et_pie.setText("")

    # ------------------------------------------------------------ medir ritmo y tono

    def _medir_faltan(self):
        self._cola_analisis = list(self._faltan())
        self._siguiente_analisis()

    def _siguiente_analisis(self):
        from ..hilos import en_segundo_plano
        if self._analizando is not None:
            return
        if not self._cola_analisis:
            self._texto_estado()
            return
        p = self._cola_analisis.pop(0)
        self._analizando = p
        self._texto_estado()
        fuente = aa.fuente_local(self.col, p)
        fijo = aa.bpm_manual(self.analisis.get(_clave(p)))
        en_segundo_plano(aa.analizar_en_hilo, fuente, dict(p), self.ctx.ajustes, None, fijo,
                         ok=lambda datos, p=p: self._analisis_listo(p, datos),
                         error=lambda _e, p=p: self._analisis_listo(p, None), dueno=self)

    def _analisis_listo(self, pista, datos):
        try:
            self._analizando = None
            if datos:
                aa.guardar_analisis(self.col, pista, datos)
                self.analisis[_clave(pista)] = aa.analisis_guardado(self.col, pista)
            self._clasificar()
            self._siguiente_analisis()
        except RuntimeError:
            pass

    # ------------------------------------------------------------ cuánto canta cada candidata

    def _pedir_voces(self):
        """Escucha un trozo de las candidatas a voz que aún no se midieron (las de las parejas que se ven)."""
        for par in self.pares:
            k = _clave(par["a"])
            if k in self.voces or k in self._probadas or any(_clave(p) == k for p in self._cola_voz):
                continue
            if len(self._probadas) + len(self._cola_voz) >= MAX_ESTIMAR * 3:
                break
            self._cola_voz.append(par["a"])
        self._cola_voz = self._cola_voz[:MAX_ESTIMAR]
        self._siguiente_voz()

    def _siguiente_voz(self):
        import threading
        if self._midiendo_voz is not None or not self._cola_voz or self.trabajando():
            return
        p = self._cola_voz.pop(0)
        self._probadas.add(_clave(p))
        self._midiendo_voz = p
        self._texto_estado()
        fuente = aa.fuente_local(self.col, p) or {}
        an = self.analisis.get(_clave(p))
        ajustes = self.ctx.ajustes
        senal = self.voz_lista

        def trabajo():
            from .. import separacion
            valor = None
            try:
                origen, cab = separacion._origen_de({**dict(p), **fuente}, None, ajustes)
                valor = M.estimar_voz_rapida(origen, an, cab)
            except Exception:  # noqa: BLE001 - sin fuente o sin red: la pareja sigue con «voz sin medir»
                valor = None
            try:
                senal.emit(_clave(p), valor)
            except RuntimeError:
                pass
        threading.Thread(target=trabajo, name="mashup-voz", daemon=True).start()

    def _voz_medida(self, clave, valor):
        self._midiendo_voz = None
        if valor is not None:
            M.guardar_voz(self.col, clave, valor, "trozo")
            self.voces[clave] = float(valor)
            if not self.trabajando():
                self._clasificar()
        self._texto_estado()
        self._siguiente_voz()

    # ------------------------------------------------------------ crear (o probar)

    def trabajando(self):
        return self.tarea is not None and self.tarea.activa

    def _pista_con_fuente(self, p):
        f = aa.fuente_local(self.col, p)
        return {**dict(p), **f} if f else dict(p)

    def empezar(self, previa=False):
        par = self.par_elegido()
        if par is None or self.trabajando():
            return
        a, b = par["a"], par["b"]
        an_a, an_b = self.analisis.get(_clave(a)), self.analisis.get(_clave(b))
        if not previa:
            self.caja_resultado.hide()
        self.caja_trabajo.show()
        self.barra.setValue(0)
        self.et_trabajo.setText("Preparando…")
        self.bt_cancelar.setEnabled(True)
        self._previa = previa
        self.tarea = M.Tarea(al_progreso=lambda f, t: self._emitir_progreso(f, t),
                             al_terminar=lambda r, e, pv=previa: self._emitir_fin(r, e, pv),
                             pista_a=self._pista_con_fuente(a), pista_b=self._pista_con_fuente(b),
                             an_a=an_a, an_b=an_b, par=par, previa=previa, ajustes=self.ctx.ajustes,
                             carpeta=M.carpeta_mashups(self.ctx.ajustes))
        self.tarea.empezar()
        self._botones()
        self.et_pie.setText("Escuchando y montando la prueba…" if previa else
                            "Creando el mashup: separar cada canción tarda unos 25 s la primera vez.")

    def _emitir_progreso(self, f, texto):
        try:
            self.progreso.emit(float(f), str(texto))
        except RuntimeError:
            pass

    def _emitir_fin(self, resultado, error, previa):
        try:
            self.terminado.emit(resultado, error, previa)
        except RuntimeError:
            pass

    def _al_progreso(self, f, texto):
        if not self.trabajando():
            return
        self.barra.setValue(int(max(0.0, min(1.0, f)) * 1000))
        # el texto del separador ya trae su propio «26 %» (de esa canción): se quita, manda el total de la barra
        texto = re.sub(r"\s*\d+\s*%\s*$", "", str(texto)).rstrip()
        self.et_trabajo.setText(f"{texto}  ·  {int(f * 100)} %")

    def cancelar(self):
        if self.trabajando():
            self.tarea.cancelar()
            self.bt_cancelar.setEnabled(False)
            self.et_trabajo.setText("Cancelando…")

    def _al_terminar(self, resultado, error, previa):
        self.tarea = None
        self.caja_trabajo.hide()
        self._botones()
        if isinstance(error, M.Cancelado):
            self.et_pie.setText("Cancelado: no quedó nada a medias.")
            self._siguiente_voz()
            return
        if error is not None or resultado is None:
            texto = str(error) if error else "No se pudo hacer el mashup."
            self.et_pie.setText(texto)
            QMessageBox.warning(self, "Mashup automático", texto)
            self._siguiente_voz()
            return
        par = resultado["par"]
        M.guardar_voz(self.col, _clave(par["a"]), resultado.get("presencia_a"), "partes")
        if previa:
            self._sonar_previa(resultado)
        else:
            self._registrar(resultado)
        self._siguiente_voz()

    def _sonar_previa(self, res):
        ruta = res["archivos"].get("mp3") or next(iter(res["archivos"].values()))
        pista = {"tipo": "pista", "clave": f"mashup_prueba:{Path(ruta).stem}", "titulo": "Prueba del mashup",
                 "artista": res.get("artista") or "", "archivo": ruta, "es_audio": True, "es_video": False,
                 "duracion": int(round(res.get("duracion") or M.PREVIA_S)), "miniatura": ""}
        try:
            self.ctx.reproductor.probar_tramo(pista, 0.0, float(res.get("duracion") or M.PREVIA_S) + 0.5)
            self.et_pie.setText("Suena la prueba de 20 s: justo antes de que entre la voz. Si te gusta, "
                                "«Crear mashup» hace la canción entera.")
        except Exception:  # noqa: BLE001
            self.et_pie.setText(f"La prueba está en {ruta}, pero no se pudo reproducir aquí.")

    def _registrar(self, res):
        """El mashup entra en la colección como una canción del disco, con su carátula."""
        from ..coleccion import pista_de_descarga
        flac = res["archivos"].get("flac") or next(iter(res["archivos"].values()))
        par = res["par"]
        portada = str(Path(flac).with_suffix(".png"))
        try:
            dibujar_portada(portada, par["a"].get("titulo") or "Sin título", par["b"].get("titulo") or "Sin título")
        except Exception:  # noqa: BLE001
            portada = ""
        pista = None
        try:
            h = self.ctx.historial
            ident = h.agregar(Path(flac).as_uri(), res["titulo"], "Mashup", flac, tamano=os.path.getsize(flac),
                              duracion=int(round(res["duracion"])), calidad="FLAC", caratula=portada,
                              es_audio=True, autor=res.get("artista") or "")
            fila = h.con.execute("SELECT * FROM descargas WHERE id = ?", (ident,)).fetchone()
            pista = pista_de_descarga(dict(fila))
            self.col.invalidar_indice()
            self.ctx.descargas_cambio.emit()
        except Exception:  # noqa: BLE001
            pista = {"tipo": "pista", "clave": f"mashup:{Path(flac).stem}", "titulo": res["titulo"],
                     "artista": res.get("artista") or "", "archivo": flac, "es_audio": True,
                     "duracion": int(round(res["duracion"])), "miniatura": portada}
        self.resultado = res
        self.pista_resultado = pista
        M.anotar_hecho(self.col, {"archivo": flac, "mp3": res["archivos"].get("mp3", ""), "portada": portada,
                                  "titulo": res["titulo"], "artista": res.get("artista") or "",
                                  "a": _clave(par["a"]), "b": _clave(par["b"]),
                                  "explicacion": M.explicacion(par), "duracion": res["duracion"],
                                  "clave": (pista or {}).get("clave", "")})
        self._mostrar_resultado(res, portada)
        try:
            self.ctx.aviso.emit(f"Mashup listo: «{res['titulo']}» ya está en «En tu disco»")
        except Exception:  # noqa: BLE001
            pass

    def _mostrar_resultado(self, res, portada):
        from PySide6.QtGui import QPixmap
        pm = QPixmap(portada) if portada and os.path.exists(portada) else QPixmap()
        if not pm.isNull():
            self.portada_res.setPixmap(pm.scaled(72, 72, Qt.KeepAspectRatio, Qt.SmoothTransformation))
        self.et_res_titulo.setText(f"Listo: «{res['titulo']}»")
        carpeta = str(Path(res["archivos"].get("flac") or "").parent)
        self.et_res_detalle.setText(
            f"{formato_tiempo(res['duracion'])} · {res['plan']['frases_voz']} frases de voz · ya está en «En tu disco» "
            f"y en la carpeta «{Path(carpeta).name}» (FLAC y MP3)")
        self.et_res_detalle.setToolTip(carpeta)
        self.caja_resultado.show()
        self.et_pie.setText("El mashup suena como cualquier canción tuya. Puedes hacer otro eligiendo otra pareja.")

    # ------------------------------------------------------------ acciones del resultado

    def _reproducir_resultado(self):
        if self.pista_resultado:
            self.ctx.reproductor.reproducir_pista(self.pista_resultado, {"tipo": "mezcla", "id": "mashup",
                                                                         "titulo": "Mashup"}, con_radio=False)

    def _guardar_copia(self):
        if not self.resultado:
            return
        arch = self.resultado["archivos"]
        base = str(Path.home() / "Music" / Path(arch.get("flac") or arch.get("mp3")).name)
        ruta, filtro = QFileDialog.getSaveFileName(self, "Guardar una copia del mashup", base,
                                                   "FLAC sin pérdida (*.flac);;MP3 (*.mp3)")
        if not ruta:
            return
        origen = arch.get("mp3") if (ruta.lower().endswith(".mp3") or "MP3" in filtro) else arch.get("flac")
        if not origen:
            return
        if Path(ruta).suffix.lower() != Path(origen).suffix.lower():
            ruta = str(Path(ruta).with_suffix(Path(origen).suffix))
        try:
            shutil.copyfile(origen, ruta)
            self.et_pie.setText(f"Copia guardada en {ruta}")
        except OSError as e:
            QMessageBox.warning(self, "Mashup automático", f"No se pudo guardar la copia: {e.strerror or e}")

    def _abrir_carpeta(self):
        if self.resultado:
            carpeta = str(Path(self.resultado["archivos"].get("flac") or self.resultado["archivos"]["mp3"]).parent)
            QDesktopServices.openUrl(QUrl.fromLocalFile(carpeta))

    def _compartir(self):
        """La página de siempre para subir música, ya rellenada (el MP3, la carátula y el título). La casilla de
        derechos la marca la persona: un mashup usa canciones de otros."""
        if not self.resultado:
            return
        mp3 = self.resultado["archivos"].get("mp3")
        if not mp3 or not os.path.exists(mp3):
            QMessageBox.warning(self, "Mashup automático", "Falta el MP3 del mashup: vuelve a crearlo.")
            return
        if os.path.getsize(mp3) > 15 * 1024 * 1024:
            QMessageBox.information(self, "Mashup automático",
                                    "Este mashup pesa más de 15 MB y la Comunidad no admite tanto. Puedes "
                                    "compartir una versión más corta o guardarlo solo para ti.")
            return
        portada = str(Path(self.resultado["archivos"].get("flac") or mp3).with_suffix(".png"))
        precarga = {"ruta_audio": mp3, "ruta_portada": portada if os.path.exists(portada) else "",
                    "titulo": self.resultado["titulo"][:120], "artista": (self.resultado.get("artista") or "")[:120],
                    "album": "Mashups de Caudal",
                    "nota": "Un mashup usa la voz y la música de canciones de otros: márcalo solo si tienes "
                            "permiso para compartirlas."}
        try:
            self.ctx.navegar({"pagina": "subir_musica", "precarga": precarga})
        except Exception:  # noqa: BLE001
            QMessageBox.warning(self, "Mashup automático", "No se pudo abrir la página para subir música.")
            return
        self.accept()

    # ------------------------------------------------------------ cerrar

    def reject(self):
        if self.trabajando():
            r = QMessageBox.question(self, "Mashup automático", "Se está creando un mashup. ¿Lo cancelo y cierro?")
            if r != QMessageBox.Yes:
                return
            self.tarea.cancelar()
        super().reject()
