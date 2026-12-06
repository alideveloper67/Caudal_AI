# -*- coding: utf-8 -*-
"""Acapella e instrumental en los Platos de la PC.

- El camino rápido (filtros en la cadena del plato) pasa por el libmpv de verdad: con VOZ y MÚSICA encendidas la
  canción sale igual; «sin voz» quita lo del centro ≥ 40 dB y deja los graves y lo de los lados; «solo voz» deja
  el centro en la banda de la voz.
- Con la canción separada (WAV de 4 canales) cada botón deja pasar justo su parte (≥ 80 dB de separación: es exacto).
- El separador de calidad: el troceado (STFT/ISTFT con los recortes del modelo) reconstruye la señal exacta
  (con una «red» que devuelve lo mismo que recibe) y el WAV de 4 canales suma la canción original.
- Si el modelo está bajado (o CAUDAL_MODELO_VOCES apunta a él), separa de verdad una mezcla sintética: la voz
  (un canto con vibrato y formantes) sale por la pista de voz y la batería por la de música. Se mide el tiempo.
"""

import faulthandler

faulthandler.disable()        # ver test_platos_audio.py: libmpv y el faulthandler de pytest no se llevan
import os
import subprocess
import sys
import time
import wave

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import mpv_carga  # noqa: E402
from descargador import platos_dsp as D  # noqa: E402
from descargador import platos_separar as S  # noqa: E402
from descargador.reproduccion import _ffmpeg_exe  # noqa: E402

mpv = mpv_carga.modulo()
FF = _ffmpeg_exe()
SR = 44100
con_mpv = pytest.mark.skipif(mpv is None or not FF, reason="sin libmpv o sin ffmpeg")


def escribir(ruta, x):
    x = np.clip(np.asarray(x, np.float64), -1, 1)
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(x.shape[1])
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())


def offline(ruta, af, tmp):
    salida = os.path.join(str(tmp), f"o_{time.monotonic_ns()}.wav")
    m = mpv.MPV(ao="pcm", ao_pcm_file=salida, vo="null", video="no", msg_level="all=no", af=af)
    try:
        m.loadfile(str(ruta))
        time.sleep(0.2)
        fin = time.time() + 60
        while time.time() < fin and not m.idle_active:
            time.sleep(0.03)
    finally:
        m.terminate()
    r = subprocess.run([FF, "-loglevel", "error", "-i", salida, "-ac", "2", "-f", "f32le", "-"], capture_output=True)
    return np.frombuffer(r.stdout, np.float32).reshape(-1, 2)


def nivel(y, f):
    y = y[SR * 2:SR * 2 + 32768, 0]
    E = np.abs(np.fft.rfft(y * np.hanning(len(y)))) / (len(y) / 4)
    fr = np.fft.rfftfreq(len(y), 1 / SR)
    i = int(np.argmin(abs(fr - f)))
    return 20 * np.log10(np.sqrt((E[i - 4:i + 5] ** 2).sum()) + 1e-12)


@pytest.fixture(scope="module")
def mezclas(tmp_path_factory):
    """«Voz» de 1 kHz en el centro, bajo de 60 Hz en el centro y un instrumento de 3 kHz solo a la izquierda."""
    tmp = tmp_path_factory.mktemp("voces")
    t = np.arange(SR * 6) / SR
    voz = 0.25 * np.sin(2 * np.pi * 1000 * t)
    bajo = 0.25 * np.sin(2 * np.pi * 60 * t)
    lado = 0.25 * np.sin(2 * np.pi * 3000 * t)
    escribir(tmp / "dos.wav", np.stack([voz + bajo + lado, voz + bajo], 1))
    escribir(tmp / "cuatro.wav", np.stack([voz, voz, bajo + lado, bajo], 1))
    return tmp


def test_ganancias_de_voz_y_musica():
    st = D.EstadoPlato()
    assert D.ganancias_voz(st) == {"vo": 1.0, "in": 0.0, "vz": 0.0}
    st.voz = False
    assert D.ganancias_voz(st) == {"vo": 0.0, "in": 1.0, "vz": 0.0}
    st.voz, st.musica = True, False
    assert D.ganancias_voz(st) == {"vo": 0.0, "in": 0.0, "vz": 1.0}
    st.stems = True
    assert D.ganancias_voz(st) == {"vz": 1.0, "in": 0.0}
    # cambiar de canción separada a sin separar cambia la cadena: hay que ponerla entera
    a = D.EstadoPlato()
    b = a.copia()
    b.stems = True
    assert D.ordenes(a, b) is None
    # apagar la voz va por órdenes suavizadas (sin chasquido)
    c = a.copia()
    c.voz = False
    ords = {f: arg for _e, _c, arg, f in D.ordenes(a, c)}
    assert set(ords) == {"volume@vo", "volume@in"} and "max(" in ords["volume@vo"]


@con_mpv
def test_camino_rapido_con_mpv(mezclas):
    medidas = {}
    for voz, musica in ((True, True), (False, True), (True, False)):
        st = D.EstadoPlato()
        st.voz, st.musica = voz, musica
        y = offline(mezclas / "dos.wav", D.cadena_af(st), mezclas)
        medidas[(voz, musica)] = {f: nivel(y, f) for f in (60, 1000, 3000)}
    print("rápido:", {k: {f: round(v, 1) for f, v in m.items()} for k, m in medidas.items()})
    todo, sin_voz, solo_voz = medidas[(True, True)], medidas[(False, True)], medidas[(True, False)]
    seco = offline(mezclas / "dos.wav", "", mezclas)
    for f in (60, 1000, 3000):
        assert abs(todo[f] - nivel(seco, f)) < 0.5          # con las dos encendidas, la canción tal cual
    assert sin_voz[1000] - todo[1000] < -40                  # la voz del centro, fuera
    assert abs(sin_voz[60] - todo[60]) < 1.5                 # los graves se quedan
    assert sin_voz[3000] - todo[3000] > -6                   # lo de los lados se queda (a −3 dB en mono)
    assert abs(solo_voz[1000] - todo[1000]) < 1.0            # la voz entera
    assert solo_voz[60] - todo[60] < -15                     # sin los graves


@con_mpv
def test_cancion_separada_con_mpv(mezclas):
    medidas = {}
    for voz, musica in ((True, True), (False, True), (True, False)):
        st = D.EstadoPlato()
        st.stems, st.voz, st.musica = True, voz, musica
        y = offline(mezclas / "cuatro.wav", D.cadena_af(st), mezclas)
        medidas[(voz, musica)] = {f: nivel(y, f) for f in (60, 1000, 3000)}
    print("separada:", {k: {f: round(v, 1) for f, v in m.items()} for k, m in medidas.items()})
    todo = medidas[(True, True)]
    assert medidas[(False, True)][1000] - todo[1000] < -80
    assert medidas[(True, False)][60] - todo[60] < -80 and medidas[(True, False)][3000] - todo[3000] < -80
    assert abs(medidas[(False, True)][60] - todo[60]) < 0.2 and abs(medidas[(True, False)][1000] - todo[1000]) < 0.2


class RedEspejo:
    """Una «red» que devuelve lo que recibe: así se prueba el troceado sin el modelo."""

    class _E:
        name = "input"

    def get_inputs(self):
        return [self._E()]

    def run(self, _salidas, entradas):
        return [entradas["input"]]


def test_troceado_reconstruye_exacto(monkeypatch, tmp_path):
    monkeypatch.setattr(S, "_abrir_sesion", lambda hilos=None: RedEspejo())
    rng = np.random.default_rng(3)
    n = int(SR * 13.3)                                     # no múltiplo del trozo: prueba el relleno
    x = rng.standard_normal((2, n)) * 0.1
    # entra y sale suave (como una canción): un arranque en seco tiene agudos por encima de lo que ve la red
    suave = np.minimum(1.0, np.minimum(np.arange(n), np.arange(n)[::-1]) / (0.1 * SR))
    x = x * (0.5 - 0.5 * np.cos(np.pi * suave))
    # la red de verdad solo ve hasta dim_f (≈ 17,6 kHz): se compara la señal sin lo que queda por encima
    X = np.fft.rfft(x, axis=1)
    X[:, np.fft.rfftfreq(n, 1 / SR) > 17000] = 0
    x = np.fft.irfft(X, n, axis=1).astype(np.float32)
    voz, musica = S.separar_array(x)
    assert voz.shape == x.shape
    err = np.abs(voz / S.MODELO["compensar"] - x).max()
    assert err < 2e-3, err
    assert np.abs(voz + musica - x).max() < 1e-5          # voz + música = la canción
    S.escribir_stems(str(tmp_path / "s.wav"), voz, musica)
    with wave.open(str(tmp_path / "s.wav")) as w:
        assert w.getnchannels() == 4 and w.getframerate() == SR and w.getnframes() == n


def _modelo():
    r = os.environ.get("CAUDAL_MODELO_VOCES")
    if r and os.path.exists(r):
        return r
    try:
        return S.ruta_modelo() if S.modelo_listo() else None
    except Exception:  # noqa: BLE001
        return None


def _canto(n, f0=220.0):
    """Una vocal cantada: pulsos glotales con vibrato filtrados por formantes de «a»."""
    t = np.arange(n) / SR
    f = f0 * (1 + 0.012 * np.sin(2 * np.pi * 5.5 * t))
    fase = np.cumsum(f) / SR
    pulso = (np.mod(fase, 1.0) < 0.08).astype(np.float64) - 0.08
    X = np.fft.rfft(pulso)
    fr = np.fft.rfftfreq(n, 1 / SR)
    forma = sum(a / (1 + ((fr - fc) / bw) ** 2) for fc, bw, a in ((730, 90, 1.0), (1090, 110, 0.6),
                                                                 (2440, 160, 0.3)))
    y = np.fft.irfft(X * forma, n)
    frases = (np.sin(2 * np.pi * t / 4.0) > -0.3).astype(np.float64)     # canta y respira
    return y / np.abs(y).max() * frases


@pytest.mark.skipif(_modelo() is None, reason="el modelo de voces no está bajado (CAUDAL_MODELO_VOCES)")
def test_separador_de_verdad(monkeypatch):
    monkeypatch.setattr(S, "ruta_modelo", _modelo)
    monkeypatch.setattr(S, "_sesion", None)
    n = SR * 24
    voz = 0.3 * _canto(n)
    t = np.arange(n) / SR
    bateria = np.zeros(n)
    for k in range(int(24 / 0.5)):                       # bombo cada 0,5 s y charles a contratiempo
        i = int(k * 0.5 * SR)
        m = min(n - i, int(0.25 * SR))
        bateria[i:i + m] += 0.6 * np.sin(2 * np.pi * (50 + 80 * np.exp(-t[:m] / 0.03)) * t[:m]) * np.exp(-t[:m] / 0.12)
        j = i + int(0.25 * SR)
        if j + 2000 < n:
            bateria[j:j + 2000] += 0.15 * np.random.default_rng(k).standard_normal(2000) * np.exp(-np.arange(2000) / 300)
    mezcla = np.stack([voz + bateria, voz + bateria]).astype(np.float32)
    t0 = time.monotonic()
    v, m = S.separar_array(mezcla)
    tardo = time.monotonic() - t0

    def corr(a, b):
        return float(np.corrcoef(a, b)[0, 1])
    c_vv, c_vb = corr(v[0], voz), corr(v[0], bateria)
    c_mb, c_mv = corr(m[0], bateria), corr(m[0], voz)
    print(f"separó 24 s en {tardo:.1f} s ({tardo / 24:.2f} s por s) · voz~voz {c_vv:.2f}, voz~batería {c_vb:.2f}, "
          f"música~batería {c_mb:.2f}, música~voz {c_mv:.2f}")
    assert c_vv > 0.6 and abs(c_vb) < 0.3
    assert c_mb > 0.8 and abs(c_mv) < 0.4
