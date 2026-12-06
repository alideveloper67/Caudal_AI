# -*- coding: utf-8 -*-
"""Tus cambios guardados: los cambios entre canciones que afinaste a mano en el Mezclador y que el DJ en
vivo repite en parejas parecidas (ver `set_dj.guardar_grabada`). Aquí se ven y se borran.

    abrir_grabadas(ctx, padre)"""

import time

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QDialog, QHBoxLayout, QLabel, QListWidget, QListWidgetItem, QPushButton, QVBoxLayout

from .. import mezcla_dj, set_dj

NOMBRE_TIPO = dict(mezcla_dj.TIPOS)
NOMBRE_RELACION = {"misma": "mismo tono", "relativa": "tono relativo", "adyacente": "tono vecino",
                   "impulso": "un punto más de tono", "diagonal": "tono cercano", "choca": "tonos que chocan",
                   "desconocido": "tono sin saber"}


def describir(g):
    """Una línea para cada cambio guardado, sin jerga."""
    paso, f = g.get("paso") or {}, g.get("firma") or {}
    tipo = NOMBRE_TIPO.get(paso.get("tipo"), "Fundido")
    largo = f"{paso['compases']} compases" if paso.get("compases") else f"{paso.get('dur', 8)} s"
    if paso.get("tipo") == "corte":
        largo = "al instante"
    tempo = f"{f.get('bpm', 0):.0f} BPM"
    if abs(float(f.get("dt") or 0)) >= 0.01:
        tempo += f" ({float(f['dt']) * 100:+.0f} % la siguiente)"
    energia = float(f.get("de") or 0)
    ener = " · sube la energía" if energia >= 0.15 else " · baja la energía" if energia <= -0.15 else ""
    return f"{tipo}, {largo} · {tempo} · {NOMBRE_RELACION.get(f.get('rel'), 'tono sin saber')}{ener}"


class HojaGrabadas(QDialog):
    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.setWindowTitle("Tus cambios guardados")
        self.setMinimumSize(560, 420)
        v = QVBoxLayout(self)
        v.setContentsMargins(22, 18, 22, 16)
        v.setSpacing(10)
        t = QLabel("Tus cambios guardados")
        t.setStyleSheet("font-size:20px;font-weight:800;")
        v.addWidget(t)
        ayuda = QLabel("Con «DJ en vivo» encendido, cuando dos canciones se parecen a una pareja de aquí "
                       "(tempo, tono y energía), el cambio se hace como lo afinaste tú. Se guardan desde el "
                       "Mezclador con «Guardar este cambio».")
        ayuda.setObjectName("secundario")
        ayuda.setWordWrap(True)
        v.addWidget(ayuda)
        self.lista = QListWidget()
        self.lista.setAccessibleName("Cambios guardados")
        v.addWidget(self.lista, 1)
        abajo = QHBoxLayout()
        self.bt_borrar = QPushButton("Borrar el elegido")
        self.bt_borrar.clicked.connect(self.borrar)
        abajo.addWidget(self.bt_borrar)
        abajo.addStretch(1)
        cerrar = QPushButton("Cerrar")
        cerrar.clicked.connect(self.accept)
        abajo.addWidget(cerrar)
        v.addLayout(abajo)
        self.pintar()

    def pintar(self):
        self.lista.clear()
        todas = set_dj.leer_grabadas(self.ctx.coleccion)
        for g in todas:
            fecha = time.strftime("%d/%m/%Y", time.localtime(float(g.get("fecha") or 0)))
            it = QListWidgetItem(f"{g.get('nombre') or 'Cambio guardado'}  ({fecha})\n{describir(g)}")
            self.lista.addItem(it)
        if not todas:
            it = QListWidgetItem("Aún no has guardado ningún cambio.")
            it.setFlags(Qt.NoItemFlags)
            self.lista.addItem(it)
        self.bt_borrar.setEnabled(bool(todas))

    def borrar(self):
        i = self.lista.currentRow()
        if i < 0:
            self.ctx.aviso.emit("Elige primero el cambio que quieres borrar")
            return
        set_dj.borrar_grabada(self.ctx.coleccion, i)
        dj = getattr(getattr(self.ctx, "reproductor", None), "dj", None)
        if dj is not None:
            dj.olvidar_grabadas()
        self.ctx.aviso.emit("Cambio borrado")
        self.pintar()


def abrir_grabadas(ctx, padre):
    HojaGrabadas(ctx, padre).exec()
