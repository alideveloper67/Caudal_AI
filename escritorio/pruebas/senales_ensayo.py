# -*- coding: utf-8 -*-
"""Mezclas sintéticas para probar la separación (bombo, acorde, «voz» y bajo, cada uno por su lado)."""

import numpy as np

TASA = 44100


def mezcla_sintetica(segundos=12.0, semilla=7):
    """{parte: (2, muestras)} con las cuatro fuentes por separado; la mezcla es su suma.

    - batería: bombo cada 0,5 s (barrido 120→50 Hz que se apaga en ~0,15 s + chasquido) y un golpe de ruido
      (caja) a contratiempo, al centro;
    - resto: acorde sostenido (do mayor con armónicos) abierto en estéreo (cada nota hacia un lado);
    - voz: seno con armónicos y vibrato, una nota nueva cada 0,6 s, al centro;
    - bajo: seno grave (55–82 Hz) que cambia cada 2 s, al centro.
    """
    rnd = np.random.default_rng(semilla)
    n = int(segundos * TASA)
    t = np.arange(n) / TASA

    bat = np.zeros(n, np.float32)
    lk = int(0.25 * TASA)
    tk = np.arange(lk) / TASA
    fase = 2 * np.pi * np.cumsum(50 + 70 * np.exp(-tk * 30)) / TASA
    bombo = np.sin(fase) * np.exp(-tk * 18)
    bombo[:40] += rnd.standard_normal(40) * 0.5 * np.linspace(1, 0, 40)      # el «clic» del parche
    ls = int(0.12 * TASA)
    caja = rnd.standard_normal(ls) * np.exp(-np.arange(ls) / TASA * 35) * 0.35
    for k in np.arange(0.0, segundos - 0.3, 0.5):
        i = int(k * TASA)
        bat[i:i + lk] += bombo[:n - i] if i + lk > n else bombo
        j = int((k + 0.25) * TASA)
        if j + ls < n:
            bat[j:j + ls] += caja
    bateria = np.stack([bat, bat]) * 0.8

    acorde = np.zeros((2, n), np.float32)
    for f, (gl, gr) in zip((261.63, 329.63, 392.0, 523.25), ((1.0, 0.1), (0.1, 1.0), (0.9, 0.2), (0.2, 0.9))):
        nota = sum(np.sin(2 * np.pi * f * h * t + h) / h for h in (1, 2, 3))
        acorde[0] += gl * nota
        acorde[1] += gr * nota
    resto = acorde * 0.07

    notas = (440.0, 493.88, 523.25, 587.33, 659.25, 587.33, 523.25, 493.88)
    f_voz = np.array([notas[int(x / 0.6) % len(notas)] for x in t])
    f_voz = f_voz * (1 + 0.015 * np.sin(2 * np.pi * 5.5 * t))
    fase_voz = 2 * np.pi * np.cumsum(f_voz) / TASA
    env = np.clip(np.minimum((t % 0.6) / 0.03, 1.0) * np.minimum((0.6 - t % 0.6) / 0.05, 1.0), 0, 1)
    v = (np.sin(fase_voz) + 0.5 * np.sin(2 * fase_voz) + 0.25 * np.sin(3 * fase_voz)) * env * 0.22
    voz = np.stack([v, v])

    bajos = (55.0, 73.42, 82.41, 61.74)
    f_b = np.array([bajos[int(x / 2.0) % len(bajos)] for x in t])
    b = np.sin(2 * np.pi * np.cumsum(f_b) / TASA) * 0.35
    bajo = np.stack([b, b])

    return {k: np.asarray(v, np.float32) for k, v in
            (("voz", voz), ("bateria", bateria), ("bajo", bajo), ("resto", resto))}


def sdr(referencia, estimada):
    """Relación señal/distorsión en dB (cuanto más, mejor; 0 dB = tanto error como señal)."""
    r = np.asarray(referencia, np.float64).ravel()
    e = np.asarray(estimada, np.float64).ravel()
    return 10 * np.log10((r @ r + 1e-12) / ((r - e) @ (r - e) + 1e-12))
