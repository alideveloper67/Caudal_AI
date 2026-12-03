# -*- coding: utf-8 -*-
"""«El año de Caudal»: lo que más sonó entre todos y en qué puesto estás tú entre los oyentes de un artista.

Solo si tú lo eliges («Sumar mi año»), se manda a la nube un resumen anónimo de tu año: tus minutos, tus
50 artistas con sus minutos y tus 25 canciones más escuchadas. Nada de tu historial ni de tus horas, y nunca
archivos de tu equipo. La nube (supabase/resumen_comunidad.sql) solo devuelve totales de 20 personas o más.

Si la nube todavía no tiene estas funciones, o no hay red ni sesión, todo devuelve None y el capítulo no
sale: nunca un error en pantalla. Igual que app/lib/nucleo/resumen_comunidad.dart."""

import json

from . import mixes
from .config import carpeta_datos

MAX_ARTISTAS = 50
MAX_CANCIONES = 25

TEXTO_PERMISO = ("Si sumas tu año, Caudal manda a la comunidad un resumen sin tu nombre: tus minutos del año, "
                 "tus 50 artistas con sus minutos y tus 25 canciones más escuchadas. Nada de tu historial ni de "
                 "tus horas. Nadie puede ver lo tuyo: solo se muestran totales de 20 personas o más. Puedes "
                 "dejar de compartirlo cuando quieras.")


def _archivo():
    return carpeta_datos() / "resumen_comunidad.json"


def eligio_compartir():
    """True si dijo que sí, False si dijo que no, None si aún no se le preguntó."""
    try:
        d = json.loads(_archivo().read_text(encoding="utf-8"))
        v = d.get("compartir")
        return v if isinstance(v, bool) else None
    except (OSError, ValueError, AttributeError):
        return None


def guardar_eleccion(si):
    try:
        _archivo().write_text(json.dumps({"compartir": bool(si)}), encoding="utf-8")
    except OSError:
        pass


def aporte_de(res):
    """Lo que se manda (puro): nada que identifique a la persona ni archivos locales."""
    artistas = [{"nombre": str(a["nombre"])[:120], "minutos": int(a["minutos"])}
                for a in (res.get("artistas_minutos") or []) if str(a.get("nombre") or "").strip()
                and int(a.get("minutos") or 0) >= 1][:MAX_ARTISTAS]
    canciones = []
    veces = list(res.get("top_pistas_veces") or [])
    for i, p in enumerate(res.get("top_pistas") or []):
        clave = str(p.get("clave") or "")
        # los archivos del equipo nunca salen (su clave puede llevar la ruta)
        if not clave or clave.startswith("local") or ":" not in clave:
            continue
        arts = mixes.artistas_de(p)
        canciones.append({"clave": clave[:120], "titulo": (str(p.get("titulo") or "").strip() or "Sin título")[:200],
                          "artista": (arts[0][1] if arts else str(p.get("artista") or ""))[:200],
                          "escuchas": max(1, int(veces[i] if i < len(veces) else 1))})
    return {"p_anio": int(res["anio"]), "p_minutos": int(res.get("minutos") or 0),
            "p_artistas": artistas, "p_canciones": canciones[:MAX_CANCIONES]}


def _sesion(ctx):
    cuenta = getattr(ctx, "cuenta", None) or {}
    s = cuenta.get("sesion") if isinstance(cuenta, dict) else None
    return s if s is not None and hasattr(s, "rpc") else None


def _limpio_top(d):
    if not isinstance(d, dict) or not d.get("suficiente"):
        return None
    artistas = [{"nombre": str(a.get("nombre") or ""), "oyentes": int(a.get("oyentes") or 0)}
                for a in d.get("artistas") or [] if isinstance(a, dict) and a.get("nombre")]
    canciones = [{"titulo": str(c.get("titulo") or ""), "artista": str(c.get("artista") or ""),
                  "oyentes": int(c.get("oyentes") or 0)}
                 for c in d.get("canciones") or [] if isinstance(c, dict) and c.get("titulo")]
    if not artistas and not canciones:
        return None
    return {"oyentes": int(d.get("oyentes") or 0), "artistas": artistas[:5], "canciones": canciones[:5]}


def _limpio_puestos(d):
    if not isinstance(d, list):
        return []
    salida = []
    for x in d:
        if isinstance(x, dict) and x.get("artista") and isinstance(x.get("top"), (int, float)):
            salida.append({"artista": str(x["artista"]), "top": int(x["top"]), "oyentes": int(x.get("oyentes") or 0)})
    return salida[:3]


def leer_comunidad(sesion, res, compartir):
    """{oyentes, artistas, canciones, puestos} o None si no hay nada que mostrar. Bloquea: segundo plano.
    Con `compartir`, primero suma tu año (anónimo) y luego pide tus puestos."""
    if sesion is None or not res or not res.get("hay_datos"):
        return None
    try:
        top = _limpio_top(sesion.rpc("resumen_comunidad_top", p_anio=int(res["anio"])))
    except Exception:  # noqa: BLE001 - sin red, sin sesión o la nube aún sin estas funciones
        return None
    if top is None:
        return None
    top["puestos"] = []
    if compartir:
        try:
            sesion.rpc("resumen_comunidad_aportar", **aporte_de(res))
            top["puestos"] = _limpio_puestos(sesion.rpc("resumen_comunidad_mis_puestos", p_anio=int(res["anio"])))
        except Exception:  # noqa: BLE001
            pass
    return top


def dejar_de_compartir(sesion, anio=None):
    guardar_eleccion(False)
    if sesion is None:
        return False
    try:
        return sesion.rpc("resumen_comunidad_borrar", p_anio=anio) is True
    except Exception:  # noqa: BLE001
        return False


def frase_puesto(p):
    """«Estás en el 5 % que más escuchó a Bad Bunny»."""
    return f"Estás en el {p['top']} % que más escuchó a {p['artista']}"
