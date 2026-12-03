# -*- coding: utf-8 -*-
"""Platos con audio de verdad: la cadena de cada plato pasa por el libmpv real y se mide lo que sale.

- Ecualizador: cada corte baja su banda ≥ 24 dB y deja las otras igual.
- Filtro de una perilla: barre de verdad (paso bajo a la izquierda, paso alto a la derecha, plano en el centro).
- Eco a ritmo: cada repetición cae en su división de pulso (±10 ms) también con el plato acelerado.
- Compuerta: abre sobre la rejilla.
- Limitador: con todo al máximo, el plato no pasa de su techo (y los dos techos suman 0,95: la suma no satura).
- Sin chasquidos al cortar/abrir una banda en vivo (af-command con rampa).
- SYNC: dos platos en vivo durante 2 minutos (salida real a volumen 0) no se separan más de 10 ms.
- Latencia de los mandos con la salida real.
"""

import faulthandler

# libmpv lanza por dentro excepciones que él mismo gestiona (0xe24c4a02). El faulthandler de pytest
# vuelca TODOS los hilos a mitad de ellas y eso tumba el proceso de vez en cuando. La app solo
# escribe el hilo que falla (aviso_errores.py, all_threads=False), que no se cae: comprobado
# el 02/12 con el estirador del DJ (16 de 16). Aquí se apaga, como en test_calidad_y_nivel.py.
faulthandler.disable()
import os
import subprocess
import sys
import threading
import time
import wave

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from descargador import mpv_carga  # noqa: E402
from descargador import platos_dsp as D  # noqa: E402
from descargador.reproduccion import _ffmpeg_exe  # noqa: E402

mpv = mpv_carga.modulo()
FF = _ffmpeg_exe()
pytestmark = pytest.mark.skipif(mpv is None or not FF, reason="sin libmpv o sin ffmpeg")
SR = 44100


def escribir(ruta, x):
    x = np.clip(np.asarray(x, np.float64), -1, 1)
    if x.ndim == 1:
        x = np.stack([x, x], 1)
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())


def offline(ruta, af, tmp, **kw):
    """Reproduce con mpv (ao=pcm, sin altavoces, lo más rápido posible) y devuelve lo que sale en mono."""
    salida = os.path.join(str(tmp), f"o_{time.monotonic_ns()}.wav")
    m = mpv.MPV(ao="pcm", ao_pcm_file=salida, vo="null", video="no", msg_level="all=no", af=af, **kw)
    try:
        m.loadfile(str(ruta))
        time.sleep(0.2)
        fin = time.time() + 90
        while time.time() < fin and not m.idle_active:
            time.sleep(0.03)
    finally:
        m.terminate()
    # el canal izquierdo (bajar a mono con ffmpeg sumaría los dos canales ×0,707 y falsearía los picos)
    r = subprocess.run([FF, "-loglevel", "error", "-i", salida, "-ac", "2", "-f", "f32le", "-"], capture_output=True)
    return np.frombuffer(r.stdout, np.float32).reshape(-1, 2)[:, 0].copy()


def nivel(y, f):
    S = np.abs(np.fft.rfft(y * np.hanning(len(y)))) / (len(y) / 4)
    fr = np.fft.rfftfreq(len(y), 1 / SR)
    i = int(np.argmin(abs(fr - f)))
    return float(np.sqrt((S[i - 4:i + 5] ** 2).sum()))


def golpes(y, umbral, separacion=0.06):
    p = np.where(np.abs(y) > umbral)[0]
    if not len(p):
        return []
    g = [p[0]] + [b for a, b in zip(p, p[1:]) if b - a > separacion * SR]
    return [i / SR for i in g]


@pytest.fixture(scope="module")
def tonos(tmp_path_factory):
    tmp = tmp_path_factory.mktemp("platos_tonos")
    t = np.arange(SR * 12) / SR
    x = 0.2 * (np.sin(2 * np.pi * 60 * t) + np.sin(2 * np.pi * 1000 * t) + np.sin(2 * np.pi * 8000 * t))
    ruta = tmp / "tres.wav"
    escribir(ruta, x)
    return ruta, tmp


def _trozo(y):
    return y[SR * 4:SR * 4 + 32768]


def test_corte_de_cada_banda_al_menos_24_db(tonos):
    ruta, tmp = tonos
    ref = {f: nivel(_trozo(offline(ruta, D.cadena_af(D.EstadoPlato()), tmp)), f) for f in (60, 1000, 8000)}
    for banda, f, otras in (("bajo", 60, (1000, 8000)), ("medio", 1000, (60, 8000)), ("agudo", 8000, (60, 1000))):
        st = D.EstadoPlato()
        st.corte[banda] = True
        y = _trozo(offline(ruta, D.cadena_af(st), tmp))
        caida = D.db(nivel(y, f) / ref[f])
        print(f"corte {banda}: {caida:.1f} dB")
        assert caida <= -24.0, banda
        for g in otras:
            assert abs(D.db(nivel(y, g) / ref[g])) < 1.0, (banda, g)


def test_eq_plano_al_centro_y_6_db_arriba(tonos):
    ruta, tmp = tonos
    seco = _trozo(offline(ruta, "", tmp))
    plano = _trozo(offline(ruta, D.cadena_af(D.EstadoPlato()), tmp))
    for f in (60, 1000, 8000):
        assert abs(D.db(nivel(plano, f) / nivel(seco, f))) < 0.5
    st = D.EstadoPlato()
    st.eq["medio"] = 1.0
    y = _trozo(offline(ruta, D.cadena_af(st), tmp))
    assert D.db(nivel(y, 1000) / nivel(plano, 1000)) == pytest.approx(6.0, abs=0.6)


def test_filtro_barre_de_un_lado_al_otro(tonos):
    ruta, tmp = tonos
    medidas = {}
    for v in (-0.9, -0.5, 0.0, 0.5, 0.9):
        st = D.EstadoPlato()
        st.filtro = v
        y = _trozo(offline(ruta, D.cadena_af(st), tmp))
        medidas[v] = {f: nivel(y, f) for f in (60, 1000, 8000)}
    c = medidas[0.0]
    print({v: {f: round(D.db(m[f] / c[f]), 1) for f in m} for v, m in medidas.items()})
    assert D.db(medidas[-0.9][8000] / c[8000]) < -40 and D.db(medidas[-0.9][1000] / c[1000]) < -24
    assert abs(D.db(medidas[-0.9][60] / c[60])) < 3
    assert D.db(medidas[-0.5][8000] / c[8000]) < -12 and abs(D.db(medidas[-0.5][60] / c[60])) < 1
    assert D.db(medidas[0.9][60] / c[60]) < -40 and D.db(medidas[0.9][1000] / c[1000]) < -12
    assert abs(D.db(medidas[0.9][8000] / c[8000])) < 3
    assert D.db(medidas[0.5][60] / c[60]) < -12


@pytest.fixture(scope="module")
def clics(tmp_path_factory):
    """Un clic cada 2 s (para oír las repeticiones del eco sin que se tapen)."""
    tmp = tmp_path_factory.mktemp("platos_clics")
    x = np.zeros(SR * 12)
    for k in range(5):
        i = int((0.5 + 2 * k) * SR)
        x[i:i + 30] = 0.8
    ruta = tmp / "clics.wav"
    escribir(ruta, x)
    return ruta, tmp


@pytest.mark.parametrize("division", D.DIVISIONES_ECO)
@pytest.mark.parametrize("tasa", (1.0, 1.06))
def test_eco_cae_en_el_pulso(clics, division, tasa):
    ruta, tmp = clics
    st = D.EstadoPlato()
    st.periodo = 0.5                 # 120 pulsos por minuto
    st.eco = True
    st.division_eco = division
    y = offline(ruta, D.cadena_af(st), tmp, speed=tasa, audio_pitch_correction="no")
    t0 = 4.5 / tasa                  # el tercer clic, en lo que se oye
    trozo = y[int((t0 - 0.05) * SR):int((t0 + 1.9 / tasa) * SR)]
    g = golpes(trozo, 0.02, 0.05)
    esperado = [k * 0.5 * division / tasa for k in range(len(g))]
    errores = [abs((a - g[0]) - b) * 1000 for a, b in zip(g, esperado)]
    print(f"eco {division} a {tasa}: errores ms {[round(e, 2) for e in errores[:6]]}")
    assert len(g) >= min(4, int(1.8 / (0.5 * division)))
    assert max(errores[:6]) < 10.0


def test_compuerta_abre_sobre_la_rejilla(tmp_path):
    t = np.arange(SR * 10) / SR
    x = 0.3 * np.sin(2 * np.pi * 441 * t)          # 100 muestras por ciclo: la envolvente sale lisa
    ruta = tmp_path / "seno.wav"
    escribir(ruta, x)
    st = D.EstadoPlato()
    st.periodo = 0.5
    st.ancla = 0.1                   # el primer pulso de la «canción»
    st.compuerta = True
    st.division_compuerta = 0.25     # abre 62,5 ms de cada 125 ms
    st.mezcla_fx = 1.0               # cierra del todo
    y = offline(ruta, D.cadena_af(st), tmp_path)
    env = np.sqrt(np.convolve(y.astype(np.float64) ** 2, np.ones(100) / 100, "same"))
    abierto = env > 0.5 * env[SR * 2:SR * 8].max()
    subidas = np.where(~abierto[:-1] & abierto[1:])[0] / SR
    subidas = subidas[(subidas > 2) & (subidas < 8)]
    periodo = 0.125
    fase = [((s - 0.1) % periodo) for s in subidas]
    fase = [f if f < periodo / 2 else f - periodo for f in fase]
    print("apertura respecto al pulso (ms):", [round(f * 1000, 2) for f in fase[:8]])
    assert len(subidas) > 30
    assert max(abs(f) for f in fase) < 0.006          # el borde (con su rampa de ~3 ms) cae en la rejilla


def test_limitador_respeta_el_techo(tmp_path):
    t = np.arange(SR * 8) / SR
    x = 0.95 * np.sign(np.sin(2 * np.pi * 70 * t)) * 0.5 + 0.45 * np.sin(2 * np.pi * 900 * t)
    ruta = tmp_path / "fuerte.wav"
    escribir(ruta, x)
    st = D.EstadoPlato()
    for b in st.eq:
        st.eq[b] = 1.0               # +6 dB en todo
    st.ganancia = 1.0
    st.techo = D.techos(1.0, 1.0)[0]
    y = offline(ruta, D.cadena_af(st), tmp_path)
    pico = float(np.max(np.abs(y[SR:])))
    print("pico con +6 dB y techo", st.techo, "->", pico)
    assert pico <= st.techo * 1.02


# ------------------------------------------------------------ en vivo

def test_corte_en_vivo_sin_chasquido(tonos):
    """El corte de graves por af-command mientras suena: llega en una rampa, sin escalón."""
    from captura_mpv import Captura
    ruta, tmp = tonos
    t = np.arange(SR * 30) / SR
    largo = tmp / "grave.wav"
    escribir(largo, 0.5 * np.sin(2 * np.pi * 60 * t))
    st = D.EstadoPlato()
    cap = Captura(["x"])
    m = mpv.MPV(**cap.opciones("x"), msg_level="all=no", af=D.cadena_af(st))
    try:
        m.loadfile(str(largo))
        cap.empezar()
        time.sleep(2.5)
        nuevo = st.copia()
        nuevo.corte["bajo"] = True
        for etq, cmd, arg, filtro in D.ordenes(st, nuevo):
            m.command("af-command", etq, cmd, arg, filtro)
        time.sleep(3.0)
        y = cap.parar()["x"][:, 0]
    finally:
        threading.Thread(target=m.terminate, daemon=True).start()
    env = np.sqrt(np.convolve(y.astype(np.float64) ** 2, np.ones(441) / 441, "same"))
    assert env[SR:SR * 2].mean() > 0.2 and env[-SR // 2:].mean() < 0.02      # cortó de verdad
    i = SR * 2 + int(np.argmax(env[SR * 2:] < 0.5 * env[SR:SR * 2].mean()))
    d2 = np.abs(np.diff(y[i - SR // 4:i + SR // 4], 2))
    # el escalón más grande de la rampa, como fracción del nivel (un corte seco sería 1,0: un chasquido)
    escalon = float(d2.max()) / 0.5
    print(f"escalón máximo de la rampa: {escalon * 100:.2f} % del nivel")
    assert escalon < 0.015


_SALIDA = []


def _exigir_salida():
    """Las pruebas en vivo necesitan una tarjeta de sonido de verdad (suena a volumen 0)."""
    if not _SALIDA:
        ok = False
        if os.name == "nt":
            try:
                m = mpv.MPV(ao="wasapi", vo="null", video="no", msg_level="all=no", volume=0)
                time.sleep(0.3)               # terminar un mpv recién nacido a veces revienta su hilo
                ok = bool(m.audio_device_list)
                m.terminate()
            except Exception:  # noqa: BLE001
                ok = False
        _SALIDA.append(ok)
    if not _SALIDA[0]:
        pytest.skip("sin salida de sonido")


def test_sync_dos_minutos_sin_separarse(tmp_path):
    _exigir_salida()
    import sintesis_dj as S
    from PySide6.QtWidgets import QApplication
    from descargador import platos_motor as PM
    app = QApplication.instance() or QApplication([])

    def pista(nombre, bpm, desfase, seg=170):
        x, pul = S.ritmo(bpm, seg, sr=SR, desfase=desfase)
        escribir(tmp_path / nombre, x * 0.5)
        return {"bpm": bpm, "rejilla": [[desfase, 60.0 / bpm, len(pul)]], "duracion": seg, "uno": desfase}

    def esperar(s):
        fin = time.monotonic() + s
        while time.monotonic() < fin:
            app.processEvents()
            time.sleep(0.005)
    anA, anB = pista("a.wav", 124.0, 0.21), pista("b.wav", 120.0, 0.37)
    mesa = PM.Mesa(None, opciones_mpv={"volume": 0})          # salida real (su reloj), sin que se oiga
    A, B = mesa.platos["A"], mesa.platos["B"]
    try:
        A.cargar({"titulo": "A", "clave": "a"}, str(tmp_path / "a.wav"), anA, 170)
        B.cargar({"titulo": "B", "clave": "b"}, str(tmp_path / "b.wav"), anB, 170)
        esperar(1.0)
        A.reproducir(True)
        esperar(2.0)
        assert mesa.activar_sync(B, True)
        assert B.tasa == pytest.approx(124 / 120)
        B.reproducir(True)
        t0 = time.monotonic()
        esperar(128)
    finally:
        mesa.cerrar()
    lect = {"A": list(A.lecturas), "B": list(B.lecturas)}

    def pos(n, t):
        L = np.array([x for x in lect[n] if t - 2.5 <= x[0] <= t + 2.5])
        a, b = np.polyfit(L[:, 0], L[:, 1], 1)
        return a * t + b
    errores = [1000 * D.error_fase_segundos(A.rejilla, pos("A", t), B.rejilla, pos("B", t), B.tasa_base)
               for t in np.arange(t0 + 3, t0 + 126, 4.0)]
    print("error de fase cada 4 s durante 2 min (ms):", [round(float(e), 2) for e in errores])
    print(f"atraso de arranque aprendido: {mesa.retardo * 1000:.1f} ms; correcciones del SYNC: {B.correcciones}")
    assert max(abs(e) for e in errores) < 10.0


def test_latencia_de_los_mandos(tonos, tmp_path):
    """De la orden a lo que suena (posición de mpv por regresión y momento en que el filtro cambia)."""
    _exigir_salida()
    ruta, _tmp = tonos
    meta = tmp_path / "lat.txt"
    af = (f"@pl:lavfi=[asetnsamples=n={D.CUADRO}:p=0,volume@g=volume=1:eval=frame:precision=float,"
          "astats=metadata=1:reset=1:length=0.003:measure_perchannel=none:measure_overall=RMS_level,"
          "ametadata=mode=print:key=lavfi.astats.Overall.RMS_level:file=lat.txt]")
    previo = os.getcwd()
    os.chdir(tmp_path)
    try:
        m = mpv.MPV(ao="wasapi", vo="null", video="no", msg_level="all=no", af=af, volume=0,
                    audio_buffer=0.01)
        lect = []
        m.observe_property("time-pos", lambda _n, v: lect.append((time.monotonic(), v)) if v is not None else None)
        m.loadfile(str(ruta))
        m.wait_until_playing(timeout=10)
        time.sleep(2.0)
        momentos = []
        for k in range(8):
            t0 = time.monotonic()
            m.command("af-command", "pl", "volume", "0" if k % 2 == 0 else "1", "volume@g")
            L = np.array([x for x in lect if t0 - 1.5 <= x[0] <= t0])
            a, b = np.polyfit(L[:, 0], L[:, 1], 1)
            momentos.append(a * t0 + b)
            time.sleep(0.45)
        m.terminate()
        texto = open(meta, encoding="utf-8", errors="replace").read().split("frame:")
    finally:
        os.chdir(previo)
    cambios, antes = [], None
    for bloque in texto:
        if "pts_time:" not in bloque:
            continue
        callado = "RMS_level=-inf" in bloque
        if antes is not None and callado != antes:
            cambios.append(float(bloque.split("pts_time:")[1].split()[0]))
        antes = callado
    lat = sorted((c - p) * 1000 for c, p in zip(cambios, momentos))
    print("latencias (ms):", [round(x, 1) for x in lat], "mediana", round(lat[len(lat) // 2], 1))
    assert len(lat) >= 6
    assert lat[len(lat) // 2] < 70.0
