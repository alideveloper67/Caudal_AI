# -*- coding: utf-8 -*-
"""El set de un DJ (set_dj.py) y lo que lo usa en el DJ en vivo (dj_vivo.py): «¿Qué sigue?» con semáforo
y rueda, la energía del set, la rotación, el resumen y el deshacer de «Ordenar como DJ», las plantillas
(con el «Eco largo» solo en la PC), los cambios grabados y la frase de cómo entrará la siguiente.
Los mismos números que app/test/set_dj_test.dart en el móvil. Sin mpv, sin red, sin ventanas."""

import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from test_transicion_dj import cancion  # noqa: E402
from test_dj_vivo import _reproductor, _tres, app, datos_aislados  # noqa: E402,F401

from descargador import mezcla_dj, set_dj  # noqa: E402
from descargador import transicion_dj as T  # noqa: E402


def _p(i, artista="", titulo=None):
    return {"clave": f"yt:{i}", "video_id": str(i), "titulo": titulo or f"Canción {i}", "artista": artista,
            "duracion": 200}


def _an(bpm, camelot="8A", energia=0.5):
    return cancion(bpm, camelot=camelot, conf=0.9, energia=energia)


# ================================================================ semáforo y «¿Qué sigue?»

def test_semaforo_verde_amarillo_rojo_y_gris():
    assert set_dj.semaforo(_an(124, "8A"), _an(125, "9A"))[0] == "verde"
    assert set_dj.semaforo(_an(124, "8A"), _an(130, "8A"))[0] == "amarillo"     # 4,8 % de tempo
    assert set_dj.semaforo(_an(124, "8A"), _an(124, "3B"))[0] == "rojo"         # tonos que chocan
    assert set_dj.semaforo(_an(124, "8A"), _an(150, "8A"))[0] == "rojo"         # 21 % de tempo
    assert set_dj.semaforo(_an(124, "8A"), None)[0] == "gris"
    assert "8A → 9A" in set_dj.semaforo(_an(124, "8A"), _an(125, "9A"))[1]
    assert "más energía" in set_dj.semaforo(_an(120, energia=0.3), _an(121, energia=0.7))[1]


def test_que_sigue_ordena_y_baja_lo_sonado_y_el_mismo_artista():
    actual = _p("a", artista="x")
    buena, sonada, choca, sin, mismo = _p("b"), _p("c"), _p("d"), _p("e"), _p("f", artista="x")
    ans = {"a": _an(124), "b": _an(124, "9A"), "c": _an(124), "d": _an(124, "3B"), "f": _an(124)}

    def de(p):
        return ans.get(p["video_id"])
    r = set_dj.que_sigue(actual, de(actual), [choca, sin, sonada, mismo, buena, actual], de, sonadas=[sonada])
    assert [x["pista"]["video_id"] for x in r] == ["b", "f", "c", "d", "e"]
    assert "mismo artista" in r[1]["texto"]
    assert r[2]["ya_sono"] and r[2]["texto"].startswith("Ya sonó en esta sesión")
    assert r[-1]["color"] == "gris"
    assert len(set_dj.que_sigue(actual, de(actual), [buena, choca], de, n=1)) == 1


def test_rueda_24_casillas_vistas_desde_la_que_suena():
    r = set_dj.rueda("8A")
    assert len(r) == 24
    color = {c: col for c, _rel, col in r}
    assert color["8A"] == color["8B"] == color["9A"] == color["7A"] == "verde"
    assert color["3B"] == "rojo"
    assert all(col == "gris" for _c, _r, col in set_dj.rueda(""))


def test_ya_sono_cuenta_otra_subida_de_la_misma_cancion():
    a = {"clave": "yt:1", "titulo": "Luz (Audio)", "artista": "Ana"}
    b = {"clave": "yt:2", "titulo": "Luz (Video Oficial)", "artista": "Ana"}
    c = {"clave": "yt:3", "titulo": "Luz", "artista": "Otro"}
    assert set_dj.ya_sono(b, [a])
    assert not set_dj.ya_sono(c, [a])


# ================================================================ energía

def test_problemas_de_energia():
    p = set_dj.problemas_energia([0.8, 0.5, 0.52, 0.5, 0.51, 0.3], list("abcdef"))
    assert {x["tipo"] for x in p} >= {"cae", "plana", "baja"}
    assert p[0]["texto"] == "La energía cae de golpe de «a» a «b»"
    assert set_dj.problemas_energia([0.3, 0.4, 0.5, 0.6]) == []
    assert [x["tipo"] for x in set_dj.problemas_energia([0.5, None, 0.2])] == ["cae"]


def test_sugiere_una_mas_fuerte_que_no_choca():
    pistas = [_p(i) for i in "abcd"]
    extra = _p("x")
    ans = {"a": _an(124, energia=0.8), "b": _an(124, energia=0.4), "c": _an(124, energia=0.45),
           "d": _an(124, "9A", energia=0.9), "x": _an(124, "3B", energia=0.95)}

    def de(p):
        return ans.get(p["video_id"])
    s = set_dj.sugerir_subidas(pistas, de, extras=[extra])
    assert len(s) == 1
    assert s[0]["pista"]["video_id"] == "d" and s[0]["despues_de"] == 0 and not s[0]["de_extras"]
    assert s[0]["texto"].startswith("Pon «Canción d» después de «Canción a»")
    assert [p["video_id"] for p in set_dj.mover_detras(pistas, pistas[3], 0)] == list("adbc")
    assert [p["video_id"] for p in set_dj.mover_detras(pistas, extra, 1)] == list("abxcd")


# ================================================================ rotación

def test_rotacion_avisa_y_separa_artistas():
    l = [_p("a", "x"), _p("b", "x"), _p("c", "y")]
    av = set_dj.avisos_rotacion(l, sonadas=[_p("c")])
    assert [i for i, _t in av] == [1, 2] and "ya sonó" in av[-1][1]
    l = [_p(1, "x"), _p(2, "x"), _p(3, "x"), _p(4, "y"), _p(5, "z")]
    assert [p["video_id"] for p in set_dj.espaciar_artistas(l)] == ["1", "4", "5", "2", "3"]
    assert set_dj.quitar_ya_sonadas([_p(1), _p(2)], [_p(2)]) == [_p(1)]


# ================================================================ ordenar

def test_resumen_de_un_orden():
    a, b, c = _p("a", "x"), _p("b", "x"), _p("c")
    ans = {"a": _an(124), "b": _an(124, "3B"), "c": _an(124, "9A")}
    r = set_dj.resumen_orden([a, b, c], [a, c, b], lambda p: ans[p["video_id"]])
    assert (r["verdes_antes"], r["verdes"], r["artistas_antes"], r["artistas"]) == (0, 1, 1, 0)
    assert r["texto"].startswith("1 de 2 cambios encajan (antes 0)")


def test_ordenar_set_separa_artistas_si_se_pide():
    pistas = [_p("a", "x"), _p("b", "x"), _p("c", "y")]
    analisis = {"yt:a": _an(124), "yt:b": _an(124), "yt:c": _an(124)}
    orden = [p["video_id"] for p in mezcla_dj.ordenar_set(pistas, analisis, separar_artistas=True)]
    assert orden.index("c") == 1
    # por defecto, como siempre
    assert mezcla_dj.ordenar_set(pistas[:2], {"yt:a": _an(100)}) == pistas[:2]


def test_ordenar_la_cola_dice_que_hizo_y_se_deshace(app, monkeypatch, tmp_path):
    ans = [cancion(124.0), cancion(140.0, camelot="3B"), cancion(126.0), cancion(125.0)]
    r, pistas = _reproductor(app, monkeypatch, tmp_path, ans)
    avisos = []
    r.dj.aviso.connect(avisos.append)
    antes = list(r.secuencia[1:])
    r.dj.ordenar_cola()
    assert avisos[-1].startswith("Cola ordenada como un DJ:") and "cambios encajan" in avisos[-1]
    assert r.dj.ultimo_orden["verdes"] >= r.dj.ultimo_orden["verdes_antes"]
    assert r.secuencia[1:] != antes and r.dj.puede_deshacer_orden()
    assert r.dj.deshacer_orden()
    assert r.secuencia[1:] == antes and not r.dj.puede_deshacer_orden()
    # si la cola se toca después de ordenar, ya no se deshace (no se pisa lo que hiciste)
    r.dj.ordenar_cola()
    r.secuencia.append(r.secuencia.pop(1))
    assert not r.dj.puede_deshacer_orden()
    assert not r.dj.deshacer_orden() and "ya no se puede deshacer" in avisos[-1]


def test_ordenar_la_cola_ya_ordenada_lo_dice(app, monkeypatch, tmp_path):
    ans = [cancion(124.0), cancion(124.5), cancion(125.0)]
    r, _p_ = _reproductor(app, monkeypatch, tmp_path, ans)
    avisos = []
    r.dj.aviso.connect(avisos.append)
    r.dj.ordenar_cola()
    assert avisos[-1].startswith("La cola ya estaba en el mejor orden")
    assert not r.dj.puede_deshacer_orden()


# ================================================================ plantillas

def test_plantillas_y_eco_largo_solo_en_la_pc():
    assert [p[0] for p in set_dj.PLANTILLAS] == ["subida", "corte", "eco", "filtro", "fundido"]
    assert [p[0] for p in set_dj.PLANTILLAS if p[4]] == ["eco"]
    paso = set_dj.paso_de_plantilla("filtro", _an(120))
    assert paso["tipo"] == "filtro" and paso["compases"] == 16 and paso["plantilla"] == "filtro"
    eco = set_dj.paso_de_plantilla("eco", _an(120))
    assert eco["eco_largo"] is True and eco["tipo"] == "eco"
    assert mezcla_dj.normalizar_paso(eco)["eco_largo"] is True
    assert "eco_largo" not in mezcla_dj.normalizar_paso(dict(eco, tipo="fundido"))
    with pytest.raises(ValueError):
        set_dj.paso_de_plantilla("nada")
    sale, entra = mezcla_dj.partes_transicion("eco_largo", 0.6)
    assert any("aecho" in f for f in sale) and not entra


def test_el_plan_respeta_los_compases_y_el_eco_largo():
    a, b = cancion(124.0, compases=96), cancion(124.0, camelot="9A", compases=96)
    p = T.planificar(a, b, paso=set_dj.paso_de_plantilla("filtro", a))
    assert p is not None and p.tipo == "filtro" and p.compases == 16 and p.plantilla == "filtro"
    e = T.planificar(a, b, paso=set_dj.paso_de_plantilla("eco", a))
    assert e is not None and e.tipo == "eco" and e.eco_largo
    assert "eco largo" in e.resumen()


def test_la_siguiente_mucho_mas_tranquila_se_cierra_con_filtro():
    t = T.elegir_transicion(cancion(124.0, energia=0.9), cancion(124.0, energia=0.4))
    assert t["tipo"] == "filtro" and t["compases"] == 8 and "tranquila" in t["motivo"]


def test_plantilla_del_proximo_cambio_en_el_dj(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path)
    avisos = []
    r.dj.aviso.connect(avisos.append)
    r.dj.fijar_plantilla("corte")
    assert "Corte seco" in avisos[-1]
    plan = r.dj._planificar(r.actual, pistas[1], 10.0)
    assert plan.tipo == "corte" and plan.plantilla == "corte"
    r.dj.plan, r.dj.plan_para = plan, (r._gen, id(pistas[1]))
    assert r.dj.estado_siguiente().endswith("plantilla «Corte seco»")
    # si la siguiente cambia, la plantilla (que era para otra) se olvida
    r.secuencia[1], r.secuencia[2] = r.secuencia[2], r.secuencia[1]
    r.dj._al_cambiar_cola()
    assert r.dj.plantilla_siguiente is None
    with pytest.raises(ValueError):
        r.dj.fijar_plantilla("nada")


# ================================================================ cambios grabados

def test_firma_y_parecido():
    f = set_dj.firma(_an(124), _an(126, "9A"))
    assert f["bpm"] == 124 and f["rel"] == "adyacente"
    assert set_dj.distancia_firma(f, set_dj.firma(_an(125, "3A"), _an(127, "4A"))) < 0.5
    assert set_dj.distancia_firma(f, set_dj.firma(_an(90), _an(90, "3B"))) > set_dj.PARECIDO_MAX
    assert set_dj.firma(_an(124), None) is None


def test_guardar_reemplazar_buscar_y_borrar(app, monkeypatch, tmp_path):
    r, _pistas = _reproductor(app, monkeypatch, tmp_path, [cancion(124.0), cancion(126.0)])
    col = r.coleccion
    paso = {"entra": 14, "dur": 12, "tipo": "filtro", "curva": "suave", "tempo": True}
    set_dj.guardar_grabada(col, _an(124), _an(126, "9A"), paso, "«a» → «b»", eq_b=[-3, 0, 2], ahora=1)
    set_dj.guardar_grabada(col, _an(124), _an(126, "9A"), dict(paso, tipo="corte"), "otra vez", ahora=2)
    set_dj.guardar_grabada(col, _an(90, "1A"), _an(90, "1A"), paso, "lenta", ahora=3)
    todas = set_dj.leer_grabadas(col)
    assert [g["nombre"] for g in todas] == ["lenta", "otra vez"]           # el casi igual se reemplazó
    g = set_dj.buscar_grabada(todas, _an(125, "3A"), _an(127, "4A"))
    assert g["nombre"] == "otra vez" and g["paso"]["tipo"] == "corte"
    assert set_dj.buscar_grabada(todas, _an(170), _an(120, "3B")) is None
    set_dj.borrar_grabada(col, 0)
    assert [g["nombre"] for g in set_dj.leer_grabadas(col)] == ["otra vez"]
    with pytest.raises(ValueError):
        set_dj.guardar_grabada(col, None, _an(120), paso)


def test_se_lee_lo_que_guarda_el_movil(app, monkeypatch, tmp_path):
    """El teléfono guarda en el mismo formato (firma + paso, fecha en segundos)."""
    r, _pistas = _reproductor(app, monkeypatch, tmp_path, [cancion(124.0), cancion(126.0)])
    movil = {"firma": {"bpm": 124.0, "dt": 0.0161, "rel": "adyacente", "de": 0.0},
             "paso": {"entra": 18, "dur": 16, "tipo": "graves", "curva": "suave", "tempo": True, "graves": True,
                      "compases": 8},
             "nombre": "«x» → «y»", "fecha": 1764979200.0, "eq": [-3, 0, 2]}
    r.coleccion.guardar_estado(set_dj.CLAVE_GRABADAS, [movil])
    g = set_dj.buscar_grabada(set_dj.leer_grabadas(r.coleccion), _an(124), _an(126, "9A"))
    assert g is not None and g["nombre"] == "«x» → «y»"


def test_el_dj_en_vivo_repite_un_cambio_guardado(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path)
    paso = {"entra": 10, "dur": 8, "tipo": "filtro", "curva": "suave", "tempo": True}
    set_dj.guardar_grabada(r.coleccion, ans[0], ans[1], paso, "«1» → «2»", eq_b=[-4, 0, 0])
    r.dj.olvidar_grabadas()
    plan = r.dj._planificar(r.actual, pistas[1], 10.0)
    assert plan.tipo == "filtro" and plan.grabada == "«1» → «2»"
    assert r.dj._eq_b == [-4.0, 0.0, 0.0]
    # sin DJ en vivo (un set del Mezclador manda), no se usa
    set_dj.borrar_grabada(r.coleccion, 0)
    r.dj.olvidar_grabadas()
    plan = r.dj._planificar(r.actual, pistas[1], 10.0)
    assert not plan.grabada


# ================================================================ la frase de la siguiente

def test_estado_siguiente_en_cada_caso(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path)
    assert r.dj.estado_siguiente() == "«Canción 2» está lista para mezclarse al compás."
    r.dj.plan = r.dj._planificar(r.actual, pistas[1], 10.0)
    r.dj.plan_para = (r._gen, id(pistas[1]))
    t = r.dj.estado_siguiente()
    assert t.startswith("«Canción 2» entrará a los ") and "124 → 127 BPM" in t
    # sin la siguiente analizada: lo dice
    r2, p2 = _reproductor(app, monkeypatch, tmp_path, [cancion(124.0), None])
    assert "Canción 2" in r2.dj.estado_siguiente() and "fundido" in r2.dj.estado_siguiente()
    # sin DJ: nada
    r3, _p3 = _reproductor(app, monkeypatch, tmp_path, [cancion(124.0), cancion(125.0)], en_vivo=False)
    assert r3.dj.estado_siguiente() == ""


# ================================================================ el Mezclador

def test_mezclador_plantilla_guardar_cambio_ordenar_y_deshacer(app, datos_aislados, monkeypatch):
    from PySide6.QtWidgets import QMessageBox
    monkeypatch.setattr(QMessageBox, "warning", staticmethod(lambda *a, **k: 0))
    from test_mezclador_y_novedades import _contexto
    from descargador.ui.paginas.mezclador import PaginaMezclador
    ctx = _contexto(app)
    avisos = []
    ctx.aviso.connect(avisos.append)
    pagina = PaginaMezclador(ctx)
    pistas = [dict(_p(i, artista=a), clave=f"yt:{i}") for i, a in ((1, "x"), (2, "x"), (3, "y"), (4, "z"))]
    for p in pistas:
        ctx.coleccion.recordar(p)
    pagina.anadir(pistas)
    # una plantilla de un toque (con el «Eco largo», que solo hay en la PC)
    pagina.aplicar_plantilla(0, "eco")
    assert pagina.pasos[0]["tipo"] == "eco" and pagina.pasos[0]["eco_largo"] and "Eco largo" in avisos[-1]
    fila = pagina.v_set.itemAt(1).widget()
    assert fila.bt_plantilla.text() == "Plantilla: Eco largo"
    # guardar un cambio sin el ritmo: lo explica
    pagina.guardar_cambio(0)
    assert "Analizar el ritmo" in avisos[-1]
    # con el ritmo: se guarda y el DJ en vivo lo encontrará
    pagina.analisis = {"yt:1": _an(124), "yt:2": _an(124, "3B", 0.9), "yt:3": _an(125, "9A"), "yt:4": _an(124, "8B")}
    pagina.guardar_cambio(0)
    assert avisos[-1].startswith("Cambio guardado")
    g = set_dj.leer_grabadas(ctx.coleccion)[0]
    assert g["nombre"] == "«Canción 1» → «Canción 2»" and g["paso"]["eco_largo"] is True
    # ordenar: dice qué hizo y se deshace
    antes = [p["clave"] for p in pagina.pistas]
    pagina._aplicar_orden()
    assert "cambios encajan" in avisos[-1]
    assert [p["clave"] for p in pagina.pistas] != antes and pagina.bt_deshacer.isEnabled()
    pagina.deshacer_orden()
    assert [p["clave"] for p in pagina.pistas] == antes and not pagina.bt_deshacer.isEnabled()
    assert pagina.pasos[0]["tipo"] == "eco"                    # los pasos de antes, también


def test_hojas_que_sigue_energia_y_cambios_guardados(app, monkeypatch, tmp_path):
    """Las tres hojas se arman (sin abrirlas) con la cola de verdad: semáforo, curva y lista."""
    from descargador.ui.cambios_grabados import HojaGrabadas, describir
    from descargador.ui.energia_set import HojaEnergia, mover_en_cola
    from descargador.ui.que_sigue import HojaQueSigue, RuedaCamelot, poner_a_continuacion

    class Ctx:
        pass
    ans = [cancion(124.0, energia=0.8), cancion(124.0, camelot="3B", energia=0.4),
           cancion(125.0, camelot="9A", energia=0.45), cancion(124.0, camelot="9A", energia=0.9)]
    r, pistas = _reproductor(app, monkeypatch, tmp_path, ans)
    ctx = Ctx()
    ctx.reproductor, ctx.coleccion = r, r.coleccion
    ctx.aviso = r.aviso
    hoja = HojaQueSigue(ctx, r.actual)
    sug = hoja.sugerencias()
    assert [s["color"] for s in sug][:1] == ["verde"] and sug[-1]["pista"] is pistas[1]   # la que choca, al final
    assert hoja.lista.count() == 3
    hoja._filtrar("3B")
    assert hoja.lista.count() == 1
    hoja._elegir(sug[0]["pista"])
    assert hoja.elegida is sug[0]["pista"]
    assert isinstance(hoja.rueda, RuedaCamelot)
    poner_a_continuacion(r, pistas[3])
    assert r._mirar_siguiente() is pistas[3]
    e = HojaEnergia(ctx, [r.actual] + r.proximas + r.secuencia[r.pos + 1:], r._analisis_de,
                    al_aplicar=lambda s, l: set_dj.mover_detras(l, s["pista"], s["despues_de"]))
    assert len(e.curva.energias) == 4
    mover_en_cola(r, pistas[2], pistas[3])
    assert (r.proximas + r.secuencia[r.pos + 1:])[:2] == [pistas[3], pistas[2]]
    set_dj.guardar_grabada(r.coleccion, ans[0], ans[2], {"entra": 10, "dur": 8, "tipo": "filtro"}, "«1» → «3»")
    g = HojaGrabadas(ctx)
    assert g.lista.count() == 1 and g.bt_borrar.isEnabled()
    assert describir(set_dj.leer_grabadas(r.coleccion)[0]).startswith("Filtro")
    g.lista.setCurrentRow(0)
    g.borrar()
    assert set_dj.leer_grabadas(r.coleccion) == [] and not g.bt_borrar.isEnabled()
