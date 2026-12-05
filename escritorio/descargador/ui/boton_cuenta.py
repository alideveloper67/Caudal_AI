# -*- coding: utf-8 -*-
"""El botón de tu cuenta (arriba a la derecha): tu foto de perfil en vez de la inicial, con el gorrito
de cumpleaños o el adorno de la temporada, como el botón «Tú» del Inicio en el teléfono. Sin foto se
ve la inicial sobre el color del tema, como antes. La foto se guarda en el equipo (mi_foto.py)."""

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QPushButton

from ..mi_foto import MI_FOTO
from .estilos import C
from .paginas import perfil_comun as PC


class BotonCuenta(QPushButton):
    def __init__(self, ctx, lado=40, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        cuenta = getattr(ctx, "cuenta", None) or {}
        self.nombre = cuenta.get("nombre") or cuenta.get("usuario") or "?"
        self.setToolTip(self.nombre)
        self.setAccessibleName(f"Tu cuenta: {self.nombre}")
        self.setFixedSize(lado, lado)
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setStyleSheet("QPushButton{background:transparent;border:none;padding:0;}")
        yo = str(getattr(cuenta.get("sesion"), "user_id", "") or "")
        self.avatar = PC.Avatar(lado, self.nombre, C["acento"], None, padre=self, anillo=C["superficie2"],
                                persona_id=yo or None)
        self.avatar.move(0, 0)
        MI_FOTO.cambiada.connect(self._foto)
        coleccion = getattr(ctx, "coleccion", None)
        if yo:
            MI_FOTO.leer_guardada(coleccion, yo)
        self._foto(MI_FOTO.ruta)
        MI_FOTO.refrescar(ctx)

    def _foto(self, ruta):
        try:
            if ruta:
                self.avatar.url = ""      # la misma ruta con foto nueva: se vuelve a pedir
            self.avatar.set_foto(ruta or None)
        except RuntimeError:
            pass

    def recolorear(self):
        """Tras cambiar el color en Ajustes › Aspecto: la inicial y el borde con la paleta nueva."""
        self.avatar.color = C["acento"]
        self.avatar.anillo = C["superficie2"]
        self.avatar.update()

    def enterEvent(self, e):
        self.avatar.anillo = C["superficie3"]
        self.avatar.update()
        super().enterEvent(e)

    def leaveEvent(self, e):
        self.avatar.anillo = C["superficie2"]
        self.avatar.update()
        super().leaveEvent(e)
