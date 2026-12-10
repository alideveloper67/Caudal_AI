# -*- coding: utf-8 -*-
"""Las listas «para ti» se rehacen cuando cambia tu gusto (escuchas, me gusta, saltos) en vez de quedarse
iguales todo el día; lo que suena no cambia bajo los pies y ante un fallo queda lo de antes.
Mismas reglas que la app (app/test/frescura_gustos_test.dart). Sin red ni ventanas."""

import os
import sys
from datetime import datetime, timedelta

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import frescura_gustos as fg  # noqa: E402
from descargador import mixes as mx  # noqa: E402
from descargador import recomendador as rc  # noqa: E402

MOMENTO = datetime(2026, 12, 9, 18)
HOY = "2026-12-09"
BASE = {"escuchas": 100, "ultima_escucha": 100, "me_gusta": 10, "ultimo_me_gusta": 5000.0, "saltos": 4}


@pytest.fixture(autouse=True)
def aislado(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    fg.en_uso = fg._sin_uso
    yield
    fg.en_uso = fg._sin_uso


def v(base):
    """Video id de 11 caracteres, como los reales."""
    return base.ljust(11, "z")[:11]


def pista(vid, artista):
    return {"tipo": "pista", "clave": f"yt:{vid}", "video_id": vid, "titulo": f"T{vid}", "artista": artista,
            "artistas": [{"id": f"id_{artista}", "nombre": artista}], "duracion": 200,
            "miniatura": f"m{vid}"}


def con(escuchas=0, me_gusta=0, ultimo=5000.0, saltos=0):
    return {"escuchas": BASE["escuchas"] + escuchas, "ultima_escucha": BASE["ultima_escucha"] + escuchas,
            "me_gusta": BASE["me_gusta"] + me_gusta, "ultimo_me_gusta": ultimo, "saltos": BASE["saltos"] + saltos}


def rehacer(ahora, dia=HOY, huella=BASE, hace=timedelta(hours=1)):
    return fg.hay_que_rehacer(dia, huella, fg.ms(MOMENTO - hace), HOY, ahora, MOMENTO)


# ------------------------------------------------------------------ cuándo se rehace

def test_sin_cambios_el_mismo_dia_se_queda():
    assert not rehacer(BASE)


def test_otro_dia_o_sin_huella_se_rehace():
    assert rehacer(BASE, dia="2026-12-08")
    assert rehacer(BASE, huella=None)


def test_escuchas_nuevas_8_si_3_solo_tras_unas_horas():
    assert rehacer(con(escuchas=8))
    assert not rehacer(con(escuchas=3))
    assert rehacer(con(escuchas=3), hace=timedelta(hours=4))


def test_un_me_gusta_nuevo_o_quitado_rehace():
    assert rehacer(con(me_gusta=1, ultimo=6000.0))
    assert rehacer(con(me_gusta=-1))


def test_los_saltos_restan_3_rehacen():
    assert rehacer(con(saltos=3))
    assert not rehacer(con(saltos=1))


def test_historial_borrado_se_rehace():
    assert rehacer(con(escuchas=-20))


def test_recien_armado_no_se_rehace_aunque_cambie_algo():
    assert not rehacer(con(escuchas=20, me_gusta=2), hace=timedelta(minutes=2))
    assert rehacer(BASE, dia="2026-12-08", hace=timedelta(minutes=2))


def test_lo_guardado_raro_cuenta_como_rehacer():
    assert fg.hay_que_rehacer_guardado(None, BASE, MOMENTO, HOY)
    assert fg.hay_que_rehacer_guardado("x", BASE, MOMENTO, HOY)
    assert not fg.hay_que_rehacer_guardado(
        {"dia": HOY, "huella": BASE, "cuando": fg.ms(MOMENTO - timedelta(hours=1))}, BASE, MOMENTO, HOY)


def test_huella_ida_y_vuelta_saltos_y_variante():
    assert fg.de_json(BASE) == BASE
    assert fg.de_json("nada") is None
    assert fg.total_saltos({"canciones": {"a": 2, "b": 1}, "hoy": {"vids": ["a", "c"]}}) == 5
    assert fg.total_saltos({"canciones": {}, "hoy": {"ids": ["a"]}}) == 1     # como lo guarda la app
    assert fg.total_saltos(None) == 0
    assert fg.variante(con(escuchas=1)) != fg.variante(BASE)


def test_en_uso_reconoce_lo_que_suena_y_un_fallo_no_rompe():
    fg.en_uso = lambda: {"mix_diario_2"}
    assert fg.sonando(["mix_diario_1", "mix_diario_2"])
    assert not fg.sonando(["descubre_para_ti"])

    def falla():
        raise RuntimeError("x")
    fg.en_uso = falla
    assert not fg.sonando(["mix_diario_1"])


# ------------------------------------------------------------------ mixes con tu gusto

def historial(hoy=datetime(2026, 12, 9, 12)):
    salida = []
    for d in range(10):
        dia = hoy - timedelta(days=d)
        salida += [mx.escucha(pista(v("a1"), "A"), dia.replace(hour=10)),
                   mx.escucha(pista(v("a2"), "A"), dia.replace(hour=10, minute=4)),
                   mx.escucha(pista(v("b1"), "B"), dia.replace(hour=10, minute=8)),
                   mx.escucha(pista(v("c1"), "C"), dia.replace(hour=20))]
    return salida


def test_la_saltada_sale_del_mix_y_el_me_gusta_entra():
    hoy = datetime(2026, 12, 9, 12)
    g = rc.Gusto.desde(historial(), {"canciones": {v("a2"): 2}, "hoy": {"dia": mx.clave_dia(hoy), "vids": [v("b1")]}},
                       ahora=hoy)
    grupos = mx.agrupar(historial(), ahora=hoy, gusto=g, me_gusta=[pista(v("nuevo1"), "A")])
    ids = [p["video_id"] for x in grupos for p in x.pistas]
    assert v("a2") not in ids and v("b1") not in ids
    assert v("nuevo1") in ids and v("a1") in ids


def test_un_artista_que_saltas_mucho_baja_de_peso():
    hoy = datetime(2026, 12, 9, 12)
    sin = mx.agrupar(historial(), ahora=hoy)
    g = rc.Gusto.desde(historial(), {"artistas": {"id:id_C": 6}}, ahora=hoy)
    con_saltos = mx.agrupar(historial(), ahora=hoy, gusto=g)

    def peso(gs):
        return next(x for x in gs if "id:id_C" in x.artistas).peso
    assert peso(con_saltos) < peso(sin)


def test_la_radio_sin_lo_saltado_y_lo_recien_oido_al_final():
    g = rc.Gusto.desde(historial(), {"canciones": {v("r2"): 2}}, ahora=datetime(2026, 12, 9, 12))
    radio = [pista(v("a1"), "A"), pista(v("r1"), "R"), pista(v("r2"), "R"), pista(v("r3"), "S")]
    assert [p["video_id"] for p in mx.filtrar_radio(radio, g)] == [v("r1"), v("r3"), v("a1")]
    assert mx.filtrar_radio(radio, None) == radio


def test_otra_variante_otro_orden_la_misma_igual():
    hoy = datetime(2026, 12, 9, 12)

    # un grupo con varias canciones tuyas (con dos, barajar casi siempre da lo mismo)
    h = [mx.escucha(pista(v(f"a{k}"), "A"), hoy - timedelta(days=d, minutes=4 * k))
         for d in range(5) for k in range(8)]

    def orden(x):
        m = mx.construir(h, radio=lambda s: [pista(v(f"r{s[:3]}x{i}"), f"R{i}") for i in range(20)],
                         ahora=hoy, variante=x)
        return [p["video_id"] for p in m[0]["pistas"]]
    assert orden(5) == orden(5)
    assert len({tuple(orden(x)) for x in (1, 2, 3, 4)}) > 1


# ------------------------------------------------------------------ Descubre

def test_descubre_sin_lo_saltado_hoy_y_lo_anterior_baja():
    hoy = datetime(2026, 12, 9, 12)
    g = rc.Gusto.desde([], {"hoy": {"dia": mx.clave_dia(hoy), "vids": [v("n2")]}}, ahora=hoy)
    cand = rc.combinar([[pista(v("n1"), "N1"), pista(v("n2"), "N2"), pista(v("n3"), "N3"), pista(v("n4"), "N4")]])
    sin = [p["video_id"] for p in rc.puntuar_descubre(cand, g)]
    assert v("n2") not in sin and sin[0] == v("n1")
    otra = [p["video_id"] for p in rc.puntuar_descubre(cand, g, anteriores={v("n1")})]
    assert otra[0] != v("n1") and v("n1") in otra


def test_semillas_variadas_con_tus_me_gusta():
    hoy = datetime(2026, 12, 9, 12)
    h = [mx.escucha(pista(v(f"s{i}"), f"Art{i}"), hoy - timedelta(hours=k + i))
         for i in range(12) for k in range(13 - i)]
    top3 = rc.semillas(h, n=3, ahora=hoy)
    gustan = [pista(v("like1"), "L1"), pista(v("like2"), "L2"), pista(v("like3"), "L3")]
    a = rc.semillas_variadas(h, me_gusta=gustan, variante=1, ahora=hoy)
    assert len(a) == 6 and a[:3] == top3
    assert v("like1") in a and v("like2") in a and v("like3") not in a
    assert len({tuple(rc.semillas_variadas(h, variante=x, ahora=hoy)) for x in range(6)}) > 1
    assert rc.semillas_variadas([], ahora=hoy) == []


# ------------------------------------------------------------------ Canciones para ti

FAVORITAS = [pista(v(f"f{i}"), f"F{i % 7}") for i in range(20)]
NUEVAS = [pista(v(f"n{i}"), f"N{i % 5}") for i in range(12)]


def test_para_ti_mezcla_tuyas_y_nuevas_sin_repetir_ni_seguidas():
    lista = rc.canciones_para_ti(FAVORITAS, NUEVAS, variante=3)
    ids = [p["video_id"] for p in lista]
    assert len(lista) == rc.LARGO_PARA_TI and len(set(ids)) == len(ids)
    assert 6 <= sum(1 for x in ids if x.startswith("n")) <= 10      # unas 2 de cada 5
    assert all(lista[i]["artista"] != lista[i - 1]["artista"] for i in range(1, len(lista)))
    por_artista = {}
    for p in lista:
        por_artista[p["artista"]] = por_artista.get(p["artista"], 0) + 1
    assert max(por_artista.values()) <= 3


def test_para_ti_sin_lo_saltado_y_lo_recien_oido_detras():
    hoy = datetime(2026, 12, 9, 12)
    h = [mx.escucha(pista(v("f0"), "F0"), hoy - timedelta(minutes=5))]
    g = rc.Gusto.desde(h, {"canciones": {v("f1"): 2}, "hoy": {"dia": mx.clave_dia(hoy), "vids": [v("n0")]}},
                       ahora=hoy)
    ids = [p["video_id"] for p in rc.canciones_para_ti(FAVORITAS, NUEVAS, g, largo=40)]
    assert v("f1") not in ids and v("n0") not in ids
    mias = [x for x in ids if x.startswith("f")]
    assert mias.index(v("f0")) >= 10


def test_para_ti_cambia_con_tu_gusto_y_es_estable():
    def de(x):
        return [p["video_id"] for p in rc.canciones_para_ti(FAVORITAS, NUEVAS, variante=x)]
    assert de(7) == de(7)
    assert len({tuple(de(x)) for x in (1, 2, 3, 4)}) > 1
    assert len(rc.canciones_para_ti(FAVORITAS, [])) == rc.LARGO_PARA_TI


def test_listas_inteligentes_al_azar_estable_en_el_dia_y_por_lista():
    from descargador import listas_inteligentes as LI
    pares = [({"clave": str(i)}, {"clave": str(i)}) for i in range(30)]

    def orden(sem):
        return [p["clave"] for p, _r in LI.ordenar(pares, campo="azar", semilla=sem)]
    assert orden("lista1") == orden("lista1")
    assert orden("lista1") != orden("lista2")


# ------------------------------------------------------------------ con la colección

@pytest.fixture
def col():
    from descargador.coleccion import Coleccion
    return Coleccion(":memory:")     # en memoria: el disco de esta PC va lento


def escuchar(col, n, desde=0):
    for i in range(desde, desde + n):
        col.registrar_escucha(pista(v(f"e{i % 6}"), f"Art{i % 3}"))


def test_mixes_se_rehacen_tras_escuchar_no_a_cada_rato_ni_mientras_suenan(col):
    pedidas = []

    def radio(s):
        pedidas.append(s)
        return [pista(v(f"r{s[:3]}x{i}"), f"R{i}") for i in range(15)]
    escuchar(col, 12)
    t0 = datetime.now()
    m1 = mx.del_dia(col, radio=radio, ahora=t0)
    assert m1
    n = len(pedidas)
    # sin cambios: lo guardado, sin pedir radio
    assert [m["id"] for m in mx.del_dia(col, radio=radio, ahora=t0 + timedelta(minutes=30))] == \
        [m["id"] for m in m1]
    assert len(pedidas) == n
    escuchar(col, 10, 12)
    # mientras suena uno de ellos no se tocan
    fg.en_uso = lambda: {m1[0]["id"]}
    mx.del_dia(col, radio=radio, ahora=t0 + timedelta(minutes=40))
    assert len(pedidas) == n
    fg.en_uso = fg._sin_uso
    mx.del_dia(col, radio=radio, ahora=t0 + timedelta(minutes=40))
    assert len(pedidas) > n
    assert col.estado(mx.CLAVE_CACHE)["huella"]["escuchas"] == 22
    # un me gusta también los rehace
    n = len(pedidas)
    col.alternar_me_gusta(pista(v("e1"), "Art1"))
    mx.del_dia(col, radio=radio, ahora=t0 + timedelta(minutes=50))
    assert len(pedidas) > n


def test_si_rehacer_falla_quedan_los_de_antes(col):
    escuchar(col, 12)
    t0 = datetime.now()
    m1 = mx.del_dia(col, radio=lambda s: [pista(v(f"r{s[:3]}x{i}"), f"R{i}") for i in range(15)], ahora=t0)
    escuchar(col, 10, 12)

    def sin_red(_s):
        raise OSError("sin red")
    m2 = mx.del_dia(col, radio=sin_red, ahora=t0 + timedelta(minutes=20))
    assert [m["pistas"] for m in m2] == [m["pistas"] for m in m1]
    assert mx.guardados(col)


def test_descubre_se_rehace_con_tu_gusto_y_sin_red_queda_el_anterior(col):
    escuchar(col, 12)
    pedidas = []

    def radio(s):
        pedidas.append(s)
        return [pista(v(f"d{s[:3]}x{i}{len(pedidas)}"), f"D{i}") for i in range(12)]
    t0 = datetime.now()
    d1 = rc.descubrir(col, ahora=t0, radio=radio)
    assert d1 and d1["id"] == "descubre_para_ti"
    n = len(pedidas)
    assert rc.descubrir(col, ahora=t0 + timedelta(minutes=30), radio=radio) == d1
    assert len(pedidas) == n
    escuchar(col, 10, 12)
    fg.en_uso = lambda: {"descubre_para_ti"}
    assert rc.descubrir(col, ahora=t0 + timedelta(minutes=40), radio=radio) == d1
    fg.en_uso = fg._sin_uso
    d2 = rc.descubrir(col, ahora=t0 + timedelta(minutes=40), radio=radio)
    assert len(pedidas) > n and d2 != d1
    escuchar(col, 10, 22)
    assert rc.descubrir(col, ahora=t0 + timedelta(hours=2), radio=lambda _s: []) == d2


def test_canciones_para_ti_de_la_coleccion_sin_red(col):
    escuchar(col, 30)
    ids = {p["video_id"] for p in rc.canciones_para_ti_de(col)}
    assert ids == {v(f"e{i}") for i in range(6)}
