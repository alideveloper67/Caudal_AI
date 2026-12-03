# -*- coding: utf-8 -*-
"""Listas inteligentes: las reglas, el orden, el límite y lo que se lee de la colección (sin red)."""

import os
import sys
import time

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import listas_inteligentes as LI  # noqa: E402

AHORA = 1_800_000_000.0
DIA = 86400


def _r(**k):
    base = {"clave": "yt:x", "titulo": "Canción", "artista": "Artista", "me_gusta": False, "descargada": False,
            "genero": "", "animo": "", "bpm": None, "tonalidad": None, "energia": None, "reproducciones": 0,
            "ultima_escucha": None, "agregada": None, "duracion": 200, "fuente": "youtube"}
    base.update(k)
    return base


def test_ejemplo_del_pedido_bpm_sin_escuchar_y_me_gusta():
    d = {"modo": "todas", "reglas": [
        {"campo": "bpm", "op": "entre", "valor": [120, 128]},
        {"campo": "ultima_escucha", "op": "hace_mas", "valor": 30},
        {"campo": "me_gusta", "op": "es", "valor": True}]}
    assert LI.coincide(d, _r(bpm=124, me_gusta=True, ultima_escucha=AHORA - 40 * DIA), AHORA)
    assert LI.coincide(d, _r(bpm=120, me_gusta=True, ultima_escucha=None), AHORA)      # nunca: cuenta
    assert not LI.coincide(d, _r(bpm=124, me_gusta=True, ultima_escucha=AHORA - 3 * DIA), AHORA)
    assert not LI.coincide(d, _r(bpm=130, me_gusta=True), AHORA)
    assert not LI.coincide(d, _r(bpm=124, me_gusta=False), AHORA)
    assert not LI.coincide(d, _r(bpm=None, me_gusta=True), AHORA)                       # sin medir: no


def test_modo_alguna():
    d = {"modo": "alguna", "reglas": [{"campo": "genero", "op": "es", "valor": "salsa"},
                                      {"campo": "artista", "op": "contiene", "valor": "fonsi"}]}
    assert LI.coincide(d, _r(genero="salsa"), AHORA)
    assert LI.coincide(d, _r(artista="Luis Fonsi"), AHORA)
    assert not LI.coincide(d, _r(genero="rock", artista="Queen"), AHORA)


@pytest.mark.parametrize("regla,rasgos,esperado", [
    ({"campo": "artista", "op": "contiene", "valor": "BAD"}, {"artista": "Bad Bunny"}, True),
    ({"campo": "artista", "op": "no_contiene", "valor": "bad"}, {"artista": "Bad Bunny"}, False),
    ({"campo": "artista", "op": "es", "valor": "queen"}, {"artista": "Queen"}, True),
    ({"campo": "titulo", "op": "contiene", "valor": "cancion"}, {"titulo": "Canción triste"}, True),
    ({"campo": "genero", "op": "no_es", "valor": "urbano"}, {"genero": ""}, True),
    ({"campo": "animo", "op": "es", "valor": "triste"}, {"animo": "triste"}, True),
    ({"campo": "energia", "op": "menor", "valor": 40}, {"energia": 0.3}, True),
    ({"campo": "energia", "op": "mayor", "valor": 40}, {"energia": 0.3}, False),
    ({"campo": "energia", "op": "mayor", "valor": 40}, {"energia": None}, False),
    ({"campo": "reproducciones", "op": "mayor", "valor": 5}, {"reproducciones": 6}, True),
    ({"campo": "reproducciones", "op": "menor", "valor": 1}, {"reproducciones": 0}, True),
    ({"campo": "duracion", "op": "entre", "valor": [3, 4]}, {"duracion": 200}, True),
    ({"campo": "duracion", "op": "entre", "valor": "4-3"}, {"duracion": 260}, False),
    ({"campo": "agregada", "op": "hace_menos", "valor": 7}, {"agregada": AHORA - 2 * DIA}, True),
    ({"campo": "agregada", "op": "hace_menos", "valor": 7}, {"agregada": None}, False),
    ({"campo": "ultima_escucha", "op": "nunca", "valor": None}, {"ultima_escucha": None}, True),
    ({"campo": "fuente", "op": "es", "valor": "archivo"}, {"fuente": "archivo"}, True),
    ({"campo": "descargada", "op": "es", "valor": False}, {"descargada": False}, True),
    ({"campo": "tonalidad", "op": "es", "valor": "8a"}, {"tonalidad": "8A"}, True),
    ({"campo": "bpm", "op": "entre", "valor": [100, 90]}, {"bpm": 95}, True),
])
def test_cada_operador(regla, rasgos, esperado):
    assert LI.cumple(regla, _r(**rasgos), AHORA) is esperado


def test_regla_a_medio_escribir_no_filtra():
    assert LI.cumple({"campo": "bpm", "op": "entre", "valor": ["", None]}, _r(), AHORA)
    assert LI.coincide({"reglas": [{"campo": "bpm", "op": "mayor", "valor": "abc"}]}, _r(), AHORA)


def test_orden_limite_y_desconocidos_al_final():
    pares = [({"clave": str(i)}, _r(clave=str(i), bpm=b, titulo=t))
             for i, (b, t) in enumerate([(128, "b"), (None, "a"), (90, "c"), (110, "d")])]
    d = {"reglas": [], "orden": {"campo": "bpm", "sentido": "asc"}, "limite": 3}
    assert [p["clave"] for p, _ in LI.evaluar(d, pares, AHORA)] == ["2", "3", "0"]
    d["orden"] = {"campo": "bpm", "sentido": "desc"}
    d["limite"] = 0
    assert [p["clave"] for p, _ in LI.evaluar(d, pares, AHORA)] == ["0", "3", "2", "1"]
    d["orden"] = {"campo": "titulo", "sentido": "asc"}
    assert [p["clave"] for p, _ in LI.evaluar(d, pares, AHORA)] == ["1", "0", "2", "3"]
    d["orden"] = {"campo": "azar"}
    assert sorted(p["clave"] for p, _ in LI.evaluar(d, pares, AHORA)) == ["0", "1", "2", "3"]
    assert LI.contar({"reglas": [{"campo": "bpm", "op": "mayor", "valor": 100}]}, pares, AHORA) == 2


def test_describir():
    d = {"modo": "todas", "reglas": [{"campo": "bpm", "op": "entre", "valor": [120, 128]},
                                     {"campo": "me_gusta", "op": "es", "valor": True},
                                     {"campo": "ultima_escucha", "op": "hace_mas", "valor": 30}]}
    assert LI.describir(d) == "Tempo (BPM) entre 120 y 128 · Me gusta: sí · Última escucha hace más de 30 días"
    assert LI.describir({"reglas": []}) == "Todas tus canciones"


def test_guardar_leer_borrar_y_evaluar_con_la_coleccion(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    from descargador.coleccion import Coleccion
    from descargador import analisis_audio
    col = Coleccion(tmp_path / "h.db")
    pistas = [{"tipo": "pista", "clave": f"yt:v{i:010d}", "video_id": f"v{i:010d}", "titulo": f"Tema {i}",
               "artista": "Grupo 5" if i % 2 else "Queen", "duracion": 180 + i} for i in range(6)]
    for p in pistas[:4]:
        col.alternar_me_gusta(p)
    lid = col.crear_lista("Mía")
    col.agregar_a_lista(lid, pistas[3:])
    analisis_audio.guardar_analisis(col, pistas[0], {"bpm": 124.0, "energia": 0.8})
    analisis_audio.guardar_analisis(col, pistas[1], {"bpm": 90.0, "energia": 0.3})
    col.registrar_escucha(pistas[0])
    d = LI.nueva("Para entrenar")
    d["reglas"] = [{"campo": "bpm", "op": "entre", "valor": [120, 128]},
                   {"campo": "me_gusta", "op": "es", "valor": True}]
    LI.guardar(col, d)
    assert LI.una(col, d["id"])["nombre"] == "Para entrenar"
    assert [p["clave"] for p in LI.pistas_de(col, d)] == [pistas[0]["clave"]]
    d2 = dict(d, reglas=[{"campo": "genero", "op": "es", "valor": "cumbia"}])
    LI.guardar(col, d2)
    assert len(LI.todas(col)) == 1
    assert {p["clave"] for p in LI.pistas_de(col, d2)} == {pistas[i]["clave"] for i in (1, 3, 5)}
    d3 = dict(d, reglas=[{"campo": "reproducciones", "op": "menor", "valor": 1}])
    assert len(LI.pistas_de(col, d3)) == 5                 # las 6 tuyas menos la escuchada
    with pytest.raises(ValueError):
        LI.guardar(col, dict(d, nombre="  "))
    LI.borrar(col, d["id"])
    assert LI.todas(col) == []


def test_ejemplos_son_validos():
    for _nombre, _modo, reglas in LI.ejemplos():
        assert all(LI.regla_valida(r) for r in reglas)


def test_cada_campo_tiene_operadores_y_opciones():
    for campo, (_t, tipo) in LI.CAMPOS.items():
        assert LI.OPERADORES[tipo]
        if tipo == "opcion":
            assert LI.opciones_de(campo)
    assert time.time() > 0
