# -*- coding: utf-8 -*-
"""«Su música esta semana» en el perfil (supabase/estadisticas_perfil.sql), capa de datos.

Igual que app/lib/nucleo/estadisticas_perfil.dart: el servidor decide quién ve qué (el ajuste «Mostrar mis
estadísticas de la semana», menores, bloqueos, perfil privado); aquí solo se pregunta, se limpia lo que
llega (un campo raro no rompe nada) y se arman las frases. No toca la interfaz.
"""

from datetime import date

from .nube import ErrorNube, SinConexion

NIVELES = {
    "nadie": ("Nadie", "Solo tú las ves."),
    "amigos": ("Amigos", "Solo tus amigos."),
    "seguidores": ("Amigos y seguidores", "Tus amigos y quienes te siguen."),
    "todos": ("Todos", "Cualquiera que pueda ver tu perfil."),
}
DIAS = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]
INICIALES = ["L", "M", "X", "J", "V", "S", "D"]


def _e(v):
    try:
        if isinstance(v, bool):
            return 0
        return int(round(float(v)))
    except (TypeError, ValueError):
        return 0


def _t(v):
    return "" if v is None else str(v).strip()


def _d(v):
    return dict(v) if isinstance(v, dict) else None


def _cancion(v):
    c = _d(v)
    return c if c and _t(c.get("titulo")) else None


def estadisticas_limpias(r):
    """Lo que devuelve perfil_estadisticas, limpio; None si no se puede ver."""
    if not isinstance(r, dict):
        return None
    sem = r.get("semana") if isinstance(r.get("semana"), dict) else {}
    dias = []
    for x in sem.get("dias") if isinstance(sem.get("dias"), list) else []:
        if isinstance(x, dict):
            try:
                dias.append((date.fromisoformat(str(x.get("dia"))[:10]), max(0, _e(x.get("minutos")))))
            except ValueError:
                pass
    art = _d(r.get("artista"))
    rac = _d(r.get("racha_artista"))
    hor = _d(r.get("hora"))
    can = _cancion(r.get("cancion"))
    es_mio = r.get("es_mio") is True
    return {
        "es_mio": es_mio,
        "sonando": _d(r.get("sonando")),
        "minutos": _e(sem.get("minutos")),
        "minutos_anterior": _e(sem.get("minutos_anterior")),
        "escuchas": _e(sem.get("escuchas")),
        "dias": dias,
        "artista": ({"nombre": _t(art.get("nombre")), "veces": _e(art.get("veces")),
                     "cancion": _cancion(art.get("cancion"))} if art and _t(art.get("nombre")) else None),
        "cancion": can,
        "veces_cancion": _e(can.get("veces")) if can else 0,
        "racha_artista": ({"nombre": _t(rac.get("nombre")), "dias": _e(rac.get("dias")),
                           "cancion": _cancion(rac.get("cancion"))}
                          if rac and _t(rac.get("nombre")) and _e(rac.get("dias")) >= 2 else None),
        "racha_dias": _e(r.get("racha_dias")),
        "hora": max(0, min(23, _e(hor.get("hora")))) if hor and hor.get("hora") is not None else None,
        "generos": [_t(g.get("nombre")) for g in (r.get("generos") if isinstance(r.get("generos"), list) else [])
                    if isinstance(g, dict) and _t(g.get("nombre"))],
        "nivel": (r.get("nivel") if r.get("nivel") in NIVELES else "amigos") if es_mio else None,
        "menor": r.get("menor") is True if es_mio else False,
    }


# ------------------------------------------------------------ textos
def texto_minutos(m):
    """«45 min», «2 h», «2 h 15 min»."""
    m = max(0, int(m))
    if m < 60:
        return f"{m} min"
    h, r = divmod(m, 60)
    return f"{h} h" if r == 0 else f"{h} h {r} min"


def texto_hora(h):
    """«las 11 de la noche», «la 1 de la madrugada», «las 12 del mediodía»."""
    h12 = 12 if h % 12 == 0 else h % 12
    art = "la" if h12 == 1 else "las"
    if h == 0:
        parte = "de la noche"
    elif h < 6:
        parte = "de la madrugada"
    elif h < 12:
        parte = "de la mañana"
    elif h == 12:
        parte = "del mediodía"
    elif h < 20:
        parte = "de la tarde"
    else:
        parte = "de la noche"
    return f"{art} {h12} {parte}"


def cambio(e):
    """% más (o menos) que la semana anterior, o None si no hay con qué comparar."""
    if e["minutos_anterior"] <= 0 or e["minutos"] <= 0:
        return None
    return round((e["minutos"] - e["minutos_anterior"]) * 100 / e["minutos_anterior"])


def texto_cambio(e):
    c = cambio(e)
    if c is None:
        return "de música esta semana"
    if c == 0:
        return "lo mismo que la semana pasada"
    return f"{c} % más que la semana pasada" if c > 0 else f"{-c} % menos que la semana pasada"


def frase_destacada(e, propio=False, nombre=""):
    """La frase grande: la racha con un artista o, si no, su artista de la semana."""
    quien = (nombre or "").strip()
    r = e.get("racha_artista")
    if r:
        verbo = "Llevas" if propio else (f"{quien} lleva" if quien else "Lleva")
        return f"{verbo} {r['dias']} días seguidos escuchando a {r['nombre']}"
    a = e.get("artista")
    if a:
        if propio:
            return f"Tu artista de la semana es {a['nombre']}"
        return f"El artista de la semana de {quien} es {a['nombre']}" if quien \
            else f"Su artista de la semana es {a['nombre']}"
    return ""


def cancion_destacada(e):
    r, a = e.get("racha_artista"), e.get("artista")
    return (r and r.get("cancion")) or (a and a.get("cancion")) or e.get("cancion")


def pastillas(e):
    """Las frases cortas de abajo (hora favorita, racha de días, géneros)."""
    out = []
    if e.get("hora") is not None:
        out.append(f"Sobre {texto_hora(e['hora'])}")
    if e.get("racha_dias", 0) >= 2:
        out.append(f"{e['racha_dias']} días seguidos con música")
    out.extend(e.get("generos", [])[:2])
    return out


def explicacion_nivel(nivel, menor=False):
    nombre, detalle = NIVELES.get(nivel, NIVELES["amigos"])
    if menor and nivel in ("seguidores", "todos"):
        return f"Por tu edad, solo te ven tus amigos aunque elijas «{nombre}»."
    return detalle


def es_comunidad(c):
    return _t((c or {}).get("clave")).startswith("sub:")


def subida_de(c):
    """Una canción de la Comunidad como la «subida» que entiende el reproductor del escritorio."""
    return {"id": _t(c.get("subida_id")) or _t(c.get("clave"))[4:], "titulo": _t(c.get("titulo")),
            "artista": _t(c.get("artista")), "album": _t(c.get("album")), "duracion": _e(c.get("duracion")),
            "ruta": _t(c.get("ruta")), "portada": _t(c.get("portada")), "usuario": _t(c.get("usuario")),
            "estado": "publicada"}


def pista_de(c):
    """Una canción de YouTube lista para sonar."""
    vid = _t(c.get("video_id")) or (_t(c.get("clave"))[3:] if _t(c.get("clave")).startswith("yt:") else "")
    return {"tipo": "pista", "clave": f"yt:{vid}", "video_id": vid, "titulo": _t(c.get("titulo")),
            "artista": _t(c.get("artista")),
            "miniatura": _t(c.get("miniatura")) or (f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg" if vid else ""),
            "duracion": _e(c.get("duracion"))}


# ------------------------------------------------------------ servidor
class EstadisticasApi:
    """Llama a las funciones de supabase/estadisticas_perfil.sql. Sin el archivo aplicado, las lecturas
    devuelven None (nada se rompe); sin red, se lanza SinConexion. Bloquean: úsalas en segundo plano."""

    def __init__(self, sesion):
        self.sesion = sesion

    def _leer(self, nombre, **p):
        try:
            return self.sesion.rpc(nombre, **p)
        except SinConexion:
            raise
        except ErrorNube:
            return None

    def de(self, usuario):
        u = (usuario or "").strip().lstrip("@").lower()
        return estadisticas_limpias(self._leer("perfil_estadisticas", p_usuario=u))

    def ajustar(self, nivel):
        if nivel not in NIVELES:
            raise ValueError("nivel no valido")
        return self.sesion.rpc("ajustar_estadisticas", p_nivel=nivel)


def api_de(ctx):
    cuenta = getattr(ctx, "cuenta", None) or {}
    s = cuenta.get("sesion")
    if s is not None and getattr(s, "access", ""):
        return EstadisticasApi(s)
    return None
