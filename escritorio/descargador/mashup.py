# -*- coding: utf-8 -*-
"""Mashup automático: la voz de una canción (A) sobre la música de otra (B).

Tres partes, de lo puro a lo que suena:

1. **Elegir la pareja** (`puntuar_par`, `mejores_pares`): de un grupo de canciones (el set del Mezclador, una lista,
   Tus me gusta) salen las parejas «voz de A sobre la música de B» que mejor encajan, con nota de 0 a 100:

   - tonalidad (35 %): Camelot igual, relativa o vecina; si no encaja tal cual, se prueba a subir o bajar la voz
     1 o 2 semitonos (rubberband, sin cambiar la velocidad). Cada semitono cuesta: se prefiere no transponer, pero
     caer justo en la tonalidad de B con un semitono vale más que quedarse en la vecina;
   - tempo (30 %): la voz se estira al tempo de B, como mucho un 8 % (se admite la mitad o el doble);
   - voz (20 %): cuánto canta A (de sus partes separadas o de una estimación rápida con un trozo);
   - estructura (15 %): que B tenga cuerpo largo donde poner la voz y que A tenga partes fuertes que cantar.

2. **Planear** (`planear`): sobre la rejilla de compases del análisis v3 (`rejilla`, `uno`, `frases`,
   `secciones`), las frases de 8 compases de A que tienen voz se colocan, en su orden, sobre las frases del
   cuerpo de B, de inicio de frase a inicio de frase. Se salta la intro de B (quedan como mucho 8 compases de
   entrada) y se conserva su salida. Si sobra cuerpo de B, se salta hasta la salida en un inicio de frase.

3. **Renderizar** (`renderizar`, `crear`): separa las dos canciones (`separacion.separar`, en caché), estira cada
   tramo de voz de A justo al largo de su hueco en B con rubberband (tono fijo, o transpuesto exacto), la nivela,
   baja un poco los medios de B mientras suena la voz (como un compresor con cadena lateral), funde las uniones,
   normaliza el volumen a -14 LUFS (EBU R128, `loudnorm` en dos pasadas) y guarda FLAC y MP3.

Todo en español y sin Qt: la ventana está en `ui/mashup_ui.py`.
"""

import json
import math
import os
import re
import subprocess
import threading
import time
from pathlib import Path

from . import armonia

TASA = 44100
MAX_TEMPO = 0.08                 # como mucho un 8 % de estiramiento
MAX_SEMITONOS = 2
COSTO_SEMITONO = 0.12            # lo que resta cada semitono de transposición
PUNTOS_TONO = {"misma": 1.0, "relativa": 0.9, "adyacente": 0.75, "impulso": 0.3, "diagonal": 0.3,
               "choca": 0.0}
TONO_MINIMO = 0.6                # por debajo, la voz desafina sobre esa música
PESOS = {"tono": 0.35, "tempo": 0.30, "voz": 0.20, "estructura": 0.15}
COMPASES_FRASE = 8
ENTRADA_MAX_COMPASES = 8         # de la intro de B quedan como mucho 8 compases
UMBRAL_VOZ = 0.3                 # voz / mezcla (en amplitud, -10 dB) para que un compás cuente como cantado
VOZ_DESDE, VOZ_HASTA = 250.0, 5000.0   # banda en la que se mide la voz (ver `solo_banda_de_voz`)
VOZ_CORTE_GRAVES = 150           # Hz: la voz del mashup se limpia de graves por debajo de esto
UMBRAL_FRASE = 0.4               # parte de los compases de una frase con voz para usarla
VOZ_SOBRE_MUSICA_DB = 1.0        # la voz queda 1 dB por encima de la música donde canta
DUCK_DB = 4.5                    # lo que bajan los medios de B (300 Hz–4 kHz) cuando la voz está a tope
OBJETIVO_LUFS = -14.0
TECHO_DBTP = -1.0
RANGO_LRA = 11.0
FUNDIDO_UNION = 0.03             # s: fundido de las uniones de B cuando se salta un tramo
FUNDIDO_VOZ = 0.02               # s: fundido entre dos tramos de voz seguidos
PREVIA_S = 20.0                  # la prueba dura 20 s
CLAVE_VOCES = "mashup_voz"       # estado de la colección: {clave: {"presencia", "fuente", "t"}}
CLAVE_HECHOS = "mashups_hechos"  # estado de la colección: los mashups creados (para volver a ellos)
CARPETA = "Mashups"


class ErrorMashup(Exception):
    """No se pudo hacer el mashup (texto para la persona)."""


class Cancelado(Exception):
    """Se pidió parar."""


# ================================================================ elegir la pareja (puro)

def _bpm(an):
    try:
        return float((an or {}).get("bpm") or 0)
    except (TypeError, ValueError):
        return 0.0


def _limitar(v, a=0.0, b=1.0):
    return max(a, min(b, v))


def tono_para_voz(an_a, an_b):
    """Cuántos semitonos mover la voz de A para que encaje sobre B.

    {"semitonos": -2..2, "relacion": misma|relativa|adyacente|…|desconocido, "puntos": 0..1,
     "camelot": [de A, de B], "camelot_voz": código de la voz ya transpuesta, "valido": bool}

    Sin tonalidad fiable en alguna de las dos no se transpone y cuenta como «sin medir» (0,5)."""
    ca, cb = armonia.tono_fiable(an_a), armonia.tono_fiable(an_b)
    if not ca or not cb:
        return {"semitonos": 0, "relacion": "desconocido", "puntos": 0.5, "camelot": [ca, cb],
                "camelot_voz": ca, "valido": True}
    tonica, modo = armonia.tonalidad_de_camelot(ca)
    mejor = None
    for s in (0, 1, -1, 2, -2):                     # en este orden: ante un empate gana no transponer
        if abs(s) > MAX_SEMITONOS:
            continue
        cv = armonia.camelot((tonica + s) % 12, modo)
        rel = armonia.relacion_camelot(cv, cb)
        p = PUNTOS_TONO[rel] - COSTO_SEMITONO * abs(s)
        if mejor is None or p > mejor["puntos"] + 1e-9:
            mejor = {"semitonos": s, "relacion": rel, "puntos": round(max(0.0, p), 4),
                     "camelot": [ca, cb], "camelot_voz": cv}
    mejor["valido"] = mejor["puntos"] >= TONO_MINIMO
    return mejor


def tempo_para_voz(an_a, an_b):
    """Cómo se estira la voz de A para ir al tempo de B.

    {"valido", "razon" (velocidad de la voz: >1 = más rápida), "pulsos_por_compas" (pulsos de A que forman un
     compás de B: 4, o 8 / 2 si A va al doble / a la mitad), "dif" (diferencia relativa), "puntos" 0..1,
     "bpm": [A, B]}"""
    a, b = _bpm(an_a), _bpm(an_b)
    if a <= 0 or b <= 0:
        return {"valido": False, "razon": None, "pulsos_por_compas": 4, "dif": None, "puntos": 0.0,
                "bpm": [a, b]}
    mejor = None
    for k in (1.0, 2.0, 0.5):                       # pulsos de A por cada pulso de B
        razon = b * k / a
        d = abs(razon - 1.0)
        if mejor is None or d < mejor[1] - 1e-9:
            mejor = (k, d, razon)
    k, d, razon = mejor
    valido = d <= MAX_TEMPO + 1e-9
    puntos = (1.0 - 0.6 * d / MAX_TEMPO) * (1.0 if k == 1.0 else 0.9) if valido else 0.0
    return {"valido": valido, "razon": round(razon, 6), "pulsos_por_compas": int(round(4 * k)),
            "dif": round(d, 5), "puntos": round(max(0.0, puntos), 4), "bpm": [a, b]}


def puntos_voz(presencia):
    """De la parte de la canción con voz (0..1, o None si no se midió) a puntos 0..1."""
    if presencia is None:
        return 0.5
    return _limitar(float(presencia) / 0.45)


def _compases_de_tipo(an, tipos):
    total = 0
    for s in (an or {}).get("secciones") or []:
        if s.get("tipo") in tipos:
            try:
                total += int(s.get("compases") or 0)
            except (TypeError, ValueError):
                pass
    return total


def puntos_estructura(an_a, an_b):
    """Que B tenga cuerpo donde poner la voz (32 compases ya es de sobra) y que A tenga partes fuertes (estribillo,
    cuerpo o subida) que cantar."""
    if not (an_a or {}).get("secciones") or not (an_b or {}).get("secciones"):
        return 0.4
    pb = _limitar(_compases_de_tipo(an_b, ("cuerpo", "drop", "break")) / 32.0)
    pa = _limitar(_compases_de_tipo(an_a, ("cuerpo", "drop")) / 24.0)
    return round(0.6 * pb + 0.4 * pa, 4)


def puntuar_par(an_a, an_b, voz_a=None):
    """Nota (0..100) y explicación de «voz de A sobre la música de B». `voz_a`: parte de A con voz (0..1) o None."""
    tono = tono_para_voz(an_a, an_b)
    tempo = tempo_para_voz(an_a, an_b)
    pv = puntos_voz(voz_a)
    pe = puntos_estructura(an_a, an_b)
    valido = tono["valido"] and tempo["valido"] and (voz_a is None or voz_a >= 0.08)
    total = 100.0 * (PESOS["tono"] * tono["puntos"] + PESOS["tempo"] * tempo["puntos"]
                     + PESOS["voz"] * pv + PESOS["estructura"] * pe)
    return {"puntos": round(total, 1) if valido else 0.0, "valido": valido, "tono": tono, "tempo": tempo,
            "voz": voz_a, "puntos_voz": round(pv, 4), "estructura": pe}


def _clave(p):
    return str((p or {}).get("clave") or (p or {}).get("video_id") or "")


def mejores_pares(pistas, analisis, voces=None, maximo=8, por_cancion=2):
    """Las mejores parejas (voz de a, música de b) de un grupo de canciones, de mejor a peor.

    `analisis` = {clave: análisis v3}; `voces` = {clave: presencia de voz 0..1}. Cada canción sale como mucho
    `por_cancion` veces como voz y otras tantas como música, para que la lista no se llene de la misma."""
    voces = voces or {}
    con = [p for p in pistas if _bpm(analisis.get(_clave(p))) > 0]
    pares = []
    for a in con:
        for b in con:
            if _clave(a) == _clave(b):
                continue
            r = puntuar_par(analisis[_clave(a)], analisis[_clave(b)], voces.get(_clave(a)))
            if r["valido"]:
                pares.append({"a": a, "b": b, **r})
    pares.sort(key=lambda x: (-x["puntos"], _clave(x["a"]), _clave(x["b"])))
    como_voz, como_musica, salida = {}, {}, []
    for p in pares:
        ka, kb = _clave(p["a"]), _clave(p["b"])
        if como_voz.get(ka, 0) >= por_cancion or como_musica.get(kb, 0) >= por_cancion:
            continue
        como_voz[ka] = como_voz.get(ka, 0) + 1
        como_musica[kb] = como_musica.get(kb, 0) + 1
        salida.append(p)
        if len(salida) >= maximo:
            break
    return salida


def _titulo(p):
    return (p or {}).get("titulo") or "Sin título"


def texto_par(par):
    """(título, detalle) para enseñar una pareja:
    «Voz de «X» sobre la música de «Y»», «8A→8A · 124→126 BPM · voz +1 semitono · canta el 70 %»."""
    tono, tempo = par["tono"], par["tempo"]
    titulo = f"Voz de «{_titulo(par['a'])}» sobre la música de «{_titulo(par['b'])}»"
    partes = []
    ca, cb = tono["camelot"]
    if ca and cb:
        partes.append(f"{ca}→{cb}")
    else:
        partes.append("tono sin medir")
    a, b = tempo["bpm"]
    partes.append(f"{a:.0f}→{b:.0f} BPM")
    if tempo["pulsos_por_compas"] == 8:
        partes.append("voz a medio tiempo")
    elif tempo["pulsos_por_compas"] == 2:
        partes.append("voz a doble tiempo")
    s = tono["semitonos"]
    if s:
        partes.append(f"voz {'+' if s > 0 else '−'}{abs(s)} {'semitono' if abs(s) == 1 else 'semitonos'}")
    if par.get("voz") is not None:
        partes.append(f"canta el {int(round(par['voz'] * 100))} %")
    return titulo, " · ".join(partes)


def explicacion(par):
    """Una línea: «voz de X sobre la música de Y · 8A→8A · 124→126 BPM»."""
    _t, detalle = texto_par(par)
    return f"voz de {_titulo(par['a'])} sobre la música de {_titulo(par['b'])} · {detalle}"


# ================================================================ rejilla de compases (puro)

def compases_de(an, pulsos_por_compas=4):
    """(inicios de compás en segundos, índice del compás donde empieza una frase) de un análisis v3.

    Con `pulsos_por_compas` 8 o 2 (la voz va a medio o a doble tiempo de la música) los «compases» son los de
    la otra canción. Se anclan en la primera frase (o en `uno`) y siguen un poco más allá del final para que la
    última frase tenga dónde acabar."""
    from .analisis_audio import pulsos
    p = list(pulsos(an or {}))
    if len(p) < 2:
        return [], 0
    ppc = max(1, int(pulsos_por_compas))
    frases = (an or {}).get("frases") or []
    ancla = float(frases[0]) if frases else float((an or {}).get("uno") or p[0])
    j0 = min(range(len(p)), key=lambda i: abs(p[i] - ancla))
    duracion = float((an or {}).get("duracion") or p[-1])
    periodo = p[-1] - p[-2]
    while p[-1] + periodo <= duracion + periodo * ppc:
        p.append(p[-1] + periodo)
    inicio = j0 % ppc
    compases = [round(p[i], 4) for i in range(inicio, len(p), ppc)]
    return compases, (j0 - inicio) // ppc


def frases_de(compases, ancla):
    """Índices de compás donde empieza cada frase de 8 compases completa."""
    primero = ancla % COMPASES_FRASE
    return [k for k in range(primero, len(compases) - COMPASES_FRASE, COMPASES_FRASE)]


def _primer_cuerpo(an):
    for s in (an or {}).get("secciones") or []:
        if s.get("tipo") in ("cuerpo", "drop"):
            return float(s.get("inicio") or 0.0)
    v = (an or {}).get("intro_fin")
    return float(v) if v is not None else 0.0


def _inicio_salida(an, compases):
    sec = (an or {}).get("secciones") or []
    if sec and sec[-1].get("tipo") == "outro" and len(sec) >= 2:
        return float(sec[-1]["inicio"])
    v = (an or {}).get("salida_inicio")
    if v is not None:
        return float(v)
    return compases[max(0, len(compases) - 1 - 2 * COMPASES_FRASE)] if compases else 0.0


def _compas_cercano(compases, t):
    return min(range(len(compases)), key=lambda i: abs(compases[i] - t))


def actividad_por_compas(medida, compases):
    """Voz / mezcla (en amplitud) en cada compás [compases[i], compases[i+1]). `medida` = {"paso", "voz", "mezcla"}
    con la energía (suma de cuadrados) de cada cuadro de `paso` segundos. Sin mezcla que medir: 0."""
    import numpy as np
    paso = float(medida["paso"])
    voz = np.asarray(medida["voz"], np.float64)
    mez = np.asarray(medida["mezcla"], np.float64)
    av = np.concatenate([[0.0], np.cumsum(voz)])
    am = np.concatenate([[0.0], np.cumsum(mez)])
    n = len(voz)
    salida = []
    for i in range(len(compases) - 1):
        a = int(max(0, min(n, round(compases[i] / paso))))
        b = int(max(0, min(n, round(compases[i + 1] / paso))))
        ev, em = av[b] - av[a], am[b] - am[a]
        salida.append(round(math.sqrt(ev / em), 4) if em > 1e-9 and b > a else 0.0)
    return salida


def presencia_de_voz(medida, ventana_s=0.5):
    """Parte de lo que suena (0..1) en la que hay voz: ventanas de medio segundo con voz / mezcla ≥ UMBRAL_VOZ,
    sin contar los silencios."""
    import numpy as np
    paso = float(medida["paso"])
    k = max(1, int(round(ventana_s / paso)))
    voz = np.asarray(medida["voz"], np.float64)
    mez = np.asarray(medida["mezcla"], np.float64)
    n = len(voz) // k
    if n == 0:
        return 0.0
    v = voz[:n * k].reshape(n, k).sum(axis=1)
    m = mez[:n * k].reshape(n, k).sum(axis=1)
    vivas = m > max(1e-12, float(np.max(m)) * 1e-4)          # a menos de 40 dB de lo más fuerte
    if not vivas.any():
        return 0.0
    r = np.sqrt(v[vivas] / m[vivas])
    return round(float(np.mean(r >= UMBRAL_VOZ)), 4)


def planear(an_a, an_b, actividad_a, par=None):
    """El plan del mashup (sin audio): qué trozo de B suena en cada momento y qué frase de voz de A va encima.

    `actividad_a`: voz / mezcla de cada compás de A en la rejilla `compases_de(an_a, pulsos_por_compas)` (ver
    `actividad_por_compas`). Devuelve:

        {"tramos": [{"b0", "b1", "salida", "fin", "voz": None | {"a0", "a1", "razon"}, "tipo"}],
         "duracion", "bpm", "semitonos", "pulsos_por_compas", "compases_salida" (inicios de compás de B en el
         resultado), "frases_voz", "voz_desde", "voz_hasta"}

    Los tramos con voz miden una frase (8 compases) de B y llevan una frase de A estirada justo a ese largo, de
    inicio de compás a inicio de compás."""
    par = par or puntuar_par(an_a, an_b)
    tempo = par["tempo"]
    if not tempo["valido"]:
        raise ErrorMashup("Los tempos de estas dos canciones están demasiado lejos para cantar una sobre la otra.")
    db_b, ancla_b = compases_de(an_b, 4)
    db_a, ancla_a = compases_de(an_a, tempo["pulsos_por_compas"])
    if len(db_b) < 2 * COMPASES_FRASE or len(db_a) < COMPASES_FRASE + 1:
        raise ErrorMashup("Falta saber dónde cae el compás de alguna de las dos: analiza el ritmo de las dos "
                          "canciones y vuelve a intentarlo.")
    fin_b = float(an_b.get("fin_musica") or an_b.get("duracion") or db_b[-1])
    fin_b = min(fin_b, float(an_b.get("duracion") or fin_b))

    # ---- huecos en B: las frases del cuerpo, de la primera con música fuerte a la salida
    cuerpo = _primer_cuerpo(an_b)
    salida_t = _inicio_salida(an_b, db_b)
    k_salida = _compas_cercano(db_b, salida_t)
    tol = 0.25 * (db_b[1] - db_b[0])
    huecos = [k for k in frases_de(db_b, ancla_b)
              if db_b[k] >= cuerpo - tol and k + COMPASES_FRASE <= k_salida and k >= 4]
    if not huecos:
        # canción sin intro ni salida marcadas: toda frase que deje 4 compases antes
        huecos = [k for k in frases_de(db_b, ancla_b) if k >= 4 and k + COMPASES_FRASE <= k_salida]
    if not huecos:
        raise ErrorMashup(f"«{_titulo(par.get('b'))}» es demasiado corta o no tiene cuerpo donde poner una voz.")

    # ---- frases de A con voz, en su orden
    voz = []
    for k in frases_de(db_a, ancla_a):
        if k + COMPASES_FRASE >= len(db_a):
            break
        tramo = actividad_a[k:k + COMPASES_FRASE] if k < len(actividad_a) else []
        if not tramo:
            continue
        cantados = sum(1 for r in tramo if r >= UMBRAL_VOZ) / COMPASES_FRASE
        if cantados >= UMBRAL_FRASE:
            voz.append(k)
    if not voz:
        raise ErrorMashup(f"No se encontró voz en «{_titulo(par.get('a'))}»: elige una canción cantada para la voz.")

    n = min(len(voz), len(huecos))
    usados = huecos[:n]
    # ---- los tramos: entrada (sin voz), frases con voz y salida de B
    k_entrada = max(0, usados[0] - ENTRADA_MAX_COMPASES)
    tramos = []
    if usados[0] > k_entrada:
        tramos.append({"b0": db_b[k_entrada], "b1": db_b[usados[0]], "voz": None, "tipo": "entrada"})
    for i in range(n):
        kb, ka = usados[i], voz[i]
        b0, b1 = db_b[kb], db_b[kb + COMPASES_FRASE]
        a0, a1 = db_a[ka], db_a[ka + COMPASES_FRASE]
        razon = (a1 - a0) / (b1 - b0)
        if abs(razon - 1.0) > MAX_TEMPO + 0.04:
            raise ErrorMashup("La rejilla de compases de alguna canción no es fiable aquí; vuelve a analizar el "
                              "ritmo de las dos.")
        tramos.append({"b0": b0, "b1": b1, "voz": {"a0": a0, "a1": a1, "razon": round(razon, 6), "frase_a": ka},
                       "tipo": "voz"})
    fin_ult = usados[-1] + COMPASES_FRASE
    # la salida de B: desde su inicio de salida (o justo después de la última frase si ya está ahí)
    k_out = max(k_salida, fin_ult)
    if db_b[k_out] < fin_b - 0.5:
        tramos.append({"b0": db_b[k_out], "b1": fin_b, "voz": None, "tipo": "salida"})
    # posiciones en el resultado y uniones
    t = 0.0
    compases_salida = []
    for tr in tramos:
        tr["salida"] = round(t, 6)
        tr["fin"] = round(t + tr["b1"] - tr["b0"], 6)
        for c in db_b:
            if tr["b0"] - 1e-6 <= c < tr["b1"] - 1e-6:
                compases_salida.append(round(t + c - tr["b0"], 4))
        t = tr["fin"]
    tv = [tr for tr in tramos if tr["voz"]]
    return {"tramos": tramos, "duracion": round(t, 6), "bpm": _bpm(an_b), "semitonos": par["tono"]["semitonos"],
            "pulsos_por_compas": tempo["pulsos_por_compas"], "compases_salida": compases_salida,
            "frases_voz": len(tv), "voz_desde": tv[0]["salida"], "voz_hasta": tv[-1]["fin"],
            "pulso_salida": round((db_b[1] - db_b[0]) / 4.0, 6)}


def ventana_previa(plan, segundos=PREVIA_S):
    """(desde, hasta) de la prueba de 20 s: 4 s antes de que entre la voz."""
    t0 = max(0.0, plan["voz_desde"] - 4.0)
    t1 = min(plan["duracion"], t0 + segundos)
    if t1 - t0 < segundos:
        t0 = max(0.0, t1 - segundos)
    return round(t0, 4), round(t1, 4)


def unir_tramos_de_voz(plan):
    """Grupos de tramos de voz seguidos (contiguos en A y en B, con casi el mismo estiramiento): se estiran de una
    vez, sin costuras. Devuelve listas de índices de `plan["tramos"]`."""
    grupos = []
    previo = None
    for i, tr in enumerate(plan["tramos"]):
        v = tr["voz"]
        if not v:
            previo = None
            continue
        if previo is not None:
            p = plan["tramos"][previo]
            if abs(p["voz"]["a1"] - v["a0"]) < 1e-4 and abs(p["fin"] - tr["salida"]) < 1e-6 \
                    and abs(p["voz"]["razon"] - v["razon"]) < 0.002:
                grupos[-1].append(i)
                previo = i
                continue
        grupos.append([i])
        previo = i
    return grupos


# ================================================================ audio

def _ffmpeg():
    from .separacion import _ffmpeg as ff
    return ff()


def _sin_ventana():
    from .separacion import _sin_ventana as sv
    return sv()


def _mirar(cancelar):
    if cancelar is not None and cancelar.is_set():
        raise Cancelado()


def leer_audio(ruta, canales=2, tasa=TASA, filtro=None, desde=None, durante=None):
    """Audio de un archivo como (canales, muestras) float32."""
    import numpy as np
    exe = _ffmpeg()
    if not exe:
        raise ErrorMashup("Falta ffmpeg para leer el audio.")
    cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error"]
    if desde:
        cmd += ["-ss", f"{max(0.0, desde):.4f}"]
    if durante:
        cmd += ["-t", f"{durante:.4f}"]
    cmd += ["-i", str(ruta), "-vn"]
    if filtro:
        cmd += ["-af", filtro]
    cmd += ["-ac", str(canales), "-ar", str(tasa), "-f", "f32le", "-"]
    r = subprocess.run(cmd, capture_output=True, creationflags=_sin_ventana(), timeout=600)
    if r.returncode != 0:
        raise ErrorMashup("No se pudo leer el audio de una de las canciones.")
    x = np.frombuffer(r.stdout, np.float32)
    return x[:len(x) // canales * canales].reshape(-1, canales).T.copy()


def estirar(x, razon, semitonos=0, cancelar=None):
    """Estira (2, n) a `razon` de velocidad (>1 = más corto) sin cambiar el tono, o transpuesto `semitonos`
    exactos (rubberband de ffmpeg, calidad alta; ver abajo por qué sin conservar formantes). El filtro compensa su
    propio retraso pero se come el arranque: quien llama deja margen delante."""
    import numpy as np
    exe = _ffmpeg()
    if not exe:
        raise ErrorMashup("Falta ffmpeg para estirar la voz.")
    _mirar(cancelar)
    tono = 2.0 ** (semitonos / 12.0)
    # transients=crisp: los ataques quedan en su sitio (con «mixed» o «smooth» la voz llega hasta 10-30 ms antes
    # de tiempo, medido con notas sintéticas: ver pruebas/test_mashup.py).
    # smoothing=on: sin él, una nota larga y quieta puede quedar hasta un 2-3 % desafinada (medido con senos puros
    # de 220 y 330 Hz estirados un 3 %); con él queda a menos de un 0,5 %.
    # Al transponer, sin «formant=preserved» y con phase=independent: con la voz SEPARADA (que arrastra algo de
    # acordes) conservar el timbre desafinaba notas hasta un 1,5 % (un cuarto de semitono largo); así, ±1 y ±2
    # semitonos quedan todas a menos de un 0,5 % (32 notas por caso). A ±2 semitonos el cambio de timbre apenas se nota.
    filtro = f"rubberband=tempo={razon:.6f}:pitch={tono:.6f}:pitchq=quality:transients=crisp:smoothing=on"
    if semitonos:
        filtro += ":phase=independent"
    r = subprocess.run([exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-f", "f32le", "-ar", str(TASA),
                        "-ac", "2", "-i", "-", "-af", filtro, "-ar", str(TASA), "-ac", "2", "-f", "f32le", "-"],
                       input=np.ascontiguousarray(x.T, np.float32).tobytes(), capture_output=True,
                       creationflags=_sin_ventana(), timeout=600)
    if r.returncode != 0:
        raise ErrorMashup("No se pudo estirar la voz al tempo de la música.")
    y = np.frombuffer(r.stdout, np.float32)
    return y[:len(y) // 2 * 2].reshape(-1, 2).T.copy()


def solo_banda_de_voz(x, tasa=TASA):
    """La parte «voz» del separador quedándose solo con VOZ_DESDE..VOZ_HASTA Hz (sobre el último eje). El
    separador (sin modelos: tono + centro del estéreo) deja pasar a la voz los armónicos del bajo y del bombo
    (medido con canciones sintéticas sin voz: ~80 % de lo que se cuela está por debajo de 300 Hz); lo que canta una
    persona vive sobre todo por encima. Solo para MEDIR cuánto canta, no para el sonido."""
    import numpy as np
    x = np.asarray(x, np.float64)
    X = np.fft.rfft(x, axis=-1)
    f = np.fft.rfftfreq(x.shape[-1], 1.0 / tasa)
    X[..., (f < VOZ_DESDE) | (f > VOZ_HASTA)] = 0
    return np.fft.irfft(X, x.shape[-1], axis=-1)


def medir_voz(separacion_a, paso=0.1):
    """Energía de la voz (en su banda: ver `solo_banda_de_voz`) y de la canción entera en cuadros de `paso` s, de
    las partes separadas (el FLAC de 8 canales): {"paso", "voz", "mezcla"}."""
    import numpy as np
    tasa = 11025
    filtro = "pan=stereo|c0=c0+c1|c1=c0+c1+c2+c3+c4+c5+c6+c7"
    x = leer_audio(separacion_a.archivo, canales=2, tasa=tasa, filtro=filtro)
    voz = solo_banda_de_voz(x[0], tasa)
    k = int(round(paso * tasa))
    n = x.shape[1] // k
    ev = (voz[:n * k] ** 2).reshape(n, k).sum(axis=1)
    em = (x[1, :n * k].astype(np.float64) ** 2).reshape(n, k).sum(axis=1)
    return {"paso": paso, "voz": ev, "mezcla": em}


def estimar_voz_rapida(origen, an=None, cabeceras=None, segundos=20.0, cancelar=None):
    """Parte cantada (0..1) estimada con un trozo de `segundos` de la parte más fuerte de la canción (separado con
    el mismo separador, ~2 s de cálculo). Para ordenar parejas sin separar canciones enteras."""
    import numpy as np
    from . import separacion
    an = an or {}
    dur = float(an.get("duracion") or 0.0)
    desde = dur * 0.35 if dur else 30.0
    mejores = sorted((s for s in an.get("secciones") or [] if s.get("tipo") in ("cuerpo", "drop")),
                     key=lambda s: -float(s.get("energia") or 0))
    if mejores:
        s = mejores[0]
        desde = max(float(s["inicio"]), (float(s["inicio"]) + float(s["fin"])) / 2 - segundos / 2)
    _mirar(cancelar)
    exe = _ffmpeg()
    if not exe:
        raise ErrorMashup("Falta ffmpeg.")
    cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-ss", f"{max(0.0, desde):.3f}", "-t",
           f"{segundos:.3f}"]
    if not os.path.exists(str(origen)):
        cab = cabeceras or {}
        if cab.get("User-Agent"):
            cmd += ["-user_agent", cab["User-Agent"]]
        otras = "".join(f"{k}: {v}\r\n" for k, v in cab.items()
                        if v and k.lower() not in ("user-agent", "accept-encoding"))
        if otras:
            cmd += ["-headers", otras]
        cmd += ["-rw_timeout", "20000000"]
    cmd += ["-i", str(origen), "-vn", "-ac", "2", "-ar", str(TASA), "-f", "f32le", "-"]
    try:
        r = subprocess.run(cmd, capture_output=True, creationflags=_sin_ventana(), timeout=120)
    except (OSError, subprocess.SubprocessError):
        return None
    x = np.frombuffer(r.stdout, np.float32)
    x = x[:len(x) // 2 * 2].reshape(-1, 2).T.copy()
    if x.shape[1] < TASA * 4:
        return None
    _mirar(cancelar)
    partes = separacion.separar_muestras(x, cancelar=cancelar)
    k = int(0.1 * TASA)
    n = x.shape[1] // k
    voz = (solo_banda_de_voz(partes["voz"])[:, :n * k] ** 2).reshape(2, n, k).sum(axis=(0, 2))
    mez = (x[:, :n * k].astype(np.float64) ** 2).reshape(2, n, k).sum(axis=(0, 2))
    return presencia_de_voz({"paso": 0.1, "voz": voz, "mezcla": mez})


def _rampa(n, sube=True, potencia=False):
    import numpy as np
    if n <= 0:
        return np.zeros(0, np.float32)
    t = (np.arange(n, dtype=np.float32) + 0.5) / n
    r = np.sin(t * np.pi / 2) if potencia else t
    if potencia:
        r = r.astype(np.float32)
    return r if sube else r[::-1]


def pista_musica(plan, instrumental):
    """La música de B montada según el plan (2, muestras): tramos seguidos tal cual y, donde se salta, un fundido
    corto de potencia constante justo en el inicio de compás."""
    import numpy as np
    tramos = plan["tramos"]
    total = int(round(plan["duracion"] * TASA))
    salida = np.zeros((2, total), np.float32)
    h = int(round(FUNDIDO_UNION * TASA / 2))
    largo = instrumental.shape[1]
    cursor = None                                       # muestra de B donde acabó el tramo anterior
    for i, tr in enumerate(tramos):
        o0 = int(round(tr["salida"] * TASA))
        o1 = int(round(tr["fin"] * TASA)) if i < len(tramos) - 1 else total
        salto_antes = i > 0 and abs(tramos[i - 1]["b1"] - tr["b0"]) > 1e-3
        salto_despues = i < len(tramos) - 1 and abs(tramos[i + 1]["b0"] - tr["b1"]) > 1e-3
        s0 = cursor if (cursor is not None and not salto_antes) else int(round(tr["b0"] * TASA))
        pre = h if salto_antes else 0
        post = h if salto_despues else 0
        a, b = o0 - pre, o1 + post
        trozo = np.zeros((2, b - a), np.float32)
        ini = s0 - pre
        lo, hi = max(0, ini), min(largo, ini + (b - a))
        if hi > lo:
            trozo[:, lo - ini:hi - ini] = instrumental[:, lo:hi]
        if pre:
            trozo[:, :2 * pre] *= _rampa(2 * pre, True, True)
        if post:
            trozo[:, -2 * post:] *= _rampa(2 * post, False, True)
        aa, bb = max(0, a), min(total, b)
        salida[:, aa:bb] += trozo[:, aa - a:bb - a]
        cursor = s0 + (o1 - o0)
    return salida


def pista_voz(plan, voz, cancelar=None, avance=None, solo=None):
    """La voz de A estirada y colocada (2, muestras). `solo` = (desde, hasta) en segundos del resultado: solo se
    estiran los tramos que caen ahí (para la prueba de 20 s)."""
    import numpy as np
    tramos = plan["tramos"]
    total = int(round(plan["duracion"] * TASA))
    salida = np.zeros((2, total), np.float32)
    pulso = float(plan.get("pulso_salida") or 0.5)
    semitonos = int(plan.get("semitonos") or 0)
    grupos = unir_tramos_de_voz(plan)
    margen = 0.6                                        # s de audio que se come rubberband al arrancar
    hechos = 0
    for g in grupos:
        _mirar(cancelar)
        primero, ultimo = tramos[g[0]], tramos[g[-1]]
        if solo is not None and (ultimo["fin"] < solo[0] - pulso or primero["salida"] > solo[1] + pulso):
            hechos += 1
            continue
        a0, a1 = primero["voz"]["a0"], ultimo["voz"]["a1"]
        o0, o1 = primero["salida"], ultimo["fin"]
        razon = (a1 - a0) / (o1 - o0)
        antes = tramos[g[0] - 1] if g[0] > 0 else None
        despues = tramos[g[-1] + 1] if g[-1] + 1 < len(tramos) else None
        # sin voz al lado: entra con la anacrusa (un pulso antes) y deja sonar la última palabra (un pulso);
        # con otra voz pegada, un fundido corto para no pisarla
        cab = pulso if not (antes and antes["voz"]) else FUNDIDO_VOZ
        cola = pulso if not (despues and despues["voz"]) else FUNDIDO_VOZ
        ini_in = a0 - cab * razon - margen
        fin_in = a1 + cola * razon + margen
        i0, i1 = int(round(ini_in * TASA)), int(round(fin_in * TASA))
        trozo = np.zeros((2, i1 - i0), np.float32)
        lo, hi = max(0, i0), min(voz.shape[1], i1)
        if hi > lo:
            trozo[:, lo - i0:hi - i0] = voz[:, lo:hi]
        y = estirar(trozo, razon, semitonos, cancelar)
        # en el resultado: el margen se descarta y el inicio de compás de A cae en o0
        quitar = int(round(margen / razon * TASA))
        n_cab = int(round(cab * TASA))
        n_cuerpo = int(round(o1 * TASA)) - int(round(o0 * TASA))
        n_cola = int(round(cola * TASA))
        n = n_cab + n_cuerpo + n_cola
        seg = np.zeros((2, n), np.float32)
        disp = y[:, quitar:quitar + n]
        seg[:, :disp.shape[1]] = disp
        if cab > FUNDIDO_VOZ * 1.5:
            seg[:, :n_cab] *= (_rampa(n_cab, True) ** 2)
        else:
            seg[:, :n_cab] *= _rampa(n_cab, True)
        if cola > FUNDIDO_VOZ * 1.5:
            seg[:, n - n_cola:] *= (_rampa(n_cola, False) ** 0.5)
        else:
            seg[:, n - n_cola:] *= _rampa(n_cola, False)
        dest = int(round(o0 * TASA)) - n_cab
        aa, bb = max(0, dest), min(total, dest + n)
        if bb > aa:
            salida[:, aa:bb] += seg[:, aa - dest:bb - dest]
        hechos += 1
        if avance:
            avance(hechos / max(1, len(grupos)))
    return salida


def _rms_por_cuadro(x, k):
    import numpy as np
    m = np.mean(x, axis=0) if x.ndim == 2 else x
    n = len(m) // k
    return np.sqrt((m[:n * k].astype(np.float64) ** 2).reshape(n, k).mean(axis=1) + 1e-20)


def nivelar_voz(voz, musica, db=VOZ_SOBRE_MUSICA_DB):
    """Ganancia de la voz para que, donde canta, quede `db` por encima de la música."""
    import numpy as np
    k = int(0.05 * TASA)
    rv = _rms_por_cuadro(voz, k)
    rm = _rms_por_cuadro(musica, k)
    if not len(rv) or float(rv.max()) <= 1e-6:
        return 1.0
    # donde canta: cuadros a menos de 12 dB de lo fuerte de la voz
    activos = rv > 0.25 * float(np.percentile(rv[rv > 1e-6], 90))
    ev = math.sqrt(float(np.mean(rv[activos] ** 2)))
    em = math.sqrt(float(np.mean(rm[activos] ** 2)))
    if em <= 1e-6:
        return 1.0
    return float(np.clip(em / ev * 10 ** (db / 20.0), 0.1, 10.0))


def curva_esquive(voz, profundidad_db=DUCK_DB):
    """Ganancia (por muestra, 0..1) para los medios de la música: baja hasta `profundidad_db` cuando la voz
    suena fuerte. Ataque de 10 ms y suelta de 250 ms, como un compresor con cadena lateral."""
    import numpy as np
    k = int(0.01 * TASA)
    env = _rms_por_cuadro(voz, k)
    if not len(env) or float(env.max()) <= 1e-6:
        return np.ones(voz.shape[1], np.float32)
    ref = float(np.percentile(env[env > env.max() * 1e-3], 95))
    nivel = np.clip(env / max(ref, 1e-9), 0.0, 1.0)
    suelta = math.exp(-1.0 / (0.25 / 0.01))
    seguido = np.empty_like(nivel)
    v = 0.0
    for i, x in enumerate(nivel):
        v = x if x > v else v * suelta + x * (1 - suelta)
        seguido[i] = v
    g = 10 ** (-profundidad_db * seguido / 20.0)
    centros = (np.arange(len(g)) + 0.5) * k
    return np.interp(np.arange(voz.shape[1]), centros, g).astype(np.float32)


def esquivar_medios(musica, ganancia, desde=300.0, hasta=4000.0):
    """Baja los medios (300 Hz–4 kHz, bordes suaves) de la música con la curva `ganancia`; el resto queda igual
    (la división en bandas es de fase cero y suma exacta)."""
    import numpy as np
    n = musica.shape[1]
    if n == 0:
        return musica
    f = np.fft.rfftfreq(n, 1.0 / TASA)
    forma = (1.0 / (1.0 + (desde / np.maximum(f, 1.0)) ** 4)) * (1.0 / (1.0 + (f / hasta) ** 4))
    salida = np.empty_like(musica)
    for c in range(musica.shape[0]):
        medios = np.fft.irfft(np.fft.rfft(musica[c].astype(np.float64)) * forma, n=n)
        salida[c] = (musica[c] + medios * (ganancia - 1.0)).astype(np.float32)
    return salida


def fundidos_finales(x, entrada=0.02, salida=4.0):
    n = x.shape[1]
    a = min(n, int(entrada * TASA))
    b = min(n, int(salida * TASA))
    if a:
        x[:, :a] *= _rampa(a, True)
    if b:
        x[:, n - b:] *= (_rampa(b, False) ** 2)
    return x


def _medir_loudnorm(exe, x):
    import numpy as np
    r = subprocess.run([exe, "-hide_banner", "-nostdin", "-loglevel", "info", "-f", "f32le", "-ar", str(TASA),
                        "-ac", "2", "-i", "-", "-af",
                        f"loudnorm=I={OBJETIVO_LUFS}:TP={TECHO_DBTP}:LRA={RANGO_LRA}:print_format=json",
                        "-f", "null", "-"], input=np.ascontiguousarray(x.T, np.float32).tobytes(),
                       capture_output=True, creationflags=_sin_ventana(), timeout=600)
    texto = r.stderr.decode("utf-8", "replace")
    m = re.search(r"\{[^{}]*\"input_i\"[^{}]*\}", texto, re.S)
    if r.returncode != 0 or not m:
        raise ErrorMashup("No se pudo medir el volumen del mashup.")
    return json.loads(m.group(0))


def _numero(v, defecto):
    try:
        f = float(v)
        return f if math.isfinite(f) else defecto
    except (TypeError, ValueError):
        return defecto


def guardar_normalizado(x, destino_sin_ext, formatos=("flac", "mp3"), etiquetas=None, cancelar=None):
    """Normaliza a -14 LUFS con techo de -1 dBTP (loudnorm en dos pasadas, lineal si se puede) y guarda en los
    formatos pedidos. Devuelve {formato: ruta}."""
    import numpy as np
    exe = _ffmpeg()
    if not exe:
        raise ErrorMashup("Falta ffmpeg para guardar el mashup.")
    _mirar(cancelar)
    m = _medir_loudnorm(exe, x)
    _mirar(cancelar)
    filtro = (f"loudnorm=I={OBJETIVO_LUFS}:TP={TECHO_DBTP}:LRA={RANGO_LRA}"
              f":measured_I={_numero(m.get('input_i'), -24.0):.2f}"
              f":measured_TP={_numero(m.get('input_tp'), -2.0):.2f}"
              f":measured_LRA={_numero(m.get('input_lra'), 7.0):.2f}"
              f":measured_thresh={_numero(m.get('input_thresh'), -34.0):.2f}"
              f":offset={_numero(m.get('target_offset'), 0.0):.2f}:linear=true")
    meta = []
    for k, v in (etiquetas or {}).items():
        if v:
            meta += ["-metadata", f"{k}={v}"]
    destino = Path(destino_sin_ext)
    destino.parent.mkdir(parents=True, exist_ok=True)
    salidas = {}
    datos = np.ascontiguousarray(x.T, np.float32).tobytes()
    primero = None
    for fmt in formatos:
        _mirar(cancelar)
        ruta = destino.with_suffix("." + fmt)
        tmp = ruta.with_name(ruta.stem + ".tmp" + ruta.suffix)
        if fmt == "flac":
            codec = ["-c:a", "flac", "-sample_fmt", "s16"]
        elif fmt == "mp3":
            codec = ["-c:a", "libmp3lame", "-b:a", "256k"]
        else:
            raise ValueError(f"formato desconocido: {fmt}")
        if primero is None:
            cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-f", "f32le", "-ar", str(TASA),
                   "-ac", "2", "-i", "-", "-af", filtro, "-ar", str(TASA)] + meta + codec + [str(tmp)]
            r = subprocess.run(cmd, input=datos, capture_output=True, creationflags=_sin_ventana(), timeout=900)
        else:
            # los demás formatos salen del primero, ya normalizado (mismo volumen exacto)
            cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", str(primero)] + meta + \
                codec + [str(tmp)]
            r = subprocess.run(cmd, capture_output=True, creationflags=_sin_ventana(), timeout=900)
        if r.returncode != 0 or not tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass
            raise ErrorMashup("No se pudo guardar el mashup en el disco (¿hay espacio y permiso en la carpeta?).")
        os.replace(tmp, ruta)
        salidas[fmt] = str(ruta)
        if primero is None:
            primero = ruta
    return salidas


def medir_sonoridad(ruta):
    """(LUFS integrados, pico real en dBTP) de un archivo, con el filtro ebur128 de ffmpeg."""
    exe = _ffmpeg()
    r = subprocess.run([exe, "-hide_banner", "-nostdin", "-nostats", "-i", str(ruta), "-af",
                        "ebur128=peak=true", "-f", "null", "-"], capture_output=True,
                       creationflags=_sin_ventana(), timeout=600)
    texto = r.stderr.decode("utf-8", "replace")
    resumen = texto[texto.rfind("Summary:"):] if "Summary:" in texto else texto
    i = re.search(r"I:\s*(-?[\d.]+)\s*LUFS", resumen)
    p = re.search(r"Peak:\s*(-?[\d.]+|-inf)\s*dBFS", resumen)
    lufs = float(i.group(1)) if i else float("nan")
    pico = float(p.group(1)) if p and p.group(1) != "-inf" else float("-inf")
    return lufs, pico


def renderizar(plan, ruta_voz, ruta_instrumental, destino_sin_ext, formatos=("flac", "mp3"), etiquetas=None,
               progreso=None, cancelar=None, ventana=None, control=False):
    """Del plan al archivo. `ventana` = (desde, hasta) en segundos para la prueba corta. Con `control` devuelve
    también las pistas de voz y música por separado (para medir en las pruebas).

    Devuelve {"archivos": {formato: ruta}, "duracion", "lufs", "pico_dbtp", "ganancia_voz", ["control"]}."""
    import numpy as np

    def aviso(f, texto):
        if progreso:
            progreso(max(0.0, min(1.0, f)), texto)

    aviso(0.0, "Leyendo las partes…")
    instrumental = leer_audio(ruta_instrumental)
    _mirar(cancelar)
    # sin graves en la voz: lo que el separador deja pasar del bajo y el bombo de A chocaría con el bajo de B
    voz = leer_audio(ruta_voz, filtro=f"highpass=f={VOZ_CORTE_GRAVES}")
    _mirar(cancelar)
    aviso(0.1, "Montando la música…")
    musica = pista_musica(plan, instrumental)
    del instrumental
    aviso(0.15, "Llevando la voz al tempo de la música…")
    v = pista_voz(plan, voz, cancelar, avance=lambda f: aviso(0.15 + 0.55 * f,
                                                                   "Llevando la voz al tempo de la música…"),
                  solo=ventana)
    del voz
    if ventana is not None:
        a, b = int(round(ventana[0] * TASA)), int(round(ventana[1] * TASA))
        musica, v = musica[:, a:b].copy(), v[:, a:b].copy()
    _mirar(cancelar)
    aviso(0.72, "Mezclando…")
    g = nivelar_voz(v, musica)
    v *= g
    musica = esquivar_medios(musica, curva_esquive(v))
    mezcla = musica + v
    fundidos_finales(mezcla, 0.02, 1.0 if ventana is not None else min(8.0, 8 * float(plan.get("pulso_salida") or 0.5)))
    _mirar(cancelar)
    aviso(0.8, "Ajustando el volumen…")
    archivos = guardar_normalizado(mezcla, destino_sin_ext, formatos, etiquetas, cancelar)
    aviso(0.97, "Comprobando…")
    lufs, pico = medir_sonoridad(archivos[formatos[0]])
    res = {"archivos": archivos, "duracion": round(mezcla.shape[1] / TASA, 3), "lufs": lufs, "pico_dbtp": pico,
           "ganancia_voz": round(g, 4)}
    if control:
        res["control"] = {"voz": v, "musica": musica, "tasa": TASA}
    aviso(1.0, "Listo")
    return res


# ================================================================ todo junto (para un hilo)

def nombre_archivo(par):
    """«Voz × Música (mashup)» sin caracteres que Windows no admite."""
    texto = f"{_titulo(par['a'])} × {_titulo(par['b'])} (mashup)"
    texto = re.sub(r'[<>:"/\\|?*\x00-\x1f]+', " ", texto)
    return re.sub(r"\s+", " ", texto).strip(" .")[:120] or "Mashup"


def ruta_libre(carpeta, base):
    carpeta = Path(carpeta)
    carpeta.mkdir(parents=True, exist_ok=True)
    n = 1
    nombre = base
    while any((carpeta / f"{nombre}.{e}").exists() for e in ("flac", "mp3")):
        n += 1
        nombre = f"{base} ({n})"
    return carpeta / nombre


def carpeta_mashups(ajustes=None):
    """La carpeta «Mashups» dentro de la carpeta de descargas de la persona."""
    base = None
    try:
        base = (ajustes or {})["carpeta"]
    except (KeyError, TypeError):
        base = None
    if not base:
        from .config import carpeta_descargas_por_defecto
        base = carpeta_descargas_por_defecto()
    return Path(base) / CARPETA


def carpeta_pruebas():
    from .config import carpeta_datos
    c = Path(carpeta_datos()) / "mashups_prueba"
    c.mkdir(parents=True, exist_ok=True)
    return c


def crear(pista_a, pista_b, an_a, an_b, par=None, carpeta=None, progreso=None, cancelar=None, previa=False,
          coleccion=None, ajustes=None, base_cache=None, control=False):
    """Separa (o toma de la caché) las dos canciones, planea y renderiza. Bloquea: úsalo en un hilo.

    Con `previa` hace solo 20 s (en la carpeta de pruebas). Devuelve el resultado de `renderizar` con además
    "plan", "par", "presencia_a" (parte cantada de A, medida en sus partes) y "titulo"/"artista"."""
    from . import separacion
    cancelar = cancelar or threading.Event()
    par = par or puntuar_par(an_a, an_b)
    par = {**par, "a": pista_a, "b": pista_b}

    def tramo(desde, hasta):
        return (lambda f, t="": progreso(desde + (hasta - desde) * float(f), t)) if progreso else None

    def separar(pista, parte, desde, hasta, quien):
        def pr(f, t=""):
            if progreso:
                progreso(desde + (hasta - desde) * float(f), f"Separando {quien}… {int(f * 100)} %")
        try:
            sep = separacion.separar(pista, progreso=pr, cancelar=cancelar, coleccion=coleccion, ajustes=ajustes,
                                     base=base_cache, por_separado=(parte,))
        except separacion.Cancelado:
            raise Cancelado() from None
        except separacion.ErrorSeparacion as e:
            raise ErrorMashup(f"{quien[0].upper() + quien[1:]}: {e}") from None
        return sep, sep.rutas[parte]

    sep_a, ruta_voz = separar(pista_a, "voz", 0.0, 0.4, f"la voz de «{_titulo(pista_a)}»")
    _mirar(cancelar)
    _sep_b, ruta_inst = separar(pista_b, "instrumental", 0.4, 0.8, f"la música de «{_titulo(pista_b)}»")
    _mirar(cancelar)
    if progreso:
        progreso(0.8, "Buscando dónde canta…")
    medida = medir_voz(sep_a)
    db_a, _ancla = compases_de(an_a, par["tempo"]["pulsos_por_compas"])
    actividad = actividad_por_compas(medida, db_a)
    plan = planear(an_a, an_b, actividad, par)
    titulo = f"{_titulo(pista_a)} × {_titulo(pista_b)} (mashup)"
    artistas = [x for x in ((pista_a or {}).get("artista"), (pista_b or {}).get("artista")) if x]
    artista = " × ".join(dict.fromkeys(artistas))
    etiquetas = {"title": titulo, "artist": artista, "album": "Mashups de Caudal",
                 "comment": explicacion(par)}
    if previa:
        destino = carpeta_pruebas() / f"previa-{int(time.time() * 1000)}"
        formatos, ventana = ("mp3",), ventana_previa(plan)
    else:
        destino = ruta_libre(carpeta or carpeta_mashups(ajustes), nombre_archivo(par))
        formatos, ventana = ("flac", "mp3"), None
    res = renderizar(plan, ruta_voz, ruta_inst, destino, formatos, etiquetas, tramo(0.8, 1.0), cancelar,
                     ventana, control)
    res.update({"plan": plan, "par": par, "presencia_a": presencia_de_voz(medida), "titulo": titulo,
                "artista": artista, "ventana": ventana})
    return res


class Tarea:
    """`crear` en un hilo propio, con progreso y cancelación (para la ventana).

        t = Tarea(al_progreso=fn(f, texto), al_terminar=fn(resultado|None, error|None), **argumentos_de_crear)
        t.empezar(); ... t.cancelar()

    Los avisos llegan desde el hilo de la tarea: la ventana los pasa a su hilo con señales."""

    def __init__(self, al_progreso=None, al_terminar=None, **opciones):
        self.al_progreso = al_progreso
        self.al_terminar = al_terminar
        self.opciones = opciones
        self.parar = threading.Event()
        self.hilo = None

    def empezar(self):
        self.hilo = threading.Thread(target=self._correr, name="mashup", daemon=True)
        self.hilo.start()
        return self

    def cancelar(self):
        self.parar.set()

    @property
    def activa(self):
        return self.hilo is not None and self.hilo.is_alive()

    def _correr(self):
        resultado, error = None, None
        try:
            resultado = crear(progreso=self.al_progreso, cancelar=self.parar, **self.opciones)
        except Cancelado as e:
            error = e
        except ErrorMashup as e:
            error = e
        except Exception as e:  # noqa: BLE001
            error = ErrorMashup(f"No se pudo hacer el mashup: {e}")
        if self.al_terminar is not None:
            try:
                self.al_terminar(resultado, error)
            except Exception:  # noqa: BLE001
                pass


# ================================================================ lo guardado en la colección

def leer_voces(col):
    """{clave: parte cantada 0..1} de lo ya medido."""
    d = col.estado(CLAVE_VOCES, None) or {}
    salida = {}
    for k, v in d.items():
        try:
            salida[k] = float(v.get("presencia")) if isinstance(v, dict) else float(v)
        except (TypeError, ValueError):
            pass
    return salida


def guardar_voz(col, clave, presencia, fuente):
    """Recuerda cuánto canta una canción. Lo medido en las partes enteras («partes») manda sobre la estimación
    rápida («trozo»)."""
    if not clave or presencia is None:
        return
    d = dict(col.estado(CLAVE_VOCES, None) or {})
    previo = d.get(clave)
    if isinstance(previo, dict) and previo.get("fuente") == "partes" and fuente != "partes":
        return
    d.pop(clave, None)
    d[clave] = {"presencia": round(float(presencia), 4), "fuente": fuente, "t": time.time()}
    while len(d) > 800:
        d.pop(next(iter(d)))
    col.guardar_estado(CLAVE_VOCES, d)


def leer_hechos(col):
    return [m for m in (col.estado(CLAVE_HECHOS, None) or []) if isinstance(m, dict) and m.get("archivo")]


def anotar_hecho(col, registro):
    hechos = [m for m in leer_hechos(col) if m.get("archivo") != registro.get("archivo")]
    hechos.insert(0, registro)
    col.guardar_estado(CLAVE_HECHOS, hechos[:60])
