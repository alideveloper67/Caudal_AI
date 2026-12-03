# -*- coding: utf-8 -*-
"""Análisis de una canción para mezclarla como un DJ: tempo, rejilla de pulsos,
compás, frases, secciones, energía por bandas y tonalidad (Camelot).

El audio se decodifica con el ffmpeg que ya lleva Caudal a 11 025 Hz mono (la
canción entera, hasta 10 minutos) y se analiza con numpy. El móvil hace lo mismo
en Dart (`app/lib/nucleo/analisis_cancion.dart`): mismo algoritmo, mismos campos.

Formato del análisis (versión 3; todos los tiempos en segundos de la canción):

* `version` 3. Las entradas de la versión 2 (solo tempo) se siguen leyendo, pero
  `necesita_analisis` dice que conviene repetirlas.
* `bpm` pulsos por minuto (70–180; 0 = sin pulso), `bpm_conf` y `claridad` (0..1,
  lo claro que era el pulso), `manual` (lo escribió la persona: no se recalcula).
* `rejilla` [[t0, periodo, n], ...]: tramos seguidos de pulsos; el pulso i de un
  tramo cae en t0 + i·periodo. Un tempo fijo es un solo tramo; si la canción
  deriva, hay varios. `pulsos(an)` devuelve la lista de pulsos.
* `fase` el primer pulso (como en la versión 2), `uno` el primer tiempo fuerte
  (inicio del compás 0), `uno_conf` (0..1), `compases` cuántos compases de 4
  tiempos hay desde `uno`.
* `frases` inicios de frase (cada 8 compases = 32 pulsos) y `frase_desfase`
  (0..7: en qué compás, contando desde `uno`, empieza la primera frase completa).
* `secciones` [{inicio, fin, compas, compases, tipo, energia}]: tramos alineados
  a frases; tipo = intro | cuerpo | break | drop | outro; energía 0..1.
* `intro_fin` final de la intro mezclable y `salida_inicio` inicio de la salida
  (los dos en inicio de frase; None sin pulso). `inicio_musica` / `fin_musica`:
  donde empieza y acaba lo que se oye.
* `energia` 0..1 de toda la canción, `curva_energia` (64 columnas 0..1 a lo largo
  de la canción), `bandas` {"graves", "medios", "agudos"}: 64 columnas 0..1 cada
  una (graves < 200 Hz, medios 200–2000 Hz, agudos > 2000 Hz; cada banda
  normalizada a su máximo) para dibujar la onda en colores, y `perfil` (64
  barras 0..1 de volumen, el de siempre).
* `tonica` 0..11 (0 = Do; -1 sin tonalidad), `modo` "mayor"|"menor"|"",
  `camelot` ("8A"), `tono` («La menor»), `tono_conf` 0..1, `croma` (12 valores
  0..1, de Do a Si).
* `duracion` segundos analizados.

El resultado se guarda en la colección (tabla `estado`) para no repetir el cálculo.
"""

import math
import os
import time

from . import armonia

SR = 11025                 # frecuencia del análisis
SR_LEGADO = 4000           # la de las versiones anteriores (por defecto en analizar_muestras)
N_RITMO = 512              # ventana del espectro del ritmo (46 ms)
SALTO = 128                # 11,6 ms entre cuadros
FPS = SR / SALTO           # 86,13 cuadros por segundo
N_TONO = 4096              # ventana del espectro de la tonalidad (0,37 s, 2,7 Hz por banda)
SALTO_TONO = 2048
BPM_MIN, BPM_MAX = 70.0, 180.0
BPM_CENTRO = 122.0         # preferencia suave por tempos habituales
GAMMA = 10.0               # compresión logarítmica del espectro
ALFA = 100.0               # lo que cuesta, al seguir los pulsos, apartarse del periodo
TOLERANCIA_REJILLA = 0.02  # s: si un tramo recto se aparta más, se parte en dos
MIN_TRAMO = 16             # pulsos fuertes mínimos para partir un tramo
CLARIDAD_MIN = 0.04        # por debajo, no hay pulso (ruido): bpm 0
DESFASE_ATAQUE = 0.0105    # s: medido con golpes sintéticos (el flujo llega antes que el golpe)
COLUMNAS = 64
COMPASES_FRASE = 8
MAX_SEGUNDOS = 600         # no se analiza más que esto de una canción
CLAVE_CACHE = "analisis_audio"
MAX_CACHE = 600
VERSION_ANALISIS = 3
VERSION_MINIMA = 2         # lo guardado desde esta versión se puede usar mientras se repite

HZ_GRAVES = 200.0
HZ_AGUDOS = 2000.0
HZ_CROMA = (55.0, 2000.0)


def _np():
    import numpy
    return numpy


def _limitar(v, a=0.0, b=1.0):
    return a if v < a else b if v > b else v


def _percentil(valores, q):
    """Percentil q (0..100) con interpolación lineal (igual que en Dart)."""
    v = sorted(float(x) for x in valores)
    if not v:
        return 0.0
    pos = (len(v) - 1) * q / 100.0
    i = int(math.floor(pos))
    f = pos - i
    if i + 1 >= len(v):
        return v[-1]
    return v[i] * (1 - f) + v[i + 1] * f


def _redondear(x):
    """Redondeo a entero con las mitades hacia arriba (igual en Dart)."""
    return int(math.floor(x + 0.5))


# ================================================================ señal y espectros

def a_flotante(muestras, sr):
    """Muestras (enteros de 16 bits o flotantes de -1 a 1) a flotantes a SR Hz
    (interpolación lineal si vienen a otra frecuencia)."""
    np = _np()
    x = np.asarray(muestras)
    if x.dtype.kind in "iu":
        x = x.astype(np.float64) / 32768.0
    else:
        x = x.astype(np.float64)
    if sr != SR and len(x) > 1:
        n = int(math.floor(len(x) * SR / sr))
        pos = np.arange(n, dtype=np.float64) * (sr / SR)
        x = np.interp(pos, np.arange(len(x), dtype=np.float64), x)
    return x


def _hann(n):
    np = _np()
    return 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(n) / n)


def _ventanas(x, n, salto):
    np = _np()
    cuantos = 1 + (len(x) - n) // salto if len(x) >= n else 0
    if cuantos <= 0:
        return np.zeros((0, n))
    return np.lib.stride_tricks.sliding_window_view(x, n)[::salto][:cuantos]


def espectro_ritmo(x):
    """Por cuadro (512 muestras cada 128): flujo espectral (todas las bandas y solo
    graves), potencia de graves/medios/agudos y potencia media (de la señal)."""
    np = _np()
    marcos = _ventanas(x, N_RITMO, SALTO)
    F = len(marcos)
    w = _hann(N_RITMO)
    hz = SR / N_RITMO
    k_g = int(math.floor(HZ_GRAVES / hz))         # 1..k_g graves
    k_m = int(math.floor(HZ_AGUDOS / hz))         # k_g+1..k_m medios; el resto agudos
    flujo = np.zeros(F)
    flujo_bajo = np.zeros(F)
    pot = np.zeros((3, F))
    previo = None
    for a in range(0, F, 2048):
        b = min(F, a + 2048)
        mag = np.abs(np.fft.rfft(marcos[a:b] * w, axis=1))
        lg = np.log1p(GAMMA * mag)
        p2 = mag * mag
        pot[0, a:b] = p2[:, 1:k_g + 1].sum(axis=1)
        pot[1, a:b] = p2[:, k_g + 1:k_m + 1].sum(axis=1)
        pot[2, a:b] = p2[:, k_m + 1:].sum(axis=1)
        if previo is not None:
            lg_ant = np.vstack([previo[None, :], lg[:-1]])
        else:
            lg_ant = np.vstack([lg[:1], lg[:-1]])
        d = np.maximum(lg - lg_ant, 0.0)
        # cada banda pesa lo mismo (media por banda de frecuencia): así el charles, que
        # cubre cientos de bandas, no le gana al bombo, que vive en unas pocas
        g = d[:, 1:k_g + 1].mean(axis=1)
        flujo[a:b] = g + d[:, k_g + 1:k_m + 1].mean(axis=1) + d[:, k_m + 1:].mean(axis=1)
        flujo_bajo[a:b] = g
        previo = lg[-1]
    acum = np.concatenate([[0.0], np.cumsum(x * x)])
    idx = np.arange(F) * SALTO
    ms = (acum[idx + N_RITMO] - acum[idx]) / N_RITMO
    return {"flujo": flujo, "flujo_bajo": flujo_bajo, "pot": pot, "ms": ms}


def media_movil(v, radio):
    """Media de v[i-radio .. i+radio] (en los bordes, de lo que hay)."""
    np = _np()
    n = len(v)
    acum = np.concatenate([[0.0], np.cumsum(v)])
    i = np.arange(n)
    a = np.maximum(0, i - radio)
    b = np.minimum(n, i + radio + 1)
    return (acum[b] - acum[a]) / (b - a)


def realzar(flujo):
    """Envolvente de ataques: el flujo menos su media de ±0,4 s, sin negativos."""
    np = _np()
    if len(flujo) == 0:
        return flujo
    return np.maximum(flujo - media_movil(flujo, _redondear(0.4 * FPS)), 0.0)


def croma_de(x):
    """(croma por cuadro normalizado [F2 × 12], peso por cuadro, afinación en semitonos)
    del espectro largo (4096 muestras cada 2048), de 55 Hz a 2 kHz."""
    np = _np()
    marcos = _ventanas(x, N_TONO, SALTO_TONO)
    F2 = len(marcos)
    if F2 == 0:
        return np.zeros((0, 12)), np.zeros(0), 0.0
    hz = SR / N_TONO
    k0 = int(math.ceil(HZ_CROMA[0] / hz))
    k1 = int(math.floor(HZ_CROMA[1] / hz))
    w = _hann(N_TONO)
    mag = np.empty((F2, k1 - k0 + 1))
    pot = np.empty(F2)
    # afinación: media circular de lo que se apartan del semitono los picos del espectro
    s = c = 0.0
    for a in range(0, F2, 256):
        b = min(F2, a + 256)
        todo = np.abs(np.fft.rfft(marcos[a:b] * w, axis=1))
        pot[a:b] = (todo[:, 1:] ** 2).sum(axis=1)
        m = todo[:, k0 - 1:k1 + 2]
        mag[a:b] = m[:, 1:-1]
        centro, izq, der = m[:, 1:-1], m[:, :-2], m[:, 2:]
        tope = centro.max(axis=1, keepdims=True)
        pico = (centro > izq) & (centro >= der) & (centro > 0.1 * tope) & (tope > 0)
        den = izq - 2 * centro + der
        with np.errstate(divide="ignore", invalid="ignore"):
            delta = np.where(den != 0, 0.5 * (izq - der) / den, 0.0)
        delta = np.clip(delta, -0.5, 0.5)
        k = np.arange(k0, k1 + 1)[None, :] + delta
        p = 12 * np.log2(np.maximum(k * hz, 1e-9) / 440.0) + 69
        ang = 2 * np.pi * (p - np.floor(p + 0.5))
        peso = np.where(pico, centro, 0.0)
        s += float((peso * np.sin(ang)).sum())
        c += float((peso * np.cos(ang)).sum())
    afinacion = math.atan2(s, c) / (2 * math.pi) if (s or c) else 0.0
    # pesos de cada banda hacia su nota (triangular, ±media nota)
    k = np.arange(k0, k1 + 1)
    p = 12 * np.log2(k * hz / 440.0) + 69 - afinacion
    nota = np.floor(p + 0.5)
    peso = np.maximum(0.0, 1.0 - 2.0 * np.abs(p - nota))
    clase = (nota.astype(np.int64) % 12)
    matriz = np.zeros((len(k), 12))
    matriz[np.arange(len(k)), clase] = peso
    croma = mag @ matriz
    suma = croma.sum(axis=1, keepdims=True)
    tope = float(pot.max()) if len(pot) else 0.0
    vivo = (pot >= 1e-5 * tope) & (suma[:, 0] > 0) & (tope > 0)
    croma = np.where(vivo[:, None], croma / np.where(suma > 0, suma, 1.0), 0.0)
    pesos = np.where(vivo, np.sqrt(pot / tope) if tope > 0 else 0.0, 0.0)
    return croma, pesos, afinacion


# ================================================================ tempo y pulsos

def _prior(bpm):
    return math.exp(-0.5 * (math.log2(bpm / BPM_CENTRO) / 1.0) ** 2)


def autocorrelacion(o, tope):
    """Autocorrelación (media por par) de 0 a `tope` cuadros, suavizada con
    [1, 4, 6, 4, 1] / 16: un golpe cae entre dos cuadros y así no se pierde."""
    np = _np()
    F = len(o)
    ac = [float(np.dot(o[:F - lag], o[lag:])) / (F - lag) for lag in range(tope + 3)]
    suave = [ac[0]]
    for i in range(1, tope + 1):
        a, b = ac[abs(i - 2)], ac[abs(i - 1)]
        suave.append((a + 4 * b + 6 * ac[i] + 4 * ac[i + 1] + ac[i + 2]) / 16.0)
    return suave


def estimar_tempo(o, o_bajo=None):
    """(periodo en cuadros, claridad 0..1, manda el bombo) por autocorrelación de la
    envolvente de ataques, con su doble como refuerzo y una preferencia suave por
    ~122 BPM. El doble o la mitad se decide con el bombo (`o_bajo`) si se oye claro
    (y entonces «manda el bombo» también al seguir los pulsos). None si no hay ataques."""
    F = len(o)
    lag_min = FPS * 60.0 / BPM_MAX
    lag_max = FPS * 60.0 / BPM_MIN
    tope = int(math.ceil(2 * lag_max)) + 2
    if F < tope * 3:
        return None
    ac = autocorrelacion(o, tope)
    if ac[0] <= 0:
        return None

    def interp(v, L):
        i = int(math.floor(L))
        f = L - i
        return v[i] * (1 - f) + v[i + 1] * f

    def acf(L):
        return interp(ac, L)

    def puntos(L):
        return (acf(L) + 0.5 * acf(2 * L)) * _prior(60.0 * FPS / L)

    lags = list(range(int(math.ceil(lag_min)), int(math.floor(lag_max)) + 1))
    orden = sorted(lags, key=lambda L: (-puntos(L), L))
    mejor, mejor_p = None, -1.0
    for L0 in orden[:4]:
        for k in range(-20, 21):
            L = L0 + k * 0.05
            if L < lag_min or L > lag_max:
                continue
            p = puntos(L)
            if p > mejor_p:
                mejor, mejor_p = L, p
    if mejor is None:
        return None

    # el doble o la mitad: si el pulso rápido se repite casi tanto como el lento, el
    # tempo es el rápido (un golpe en cada tiempo); si no, el lento (el rápido serían
    # corcheas). Decide el bombo si se oye claro: el charles a contratiempo no cuenta.
    # Un drum and bass con el bombo cada dos tiempos sale a la mitad (174 → 87).
    v = ac
    if o_bajo is not None and len(o_bajo) == F:
        ab = autocorrelacion(o_bajo, tope)
        if _claridad(ab, mejor) >= 0.3:
            v = ab

    def afinar(L0):
        """El retardo con más autocorrelación a ±0,5 cuadros de L0."""
        m, mv = L0, -1.0
        for k in range(-10, 11):
            L = L0 + k * 0.05
            if lag_min <= L <= lag_max and interp(v, L) > mv:
                m, mv = L, interp(v, L)
        return m
    if mejor / 2 >= lag_min:
        rapido = afinar(mejor / 2)
        if interp(v, rapido) >= 0.6 * interp(v, mejor):
            mejor = rapido
    elif mejor * 2 <= lag_max:
        lento = afinar(mejor * 2)
        if interp(v, mejor) < 0.6 * interp(v, lento):
            mejor = lento
    return mejor, _limitar(_claridad(ac, mejor) * 1.3), v is not ac


def _lags():
    return list(range(int(math.ceil(FPS * 60.0 / BPM_MAX)), int(math.floor(FPS * 60.0 / BPM_MIN)) + 1))


def _claridad(ac, L):
    """Lo que destaca la autocorrelación en el retardo L sobre la mediana del rango
    de tempos, respecto a la de retardo 0 (0 = nada, 1 = periodo perfecto)."""
    base = _percentil([ac[k] for k in _lags()], 50)
    if ac[0] <= base:
        return 0.0
    i = int(math.floor(L))
    f = L - i
    return (ac[i] * (1 - f) + ac[i + 1] * f - base) / (ac[0] - base)


def claridad_en(o, periodo):
    """La claridad (sin escalar) del periodo `periodo` (cuadros) en la envolvente o."""
    tope = int(math.ceil(2 * FPS * 60.0 / BPM_MIN)) + 2
    if len(o) < tope * 3 or periodo + 1 > tope:
        return 0.0
    return _claridad(autocorrelacion(o, tope), periodo)


def seguir_pulsos(on, periodo):
    """Pulsos (cuadros) por programación dinámica: cada pulso suma su ataque y paga
    por apartarse del periodo (así sigue una canción que acelera un poco)."""
    np = _np()
    F = len(on)
    lo = max(1, _redondear(periodo / 2))
    hi = max(lo + 1, _redondear(2 * periodo))
    d = np.arange(hi, lo - 1, -1, dtype=np.float64)          # de hi a lo (τ creciente)
    pen = ALFA * np.log(d / periodo) ** 2
    C = np.array(on, dtype=np.float64)
    atras = np.full(F, -1, dtype=np.int64)
    for t in range(lo, F):
        a = t - hi
        if a >= 0:
            cand = C[a:t - lo + 1] - pen
            base = a
        else:
            cand = C[0:t - lo + 1] - pen[-a:]
            base = 0
        j = int(np.argmax(cand))
        m = cand[j]
        if m > 0:
            C[t] += m
            atras[t] = base + j
    ultimo = max(0, F - _redondear(periodo))
    t = ultimo + int(np.argmax(C[ultimo:]))
    salida = []
    while t >= 0:
        salida.append(t)
        t = int(atras[t])
    salida.reverse()
    return salida


def tiempo_de_cuadro(f):
    """Segundo del centro del cuadro f del espectro del ritmo."""
    return (f * SALTO + N_RITMO / 2) / SR


def cuadro_de_tiempo(t):
    return (t * SR - N_RITMO / 2) / SALTO


def _recta(K, T, idx, pendiente=None):
    """Recta t = origen + pendiente·k por mínimos cuadrados con los puntos idx."""
    n = len(idx)
    mk = sum(K[i] for i in idx) / n
    mt = sum(T[i] for i in idx) / n
    if pendiente is None:
        den = sum((K[i] - mk) ** 2 for i in idx)
        pendiente = (sum((K[i] - mk) * (T[i] - mt) for i in idx) / den) if den > 0 else 0.0
    return pendiente, mt - pendiente * mk


def _ajuste(K, T, a, b, pendiente=None):
    """(pendiente, origen, desvío) de la recta de los pulsos [a, b), sin contar los que
    se apartan más de un quinto de pulso (un golpe a contratiempo). El desvío es el
    percentil 90 de lo que se apartan los demás."""
    idx = list(range(a, b))
    p, o = _recta(K, T, idx, pendiente)
    for _ in range(3):
        buenos = [i for i in range(a, b) if abs(T[i] - (o + p * K[i])) < 0.2 * abs(p)]
        if len(buenos) < 4 or len(buenos) == len(idx):
            break
        idx = buenos
        p, o = _recta(K, T, idx, pendiente)
    return p, o, _percentil([abs(T[i] - (o + p * K[i])) for i in idx], 90)


def numerar_pulsos(T, periodo, fijo=False):
    """El número de pulso de cada golpe fuerte (en orden): se cuenta cuántos pulsos
    caben desde el último golpe que encajaba, con el periodo afinado con los 32
    últimos (así un break largo sin golpes no descuenta un pulso). Un golpe a
    contratiempo no afina el periodo."""
    K = [0]
    hist = [0]                       # índices de los golpes que encajan
    p, o = periodo, T[0]
    for i in range(1, len(T)):
        u = hist[-1]
        k = K[u] + max(1, _redondear((T[i] - T[u]) / p))
        K.append(k)
        if len(hist) >= 8 and abs(T[i] - (o + p * k)) >= 0.2 * p:
            continue
        hist.append(i)
        if not fijo and len(hist) >= 8:
            p, o = _recta(K, T, hist[-32:])
        else:
            o = T[i] - p * k
    return K


def rejilla_de_pulsos(on, cuadros, periodo, duracion, bpm_fijo=None):
    """La rejilla [[t0, periodo, n], ...] desde los pulsos seguidos, o [] si hay muy
    pocos pulsos claros. Solo los pulsos con ataque fuerte deciden las rectas.
    `on` es la envolvente con la que se siguieron los pulsos."""
    F = len(on)
    tiempos, fuerzas = [], []
    for b in cuadros:
        a0, b0 = max(0, b - 2), min(F, b + 3)
        m = a0
        for i in range(a0, b0):
            if on[i] > on[m]:
                m = i
        s = float(on[m])
        pos = float(b)
        if s > 0:
            pos = float(m)
            if 0 < m < F - 1:
                izq, der = float(on[m - 1]), float(on[m + 1])
                den = izq - 2 * s + der
                if den < 0:
                    pos = m + _limitar(0.5 * (izq - der) / den, -0.5, 0.5)
        tiempos.append(tiempo_de_cuadro(pos) + DESFASE_ATAQUE)
        fuerzas.append(s)
    umbral = 0.3 * _percentil(fuerzas, 90)
    T = [t for t, s in zip(tiempos, fuerzas) if s > 0 and s >= umbral]
    if len(T) < 8:
        return []
    per_s = (60.0 / bpm_fijo) if bpm_fijo else periodo / FPS
    K = numerar_pulsos(T, per_s, fijo=bool(bpm_fijo))
    tramos = []

    def partir(a, b, padre):
        """Una recta para los pulsos [a, b); si se aparta (la canción deriva), se parte
        en dos. Un trozo que ni partido encaja (un break sin golpes) sigue la recta de
        su padre."""
        if bpm_fijo:
            p, o, _m = _ajuste(K, T, a, b, per_s)
            tramos.append((K[a], p, o))
            return
        p, o, m = _ajuste(K, T, a, b)
        if m <= TOLERANCIA_REJILLA:
            tramos.append((K[a], p, o))
            return
        if b - a < 2 * MIN_TRAMO:
            tramos.append((K[a],) + (padre or (p, o)))
            return
        mitad = (a + b) // 2
        partir(a, mitad, (p, o))
        partir(mitad, b, (p, o))
    partir(0, len(T), None)
    # tramos seguidos con la misma recta se juntan
    juntos = []
    for t in tramos:
        if juntos and abs(juntos[-1][1] - t[1]) < 1e-9 and abs(juntos[-1][2] - t[2]) < 1e-9:
            continue
        juntos.append(t)
    tramos = juntos
    rejilla = []
    ultimo = None
    for i, (k0, p, o) in enumerate(tramos):
        if p <= 0:
            continue
        ka = int(math.ceil(-o / p - 1e-9)) if not rejilla else k0
        kb = tramos[i + 1][0] if i + 1 < len(tramos) else int(math.floor((duracion - 1e-6 - o) / p)) + 1
        while ultimo is not None and ka < kb and o + p * ka <= ultimo + 0.5 * p:
            ka += 1
        if kb <= ka:
            continue
        t0 = o + p * ka
        rejilla.append([round(t0, 4), round(p, 6), kb - ka])
        ultimo = t0 + p * (kb - ka - 1)
    return rejilla


def pulsos(an_o_rejilla):
    """Lista de pulsos (segundos) de un análisis o de una rejilla. Sin rejilla (un
    análisis viejo o escrito a mano) se arma con `uno`/`fase` y el tempo."""
    if isinstance(an_o_rejilla, dict):
        rej = an_o_rejilla.get("rejilla") or []
        if not rej:
            bpm = float(an_o_rejilla.get("bpm") or 0)
            dur = float(an_o_rejilla.get("duracion") or 0)
            if bpm <= 0 or dur <= 0 or an_o_rejilla.get("sin_fase"):
                return []
            p = 60.0 / bpm
            ancla = float(an_o_rejilla.get("uno") or an_o_rejilla.get("fase") or 0.0)
            t = ancla - math.floor(ancla / p) * p
            salida = []
            while t < dur:
                salida.append(round(t, 4))
                t += p
            return salida
    else:
        rej = an_o_rejilla or []
    salida = []
    for t0, p, n in rej:
        salida.extend(t0 + p * i for i in range(int(n)))
    return salida


# ================================================================ rangos y medias

class _Acumulado:
    """Sumas acumuladas para sacar medias de cualquier tramo en O(1)."""

    def __init__(self, valores):
        np = _np()
        v = np.asarray(valores, dtype=np.float64)
        self.n = len(v)
        if v.ndim == 1:
            self.acum = np.concatenate([[0.0], np.cumsum(v)])
        else:
            self.acum = np.vstack([np.zeros((1, v.shape[1])), np.cumsum(v, axis=0)])

    def suma(self, a, b):
        return self.acum[b] - self.acum[a]

    def media(self, a, b):
        return self.suma(a, b) / max(1, b - a)


def _rango(ta, tb, n_ventana, salto, total):
    """Cuadros [a, b) cuyos centros caen en [ta, tb) (al menos uno)."""
    a = int(math.ceil((ta * SR - n_ventana / 2) / salto - 1e-9))
    b = int(math.ceil((tb * SR - n_ventana / 2) / salto - 1e-9))
    a = max(0, min(total - 1, a))
    b = max(a + 1, min(total, b))
    return a, b


def _db(potencia):
    return 10.0 * math.log10(potencia + 1e-12)


def energia_de(db, tasa, brillo):
    """0 a 1: volumen (dB de la media cuadrática), ataques por segundo y brillo."""
    vol = _limitar((db + 42.0) / 30.0)
    if vol <= 0:
        return 0.0
    return 0.6 * vol + 0.25 * _limitar(tasa / 8.0) + 0.15 * _limitar(brillo / 0.25)


class _Medidas:
    """Lo que se mide de cualquier tramo de la canción."""

    def __init__(self, esp, o, croma, pesos_croma):
        np = _np()
        self.F = len(o)
        self.F2 = len(croma)
        self.ms = _Acumulado(esp["ms"])
        self.pot = [_Acumulado(esp["pot"][i]) for i in range(3)]
        self.o = _Acumulado(o)
        positivos = [float(v) for v in o if v > 0]
        umbral = 0.3 * _percentil(positivos, 95) if positivos else 0.0
        picos = np.zeros(self.F)
        if umbral > 0:
            ant = np.concatenate([[0.0], o[:-1]])
            sig = np.concatenate([o[1:], [0.0]])
            picos = ((o > 0) & (o >= ant) & (o > sig) & (o >= umbral)).astype(np.float64)
        self.picos = _Acumulado(picos)
        self.croma = _Acumulado(croma * pesos_croma[:, None]) if self.F2 else None
        self.media_o = float(np.mean(o)) if self.F else 0.0

    def tramo(self, ta, tb):
        a, b = _rango(ta, tb, N_RITMO, SALTO, self.F)
        bandas = [float(p.media(a, b)) for p in self.pot]
        total = sum(bandas)
        dur = max(1e-6, (b - a) / FPS)
        r = {"db": _db(float(self.ms.media(a, b))),
             "graves": _db(bandas[0]), "medios": _db(bandas[1]), "agudos": _db(bandas[2]),
             "potencias": bandas,
             "brillo": bandas[2] / total if total > 0 else 0.0,
             "tasa": float(self.picos.suma(a, b)) / dur,
             "densidad": float(self.o.media(a, b)) / self.media_o if self.media_o > 0 else 0.0}
        r["energia"] = energia_de(r["db"], r["tasa"], r["brillo"])
        if self.croma is not None:
            a2, b2 = _rango(ta, tb, N_TONO, SALTO_TONO, self.F2)
            c = [float(v) for v in self.croma.suma(a2, b2)]
            s = sum(c)
            r["croma"] = [v / s for v in c] if s > 0 else [0.0] * 12
        else:
            r["croma"] = [0.0] * 12
        return r


def _coseno(a, b):
    na = math.sqrt(sum(v * v for v in a))
    nb = math.sqrt(sum(v * v for v in b))
    if na <= 0 or nb <= 0:
        return 0.0
    return sum(x * y for x, y in zip(a, b)) / (na * nb)


def distancia_rasgos(a, b):
    """Lo distintos que suenan dos tramos: ≥ 1 es un cambio de sección (3 dB de
    volumen, 6 dB de graves o de agudos, el doble de ataques o un cambio de acordes)."""
    da = abs(math.log2(max(a["densidad"], 0.05)) - math.log2(max(b["densidad"], 0.05)))
    return max(abs(a["db"] - b["db"]) / 3.0, abs(a["graves"] - b["graves"]) / 6.0,
               abs(a["agudos"] - b["agudos"]) / 6.0, da / 1.0,
               (1.0 - _coseno(a["croma"], b["croma"])) / 0.25)


# ================================================================ compás, frases y secciones

def elegir_uno(tiempos, on, on_bajo, medidas):
    """(índice 0..3 del primer «uno», confianza): de las 4 posiciones del compás,
    la que reúne más golpe, más graves, más cambio de volumen y de acordes."""
    M = len(tiempos)
    if M < 8:
        return 0, 0.0
    F = len(on)
    golpes, bajos, cambios, acordes = [], [], [], []
    for j in range(M):
        f = _redondear(cuadro_de_tiempo(tiempos[j] - DESFASE_ATAQUE))
        a, b = max(0, f - 2), min(F, f + 3)
        golpes.append(float(max(on[a:b])) if b > a else 0.0)
        bajos.append(float(max(on_bajo[a:b])) if b > a else 0.0)
        if 4 <= j and j + 4 < M:
            antes = medidas.tramo(tiempos[j - 4], tiempos[j])
            despues = medidas.tramo(tiempos[j], tiempos[j + 4])
            cambios.append(abs(antes["db"] - despues["db"]))
            acordes.append(1.0 - _coseno(antes["croma"], despues["croma"]))
        else:
            cambios.append(0.0)
            acordes.append(0.0)

    def norm(v, peso):
        m = sum(v) / len(v)
        return [peso * x / m for x in v] if m > 0 else [0.0] * len(v)
    total = [sum(x) for x in zip(norm(golpes, 1.0), norm(bajos, 1.0), norm(cambios, 1.0),
                                 norm(acordes, 2.0))]
    puntos = []
    for fase in range(4):
        vals = total[fase::4]
        puntos.append(sum(vals) / len(vals) if vals else 0.0)
    orden = sorted(range(4), key=lambda i: (-puntos[i], i))
    mejor, segundo = puntos[orden[0]], puntos[orden[1]]
    conf = _limitar((mejor - segundo) / mejor) if mejor > 0 else 0.0
    return orden[0], conf


def _inicio_compas(tiempos, j0, k):
    """Segundo en que empieza el compás k (desde el «uno»), extrapolando al final."""
    i = j0 + 4 * k
    if i < len(tiempos):
        return tiempos[i]
    p = tiempos[-1] - tiempos[-2] if len(tiempos) >= 2 else 0.5
    return tiempos[-1] + (i - len(tiempos) + 1) * p


def estructura(tiempos, j0, duracion, medidas, fin_musica):
    """Compases, frases, secciones y puntos de mezcla."""
    # compases hasta donde acaba la música (no se cuentan los del silencio final)
    largo = 4 * (tiempos[-1] - tiempos[-2]) if len(tiempos) >= 2 else 2.0
    tope = min(duracion, fin_musica) - 0.25 * largo
    K = 0
    while _inicio_compas(tiempos, j0, K) < tope:
        K += 1
    if K == 0:
        return None
    compas = [_inicio_compas(tiempos, j0, k) for k in range(K + 1)]

    def media(a, b):
        """Rasgos de los compases [a, b)."""
        return medidas.tramo(compas[a], min(compas[b], duracion))
    rasgos = [media(k, k + 1) for k in range(K)]
    # desfase de las frases: dónde caen los mayores cambios, mirando 4 compases a cada lado
    desfase = 0
    if K >= 16:
        novedad = {k: distancia_rasgos(media(k - 4, k), media(k, k + 4)) for k in range(4, K - 3)}
        puntos = []
        for o in range(COMPASES_FRASE):
            v = [novedad[k] for k in novedad if (k - o) % COMPASES_FRASE == 0]
            puntos.append(sum(v) / len(v) if v else 0.0)
        mejor = max(range(COMPASES_FRASE), key=lambda o: (puntos[o], -o))
        desfase = mejor if puntos[mejor] > puntos[0] * 1.25 else 0
    inicios = [k for k in range(K) if (k - desfase) % COMPASES_FRASE == 0]
    frases = [round(compas[k], 3) for k in inicios]
    # secciones: bloques de una frase que se juntan mientras suenen parecido
    cortes = [0] + [k for k in inicios if k > 0] + [K]
    bloques = [[cortes[i], cortes[i + 1]] for i in range(len(cortes) - 1) if cortes[i + 1] > cortes[i]]
    rb = [media(a, b) for a, b in bloques]
    while len(bloques) > 1:
        dist = [distancia_rasgos(rb[i], rb[i + 1]) for i in range(len(bloques) - 1)]
        i = min(range(len(dist)), key=lambda q: (dist[q], q))
        if dist[i] >= 1.0:
            break
        bloques[i] = [bloques[i][0], bloques[i + 1][1]]
        rb[i] = media(bloques[i][0], bloques[i][1])
        del bloques[i + 1], rb[i + 1]
    ref_db = _percentil([r["db"] for r in rasgos], 80)
    ref_g = _percentil([r["graves"] for r in rasgos], 80)

    def bajo(r):
        return r["db"] < ref_db - 3.0 or r["graves"] < ref_g - 8.0
    tipos = ["cuerpo"] * len(bloques)
    if len(bloques) >= 2:
        if bajo(rb[0]) and bloques[0][1] - bloques[0][0] <= 0.4 * K:
            tipos[0] = "intro"
        if bajo(rb[-1]) and bloques[-1][1] - bloques[-1][0] <= 0.4 * K:
            tipos[-1] = "outro"
    for i in range(1, len(bloques) - 1):
        if bajo(rb[i]):
            tipos[i] = "break"
    for i in range(1, len(bloques)):
        if tipos[i] == "cuerpo" and tipos[i - 1] == "break" and rb[i]["db"] >= ref_db - 1.5:
            tipos[i] = "drop"
    secciones = []
    for (a, b), tipo in zip(bloques, tipos):
        ini, fin = compas[a], min(compas[b], duracion)
        secciones.append({"inicio": round(ini, 3), "fin": round(fin, 3), "compas": a,
                          "compases": b - a, "tipo": tipo,
                          "energia": round(medidas.tramo(ini, fin)["energia"], 3)})
    # puntos de mezcla, siempre en inicio de frase
    if tipos[0] == "intro":
        kf = bloques[0][1]
        if kf > 32:
            kf = max([k for k in inicios if 8 <= k <= 32] or [kf])
    else:
        kf = min([k for k in inicios if k >= 8] or [0])
    kfm = max([k for k in range(K) if compas[k] <= fin_musica] or [K - 1])
    if tipos[-1] == "outro" and len(bloques) >= 2:
        ks = bloques[-1][0]
        if kfm + 1 - ks > 32:
            ks = min([k for k in inicios if kfm + 1 - k <= 32] or [ks])
    else:
        cand = [k for k in inicios if kfm + 1 - k >= 16 and k >= kf]
        if not cand:
            cand = [k for k in inicios if kfm + 1 - k >= 8 and k >= kf]
        ks = max(cand) if cand else kf
    ks = max(ks, kf)
    return {"compases": K, "frases": frases, "frase_desfase": desfase,
            "secciones": secciones, "intro_fin": round(compas[kf], 3),
            "salida_inicio": round(compas[min(ks, K)], 3)}


def bordes_de_musica(ms, duracion):
    """(inicio, fin) de lo que se oye: donde el volumen (medio segundo) está a menos
    de 30 dB del de las partes fuertes."""
    np = _np()
    if len(ms) == 0:
        return 0.0, duracion
    suave = media_movil(ms, _redondear(0.25 * FPS))
    db = 10.0 * np.log10(suave + 1e-12)
    ref = _percentil(db.tolist(), 95)
    vivos = np.nonzero(db >= ref - 30.0)[0]
    if len(vivos) == 0:
        return 0.0, duracion
    mitad = N_RITMO / 2 / SR
    ini = max(0.0, tiempo_de_cuadro(int(vivos[0])) - mitad)
    fin = min(duracion, tiempo_de_cuadro(int(vivos[-1])) + mitad)
    return round(ini, 3), round(fin, 3)


# ================================================================ todo junto

def _vacio(duracion, energia=0.0, perfil=None, croma=None, bordes=(0.0, 0.0)):
    return {"bpm": 0.0, "bpm_conf": 0.0, "claridad": 0.0, "fase": 0.0, "uno": 0.0,
            "uno_conf": 0.0, "rejilla": [], "compases": 0, "frases": [], "frase_desfase": 0,
            "secciones": [], "intro_fin": None, "salida_inicio": None,
            "inicio_musica": bordes[0], "fin_musica": bordes[1],
            "energia": energia, "curva_energia": [0.0] * COLUMNAS,
            "bandas": {"graves": [0.0] * COLUMNAS, "medios": [0.0] * COLUMNAS,
                       "agudos": [0.0] * COLUMNAS},
            "perfil": perfil or [0.0] * COLUMNAS, "tonica": -1, "modo": "", "camelot": "",
            "tono": "", "tono_conf": 0.0, "croma": croma or [0.0] * 12,
            "duracion": round(duracion, 2), "version": VERSION_ANALISIS}


def analizar_muestras(muestras, sr=SR_LEGADO, bpm_fijo=None):
    """Analiza audio mono (enteros de 16 bits o flotantes de -1 a 1) a `sr` Hz.
    `bpm_fijo`: el tempo escrito a mano (se respeta y solo se busca dónde cae).
    Devuelve el dict del análisis (ver arriba) o None si dura menos de 8 s."""
    np = _np()
    x = a_flotante(muestras, sr)
    duracion = len(x) / SR
    if duracion < 8.0:
        return None
    esp = espectro_ritmo(x)
    ms = esp["ms"]
    if len(ms) == 0 or float(ms.max()) < 1e-10:
        return _vacio(duracion, bordes=(0.0, round(duracion, 3)))
    o = realzar(esp["flujo"])
    o_bajo = realzar(esp["flujo_bajo"])
    croma_c, pesos_c, _afinacion = croma_de(x)
    medidas = _Medidas(esp, o, croma_c, pesos_c)
    ini_m, fin_m = bordes_de_musica(ms, duracion)

    # columnas para dibujar: volumen, energía y bandas
    perfil, curva, bandas = [], [], [[], [], []]
    for c in range(COLUMNAS):
        r = medidas.tramo(c * duracion / COLUMNAS, (c + 1) * duracion / COLUMNAS)
        perfil.append(math.sqrt(10 ** (r["db"] / 10.0)))
        curva.append(round(r["energia"], 2))
        for i in range(3):
            bandas[i].append(math.sqrt(r["potencias"][i]))
    mx = max(perfil) or 1.0
    perfil = [round(v / mx, 3) for v in perfil]
    bandas = [[round(v / (max(b) or 1.0), 2) for v in b] for b in bandas]

    # tonalidad
    croma_g = [0.0] * 12
    if len(croma_c):
        croma_g = [float(v) for v in (croma_c * pesos_c[:, None]).sum(axis=0)]
    tope = max(croma_g) or 1.0
    croma_g = [round(v / tope, 3) for v in croma_g]
    tonica, modo, tono_conf = armonia.estimar_tono(croma_g)

    toda = medidas.tramo(ini_m, max(fin_m, ini_m + 1.0))
    r = _vacio(duracion, perfil=perfil, croma=croma_g, bordes=(ini_m, fin_m))
    r.update({"curva_energia": curva,
              "bandas": {"graves": bandas[0], "medios": bandas[1], "agudos": bandas[2]},
              "tonica": tonica, "modo": modo, "camelot": armonia.camelot(tonica, modo),
              "tono": armonia.nombre_tono(tonica, modo), "tono_conf": tono_conf})

    # tempo y pulsos
    if bpm_fijo:
        periodo, claridad = FPS * 60.0 / float(bpm_fijo), 1.0
        bajo = claridad_en(o_bajo, periodo) >= 0.3
    else:
        est = estimar_tempo(o, o_bajo)
        periodo, claridad, bajo = est if est else (None, 0.0, False)
        if claridad < CLARIDAD_MIN:          # ruido o algo sin pulso: no se inventa un tempo
            periodo = None
    rejilla = []
    desv = float(np.std(o))
    if periodo and desv > 0:
        # si el bombo marca el pulso, manda al seguirlo: en una intro solo con charles
        # los pulsos siguen donde iría el bombo (no a contratiempo)
        env = o / desv
        desv_b = float(np.std(o_bajo))
        if bajo and desv_b > 0:
            env = env + 2.0 * o_bajo / desv_b
        cuadros = seguir_pulsos(env, periodo)
        rejilla = rejilla_de_pulsos(env, cuadros, periodo, duracion,
                                    float(bpm_fijo) if bpm_fijo else None)
    ritmo_e = 0.0
    if rejilla:
        n_total = sum(n for _t, _p, n in rejilla)
        per_medio = sum(p * n for _t, p, n in rejilla) / n_total
        bpm = float(bpm_fijo) if bpm_fijo else 60.0 / per_medio
        if not bpm_fijo:
            while bpm > BPM_MAX * 1.02:
                bpm /= 2
            while bpm < BPM_MIN / 1.02:
                bpm *= 2
        ritmo_e = _limitar((bpm - 70.0) / 110.0)
        tiempos = pulsos(rejilla)
        j0, uno_conf = elegir_uno(tiempos, o, o_bajo, medidas)
        r.update({"bpm": round(bpm, 2), "bpm_conf": round(claridad, 3),
                  "claridad": round(claridad, 3), "rejilla": rejilla,
                  "fase": round(tiempos[0], 3), "uno": round(tiempos[j0], 3),
                  "uno_conf": round(uno_conf, 3)})
        est = estructura(tiempos, j0, duracion, medidas, fin_m)
        if est:
            r.update(est)
    elif bpm_fijo:
        r.update({"bpm": round(float(bpm_fijo), 2), "bpm_conf": 1.0, "claridad": 1.0,
                  "sin_fase": True})
    e = toda["energia"]
    r["energia"] = round(0.8 * e + 0.2 * ritmo_e, 3) if e > 0 else 0.0
    if bpm_fijo:
        r["manual"] = True
    return r


# ================================================================ con ffmpeg

def decodificar(fuente, exe, max_segundos=MAX_SEGUNDOS, sr=SR):
    """Audio de la canción en mono a `sr` Hz como `array('h')`, o None si falla."""
    import subprocess
    from array import array
    origen = (fuente or {}).get("archivo") or (fuente or {}).get("audio_url") \
        or (fuente or {}).get("url")
    if not exe or not origen:
        return None
    cmd = [exe, "-hide_banner", "-nostats", "-nostdin", "-loglevel", "error"]
    if not (fuente or {}).get("archivo"):
        cab = fuente.get("cabeceras") or {}
        if cab.get("User-Agent"):
            cmd += ["-user_agent", cab["User-Agent"]]
        otras = "".join(f"{k}: {v}\r\n" for k, v in cab.items()
                        if v and k.lower() not in ("user-agent", "accept-encoding"))
        if otras:
            cmd += ["-headers", otras]
        cmd += ["-rw_timeout", "15000000"]
    cmd += ["-t", str(int(max_segundos)), "-i", origen, "-vn", "-sn", "-dn", "-ac", "1",
            "-ar", str(int(sr)), "-f", "s16le", "-"]
    banderas = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    banderas |= getattr(subprocess, "IDLE_PRIORITY_CLASS", 0)
    try:
        r = subprocess.run(cmd, capture_output=True, timeout=180, creationflags=banderas)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0 or len(r.stdout) < sr * 2 * 8:
        return None
    m = array("h")
    m.frombytes(r.stdout[:len(r.stdout) // 2 * 2])
    return m


def analizar_fuente(fuente, exe=None, bpm_fijo=None):
    if exe is None:
        from .reproduccion import _ffmpeg_exe
        exe = _ffmpeg_exe()
    m = decodificar(fuente, exe)
    if m is None:
        return None
    return analizar_muestras(m, SR, bpm_fijo=bpm_fijo)


# ================================================================ caché

def _clave(pista):
    return str((pista or {}).get("clave") or (pista or {}).get("video_id") or "")


def leer_cache(col):
    return col.estado(CLAVE_CACHE, None) or {}


def analisis_guardado(col, pista):
    """Lo guardado de una canción (también lo de la versión 2, que trae tempo y compás
    pero no tonalidad ni frases), o None."""
    a = leer_cache(col).get(_clave(pista))
    try:
        v = int((a or {}).get("version") or 0)
    except (TypeError, ValueError):
        v = 0
    if a and v >= VERSION_MINIMA:
        return a
    return None


def necesita_analisis(an):
    """Si conviene (re)analizar: no hay nada, es de una versión anterior o es un
    tempo escrito a mano al que aún le falta la rejilla (`pendiente`)."""
    try:
        return not an or int(an.get("version") or 0) < VERSION_ANALISIS or bool(an.get("pendiente"))
    except (TypeError, ValueError):
        return True


def bpm_manual(an):
    """El tempo escrito a mano de un análisis guardado (para respetarlo al repetirlo)."""
    if an and an.get("manual"):
        try:
            b = float(an.get("bpm") or 0)
        except (TypeError, ValueError):
            return None
        return b if b > 0 else None
    return None


def guardar_analisis(col, pista, datos):
    """Guarda (o corrige a mano) el análisis de una canción."""
    clave = _clave(pista)
    if not clave:
        return
    cache = leer_cache(col)
    cache.pop(clave, None)
    cache[clave] = {**datos, "version": datos.get("version") or VERSION_ANALISIS, "t": time.time()}
    while len(cache) > MAX_CACHE:
        cache.pop(next(iter(cache)))
    col.guardar_estado(CLAVE_CACHE, cache)


def fuente_local(col, pista):
    """La canción en el disco (descargada o importada), o None. Se llama desde la
    pantalla: toca la colección."""
    a = (pista or {}).get("archivo")
    if a and os.path.exists(a):
        return {"archivo": a}
    if (pista or {}).get("video_id"):
        copia = col.copia_local(pista["video_id"], False)
        if copia:
            return {"archivo": copia[0]}
    return None


def analizar_en_hilo(fuente, pista, ajustes=None, exe=None, bpm_fijo=None):
    """El trabajo pesado, para un hilo de fondo (no toca la colección). Si la canción
    no está en el disco pide la dirección de su audio, como al reproducir.
    `bpm_fijo`: el tempo escrito a mano, que se conserva."""
    if fuente is None and ajustes is not None and (pista or {}).get("video_id"):
        try:
            from . import catalogo
            fuente = dict(catalogo.resolver(pista["video_id"], "audio", ajustes["calidad_audio"],
                                            ajustes["codec_video"], ajustes))
        except Exception:  # noqa: BLE001
            fuente = None
    if fuente is None:
        return None
    antes = _prioridad(None)
    try:
        return analizar_fuente(fuente, exe, bpm_fijo=bpm_fijo)
    finally:
        _prioridad(antes)


def _prioridad(volver_a):
    """En un hilo de fondo de Qt: con None baja la prioridad (el análisis nunca le quita
    CPU a la reproducción ni a la interfaz) y devuelve la que tenía; con una prioridad,
    la restaura (el hilo vuelve a la reserva para otros trabajos). Nunca toca el hilo de
    la interfaz."""
    try:
        from PySide6.QtCore import QCoreApplication, QThread
        hilo = QThread.currentThread()
        app = QCoreApplication.instance()
        if hilo is None or (app is not None and hilo is app.thread()):
            return None
        if volver_a is None:
            previa = hilo.priority()
            if previa == QThread.Priority.InheritPriority:
                previa = QThread.Priority.NormalPriority
            hilo.setPriority(QThread.Priority.LowPriority)
            return previa
        hilo.setPriority(volver_a)
    except Exception:  # noqa: BLE001
        pass
    return None


def analizar_pista(col, pista, exe=None, forzar=False, ajustes=None):
    """El análisis de una canción: de la caché o calculándolo (bloquea: úsalo en un
    hilo o en pruebas). Si lo guardado es de una versión anterior se repite; si no se
    puede, se devuelve lo guardado. None si no hay nada."""
    previo = analisis_guardado(col, pista)
    if not forzar and previo and not necesita_analisis(previo):
        return previo
    datos = analizar_en_hilo(fuente_local(col, pista), pista, ajustes, exe,
                             bpm_fijo=bpm_manual(previo))
    if datos:
        guardar_analisis(col, pista, datos)
        return datos
    return previo


def corregir_ritmo(col, pista, bpm):
    """El tempo escrito o «tocado» a mano. Conserva lo ya calculado (tonalidad,
    energía, secciones). Si el tempo es el mismo que el de la rejilla, la rejilla sigue
    valiendo; si no, se quita, la mezcla usa `uno` con el tempo nuevo y queda
    `pendiente`: al volver a analizar se busca la rejilla con ESE tempo (no se pisa).
    Sin análisis previo no se sabe dónde cae el compás (`sin_fase`)."""
    previo = analisis_guardado(col, pista) or {}
    bpm = round(float(bpm), 2)
    antes = float(previo.get("bpm") or 0)
    mismo = antes > 0 and abs(bpm / antes - 1) < 0.002 and bool(previo.get("rejilla"))
    datos = {**previo, "bpm": bpm, "claridad": 1.0, "bpm_conf": 1.0, "manual": True,
             "fase": previo.get("fase", 0.0), "uno": previo.get("uno", 0.0),
             "energia": previo.get("energia", 0.5), "perfil": previo.get("perfil", []),
             "duracion": previo.get("duracion", 0.0),
             "sin_fase": not previo.get("perfil")}
    if not mismo:
        datos["rejilla"] = []
        datos["pendiente"] = True
    else:
        datos.pop("pendiente", None)
    datos.pop("t", None)
    datos["version"] = previo.get("version") or VERSION_ANALISIS
    guardar_analisis(col, pista, datos)
    return datos
