# -*- coding: utf-8 -*-
"""Las redes sociales en «Editar perfil» (supabase/redes_perfil.sql): Instagram, TikTok, X, Facebook,
YouTube, Spotify, SoundCloud y una web. Se escribe el @usuario o se pega el enlace; el servidor lo
normaliza y, si algo no vale, responde con un mensaje claro que se enseña tal cual.

    EditorRedes(ctx, api, usuario)   # con su título; oculto si el servidor aún no tiene las redes
    guardar = editor.para_guardar()  # al pulsar «Guardar» (hilo de la pantalla); None si nada cambió
    guardar()                        # en segundo plano, ANTES del resto del perfil

Igual que EditorRedesPerfil de la app (app/lib/ui/paginas/redes_perfil_ui.dart). La fila de íconos del
perfil público es FilaRedes (perfil_social_ui.py).
"""

from PySide6.QtCore import QSize, Qt
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import QGridLayout, QLabel, QLineEdit, QVBoxLayout, QWidget

from ... import perfil_social as PS
from ...hilos import en_segundo_plano
from ..estilos import C
from . import perfil_comun as PC

PISTAS = {
    "instagram": "@usuario o enlace de tu perfil", "tiktok": "@usuario o enlace de tu perfil",
    "x": "@usuario o enlace de tu perfil", "facebook": "Enlace o nombre de tu página",
    "youtube": "@canal o enlace de tu canal", "spotify": "Enlace de tu perfil de artista",
    "soundcloud": "Usuario o enlace de tu perfil", "web": "tumusica.com",
}


class EditorRedes(QWidget):
    """Un campo por red. `disponible` es False hasta saber que el servidor las tiene (sin eso, oculto)."""

    def __init__(self, ctx, api, usuario, padre=None):
        super().__init__(padre)
        self.api = api
        self.disponible = False
        self.originales = {}
        self.campos = {}
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(8)
        titulo = QLabel("TUS REDES")
        titulo.setObjectName("seccion")
        titulo.setStyleSheet("background:transparent;margin-top:8px;")
        v.addWidget(titulo)
        v.addWidget(PC.etiqueta("Escribe tu @usuario o pega el enlace de tu perfil. Se ven como íconos en tu "
                                "perfil, solo para quien puede verlo.", f"color:{C['texto3']};font-size:11.5px;"))
        rejilla = QGridLayout()
        rejilla.setHorizontalSpacing(10)
        rejilla.setVerticalSpacing(6)
        try:
            from .perfil_social_ui import _pixmap_red
        except ImportError:          # sin los íconos, solo el nombre
            _pixmap_red = None
        for i, (red, nombre) in enumerate(PS.REDES):
            et = QLabel(nombre)
            et.setStyleSheet(f"color:{C['texto2']};font-size:12.5px;")
            campo = QLineEdit()
            campo.setMaxLength(300)
            campo.setPlaceholderText(PISTAS[red])
            campo.setAccessibleName(nombre)
            if _pixmap_red is not None:
                campo.addAction(QIcon(_pixmap_red(red, C["texto3"], 16)), QLineEdit.LeadingPosition)
            rejilla.addWidget(et, i, 0, Qt.AlignVCenter)
            rejilla.addWidget(campo, i, 1)
            self.campos[red] = campo
        rejilla.setColumnStretch(1, 1)
        v.addLayout(rejilla)
        self.hide()
        if api is not None and usuario:
            en_segundo_plano(api.mis_redes, usuario, ok=self.poner, error=lambda _e: None, dueno=self)

    def sizeHint(self):
        return QSize(520, super().sizeHint().height())

    def poner(self, redes):
        """Lo que hay guardado (None: el servidor aún no tiene las redes y el editor no se enseña)."""
        if redes is None:
            return
        self.disponible = True
        self.originales = {r["red"]: r["url"] for r in redes}
        for red, campo in self.campos.items():
            campo.setText(self.originales.get(red, ""))
        self.show()

    def valores(self):
        return {red: campo.text().strip() for red, campo in self.campos.items()}

    def cambio(self):
        return self.disponible and any(v != self.originales.get(r, "") for r, v in self.valores().items())

    def para_guardar(self):
        """Llamar en el hilo de la pantalla, al pulsar «Guardar»: una función que guarda lo cambiado (para
        correr en segundo plano; lanza ErrorNube con el mensaje del servidor si algo no vale), o None si
        no hay nada que guardar."""
        if not self.cambio() or self.api is None:
            return None
        api, valores = self.api, self.valores()
        return lambda: api.guardar_redes(valores)
