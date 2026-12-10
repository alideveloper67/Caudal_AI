# -*- coding: utf-8 -*-
"""Cuándo rehacer lo que se arma «para ti» (mixes diarios, «Descubre para ti», «Canciones para ti»).

Igual que la app móvil (app/lib/nucleo/frescura_gustos.dart). Antes cada lista automática se armaba UNA vez
al día con la fecha como única llave: lo que escucharas, marcaras con me gusta o saltaras después no la
cambiaba hasta el día siguiente. Ahora cada lista guarda la huella de tu gusto con la que se armó (cuántas
escuchas, me gusta y saltos había) y se rehace cuando esa huella cambia lo bastante (`hay_que_rehacer`).

Mientras una lista está sonando no se toca (`en_uso`): se rehace al volver.
"""

import time
from datetime import datetime, timedelta

ESCUCHAS_PARA_REHACER = 8        # con tantas escuchas nuevas se rehace
SALTOS_PARA_REHACER = 3          # con tantos saltos nuevos se rehace
VIEJO = timedelta(hours=3)       # pasado esto, cualquier cambio basta
PAUSA = timedelta(minutes=5)     # entre dos armados seguidos (no se pide la radio a cada rato)


def _sin_uso():
    return set()


# Los id de contexto que están sonando ahora (lo pone la interfaz, que conoce el reproductor).
en_uso = _sin_uso


def sonando(ids):
    """¿Está sonando alguno de `ids`? Nunca falla."""
    try:
        u = en_uso() or set()
        return any(str(i) in u for i in ids)
    except Exception:  # noqa: BLE001
        return False


def total_saltos(guardado):
    """Suma de los saltos guardados por el recomendador (estado «saltos»)."""
    if not isinstance(guardado, dict):
        return 0
    total = 0
    for v in (guardado.get("canciones") or {}).values():
        try:
            if int(v) > 0:
                total += int(v)
        except (TypeError, ValueError):
            pass
    hoy = guardado.get("hoy") or {}
    if isinstance(hoy, dict):
        # el escritorio lo guarda en «vids» y la app en «ids»
        lista = hoy.get("vids") or hoy.get("ids") or []
        if isinstance(lista, list):
            total += len(lista)
    return total


def huella_vacia():
    return {"escuchas": 0, "ultima_escucha": 0, "me_gusta": 0, "ultimo_me_gusta": 0.0, "saltos": 0}


def leer_huella(col):
    """La huella de ahora: tres consultas mínimas. Nunca falla (sin base, ceros)."""
    h = huella_vacia()
    try:
        f = col.con.execute("SELECT MAX(id) m, COUNT(*) n FROM reproducciones").fetchone()
        h["escuchas"] = int(f[1] or 0)
        h["ultima_escucha"] = int(f[0] or 0)
    except Exception:  # noqa: BLE001
        pass
    try:
        f = col.con.execute("SELECT COUNT(*) n, MAX(fecha) u FROM me_gusta").fetchone()
        h["me_gusta"] = int(f[0] or 0)
        h["ultimo_me_gusta"] = float(f[1] or 0)
    except Exception:  # noqa: BLE001
        pass
    try:
        h["saltos"] = total_saltos(col.estado("saltos", None))
    except Exception:  # noqa: BLE001
        pass
    return h


def de_json(j):
    """La huella guardada, o None si no la hay (algo armado con la versión anterior)."""
    if not isinstance(j, dict):
        return None

    def n(v):
        try:
            return int(float(v or 0))
        except (TypeError, ValueError):
            return 0
    try:
        u = float(j.get("ultimo_me_gusta") or 0)
    except (TypeError, ValueError):
        u = 0.0
    return {"escuchas": n(j.get("escuchas")), "ultima_escucha": n(j.get("ultima_escucha")),
            "me_gusta": n(j.get("me_gusta")), "ultimo_me_gusta": u, "saltos": n(j.get("saltos"))}


def variante(h):
    """Un número que cambia cuando cambia el gusto: semilla para barajar distinto cada vez."""
    h = h or huella_vacia()
    return (int(h["escuchas"]) * 31 + int(h["me_gusta"]) * 17 + int(h["saltos"]) * 7
            + int(float(h["ultimo_me_gusta"])))


def hay_que_rehacer(dia, huella, cuando, hoy, ahora, momento):
    """¿Hay que rehacer lo guardado? Las mismas reglas que la app:

    * otro día, o sin huella: sí;
    * menos de PAUSA desde el último armado: no (salvo otro día);
    * historial borrado (menos escuchas que antes): sí;
    * un me gusta nuevo o quitado: sí;
    * ESCUCHAS_PARA_REHACER escuchas o SALTOS_PARA_REHACER saltos nuevos: sí;
    * con más de VIEJO de antigüedad, cualquier escucha o salto nuevo: sí.

    `cuando` en milisegundos desde 1970 (como la app); `momento` es un datetime."""
    if dia != hoy or huella is None:
        return True
    edad = None
    if cuando is not None:
        edad = momento - datetime.fromtimestamp(float(cuando) / 1000.0)
    if edad is not None and timedelta(0) <= edad < PAUSA:
        return False
    nuevas = ahora["escuchas"] - huella["escuchas"]
    if nuevas < 0 or ahora["ultima_escucha"] < huella["ultima_escucha"]:
        return True
    if ahora["me_gusta"] != huella["me_gusta"] or ahora["ultimo_me_gusta"] != huella["ultimo_me_gusta"]:
        return True
    saltos = ahora["saltos"] - huella["saltos"]
    if nuevas >= ESCUCHAS_PARA_REHACER or saltos >= SALTOS_PARA_REHACER:
        return True
    cambio = nuevas > 0 or saltos != 0 or ahora["ultima_escucha"] != huella["ultima_escucha"]
    return cambio and (edad is None or edad >= VIEJO)


def hay_que_rehacer_guardado(guardado, ahora, momento, hoy):
    """Lo mismo leyendo lo guardado con las claves de siempre (dia, huella, cuando)."""
    if not isinstance(guardado, dict):
        return True
    c = guardado.get("cuando")
    return hay_que_rehacer(guardado.get("dia") if isinstance(guardado.get("dia"), str) else None,
                           de_json(guardado.get("huella")),
                           c if isinstance(c, (int, float)) else None, hoy, ahora, momento)


def ms(momento=None):
    """Milisegundos desde 1970 (como guarda la app)."""
    return int((momento.timestamp() if momento else time.time()) * 1000)
