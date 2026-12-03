# -*- coding: utf-8 -*-
"""Repetidas por su sonido: la huella acústica con audio sintético (sin red).
Misma grabación recomprimida, corrida o con otro volumen = igual; otra canción = distinta;
la misma melodía tocada «en vivo» (otro timbre, pulso humano, público) = parecido bajo."""

import os
import subprocess
import sys

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import huella_acustica as H  # noqa: E402

HZ = H.HZ
FFMPEG = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin", "ffmpeg.exe")


def cancion(semilla, segundos=100, tempo=1.0, timbre=(1.0, 0.5, 0.25), ruido=0.0, jitter=0.0):
    """Una «canción» de notas al azar (melodía con armónicos, bajo y golpes)."""
    rng = np.random.default_rng(semilla)
    rj = np.random.default_rng(semilla + 1000)
    n = int(segundos * HZ)
    t = np.arange(n) / HZ
    x = np.zeros(n, np.float32)
    notas = rng.integers(45, 80, size=600)
    dur = rng.choice([0.25, 0.5, 0.5, 1.0], size=600)
    pos, k = 0.0, 0
    while pos < segundos and k < 600:
        d = dur[k] / tempo
        f0 = 440 * 2 ** ((notas[k] - 69) / 12)
        ini = pos + (rj.uniform(-jitter, jitter) if jitter else 0.0)
        i0, i1 = max(0, int(ini * HZ)), min(n, int((ini + d) * HZ))
        tt = t[i0:i1] - ini
        env = np.exp(-tt * 3)
        for h, a in enumerate(timbre, 1):
            x[i0:i1] += a * env * np.sin(2 * np.pi * f0 * h * tt)
        x[i0:i1] += 0.6 * env * np.sin(2 * np.pi * f0 / 4 * tt)
        nb = min(i1, i0 + int(0.05 * HZ))
        x[i0:nb] += 0.3 * rng.standard_normal(nb - i0)
        pos += d
        k += 1
    if ruido:
        x += ruido * rj.standard_normal(n).astype(np.float32)
    return x / (np.abs(x).max() + 1e-9) * 0.8


def _analisis(x):
    return H.analizar_muestras(x[:H.SEGUNDOS * HZ])


def _comparar(a, b):
    ra, rb = _analisis(a), _analisis(b)
    lags = H.desfases_por_contorno(ra["contorno"], rb["contorno"])
    return H.comparar(ra["huella"], rb["huella"], desfases_s=[s for p, s in lags if p >= H.CONTORNO_MIN] or None)


@pytest.fixture(scope="module")
def original():
    return cancion(1)


def _mp3(x, br="128k", vol=1.0):
    pcm = (np.clip(x * vol, -1, 1) * 32767).astype("<i2").tobytes()
    enc = subprocess.run([FFMPEG, "-loglevel", "error", "-f", "s16le", "-ar", str(HZ), "-ac", "1", "-i", "-",
                          "-ar", "44100", "-b:a", br, "-f", "mp3", "-"], input=pcm, capture_output=True).stdout
    dec = subprocess.run([FFMPEG, "-loglevel", "error", "-i", "-", "-ac", "1", "-ar", str(HZ), "-f", "s16le", "-"],
                         input=enc, capture_output=True).stdout
    return np.frombuffer(dec, "<i2").astype(np.float32) / 32768


def test_la_huella_tiene_32_bits_por_cuadro(original):
    r = _analisis(original)
    assert len(r["huella"]) > 3000
    assert all(0 <= v < 2 ** 32 for v in r["huella"][:200])
    assert len(r["contorno"]) == 4 and len(r["contorno"][0]) == len(r["huella"]) // H.CONTORNO_CUADROS


def test_volumen_distinto_es_la_misma(original):
    assert _comparar(original, original * 0.3)["parecido"] >= 0.95


def test_ruido_y_paso_bajo_siguen_siendo_la_misma(original):
    rng = np.random.default_rng(3)
    y = np.convolve(original, np.ones(3) / 3, mode="same") * 0.6 + 0.002 * rng.standard_normal(len(original))
    r = _comparar(original, y.astype(np.float32))
    assert r["parecido"] >= H.MISMA_GRABACION


def test_corrida_en_el_tiempo_se_encuentra_y_mide_el_desfase(original):
    otra_intro = np.concatenate([cancion(99, segundos=7), original])
    r = _comparar(original, otra_intro)
    assert r["parecido"] >= H.MISMA_GRABACION
    assert abs(r["desfase_s"] - 7.0) < 0.1


def test_sin_pista_del_contorno_tambien_busca_en_todo_el_rango(original):
    corrida = np.concatenate([np.zeros(int(4.2 * HZ), np.float32), original])
    a, b = _analisis(original), _analisis(corrida)
    r = H.comparar(a["huella"], b["huella"])
    assert r["parecido"] >= H.MISMA_GRABACION and abs(r["desfase_s"] - 4.2) < 0.1


@pytest.mark.skipif(not os.path.exists(FFMPEG), reason="falta bin/ffmpeg.exe")
def test_recomprimida_en_mp3_es_la_misma(original):
    for br, vol in (("128k", 1.0), ("64k", 0.4)):
        r = _comparar(original, _mp3(original, br, vol))
        assert r["parecido"] >= 0.9, (br, r)


def test_canciones_distintas_no_se_parecen(original):
    for s in (2, 3, 4, 5):
        r = _comparar(original, cancion(s))
        assert r["parecido"] < H.PARECIDA, (s, r)
        assert r["ber"] > 0.4


def test_version_en_vivo_queda_por_debajo_de_la_misma_grabacion(original):
    vivo = cancion(1, timbre=(0.6, 0.9, 0.5), ruido=0.05, jitter=0.04)
    r_vivo = _comparar(original, vivo)
    r_igual = _comparar(original, original * 0.5)
    r_otra = _comparar(original, cancion(7))
    assert r_vivo["parecido"] < H.MISMA_GRABACION           # no se propone borrar
    assert r_vivo["parecido"] < r_igual["parecido"]
    assert r_vivo["ber"] < r_otra["ber"]                    # pero se parece más que otra canción


def test_contorno_descarta_rapido_lo_distinto(original):
    a = _analisis(original)
    igual = H.desfases_por_contorno(a["contorno"], _analisis(original * 0.7)["contorno"])
    otra = H.desfases_por_contorno(a["contorno"], _analisis(cancion(4))["contorno"])
    assert igual[0][0] > 0.9 and igual[0][1] == 0.0
    assert otra[0][0] < H.CONTORNO_MIN


def test_texto_ida_y_vuelta():
    h = [0, 1, 2 ** 32 - 1, 123456789]
    assert H.de_texto(H.a_texto(h)) == h


def test_agrupar_y_proponer(original):
    vivo = cancion(1, timbre=(0.6, 0.9, 0.5), ruido=0.05, jitter=0.04)
    otra = cancion(2)
    items = []
    for clave, x, extra in (("local:1", original, {"archivo": "C:/a.mp3", "calidad": "320k", "titulo": "Canción"}),
                            ("yt:aaaaaaaaaaa", original * 0.5, {"titulo": "Cancion (Official Video)"}),
                            ("yt:bbbbbbbbbbb", vivo, {"titulo": "Canción (En vivo)"}),
                            ("yt:ccccccccccc", otra, {"titulo": "Otra"})):
        r = _analisis(x)
        items.append(dict(extra, clave=clave, huella=r["huella"], contorno=r["contorno"], duracion=100,
                          titulo_n=H.titulo_normal(extra)))
    grupos = H.agrupar(items)
    assert len(grupos) == 1
    g = grupos[0]
    assert set(g["miembros"]) == {0, 1, 2}                  # la otra canción no entra
    mejor, acciones = H.proponer(g, items)
    assert mejor == 0                                       # el archivo descargado se conserva
    acc = dict(acciones)
    assert acc[1] == "quitar"                               # misma grabación
    assert acc[2] == "otra_version"                         # en vivo: decide la persona


def test_titulo_normal_quita_adornos():
    assert H.titulo_normal({"titulo": "Bad Bunny - Tití Me Preguntó (Video Oficial)", "artista": "Bad Bunny"}) \
        == "titi me pregunto"
    assert H.titulo_normal({"titulo": "Yesterday [Remastered 2009]"}) == "yesterday"


def test_duracion_cercana():
    assert H.duracion_cercana(200, 212)
    assert not H.duracion_cercana(200, 260)
    assert H.duracion_cercana(0, 300)


def test_cache_guarda_y_lee(tmp_path):
    c = H.CacheHuellas(tmp_path / "h.db")
    c.guardar("yt:x", 90.0, [[0.1, 0.2]], [1, 2, 3], "archivo")
    assert c.leer("yt:x")["huella"] == [1, 2, 3]
    assert "yt:x" in c.claves()
    c.olvidar("yt:x")
    assert c.leer("yt:x") is None
    c.cerrar()
