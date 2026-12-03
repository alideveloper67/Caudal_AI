# -*- coding: utf-8 -*-
"""Transiciones DJ del teléfono, medidas con el libmpv de verdad (el de la PC; sin altavoces: ao=pcm a un WAV).

Uso (desde C:\\Users\\USER\\Caudal\\app):
    flutter test test/transicion_dj_test.dart        # escribe build/transicion_dj/guion.json
    python herramientas/medir_transicion_dj.py

El guion trae, para cada escenario, el plan (nucleo/transicion_dj.dart) y lo que el teléfono haría en cada tic de
30 Hz: volúmenes y las órdenes `af-command` ya con su umbral. Aquí:
  * se fabrican las dos canciones con clics a su BPM (bombo en cada pulso, una campanita en cada «uno»);
  * cada una suena por mpv con SU cadena `@dj` (los `equalizer` del teléfono) y las mismas órdenes, puestas en su
    segundo exacto con `asendcmd` (solo para medir: el teléfono no tiene `asendcmd`, manda `af-command` a 30 Hz);
    la que entra, con la velocidad del plan (corrección de tono de mpv: `scaletempo`);
  * se mezclan con los volúmenes del plan (en escalones de 30 Hz, como el teléfono) y se mide:
      - desfase de cada «uno» de la que sale con el de la que entra (ms)        → ≤ 10 ms
      - pico de la mezcla                                                       → ≤ 0 dBFS
      - graves (< 120 Hz) en el cruce frente a una canción sola                → ≤ +1,5 dB (nunca dos graves)
      - grave quitado de la que entra antes del cambio                         → ≥ 18 dB menos
      - ruido de los escalones del filtro (zipper) frente a la señal           → ≤ -50 dB
      - el volumen de mpv es cúbico (volumen 50 → amplitud 0,125)
Lo que NO mide (solo en un teléfono): lo que tarda cada salida de sonido (opensles/audiotrack) y el arranque real
de los dos motores a la vez; eso lo cubre el amarre de fase (CorrectorFase, simulado en las pruebas de Dart).
Sale con código 1 si algo no cumple.
"""

import json
import os
import subprocess
import sys
import tempfile
import time

import numpy as np

AQUI = os.path.dirname(os.path.abspath(__file__))
APP = os.path.dirname(AQUI)
ESCRITORIO = os.path.join(os.path.dirname(APP), "escritorio")
sys.path.insert(0, ESCRITORIO)

from descargador import mpv_carga, separacion  # noqa: E402

SR = 44100
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
mpv = mpv_carga.modulo()
FF = separacion._ffmpeg()
FALLOS = []


def comprobar(ok, texto):
    print(("  OK   " if ok else "  FALLA ") + texto)
    if not ok:
        FALLOS.append(texto)


def escribir(ruta, x):
    r = subprocess.run([FF, "-y", "-loglevel", "error", "-f", "f32le", "-ar", str(SR), "-ac", "1", "-i", "-",
                        "-c:a", "flac", "-sample_fmt", "s32", ruta],
                       input=np.ascontiguousarray(x, np.float32).tobytes(), capture_output=True)
    assert r.returncode == 0, r.stderr


def leer(ruta):
    r = subprocess.run([FF, "-loglevel", "error", "-i", ruta, "-ac", "1", "-f", "f32le", "-"], capture_output=True)
    return np.frombuffer(r.stdout, np.float32).astype(np.float64)


def banda(x, lo, hi):
    """Filtro de banda por FFT (sin fase: no mueve los golpes)."""
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    X[(f < lo) | (f > hi)] = 0
    return np.fft.irfft(X, len(x))


def envolvente(x, ms=2.0):
    n = max(1, int(SR * ms / 1000))
    return np.convolve(np.abs(x), np.ones(n) / n, mode="same")


def ataques(x, esperados, lo, hi, ventana=0.12):
    """Para cada tiempo esperado (segundos del WAV), el ataque más cercano: cruce del 30 % del pico local."""
    env = envolvente(banda(x, lo, hi))
    salida = []
    for t in esperados:
        a, b = int((t - ventana) * SR), int((t + ventana) * SR)
        if a < 0 or b >= len(env):
            salida.append(np.nan)
            continue
        seg = env[a:b]
        pico = seg.max()
        if pico < 1e-4:
            salida.append(np.nan)
            continue
        i = int(np.argmax(seg >= 0.3 * pico))
        salida.append((a + i) / SR)
    return np.array(salida)


def cancion(bpm, uno, dur, bombo_hz, campana_hz, tic_hz, pad):
    """Bombo y un tic en cada pulso (más fuerte en el uno), campanita en cada uno, charles a contratiempo y un
    acorde. El tic y la campanita (medios-agudos) sirven para medir la fase aunque el filtro quite los graves."""
    n = int(dur * SR)
    x = np.zeros(n)
    p = 60.0 / bpm
    k0 = -int(uno / p)
    tb = np.arange(int(0.3 * SR)) / SR
    bombo = np.sin(2 * np.pi * bombo_hz * tb) * np.exp(-tb / 0.12)
    tc = np.arange(int(0.03 * SR)) / SR
    campana = np.sin(2 * np.pi * campana_hz * tc) * np.hanning(len(tc))
    tt = np.arange(int(0.015 * SR)) / SR
    tic = np.sin(2 * np.pi * tic_hz * tt) * np.hanning(len(tt))
    rng = np.random.default_rng(int(bpm * 100))
    charles = banda(rng.standard_normal(int(0.02 * SR)), 7000, 12000) * np.hanning(int(0.02 * SR))
    charles /= np.abs(charles).max()
    k = k0
    while True:
        t = uno + k * p
        if t >= dur - 0.4:
            break
        if t >= 0:
            i = int(round(t * SR))
            es_uno = (k % 4) == 0
            x[i:i + len(bombo)] += (0.55 if es_uno else 0.42) * bombo
            if es_uno:
                x[i:i + len(campana)] += 0.12 * campana
            x[i:i + len(tic)] += 0.05 * tic
            j = int(round((t + p / 2) * SR))
            x[j:j + len(charles)] += 0.05 * charles[: max(0, min(len(charles), n - j))]
        k += 1
    t = np.arange(n) / SR
    for f in pad:
        x += 0.035 * np.sin(2 * np.pi * f * t)
    return x / np.abs(x).max() * 10 ** (-1 / 20)   # pico a -1 dBFS


def con_ordenes(cadena, archivo):
    """La cadena del teléfono con `asendcmd` delante de sus `equalizer` (el resto, como el estirador, igual)."""
    eq, _, resto = cadena.partition("],@")
    eq = eq[eq.index("lavfi=[") + 7:].rstrip("]")
    return f"@dj:lavfi=[asendcmd=f={archivo},{eq}]" + (f",@{resto}" if resto else "")


def tocar(ruta, cadena, ordenes, inicio, fin, velocidad, carpeta, nombre):
    """Reproduce [inicio, fin] de `ruta` por mpv con `cadena` + las órdenes (tiempo de la canción) y la velocidad."""
    cmds = os.path.join(carpeta, f"{nombre}.cmd")
    with open(cmds, "w", encoding="utf-8") as f:
        for t, lista in ordenes:
            if lista:
                f.write(f"{t:.4f} " + ", ".join(f"{fil} {c} {v}" for c, v, fil in lista) + ";\n")
    salida = os.path.join(carpeta, f"{nombre}.wav")
    previo = os.getcwd()
    os.chdir(carpeta)      # asendcmd con ruta relativa (las de Windows llevan «:»)
    try:
        af = con_ordenes(cadena, f"{nombre}.cmd") if any(lista for _, lista in ordenes) else cadena
        m = mpv.MPV(ao="pcm", ao_pcm_file=salida, vo="null", video="no", msg_level="all=warn", af=af,
                    speed=velocidad, audio_pitch_correction="yes")
        try:
            m.loadfile(ruta, start=f"{inicio:.4f}", end=f"{fin:.4f}")
            m.wait_until_playing(timeout=15)
            limite = time.time() + 120
            while m.time_pos is not None and time.time() < limite:
                time.sleep(0.02)
        finally:
            m.terminate()
    finally:
        os.chdir(previo)
    return leer(salida)


def volumen_cubico(carpeta):
    print("\nVolumen de mpv")
    t = np.arange(SR * 4) / SR
    ruta = os.path.join(carpeta, "seno.flac")
    escribir(ruta, 0.5 * np.sin(2 * np.pi * 440 * t))
    salida = os.path.join(carpeta, "vol50.wav")
    m = mpv.MPV(ao="pcm", ao_pcm_file=salida, vo="null", video="no", msg_level="all=no", volume=50)
    m.loadfile(ruta)
    m.wait_until_playing(timeout=10)
    while m.time_pos is not None:
        time.sleep(0.02)
    m.terminate()
    amp = np.abs(leer(salida)[SR:2 * SR]).max() / 0.5
    comprobar(abs(amp - 0.125) < 0.005, f"volumen 50 → amplitud {amp:.4f} (cúbico: 0,125; lineal sería 0,5)")


def zipper(guion, carpeta):
    """Las órdenes del cambio de graves (las de la que sale, en sus tics) sobre tonos graves puros: lo que salga
    por encima de 1,5 kHz son escalones del filtro."""
    print("\nEscalones del filtro (zipper)")
    esc = guion["escenarios"][0]
    plan = esc["plan"]
    t = np.arange(SR * 12) / SR
    x = sum(0.15 * np.sin(2 * np.pi * f * t) for f in (45, 70, 105, 200, 400))
    ruta = os.path.join(carpeta, "graves.flac")
    escribir(ruta, x)
    # las órdenes de las dos (la que sale baja sus graves, la que entra los sube), puestas desde el segundo 3
    for lado in ("sale", "entra"):
        ordenes = [(3 + (tic["s"] - plan["desde"]) * 0.25, tic[f"ordenes_{lado}"]) for tic in esc["tics"]]
        ordenes = [(max(0.0, a), b) for a, b in ordenes]
        y = tocar(ruta, esc[f"cadena_{lado}"], ordenes, 0, 12, 1.0, carpeta, f"zip_{lado}")
        senal = np.sqrt(np.mean(y[SR:-SR] ** 2))
        alto = banda(y, 1500, 20000)[SR:-SR]
        ruido = np.sqrt(np.mean(alto ** 2)) + 1e-12
        pico = np.abs(alto).max() + 1e-12
        db = 20 * np.log10(ruido / senal)
        dbp = 20 * np.log10(pico / senal)
        comprobar(db <= -50 and dbp <= -30, f"{lado}: ruido de escalones {db:.1f} dB (pico {dbp:.1f} dB) frente a la señal")


def escenario(esc, carpeta):
    plan = esc["plan"]
    a, b = esc["a"], esc["b"]
    print(f"\n{esc['nombre']}: {plan['motivo']}")
    ra, rb = os.path.join(carpeta, "a.flac"), os.path.join(carpeta, "b.flac")
    xa = cancion(a["bpm"], a["uno"], a["dur"], 55, 2500, 1100, (220, 277.2, 329.6))
    xb = cancion(b["bpm"], b["uno"], b["dur"], 62, 3300, 1500, (246.9, 311.1, 370))
    escribir(ra, xa)
    escribir(rb, xb)
    tics = esc["tics"]
    s0 = plan["arranque_sale"] - 0.5           # la que sale suena desde aquí (0,5 s antes de que arranque la otra)
    fin_s = plan["hasta"] + 1.0
    e0 = plan["arranque_entra"]
    razon = plan["razon"]
    fin_e = e0 + (fin_s - plan["arranque_sale"]) * razon + 0.5
    ya = tocar(ra, esc["cadena_sale"], [(t["s"], t["ordenes_sale"]) for t in tics], s0, fin_s, 1.0, carpeta, "sale")
    yb = tocar(rb, esc["cadena_entra"], [(t["e"], t["ordenes_entra"]) for t in tics], e0, fin_e, razon, carpeta, "entra")
    # duración de la que entra: la del tempo pedido (scaletempo no cambia el largo de más)
    esperado = (fin_e - e0) / razon
    comprobar(abs(len(yb) / SR - esperado) < 0.01, f"la que entra dura {len(yb) / SR:.3f} s (esperado {esperado:.3f} s a ×{razon:.4f})")

    # mezcla en tiempo de reloj: la que sale empieza en 0; la que entra arranca 0,5 s después
    off = int(round(0.5 * SR))
    n = max(len(ya), off + len(yb))
    sa = np.zeros(n)
    sb = np.zeros(n)
    sa[:len(ya)] = ya
    sb[off:off + len(yb)] = yb
    ga = np.ones(n)
    gb = np.zeros(n)
    for i, tic in enumerate(tics):                  # escalones de 30 Hz, como el teléfono
        i0 = int(round((tic["s"] - s0) * SR))
        i1 = int(round((tics[i + 1]["s"] - s0) * SR)) if i + 1 < len(tics) else n
        ga[max(0, i0):i1] = tic["amp_sale"]
        gb[max(0, i0):i1] = tic["amp_entra"]
    ga[int(round((tics[-1]["s"] - s0) * SR)):] = 0
    mezcla = sa * ga + sb * gb
    escribir(os.path.join(carpeta, f"mezcla_{plan['tipo']}.flac"), np.clip(mezcla, -1, 1))

    # alineación: unos (campanitas) y pulsos (bombos) de la que sale frente a los de la que entra
    pa, pb = 60 / a["bpm"], 60 / b["bpm"]
    k = np.ceil((plan["desde"] - a["uno"]) / pa)
    unos_a = [a["uno"] + kk * pa for kk in np.arange(k, k + 400) if (kk % 4) == 0 and a["uno"] + kk * pa <= plan["hasta"]]
    t_a = np.array(unos_a) - s0                                    # en reloj
    camp_a = ataques(sa, t_a, 2300, 2700)
    camp_b = ataques(sb, t_a, 3100, 3500)
    err = (camp_b - camp_a) * 1000
    err = err[~np.isnan(err)]
    print("       unos (ms):", " ".join(f"{e:+.1f}" for e in err))
    comprobar(len(err) >= max(1, plan["compases"]) and np.abs(err).max() <= 10,
              f"unos alineados: {len(err)} medidos, desfase máx {np.abs(err).max() if len(err) else float('nan'):.1f} ms, "
              f"medio {err.mean() if len(err) else float('nan'):+.1f} ms")
    if plan["tipo"] != "corte":
        pulsos = np.array([a["uno"] + kk * pa for kk in np.arange(k, k + 400)
                           if a["uno"] + kk * pa <= plan["hasta"]]) - s0
        ba_ = ataques(sa, pulsos, 1000, 1200)
        bb_ = ataques(sb, pulsos, 1400, 1600)
        e2 = (bb_ - ba_) * 1000
        e2 = e2[~np.isnan(e2)]
        # (los pulsos de en medio, estirados, se corren algo más: el estirador busca en 20 ms; ver estiradorDj)
        tope = 10 if razon == 1 else 12
        comprobar(np.abs(e2).max() <= tope, f"cada pulso: {len(e2)} medidos, desfase máx {np.abs(e2).max():.1f} ms "
                  f"(tope {tope} ms), medio {e2.mean():+.1f} ms")
    del pb

    # picos
    pico = 20 * np.log10(np.abs(mezcla).max())
    comprobar(pico <= 0.0, f"pico de la mezcla {pico:+.2f} dBFS (cada canción sola: -1 dBFS)")

    # graves: en tramos de 46 ms, < 120 Hz. Cada tramo de la mezcla frente a la más fuerte de las dos sin tocar
    # (sin volumen ni filtros): con el cambio de graves bien hecho nunca suman dos bajos.
    def graves_rms(x):
        g = banda(x, 20, 120)
        m = int(0.046 * SR)
        return np.array([np.sqrt(np.mean(g[i:i + m] ** 2)) for i in range(0, len(g) - m, m)])

    # cada uno por su lado (con su volumen y sus filtros): cuando uno lleva el bajo fuerte, el otro, apagado
    ls, le = graves_rms(sa * ga), graves_rms(sb * gb)
    i_desde, i_hasta = int((plan["desde"] - s0) / 0.046), int((plan["hasta"] - s0) / 0.046)
    ref = np.percentile(graves_rms(sa)[: max(3, i_desde - 1)], 90)      # el nivel de los golpes de la que sale
    tramo = slice(max(0, i_desde - 2), i_hasta + 3)
    juntos = np.minimum(ls[tramo], le[tramo]) / ref
    peor = 20 * np.log10(max(juntos.max(), 1e-6))
    if os.environ.get("DJ_DEPURAR"):
        for j in np.argsort(juntos)[-3:]:
            i = j + tramo.start
            print(f"       s={s0 + i * 0.046:.2f} avance={(s0 + i * 0.046 - plan['desde']) / max(1e-9, plan['hasta'] - plan['desde']):.3f} "
                  f"sale={20 * np.log10(ls[i] / ref + 1e-9):+.1f} dB entra={20 * np.log10(le[i] / ref + 1e-9):+.1f} dB")
    tope = -6 if plan["tipo"] == "corte" else -12
    comprobar(peor <= tope, f"graves juntos en el cruce: el más débil de los dos, como mucho {peor:+.1f} dB "
              f"(tope {tope} dB: nunca dos bajos a la vez)")
    if plan["tipo"] in ("graves", "filtro"):
        # la que sale pierde de verdad sus graves con el filtro (no solo con el volumen)
        fin_tramo = slice(i_hasta - max(2, (i_hasta - i_desde) // 6), i_hasta)
        cruda = graves_rms(np.concatenate([xa[int(round(s0 * SR)):], np.zeros(n)])[:n])
        quita = 20 * np.log10(np.median(graves_rms(sa)[fin_tramo]) / max(1e-9, np.median(cruda[fin_tramo])))
        comprobar(quita <= -15, f"la que sale, al final del cambio, con {quita:.1f} dB de graves (filtro)")
    if plan["tipo"] == "graves":
        gb_ = graves_rms(sb)
        antes = np.median(gb_[i_desde:i_desde + int(0.3 * (i_hasta - i_desde))])
        despues = np.median(gb_[i_hasta - int(0.2 * (i_hasta - i_desde)):i_hasta])
        caida = 20 * np.log10(despues / max(antes, 1e-9))
        comprobar(caida >= 18, f"la que entra llega sin graves: {caida:.1f} dB menos que tras el cambio")


def main():
    ruta = os.path.join(APP, "build", "transicion_dj", "guion.json")
    if mpv is None or not FF:
        print("Falta libmpv o ffmpeg de la PC (escritorio/bin).")
        return 2
    if not os.path.exists(ruta):
        print("Falta el guion: corre antes «flutter test test/transicion_dj_test.dart».")
        return 2
    guion = json.load(open(ruta, encoding="utf-8"))
    with tempfile.TemporaryDirectory(prefix="caudal_dj_") as carpeta:
        volumen_cubico(carpeta)
        zipper(guion, carpeta)
        for esc in guion["escenarios"]:
            escenario(esc, carpeta)
        destino = os.path.join(APP, "build", "transicion_dj")
        for f in os.listdir(carpeta):
            if f.startswith("mezcla_"):
                os.replace(os.path.join(carpeta, f), os.path.join(destino, f))
    print("\n" + ("TODO BIEN" if not FALLOS else f"{len(FALLOS)} cosa(s) no cumplen"))
    return 1 if FALLOS else 0


if __name__ == "__main__":
    sys.exit(main())
