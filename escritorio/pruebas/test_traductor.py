# -*- coding: utf-8 -*-
"""Traduccion de letras, sin salir a internet."""

import pytest

from descargador import traductor


def _limpiar():
    traductor._CACHE.clear()


def test_reparte_por_lineas(monkeypatch):
    _limpiar()
    monkeypatch.setattr(traductor, "_google", lambda t, d: (t.replace("love", "amor").replace("night", "noche"), "en"))
    r = traductor.traducir("a", ["my love", "", "the night"])
    assert r == ["my amor", "", "the noche"]


def test_ya_en_espanol(monkeypatch):
    _limpiar()
    monkeypatch.setattr(traductor, "_google", lambda t, d: (t, "es"))
    assert traductor.traducir("b", ["te quiero"]) == traductor.MISMO_IDIOMA


def test_si_google_falla_usa_mymemory(monkeypatch):
    _limpiar()

    def roto(t, d):
        raise RuntimeError("429")

    monkeypatch.setattr(traductor, "_google", roto)
    monkeypatch.setattr(traductor, "_mymemory", lambda t, d: ("hola", "en"))
    assert traductor.traducir("c", ["hello"]) == ["hola"]


def test_sin_red_no_se_guarda(monkeypatch):
    _limpiar()

    def roto(t, d):
        raise RuntimeError("sin red")

    monkeypatch.setattr(traductor, "_google", roto)
    monkeypatch.setattr(traductor, "_mymemory", roto)
    assert traductor.traducir("d", ["hello"]) is None
    assert not traductor._CACHE


def test_lee_respuesta_de_google():
    d = [[["Siempre te amaré\n", "I will always love you\n"], ["Adiós", "Goodbye"]], None, "en"]
    assert traductor.leer_google(d) == ("Siempre te amaré\nAdiós", "en")


# ------------------------------------------------------------------ guardada en el disco y a qué idioma

def test_lo_traducido_se_guarda_y_se_ve_sin_conexion(monkeypatch):
    _limpiar()
    monkeypatch.setattr(traductor, "_google", lambda t, d: (t.replace("love", "amor"), "en"))
    assert traductor.traducir("k", ["my love", "baby"]) == ["my amor", ""]
    ruta = traductor._GUARDADAS["ruta"]
    import json
    with open(ruta, encoding="utf-8") as f:
        d = json.load(f)
    assert d["v"] == 1 and d["letras"]["k|es"] == {"h": traductor.huella(["my love", "baby"]), "i": "en",
                                                    "l": ["my amor", ""]}
    # otro día, sin internet: sale del disco
    _limpiar()
    traductor._GUARDADAS["datos"] = None

    def roto(t, d):
        raise RuntimeError("sin red")
    monkeypatch.setattr(traductor, "_google", roto)
    monkeypatch.setattr(traductor, "_mymemory", roto)
    assert traductor.traducir("k", ["my love", "baby"]) == ["my amor", ""]
    # si la letra cambió, la guardada no sirve
    _limpiar()
    assert traductor.traducir("k", ["my love", "otra"]) is None
    assert traductor.cuantas_guardadas() == 1
    traductor.borrar_guardadas()
    assert traductor.cuantas_guardadas() == 0


def test_ya_en_ese_idioma_tambien_se_guarda(monkeypatch):
    _limpiar()
    monkeypatch.setattr(traductor, "_google", lambda t, d: (t, "es"))
    assert traductor.traducir("m", ["te quiero"]) == traductor.MISMO_IDIOMA
    _limpiar()
    monkeypatch.setattr(traductor, "_google", lambda t, d: pytest.fail("ya estaba guardada"))
    assert traductor.traducir("m", ["te quiero"]) == traductor.MISMO_IDIOMA


def test_se_traduce_al_idioma_elegido_o_al_de_la_pc(monkeypatch):
    _limpiar()
    pedidos = []
    monkeypatch.setattr(traductor, "_google", lambda t, d: (pedidos.append(d) or "x", "ko"))
    traductor.traducir("n", ["사랑"])
    traductor.traducir("n", ["사랑"], "en")
    assert pedidos == ["es", "en"]
    assert traductor.destino_de({"letra_traducir_a": "pt"}) == "pt"
    assert traductor.destino_de({"letra_traducir_a": ""}) == "es"
    assert traductor.destino_de({}) == "es"


def test_el_chino_en_el_destino_no_se_confunde_con_mismo_idioma(monkeypatch):
    _limpiar()
    monkeypatch.setattr(traductor, "_google", lambda t, d: ("你好", "zh-CN"))
    assert traductor.traducir("o", ["你好"], "zh-CN") == traductor.MISMO_IDIOMA


def test_normalizar_idioma():
    assert traductor.normalizar_idioma("es_PE") == "es"
    assert traductor.normalizar_idioma("en-US") == "en"
    assert traductor.normalizar_idioma("zh_TW") == "zh-TW"
    assert traductor.normalizar_idioma("zh_CN") == "zh-CN"
    assert traductor.normalizar_idioma("iw_IL") == "he"
    assert traductor.normalizar_idioma("") == "es" and traductor.normalizar_idioma("C") == "es"
    assert traductor.normalizar_idioma("Spanish_Peru.1252") == "es"


def test_la_huella_es_la_misma_que_en_el_telefono():
    # mismo valor que app/test/traducciones_guardadas_test.dart
    assert traductor.huella(["Hello", " world ", ""]) == "8cc66ba9-3"
