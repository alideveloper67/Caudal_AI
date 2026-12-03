# -*- coding: utf-8 -*-
"""Pronunciación de la letra (romanización): coreano exacto por cálculo, cirílico y kana por tabla, y lo que
pone el traductor (sin internet: se finge su respuesta)."""

import pytest

from descargador import pronunciacion as P
from descargador import traductor


# ------------------------------------------------------------------ coreano: romanización revisada

@pytest.mark.parametrize("hangul, latin", [
    ("한국어", "hangugeo"),          # la final pasa a la sílaba que empieza en vocal
    ("사랑해", "saranghae"),
    ("감사합니다", "gamsahamnida"),  # ㅂ + ㄴ → m
    ("안녕하세요", "annyeonghaseyo"),
    ("신라", "silla"),               # ㄴ + ㄹ → ll
    ("설날", "seollal"),             # ㄹ + ㄴ → ll
    ("종로", "jongno"),              # ㅇ + ㄹ → n
    ("심리", "simni"),
    ("독립", "dongnip"),             # ㄱ + ㄹ → ng n
    ("협력", "hyeomnyeok"),
    ("국물", "gungmul"),
    ("백마", "baengma"),
    ("좋다", "jota"),                # la hache aspira a la siguiente
    ("많다", "manta"),
    ("놓는", "nonneun"),
    ("축하", "chuka"),
    ("같이", "gachi"),               # palatal
    ("굳이", "guji"),
    ("읽어", "ilgeo"),               # finales dobles
    ("없어", "eopseo"),
    ("많아", "mana"),
    ("닭", "dak"),
    ("여덟", "yeodeol"),
    ("학교", "hakgyo"),              # las tensas no se escriben
    ("전화", "jeonhwa"),
    ("의사", "uisa"),
    ("서울", "seoul"),
])
def test_hangul_romanizacion_revisada(hangul, latin):
    assert P.hangul_a_latin(hangul) == latin


def test_descomposicion_de_silabas():
    assert P.silaba_hangul("한") == ("ㅎ", "a", "ㄴ")
    assert P.silaba_hangul("가") == ("ㄱ", "a", "")
    assert P.silaba_hangul("힣") == ("ㅎ", "i", "ㅎ")          # la última sílaba del bloque
    assert P.silaba_hangul("a") is None


def test_los_cambios_no_cruzan_espacios_y_lo_latino_queda():
    assert P.hangul_a_latin("Baby 사랑해요 너를") == "Baby saranghaeyo neoreul"
    assert P.hangul_a_latin("밥 먹어") == "bap meogeo"         # «밥» no se une a «먹»


def test_cirilico():
    assert P.cirilico_a_latin("Привет, Мир!") == "Privet, Mir!"
    assert P.cirilico_a_latin("щука ёжик") == "shchuka yozhik"
    assert P.cirilico_a_latin("Україна") == "Ukrayina"


def test_kana_hepburn():
    assert P.kana_a_latin("きって") == "kitte"
    assert P.kana_a_latin("ちょっと") == "chotto"
    assert P.kana_a_latin("ラーメン") == "raamen"
    assert P.kana_a_latin("しんや") == "shin'ya"
    assert P.kana_a_latin("パーティー") == "paatii"


def test_que_necesita_y_que_se_hace_aqui():
    assert not P.necesita("Hello my love") and not P.necesita("Corazón")
    assert P.necesita("사랑") and P.local_exacta("사랑")
    assert P.necesita("Привет") and P.local_exacta("Привет")
    assert P.necesita("君の名は") and not P.local_exacta("君の名は")   # el kanji lo lee el traductor
    assert P.romanizar_local("Hello") == ""


# ------------------------------------------------------------------ traductor: pronunciación de la letra

def _limpiar():
    traductor._CACHE_PRON.clear()
    traductor._CACHE_PALABRAS.clear()


def test_pronunciar_mezcla_local_y_remoto(monkeypatch):
    _limpiar()
    pedidos = []

    def falso(texto, destino="es"):
        pedidos.append(texto)
        return "x", "\n".join({"君の名は": "Kimi no na wa", "我爱你": "Wǒ ài nǐ"}[l] for l in texto.split("\n")), "ja"
    monkeypatch.setattr(traductor, "_google_rm", falso)
    r = traductor.pronunciar("a", ["사랑해", "Hello", "君の名は", "Привет", "我爱你"])
    assert r == ["saranghae", "", "Kimi no na wa", "Privet", "Wǒ ài nǐ"]
    assert pedidos == ["君の名は\n我爱你"]                       # el coreano y el ruso no salen a internet
    assert traductor.pronunciar("a", ["otra"]) == r                # guardado


def test_pronunciar_sin_red_usa_las_tablas_y_no_guarda(monkeypatch):
    _limpiar()

    def roto(*_a, **_k):
        raise RuntimeError("sin red")
    monkeypatch.setattr(traductor, "_google_rm", roto)
    r = traductor.pronunciar("b", ["きって", "君の名は", "사랑"])
    assert r == ["kitte", "", "sarang"]
    assert "b" not in traductor._CACHE_PRON


def test_pronunciar_si_google_junta_lineas(monkeypatch):
    _limpiar()

    romaji = {"君": "kimi", "愛": "ai"}

    def falso(texto, destino="es"):
        # junta las líneas en una: hay que pedirlas una por una
        return "x", " ".join(romaji[l] for l in texto.split("\n")), "ja"
    monkeypatch.setattr(traductor, "_google_rm", falso)
    assert traductor.pronunciar("c", ["君", "愛"]) == ["kimi", "ai"]


def test_lee_la_pronunciacion_de_google():
    d = [[["te amo", "사랑해", None, None, 10], [None, None, None, "salanghae"]], None, "ko"]
    assert traductor.leer_romanizacion(d) == "salanghae"
    assert traductor.leer_google(d) == ("te amo", "ko")
    assert traductor.leer_romanizacion([[["hola", "hello"]], None, "en"]) == ""


def test_palabra_suelta(monkeypatch):
    _limpiar()
    monkeypatch.setattr(traductor, "_google_rm", lambda t, d="es": ("amor", "salang", "ko"))
    r = traductor.traducir_palabra("¡사랑,")
    # el coreano se pronuncia con la norma (no con la de Google, que escribe «salang»)
    assert r == {"palabra": "사랑", "pronunciacion": "sarang", "significado": "amor", "idioma": "ko"}
    monkeypatch.setattr(traductor, "_google_rm", lambda *a, **k: pytest.fail("ya estaba guardada"))
    assert traductor.traducir_palabra("사랑")["significado"] == "amor"


def test_palabra_sin_red(monkeypatch):
    _limpiar()

    def roto(*_a, **_k):
        raise RuntimeError("sin red")
    monkeypatch.setattr(traductor, "_google_rm", roto)
    monkeypatch.setattr(traductor, "_mymemory", roto)
    assert traductor.traducir_palabra("love") is None
    assert traductor.traducir_palabra("...") is None


def test_palabra_que_no_se_traduce(monkeypatch):
    _limpiar()
    monkeypatch.setattr(traductor, "_google_rm", lambda t, d="es": ("Maria", "", "en"))
    r = traductor.traducir_palabra("Maria")
    assert r["significado"] == "" and r["pronunciacion"] == ""
