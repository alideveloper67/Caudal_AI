# -*- coding: utf-8 -*-
"""«Reto de DJ» semanal (igual que app/lib/nucleo/reto_dj.dart).

Cada semana hay 5 canciones obligatorias; la gente graba un set en los Platos que
las use, lo sube a la Comunidad (como siempre) y lo inscribe aquí. Los demás votan
(hasta 3 sets por semana) y al cerrar la semana se reparten las insignias de oro,
plata y bronce. Las semanas se crean solas en la base (supabase/retos_dj.sql).

Sin Qt: se prueba solo (escritorio/pruebas/test_reto_dj.py).
"""

import json
import re

from . import nube

VOTOS_MAX = 3
_VID = re.compile(r"^[A-Za-z0-9_-]{11}$")
_MESES = ("enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre",
          "octubre", "noviembre", "diciembre")


class ErrorReto(Exception):
    """Algo que se le puede contar tal cual a la persona."""


def _n(v, defecto=0):
    try:
        return int(float(v))
    except (TypeError, ValueError):
        return defecto


def _t(v):
    return "" if v is None else str(v)


def mensaje_de_error(estado, cuerpo):
    """La frase para la persona: las de retos_dj.sql tal cual."""
    d = cuerpo
    if isinstance(cuerpo, (str, bytes)):
        try:
            d = json.loads(cuerpo)
        except ValueError:
            d = None
    msg = _t(d.get("message")) if isinstance(d, dict) else ""
    codigo = _t(d.get("code")) if isinstance(d, dict) else ""
    if codigo == "P0001" and msg:
        return msg
    if codigo == "PGRST202" or "could not find the function" in msg.lower():
        return "El reto de DJ todavía no está activo en el servidor de Caudal."
    if estado == 401 or codigo == "42501":
        return "Entra con tu cuenta para usar el reto de DJ."
    if estado == 429:
        return "Demasiados intentos seguidos. Espera un momento."
    if estado >= 500 or estado == 0:
        return "No pudimos hablar con Caudal. Revisa tu internet y vuelve a probar."
    return "Algo falló. Vuelve a intentarlo."


def llamada_de(sesion):
    """f(nombre, **parametros) que llama a /rest/v1/rpc/<nombre> con la sesión de la cuenta."""
    def llamar(nombre, **parametros):
        try:
            r = nube._peticion("POST", f"/rest/v1/rpc/{nombre}", token=sesion.token(), json=parametros)
        except nube.ErrorNube as e:
            raise ErrorReto(str(e) or mensaje_de_error(0, None)) from e
        if r.status_code >= 400:
            raise ErrorReto(mensaje_de_error(r.status_code, r.text))
        if not (r.text or "").strip():
            return None
        try:
            return r.json()
        except ValueError:
            return None
    return llamar


# ================================================================ lectura

def leer_cancion(c):
    if not isinstance(c, dict) or not _VID.match(_t(c.get("video_id"))):
        return None
    return {"video_id": _t(c["video_id"]), "titulo": _t(c.get("titulo")) or "Sin título",
            "artista": _t(c.get("artista")), "miniatura": _t(c.get("miniatura")),
            "duracion": _n(c.get("duracion"))}


def leer_autor(a):
    if not isinstance(a, dict):
        return {"usuario": "", "nombre": "", "anonimo": True}
    return {"usuario": _t(a.get("usuario")), "nombre": _t(a.get("nombre")), "anonimo": a.get("anonimo") is True}


def autor_visible(a):
    """«@usuario» o «Un DJ de la comunidad»."""
    if a.get("anonimo") or not a.get("usuario"):
        return a.get("nombre") or "Un DJ de la comunidad"
    return "@" + a["usuario"]


def leer_set(s):
    if not isinstance(s, dict) or s.get("id") is None:
        return None
    sub = s.get("subida") if isinstance(s.get("subida"), dict) else None
    return {
        "id": _n(s["id"]), "titulo": _t(s.get("titulo")) or "Set sin título", "votos": _n(s.get("votos")),
        "puesto": None if s.get("puesto") is None else _n(s.get("puesto")),
        "mio": s.get("mio") is True, "vote": s.get("vote") is True, "autor": leer_autor(s.get("autor")),
        "subida": None if sub is None else {k: sub.get(k) for k in
                                            ("id", "titulo", "artista", "duracion", "ruta", "portada", "estado", "usuario")},
    }


def leer_insignia(i):
    if not isinstance(i, dict) or _n(i.get("puesto")) <= 0:
        return None
    return {"puesto": _n(i["puesto"]), "votos": _n(i.get("votos")), "titulo": _t(i.get("titulo")),
            "autor": leer_autor(i.get("autor"))}


def leer_semana(d):
    if not isinstance(d, dict):
        return None
    lista = lambda v, f: [x for x in (f(y) for y in (v if isinstance(v, list) else [])) if x]  # noqa: E731
    return {
        "semana": _t(d.get("semana")), "existe": d.get("existe") is True, "abierto": d.get("abierto") is True,
        "cerrado": d.get("cerrado") is True, "inicio": _n(d.get("desde")), "fin": _n(d.get("hasta")),
        "ahora": _n(d.get("ahora")), "canciones": lista(d.get("canciones"), leer_cancion),
        "votos_max": _n(d.get("votos_max"), VOTOS_MAX) if d.get("votos_max") is not None else VOTOS_MAX,
        "mis_votos": _n(d.get("mis_votos")), "participantes": _n(d.get("participantes")),
        "mi_set": leer_set(d.get("mi_set")), "sets": lista(d.get("sets"), leer_set),
        "insignias": lista(d.get("insignias"), leer_insignia),
    }


def leer_resumen(d):
    if not isinstance(d, dict):
        return None
    g = d.get("ganador")
    return {"semana": _t(d.get("semana")), "abierto": d.get("abierto") is True,
            "participantes": _n(d.get("participantes")),
            "ganador": leer_insignia(dict(g, puesto=1)) if isinstance(g, dict) else None}


# ================================================================ textos

def nombre_insignia(puesto):
    return {1: "Oro", 2: "Plata", 3: "Bronce"}.get(puesto, "")


def votos_libres(s):
    return max(0, min(s["votos_max"], s["votos_max"] - s["mis_votos"]))


def texto_tiempo(s):
    """«Quedan 3 días», «Quedan 5 horas», «Terminó»."""
    if not s.get("abierto") or s.get("fin", 0) <= s.get("ahora", 0):
        return "Terminó"
    h = (s["fin"] - s["ahora"]) // 3600000
    if h >= 48:
        return f"Quedan {h // 24} días"
    if h >= 1:
        return "Queda 1 hora" if h == 1 else f"Quedan {h} horas"
    return "Queda menos de una hora"


def fecha(iso):
    """«2026-11-30» → «30 de noviembre»."""
    m = re.match(r"^(\d{4})-(\d{2})-(\d{2})", iso or "")
    if not m or not 1 <= int(m.group(2)) <= 12:
        return iso or ""
    return f"{int(m.group(3))} de {_MESES[int(m.group(2)) - 1]}"


def pista_de_cancion(c):
    from .catalogo import nueva_pista
    artistas = [{"nombre": c["artista"], "id": ""}] if c.get("artista") else []
    return nueva_pista(c["video_id"], titulo=c["titulo"], artistas=artistas, duracion=c.get("duracion") or 0,
                       miniatura=c.get("miniatura") or "")


# ================================================================ llamadas

class RetoDj:
    """Las funciones de supabase/retos_dj.sql. `llamar(nombre, **p)` se cambia en las pruebas."""

    def __init__(self, llamar):
        self._llamar = llamar

    @classmethod
    def de(cls, sesion):
        return cls(llamada_de(sesion))

    def actual(self):
        return leer_semana(self._llamar("reto_dj_actual"))

    def semana(self, lunes):
        return leer_semana(self._llamar("reto_dj_semana", p_semana=lunes))

    def semanas(self, cuantas=8):
        r = self._llamar("reto_dj_semanas", p_cuantas=int(cuantas))
        return [x for x in (leer_resumen(y) for y in (r if isinstance(r, list) else [])) if x]

    def mis_sets(self):
        r = self._llamar("reto_dj_mis_sets")
        return [x for x in (r if isinstance(r, list) else []) if isinstance(x, dict) and x.get("id")]

    def participar(self, subida_id, temas, titulo=""):
        t = (titulo or "").strip()
        return leer_semana(self._llamar("reto_dj_participar", p_subida=subida_id, p_temas=list(temas),
                                        p_titulo=t or None))

    def retirar(self):
        return leer_semana(self._llamar("reto_dj_retirar"))

    def votar(self, set_id, voto):
        return leer_semana(self._llamar("reto_dj_votar", p_set=int(set_id), p_voto=bool(voto)))

    def insignias_de(self, usuario):
        r = self._llamar("reto_dj_insignias_de", p_usuario=usuario)
        if not isinstance(r, list):
            return None
        return [(_t(x.get("semana")), _n(x.get("puesto"))) for x in r if isinstance(x, dict)]


def explicar(e):
    if isinstance(e, (ErrorReto, nube.ErrorNube)):
        return str(e)
    return "Algo falló. Vuelve a intentarlo."
