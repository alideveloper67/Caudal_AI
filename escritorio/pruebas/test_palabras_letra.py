# -*- coding: utf-8 -*-
"""Palabra a palabra: emparejar la letra con lo que oye el reconocedor (sin audio: listas inventadas)."""

import random

from descargador import palabras_letra as pl


def _oir(lineas, tiempos_por_palabra=0.45, cambios=None, coletillas=None, quitar=()):
    """Lo que «oiría» el reconocedor: cada palabra del verso desde su tiempo, cada 0,45 s, con errores."""
    cambios = cambios or {}
    oidas = []
    for v, (ms, tx) in enumerate(lineas):
        t = ms / 1000.0
        for w, u in enumerate(tx.split()):
            if (v, w) in quitar:
                t += tiempos_por_palabra
                continue
            dicho = cambios.get((v, w), u)
            oidas.append((t, t + tiempos_por_palabra * 0.9, dicho))
            t += tiempos_por_palabra
            for extra in (coletillas or {}).get((v, w), []):
                oidas.append((t, t + 0.2, extra))
                t += 0.2
    return oidas


LETRA = [
    (10_000, "Dime si tú quieres andar conmigo"),
    (14_000, "Bailando toda la noche hasta el amanecer"),
    (19_000, "Yo te quiero a ti mi corazón"),
    (23_000, "Dime si tú quieres andar conmigo"),           # el coro se repite
    (27_000, "Bailando toda la noche hasta el amanecer"),
]


def test_cada_palabra_en_su_sitio_con_errores_del_reconocedor():
    cambios = {(0, 4): "anda", (1, 0): "bailandoo", (2, 6): "corazon", (4, 7): "amanecé"}
    r = pl.tiempos_palabras(LETRA, _oir(LETRA, cambios=cambios))
    assert r["corrimiento_ms"] == 0
    assert all(p is not None for p in r["palabras"])
    for (ms, tx), rel in zip(LETRA, r["palabras"]):
        assert len(rel) == len(tx.split())
        for w, (a, _b) in enumerate(rel):
            assert abs(a - w * 450) <= 60, (tx, w, a)
    assert r["casadas"] >= r["total"] - 2


def test_coros_repetidos_no_se_cruzan():
    """El segundo «Dime si tú quieres…» se empareja con el segundo que suena, no con el primero."""
    r = pl.tiempos_palabras(LETRA, _oir(LETRA))
    assert r["palabras"][3][0][0] == 0                       # relativo a su verso (23 s), no a 10 s
    absol = pl.absolutas(LETRA[3][0], r["palabras"][3])
    assert 22_900 <= absol[0][0] <= 23_100


def test_coletillas_y_palabras_que_no_se_oyen():
    coletillas = {(1, 2): ["yeah", "yeah"], (2, 1): ["uh"]}
    quitar = {(2, 3), (2, 4)}                                # «a ti» no se entendió
    r = pl.tiempos_palabras(LETRA, _oir(LETRA, coletillas=coletillas, quitar=quitar))
    rel = r["palabras"][2]
    assert len(rel) == 7
    inicios = [a for a, _b in rel]
    assert inicios == sorted(inicios)
    # «a» y «ti» quedan entre «quiero» y «mi», repartidas
    assert rel[2][0] < rel[3][0] < rel[4][0] < rel[5][0]
    # tras «toda» vinieron dos «yeah»: «la» empieza después, no encima
    assert r["palabras"][1][3][0] > r["palabras"][1][2][0]


def test_letra_corrida_entera_se_pone_a_tiempo():
    """La letra de LRCLIB va 2 s adelantada respecto a lo que suena: se corre y las palabras caen bien."""
    oidas = _oir([(ms + 2000, tx) for ms, tx in LETRA])
    r = pl.tiempos_palabras(LETRA, oidas)
    assert abs(r["corrimiento_ms"] - 2000) <= 60
    assert abs(r["lineas"][0][0] - 12_000) <= 60
    assert r["palabras"][0][0][0] in range(-60, 61)


def test_sin_corregir_no_mueve_los_versos():
    oidas = _oir([(ms + 2000, tx) for ms, tx in LETRA])
    r = pl.tiempos_palabras(LETRA, oidas, corregir=False)
    assert r["corrimiento_ms"] == 0 and r["lineas"] == LETRA


def test_nada_oido_no_inventa():
    r = pl.tiempos_palabras(LETRA, [])
    assert r["palabras"] == [None] * len(LETRA) and r["casadas"] == 0


def test_ruido_aleatorio_no_empareja_casi_nada():
    azar = random.Random(7)
    basura = ["zx", "qwe", "plo", "mnb", "rty", "uio"]
    oidas = [(t * 0.4, t * 0.4 + 0.3, azar.choice(basura)) for t in range(80)]
    r = pl.tiempos_palabras(LETRA, oidas)
    assert r["casadas"] == 0 and all(p is None for p in r["palabras"])


def test_japones_y_coreano_se_comparan_letra_a_letra():
    letra = [(5_000, "君の名は 希望"), (9_000, "사랑해요 너를")]
    # el reconocedor no pone espacios en japonés y parte el coreano a su manera
    oidas = [(5.0, 5.2, "君"), (5.2, 5.4, "の"), (5.4, 5.6, "名"), (5.6, 5.9, "は"), (6.2, 6.8, "希望"),
             (9.0, 9.9, "사랑해요"), (10.1, 10.6, "너를")]
    r = pl.tiempos_palabras(letra, oidas)
    assert r["palabras"][0] == [[0, 900], [1200, 1800]]
    assert r["palabras"][1][1][0] == 1100


def test_fichas_normaliza():
    assert pl.fichas("¡Corazón,") == ["corazon"]
    assert pl.fichas("pa'que") == ["pa'que"]
    assert pl.fichas("君の") == ["君", "の"]
    assert pl.fichas("—") == []


def test_avance_por_letras():
    pal = [(1000, 1400), (1400, 2000), (2600, 3000)]
    assert pl.avance("hola mi amor", pal, 900) == 0.0
    assert abs(pl.avance("hola mi amor", pal, 1200) - (2 / 12)) < 1e-6
    assert abs(pl.avance("hola mi amor", pal, 2300) - (8 / 12)) < 1e-6     # entre palabras: quieto
    assert pl.avance("hola mi amor", pal, 5000) == 1.0
    assert pl.avance("hola", pal, 1000) is None                            # no cuadra con el texto
    assert pl.palabra_en(pal, 1500) == 1 and pl.palabra_en(pal, 10) == -1


def test_datos_con_huella():
    d = pl.poner({"sincronizada": True}, [(0, "hola mi amor"), (2000, "adiós")], [[[0, 300], [300, 500], [500, 900]],
                                                                               None])
    assert pl.de_datos(d) == [[(0, 300), (300, 500), (500, 900)], None]
    # otra letra con las mismas líneas corridas: sigue valiendo (relativas)
    corrida = dict(d, lineas=[(500, "hola mi amor"), (2500, "adiós")])
    assert pl.de_datos(corrida) is not None
    # otro texto: no
    otra = dict(d, lineas=[(0, "hola mi vida"), (2000, "adiós")])
    assert pl.de_datos(otra) is None


def test_transcripcion_trae_sus_palabras():
    grupos = [[(1.0, 1.4, " Hola"), (1.4, 1.9, " mundo")], [(3.0, 3.5, " otra vez")]]
    lineas, pal = pl.de_transcripcion(grupos)
    assert lineas == [(1000, "Hola mundo"), (3000, "otra vez")]
    assert pal == [[[0, 400], [400, 900]], [[0, 250], [250, 500]]]


def test_lrc_mejorado():
    fila = "[00:12.00]<00:12.00>Hola <00:12.40>mi <00:12.70>amor <00:13.50>"
    assert pl.de_lrc_mejorado(fila, 12_000) == [[0, 400], [400, 700], [700, 1500]]
    assert pl.de_lrc_mejorado("[00:12.00]Hola mi amor", 12_000) is None
