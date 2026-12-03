# -*- coding: utf-8 -*-
"""Audio sintético para probar el análisis del DJ (tempo, compás, tonalidad, frases).

Lo mismo existe en Dart en `app/test/sintesis_dj.dart` (mismas piezas y mismos
parámetros) para comprobar que las dos plataformas dan lo mismo."""

import math

import numpy as np

SR = 11025
# acordes: tónica (clase de altura) y tipo
MAYOR, MENOR = (0, 4, 7), (0, 3, 7)


def frecuencia(midi):
    return 440.0 * 2 ** ((midi - 69) / 12.0)


def nota_sierra(f, segundos, sr=SR, parciales=6, amp=0.1):
    """Una nota en diente de sierra (parciales 1/n) con ataque y caída suaves."""
    n = int(segundos * sr)
    t = np.arange(n) / sr
    x = np.zeros(n)
    for k in range(1, parciales + 1):
        if f * k < sr / 2:
            x += np.sin(2 * np.pi * f * k * t) / k
    env = np.minimum(1.0, t / 0.02) * np.minimum(1.0, (segundos - t) / 0.05)
    return amp * x * np.clip(env, 0, 1)


def acorde(tonica, tipo, segundos, sr=SR, octava=4, amp=0.08, bajo=True):
    """Tríada (y la tónica una octava abajo) en diente de sierra."""
    base = 12 * (octava + 1) + tonica
    x = sum(nota_sierra(frecuencia(base + i), segundos, sr, amp=amp) for i in tipo)
    if bajo:
        x = x + nota_sierra(frecuencia(base - 12), segundos, sr, amp=amp * 1.2)
    return x


def progresion(acordes, segundos_cada, sr=SR, repeticiones=1, amp=0.08):
    """Acordes seguidos [(tónica, tipo)], cada uno `segundos_cada`."""
    partes = [acorde(t, tp, segundos_cada, sr, amp=amp) for t, tp in acordes] * repeticiones
    return np.concatenate(partes)


def bombo(sr=SR, fuerza=0.9):
    n = int(0.15 * sr)
    t = np.arange(n) / sr
    f = 50 + 90 * np.exp(-t / 0.02)
    fase = 2 * np.pi * np.cumsum(f) / sr
    return fuerza * np.sin(fase) * np.exp(-t / 0.05)


def charles(sr=SR, fuerza=0.2, semilla=1):
    rnd = np.random.RandomState(semilla)
    n = int(0.05 * sr)
    t = np.arange(n) / sr
    ruido = rnd.uniform(-1, 1, n)
    ruido = np.diff(np.concatenate([[0.0], ruido]))       # brillante
    return fuerza * ruido * np.exp(-t / 0.012)


def pegar(x, golpe, t, sr=SR):
    i = int(round(t * sr))
    if i >= len(x) or i < 0:
        return
    j = min(len(x), i + len(golpe))
    x[i:j] += golpe[:j - i]


def ritmo(bpm, segundos, sr=SR, desfase=0.13, acento=True, charles_on=True, deriva=0.0,
          ruido=0.0, bombo_cada=1, semilla=3):
    """Bombo en cada tiempo (o cada `bombo_cada`), charles a contratiempo. `deriva`:
    cambio relativo del tempo de principio a fin (0,01 = acaba un 1 % más rápido).
    Devuelve (audio, lista de pulsos en segundos)."""
    x = np.zeros(int(segundos * sr))
    k, t = 0, desfase
    pulsos = []
    b = bombo(sr)
    h = charles(sr)
    while t < segundos - 0.2:
        pulsos.append(t)
        if k % bombo_cada == 0:
            pegar(x, b * (1.0 if (k % 4 == 0 or not acento) else 0.7), t, sr)
        periodo = 60.0 / (bpm * (1 + deriva * t / segundos))
        if charles_on:
            pegar(x, h, t + periodo / 2, sr)
        t += periodo
        k += 1
    if ruido:
        x += np.random.RandomState(semilla).uniform(-ruido, ruido, len(x))
    return x, pulsos


def cancion(bpm=124.0, sr=SR, intro=16, cuerpo=32, pausa=16, subida=32, salida=16,
            tonica=9, modo=MENOR, desfase=0.25):
    """Una canción con forma: intro de `intro` compases (charles y acordes suaves),
    cuerpo (bombo, bajo, acordes), break (sin bombo, acordes suaves), drop (todo, más
    fuerte) y outro (bombo y charles que se apagan). Devuelve (audio, dict con los
    inicios de cada parte en segundos)."""
    periodo = 60.0 / bpm
    compas = 4 * periodo
    partes = [("intro", intro), ("cuerpo", cuerpo), ("break", pausa), ("drop", subida),
              ("outro", salida)]
    total = desfase + compas * sum(n for _p, n in partes) + 2.0
    x = np.zeros(int(total * sr))
    # i-iv-V-i (o I-IV-V-I), un acorde por compás
    progr = [(tonica, modo), ((tonica + 5) % 12, MENOR if modo == MENOR else MAYOR),
             ((tonica + 7) % 12, MAYOR), (tonica, modo)]
    b, h = bombo(sr), charles(sr)
    inicios = {}
    t = desfase
    k_total = 0
    for nombre, n in partes:
        inicios[nombre] = t
        for _c in range(n):
            ac = progr[k_total % 4]
            k_total += 1
            # acordes: un compás cada uno
            vol = {"intro": 0.025, "cuerpo": 0.06, "break": 0.035, "drop": 0.07, "outro": 0.0}[nombre]
            if vol:
                a = acorde(ac[0], ac[1], compas, sr, amp=vol)
                pegar(x, a, t, sr)
            for q in range(4):
                tq = t + q * periodo
                if nombre in ("cuerpo", "drop", "outro"):
                    f = 0.9 if nombre != "outro" else 0.5
                    pegar(x, b * f, tq, sr)
                if nombre != "break":
                    pegar(x, h * (0.6 if nombre == "intro" else 1.0), tq + periodo / 2, sr)
                if nombre in ("cuerpo", "drop"):
                    nb = nota_sierra(frecuencia(12 * 2 + ac[0] + 12), periodo * 0.45, sr, parciales=3,
                                     amp=0.12)
                    pegar(x, nb, tq + periodo / 2, sr)
            t += compas
    inicios["fin"] = t
    return x, inicios


def a_16_bits(x):
    """Flotantes a enteros de 16 bits (como los da ffmpeg), sin saturar."""
    m = max(1e-9, float(np.max(np.abs(x))))
    if m > 0.98:
        x = x * (0.98 / m)
    return np.round(x * 32767).astype(np.int16)
