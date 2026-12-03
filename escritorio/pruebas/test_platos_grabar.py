# -*- coding: utf-8 -*-
"""Grabar el set: con un registro de mesa armado a mano (dos canciones sintéticas, eco, bucle, corte de graves y
crossfade) se calcula la mezcla con ffmpeg y se mide el audio que sale:

- dura lo grabado, no satura (≤ 0,95) y las marcas siguen a la canción que más se oye;
- el eco cae a ritmo y el bucle repite lo que tiene dentro, en sus instantes;
- el corte de graves baja ≥ 24 dB mientras está puesto;
- el MP3 lleva los capítulos (ID3 CHAP, leídos con ffprobe), y salen la hoja .cue y la lista.
"""

import os
import sys
import wave

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import platos_dsp as D  # noqa: E402
from descargador import platos_grabar as G  # noqa: E402

SR = D.SR
FF = G.ffmpeg_exe()
pytestmark = pytest.mark.skipif(not FF, reason="sin ffmpeg")
FIN = 40.0


def _escribir(ruta, x):
    x = np.clip(x, -1, 1)
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.stack([x, x], 1) * 32767).astype("<i2").tobytes())
    return str(ruta)


def _est(g, techo, **kw):
    st = D.EstadoPlato()
    st.periodo = 0.5
    st.ganancia = g
    st.techo = techo
    for k, v in kw.items():
        setattr(st, k, v)
    return st


def _tr(pos, sonando=True, bucle=None, tasa=1.0):
    return {"sonando": sonando, "pos": pos, "tasa": tasa, "keylock": False, "bucle": bucle}


@pytest.fixture(scope="module")
def grabado(tmp_path_factory):
    tmp = tmp_path_factory.mktemp("set")
    # A: un clic en 0,5 · 2,5 · 4,5 · 6,5 … de la canción (cada 2 s)
    a = np.zeros(SR * 60)
    for k in range(30):
        i = int((0.5 + 2 * k) * SR)
        a[i:i + 25] = 0.8
    # B: graves (60 Hz) + medios (1 kHz)
    t = np.arange(SR * 60) / SR
    b = 0.3 * np.sin(2 * np.pi * 60 * t) + 0.3 * np.sin(2 * np.pi * 1000 * t)
    ra, rb = _escribir(tmp / "a.wav", a), _escribir(tmp / "b.wav", b)
    la, lb = D.techos(1.0, 0.0)
    ev = [(0.0, "A", "carga", {"ruta": ra, "duracion": 60.0, "titulo": "Uno", "artista": "Ana", "clave": "a"}),
          (0.0, "A", "estado", _est(1.0, la)),
          (0.0, "A", "transporte", _tr(0.0)),
          (0.0, "B", "carga", {"ruta": rb, "duracion": 60.0, "titulo": "Dos", "artista": "", "clave": "b"}),
          (0.0, "B", "estado", _est(0.0, lb)),
          (0.0, "B", "transporte", _tr(0.0, sonando=False)),
          # eco a ½ pulso (0,25 s) entre 1 y 3 s: el clic de 2,5 se repite
          (1.0, "A", "estado", _est(1.0, la, eco=True, division_eco=0.5)),
          (3.0, "A", "estado", _est(1.0, la)),
          # bucle de 2 s (6–8) desde el instante 6 hasta el 12; luego sigue desde 6 de la canción
          (6.0, "A", "transporte", _tr(6.0, bucle=(6.0, 8.0))),
          (12.0, "A", "transporte", _tr(6.0)),
          # B arranca en 10 y entra con el crossfade (14–20)
          (10.0, "B", "transporte", _tr(0.0))]
    for k in range(13):
        x = k / 12
        tt = 14.0 + 6.0 * x
        ga, gb = D.curva_cruce(x, "potencia")
        ta, tb = D.techos(ga, gb)
        ev += [(tt, "A", "estado", _est(ga, ta)), (tt, "B", "estado", _est(gb, tb))]
    ta, tb = D.techos(0.0, 1.0)
    ev += [(22.0, "B", "estado", _est(1.0, tb, corte={"bajo": True, "medio": False, "agudo": False})),
           (26.0, "B", "estado", _est(1.0, tb))]
    wav = str(tmp / "set.wav")
    pico, marcas = G.renderizar(ev, FIN, wav)
    y = G.leer_wav(wav)[:, 0].astype(np.float64)
    return tmp, wav, pico, marcas, y


def _golpes(y, t0, t1, umbral=0.05):
    tramo = np.abs(y[int(t0 * SR):int(t1 * SR)])
    p = np.where(tramo > umbral)[0]
    if not len(p):
        return []
    g = [p[0]] + [b for a, b in zip(p, p[1:]) if b - a > 0.05 * SR]
    return [t0 + i / SR for i in g]


def test_dura_lo_grabado_y_no_satura(grabado):
    _tmp, _wav, pico, _m, y = grabado
    assert len(y) == pytest.approx(FIN * SR, abs=2)
    print("pico", pico)
    assert pico <= 0.95 * 1.01


def test_marcas_siguen_a_la_cancion_que_mas_se_oye(grabado):
    marcas = grabado[3]
    print(marcas)
    assert [m[1] for m in marcas] == ["Uno", "Dos"]
    assert marcas[0][0] == 0.0
    assert 16.5 <= marcas[1][0] <= 17.5          # la potencia constante se cruza a mitad del recorrido (17 s)


def test_el_eco_cae_a_ritmo(grabado):
    y = grabado[4]
    g = _golpes(y, 2.3, 3.0, 0.02)
    print("clic y ecos (s):", [round(x, 4) for x in g])
    assert abs(g[0] - 2.5) < 0.005
    assert len(g) >= 2 and abs((g[1] - g[0]) - 0.25) < 0.010
    # antes de encender el eco, el clic de 0,5 suena solo
    assert len(_golpes(y, 0.3, 1.0, 0.02)) == 1


def test_el_bucle_repite_su_contenido(grabado):
    y = grabado[4]
    g = _golpes(y, 5.0, 14.0, 0.2)
    print("clics durante el bucle (s):", [round(x, 3) for x in g])
    assert [round(x, 2) for x in g] == [6.5, 8.5, 10.5, 12.5]


def test_corte_de_graves_en_la_grabacion(grabado):
    y = grabado[4]

    def nivel(t0, f):
        tramo = y[int(t0 * SR):int(t0 * SR) + 32768]
        S = np.abs(np.fft.rfft(tramo * np.hanning(len(tramo))))
        i = int(round(f * len(tramo) / SR))
        return float(np.sqrt((S[i - 3:i + 4] ** 2).sum()))
    caida = D.db(nivel(23.0, 60) / nivel(28.0, 60))
    medio = D.db(nivel(23.0, 1000) / nivel(28.0, 1000))
    print(f"graves cortados: {caida:.1f} dB; medios: {medio:.1f} dB")
    assert caida <= -24 and abs(medio) < 1.0


def test_mp3_con_capitulos_cue_y_lista(grabado):
    tmp, wav, _p, marcas, _y = grabado
    res = G.exportar(wav, str(tmp / "Set de prueba"), "Set de prueba", "ana", marcas, 128)
    assert res["formato"] == "MP3" and os.path.getsize(res["audio"]) > 100_000
    caps = G.capitulos_de_mp3(res["audio"])
    print(caps)
    assert [round(c[0], 1) for c in caps] == [round(m[0], 1) for m in marcas]
    assert caps[0][1] == "Ana – Uno" and caps[1][1] == "Dos"
    cue = open(res["cue"], encoding="utf-8").read()
    assert 'FILE "Set de prueba.mp3" MP3' in cue and "TRACK 02 AUDIO" in cue
    assert "INDEX 01 00:00:00" in cue
    lista = open(res["lista"], encoding="utf-8").read()
    assert "00:00  Ana – Uno" in lista and "Dos" in lista
