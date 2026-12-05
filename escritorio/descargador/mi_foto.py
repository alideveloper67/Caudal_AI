# -*- coding: utf-8 -*-
"""Tu foto de perfil, para el botón de tu cuenta (arriba a la derecha) y lo que quiera mostrarla.

Igual que app/lib/nucleo/mi_foto.dart: se guarda en este equipo para que salga al instante al abrir
Caudal (también sin internet), se refresca desde tu perfil cuando hay sesión y, al cambiar la foto en
«Editar perfil», se avisa con `poner` y el botón la cambia al momento."""

from PySide6.QtCore import QObject, Signal


def _clave(usuario_id):
    return f"mi_foto.{usuario_id}"


class MiFoto(QObject):
    cambiada = Signal(str)        # la ruta de la foto ("" = sin foto)

    def __init__(self):
        super().__init__()
        self.ruta = ""
        self.usuario = ""
        self.coleccion = None

    def leer_guardada(self, coleccion, usuario_id):
        """Lo guardado en este equipo para esa cuenta (al arrancar o al cambiar de cuenta)."""
        self.coleccion = coleccion
        usuario_id = str(usuario_id or "")
        if usuario_id != self.usuario:
            self.ruta = ""
        self.usuario = usuario_id
        ruta = ""
        if usuario_id and coleccion is not None:
            try:
                ruta = str(coleccion.estado(_clave(usuario_id), "") or "")
            except Exception:  # noqa: BLE001 - sin base todavía: se ve la inicial
                ruta = ""
        if ruta != self.ruta:
            self.ruta = ruta
            self.cambiada.emit(ruta)
        return ruta

    def poner(self, ruta, usuario_id=None):
        """Tu foto cambió (o se quitó): se ve al momento y queda guardada."""
        if usuario_id:
            self.usuario = str(usuario_id)
        ruta = str(ruta or "")
        cambio = ruta != self.ruta
        self.ruta = ruta
        if self.usuario and self.coleccion is not None:
            try:
                self.coleccion.guardar_estado(_clave(self.usuario), ruta)
            except Exception:  # noqa: BLE001
                pass
        # aunque la ruta sea la misma (avatar.jpg), la foto nueva tiene otra marca: se pide otra vez
        self.cambiada.emit(ruta)
        return cambio

    def refrescar(self, ctx, al_terminar=None):
        """Pregunta a tu perfil cuál es tu foto de ahora, en segundo plano (si falla, no pasa nada)."""
        from . import social as S
        from .hilos import en_segundo_plano
        cuenta = getattr(ctx, "cuenta", None) or {}
        usuario = cuenta.get("usuario") or ""
        social = S.social_de(ctx)
        if social is None or not usuario:
            return
        yo = str(getattr(cuenta.get("sesion"), "user_id", "") or "")

        def listo(perfil):
            if not isinstance(perfil, dict) or (yo and yo != self.usuario):
                return
            ruta = str(perfil.get("foto_url") or "")
            if ruta != self.ruta:
                self.poner(ruta)
            if al_terminar:
                al_terminar()
        en_segundo_plano(social.ver_perfil, usuario, ok=listo, error=lambda _e: None)


MI_FOTO = MiFoto()
