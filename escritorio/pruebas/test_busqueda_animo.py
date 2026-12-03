# -*- coding: utf-8 -*-
"""Buscar por ánimo: lo que se entiende de frases en español (con negaciones e intensidad) y cómo
se ordena tu biblioteca."""

import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import busqueda_animo as BA  # noqa: E402


def test_ejemplo_del_pedido():
    o = BA.entender("noche lluviosa, triste pero no lenta")
    assert o.explicacion() == "triste · energía media · 95–115 BPM"
    assert o.bpm == (95, 115)
    assert "triste" in o.animos
    assert o.etiquetas == ["de noche", "lluviosa", "triste", "no lenta"]


@pytest.mark.parametrize("frase,bpm_min,bpm_max", [
    ("algo para correr", 140, 180),
    ("rápida y con mucha energía", 120, 180),
    ("lenta", 55, 95),
    ("tempo medio", 95, 120),
    ("para el gimnasio", 118, 150),
    ("nada movido para dormir", 50, 85),
    ("chill", 60, 105),
])
def test_tempo(frase, bpm_min, bpm_max):
    o = BA.entender(frase)
    assert o.bpm is not None
    assert o.bpm[0] == pytest.approx(bpm_min, abs=0.6) and o.bpm[1] == pytest.approx(bpm_max, abs=0.6), o.bpm


@pytest.mark.parametrize("frase,texto", [
    ("muy tranquila", "energía baja"),
    ("rock intenso", "energía alta"),
    ("fiesta", "energía alta"),
    ("energía baja pero no triste", "energía baja"),
    ("triste pero no lenta", "energía media"),
    ("para manejar de noche", "energía media"),
])
def test_energia(frase, texto):
    assert texto in BA.entender(frase).explicacion()


@pytest.mark.parametrize("frase,animo", [
    ("triste", "triste"), ("melancólica", "triste"), ("con despecho", "triste"), ("desamor", "triste"),
    ("feliz", "alegre"), ("buena vibra", "alegre"), ("para perrear", "fiesta"), ("bailable", "fiesta"),
    ("romántica para una cena", "romantica"), ("enamorado", "romantica"), ("día de lluvia", "triste"),
])
def test_animos(frase, animo):
    assert animo in BA.entender(frase).animos


@pytest.mark.parametrize("frase,evitar", [
    ("no quiero nada triste", "triste"),
    ("lenta pero no triste", "triste"),
    ("música para estudiar", "fiesta"),
    ("para dormir", "fiesta"),
    ("sin romance", None),
])
def test_negaciones_de_animo(frase, evitar):
    o = BA.entender(frase)
    if evitar:
        assert evitar in o.evitar_animos and evitar not in o.animos


def test_negacion_solo_alcanza_a_lo_siguiente():
    o = BA.entender("nada movido para dormir")
    assert "no rápida" in o.etiquetas and "para descansar" in o.etiquetas
    assert "no para descansar" not in o.etiquetas


def test_no_lenta_y_no_rapida():
    assert BA.entender("no lenta").bpm == (95, BPM_MAX())
    assert BA.entender("no tan rápida").bpm == (BA.BPM_MIN, 120)


def BPM_MAX():
    return BA.BPM_MAX


def test_generos_buscados_y_evitados():
    o = BA.entender("fiesta sin reggaeton")
    assert o.evitar_generos == {"urbano"} and not o.generos
    o = BA.entender("cumbia para bailar")
    assert o.generos == {"cumbia"} and "fiesta" in o.animos
    o = BA.entender("salsa o bachata")
    assert o.generos == {"salsa", "bachata"}
    assert "sin reguetón" in BA.entender("algo tranquilo sin reguetón").explicacion()


def test_intensidad():
    muy = BA.entender("muy triste")
    normal = BA.entender("triste")
    poco = BA.entender("un poco triste")
    assert muy.animos["triste"] > normal.animos["triste"] > poco.animos["triste"]
    assert muy.bpm[1] < normal.bpm[1] < poco.bpm[1]
    # «algo para correr» no es «un poco»
    assert BA.entender("algo para correr").bpm == BA.entender("para correr").bpm


def test_palabras_cortas_no_casan_dentro_de_otras():
    assert "alegre" not in BA.entender("soledad").animos          # «sol» no está en «soledad»
    assert "triste" in BA.entender("soledad").animos
    assert not BA.entender("rapsodia").generos                    # «rap» no está en «rapsodia»


def test_lo_explicito_manda_sobre_el_contexto():
    # lluvia sugiere lento, pero «rápida» lo pide la persona
    o = BA.entender("lluvia pero rápida")
    assert o.bpm[0] >= 120


def test_frases_sin_nada_que_entender():
    assert BA.entender("asdf qwer").vacio()
    assert BA.entender("").vacio()
    obj, res = BA.buscar("hola qué tal", [])
    assert res == []


def _r(clave, **k):
    base = {"clave": clave, "titulo": clave, "artista": "", "me_gusta": False, "genero": "", "animo": "",
            "bpm": None, "energia": None}
    base.update(k)
    return ({"clave": clave, "titulo": clave}, base)


def test_ordenar_biblioteca():
    pares = [
        _r("triste_lenta", animo="triste", bpm=72, energia=0.2),
        _r("triste_justa", animo="triste", bpm=104, energia=0.45),
        _r("fiesta", animo="fiesta", bpm=124, energia=0.9),
        _r("sin_medir_triste", animo="triste"),
        _r("doble_tempo", animo="triste", bpm=210, energia=0.45),        # 105 medido al doble
    ]
    obj, res = BA.buscar("noche lluviosa, triste pero no lenta", pares, minimo=0.0)
    orden = [p["clave"] for p, _pt, _m in res]
    assert orden[0] == "triste_justa"
    assert orden.index("doble_tempo") < orden.index("triste_lenta")
    assert orden.index("sin_medir_triste") < orden.index("fiesta")
    assert orden[-1] == "fiesta"
    motivos = dict((p["clave"], m) for p, _pt, m in res)
    assert "104 BPM" in motivos["triste_justa"] and "triste" in motivos["triste_justa"]


def test_evitar_genero_baja_la_puntuacion():
    pares = [_r("reguet", genero="urbano", animo="fiesta", bpm=95, energia=0.85),
             _r("cumbia", genero="cumbia", animo="fiesta", bpm=100, energia=0.8)]
    _o, res = BA.buscar("fiesta sin reggaeton", pares, minimo=0.0)
    assert [p["clave"] for p, _pt, _m in res][0] == "cumbia"
    puntos = {p["clave"]: pt for p, pt, _m in res}
    assert puntos["reguet"] < 0.5


def test_pista_nueva_de_internet():
    o = BA.entender("fiesta sin reggaeton")
    assert not BA.encaja_pista_nueva(o, {"titulo": "Tusa", "artista": "Karol G"})
    assert BA.encaja_pista_nueva(o, {"titulo": "Cariñito", "artista": "Los Hijos del Sol"})
    o = BA.entender("no quiero nada triste")
    assert not BA.encaja_pista_nueva(o, {"titulo": "Lágrimas negras", "artista": "x"})


@pytest.mark.parametrize("frase", [
    "mañana soleada alegre", "algo oscuro de madrugada", "para cocinar el domingo", "road trip con amigos",
    "música para concentrarme", "épica para entrenar", "algo romántico pero movido", "tarde de invierno",
    "triste, muy lenta y sin reguetón", "fiesta en la playa", "relajante para meditar",
])
def test_muchas_frases_dan_algo_coherente(frase):
    o = BA.entender(frase)
    assert not o.vacio(), frase
    assert o.explicacion()
    if o.bpm:
        assert BA.BPM_MIN <= o.bpm[0] <= o.bpm[1] <= BA.BPM_MAX
    if o.energia:
        assert 0.0 <= o.energia[0] <= o.energia[1] <= 1.0
