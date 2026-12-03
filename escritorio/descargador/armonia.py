# -*- coding: utf-8 -*-
"""Tonalidad y mezcla armónica: la rueda de Camelot y la tonalidad desde un croma.

Lógica pura (sin numpy ni audio), igual que `app/lib/nucleo/armonia.dart` en el
móvil: mismos nombres, mismas tablas y mismos resultados.

* Una tonalidad es (tónica, modo): tónica = clase de altura 0..11 (0 = Do) y modo
  "mayor" o "menor".
* Camelot: número 1..12 + letra ("A" = menor, "B" = mayor). 8B = Do mayor,
  8A = La menor. Dos canciones encajan si están en el mismo código, en el número
  de al lado con la misma letra (±1) o en su relativa (mismo número, otra letra).
  Subir +2 (o +7, un semitono) con la misma letra es el «impulso de energía».
"""

import math

NOTAS = ["Do", "Do♯", "Re", "Mi♭", "Mi", "Fa", "Fa♯", "Sol", "La♭", "La", "Si♭", "Si"]
CORTAS = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
MODOS = ("mayor", "menor")

# perfiles de tonalidad (de la tónica hacia arriba, en semitonos)
KRUMHANSL_MAYOR = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
KRUMHANSL_MENOR = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
TEMPERLEY_MAYOR = [0.748, 0.060, 0.488, 0.082, 0.670, 0.460, 0.096, 0.715, 0.104, 0.366, 0.057, 0.400]
TEMPERLEY_MENOR = [0.712, 0.084, 0.474, 0.618, 0.049, 0.460, 0.105, 0.747, 0.404, 0.067, 0.133, 0.330]

CONF_TONO_MIN = 0.25        # por debajo, la tonalidad no cuenta para mezclar

# lo bien que suena pasar de una tonalidad a otra (0 a 1)
PUNTOS_RELACION = {"misma": 1.0, "relativa": 0.9, "adyacente": 0.85, "impulso": 0.6,
                   "diagonal": 0.55, "choca": 0.1}
NIVEL_RELACION = {"misma": "encaja", "relativa": "encaja", "adyacente": "encaja",
                  "impulso": "ajusta", "diagonal": "ajusta", "choca": "choca",
                  "desconocido": "desconocido"}


# ================================================================ nombres y Camelot

def camelot(tonica, modo):
    """Código Camelot ("8A") de una tonalidad, o "" si no es válida."""
    try:
        t = int(tonica)
    except (TypeError, ValueError):
        return ""
    if not 0 <= t <= 11 or modo not in MODOS:
        return ""
    if modo == "mayor":
        return f"{(7 * t + 7) % 12 + 1}B"
    return f"{(7 * t + 4) % 12 + 1}A"


def leer_camelot(codigo):
    """(número 1..12, letra "A"|"B") de un código, o None."""
    c = str(codigo or "").strip().upper()
    if len(c) < 2 or c[-1] not in "AB":
        return None
    try:
        n = int(c[:-1])
    except ValueError:
        return None
    return (n, c[-1]) if 1 <= n <= 12 else None


def tonalidad_de_camelot(codigo):
    """(tónica, modo) de un código Camelot, o None."""
    c = leer_camelot(codigo)
    if c is None:
        return None
    n, letra = c
    for t in range(12):
        modo = "mayor" if letra == "B" else "menor"
        if camelot(t, modo) == f"{n}{letra}":
            return t, modo
    return None


def nombre_tono(tonica, modo):
    """«La menor», «Fa♯ mayor»… o "" si no hay tonalidad."""
    if not camelot(tonica, modo):
        return ""
    return f"{NOTAS[int(tonica)]} {modo}"


def notacion(tonica, modo):
    """Notación corta: «Am», «F#», «Eb»…"""
    if not camelot(tonica, modo):
        return ""
    return CORTAS[int(tonica)] + ("m" if modo == "menor" else "")


def semitonos(tonica_a, tonica_b):
    """Distancia con signo más corta de a hacia b, de -5 a +6 semitonos."""
    d = (int(tonica_b) - int(tonica_a)) % 12
    return d - 12 if d > 6 else d


def pasos_camelot(a, b):
    """Pasos en la rueda: diferencia de número (0..6) + 1 si cambia la letra.
    None si falta alguno."""
    ca, cb = leer_camelot(a), leer_camelot(b)
    if ca is None or cb is None:
        return None
    d = abs(ca[0] - cb[0]) % 12
    d = min(d, 12 - d)
    return d + (0 if ca[1] == cb[1] else 1)


def relacion_camelot(a, b):
    """Cómo se pasa de la tonalidad a a la b: misma | relativa | adyacente | impulso |
    diagonal | choca | desconocido."""
    ca, cb = leer_camelot(a), leer_camelot(b)
    if ca is None or cb is None:
        return "desconocido"
    sube = (cb[0] - ca[0]) % 12          # 0..11: lo que sube el número
    if ca[1] == cb[1]:
        if sube == 0:
            return "misma"
        if sube in (1, 11):
            return "adyacente"
        if sube in (2, 7):                   # +2 (un tono) o +7 (un semitono): más energía
            return "impulso"
        return "choca"
    if sube == 0:
        return "relativa"
    if sube in (1, 11):
        return "diagonal"
    return "choca"


def _conf(an):
    try:
        return float((an or {}).get("tono_conf") or 0.0)
    except (TypeError, ValueError):
        return 0.0


def tono_fiable(an):
    """El código Camelot de un análisis si su tonalidad es fiable; si no, ""."""
    c = str((an or {}).get("camelot") or "")
    return c if leer_camelot(c) and _conf(an) >= CONF_TONO_MIN else ""


def compatibilidad_tono(an_a, an_b):
    """{"relacion", "nivel" (encaja|ajusta|choca|desconocido), "puntos" 0..1 o None,
    "peso" 0..1 (lo que cuenta según la confianza)} entre dos análisis."""
    a, b = tono_fiable(an_a), tono_fiable(an_b)
    if not a or not b:
        return {"relacion": "desconocido", "nivel": "desconocido", "puntos": None, "peso": 0.0}
    rel = relacion_camelot(a, b)
    peso = max(0.0, min(1.0, (min(_conf(an_a), _conf(an_b)) - 0.15) / 0.35))
    return {"relacion": rel, "nivel": NIVEL_RELACION[rel], "puntos": PUNTOS_RELACION[rel],
            "peso": peso}


# ================================================================ la tonalidad desde el croma

def _correlacion(x, y):
    n = len(x)
    mx, my = sum(x) / n, sum(y) / n
    sxy = sxx = syy = 0.0
    for i in range(n):
        dx, dy = x[i] - mx, y[i] - my
        sxy += dx * dy
        sxx += dx * dx
        syy += dy * dy
    if sxx <= 0 or syy <= 0:
        return 0.0
    return sxy / math.sqrt(sxx * syy)


def puntuar_tonalidades(croma):
    """Las 24 tonalidades con su parecido (−1 a 1) al croma: [(puntos, tónica, modo)],
    de mejor a peor. Media de los perfiles de Krumhansl-Kessler y de Temperley."""
    salida = []
    for modo, perfiles in (("mayor", (KRUMHANSL_MAYOR, TEMPERLEY_MAYOR)),
                           ("menor", (KRUMHANSL_MENOR, TEMPERLEY_MENOR))):
        for t in range(12):
            # el perfil girado: la nota pc pesa perfil[(pc - t) % 12]
            r = 0.0
            for perfil in perfiles:
                girado = [perfil[(pc - t) % 12] for pc in range(12)]
                r += _correlacion(croma, girado)
            salida.append((r / len(perfiles), t, modo))
    # de mejor a peor; empate: mayor antes que menor y tónica más baja
    salida.sort(key=lambda x: (-x[0], 0 if x[2] == "mayor" else 1, x[1]))
    return salida


def estimar_tono(croma):
    """(tónica, modo, confianza 0..1) desde un croma de 12 valores (0 = Do), o
    (-1, "", 0.0) si no hay nada tonal."""
    if not croma or len(croma) != 12 or max(croma) <= 0:
        return -1, "", 0.0
    media = sum(croma) / 12
    if max(croma) - min(croma) < 0.05 * media:      # plano: ruido o golpes sin nota
        return -1, "", 0.0
    p = puntuar_tonalidades(croma)
    mejor, t, modo = p[0]
    segundo = p[1][0]
    if mejor < 0.2:
        return -1, "", 0.0
    conf = max(0.0, min(1.0, (mejor - 0.2) / 0.5)) * max(0.0, min(1.0, (mejor - segundo) / 0.08))
    return t, modo, round(conf, 3)
