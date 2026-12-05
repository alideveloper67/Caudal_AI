# -*- coding: utf-8 -*-
"""Tarjeta pequeña (abajo a la derecha, no bloquea nada) que ofrece «Abrir Caudal al encender la PC, en
la bandeja» para que los avisos lleguen aunque no la hayas abierto. Las reglas de cuándo sale están en
descargador/notificaciones.py (nunca en la primera apertura, «Ahora no» 7 días, tope de 3)."""

from PySide6.QtCore import Qt, Signal
from PySide6.QtWidgets import QFrame, QHBoxLayout, QLabel, QPushButton, QVBoxLayout

from . import iconos
from .estilos import C


class TarjetaArranque(QFrame):
    activar = Signal()
    ahora_no = Signal()

    ANCHO = 360

    def __init__(self, padre):
        super().__init__(padre)
        self.setObjectName("tarjeta_arranque")
        self.setAttribute(Qt.WA_StyledBackground, True)
        self.setStyleSheet(
            f"#tarjeta_arranque{{background:{C['superficie2']};border:1px solid {C['borde']};border-radius:18px;}}")
        self.setFixedWidth(self.ANCHO)
        v = QVBoxLayout(self)
        v.setContentsMargins(18, 16, 18, 14)
        v.setSpacing(8)
        cab = QHBoxLayout()
        cab.setSpacing(12)
        ic = QLabel()
        ic.setPixmap(iconos.icono_app(36))
        ic.setFixedSize(36, 36)
        cab.addWidget(ic, 0, Qt.AlignTop)
        self.titulo = QLabel("Que tus avisos lleguen aunque cierres Caudal")
        self.titulo.setWordWrap(True)
        self.titulo.setStyleSheet("font-size:16px;font-weight:800;")
        cab.addWidget(self.titulo, 1)
        v.addLayout(cab)
        self.texto = QLabel("Caudal se abrirá sola al encender la PC, escondida junto al reloj y sin sonar "
                            "nada. Así te avisa cuando un amigo te escriba o le guste tu perfil.")
        self.texto.setWordWrap(True)
        self.texto.setObjectName("secundario")
        v.addWidget(self.texto)
        fila = QHBoxLayout()
        self.bt_no = QPushButton("Ahora no")
        self.bt_no.setObjectName("contorno")
        self.bt_no.setCursor(Qt.PointingHandCursor)
        self.bt_no.clicked.connect(self._no)
        self.bt_si = QPushButton("Activar")
        self.bt_si.setObjectName("principal")
        self.bt_si.setCursor(Qt.PointingHandCursor)
        self.bt_si.clicked.connect(self._si)
        fila.addWidget(self.bt_no)
        fila.addStretch(1)
        fila.addWidget(self.bt_si)
        v.addLayout(fila)
        self.hide()

    def mostrar(self):
        self.adjustSize()
        self._colocar()
        self.show()
        self.raise_()

    def _colocar(self):
        p = self.parentWidget()
        if p is None:
            return
        self.move(max(0, p.width() - self.width() - 24), max(0, p.height() - self.height() - 110))

    def _si(self):
        self.activar.emit()
        self.texto.setText("Listo. Puedes cambiarlo cuando quieras en Ajustes › Notificaciones.")
        self.bt_no.hide()
        self.bt_si.setText("Entendido")
        self.bt_si.clicked.disconnect()
        self.bt_si.clicked.connect(self.deleteLater)

    def _no(self):
        self.ahora_no.emit()
        self.deleteLater()
