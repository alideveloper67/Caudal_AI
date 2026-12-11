# -*- coding: utf-8 -*-
"""Seguir a alguien sin ser su amigo (supabase/seguidores.sql), igual que en la app.

Seguir NO abre el chat: escribirse sigue siendo solo entre amigos. Aquí solo se llaman las funciones
de la nube y se convierten sus respuestas; la pantalla está en ui/paginas/perfil.py.
"""


def _limpio(usuario):
    return str(usuario or "").strip().lstrip("@").strip().lower()


def _entero(v):
    try:
        return max(0, int(v))
    except (TypeError, ValueError):
        return 0


def seguimiento(dato):
    """La respuesta de perfil_seguimiento como diccionario limpio (None si no se puede ver)."""
    if not isinstance(dato, dict):
        return None
    return {
        "seguidores": _entero(dato.get("seguidores")),
        "seguidos": _entero(dato.get("seguidos")),
        "lo_sigo": dato.get("lo_sigo") is True,
        "me_sigue": dato.get("me_sigue") is True,
        "puedo_seguir": dato.get("puedo_seguir") is True,
    }


def numero_corto(n):
    """950 · 12,3 mil · 1,2 M."""
    n = _entero(n)
    if n < 10000:
        return str(n)

    def uno(v):
        t = f"{v:.0f}" if v >= 100 else f"{v:.1f}"
        return (t[:-2] if t.endswith(".0") else t).replace(".", ",")
    return f"{uno(n / 1000)} mil" if n < 1000000 else f"{uno(n / 1000000)} M"


def texto_contadores(d):
    """«128 seguidores · 12 seguidos» (en singular cuando toca)."""
    s, g = d["seguidores"], d["seguidos"]
    return (f"{numero_corto(s)} {'seguidor' if s == 1 else 'seguidores'} · "
            f"{numero_corto(g)} {'seguido' if g == 1 else 'seguidos'}")


def texto_boton(d):
    if d["lo_sigo"]:
        return "Siguiendo"
    return "Seguir de vuelta" if d["me_sigue"] else "Seguir"


def aviso_de(estado):
    """Aviso en lenguaje normal cuando no se pudo seguir (None si salió bien)."""
    return {
        "no_disponible": "No puedes seguir a esta persona. Puede que su perfil sea privado.",
        "limite": "Hoy ya empezaste a seguir a muchas personas. Podrás seguir a más mañana.",
    }.get(estado)


class Seguidores:
    def __init__(self, sesion):
        self.sesion = sesion

    def de(self, usuario):
        return seguimiento(self.sesion.rpc("perfil_seguimiento", p_usuario=_limpio(usuario)))

    def seguir(self, usuario):
        r = self.sesion.rpc("seguir", p_usuario=_limpio(usuario))
        return r if isinstance(r, dict) else {"estado": "no_disponible", "seguidores": 0}

    def dejar_de_seguir(self, usuario):
        r = self.sesion.rpc("dejar_de_seguir", p_usuario=_limpio(usuario))
        return r if isinstance(r, dict) else {"estado": "no_sigues", "seguidores": 0}
