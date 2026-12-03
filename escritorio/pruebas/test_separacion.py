# -*- coding: utf-8 -*-
"""Separación en partes (separacion.py): calidad medida en mezclas sintéticas, bloques, caché, cancelar y la
mezcla de mpv."""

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

from descargador import separacion as S  # noqa: E402
from senales_ensayo import mezcla_sintetica, sdr  # noqa: E402


@pytest.fixture(scope="module")
def mezcla():
    fuentes = mezcla_sintetica(12.0)
    return fuentes, sum(fuentes.values())


@pytest.fixture(scope="module")
def separadas(mezcla):
    fuentes, x = mezcla
    return S.separar_todo(x)


def fuga(salida, fuente):
    """Parte de la energía de `fuente` que quedó en `salida` (proyección)."""
    return float((salida * fuente).sum() / (fuente ** 2).sum())


# ---------------------------------------------------------------- DSP

def test_stft_reconstruye_exacto():
    x = np.random.default_rng(1).standard_normal((2, 30000)).astype(np.float32)
    for n, salto in ((1024, 256), (4096, 512), (8192, 2048)):
        y = S.istft(S.stft(x, n, salto), n, salto, x.shape[1])
        assert np.abs(y - x).max() < 1e-4


def test_mediana_igual_a_la_ingenua():
    m = np.random.default_rng(2).random((40, 30)).astype(np.float32)
    k = 5
    for eje in (0, 1):
        r = S.mediana(m, k, eje)
        p = np.pad(m, ((2, 2), (0, 0)) if eje == 0 else ((0, 0), (2, 2)), mode="reflect")
        for i in (0, 7, 39):
            for j in (0, 13, 29):
                ventana = p[i:i + k, j] if eje == 0 else p[i, j:j + k]
                assert r[i, j] == pytest.approx(np.median(ventana))


def test_hpss_tono_y_golpe():
    """Un tono sostenido es «sostenido» y un golpe es «golpe»."""
    t = np.arange(44100 * 3) / 44100
    tono = np.sin(2 * np.pi * 440 * t).astype(np.float32)
    golpes = np.zeros_like(tono)
    golpes[::22050] = 1.0
    X = S.stft((tono + golpes)[None], 1024, 256)[0]
    mh, mp = S.mascaras_hpss(np.abs(X), 17, 17)
    b440 = int(round(440 / (44100 / 1024)))
    assert mh[20:-20, b440].mean() > 0.9
    cuadro_golpe = 22050 // 256 + 2
    alto = slice(200, 400)                              # frecuencias donde solo hay golpe
    assert mp[cuadro_golpe, alto].mean() > 0.9


def test_centro():
    a = np.array([1 + 1j, 1 + 0j, 0j], np.complex64)
    assert S.centro(a, a)[:2] == pytest.approx([1.0, 1.0])
    assert S.centro(a, np.zeros_like(a))[0] == pytest.approx(0.0)
    assert S.centro(a, -a)[0] == pytest.approx(0.0)


# ---------------------------------------------------------------- calidad en mezcla sintética

def test_las_partes_suman_la_cancion(mezcla, separadas):
    _f, x = mezcla
    assert np.abs(sum(separadas.values()) - x).max() < 1e-4


def test_cada_parte_se_queda_con_lo_suyo(mezcla, separadas):
    """Umbrales medidos (SDR en dB y energía capturada): la voz, el bajo y la batería salen claras."""
    fuentes, _x = mezcla
    medidas = {p: sdr(fuentes[p], separadas[p]) for p in S.PARTES}
    assert medidas["voz"] > 8.0
    assert medidas["bajo"] > 8.0
    assert medidas["bateria"] > 4.0
    assert medidas["resto"] > 2.5
    assert fuga(separadas["voz"], fuentes["voz"]) > 0.7
    assert fuga(separadas["bajo"], fuentes["bajo"]) > 0.8
    assert fuga(separadas["bateria"], fuentes["bateria"]) > 0.6
    assert fuga(separadas["resto"], fuentes["resto"]) > 0.75


def test_fugas_pequenas(mezcla, separadas):
    fuentes, _x = mezcla
    assert abs(fuga(separadas["voz"], fuentes["bajo"])) < 0.05          # el bajo no entra en la voz
    assert abs(fuga(separadas["bajo"], fuentes["voz"])) < 0.05          # ni la voz en el bajo
    assert abs(fuga(separadas["voz"], fuentes["bateria"])) < 0.15
    assert abs(fuga(separadas["voz"], fuentes["resto"])) < 0.15         # el acorde abierto no es voz
    assert abs(fuga(separadas["bajo"], fuentes["resto"])) < 0.05


def test_bloques_sin_costuras():
    """Por bloques (60 s + bordes que se funden) la suma sigue siendo exacta y no hay saltos en las uniones."""
    x = np.random.default_rng(3).standard_normal((2, int(44100 * 130))).astype(np.float32) * 0.1
    salidas = []
    pb = S._PorBloques(lambda tr, c, p: {"voz": tr * 0.5, "bateria": tr * 0.25, "bajo": tr * 0.25,
                                         "resto": tr * 0.0}, salidas.append)
    for i in range(0, x.shape[1], 44100 * 7):               # llega a trozos de 7 s
        pb.meter(x[:, i:i + 44100 * 7])
    pb.terminar()
    voz = np.concatenate([s["voz"] for s in salidas], axis=1)
    assert voz.shape == x.shape
    assert np.abs(voz - x * 0.5).max() < 1e-5


def test_bloques_con_separacion_real():
    fuentes = mezcla_sintetica(70.0)                          # pasa por dos bloques
    x = sum(fuentes.values())
    out = S.separar_todo(x)
    assert np.abs(sum(out.values()) - x).max() < 1e-4
    assert sdr(fuentes["voz"], out["voz"]) > 8.0
    assert sdr(fuentes["bajo"], out["bajo"]) > 8.0


def test_cancelar_corta():
    ev = threading.Event()
    ev.set()
    with pytest.raises(S.Cancelado):
        S.separar_muestras(np.zeros((2, 44100 * 5), np.float32), cancelar=ev)


# ---------------------------------------------------------------- filtro de mpv

def test_filtro_mezcla():
    f = S.filtro_mezcla({"voz": 0, "bajo": 0.5})
    assert f.startswith("@ensayo:lavfi=[aformat=channel_layouts=7.1,asplit=4")
    assert "volume@voz=volume=0.0000" in f
    assert "volume@bajo=volume=0.5000" in f
    assert "volume@bateria=volume=1.0000" in f
    assert "pan=stereo|c0=c6|c1=c7,volume@resto" in f
    assert f.endswith("amix=inputs=4:normalize=0]")
    assert S.filtro_mezcla(extra=("rubberband@tono=pitch=1.059463",)).endswith(",rubberband@tono=pitch=1.059463]")


# ---------------------------------------------------------------- de punta a punta con ffmpeg

def _escribir_wav(ruta, x):
    datos = (np.clip(x.T, -1, 1) * 32767).astype("<i2").tobytes()
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(44100)
        w.writeframes(datos)


def _leer(ruta, canales):
    exe = S._ffmpeg()
    r = subprocess.run([exe, "-loglevel", "error", "-i", str(ruta), "-f", "f32le", "-"], capture_output=True)
    return np.frombuffer(r.stdout, np.float32).reshape(-1, canales).T


needs_ffmpeg = pytest.mark.skipif(not S._ffmpeg(), reason="sin ffmpeg")


@needs_ffmpeg
def test_separar_archivo_cache_y_exportar(tmp_path):
    fuentes = mezcla_sintetica(8.0)
    x = sum(fuentes.values()) * 0.8
    ruta = tmp_path / "cancion.wav"
    _escribir_wav(ruta, x)
    base = tmp_path / "cache"
    avisos = []
    sep = S.separar(str(ruta), progreso=lambda f, t: avisos.append(f), base=base, duracion=8.0)
    assert os.path.exists(sep.archivo)
    assert sep.duracion == pytest.approx(8.0, abs=0.05)
    assert avisos[-1] == 1.0 and all(0.0 <= a <= 1.0 for a in avisos)
    ocho = _leer(sep.archivo, 8)
    assert ocho.shape[1] == pytest.approx(x.shape[1], abs=2)
    original = _leer(ruta, 2)
    suma = ocho[0::2].sum(axis=0)
    assert np.abs(suma - original[0][:suma.shape[0]]).max() < 0.01        # siguen sumando la canción
    voz = ocho[0:2]
    n = min(voz.shape[1], fuentes["voz"].shape[1])
    assert sdr(fuentes["voz"][:, :n] * 0.8, voz[:, :n]) > 7.0

    # caché: la segunda vez no se calcula
    t0 = time.monotonic()
    otra = S.separar(str(ruta), base=base)
    assert time.monotonic() - t0 < 1.0
    assert otra.archivo == sep.archivo
    assert S.buscar_en_cache(str(ruta), base=base) is not None
    assert S.buscar_en_cache(str(tmp_path / "otra.wav"), base=base) is None

    rutas = sep.exportar(["voz", "instrumental"])
    v = _leer(rutas["voz"], 2)
    ins = _leer(rutas["instrumental"], 2)
    assert np.abs(v + ins - _leer(ruta, 2)[:, :v.shape[1]]).max() < 0.01        # voz + instrumental = canción
    assert set(sep.rutas) == {"voz", "instrumental"}


@needs_ffmpeg
def test_separar_cancelado_no_deja_nada(tmp_path):
    ruta = tmp_path / "c.wav"
    _escribir_wav(ruta, np.zeros((2, 44100 * 3), np.float32))
    ev = threading.Event()
    ev.set()
    with pytest.raises(S.Cancelado):
        S.separar(str(ruta), cancelar=ev, base=tmp_path / "cache")
    assert S.buscar_en_cache(str(ruta), base=tmp_path / "cache") is None
    assert not any((tmp_path / "cache").rglob("*.flac"))


@needs_ffmpeg
def test_tarea_en_hilo(tmp_path):
    ruta = tmp_path / "c.wav"
    _escribir_wav(ruta, sum(mezcla_sintetica(4.0).values()) * 0.5)
    hecho = threading.Event()
    res = {}

    def fin(sep, err):
        res["sep"], res["err"] = sep, err
        hecho.set()
    S.Tarea(str(ruta), al_terminar=fin, base=tmp_path / "cache").empezar()
    assert hecho.wait(60)
    assert res["err"] is None and os.path.exists(res["sep"].archivo)


def test_archivo_ilegible_da_error(tmp_path):
    if not S._ffmpeg():
        pytest.skip("sin ffmpeg")
    ruta = tmp_path / "roto.mp3"
    ruta.write_bytes(b"esto no es audio")
    with pytest.raises(S.ErrorSeparacion):
        S.separar(str(ruta), base=tmp_path / "cache")


def test_clave_de():
    assert S.clave_de({"clave": "abc", "video_id": "x"}) == "clave:abc"
    assert S.clave_de({"video_id": "x"}) == "video_id:x"
    assert S.clave_de({"url": "https://a/b?firma=1"}) == "url:https://a/b"
    assert S.clave_de(None) == ""


def test_limpiar_cache_borra_lo_mas_viejo(tmp_path):
    for i, nombre in enumerate(("vieja", "media", "nueva")):
        c = tmp_path / nombre
        c.mkdir()
        (c / "partes.flac").write_bytes(b"x" * 1000)
        (c / "info.json").write_text("{}")
        os.utime(c / "info.json", (1000 + i, 1000 + i))
    assert S.limpiar_cache(max_bytes=2100, base=tmp_path) == 1
    assert not (tmp_path / "vieja").exists()
    assert (tmp_path / "nueva").exists()


@pytest.mark.skipif(not os.environ.get("CAUDAL_MEDIR"), reason="medición larga: CAUDAL_MEDIR=1")
def test_medir_cuatro_minutos():
    fuentes = mezcla_sintetica(240.0)
    x = sum(fuentes.values())
    t0 = time.monotonic()
    out = S.separar_todo(x)
    dt = time.monotonic() - t0
    print(f"\n4 min separados en {dt:.1f} s;", {p: round(sdr(fuentes[p], out[p]), 1) for p in S.PARTES})
    assert dt < 180
