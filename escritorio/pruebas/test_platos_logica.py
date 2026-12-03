# -*- coding: utf-8 -*-
"""Platos: la lógica sin audio (curvas, rejilla, SYNC, bucles, CUE de CDJ, órdenes y el plan de la grabación)."""

import math
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import platos_dsp as D  # noqa: E402
from descargador import platos_grabar as G  # noqa: E402


# ------------------------------------------------------------ curvas

def test_eq_corta_unidad_y_sube_6_db():
    assert D.ganancia_eq(0.0) == 0.0
    assert D.ganancia_eq(0.5) == pytest.approx(1.0)
    assert D.db(D.ganancia_eq(1.0)) == pytest.approx(6.0, abs=0.01)
    assert D.db(D.ganancia_eq(0.01)) < -24
    valores = [D.ganancia_eq(i / 100) for i in range(101)]
    assert valores == sorted(valores)                       # nunca baja al subir la perilla


@pytest.mark.parametrize("curva", D.CURVAS)
def test_cruce_extremos(curva):
    assert D.curva_cruce(0.0, curva) == pytest.approx((1.0, 0.0))
    assert D.curva_cruce(1.0, curva) == pytest.approx((0.0, 1.0))


def test_cruce_potencia_constante_y_suave():
    for x in (0.1, 0.3, 0.5, 0.8):
        a, b = D.curva_cruce(x, "potencia")
        assert a * a + b * b == pytest.approx(1.0)
    a, b = D.curva_cruce(0.5, "suave")
    assert a == b == pytest.approx(0.5)
    a, b = D.curva_cruce(0.5, "corte")
    assert a == b == 1.0                                     # en el centro suenan los dos enteros
    assert D.curva_cruce(0.02, "corte")[1] == pytest.approx(0.5)


def test_filtro_una_perilla():
    assert D.frecuencias_filtro(0.0)[2] is False
    hp, lp, act = D.frecuencias_filtro(-1.0)
    assert act and hp == 16.0 and lp < 100
    hp, lp, act = D.frecuencias_filtro(1.0)
    assert act and lp == 20000.0 and hp > 8000
    lps = [D.frecuencias_filtro(-i / 20)[1] for i in range(1, 21)]
    assert lps == sorted(lps, reverse=True)


def test_techos_suman_siempre_lo_mismo():
    for ga, gb in ((1, 0), (0, 1), (0.7, 0.7), (0.2, 0.9), (0, 0), (0.01, 1)):
        la, lb = D.techos(ga, gb)
        assert la + lb == pytest.approx(D.TECHO)
        assert la >= D.TECHO_MIN and lb >= D.TECHO_MIN


# ------------------------------------------------------------ rejilla, SYNC y bucles

def test_rejilla_indice_y_tiempo():
    r = D.Rejilla.fija(120, 0.25, 60)
    assert r.periodo() == pytest.approx(0.5)
    assert r.indice(0.25) == pytest.approx(0)
    assert r.indice(1.5) == pytest.approx(2.5)
    assert r.tiempo(2.5) == pytest.approx(1.5)
    assert r.cercano(1.6) == pytest.approx(1.75)
    assert r.anterior(1.76) == pytest.approx(1.75)
    assert r.anterior(1.74) == pytest.approx(1.25)


def test_rejilla_de_analisis_con_dos_tramos():
    an = {"bpm": 120, "rejilla": [[0.1, 0.5, 10], [5.1, 0.49, 10]], "duracion": 20}
    r = D.Rejilla(an, 20)
    assert r.valida
    assert r.tiempo(10) == pytest.approx(5.1)
    assert r.indice(5.1 + 0.49 * 3) == pytest.approx(13)


def test_tasa_sync_y_doble_tiempo():
    assert D.tasa_sync(124, 120) == pytest.approx(124 / 120)
    assert D.tasa_sync(140, 70) == pytest.approx(1.0)                # 70 se sincroniza a doble tiempo
    assert D.tasa_sync(128, 100) is None                              # +28 %: no cabe
    assert D.razon_tempo(70, 140) == 0.5


def test_error_de_fase():
    a = D.Rejilla.fija(124, 0.0, 120)
    b = D.Rejilla.fija(120, 0.3, 120)
    tasa = 124 / 120
    # en fase: los dos en un pulso
    assert D.error_fase(a, a.tiempo(10), b, b.tiempo(30)) == pytest.approx(0, abs=1e-9)
    # el esclavo 20 ms (de lo que se oye) adelantado
    pos_b = b.tiempo(30) + 0.020 * tasa
    assert D.error_fase_segundos(a, a.tiempo(10), b, pos_b, tasa) == pytest.approx(0.020, abs=1e-6)
    # y la corrección va hacia atrás, sin pasar del 2 %
    assert D.correccion(0.020) == pytest.approx(-0.02)
    assert D.correccion(0.004) == pytest.approx(-0.008)


def test_bucles_cuantizados_mitad_y_doble():
    r = D.Rejilla.fija(120, 0.0, 60)
    a, b = D.bucle_desde(r, 10.3, 4)
    assert (a, b) == pytest.approx((10.0, 12.0))
    a2, b2 = D.bucle_mitad(r, a, b)
    assert (a2, b2) == pytest.approx((10.0, 11.0))
    assert D.bucle_doble(r, a2, b2) == pytest.approx((10.0, 12.0))
    assert D.bucle_desde(r, 10.3, 0.5) == pytest.approx((10.0, 10.25))
    assert D.bucle_desde(r, 10.3, 1, cuantizar=False) == pytest.approx((10.3, 10.8))
    assert D.posicion_desliz(10.0, 100.0, 102.0, 1.05) == pytest.approx(12.1)


# ------------------------------------------------------------ CUE de CDJ

def test_cue_parado_marca_y_deja_escuchar():
    r = D.Rejilla.fija(120, 0.0, 60)
    c = D.Cue()
    acc = c.pulsar(5.04, sonando=False, rej=r)
    assert c.punto == pytest.approx(5.0)                  # al pulso más cercano
    assert ("pausa", False) in acc and ("ir", 5.0) in acc
    assert c.soltar() == [("pausa", True), ("ir", 5.0)]    # al soltar vuelve y se para


def test_cue_sonando_vuelve_y_para():
    c = D.Cue()
    c.punto = 3.0
    assert c.pulsar(20.0, sonando=True) == [("pausa", True), ("ir", 3.0)]
    assert c.soltar() == []


def test_cue_con_play_sigue_sonando():
    c = D.Cue()
    c.pulsar(7.0, sonando=False, rej=None)
    assert c.punto == 7.0
    assert c.play() is True
    assert c.soltar() == []                                  # soltar ya no la para


def test_cue_lejos_del_pulso_respeta_el_punto():
    r = D.Rejilla.fija(120, 0.0, 60)
    c = D.Cue()
    c.pulsar(5.2, sonando=False, rej=r)
    assert c.punto == pytest.approx(5.2)


# ------------------------------------------------------------ cadena y órdenes

def test_ordenes_solo_lo_que_cambio_y_suavizado():
    a = D.EstadoPlato()
    b = a.copia()
    b.corte["bajo"] = True
    ords = D.ordenes(a, b)
    assert len(ords) == 1
    etq, cmd, arg, filtro = ords[0]
    assert (etq, cmd, filtro) == ("pl", "volume", "volume@lo")
    assert arg.startswith("volume+max(") and "0.000000" in arg
    assert D.ordenes(a, a.copia()) == []


def test_ordenes_compuerta_y_tempo_nuevo():
    a = D.EstadoPlato()
    b = a.copia()
    b.compuerta = True
    ords = D.ordenes(a, b)
    assert ords[0][3] == "volume@gt" and "mod(t-" in ords[0][2]
    c = a.copia()
    c.periodo = 0.48
    assert D.ordenes(a, c) is None                           # otro tempo: hay que rehacer la cadena


def test_cadena_lleva_los_valores_actuales():
    st = D.EstadoPlato()
    st.corte["medio"] = True
    st.compuerta = True
    af = D.cadena_af(st)
    assert af.startswith("@pl:lavfi=[") and ",@pg:lavfi=[" in af
    assert "volume@mi=volume=0.000000" in af
    assert "volume@gt=volume='volume+max" in af


def test_eco_a_ritmo():
    ms, caidas = D.retardos_eco(0.5, 0.25)
    assert ms.split("|")[:3] == ["125.0", "250.0", "375.0"]
    assert float(caidas.split("|")[0]) == pytest.approx(D.REALIM_ECO)


# ------------------------------------------------------------ plan de la grabación

def _tr(sonando, pos, tasa=1.0, keylock=True, bucle=None):
    return {"sonando": sonando, "pos": pos, "tasa": tasa, "keylock": keylock, "bucle": bucle}


def test_tramos_play_pausa_salto():
    ev = [(0.0, "carga", {"ruta": "a.wav", "duracion": 100}), (0.0, "transporte", _tr(False, 0)),
          (1.0, "transporte", _tr(True, 0)), (5.0, "transporte", _tr(False, 4.0)),
          (6.0, "transporte", _tr(True, 4.0)), (8.0, "transporte", _tr(True, 30.0))]
    t = G.tramos_de(ev, 10.0)
    assert [(round(x.t0, 3), round(x.t1, 3), round(x.m0, 3), round(x.m1, 3)) for x in t] == \
        [(1, 5, 0, 4), (6, 8, 4, 6), (8, 10, 30, 32)]
    assert t[1].corte and not t[0].corte


def test_tramos_cambio_de_tasa_sin_salto():
    ev = [(0.0, "carga", {"ruta": "a.wav", "duracion": 100}), (0.0, "transporte", _tr(True, 0)),
          (2.0, "transporte", _tr(True, 2.01, 1.05))]                 # la posición anotada «tiembla» 10 ms
    t = G.tramos_de(ev, 4.0)
    assert len(t) == 1
    assert t[0].m1 == pytest.approx(2.0 + 2 * 1.05)
    assert t[0].media_en(3.0) == pytest.approx(3.05)


def test_tramos_bucle_da_vueltas_exactas():
    ev = [(0.0, "carga", {"ruta": "a.wav", "duracion": 100}), (0.0, "transporte", _tr(True, 10.0)),
          (0.5, "transporte", _tr(True, 10.5, bucle=(10.0, 11.0)))]
    t = G.tramos_de(ev, 3.0)
    assert [(round(x.t0, 3), round(x.m0, 3), round(x.m1, 3)) for x in t] == \
        [(0.0, 10.0, 11.0), (1.0, 10.0, 11.0), (2.0, 10.0, 11.0)]


def test_tramos_fin_de_cancion():
    ev = [(0.0, "carga", {"ruta": "a.wav", "duracion": 5}), (0.0, "transporte", _tr(True, 3.0))]
    t = G.tramos_de(ev, 10.0)
    assert len(t) == 1 and t[0].t1 == pytest.approx(2.0) and t[0].m1 == pytest.approx(5.0)


def test_marcas_siguen_a_la_cancion_que_mas_se_oye():
    def est(g):
        s = D.EstadoPlato()
        s.ganancia = g
        return s
    ev = [(0.0, "A", "carga", {"ruta": "a.wav", "duracion": 300, "titulo": "Uno", "artista": "X", "clave": "a"}),
          (0.0, "A", "estado", est(1.0)), (0.0, "A", "transporte", _tr(True, 0)),
          (0.0, "B", "carga", {"ruta": "b.wav", "duracion": 300, "titulo": "Dos", "artista": "Y", "clave": "b"}),
          (0.0, "B", "estado", est(0.0)), (0.0, "B", "transporte", _tr(False, 0)),
          (40.0, "B", "transporte", _tr(True, 0)), (40.0, "B", "estado", est(0.5)),
          (50.0, "A", "estado", est(0.3)), (50.0, "B", "estado", est(1.0)),
          (52.0, "A", "estado", est(0.4)), (55.0, "A", "estado", est(0.0)),
          (56.0, "B", "estado", est(0.05)), (57.0, "B", "estado", est(1.0)),   # un segundo casi callado
          (70.0, "A", "estado", est(0.8)), (73.0, "A", "estado", est(0.0))]   # A asoma 3 s: no es marca
    m = G.marcas(ev, 90.0)
    assert m == [(0.0, "Uno", "X"), (50.0, "Dos", "Y")]


def test_texto_cue_y_lista():
    marcas = [(0.0, "Uno", "X"), (125.5, "Dos", "")]
    cue = G.hoja_cue("set.mp3", "Set de ana", "ana", marcas)
    assert "INDEX 01 00:00:00" in cue and "INDEX 01 02:05:37" in cue
    lista = G.lista_texto("Set de ana", marcas)
    assert "00:00  X – Uno" in lista and "02:06  Dos" in lista
    meta = G.metadatos("Set; de=ana", "ana", marcas, 200.0)
    assert "title=Set\\; de\\=ana" in meta and meta.count("[CHAPTER]") == 2 and "END=200000" in meta


def test_kbps_para_compartir():
    tope = 15 * 1024 * 1024
    assert G.kbps_para_compartir(10 * 60, tope) == 192
    assert G.kbps_para_compartir(25 * 60, tope) == 80
    assert G.kbps_para_compartir(40 * 60, tope) is None
    assert math.isfinite(G.kbps_para_compartir(60, tope))
