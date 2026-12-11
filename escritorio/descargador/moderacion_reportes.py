"""Historias destacadas reportadas (supabase/historias_destacadas.sql: destacadas_reportadas y
destacadas_moderar), para quien tiene el módulo «revision» de la moderación (y los dueños de Caudal).
Con 3 reportes de personas distintas una destacada se oculta sola hasta que alguien decida.

(Los fondos de perfil reportados, solo de los dueños, se revisan en la app.)"""

from . import historias as H

REPORTES_PARA_OCULTAR = 3


def _motivos(v):
    vistos, salida = set(), []
    for x in v if isinstance(v, list) else []:
        t = ("" if x is None else str(x)).strip()
        if t and t.lower() not in vistos:
            vistos.add(t.lower())
            salida.append(t)
    return salida


def destacada_reportada(v):
    """{id, historia, usuario, retirada, reportes, motivos}; None si no sirve."""
    if not isinstance(v, dict):
        return None
    h = H.historia_limpia(v)
    if h is None:
        return None
    h["vence"], h["vista"], h["es_mia"], h["destacada"] = None, True, False, True
    return {"id": h["id"], "historia": h, "usuario": H._s(v.get("usuario")).strip(),
            "retirada": v.get("retirada") is True, "reportes": max(0, H._i(v.get("reportes"))),
            "motivos": _motivos(v.get("motivos"))}


def destacadas_reportadas(social):
    """Lo que espera revisión. Lanza el error del servidor (legible) si no hay permiso."""
    filas = social.sesion.rpc("destacadas_reportadas") or []
    return [d for d in (destacada_reportada(f) for f in filas) if d is not None]


def moderar_destacada(social, item, mantener):
    """mantener=True la deja (los reportes ya no la ocultan); False la retira para todos."""
    social.sesion.rpc("destacadas_moderar", p_item=int(item), p_retirar=not mantener)
