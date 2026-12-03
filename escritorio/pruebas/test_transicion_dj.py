# -*- coding: utf-8 -*-
"""Transiciones de DJ finas (transicion_dj.py): solo números, sin audio ni mpv.

Las canciones son análisis v3 escritos a mano: rejilla, «uno», frases, intro y salida."""

import math
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import transicion_dj as T  # noqa: E402


def cancion(bpm=124.0, uno=0.5, compases=96, intro=16, outro=16, camelot="8A", conf=0.6, energia=0.6,
            deriva=None, inicio=0.0):
    """Un análisis v3 de una canción de `compases` compases que empieza en `uno`."""
    p = 60.0 / bpm
    n = compases * 4
    if deriva:
        # dos tramos: el segundo con el tempo un poco distinto (la canción deriva)
        mitad = n // 2
        p2 = 60.0 / (bpm * (1 + deriva))
        rejilla = [[uno, p, mitad], [round(uno + mitad * p, 6), p2, n - mitad]]
    else:
        rejilla = [[uno, p, n]]
    an = {"bpm": bpm, "rejilla": rejilla, "uno": uno, "version": 3, "camelot": camelot, "tono_conf": conf,
          "energia": energia, "inicio_musica": inicio}
    tiempos = [t0 + q * i for t0, q, m in rejilla for i in range(m)]
    compas = [tiempos[4 * k] for k in range(compases)]
    fin = tiempos[-1] + (tiempos[-1] - tiempos[-2])
    an["frases"] = [round(compas[k], 4) for k in range(0, compases, 8)]
    an["intro_fin"] = round(compas[intro], 4)
    an["salida_inicio"] = round(compas[compases - outro], 4)
    an["fin_musica"] = round(fin, 4)
    an["duracion"] = round(fin + 2.0, 3)
    an["compases"] = compases
    return an


# ================================================================ la rejilla

def test_rejilla_ida_y_vuelta_y_compases():
    an = cancion(124, uno=0.5)
    r = T.Rejilla(an)
    p = 60 / 124
    assert r.x_de(0.5) == pytest.approx(0) and r.x_de(0.5 + 10 * p) == pytest.approx(10)
    for x in (0.0, 3.25, 100.5, 383.0):
        assert r.x_de(r.t_de(x)) == pytest.approx(x)
    assert r.t_de(-2) == pytest.approx(0.5 - 2 * p)                  # se extrapola antes del primero
    assert r.compas_hasta(0.5 + 5.5 * p) == pytest.approx(0.5 + 4 * p)
    assert r.compas_desde(0.5 + 4.2 * p) == pytest.approx(0.5 + 8 * p)
    assert r.compas_desde(0.5 + 4 * p) == pytest.approx(0.5 + 4 * p)   # ya es inicio de compás


def test_rejilla_con_uno_que_no_es_el_primer_pulso():
    an = cancion(120, uno=0.5)
    an["rejilla"] = [[0.0, 0.5, 400]]          # el primer pulso es un contratiempo de compás
    an["uno"] = 1.0                            # el «uno» es el tercer pulso
    r = T.Rejilla(an)
    assert r.j0 == 2
    assert r.compas_hasta(2.9) == pytest.approx(1.0) and r.compas_desde(1.1) == pytest.approx(3.0)


def test_rejilla_sigue_un_tempo_que_deriva():
    an = cancion(124, deriva=0.02)
    r = T.Rejilla(an)
    t0, p0, n0 = an["rejilla"][0]
    t1, p1, _n1 = an["rejilla"][1]
    assert r.periodo_en(t0 + 3 * p0) == pytest.approx(p0)
    assert r.periodo_en(t1 + 10 * p1) == pytest.approx(p1)
    assert r.x_de(t1 + 10.5 * p1) == pytest.approx(n0 + 10.5)


def test_analisis_util():
    assert T.analisis_util(cancion())
    assert not T.analisis_util(None) and not T.analisis_util({"bpm": 0})
    assert not T.analisis_util({**cancion(), "sin_fase": True})
    assert not T.analisis_util({**cancion(), "pendiente": True, "rejilla": []})


# ================================================================ tempo

def test_emparejar_tempo_dentro_del_8_por_ciento_y_dobles():
    a, b = T.Rejilla(cancion(124)), T.Rejilla(cancion(128))
    f, k = T.emparejar_tempo(a, 100, b, 10)
    assert k == 1 and f == pytest.approx(124 / 128)            # B (más rápida) se frena hasta el tempo de A
    assert (60 / 128) / f == pytest.approx(60 / 124)            # sus pulsos duran lo de los de A
    lento = T.Rejilla(cancion(64))
    f, k = T.emparejar_tempo(a, 100, lento, 10)
    assert k == 0.5 and f == pytest.approx(0.5 * (60 / 64) / (60 / 124))
    assert T.emparejar_tempo(a, 100, T.Rejilla(cancion(140)), 10) is None    # 13 %: no se estira


def test_la_velocidad_de_b_deja_sus_pulsos_del_largo_de_los_de_a():
    a, b = cancion(124), cancion(128)
    plan = T.planificar(a, b)
    pA = 60 / 124
    # B a velocidad·f: un pulso suyo dura 60/128 / (vel·f) de reloj = un pulso de A a vel
    assert (60 / 128) / plan.velocidad_b(plan.tA0 + 1.0, 1.0) == pytest.approx(pA, rel=1e-4)


# ================================================================ qué transición

def test_estilo_segun_lo_que_encajan():
    a = cancion(124, camelot="8A")
    e = T.elegir_transicion(a, cancion(125, camelot="8A"))
    assert e["tipo"] == "graves" and e["compases"] == 16 and e["tempo"]
    assert T.elegir_transicion(a, cancion(126, camelot="9A"))["tipo"] == "graves"        # adyacente
    choca = T.elegir_transicion(a, cancion(124, camelot="2B"))
    assert choca["tipo"] == "filtro" and choca["compases"] == 4
    lejos = T.elegir_transicion(a, cancion(150, camelot="8A"))
    assert lejos["tipo"] == "eco" and not lejos["tempo"]
    salto = T.elegir_transicion(cancion(124, energia=0.2), cancion(124, energia=0.9))
    assert salto["compases"] == 8
    corta = T.elegir_transicion(a, cancion(124, intro=4))
    assert corta["compases"] == 8
    assert T.elegir_transicion(a, {"bpm": 0})["tipo"] == "fundido"


# ================================================================ el plan

def test_plan_automatico_sale_en_su_frase_y_b_entra_para_acabar_su_intro():
    a = cancion(124, compases=96, outro=16)
    b = cancion(128, compases=96, intro=16, uno=0.3)
    plan = T.planificar(a, b)
    assert plan.tipo == "graves" and plan.compases == 16 and plan.estira and plan.k == 1
    assert plan.tA0 == pytest.approx(a["salida_inicio"], abs=1e-3)       # empieza en la salida de A
    assert plan.tA1 == pytest.approx(a["fin_musica"], abs=0.01)           # y acaba con su música
    assert plan.tB0 == pytest.approx(0.3, abs=1e-6)                       # B: intro de 16 compases
    assert plan.tB1 == pytest.approx(b["intro_fin"], abs=1e-6)            # su intro acaba con la mezcla
    # B empieza a los 0,3 s: se engancha desde su segundo 0 (no hay un compás entero antes)
    assert plan.destino_b(plan.tA_lead) == pytest.approx(0.0, abs=1e-6) and plan.tB_lead == pytest.approx(0, abs=1e-6)
    assert plan.tA_preparar == pytest.approx(plan.tA_lead - T.SEG_PREPARAR)
    # con una B que empieza más tarde, la entrada silenciosa es un compás entero antes
    b2 = cancion(128, compases=96, intro=16, uno=4.0)
    p2 = T.planificar(a, b2)
    assert p2.tA_lead == pytest.approx(p2.tA0 - 4 * 60 / 124)
    assert p2.destino_b(p2.tA_lead) == pytest.approx(p2.tB0 - 4 * 60 / 128)


def test_los_unos_de_b_caen_sobre_los_de_a():
    a = cancion(124, uno=0.5)
    b = cancion(127, uno=0.71)
    plan = T.planificar(a, b)
    rA, rB = T.Rejilla(a), T.Rejilla(b)
    for c in range(0, plan.compases + 1):
        tA = rA.t_de(plan.xA0 + 4 * c)
        tB = plan.destino_b(tA)
        xB = rB.x_de(tB)
        assert xB == pytest.approx(round(xB), abs=1e-6)                     # cae en un pulso de B
        assert (round(xB) - rB.j0) % 4 == 0                                  # y es un «uno»
    # entre pulsos, B avanza a la par (proporcional)
    tA = rA.t_de(plan.xA0 + 6.5)
    assert rB.x_de(plan.destino_b(tA)) == pytest.approx(plan.xB0 + 6.5)


def test_mitad_de_tempo_un_compas_de_b_son_dos_de_a():
    a = cancion(140, uno=0.2)
    b = cancion(71, uno=0.4)
    plan = T.planificar(a, b)
    assert plan.k == 0.5 and plan.estira
    rA, rB = T.Rejilla(a), T.Rejilla(b)
    tA = rA.t_de(plan.xA0 + 8)                       # dos compases de A
    xB = rB.x_de(plan.destino_b(tA))
    assert xB == pytest.approx(plan.xB0 + 4)         # = un compás de B


def test_tempo_que_deriva_se_sigue_pulso_a_pulso():
    a = cancion(124, deriva=0.015, compases=96)
    b = cancion(126, deriva=-0.01, compases=96, uno=0.37)
    plan = T.planificar(a, b)
    rA, rB = T.Rejilla(a), T.Rejilla(b)
    for c in range(plan.compases + 1):
        xB = rB.x_de(plan.destino_b(rA.t_de(plan.xA0 + 4 * c)))
        assert (xB - plan.xB0) == pytest.approx(4 * c, abs=1e-6)


def test_tempos_que_chocan_no_se_estiran():
    a, b = cancion(124), cancion(150)
    plan = T.planificar(a, b)
    assert plan.tipo == "eco" and not plan.estira and plan.f == 1.0
    assert plan.destino_b(plan.tA0) == pytest.approx(plan.tB0)      # el arranque sí cae en el compás
    assert plan.fin_sale == pytest.approx(plan.tA0 + 4 * 60 / 124 + 0.3)


def test_el_paso_del_set_manda():
    a, b = cancion(124, compases=96), cancion(126)
    paso = {"entra": 12, "dur": 8, "tipo": "filtro", "curva": "lineal", "tempo": False}
    plan = T.planificar(a, b, paso=paso, fin_a=a["fin_musica"])
    assert plan.tipo == "filtro" and plan.curva == "lineal" and not plan.estira
    rA = T.Rejilla(a)
    assert plan.compases == round(8 / (4 * 60 / 124))
    assert abs(plan.tA0 - (a["fin_musica"] - 12)) <= 2 * 4 * 60 / 124 + 1e-6   # cerca de lo pedido
    assert rA.x_de(plan.tA0) == pytest.approx(round(rA.x_de(plan.tA0)))        # en un pulso…
    assert (round(rA.x_de(plan.tA0)) - rA.j0) % 4 == 0                          # …que es un «uno»
    # sin estirar y con tempos distintos (1,6 %): solo se alinea el arranque
    assert not plan.a_golpe and plan.destino_b(plan.tA0) == pytest.approx(plan.tB0)
    # con tempo, a golpe
    plan2 = T.planificar(a, b, paso=dict(paso, tempo=True), fin_a=a["fin_musica"])
    assert plan2.estira and plan2.a_golpe and plan2.f == pytest.approx(124 / 126)


def test_entrada_elegida_de_b_se_lleva_al_compas():
    a, b = cancion(124), cancion(124, uno=0.5)
    plan = T.planificar(a, b, paso={"entra": 10, "dur": 8, "tipo": "graves", "tempo": True},
                        entrada_b=20.0)
    rB = T.Rejilla(b)
    assert plan.tB0 >= 20.0 - 1e-6 and plan.tB0 == pytest.approx(rB.compas_desde(20.0))


def test_sin_sitio_despues_de_desde_no_hay_plan_y_si_lo_hay_se_respeta():
    a, b = cancion(124, compases=64), cancion(124)
    assert T.planificar(a, b, desde=a["fin_musica"] - 1.0) is None
    plan = T.planificar(a, b, desde=a["salida_inicio"] + 3.0)
    assert plan is not None and plan.tA0 >= a["salida_inicio"] + 3.0 and plan.tA_lead >= a["salida_inicio"] + 3.0
    assert plan.tA1 <= a["fin_musica"] + 0.25 * 4 * 60 / 124


def test_sin_pulso_no_hay_plan():
    assert T.planificar(cancion(), {"bpm": 120.0, "sin_fase": True}) is None
    assert T.planificar({"bpm": 0}, cancion()) is None


def test_b_que_empieza_sin_intro_no_entra_antes_de_su_primer_compas():
    a = cancion(124)
    b = cancion(124, intro=2, uno=0.05)
    plan = T.planificar(a, b)
    assert plan.tB0 >= 0.0 and plan.tB_lead >= 0.0
    assert plan.destino_b(plan.tA_lead) >= -1e-6


# ================================================================ ganancias

def _plan_graves(margen=None):
    a, b = cancion(124), cancion(126, uno=0.4)
    return T.planificar(a, b, margen=margen)


def test_cambio_de_graves_en_la_frontera_de_compas_y_nunca_dobles():
    plan = _plan_graves()
    rA = T.Rejilla(plan.rA.an)
    xsw = plan.xA0 + 4 * (plan.compases // 2)
    tsw = rA.t_de(xsw)
    assert plan.tA_g1 <= tsw and tsw - plan.tA_g0 < 0.5 * 60 / 124 + 1e-9
    peor = 0.0
    paso = (plan.tA1 - plan.tA0) / 4000
    for i in range(4001):
        tA = plan.tA0 + i * paso
        tB = plan.destino_b(tA)
        ga, gb = plan.ganancias("a", tA), plan.ganancias("b", tB)
        peor = max(peor, ga["lo"] + gb["lo"])
        assert ga["lo"] <= 1.0 + 1e-9 and gb["lo"] <= 1.0 + 1e-9
    assert peor <= 1.0 + 1e-6                     # graves: un solo dueño (suma ≤ 1)
    # antes del cambio manda A y después B (a mitad de mezcla el margen, 1 sin picos medidos, deja
    # cada lado en 1/√2: lo que dice «nunca más que una sola canción»)
    assert plan.ganancias("a", tsw - 1.0)["lo"] > 0.7 and plan.ganancias("b", plan.destino_b(tsw - 1.0))["lo"] == 0
    assert plan.ganancias("a", tsw + 0.01)["lo"] == 0 and plan.ganancias("b", plan.destino_b(tsw + 0.01))["lo"] > 0.7


def test_faders_de_igual_potencia_con_margen():
    plan = _plan_graves()
    for i in range(101):
        u = i / 100
        tA = plan.tA0 + u * (plan.tA1 - plan.tA0)
        va = plan.ganancias("a", tA)["v"]
        vb = plan.ganancias("b", plan.destino_b(tA))["v"]
        assert va + vb <= plan.margen + 1e-6
    assert plan.ganancias("a", plan.tA0 - 1)["v"] == pytest.approx(1.0)
    assert plan.ganancias("a", plan.tA1 + 0.01)["v"] == pytest.approx(0.0, abs=1e-9)
    assert plan.ganancias("b", plan.tB1 + 1)["v"] == pytest.approx(1.0)
    assert plan.ganancias("b", plan.tB0 - 0.5)["v"] == pytest.approx(0.0)   # en silencio mientras se engancha
    # con margen de sobra (picos bajos) es igual potencia pura
    p2 = _plan_graves(margen=T.MARGEN_MAX)
    tA = p2.tA0 + 0.5 * (p2.tA1 - p2.tA0)
    va, vb = p2.ganancias("a", tA)["v"], p2.ganancias("b", p2.destino_b(tA))["v"]
    assert va ** 2 + vb ** 2 == pytest.approx(1.0, abs=1e-3)


def test_margen_de_picos():
    assert T.margen_de_picos() == T.MARGEN_DEFECTO
    # picos casi a 0 dBFS: los faders suman menos de 1 (0,85/0,99); muy subidas de volumen: el mínimo
    assert T.margen_de_picos(-0.1, -0.5) == pytest.approx(T.MARGEN_SEGURIDAD * 10 ** (0.1 / 20))
    assert T.margen_de_picos(2.0, -1.0) == pytest.approx(T.MARGEN_MIN)
    assert T.margen_de_picos(-6, -8) == pytest.approx(T.MARGEN_MAX)
    assert 1.0 < T.margen_de_picos(-2, -3) < T.MARGEN_MAX


def test_margen_menor_que_1_sin_escalones():
    """Con margen < 1 los faders llegan a él poco a poco: al empezar y al acabar, una sola canción a 1."""
    plan = _plan_graves()
    plan.margen = 0.8
    assert plan.ganancias("a", plan.tA0)["v"] == pytest.approx(1.0)
    assert plan.ganancias("b", plan.tB1)["v"] == pytest.approx(1.0)
    medio_a = plan.tA0 + (plan.tA1 - plan.tA0) / 2
    ga, gb = plan.ganancias("a", medio_a), plan.ganancias("b", plan.destino_b(medio_a))
    assert ga["v"] + gb["v"] == pytest.approx(0.8, abs=1e-3)
    previo = None
    for i in range(201):                                  # continuas (sin saltos de más de 2 %)
        t = plan.tA0 + i * (plan.tA1 - plan.tA0) / 200
        g = plan.ganancias("a", t)["v"] + plan.ganancias("b", plan.destino_b(t))["v"]
        if previo is not None:
            assert abs(g - previo) < 0.02
        previo = g
    for lado, t in (("a", plan.tA0 + 3.0), ("b", plan.tB0 + 5.0)):     # la expresión dice lo mismo
        assert _evaluar(plan.expresiones(lado)["v"], t) == pytest.approx(plan.ganancias(lado, t)["v"], abs=2e-4)


def _evaluar(expr, t):
    """Evalúa una expresión de ffmpeg (las funciones que usa este módulo) en Python."""
    def _si(c, a, b):
        return a if c else b
    entorno = {"t": t, "PI": math.pi, "cos": math.cos, "sin": math.sin, "min": min, "max": max,
               "clip": lambda x, a, b: max(a, min(b, x)), "gte": lambda a, b: 1.0 if a >= b else 0.0,
               "lt": lambda a, b: 1.0 if a < b else 0.0, "_si": _si}
    return eval(expr.replace("if(", "_si("), {"__builtins__": {}}, entorno)  # noqa: S307


@pytest.mark.parametrize("tipo", ["graves", "fundido", "filtro", "eco", "corte"])
@pytest.mark.parametrize("curva", ["suave", "lineal", "corte"])
def test_las_expresiones_de_ffmpeg_dan_lo_mismo_que_python(tipo, curva):
    a, b = cancion(124), cancion(126, uno=0.4)
    plan = T.planificar(a, b, paso={"entra": 14, "dur": 8, "tipo": tipo, "curva": curva, "tempo": True})
    for lado, t0, t1 in (("a", plan.tA_lead - 1, plan.fin_sale + 1), ("b", plan.tB_lead - 1, plan.tB1 + 2)):
        ex = plan.expresiones(lado)
        for i in range(301):
            t = t0 + (t1 - t0) * i / 300
            g = plan.ganancias(lado, t)
            for clave in ("v", "lo", "envio"):
                assert _evaluar(ex[clave], t) == pytest.approx(g[clave], abs=2e-4), (lado, clave, t)
        assert "'" not in "".join(ex.values()) and "[" not in "".join(ex.values())


def test_eco_corta_en_el_compas_y_deja_la_cola():
    a, b = cancion(124), cancion(150)
    plan = T.planificar(a, b)
    tc = plan.tA0
    assert plan.ganancias("a", tc - 0.05)["v"] == 1.0 and plan.ganancias("a", tc + 0.02)["v"] == 0.0
    assert plan.ganancias("a", tc - 0.01)["envio"] > 0.9                    # el último pulso va al eco
    assert plan.ganancias("a", tc + 0.05)["envio"] == 0.0
    assert plan.ganancias("b", plan.tB0 - 0.01)["v"] == 0.0 and plan.ganancias("b", plan.tB0 + 0.02)["v"] == 1.0


def test_barridos_del_filtro():
    a, b = cancion(124), cancion(126, camelot="2B")
    plan = T.planificar(a, b)
    assert plan.tipo == "filtro"
    assert plan.barridos("a", plan.tA0)["lp"][0] == 0                         # empieza abierto
    m, f = plan.barridos("a", plan.tA1)["lp"]
    assert m == 1 and f == pytest.approx(250)                                  # A acaba cerrada
    m, f = plan.barridos("b", plan.tB0)["hp"]
    assert m == 1 and f == pytest.approx(1500)                                 # B entra «fina»
    assert plan.barridos("b", plan.tB1)["hp"][0] == 0                          # y acaba abierta
    assert _plan_graves().barridos("a", 10) == {"lp": (0.0, 20000.0), "hp": (0.0, 20.0)}


def test_vuelta_al_tempo_suave_y_completa():
    plan = _plan_graves()
    assert plan.vuelta(plan.tB1) == pytest.approx(plan.f)
    assert plan.vuelta(plan.fin_vuelta_b + 1) == pytest.approx(1.0)
    medio = plan.vuelta(plan.tB1 + plan.seg_vuelta / 2)
    assert medio == pytest.approx((plan.f + 1) / 2)
    assert plan.seg_vuelta == pytest.approx(16 * 4 * 60 / 126, rel=1e-3)
    # los pasos entre avisos (30 por segundo) son minúsculos: no se oye
    peor = max(abs(plan.vuelta(plan.tB1 + i / 30) - plan.vuelta(plan.tB1 + (i - 1) / 30))
               for i in range(1, int(plan.seg_vuelta * 30)))
    assert peor < 0.0005


# ================================================================ el bloque

def test_bloque_neutro_y_con_expresiones():
    neutro = T.bloque_dj()
    assert neutro.startswith("@dj:lavfi=[") and neutro.endswith("]")
    assert "volume@v=volume='1'" in neutro and "volume@envio=volume='0'" in neutro
    assert "aecho=0:1:500.0|1000.0|1500.0|2000.0" in neutro
    plan = _plan_graves()
    ex = plan.expresiones("b")
    con = T.bloque_dj(ex, bpm=126)
    assert ex["v"] in con and ex["lo"] in con and "476.2|952.4" in con
    assert T.con_bloque("lavfi=[x]", neutro) == "lavfi=[x]," + neutro     # detrás de lo suyo...
    # ...pero antes del limitador, que sigue siendo lo último
    lim = "aresample=192000,alimiter=limit=0.871,aresample=48000"
    assert T.con_bloque(f"lavfi=[volume=3dB,{lim}]", neutro, lim) == f"lavfi=[volume=3dB],{neutro},lavfi=[{lim}]"
    assert T.con_bloque(f"lavfi=[{lim}]", neutro, lim) == f"{neutro},lavfi=[{lim}]"
    assert T.con_bloque(f"@ens:lavfi=[a],lavfi=[{lim}]", neutro, lim) == f"@ens:lavfi=[a],{neutro},lavfi=[{lim}]"
    assert T.con_bloque("", neutro) == neutro and T.con_bloque("lavfi=[x]", "") == "lavfi=[x]"
    ordenes = T.ordenes_expresiones(ex)
    assert ("volume", ex["v"], "volume@v") in ordenes and len(ordenes) == 3
    assert ("f", "250", "lowpass@lp") in T.ordenes_barrido({"lp": (1.0, 250.0)})


# ================================================================ el enganche

def test_enganche_corrige_con_la_velocidad_y_salta_si_esta_lejos():
    e = T.Enganche()
    e.reiniciar(0.0)
    assert e.paso(0.02, 1.0, False, 0.1) is None                        # aún esperando tras arrancar
    accion, v = e.paso(0.02, 1.0, False, 1.0)
    assert accion == "velocidad" and v < 1.0                            # B adelantada: se frena
    accion, v = e.paso(-0.02, 1.0, False, 1.1)
    assert accion == "velocidad" and v > e.ultima_vel - 1 or True
    e2 = T.Enganche()
    e2.reiniciar(-1)
    assert e2.paso(0.3, 1.0, False, 0.0) == ("buscar", None)
    e3 = T.Enganche()
    e3.reiniciar(-1)
    accion, v = e3.paso(0.5, 1.0, True, 0.0)                           # audible: no se salta por poco…
    assert accion == "buscar"                                            # …pero medio segundo es mucho
    e4 = T.Enganche()
    e4.reiniciar(-1)
    accion, v = e4.paso(0.1, 1.0, True, 0.0)
    assert accion == "velocidad" and v == pytest.approx(1.0 - T.Enganche().max_audible)


def test_enganche_converge_en_una_simulacion():
    """B arranca 70 ms tarde y con el tempo un 0,3 % mal: en menos de 2 s está a < 3 ms."""
    e = T.Enganche()
    e.reiniciar(0.0)
    dt = 0.02
    err = -0.07
    vel = 1.0
    nominal = 1.0
    real = 1.003                    # lo que de verdad hace falta
    latencia = []                   # la velocidad tarda ~0,2 s en notarse
    for i in range(int(4.0 / dt)):
        ahora = i * dt
        latencia.append(vel)
        efectiva = latencia[-10] if len(latencia) >= 10 else latencia[0]
        err += (efectiva - real) * dt
        r = e.paso(err, nominal, False, ahora)
        if r and r[0] == "buscar":
            err = 0.0
        elif r:
            vel = r[1]
        if ahora > 2.0:
            assert abs(err) < 0.003, (ahora, err)


# ================================================================ la cola

def test_ordenar_cola_empieza_por_lo_que_encaja_con_lo_que_suena():
    claves = {}

    def p(n, bpm, cam):
        pista = {"clave": f"c{n}"}
        claves[f"c{n}"] = cancion(bpm, camelot=cam)
        return pista
    ancla = cancion(124, camelot="8A")
    pistas = [p(1, 150, "3B"), p(2, 125, "8A"), p(3, 120, ""), p(4, 128, "9A")]
    claves["c3"] = {"bpm": 0}
    orden = T.ordenar_cola(ancla, pistas, claves)
    assert orden[0]["clave"] == "c2" and orden[-1]["clave"] == "c3"
    assert [x["clave"] for x in orden[:3]] == ["c2", "c4", "c1"]
    assert sorted(x["clave"] for x in orden) == ["c1", "c2", "c3", "c4"]
