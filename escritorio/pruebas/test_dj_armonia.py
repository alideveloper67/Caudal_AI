# -*- coding: utf-8 -*-
"""Análisis de DJ completo (tempo, rejilla, compás, frases, secciones, tonalidad) y el
orden armónico del set, con audio sintético. Lo mismo se prueba en Dart en
`app/test/analisis_cancion_test.dart`."""

import random
import time
import wave

import numpy as np
import pytest

from descargador import analisis_audio as aa
from descargador import armonia
from descargador import mezcla_dj as dj
from pruebas import sintesis_dj as s

SR = s.SR


def _analizar(x, bpm_fijo=None):
    return aa.analizar_muestras(s.a_16_bits(x), SR, bpm_fijo=bpm_fijo)


def _error_fase(an, pulsos_reales):
    """El error (s) de cada pulso real contra el pulso de la rejilla más cercano."""
    rej = np.array(aa.pulsos(an))
    return max(float(np.min(np.abs(rej - t))) for t in pulsos_reales[4:-4])


# ================================================================ tempo y rejilla

@pytest.mark.parametrize("bpm", [128.0, 90.0, 174.0])
def test_tempo_y_rejilla_exactos(bpm):
    x, pulsos = s.ritmo(bpm, 60, desfase=0.13)
    an = _analizar(x)
    assert an["bpm"] == pytest.approx(bpm, abs=0.3)
    assert an["bpm_conf"] > 0.3
    assert len(an["rejilla"]) == 1
    assert _error_fase(an, pulsos) < 0.015
    assert an["version"] == aa.VERSION_ANALISIS


def test_drum_and_bass_a_medio_tiempo_se_pliega_a_87():
    # bombo cada dos pulsos a 174: se oye a 87 (y para mezclar 87 ≡ 174)
    x, _ = s.ritmo(174.0, 60, bombo_cada=2, charles_on=False)
    an = _analizar(x)
    assert an["bpm"] == pytest.approx(87.0, abs=0.3)
    assert dj.distancia_tempo(an["bpm"], 174.0) < 0.005


def test_rejilla_sigue_un_tempo_que_se_mueve():
    x, pulsos = s.ritmo(124.0, 120, deriva=0.02)
    an = _analizar(x)
    assert len(an["rejilla"]) >= 2           # tramos ancla+periodo
    assert _error_fase(an, pulsos) < 0.02
    assert 123.0 < an["bpm"] < 127.0


def test_ruido_no_inventa_tempo_y_silencio_vacio():
    ruido = np.random.RandomState(7).uniform(-0.3, 0.3, SR * 30)
    an = _analizar(ruido)
    assert an["bpm"] == 0 and an["rejilla"] == []
    assert an["camelot"] == "" or an["tono_conf"] < armonia.CONF_TONO_MIN
    sil = _analizar(np.zeros(SR * 20))
    assert sil["bpm"] == 0 and sil["energia"] == 0


# ================================================================ tonalidad

@pytest.mark.parametrize("acordes,camelot,tonica,modo", [
    ([(0, s.MAYOR), (5, s.MAYOR), (7, s.MAYOR), (0, s.MAYOR)], "8B", 0, "mayor"),
    ([(9, s.MENOR), (2, s.MENOR), (4, s.MAYOR), (9, s.MENOR)], "8A", 9, "menor"),
    ([(6, s.MENOR), (11, s.MENOR), (1, s.MAYOR), (6, s.MENOR)], "11A", 6, "menor"),
])
def test_tonalidad_de_acordes(acordes, camelot, tonica, modo):
    x = s.progresion(acordes, 2.0, repeticiones=4)
    an = _analizar(x)
    assert (an["tonica"], an["modo"], an["camelot"]) == (tonica, modo, camelot)
    assert an["tono_conf"] >= 0.5
    assert len(an["croma"]) == 12 and max(an["croma"]) == 1.0


# ================================================================ forma de la canción

@pytest.fixture(scope="module")
def cancion():
    x, inicios = s.cancion(bpm=124.0, tonica=9, modo=s.MENOR, desfase=0.25)
    return _analizar(x), inicios


def test_compas_frases_y_secciones(cancion):
    an, ini = cancion
    assert an["bpm"] == pytest.approx(124.0, abs=0.2)
    assert an["uno"] == pytest.approx(ini["intro"], abs=0.02)
    assert an["frase_desfase"] == 0
    compas = 4 * 60 / 124.0
    # frases cada 8 compases desde el «uno»
    dif = np.diff(an["frases"])
    assert np.allclose(dif, 8 * compas, atol=0.02)
    tipos = [(sc["tipo"], sc["compas"], sc["compases"]) for sc in an["secciones"]]
    assert tipos == [("intro", 0, 16), ("cuerpo", 16, 32), ("break", 48, 16),
                     ("drop", 64, 32), ("outro", 96, 16)]
    ener = {sc["tipo"]: sc["energia"] for sc in an["secciones"]}
    assert ener["drop"] >= ener["cuerpo"] > ener["break"]
    assert ener["intro"] < ener["cuerpo"]


def test_puntos_de_mezcla_en_frases(cancion):
    an, ini = cancion
    assert an["intro_fin"] == pytest.approx(ini["cuerpo"], abs=0.02)
    assert an["salida_inicio"] == pytest.approx(ini["outro"], abs=0.02)
    assert an["intro_fin"] in an["frases"] and an["salida_inicio"] in an["frases"]


def test_tonalidad_energia_y_bandas_de_la_cancion(cancion):
    an, _ = cancion
    assert an["camelot"] == "8A" and an["tono"] == "La menor"
    assert 0 < an["energia"] <= 1
    assert len(an["curva_energia"]) == aa.COLUMNAS
    for banda in ("graves", "medios", "agudos"):
        assert len(an["bandas"][banda]) == aa.COLUMNAS and max(an["bandas"][banda]) == 1.0
    # el break no tiene bombo: los graves bajan
    g = an["bandas"]["graves"]
    c = lambda t: int(t / an["duracion"] * aa.COLUMNAS)
    brk = [sc for sc in an["secciones"] if sc["tipo"] == "break"][0]
    drop = [sc for sc in an["secciones"] if sc["tipo"] == "drop"][0]
    assert np.mean(g[c(brk["inicio"]) + 1:c(brk["fin"])]) < np.mean(g[c(drop["inicio"]) + 1:c(drop["fin"])])


def test_tempo_a_mano_se_respeta(cancion):
    x, _ = s.cancion(bpm=124.0)
    an = _analizar(x, bpm_fijo=124.0)
    assert an["bpm"] == 124.0 and an["manual"] is True
    assert an["rejilla"] and an["rejilla"][0][1] == pytest.approx(60 / 124.0, abs=1e-6)


# ================================================================ caché

class _Col:
    def __init__(self):
        self.d = {}

    def estado(self, clave, defecto=None):
        return self.d.get(clave, defecto)

    def guardar_estado(self, clave, valor):
        self.d[clave] = valor


def test_cache_version_2_se_lee_y_pide_repetir():
    col = _Col()
    viejo = {"bpm": 120.0, "fase": 0.3, "uno": 0.3, "energia": 0.6, "perfil": [0.5] * 64,
             "claridad": 0.8, "version": 2, "duracion": 200.0}
    col.d[aa.CLAVE_CACHE] = {"k": viejo}
    an = aa.analisis_guardado(col, {"clave": "k"})
    assert an["bpm"] == 120.0
    assert aa.necesita_analisis(an)
    assert len(aa.pulsos(an)) > 300             # sin rejilla: desde «uno» con el tempo
    assert not aa.necesita_analisis({"version": 3, "bpm": 120})


def test_corregir_ritmo_no_se_pisa():
    col = _Col()
    pista = {"clave": "k"}
    aa.guardar_analisis(col, pista, {"bpm": 120.0, "rejilla": [[0.3, 0.5, 400]], "uno": 0.3,
                                     "camelot": "8A", "tono_conf": 0.9, "perfil": [1.0],
                                     "version": 3})
    aa.corregir_ritmo(col, pista, 125.0)
    an = aa.analisis_guardado(col, pista)
    assert an["manual"] and an["bpm"] == 125.0 and an["pendiente"]
    assert an["rejilla"] == [] and an["camelot"] == "8A"
    assert aa.necesita_analisis(an) and aa.bpm_manual(an) == 125.0
    # mismo tempo que la rejilla: la rejilla sigue valiendo
    aa.guardar_analisis(col, pista, {"bpm": 120.0, "rejilla": [[0.3, 0.5, 400]], "perfil": [1.0],
                                     "version": 3})
    aa.corregir_ritmo(col, pista, 120.0)
    an = aa.analisis_guardado(col, pista)
    assert an["rejilla"] and not an.get("pendiente")


# ================================================================ Camelot

def test_camelot_y_relaciones():
    assert armonia.camelot(0, "mayor") == "8B" and armonia.camelot(9, "menor") == "8A"
    assert armonia.camelot(6, "menor") == "11A" and armonia.camelot(7, "mayor") == "9B"
    assert armonia.tonalidad_de_camelot("11A") == (6, "menor")
    assert armonia.relacion_camelot("8A", "8A") == "misma"
    assert armonia.relacion_camelot("8A", "8B") == "relativa"
    assert armonia.relacion_camelot("8A", "9A") == "adyacente"
    assert armonia.relacion_camelot("12A", "1A") == "adyacente"
    assert armonia.relacion_camelot("8A", "10A") == "impulso"
    assert armonia.relacion_camelot("8A", "3A") == "impulso"      # +7: un semitono arriba
    assert armonia.relacion_camelot("8A", "9B") == "diagonal"
    assert armonia.relacion_camelot("8A", "2B") == "choca"
    assert armonia.relacion_camelot("8A", "") == "desconocido"
    assert armonia.pasos_camelot("8A", "9B") == 2 and armonia.pasos_camelot("1A", "12A") == 1
    assert armonia.semitonos(0, 7) == -5 and armonia.semitonos(0, 6) == 6
    assert armonia.notacion(6, "menor") == "F#m" and armonia.nombre_tono(9, "menor") == "La menor"


def test_compatibilidad_por_tempo_y_tono():
    a = {"bpm": 124.0, "camelot": "8A", "tono_conf": 0.9}
    c = dj.compatibilidad(a, {"bpm": 125.0, "camelot": "9A", "tono_conf": 0.9})
    assert c["nivel"] == "encaja" and c["tono"] == "adyacente" and c["camelot"] == ["8A", "9A"]
    c = dj.compatibilidad(a, {"bpm": 124.0, "camelot": "2B", "tono_conf": 0.9})
    assert c["nivel"] == "choca" and c["tempo"] == "encaja"
    # tonalidad poco fiable: manda el tempo
    c = dj.compatibilidad(a, {"bpm": 124.0, "camelot": "2B", "tono_conf": 0.1})
    assert c["nivel"] == "encaja" and c["tono"] == "desconocido"
    assert dj.compatibilidad({}, a)["nivel"] == "desconocido"


# ================================================================ orden del set

def _an(bpm, camelot="", energia=0.5, conf=0.9):
    return {"bpm": bpm, "camelot": camelot, "tono_conf": conf if camelot else 0.0, "energia": energia}


def test_orden_prefiere_cadenas_de_tonalidad():
    codigos = ["8A", "9A", "10A", "11A", "12A", "1A"]
    mezcla = [codigos[i] for i in (3, 0, 5, 2, 4, 1)]
    ans = [_an(124.0, c, 0.5) for c in mezcla]
    orden = [mezcla[i] for i in dj.orden_optimo(ans)]
    for a, b in zip(orden, orden[1:]):
        assert armonia.relacion_camelot(a, b) in ("misma", "adyacente"), orden


def test_orden_arco_de_energia_sube_y_baja():
    rnd = random.Random(5)
    energias = [round(0.1 + 0.8 * i / 13, 3) for i in range(14)]
    rnd.shuffle(energias)
    ans = [_an(124.0, "8A", e) for e in energias]
    e = [energias[i] for i in dj.orden_optimo(ans)]
    pico = e.index(max(e))
    assert 0.55 * len(e) <= pico <= 0.9 * len(e)
    assert e[0] <= sorted(e)[2]                       # calienta con lo tranquilo
    assert e[-1] < max(e) - 0.2                       # y baja al final
    assert all(b >= a - 0.07 for a, b in zip(e[:pico], e[1:pico + 1]))  # sube sin saltos atrás


def test_orden_de_40_rapido_y_determinista():
    rnd = random.Random(11)
    claves = [f"{n}{l}" for n in range(1, 13) for l in "AB"]
    ans = [_an(rnd.choice([90, 100, 122, 124, 126, 128, 140, 174]) + rnd.uniform(-1, 1),
               rnd.choice(claves), rnd.uniform(0.1, 0.95)) for _ in range(40)]
    t0 = time.perf_counter()
    o1 = dj.orden_optimo(ans)
    dur = time.perf_counter() - t0
    assert sorted(o1) == list(range(40))
    assert dur < 3.0, dur
    assert dj.orden_optimo(ans) == o1
    T, A = dj._matrices(ans)
    assert dj.costo_orden(o1, T, A) < dj.costo_orden(list(range(40)), T, A)


def test_sin_analisis_al_final_en_su_orden():
    pistas = [{"clave": c} for c in "abcdef"]
    analisis = {"a": _an(124, "8A", 0.8), "c": _an(122, "8A", 0.3), "e": _an(126, "9A", 0.5),
                "d": {"bpm": 0}}
    orden = [p["clave"] for p in dj.ordenar_set(pistas, analisis)]
    assert orden[-3:] == ["b", "d", "f"]
    assert sorted(orden[:3]) == ["a", "c", "e"]


# ================================================================ tiempo real con ffmpeg

def test_tiempo_por_cancion_con_ffmpeg(tmp_path):
    from descargador.reproduccion import _ffmpeg_exe
    exe = _ffmpeg_exe()
    if not exe:
        pytest.skip("sin ffmpeg")
    x, _ = s.cancion(bpm=124.0)                  # ~3 min 40 s
    ruta = tmp_path / "c.wav"
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(s.a_16_bits(x).tobytes())
    t0 = time.perf_counter()
    an = aa.analizar_fuente({"archivo": str(ruta)}, exe)
    dur = time.perf_counter() - t0
    print(f"\nanálisis con ffmpeg de {len(x) / SR:.0f} s de audio: {dur:.2f} s")
    assert an and an["bpm"] == pytest.approx(124.0, abs=0.2)
    assert dur < 4.0
