"""Historias destacadas (supabase/historias_destacadas.sql): las colecciones de historias que un donador
guarda en su perfil. Aquí solo se leen y se abren en el visor de siempre; se crean y se editan en la app."""

from . import historias as H
from . import perfil_social as PS
from .nube import ErrorNube, SinConexion


def _mapa(v):
    return dict(v) if isinstance(v, dict) else None


def coleccion_limpia(v):
    """Una destacada: {id, nombre, portada (historia o None), historias}. None si no sirve."""
    m = _mapa(v)
    if m is None or H._i(m.get("id")) <= 0:
        return None
    hs = []
    for x in m.get("historias") if isinstance(m.get("historias"), list) else []:
        h = H.historia_limpia(x)
        if h is not None:
            # no caducan ni se anotan como vistas (su id no es el de una historia de 24 h)
            h["vence"], h["vista"], h["es_mia"], h["destacada"] = None, True, False, True
            hs.append(h)
    portada = H.historia_limpia(m.get("portada")) or (hs[0] if hs else None)
    return {"id": H._i(m.get("id")), "nombre": H._s(m.get("nombre")).strip()[:30] or "Destacada",
            "portada": portada, "historias": hs}


def destacadas_limpias(v):
    """Lo de una persona: {persona, es_mio, activas, colecciones}. None si no se puede ver."""
    m = _mapa(v)
    p = PS.persona_breve(m)
    if m is None or p is None:
        return None
    cols = [c for c in (coleccion_limpia(x) for x in (m.get("colecciones") if isinstance(m.get("colecciones"), list)
                                                      else [])) if c is not None]
    return {"persona": p, "es_mio": H._b(m.get("es_mio")), "activas": H._b(m.get("activas"), True),
            "colecciones": cols}


def grupos(d):
    """Cada destacada con historias como un grupo del visor (con su nombre de título)."""
    if not d:
        return []
    return [{"persona": d["persona"], "user_id": "", "es_mio": False, "historias": list(c["historias"]),
             "titulo": c["nombre"], "clave": c["id"]} for c in d["colecciones"] if c["historias"]]


class DestacadasApi:
    def __init__(self, sesion):
        self.sesion = sesion

    def de(self, usuario):
        """Las de una persona; None si no se pueden ver, sin red o sin el SQL aplicado."""
        try:
            return destacadas_limpias(self.sesion.rpc("destacadas_de", p_usuario=PS._u(usuario)))
        except (SinConexion, ErrorNube):
            return None


def api_de(ctx):
    cuenta = getattr(ctx, "cuenta", None) or {}
    s = cuenta.get("sesion")
    if s is not None and getattr(s, "access", ""):
        return DestacadasApi(s)
    return None
