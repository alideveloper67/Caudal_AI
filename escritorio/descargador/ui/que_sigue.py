# -*- coding: utf-8 -*-
"""«¿Qué sigue?»: la rueda armónica. Una hoja reutilizable que sugiere la siguiente canción según la
tonalidad (rueda de Camelot) y el tempo de la que suena, con semáforo verde / amarillo / rojo.

    pista = abrir_que_sigue(ctx, padre, actual, candidatas=None)

Sin `candidatas` mira lo que queda en la cola. Devuelve la canción elegida (o None); quien la abre
decide qué hacer con ella (la cola y el DJ en vivo la ponen «a continuación» con
`poner_a_continuacion`; el Mezclador la coloca detrás en el set). La lógica está en `set_dj.py`."""

import math

from PySide6.QtCore import QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QFont, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import (QDialog, QFrame, QHBoxLayout, QLabel, QListWidget, QListWidgetItem,
                               QPushButton, QVBoxLayout, QWidget)

from .. import armonia, set_dj
from .estilos import C

COLORES = {"verde": "#3DDC84", "amarillo": "#F5C542", "rojo": "#FF5C5C", "gris": "#6B7385"}
NOMBRE_COLOR = {"verde": "Encaja", "amarillo": "Con cuidado", "rojo": "Choca", "gris": "Sin escuchar"}
MAX_ESCUCHAR = 8


def candidatas_de_la_cola(r, n=60):
    """Lo que queda en la cola (tu cola primero), sin repetir."""
    salida, vistas = [], set()
    for p in list(getattr(r, "proximas", []) or []) + list(r.secuencia[r.pos + 1:]):
        if p and id(p) not in vistas:
            vistas.add(id(p))
            salida.append(p)
        if len(salida) >= n:
            break
    return salida


def poner_a_continuacion(r, pista):
    """Que `pista` suene justo después de la actual: si ya estaba en la cola se mueve (no se duplica)."""
    if pista is None:
        return
    for i, p in enumerate(list(r.proximas)):
        if p is pista:
            r.proximas.pop(i)
            r.proximas.insert(0, pista)
            r.cola_cambio.emit()
            r.aviso.emit(f"«{pista.get('titulo') or 'Esa canción'}» sonará a continuación")
            return
    for i in range(r.pos + 1, len(r.secuencia)):
        if r.secuencia[i] is pista:
            r.secuencia.pop(i)
            if pista in r.original:
                r.original.remove(pista)
            break
    r.reproducir_despues([pista])


class RuedaCamelot(QWidget):
    """La rueda de Camelot: fuera las mayores (B), dentro las menores (A). Cada casilla con el color de lo
    bien que encaja con la que suena; un punto por cada candidata en ese tono. Al pulsar una casilla se
    filtra la lista por ese tono (otra vez: se quita el filtro)."""

    elegido = Signal(str)

    def __init__(self, padre=None):
        super().__init__(padre)
        self.codigo = ""
        self.cuantas = {}
        self.filtro = ""
        self.setMinimumSize(240, 240)
        self.setCursor(Qt.PointingHandCursor)
        self.setAccessibleName("Rueda armónica")

    def poner(self, codigo, cuantas, filtro=""):
        self.codigo, self.cuantas, self.filtro = codigo or "", dict(cuantas or {}), filtro or ""
        self.setToolTip(f"La que suena está en {self.codigo}. Pulsa un tono para ver solo esas canciones."
                        if self.codigo else "La que suena aún no tiene un tono fiable.")
        self.update()

    def _geometria(self):
        lado = min(self.width(), self.height()) - 8
        c = QPointF(self.width() / 2, self.height() / 2)
        return c, lado / 2, lado / 2 * 0.64, lado / 2 * 0.30

    def _casilla(self, codigo):
        n, letra = armonia.leer_camelot(codigo)
        return (n - 1), letra

    def codigo_en(self, pos):
        c, r_ext, r_med, r_int = self._geometria()
        dx, dy = pos.x() - c.x(), pos.y() - c.y()
        d = math.hypot(dx, dy)
        if d > r_ext or d < r_int:
            return ""
        ang = (math.degrees(math.atan2(dx, -dy)) + 15) % 360
        n = int(ang // 30) + 1
        return f"{n}{'B' if d >= r_med else 'A'}"

    def mousePressEvent(self, e):
        cod = self.codigo_en(e.position())
        if cod:
            self.elegido.emit("" if cod == self.filtro else cod)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        c, r_ext, r_med, r_int = self._geometria()
        f = QFont(self.font())
        f.setPointSizeF(max(7.0, r_ext / 13))
        f.setBold(True)
        p.setFont(f)
        for codigo, rel, color in set_dj.rueda(self.codigo):
            i, letra = self._casilla(codigo)
            r0, r1 = (r_med, r_ext) if letra == "B" else (r_int, r_med)
            a0 = 90 - (i * 30 - 15)              # Qt: grados desde las 3, en sentido contrario
            camino = QPainterPath()
            camino.arcMoveTo(QRectF(c.x() - r1, c.y() - r1, 2 * r1, 2 * r1), a0)
            camino.arcTo(QRectF(c.x() - r1, c.y() - r1, 2 * r1, 2 * r1), a0, -30)
            camino.arcTo(QRectF(c.x() - r0, c.y() - r0, 2 * r0, 2 * r0), a0 - 30, 30)
            camino.closeSubpath()
            fondo = QColor(COLORES[color])
            fondo.setAlpha(225 if rel == "misma" else 150 if color != "gris" else 60)
            p.setBrush(fondo)
            borde = QPen(QColor("#FFFFFF") if codigo in (self.codigo, self.filtro) else QColor(C["fondo"]),
                         3 if codigo in (self.codigo, self.filtro) else 1.5)
            p.setPen(borde)
            p.drawPath(camino)
            ang = math.radians(i * 30)
            rm = (r0 + r1) / 2
            centro = QPointF(c.x() + rm * math.sin(ang), c.y() - rm * math.cos(ang))
            p.setPen(QColor("#0E1117") if color != "gris" else QColor(C["texto"]))
            p.drawText(QRectF(centro.x() - 22, centro.y() - 11, 44, 16), Qt.AlignCenter, codigo)
            n = self.cuantas.get(codigo, 0)
            if n:
                p.setBrush(QColor("#FFFFFF"))
                p.setPen(Qt.NoPen)
                for k in range(min(n, 4)):
                    p.drawEllipse(QPointF(centro.x() - 6 * (min(n, 4) - 1) / 2 + 6 * k, centro.y() + 9), 2.2, 2.2)
        p.setPen(QColor(C["texto"]))
        f.setPointSizeF(max(8.0, r_ext / 10))
        p.setFont(f)
        p.drawText(QRectF(c.x() - r_int, c.y() - r_int, 2 * r_int, 2 * r_int), Qt.AlignCenter,
                   self.codigo or "?")
        p.end()


class FilaSugerencia(QFrame):
    """Una candidata: su color, su título y por qué encaja, con el botón para elegirla."""

    elegir = Signal(object)

    def __init__(self, s, texto_boton, padre=None):
        super().__init__(padre)
        self.s = s
        h = QHBoxLayout(self)
        h.setContentsMargins(8, 6, 8, 6)
        h.setSpacing(10)
        punto = QLabel()
        punto.setFixedSize(14, 14)
        punto.setStyleSheet(f"background:{COLORES[s['color']]};border-radius:7px;")
        punto.setToolTip(NOMBRE_COLOR[s["color"]])
        punto.setAccessibleName(NOMBRE_COLOR[s["color"]])
        h.addWidget(punto, 0, Qt.AlignTop)
        textos = QVBoxLayout()
        textos.setSpacing(1)
        p = s["pista"]
        titulo = QLabel(p.get("titulo") or "Sin título")
        titulo.setStyleSheet("font-weight:700;background:transparent;")
        sub = QLabel(f"{NOMBRE_COLOR[s['color']]} · {s['texto']}")
        sub.setObjectName("secundario")
        sub.setWordWrap(True)
        textos.addWidget(titulo)
        textos.addWidget(sub)
        h.addLayout(textos, 1)
        bt = QPushButton(texto_boton)
        bt.setCursor(Qt.PointingHandCursor)
        bt.setAccessibleName(f"{texto_boton}: {p.get('titulo') or ''}")
        bt.clicked.connect(lambda: self.elegir.emit(self.s["pista"]))
        h.addWidget(bt, 0, Qt.AlignVCenter)


class HojaQueSigue(QDialog):
    def __init__(self, ctx, actual, candidatas=None, padre=None, texto_boton="Que suene después",
                 analisis_de=None):
        super().__init__(padre)
        self.ctx = ctx
        self._analisis_de = analisis_de
        self.r = ctx.reproductor
        self.actual = actual
        self.desde_cola = candidatas is None
        self.candidatas = list(candidatas) if candidatas is not None else candidatas_de_la_cola(self.r)
        self.texto_boton = texto_boton
        self.elegida = None
        self.filtro = ""
        self.setWindowTitle("¿Qué sigue?")
        self.setMinimumSize(720, 520)
        v = QVBoxLayout(self)
        v.setContentsMargins(22, 18, 22, 16)
        v.setSpacing(10)
        t = QLabel("¿Qué sigue?")
        t.setStyleSheet("font-size:20px;font-weight:800;")
        v.addWidget(t)
        self.et_actual = QLabel("")
        self.et_actual.setObjectName("secundario")
        self.et_actual.setWordWrap(True)
        v.addWidget(self.et_actual)
        cuerpo = QHBoxLayout()
        cuerpo.setSpacing(16)
        izq = QVBoxLayout()
        self.rueda = RuedaCamelot()
        self.rueda.setFixedSize(260, 260)
        self.rueda.elegido.connect(self._filtrar)
        izq.addWidget(self.rueda)
        leyenda = QLabel("<span style='color:%s'>●</span> encaja &nbsp; <span style='color:%s'>●</span> con cuidado"
                         " &nbsp; <span style='color:%s'>●</span> choca" % (COLORES["verde"], COLORES["amarillo"],
                                                                           COLORES["rojo"]))
        leyenda.setObjectName("ayuda")
        izq.addWidget(leyenda)
        izq.addStretch(1)
        cuerpo.addLayout(izq)
        der = QVBoxLayout()
        self.lista = QListWidget()
        self.lista.setAccessibleName("Canciones sugeridas")
        self.lista.setSpacing(2)
        der.addWidget(self.lista, 1)
        self.et_vacia = QLabel("")
        self.et_vacia.setObjectName("secundario")
        self.et_vacia.setWordWrap(True)
        der.addWidget(self.et_vacia)
        cuerpo.addLayout(der, 1)
        v.addLayout(cuerpo, 1)
        abajo = QHBoxLayout()
        self.bt_escuchar = QPushButton("Escuchar las que faltan")
        self.bt_escuchar.setToolTip("Escucha las canciones sin analizar para saber su tono y su tempo")
        self.bt_escuchar.clicked.connect(self.escuchar_faltan)
        abajo.addWidget(self.bt_escuchar)
        abajo.addStretch(1)
        cerrar = QPushButton("Cerrar")
        cerrar.clicked.connect(self.reject)
        abajo.addWidget(cerrar)
        v.addLayout(abajo)
        self._t = QTimer(self)
        self._t.setSingleShot(True)
        self._t.setInterval(150)
        self._t.timeout.connect(self.pintar)
        self.pintar()

    def _an(self, p):
        try:
            if self._analisis_de is not None:
                return self._analisis_de(p)
            return self.r._analisis_de(p)
        except Exception:  # noqa: BLE001
            return None

    def sugerencias(self):
        sonadas = self.r.sonadas() if hasattr(self.r, "sonadas") else []
        return set_dj.que_sigue(self.actual, self._an(self.actual), self.candidatas, self._an, sonadas)

    def _filtrar(self, codigo):
        self.filtro = codigo
        self.pintar()

    def pintar(self):
        an = self._an(self.actual) or {}
        cam = armonia.tono_fiable(an)
        bpm = float(an.get("bpm") or 0)
        titulo = (self.actual or {}).get("titulo") or "la que suena"
        if bpm > 0:
            self.et_actual.setText(f"Detrás de «{titulo}»: {cam + ' · ' if cam else ''}{bpm:.0f} BPM. "
                                   "Verde: encaja en tono y tempo; amarillo: con cuidado; rojo: choca.")
        else:
            self.et_actual.setText(f"«{titulo}» aún no está escuchada: pulsa «Escuchar las que faltan» "
                                   "para saber su tono y su tempo.")
        sug = self.sugerencias()
        cuantas = {}
        for s in sug:
            c = armonia.tono_fiable(s["an"]) if s["an"] else ""
            if c:
                cuantas[c] = cuantas.get(c, 0) + 1
        self.rueda.poner(cam, cuantas, self.filtro)
        self.lista.clear()
        visibles = [s for s in sug if not self.filtro or armonia.tono_fiable(s["an"] or {}) == self.filtro]
        for s in visibles:
            fila = FilaSugerencia(s, self.texto_boton)
            fila.elegir.connect(self._elegir)
            it = QListWidgetItem()
            it.setSizeHint(fila.sizeHint())
            self.lista.addItem(it)
            self.lista.setItemWidget(it, fila)
        faltan = sum(1 for s in sug if s["color"] == "gris")
        self.bt_escuchar.setVisible(bool(faltan or bpm <= 0) and getattr(self.r, "dj", None) is not None)
        if not self.candidatas:
            self.et_vacia.setText("No hay canciones por delante en la cola. Añade algunas y vuelve a mirar.")
        elif not visibles:
            self.et_vacia.setText(f"Ninguna canción en {self.filtro}. Pulsa otra vez el tono para verlas todas.")
        else:
            self.et_vacia.setText("")
        self.et_vacia.setVisible(bool(self.et_vacia.text()))

    def escuchar_faltan(self):
        dj = getattr(self.r, "dj", None)
        if dj is None:
            return
        pedidas = 0
        for p in [self.actual] + [s["pista"] for s in self.sugerencias() if s["color"] == "gris"]:
            if pedidas >= MAX_ESCUCHAR:
                break
            if dj.pedir_analisis(p, al_terminar=self._al_analizar):
                pedidas += 1
        self.bt_escuchar.setText(f"Escuchando {pedidas}…" if pedidas else "Escuchar las que faltan")
        if not pedidas:
            self.ctx.aviso.emit("No hay nada más que se pueda escuchar ahora (¿sin internet?)")

    def _al_analizar(self):
        try:
            self.r.olvidar_analisis()
        except Exception:  # noqa: BLE001
            pass
        self.bt_escuchar.setText("Escuchar las que faltan")
        self._t.start()

    def _elegir(self, pista):
        self.elegida = pista
        self.accept()


def abrir_que_sigue(ctx, padre, actual, candidatas=None):
    """La hoja «¿Qué sigue?» (modal). Devuelve la canción elegida o None."""
    if actual is None:
        ctx.aviso.emit("Pon algo a sonar para ver qué le sigue")
        return None
    hoja = HojaQueSigue(ctx, actual, candidatas, padre)
    hoja.exec()
    return hoja.elegida
