# -*- coding: utf-8 -*-
"""«Orden de DJ» de la Fiesta: en qué orden poner lo que piden los invitados para
que se pueda mezclar bien, sin olvidar lo que la gente votó.

Igual que `app/lib/nucleo/fiesta_dj.dart` (mismas constantes, mismas cuentas y
mismos desempates: el teléfono y la PC dan el mismo orden).

Se elige la siguiente de una en una, desde lo que suena ahora (voraz):
    costo(c) = paso(anterior → c) − empujón de los votos − premio por esperar
* paso: `mezcla_dj.costo_union` (tempo, tonalidad Camelot y salto de energía) más 1
  si la energía baja de golpe (más de 0,1). Sin nada antes: 3 + 3 × energía (mejor
  empezar tranquilo). Sin ritmo conocido en alguna de las dos: 6.
* votos: 1,5 por voto, hasta 6.
* espera: 0,25 por cada canción pedida después, hasta 2.
A igualdad, la que se pidió antes.
"""

from . import mezcla_dj

PESO_VOTO = 1.5
TOPE_VOTOS = 6.0
COSTO_SIN_RITMO = 6.0
CASTIGO_BAJADA = 1.0
PREMIO_ESPERA = 0.25
TOPE_ESPERA = 2.0


def _num(v):
    try:
        return float(v) if v is not None else None
    except (TypeError, ValueError):
        return None


def ritmo(bpm=None, energia=None, camelot=None, tono_conf=None):
    """El análisis mínimo {bpm, energia, camelot, tono_conf} o None si no hay tempo válido."""
    b = _num(bpm)
    if b is None or b < 40 or b > 240:
        return None
    e = _num(energia)
    t = _num(tono_conf)
    return {"bpm": b, "energia": max(0.0, min(1.0, 0.5 if e is None else e)),
            "camelot": str(camelot or ""), "tono_conf": max(0.0, min(1.0, t or 0.0))}


def _valido(an):
    b = _num((an or {}).get("bpm"))
    return b is not None and 40 <= b <= 240


def _energia(an):
    e = _num((an or {}).get("energia"))
    return max(0.0, min(1.0, 0.5 if e is None else e))


def costo_paso(anterior, c):
    """Lo que cuesta poner `c` después de `anterior` (análisis o None)."""
    ok = c is not None and _valido(c)
    if anterior is None or not _valido(anterior):
        return 3.0 + 3.0 * _energia(c) if ok else COSTO_SIN_RITMO
    if not ok:
        return COSTO_SIN_RITMO
    x = mezcla_dj.costo_union(anterior, c)
    if _energia(c) < _energia(anterior) - 0.1:
        x += CASTIGO_BAJADA
    return x


def orden(cola, actual=None):
    """`cola`: [(id, votos, ritmo o None)]. Devuelve los ids en el orden en que deben sonar."""
    restantes = sorted(cola, key=lambda c: c[0])
    n = len(restantes)
    espera = {c[0]: max(0.0, min(TOPE_ESPERA, PREMIO_ESPERA * (n - 1 - i))) for i, c in enumerate(restantes)}
    salida = []
    anterior = actual if actual is not None and _valido(actual) else None
    while restantes:
        mejor, costo_mejor = 0, float("inf")
        for i, (cid, votos, r) in enumerate(restantes):
            costo = costo_paso(anterior, r) - max(0.0, min(TOPE_VOTOS, PESO_VOTO * votos)) - espera[cid]
            if costo < costo_mejor - 1e-9:
                costo_mejor, mejor = costo, i
        cid, _v, r = restantes.pop(mejor)
        salida.append(cid)
        if r is not None and _valido(r):
            anterior = r
    return salida


def texto_ritmo(r):
    """«124 BPM · 8A · energía alta» ('' si no se sabe nada)."""
    if not r or not _valido(r):
        return ""
    from . import armonia
    e = _energia(r)
    energia = "energía alta" if e >= 0.66 else ("energía media" if e >= 0.33 else "energía baja")
    partes = [f"{int(float(r['bpm']) + 0.5)} BPM"]       # redondeo como Dart (.round())
    tono = armonia.tono_fiable(r)
    if tono:
        partes.append(tono)
    partes.append(energia)
    return " · ".join(partes)
