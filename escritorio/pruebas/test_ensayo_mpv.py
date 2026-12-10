# -*- coding: utf-8 -*-
"""Modo ensayo con el libmpv de verdad (sin altavoces: ao=pcm escribe lo que sonaría a un WAV).

Comprueba que las cadenas de `ensayo_audio` son válidas para este mpv, que el FLAC de 8 canales de `separacion`
se mezcla por partes, que `af-command` cambia una parte al momento y que el tono sube sin cambiar la duración."""

import faulthandler

# libmpv lanza por dentro excepciones que él mismo gestiona (0xe24c4a02). El faulthandler de pytest
# vuelca TODOS los hilos a mitad de ellas y eso a veces tumba el proceso (la salida queda cortada,
# sin resumen). Se apaga, como en test_platos_audio.py y test_calidad_y_nivel.py.
faulthandler.disable()
import os  # noqa: E402
import subprocess
import sys
import time

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import ensayo_audio as EA  # noqa: E402
from descargador import mpv_carga, separacion  # noqa: E402

mpv = mpv_carga.modulo()
pytestmark = pytest.mark.skipif(mpv is None or not separacion._ffmpeg(), reason="sin libmpv o sin ffmpeg")
SR = 44100
FRECS = {"voz": 300.0, "bateria": 600.0, "bajo": 1200.0, "resto": 2400.0}


def _nivel(y, f):
    """Amplitud (relativa) del tono `f` en un trozo mono."""
    S = np.abs(np.fft.rfft(y * np.hanning(len(y)))) / (len(y) / 4)
    fr = np.fft.rfftfreq(len(y), 1 / SR)
    i = int(np.argmin(abs(fr - f)))
    return float(np.sqrt((S[i - 4:i + 5] ** 2).sum()))      # energía de los bins vecinos: no depende del bin exacto


def _escribir(ruta, datos, layout):
    exe = separacion._ffmpeg()
    r = subprocess.run([exe, "-y", "-loglevel", "error", "-f", "f32le", "-ar", str(SR), "-ch_layout", layout,
                        "-i", "-", "-c:a", "flac", "-sample_fmt", "s16", str(ruta)],
                       input=np.ascontiguousarray(datos, np.float32).tobytes(), capture_output=True)
    assert r.returncode == 0, r.stderr


def _tocar(ruta, af, ordenes=(), tmp=None):
    """Reproduce `ruta` con `af` (lo más rápido posible) y devuelve lo que salió, en mono."""
    salida = os.path.join(str(tmp), f"salida_{time.monotonic_ns()}.wav")
    m = mpv.MPV(ao="pcm", ao_pcm_file=salida, vo="null", video="no", msg_level="all=no", af=af)
    try:
        m.loadfile(str(ruta))
        m.wait_until_playing(timeout=10)
        for o in ordenes:
            m.command("af-command", EA.ETIQUETA, *o)
        fin = time.time() + 60
        while m.time_pos is not None and time.time() < fin:
            time.sleep(0.02)
    finally:
        m.terminate()
    r = subprocess.run([separacion._ffmpeg(), "-loglevel", "error", "-i", salida, "-ac", "1", "-f", "f32le", "-"],
                       capture_output=True)
    return np.frombuffer(r.stdout, np.float32)


@pytest.fixture(scope="module")
def ocho(tmp_path_factory):
    """FLAC de 8 canales como los de `separacion`: cada parte es un tono distinto."""
    tmp = tmp_path_factory.mktemp("ensayo_mpv")
    n = SR * 240                   # largo: ao=pcm va mucho más rápido que el tiempo real
    t = np.arange(n) / SR
    datos = np.zeros((n, 8), np.float32)
    for i, p in enumerate(separacion.PARTES):
        datos[:, 2 * i] = datos[:, 2 * i + 1] = 0.2 * np.sin(2 * np.pi * FRECS[p] * t)
    ruta = tmp / "partes.flac"
    _escribir(ruta, datos, "7.1")
    return ruta, tmp


def test_partes_suenan_todas(ocho):
    ruta, tmp = ocho
    y = _tocar(ruta, EA.filtro_separado({}, 0), tmp=tmp)
    assert len(y) / SR == pytest.approx(240, abs=0.5)
    trozo = y[SR * 100:SR * 100 + 16384]
    niveles = {p: _nivel(trozo, f) for p, f in FRECS.items()}
    ref = niveles["voz"]
    assert ref > 0.1
    for p, v in niveles.items():
        assert v == pytest.approx(ref, rel=0.1), p                     # las cuatro partes, al mismo nivel


def test_partes_con_una_callada_desde_el_principio(ocho):
    ruta, tmp = ocho
    y = _tocar(ruta, EA.filtro_separado({"bateria": 0.0}, 0), tmp=tmp)
    trozo = y[SR * 10:SR * 10 + 16384]
    assert _nivel(trozo, FRECS["voz"]) > 0.1
    assert _nivel(trozo, FRECS["bateria"]) < 0.01 * _nivel(trozo, FRECS["voz"])


def test_af_command_calla_una_parte_al_momento(ocho):
    ruta, tmp = ocho
    y = _tocar(ruta, EA.filtro_separado({}, 0), [("volume", "0.0000", "volume@voz")], tmp=tmp)
    final = y[-SR * 20:-SR * 20 + 16384]
    assert _nivel(final, FRECS["resto"]) > 0.1                      # lo demás sigue
    assert _nivel(final, FRECS["voz"]) < 0.01 * _nivel(final, FRECS["resto"])     # y ya no hay voz
    assert len(y) / SR == pytest.approx(240, abs=0.5)               # sin cortes ni saltos


def test_tono_sin_cambiar_la_duracion(ocho):
    ruta, tmp = ocho
    y = _tocar(ruta, EA.filtro_separado({"bateria": 0, "bajo": 0, "resto": 0}, 12), tmp=tmp)
    assert len(y) / SR == pytest.approx(240, abs=0.5)
    trozo = y[SR * 60:SR * 60 + 16384]
    assert _nivel(trozo, 600.0) > 0.1 and _nivel(trozo, 300.0) < 0.05 * _nivel(trozo, 600.0)   # una octava arriba


def test_al_momento_quita_el_centro_y_el_bajo(tmp_path):
    n = SR * 240
    t = np.arange(n) / SR
    centro = 0.2 * np.sin(2 * np.pi * 440 * t)
    grave = 0.2 * np.sin(2 * np.pi * 60 * t)
    lado = 0.2 * np.sin(2 * np.pi * 1500 * t)
    datos = np.stack([centro + grave + lado, centro + grave - lado], 1)   # «lado»: en contrafase (estéreo abierto)
    ruta = tmp_path / "estereo.flac"
    _escribir(ruta, datos, "stereo")
    normal = _tocar(ruta, EA.filtro_al_momento({}, 0), tmp=tmp_path)[SR * 50:SR * 50 + 16384]
    ref = _nivel(normal, 440)
    assert ref > 0.1 and _nivel(normal, 60) == pytest.approx(ref, rel=0.1)       # con todo al 100 %, plano
    sin_voz = _tocar(ruta, EA.filtro_al_momento({"voz": 0}, 0), tmp=tmp_path)[SR * 50:SR * 50 + 16384]
    assert _nivel(sin_voz, 440) < 0.08 * ref and _nivel(sin_voz, 60) > 0.8 * ref
    sin_bajo = _tocar(ruta, EA.filtro_al_momento({"bajo": 0}, 0), tmp=tmp_path)[SR * 50:SR * 50 + 16384]
    assert _nivel(sin_bajo, 60) < 0.08 * ref and _nivel(sin_bajo, 440) > 0.8 * ref


def test_bucle_ab_de_mpv(ocho):
    """El bucle de mpv (lo que usa el ensayo) vuelve de B a A sin pasarse."""
    ruta, _tmp = ocho
    m = mpv.MPV(ao="null", vo="null", video="no", msg_level="all=no")
    vistos = []
    try:
        m.loadfile(str(ruta), start="9.5")
        m.wait_until_playing(timeout=10)
        m["ab-loop-a"] = 10.0
        m["ab-loop-b"] = 11.0
        fin = time.time() + 5
        while time.time() < fin:
            p = m.time_pos
            if p is not None:
                vistos.append(p)
            time.sleep(0.01)
    finally:
        m.terminate()
    # (con ao=null la posición que se lee va ~0,4 s atrasada: se mira el largo de la vuelta, no los puntos)
    saltos = [(a, b) for a, b in zip(vistos, vistos[1:]) if b < a - 0.5]
    # (con la PC cargada la lectura llega a destiempo: se exige que cada salto salga de cerca de B y caiga cerca de A)
    assert len(saltos) >= 2
    assert all(a > 10.3 and b < 10.5 for a, b in saltos[1:]), saltos
    assert max(vistos) < 11.2
