# -*- coding: utf-8 -*-
"""Mashup automático (descargador/mashup.py): elegir parejas, la cuenta de la rejilla, el plan, las piezas de audio
y, de punta a punta, la voz de una canción sintética sobre la música de otra con la separación real y ffmpeg.

Lo que se mide de punta a punta (canciones sintéticas con la verdad conocida, ver senales_mashup.py):
  - el resultado va al tempo de B (se analiza el archivo final);
  - el ataque de la voz en cada inicio de compás cae sobre el inicio de compás REAL de B (≤ 15 ms);
  - el tono de la voz no cambia (o cambia justo lo transpuesto) (< 0,5 %);
  - no hay recortes (pico real ≤ -0,5 dBTP; ninguna muestra saturada) y el volumen queda en -14 LUFS (±1).
"""

import os
import subprocess
import sys
import threading

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from descargador import mashup as M  # noqa: E402

needs_ffmpeg = pytest.mark.skipif(not M._ffmpeg(), reason="sin ffmpeg")


def analisis(bpm, camelot="8A", conf=0.8, compases=72, uno=0.5, intro=8, rompe=(24, 32), outro=8):
    """Un análisis v3 escrito a mano: rejilla recta, frases cada 8 compases y secciones típicas."""
    p = 60.0 / bpm
    bar = 4 * p
    secs = []

    def sec(a, b, tipo):
        secs.append({"inicio": round(uno + a * bar, 4), "fin": round(uno + b * bar, 4), "compas": a,
                     "compases": b - a, "tipo": tipo, "energia": 0.5})
    if intro:
        sec(0, intro, "intro")
    sec(intro, rompe[0], "cuerpo")
    sec(rompe[0], rompe[1], "break")
    sec(rompe[1], compases - outro, "drop")
    if outro:
        sec(compases - outro, compases, "outro")
    return {"bpm": bpm, "rejilla": [[uno, p, compases * 4 + 4]], "uno": uno,
            "frases": [round(uno + k * bar, 4) for k in range(0, compases, 8)], "secciones": secs,
            "camelot": camelot, "tono_conf": conf, "duracion": round(uno + compases * bar + 2.0, 3),
            "fin_musica": round(uno + compases * bar, 3), "salida_inicio": round(uno + (compases - outro) * bar, 4),
            "intro_fin": round(uno + intro * bar, 4), "version": 3}


# ================================================================ tono

def test_tono_misma_y_relativa_sin_transponer():
    t = M.tono_para_voz(analisis(120, "8A"), analisis(124, "8A"))
    assert t["semitonos"] == 0 and t["relacion"] == "misma" and t["valido"]
    t = M.tono_para_voz(analisis(120, "8A"), analisis(124, "8B"))
    assert t["semitonos"] == 0 and t["relacion"] == "relativa"


def test_tono_vecina_prefiere_no_transponer():
    t = M.tono_para_voz(analisis(120, "8A"), analisis(124, "9A"))
    assert t["semitonos"] == 0 and t["relacion"] == "adyacente" and t["valido"]


def test_tono_transpone_dos_semitonos_para_caer_en_la_misma():
    # La menor (8A) sobre Si menor (10A): subir la voz 2 semitonos la deja en Si menor
    t = M.tono_para_voz(analisis(120, "8A"), analisis(124, "10A"))
    assert t["semitonos"] == 2 and t["camelot_voz"] == "10A" and t["relacion"] == "misma"
    assert t["puntos"] == pytest.approx(1.0 - 2 * M.COSTO_SEMITONO)
    # y bajarla cuando toca: La menor sobre Sol menor (6A)
    t = M.tono_para_voz(analisis(120, "8A"), analisis(124, "6A"))
    assert t["semitonos"] == -2 and t["camelot_voz"] == "6A"


def test_tono_un_semitono():
    # La menor sobre Si♭ menor (3A): +1 semitono
    t = M.tono_para_voz(analisis(120, "8A"), analisis(124, "3A"))
    assert t["semitonos"] == 1 and t["relacion"] == "misma"


def test_tono_que_choca_no_vale():
    t = M.tono_para_voz(analisis(120, "8A"), analisis(124, "5B"))
    assert not t["valido"]


def test_tono_sin_medir_cuenta_a_medias():
    t = M.tono_para_voz(analisis(120, "8A", conf=0.1), analisis(124, "8A"))
    assert t == {**t, "semitonos": 0, "relacion": "desconocido", "puntos": 0.5, "valido": True}


# ================================================================ tempo

def test_tempo_cercano():
    t = M.tempo_para_voz(analisis(120), analisis(124))
    assert t["valido"] and t["pulsos_por_compas"] == 4
    assert t["razon"] == pytest.approx(124 / 120, abs=1e-5)


def test_tempo_mitad_y_doble():
    t = M.tempo_para_voz(analisis(62), analisis(124))       # la voz va a medio tiempo
    assert t["valido"] and t["pulsos_por_compas"] == 2 and t["razon"] == pytest.approx(1.0)
    t = M.tempo_para_voz(analisis(128), analisis(64))       # la voz va a doble tiempo
    assert t["valido"] and t["pulsos_por_compas"] == 8 and t["razon"] == pytest.approx(1.0)


def test_tempo_lejano_no_vale():
    assert not M.tempo_para_voz(analisis(120), analisis(140))["valido"]
    assert not M.tempo_para_voz({"bpm": 0}, analisis(120))["valido"]


# ================================================================ nota de la pareja

def test_puntuar_orden_logico():
    a, b = analisis(124, "8A"), analisis(124, "8A")
    perfecta = M.puntuar_par(a, b, 0.7)["puntos"]
    sin_voz_medida = M.puntuar_par(a, b, None)["puntos"]
    estirada = M.puntuar_par(analisis(118, "8A"), b, 0.7)["puntos"]
    transpuesta = M.puntuar_par(a, analisis(124, "10A"), 0.7)["puntos"]
    assert 0 < transpuesta < perfecta <= 100
    assert estirada < perfecta and sin_voz_medida < perfecta
    assert M.puntuar_par(a, b, 0.02)["valido"] is False          # casi no canta: no sirve de voz
    assert M.puntuar_par(a, analisis(150, "8A"), 0.7)["puntos"] == 0.0


def test_mejores_pares():
    pistas = [{"clave": k, "titulo": k.upper()} for k in ("a", "b", "c", "d", "e")]
    ans = {"a": analisis(124, "8A"), "b": analisis(125, "8A"), "c": analisis(122, "9A"), "d": analisis(150, "8A"),
           "e": {"bpm": 0}}
    pares = M.mejores_pares(pistas, ans, {"a": 0.8, "b": 0.1, "c": 0.5}, maximo=10, por_cancion=2)
    assert pares and all(p["a"]["clave"] != p["b"]["clave"] for p in pares)
    assert [p["puntos"] for p in pares] == sorted((p["puntos"] for p in pares), reverse=True)
    assert all("d" not in (p["a"]["clave"], p["b"]["clave"]) for p in pares)     # 150: no encaja con nadie
    assert all("e" not in (p["a"]["clave"], p["b"]["clave"]) for p in pares)     # sin ritmo
    assert pares[0]["a"]["clave"] == "a"                                         # la que más canta, de voz
    for k in "abc":
        assert sum(p["a"]["clave"] == k for p in pares) <= 2
        assert sum(p["b"]["clave"] == k for p in pares) <= 2


def test_textos():
    par = M.puntuar_par(analisis(124, "8A"), analisis(126, "8A"), 0.7)
    par.update(a={"titulo": "Voz bonita"}, b={"titulo": "Pista fuerte"})
    titulo, detalle = M.texto_par(par)
    assert titulo == "Voz de «Voz bonita» sobre la música de «Pista fuerte»"
    assert detalle.startswith("8A→8A · 124→126 BPM")
    assert "canta el 70 %" in detalle
    assert M.explicacion(par).startswith("voz de Voz bonita sobre la música de Pista fuerte · 8A→8A · 124→126 BPM")
    par2 = M.puntuar_par(analisis(124, "8A"), analisis(124, "10A"), None)
    par2.update(a={"titulo": "x"}, b={"titulo": "y"})
    assert "voz +2 semitonos" in M.texto_par(par2)[1]


# ================================================================ rejilla y plan

def test_compases_de_rejilla():
    an = analisis(120, uno=0.5)
    db, ancla = M.compases_de(an, 4)
    assert db[0] == pytest.approx(0.5) and ancla == 0
    assert np.allclose(np.diff(db[:20]), 2.0)
    db8, _ = M.compases_de(an, 8)                 # compases «de la otra»: 8 pulsos
    assert np.allclose(np.diff(db8[:10]), 4.0)
    db2, _ = M.compases_de(an, 2)
    assert np.allclose(np.diff(db2[:10]), 1.0)
    assert db[-1] >= an["duracion"] - 2.0        # llega hasta el final
    # con anacrusa: el ancla es la primera frase aunque haya pulsos antes
    an2 = dict(an, rejilla=[[0.0, 0.5, 300]], uno=1.0, frases=[1.0, 17.0])
    db, ancla = M.compases_de(an2, 4)
    assert db[ancla] == pytest.approx(1.0) and M.frases_de(db, ancla)[0] % 8 == ancla % 8


def test_actividad_y_presencia():
    paso = 0.1
    voz = np.zeros(200)
    mez = np.ones(200)
    voz[50:150] = 0.5                              # de 5 a 15 s la voz es la mitad de la energía (-3 dB)
    medida = {"paso": paso, "voz": voz, "mezcla": mez}
    act = M.actividad_por_compas(medida, [0.0, 5.0, 10.0, 15.0, 20.0])
    assert act[0] == 0.0 and act[1] == pytest.approx(np.sqrt(0.5), abs=1e-3) and act[3] == 0.0
    assert M.presencia_de_voz(medida) == pytest.approx(0.5, abs=0.03)


def test_banda_de_voz_quita_graves_que_se_cuelan():
    """El separador deja pasar a la «voz» armónicos del bajo y del bombo: se mide solo de 250 Hz a 5 kHz."""
    tasa = M.TASA
    t = np.arange(tasa) / tasa
    grave = np.sin(2 * np.pi * 110 * t) + np.sin(2 * np.pi * 220 * t)
    canto = np.sin(2 * np.pi * 660 * t)
    y = M.solo_banda_de_voz(np.vstack([grave + canto] * 2))
    assert np.abs(y[0] - canto).max() < 0.02


def _actividad(db, cantadas):
    """Voz en los compases de las frases indicadas (por índice de compás de inicio)."""
    act = [0.0] * (len(db) - 1)
    for k in cantadas:
        for j in range(k, k + 8):
            act[j] = 0.8
    return act


def test_planear_basico():
    an_a, an_b = analisis(120, "8A"), analisis(124, "8A")
    db_a, _ = M.compases_de(an_a, 4)
    act = _actividad(db_a, (8, 16, 32, 40))       # canta en el cuerpo y la subida, no en el break (24-31)
    plan = M.planear(an_a, an_b, act)
    tipos = [t["tipo"] for t in plan["tramos"]]
    assert tipos[0] == "entrada" and tipos[-1] == "salida" and tipos.count("voz") == 4
    db_b, _ = M.compases_de(an_b, 4)
    # la entrada son los 8 compases antes del cuerpo (la intro de B entera aquí) y la voz empieza en el cuerpo
    assert plan["tramos"][0]["b0"] == pytest.approx(db_b[0]) and plan["tramos"][1]["b0"] == pytest.approx(db_b[8])
    voces = [t for t in plan["tramos"] if t["voz"]]
    assert [t["voz"]["frase_a"] for t in voces] == [8, 16, 32, 40]          # el break de A se salta
    for t in voces:
        assert t["voz"]["razon"] == pytest.approx(124 / 120, abs=1e-4)
        assert t["b1"] - t["b0"] == pytest.approx(8 * 4 * 60 / 124, abs=1e-3)
    # se conserva la salida de B y nunca hay voz sobre ella
    assert plan["tramos"][-1]["b0"] == pytest.approx(an_b["salida_inicio"], abs=0.01)
    # el resultado es seguido y sus compases van al tempo de B
    for x, y in zip(plan["tramos"], plan["tramos"][1:]):
        assert y["salida"] == pytest.approx(x["fin"])
    assert np.allclose(np.diff(plan["compases_salida"]), 4 * 60 / 124, atol=2e-3)
    assert plan["voz_desde"] == pytest.approx(8 * 4 * 60 / 124, abs=1e-3)
    assert plan["semitonos"] == 0 and plan["bpm"] == 124


def test_planear_salta_al_final_si_sobra_musica():
    an_a, an_b = analisis(120, "8A"), analisis(124, "8A")
    db_a, _ = M.compases_de(an_a, 4)
    plan = M.planear(an_a, an_b, _actividad(db_a, (8,)))
    tipos = [t["tipo"] for t in plan["tramos"]]
    assert tipos == ["entrada", "voz", "salida"]
    voz, salida = plan["tramos"][1], plan["tramos"][2]
    assert salida["b0"] > voz["b1"] + 1.0          # salto en B, de inicio de frase a inicio de salida
    assert plan["duracion"] < an_b["duracion"] - 30


def test_planear_mas_voz_que_musica_recorta():
    an_a = analisis(120, "8A", compases=120, rompe=(60, 64))
    an_b = analisis(124, "8A", compases=40, rompe=(16, 20))
    db_a, _ = M.compases_de(an_a, 4)
    plan = M.planear(an_a, an_b, _actividad(db_a, range(8, 104, 8)))
    huecos = [t for t in plan["tramos"] if t["voz"]]
    assert 1 <= len(huecos) <= 3


def test_planear_errores():
    an_a, an_b = analisis(120, "8A"), analisis(124, "8A")
    db_a, _ = M.compases_de(an_a, 4)
    with pytest.raises(M.ErrorMashup, match="voz"):
        M.planear(an_a, an_b, [0.0] * (len(db_a) - 1))
    with pytest.raises(M.ErrorMashup, match="tempo"):
        M.planear(an_a, analisis(150, "8A"), _actividad(db_a, (8,)))
    with pytest.raises(M.ErrorMashup, match="compás"):
        M.planear(dict(an_a, rejilla=[], bpm=120, sin_fase=True), an_b, [])


def test_planear_voz_a_medio_tiempo():
    an_a, an_b = analisis(64, "8A", compases=40, rompe=(16, 20)), analisis(126, "8A")
    par = M.puntuar_par(an_a, an_b)
    assert par["tempo"]["pulsos_por_compas"] == 2
    db_a, _ = M.compases_de(an_a, 2)
    plan = M.planear(an_a, an_b, _actividad(db_a, (16, 24)), par)
    v = [t for t in plan["tramos"] if t["voz"]][0]["voz"]
    assert v["a1"] - v["a0"] == pytest.approx(8 * 2 * 60 / 64, abs=1e-3)      # 8 compases de B = 16 pulsos de A
    assert v["razon"] == pytest.approx(126 / 128, abs=1e-3)


def test_unir_tramos_y_ventana():
    an_a, an_b = analisis(120, "8A"), analisis(124, "8A")
    db_a, _ = M.compases_de(an_a, 4)
    plan = M.planear(an_a, an_b, _actividad(db_a, (8, 16, 32, 40)))
    grupos = M.unir_tramos_de_voz(plan)
    assert grupos == [[1, 2], [3, 4]]              # 8-16 seguidas; 32-40 seguidas (el break de A las corta)
    a, b = M.ventana_previa(plan)
    assert b - a == pytest.approx(20.0) and a == pytest.approx(plan["voz_desde"] - 4.0, abs=1e-3)


# ================================================================ piezas de audio

def test_pista_musica_seguida_y_con_salto():
    tasa = M.TASA
    n = tasa * 40
    inst = np.vstack([np.arange(n, dtype=np.float32) / n] * 2)
    plan = {"duracion": 12.0, "tramos": [
        {"b0": 2.0, "b1": 6.0, "salida": 0.0, "fin": 4.0, "voz": None},
        {"b0": 6.0, "b1": 10.0, "salida": 4.0, "fin": 8.0, "voz": None},
        {"b0": 30.0, "b1": 34.0, "salida": 8.0, "fin": 12.0, "voz": None}]}
    out = M.pista_musica(plan, inst)
    assert out.shape == (2, 12 * tasa)
    # los dos primeros tramos son la música tal cual (sin costura)
    assert np.allclose(out[0, :int(7.9 * tasa)], inst[0, 2 * tasa:2 * tasa + int(7.9 * tasa)], atol=1e-6)
    # después del salto, el tramo de 30 s
    assert out[0, int(8.5 * tasa)] == pytest.approx(inst[0, int(30.5 * tasa)], abs=1e-6)
    # el fundido del salto es de potencia constante y corto
    h = int(round(M.FUNDIDO_UNION * tasa / 2))
    assert np.allclose(out[0, :8 * tasa - h], inst[0, 2 * tasa:10 * tasa - h], atol=1e-6)


def test_esquivar_medios():
    tasa = M.TASA
    t = np.arange(tasa * 2) / tasa
    grave = np.sin(2 * np.pi * 60 * t)
    medio = np.sin(2 * np.pi * 1000 * t)
    x = np.vstack([grave + medio] * 2).astype(np.float32)
    igual = M.esquivar_medios(x, np.ones(x.shape[1], np.float32))
    assert np.abs(igual - x).max() < 1e-4                   # sin esquivar, sale igual (bandas que suman exacto)
    bajo = M.esquivar_medios(x, np.full(x.shape[1], 0.5, np.float32))

    def amp(y, f):
        e = np.abs(np.fft.rfft(y[0] * np.hanning(len(y[0]))))
        return e[int(round(f * len(y[0]) / tasa))]
    assert amp(bajo, 1000) / amp(x, 1000) == pytest.approx(0.5, abs=0.06)       # los medios bajan
    assert amp(bajo, 60) / amp(x, 60) == pytest.approx(1.0, abs=0.03)          # los graves no


def test_curva_esquive():
    tasa = M.TASA
    assert np.all(M.curva_esquive(np.zeros((2, tasa), np.float32)) == 1.0)
    v = np.zeros((2, tasa * 3), np.float32)
    v[:, tasa:2 * tasa] = 0.5 * np.sin(2 * np.pi * 300 * np.arange(tasa) / tasa)
    g = M.curva_esquive(v)
    assert g[int(1.5 * tasa)] == pytest.approx(10 ** (-M.DUCK_DB / 20), abs=0.03)
    assert g[int(0.5 * tasa)] == pytest.approx(1.0)
    assert g[int(2.02 * tasa)] < g[int(2.8 * tasa)] <= 1.0            # suelta despacio


def test_nivelar_voz():
    tasa = M.TASA
    t = np.arange(tasa * 2) / tasa
    voz = np.zeros((2, len(t)), np.float32)
    voz[:, tasa:] = 0.05 * np.sin(2 * np.pi * 400 * t[tasa:])
    musica = np.vstack([0.2 * np.sin(2 * np.pi * 100 * t)] * 2).astype(np.float32)
    g = M.nivelar_voz(voz, musica)
    assert 20 * np.log10(g * 0.05 / 0.2) == pytest.approx(M.VOZ_SOBRE_MUSICA_DB, abs=0.2)


def test_nombres_y_carpeta(tmp_path):
    par = {"a": {"titulo": 'Uno: "dos"/tres?'}, "b": {"titulo": "Cuatro"}}
    nombre = M.nombre_archivo(par)
    assert nombre == "Uno dos tres × Cuatro (mashup)"
    r1 = M.ruta_libre(tmp_path, nombre)
    (tmp_path / f"{nombre}.flac").write_bytes(b"x")
    r2 = M.ruta_libre(tmp_path, nombre)
    assert r1.name == nombre and r2.name == f"{nombre} (2)"
    assert M.carpeta_mashups({"carpeta": str(tmp_path)}) == tmp_path / "Mashups"


class _Col:
    def __init__(self):
        self.datos = {}

    def estado(self, k, defecto=None):
        return self.datos.get(k, defecto)

    def guardar_estado(self, k, v):
        self.datos[k] = v


def test_voces_guardadas():
    col = _Col()
    M.guardar_voz(col, "a", 0.62, "partes")
    M.guardar_voz(col, "a", 0.30, "trozo")         # una estimación rápida no pisa lo medido entero
    M.guardar_voz(col, "b", 0.40, "trozo")
    M.guardar_voz(col, "b", 0.55, "partes")
    assert M.leer_voces(col) == {"a": 0.62, "b": 0.55}
    M.anotar_hecho(col, {"archivo": "x.flac", "titulo": "X"})
    M.anotar_hecho(col, {"archivo": "x.flac", "titulo": "X2"})
    assert [h["titulo"] for h in M.leer_hechos(col)] == ["X2"]


@needs_ffmpeg
def test_estirar_tiempo_y_tono():
    tasa = M.TASA
    t = np.arange(int(tasa * 3)) / tasa
    x = np.vstack([0.3 * np.sin(2 * np.pi * 440 * t)] * 2).astype(np.float32)
    y = M.estirar(x, 1.05, 0)
    assert y.shape[1] / tasa == pytest.approx(3 / 1.05, abs=0.02)
    import senales_mashup as SM
    assert SM.frecuencia_dominante(y, 1.0, 2.0) == pytest.approx(440.0, rel=0.005)      # medio semitono = 3 %
    z = M.estirar(x, 1.0, 2)
    assert SM.frecuencia_dominante(z, 1.0, 2.0) == pytest.approx(440.0 * 2 ** (2 / 12), rel=0.005)


@needs_ffmpeg
@pytest.mark.parametrize("f0", [196.0, 220.0, 330.0, 440.0])
def test_nota_larga_no_se_desafina(f0):
    """Una nota quieta de 3 s estirada un 3 % no cambia de altura (sin «smoothing» de rubberband, 220 Hz salía a
    214 Hz: un cuarto de tono). Se cuentan los cruces por cero: la altura real, no un pico del espectro."""
    tasa = M.TASA
    t = np.arange(int(tasa * 4)) / tasa
    x = np.vstack([0.3 * np.sin(2 * np.pi * f0 * t)] * 2).astype(np.float32)
    y = M.estirar(x, 1.0333, 0)
    m = y[0, tasa:3 * tasa]
    cruces = np.sum((m[:-1] < 0) & (m[1:] >= 0)) / 2.0
    assert cruces == pytest.approx(f0, rel=0.006)


# ================================================================ de punta a punta (separación real + ffmpeg)

@pytest.fixture(scope="module")
def material(tmp_path_factory):
    import senales_mashup as SM
    from descargador import analisis_audio as aa
    d = tmp_path_factory.mktemp("mashup")
    antes = os.environ.get("APPDATA")
    os.environ["APPDATA"] = str(d / "appdata")
    xa, va = SM.cancion(120.0, 9, "menor", voz=True, estilo="a")
    canciones = {"a": (xa, va)}
    for tb in (9, 11):                             # La menor (misma) y Si menor (hay que subir la voz 2 semitonos)
        canciones[f"b{tb}"] = SM.cancion(124.0, tb, "menor", voz=False, estilo="b", desfase=0.45, semilla=11)
    salida = {}
    for k, (x, v) in canciones.items():
        ruta = d / f"{k}.wav"
        SM.escribir_wav(ruta, x)
        an = aa.analizar_fuente({"archivo": str(ruta)}, M._ffmpeg())
        salida[k] = {"ruta": str(ruta), "verdad": v, "an": an,
                     "pista": {"clave": k, "archivo": str(ruta), "titulo": f"Canción {k.upper()}",
                               "artista": "Sintética", "duracion": x.shape[1] / SM.TASA}}
    yield d, salida
    if antes is None:
        os.environ.pop("APPDATA", None)
    else:
        os.environ["APPDATA"] = antes


def _leer_todo(ruta):
    r = subprocess.run([M._ffmpeg(), "-loglevel", "error", "-i", str(ruta), "-f", "f32le", "-ac", "2", "-"],
                       capture_output=True)
    return np.frombuffer(r.stdout, np.float32).reshape(-1, 2).T


@needs_ffmpeg
@pytest.mark.parametrize("b, semitonos", [("b9", 0), ("b11", 2)])
def test_mashup_de_punta_a_punta(material, b, semitonos):
    import senales_mashup as SM
    from descargador import analisis_audio as aa
    d, m = material
    A, B = m["a"], m[b]
    assert A["an"]["bpm"] == pytest.approx(120, abs=0.5) and B["an"]["bpm"] == pytest.approx(124, abs=0.5)
    par = M.puntuar_par(A["an"], B["an"])
    assert par["valido"] and par["tono"]["semitonos"] == semitonos
    avisos = []
    res = M.crear(A["pista"], B["pista"], A["an"], B["an"], par, carpeta=d / "Mashups", base_cache=d / "cache",
                  progreso=lambda f, t: avisos.append(f), control=True)
    plan = res["plan"]
    assert avisos and avisos[-1] == pytest.approx(1.0) and all(0 <= f <= 1.0 for f in avisos)
    assert plan["frases_voz"] == 4                       # cuerpo y subida de A (el break no tiene voz)
    assert os.path.exists(res["archivos"]["flac"]) and os.path.exists(res["archivos"]["mp3"])

    # alineación: el ataque de la voz en cada inicio de compás, sobre el compás real de B
    errores = np.array(SM.errores_alineacion(plan, res["control"]["voz"], A["verdad"], B["verdad"]))
    print(f"\n[{b}] alineación (ms): media {np.nanmean(errores):.2f}, peor {np.nanmax(np.abs(errores)):.2f}, "
          f"{np.sum(np.isfinite(errores))} compases")
    assert np.isfinite(errores).sum() >= 28
    assert np.nanmax(np.abs(errores)) <= 15.0
    assert abs(np.nanmean(errores)) <= 8.0

    # tono: igual, o transpuesto justo lo pedido, en TODAS las notas cantadas del resultado
    voz = res["control"]["voz"]
    errores_tono = []
    for tr in [t for t in plan["tramos"] if t["voz"]]:
        a0, a1, r = tr["voz"]["a0"], tr["voz"]["a1"], tr["voz"]["razon"]
        for t0, dur, hz in A["verdad"]["voz"]:
            if a0 - 1e-3 <= t0 and t0 + dur <= a1:
                t_out = tr["salida"] + (t0 - a0) / r
                esperado = hz * 2 ** (semitonos / 12)
                f = SM.altura_autocorrelacion(voz, t_out + 0.12, t_out + dur / r - 0.1, esperado)
                errores_tono.append((f / esperado - 1) * 100)
    e = np.array(errores_tono)
    print(f"[{b}] tono: {len(e)} notas, error medio {e.mean():+.3f} %, peor {e[np.argmax(np.abs(e))]:+.3f} %")
    assert len(e) >= 60
    assert abs(e.mean()) < 0.2                # nada desafinado en conjunto
    assert np.abs(e).max() < 0.7              # y ninguna nota a más de ~12 centésimas de semitono

    # tempo del resultado = el de B
    an_o = aa.analizar_fuente({"archivo": res["archivos"]["flac"]}, M._ffmpeg())
    assert an_o["bpm"] == pytest.approx(124.0, abs=0.5)

    # sin recortes y con el volumen pedido
    print(f"[{b}] {res['lufs']:.1f} LUFS, pico real {res['pico_dbtp']:.2f} dBTP, ganancia de la voz "
          f"{res['ganancia_voz']:.2f}")
    assert res["lufs"] == pytest.approx(M.OBJETIVO_LUFS, abs=1.0)
    assert res["pico_dbtp"] <= -0.5
    for fmt in ("flac", "mp3"):
        x = _leer_todo(res["archivos"][fmt])
        assert np.abs(x).max() < 0.999
        assert x.shape[1] / M.TASA == pytest.approx(plan["duracion"], abs=0.1)
    lufs_mp3, pico_mp3 = M.medir_sonoridad(res["archivos"]["mp3"])
    assert lufs_mp3 == pytest.approx(res["lufs"], abs=0.3) and pico_mp3 <= 0.0

    # la prueba de 20 s
    prev = M.crear(A["pista"], B["pista"], A["an"], B["an"], par, base_cache=d / "cache", previa=True)
    assert prev["duracion"] == pytest.approx(20.0, abs=0.05)
    assert set(prev["archivos"]) == {"mp3"}
    assert prev["ventana"][0] == pytest.approx(plan["voz_desde"] - 4.0, abs=0.01)


@needs_ffmpeg
def test_mashup_cancelar(material):
    d, m = material
    A, B = m["a"], m["b9"]
    hecho = threading.Event()
    res = {}
    carpeta = d / "cancelado"

    def fin(r, e):
        res["r"], res["e"] = r, e
        hecho.set()
    t = M.Tarea(al_terminar=fin, pista_a=dict(A["pista"], clave="a-otra"), pista_b=dict(B["pista"], clave="b-otra"),
                an_a=A["an"], an_b=B["an"], carpeta=carpeta, base_cache=d / "cache_cancelar").empezar()
    t.cancelar()
    assert hecho.wait(60)
    assert res["r"] is None and isinstance(res["e"], M.Cancelado)
    assert not carpeta.exists() or not any(carpeta.iterdir())
    assert not any((d / "cache_cancelar").rglob("*.flac")) if (d / "cache_cancelar").exists() else True
