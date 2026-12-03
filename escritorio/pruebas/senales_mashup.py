# -*- coding: utf-8 -*-
"""Canciones sintéticas para probar el mashup (estéreo, 44,1 kHz), con la verdad conocida.

Cada canción tiene forma de canción de baile: intro (8 compases: charles y colchón suave), cuerpo (16: bombo,
bajo, charles, colchón), break (8: colchón y charles), subida (16: todo más fuerte) y salida (8: bombo y charles).

- «Voz»: seno limitado en banda (fundamental + 2 armónicos, vibrato suave) al centro, una nota en cada inicio de
  compás (1,5 pulsos) y otra en el tercer pulso, con ataque de 3 ms. Solo canta en el cuerpo y la subida.
- Colchón: acordes abiertos en estéreo (cada nota hacia un lado), como en `senales_ensayo`, para que el
  separador no lo tome por voz.
- Batería y bajo al centro; B lleva otra batería (bombo más corto, charles en semicorcheas) y el bajo a
  contratiempo.
"""

import math

import numpy as np

TASA = 44100
MENOR = (0, 3, 7)
MAYOR = (0, 4, 7)
PARTES = (("intro", 8), ("cuerpo", 16), ("break", 8), ("drop", 16), ("outro", 8))
# escala menor natural (semitonos desde la tónica)
ESCALA_MENOR = (0, 2, 3, 5, 7, 8, 10)
MELODIA = (0, 2, 4, 2, 0, 4, 5, 4, 3, 2, 1, 2, 0, 4, 2, 0)        # grados de la escala, uno por nota


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12.0)


def _pegar(x, golpe, t):
    i = int(round(t * TASA))
    if i < 0 or i >= x.shape[-1]:
        return
    j = min(x.shape[-1], i + golpe.shape[-1])
    x[..., i:j] += golpe[..., :j - i]


def bombo(largo=0.25, caida=18.0, f0=120.0, f1=50.0, fuerza=0.9):
    n = int(largo * TASA)
    t = np.arange(n) / TASA
    f = f1 + (f0 - f1) * np.exp(-t * 30)
    return (fuerza * np.sin(2 * np.pi * np.cumsum(f) / TASA) * np.exp(-t * caida)).astype(np.float32)


def charles(fuerza=0.12, semilla=1, largo=0.05):
    rnd = np.random.default_rng(semilla)
    n = int(largo * TASA)
    r = np.diff(np.concatenate([[0.0], rnd.uniform(-1, 1, n)]))
    return (fuerza * r * np.exp(-np.arange(n) / TASA / 0.012)).astype(np.float32)


def nota(f, segundos, armonicos=(1.0, 0.5, 0.25), ataque=0.003, caida=0.04, vibrato=0.0, amp=0.2):
    n = int(segundos * TASA)
    t = np.arange(n) / TASA
    fi = f * (1 + vibrato * np.sin(2 * np.pi * 5.5 * t))
    fase = 2 * np.pi * np.cumsum(fi) / TASA
    x = sum(a * np.sin((k + 1) * fase) for k, a in enumerate(armonicos) if f * (k + 1) < 12000)
    env = np.clip(np.minimum(t / ataque, 1.0) * np.minimum((segundos - t) / caida, 1.0), 0, 1)
    return (amp * x * env).astype(np.float32)


def colchon(tonica_midi, tipo, segundos, amp):
    """Acorde abierto en estéreo: cada nota hacia un lado."""
    salida = np.zeros((2, int(segundos * TASA)), np.float32)
    lados = ((1.0, 0.1), (0.1, 1.0), (0.9, 0.2), (0.2, 0.9))
    for (gl, gr), i in zip(lados, tuple(tipo) + (12,)):
        x = nota(hz(tonica_midi + i), segundos, (1.0, 0.4, 0.2), ataque=0.05, caida=0.08, amp=amp)
        salida[0] += gl * x
        salida[1] += gr * x
    return salida


def cancion(bpm, tonica, modo="menor", voz=True, estilo="a", desfase=0.3, segundos_extra=2.0, semilla=5):
    """(audio (2, n), verdad). `verdad` = {"compases": inicios de compás, "partes": {nombre: inicio},
    "voz": [(inicio, segundos, Hz)], "bpm", "tonica", "modo"}."""
    periodo = 60.0 / bpm
    compas = 4 * periodo
    total_compases = sum(n for _p, n in PARTES)
    total = desfase + total_compases * compas + segundos_extra
    x = np.zeros((2, int(total * TASA)), np.float32)
    solo_voz = np.zeros_like(x)
    tipo = MENOR if modo == "menor" else MAYOR
    base = 48 + tonica                                    # tónica en la octava 3
    # i-VI-III-VII en menor (o I-vi-IV-V en mayor), un acorde por compás
    if modo == "menor":
        progr = [(0, MENOR), (8, MAYOR), (3, MAYOR), (10, MAYOR)]
    else:
        progr = [(0, MAYOR), (9, MENOR), (5, MAYOR), (7, MAYOR)]
    if estilo == "a":
        bom, hh, hh_div = bombo(), charles(semilla=semilla), 2
    else:
        bom, hh, hh_div = bombo(largo=0.16, caida=26.0, f0=150.0, f1=55.0), charles(0.09, semilla + 3, 0.03), 4
    compases, partes, notas_voz = [], {}, []
    t = desfase
    k_total = 0
    escala = ESCALA_MENOR if modo == "menor" else (0, 2, 4, 5, 7, 9, 11)
    for nombre, n in PARTES:
        partes[nombre] = t
        for _c in range(n):
            compases.append(t)
            grado, tp = progr[k_total % 4]
            vol = {"intro": 0.02, "cuerpo": 0.045, "break": 0.03, "drop": 0.055, "outro": 0.0}[nombre]
            if vol:
                _pegar(x, colchon(base + 12 + grado, tp, compas, vol), t)
            for q in range(4):
                tq = t + q * periodo
                if nombre in ("cuerpo", "drop", "outro"):
                    f = (1.0 if q == 0 else 0.75) * (0.55 if nombre == "outro" else 1.0)
                    g = bom * f
                    _pegar(x, np.stack([g, g]), tq)
                if nombre != "break" or estilo == "b":
                    for s in range(hh_div):
                        if hh_div == 2 and s == 0:
                            continue                       # estilo a: charles a contratiempo
                        h = hh * (0.6 if nombre == "intro" else 1.0)
                        _pegar(x, np.stack([h, h]), tq + s * periodo / hh_div)
                if nombre in ("cuerpo", "drop"):
                    fb = hz(base - 12 + grado)
                    if estilo == "a":
                        b = nota(fb, periodo * 0.8, (1.0, 0.3), ataque=0.005, caida=0.05, amp=0.3)
                        _pegar(x, np.stack([b, b]), tq)
                    else:
                        b = nota(fb, periodo * 0.45, (1.0, 0.5, 0.2), ataque=0.004, caida=0.04, amp=0.16)
                        _pegar(x, np.stack([b, b]), tq + periodo / 2)
            if voz and nombre in ("cuerpo", "drop"):
                for q, largo in ((0, 1.5), (2, 1.0)):
                    paso = MELODIA[len(notas_voz) % len(MELODIA)]
                    midi = 69 + tonica - 9 + escala[paso % 7] + (12 if paso >= 7 else 0)   # alrededor del La 4
                    f = hz(midi)
                    v = nota(f, periodo * largo, vibrato=0.004, amp=0.22 if nombre == "cuerpo" else 0.26)
                    _pegar(x, np.stack([v, v]), t + q * periodo)
                    _pegar(solo_voz, np.stack([v, v]), t + q * periodo)
                    notas_voz.append((round(t + q * periodo, 6), round(periodo * largo, 6), round(f, 4)))
            t += compas
            k_total += 1
    partes["fin"] = t
    pico = float(np.max(np.abs(x)))
    if pico > 0.95:
        x *= 0.95 / pico
        solo_voz *= 0.95 / pico
    return x, {"compases": compases, "partes": partes, "voz": notas_voz, "bpm": bpm, "tonica": tonica,
               "modo": modo, "periodo": periodo, "solo_voz": solo_voz}


def retraso(env_salida, env_plantilla, centro, busca=0.06):
    """Cuánto (s) está desplazada en `env_salida` la plantilla que debería empezar en `centro`: el desfase de
    máxima correlación entre las dos envolventes (a 1 ms de resolución) dentro de ±`busca`."""
    paso = TASA // 1000
    p = env_plantilla[::paso].astype(np.float64)
    p = p - p.mean()
    mejor, mejor_d = None, 0
    for d in range(-int(busca * 1000), int(busca * 1000) + 1):
        a = int(round(centro * TASA)) + d * paso
        if a < 0:
            continue
        s = env_salida[a:a + len(p) * paso:paso].astype(np.float64)
        if len(s) < len(p):
            continue
        s = s - s.mean()
        c = float(np.dot(s, p) / (np.linalg.norm(s) * np.linalg.norm(p) + 1e-12))
        if mejor is None or c > mejor:
            mejor, mejor_d = c, d
    return mejor_d / 1000.0, mejor


def ataque(env, t, antes=0.06, despues=0.06):
    """Dónde arranca (s) la nota que empieza cerca de `t`: primer punto de [t - antes, t + despues] en que la
    envolvente pasa de la mitad (-6 dB) del nivel sostenido de la nota (mediana de 30 a 200 ms después de t) y
    sigue por encima 5 ms. None si no hay nota."""
    a = max(0, int((t - antes) * TASA))
    b = min(len(env), int((t + despues) * TASA))
    sost = env[int((t + 0.03) * TASA):int((t + 0.2) * TASA)]
    if b <= a or not len(sost):
        return None
    nivel = float(np.median(sost))
    if nivel <= 1e-6:
        return None
    encima = env[a:b + int(0.005 * TASA)] > 0.5 * nivel
    k = int(0.005 * TASA)
    for i in range(b - a):
        if encima[i:i + k].all():
            return (a + i) / TASA
    return None


def errores_alineacion(plan, voz_salida, verdad_a, verdad_b):
    """Error (ms) del ataque de la voz en cada inicio de compás respecto al inicio de compás REAL de la música en
    el resultado (los compases reales de B, de la síntesis, llevados al resultado con el plan). Al error se le
    resta lo que el mismo medidor da en la voz pura de A en su compás real (el ataque de 3 ms de la nota)."""
    ev = envolvente_hilbert(pasa_banda(voz_salida, 150, 6000))
    ea = envolvente_hilbert(pasa_banda(verdad_a["solo_voz"], 150, 6000))
    ca, cb = np.asarray(verdad_a["compases"]), np.asarray(verdad_b["compases"])
    errores = []
    for tr in plan["tramos"]:
        v = tr["voz"]
        if not v:
            continue
        for j in range(8):
            ta = float(ca[np.argmin(np.abs(ca - (v["a0"] + j * (v["a1"] - v["a0"]) / 8)))])
            tb = float(cb[np.argmin(np.abs(cb - (tr["b0"] + j * (tr["b1"] - tr["b0"]) / 8)))])
            propio = ataque(ea, ta)
            destino = tr["salida"] + tb - tr["b0"]
            visto = ataque(ev, destino)
            if propio is None or visto is None:
                errores.append(float("nan"))
                continue
            errores.append((visto - destino - (propio - ta) / v["razon"]) * 1000.0)
    return errores


def estirar_envolvente(env, razon):
    """La envolvente `env` a `razon` de velocidad (más corta si > 1), por interpolación."""
    n = int(round(len(env) / razon))
    return np.interp(np.arange(n) * razon, np.arange(len(env)), env)


def escribir_wav(ruta, x):
    import wave
    datos = (np.clip(x.T, -1, 1) * 32767).astype("<i2").tobytes()
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(TASA)
        w.writeframes(datos)


def pasa_banda(x, desde=None, hasta=None):
    """Filtro de fase cero (FFT) de una señal (2, n) o (n,) a mono."""
    m = (np.mean(x, axis=0) if x.ndim == 2 else x).astype(np.float64)
    f = np.fft.rfftfreq(len(m), 1.0 / TASA)
    forma = np.ones_like(f)
    if desde:
        forma *= 1.0 / (1.0 + (desde / np.maximum(f, 1.0)) ** 8)
    if hasta:
        forma *= 1.0 / (1.0 + (f / hasta) ** 8)
    return np.fft.irfft(np.fft.rfft(m) * forma, n=len(m))


def envolvente(m, suavizado=0.001):
    k = max(1, int(suavizado * TASA))
    return np.convolve(np.abs(m), np.ones(k) / k, mode="same")


def envolvente_hilbert(m, suavizado=0.004):
    """Envolvente lisa (señal analítica por FFT y media de `suavizado` s, centrada): sin el rizado de cada ciclo."""
    n = len(m)
    X = np.fft.fft(m)
    h = np.zeros(n)
    h[0] = 1.0
    if n % 2 == 0:
        h[n // 2] = 1.0
        h[1:n // 2] = 2.0
    else:
        h[1:(n + 1) // 2] = 2.0
    env = np.abs(np.fft.ifft(X * h))
    k = max(1, int(suavizado * TASA))
    return np.convolve(env, np.ones(k) / k, mode="same")


def inicio_cerca(env, t, antes=0.08, despues=0.12, umbral=0.3):
    """Dónde arranca (s) el golpe o la nota que hay cerca de `t`: primer punto, desde `t - antes`, en que la
    envolvente pasa del `umbral` del pico de la ventana. None si no hay nada."""
    a = max(0, int((t - antes) * TASA))
    b = min(len(env), int((t + despues) * TASA))
    if b <= a:
        return None
    trozo = env[a:b]
    pico = float(trozo.max())
    if pico <= 1e-6:
        return None
    i = int(np.argmax(trozo > umbral * pico))
    return (a + i) / TASA


def altura_autocorrelacion(x, desde, hasta, esperada, margen=0.05):
    """Altura (Hz) de una nota buscando el periodo por autocorrelación a ±`margen` del esperado (con interpolación
    parabólica). Mide el periodo de verdad aunque los armónicos cambien de volumen."""
    m = np.mean(x, axis=0) if x.ndim == 2 else x
    m = m[int(desde * TASA):int(hasta * TASA)].astype(np.float64)
    m = m - m.mean()
    lag0 = TASA / esperada
    lo, hi = int(lag0 * (1 - margen)), int(lag0 * (1 + margen)) + 2
    ac = np.array([np.dot(m[:-k], m[k:]) / (len(m) - k) for k in range(lo, hi)])
    i = int(np.argmax(ac))
    d = 0.0
    if 0 < i < len(ac) - 1:
        y0, y1, y2 = ac[i - 1], ac[i], ac[i + 1]
        den = y0 - 2 * y1 + y2
        d = 0.5 * (y0 - y2) / den if den else 0.0
    return TASA / (lo + i + d)


def frecuencia_dominante_cerca(x, desde, hasta, esperada, margen=0.03):
    """Como `frecuencia_dominante` pero buscando el pico solo a ±`margen` de `esperada` (medio semitono es un 3 %):
    así no se confunde con un armónico; si la voz estuviera un semitono fuera, el pico caería en el borde."""
    m = np.mean(x, axis=0) if x.ndim == 2 else x
    trozo = m[int(desde * TASA):int(hasta * TASA)].astype(np.float64)
    trozo = trozo * np.hanning(len(trozo))
    n = 1 << int(math.ceil(math.log2(len(trozo) * 8)))
    esp = np.abs(np.fft.rfft(trozo, n))
    a = int(esperada * (1 - margen) * n / TASA)
    b = int(esperada * (1 + margen) * n / TASA) + 1
    i = int(np.argmax(esp[a:b])) + a
    y0, y1, y2 = esp[i - 1], esp[i], esp[i + 1]
    d = 0.5 * (y0 - y2) / (y0 - 2 * y1 + y2) if (y0 - 2 * y1 + y2) != 0 else 0.0
    return (i + d) * TASA / n


def frecuencia_dominante(x, desde, hasta):
    """Frecuencia (Hz) del pico del espectro entre `desde` y `hasta` segundos (interpolación parabólica)."""
    m = np.mean(x, axis=0) if x.ndim == 2 else x
    trozo = m[int(desde * TASA):int(hasta * TASA)].astype(np.float64)
    trozo = trozo * np.hanning(len(trozo))
    n = 1 << int(math.ceil(math.log2(len(trozo) * 8)))
    esp = np.abs(np.fft.rfft(trozo, n))
    i = int(np.argmax(esp[int(80 * n / TASA):int(2000 * n / TASA)])) + int(80 * n / TASA)
    a, b, c = esp[i - 1], esp[i], esp[i + 1]
    d = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0.0
    return (i + d) * TASA / n
