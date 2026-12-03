# -*- coding: utf-8 -*-
"""Extras de la biblioteca: «Ordenar» y «Mover a otra lista» en el modo selección, los órdenes
nuevos de la vista, y las pantallas de listas inteligentes, canciones repetidas, etiquetas y
búsqueda por ánimo (sin red, Qt 'offscreen', datos temporales)."""

import os
import sys
import time
import wave

import numpy as np
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from test_modo_seleccion import _Aviso, _montar  # noqa: E402

FFMPEG = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin", "ffmpeg.exe")


@pytest.fixture(autouse=True)
def datos_aislados(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    yield tmp_path


@pytest.fixture(autouse=True)
def _sin_cuadros_modales(monkeypatch):
    from PySide6.QtWidgets import QMessageBox
    monkeypatch.setattr(QMessageBox, "warning", staticmethod(lambda *a, **k: 0))
    monkeypatch.setattr(QMessageBox, "question", staticmethod(lambda *a, **k: QMessageBox.Yes))


@pytest.fixture(scope="module")
def app():
    from PySide6.QtWidgets import QApplication
    return QApplication.instance() or QApplication([])


def _pista(n, titulo=None, artista="Artista"):
    return {"tipo": "pista", "clave": f"yt:vid{n:08d}", "video_id": f"vid{n:08d}",
            "titulo": titulo or f"Canción {n}", "artista": artista, "duracion": 200, "miniatura": ""}


def _esperar(app, condicion, segundos=20):
    fin = time.time() + segundos
    while time.time() < fin:
        app.processEvents()
        if condicion():
            return True
        time.sleep(0.02)
    return False


# ================================================================ orden_pistas

def test_ordenar_deja_lo_desconocido_al_final_y_respeta_el_sentido():
    from descargador import orden_pistas as O
    pistas = [{"clave": c} for c in "abcd"]
    rasgos = [{"bpm": 128}, {"bpm": None}, {"bpm": 90}, {"bpm": 110}]
    assert [p["clave"] for p in O.ordenar(pistas, rasgos, "bpm", "asc")] == ["c", "d", "a", "b"]
    assert [p["clave"] for p in O.ordenar(pistas, rasgos, "bpm", "desc")] == ["a", "d", "c", "b"]
    titulos = [{"titulo": "Árbol"}, {"titulo": "zeta"}, {"titulo": "beta"}, {"titulo": "alfa"}]
    assert [p["clave"] for p in O.ordenar(pistas, titulos, "titulo")] == ["d", "a", "c", "b"]   # sin tildes


def test_ordenar_en_huecos_no_mueve_lo_no_elegido():
    from descargador import orden_pistas as O
    todas = [{"k": x} for x in "CxAyB"]
    elegidas = {"C", "A", "B"}
    ordenadas = [{"k": "A"}, {"k": "B"}, {"k": "C"}]
    assert [p["k"] for p in O.ordenar_en_huecos(todas, elegidas, ordenadas, lambda p: p["k"])] == list("AxByC")


def test_criterios_tienen_su_sentido():
    from descargador import orden_pistas as O
    assert O.sentido_de("reproducciones") == "desc" and O.sentido_de("titulo") == "asc"
    assert {c for c, _t, _s in O.CRITERIOS} == {"titulo", "artista", "bpm", "energia", "agregada", "reproducciones"}


# ================================================================ Ordenar en la selección

def _lista_con(ctx, ventana, pistas):
    from descargador.ui.componentes import ListaPistas
    lista = ListaPistas(ctx)
    lista.setParent(ventana)
    lista.set_pistas(pistas, {"tipo": "prueba", "titulo": "Prueba"})
    lista.resize(1000, 600)
    lista.show()
    return lista


def test_lista_ordena_lo_marcado_en_sus_huecos_y_sigue_en_seleccion(app, datos_aislados):
    ctx, v = _montar(app)
    pistas = [_pista(1, "Charly"), _pista(2, "Xenon"), _pista(3, "Alfa"), _pista(4, "Yuca"), _pista(5, "Bravo")]
    lista = _lista_con(ctx, v, pistas)
    lista.entrar_seleccion()
    for i in (0, 2, 4):
        lista._marcar(i)
    vistos = []
    lista.al_reordenar = lambda antes, nuevas: vistos.append(([p["titulo"] for p in antes],
                                                               [p["titulo"] for p in nuevas]))
    assert lista.ordenar_seleccion("titulo") is True
    assert [p["titulo"] for p in lista.pistas] == ["Alfa", "Xenon", "Bravo", "Yuca", "Charly"]
    assert vistos and vistos[0][0][0] == "Charly"
    assert lista.modo_sel and lista.n_elegidas() == 3              # la selección sigue


def test_ordenar_por_mas_escuchadas_lee_las_reproducciones(app, datos_aislados):
    ctx, v = _montar(app)
    col = ctx.coleccion
    pistas = [_pista(i) for i in range(1, 4)]
    for p in pistas:
        col.guardar_pista(p) if hasattr(col, "guardar_pista") else None
    for clave, veces in ((pistas[0]["clave"], 1), (pistas[2]["clave"], 5)):
        for _ in range(veces):
            col.con.execute("INSERT INTO reproducciones (clave, fecha) VALUES (?, ?)", (clave, time.time()))
    col.con.commit()
    lista = _lista_con(ctx, v, pistas)
    lista.seleccionar_todo(True)
    lista.ordenar_seleccion("reproducciones")
    assert [p["clave"] for p in lista.pistas][:2] == [pistas[2]["clave"], pistas[0]["clave"]]


def test_barra_ordenar_se_activa_con_dos_y_no_termina_la_seleccion(app, datos_aislados):
    ctx, v = _montar(app)
    lista = _lista_con(ctx, v, [_pista(3, "C"), _pista(1, "A"), _pista(2, "B")])
    lista.entrar_seleccion()
    barra = ctx.barra_seleccion()
    lista._marcar(0)
    assert not barra.bt_ordenar.isEnabled()
    lista._marcar(1)
    assert barra.bt_ordenar.isEnabled()
    barra._ordenar("titulo")
    assert [p["titulo"] for p in lista.pistas] == ["A", "C", "B"]
    assert barra.isVisible() and lista.modo_sel


def test_extra_que_no_es_peligro_y_cancelar_no_termina(app, datos_aislados):
    ctx, v = _montar(app)
    lista = _lista_con(ctx, v, [_pista(1), _pista(2)])
    llamadas = []
    lista.acciones_sel = lambda: [("anadir_lista", "Mover", lambda ps: (llamadas.append(len(ps)), False)[1], False),
                                  ("papelera", "Quitar", lambda ps: llamadas.append(-len(ps)))]
    lista.entrar_seleccion()
    lista._marcar(0)
    barra = ctx.barra_seleccion()
    mover, quitar = (barra.zona_extra.itemAt(i).widget() for i in range(2))
    assert mover.objectName() != "peligro_sel" and quitar.objectName() == "peligro_sel"
    mover.click()
    assert llamadas == [1] and lista.modo_sel                     # devolvió False: sigue en selección
    quitar.click()
    assert llamadas == [1, -1] and not lista.modo_sel


# ================================================================ mi lista: guardar el orden y mover

def _pagina_mi_lista(app, ctx, v, pistas, nombre="Mía"):
    from descargador.ui.paginas.coleccion import PaginaColeccion
    col = ctx.coleccion
    lid = col.crear_lista(nombre)
    col.agregar_a_lista(lid, pistas)
    pagina = PaginaColeccion(ctx, {"pagina": "mi_lista", "id": lid}, v)
    pagina.resize(1000, 700)
    pagina.show()
    app.processEvents()
    return pagina, lid


def test_ordenar_en_mi_lista_se_guarda_y_se_deshace(app, datos_aislados):
    ctx, v = _montar(app)
    col = ctx.coleccion
    pistas = [_pista(1, "Charly"), _pista(2, "Alfa"), _pista(3, "Bravo")]
    pagina, lid = _pagina_mi_lista(app, ctx, v, pistas)
    pagina.lista.seleccionar_todo(True)
    pagina.lista.ordenar_seleccion("titulo")
    assert [p["titulo"] for p in col.pistas_de_lista(lid)] == ["Alfa", "Bravo", "Charly"]
    texto, _acc, deshacer = v.aviso.textos[-1]
    assert "orden" in texto.lower() and deshacer is not None
    deshacer()
    assert [p["titulo"] for p in col.pistas_de_lista(lid)] == ["Charly", "Alfa", "Bravo"]


def test_ordenar_con_otro_orden_de_vista_no_toca_la_lista(app, datos_aislados):
    ctx, v = _montar(app)
    col = ctx.coleccion
    pistas = [_pista(1, "Charly"), _pista(2, "Alfa"), _pista(3, "Bravo")]
    pagina, lid = _pagina_mi_lista(app, ctx, v, pistas)
    pagina._ordenar("duracion")
    pagina.lista.seleccionar_todo(True)
    pagina.lista.ordenar_seleccion("titulo")
    assert [p["titulo"] for p in col.pistas_de_lista(lid)] == ["Charly", "Alfa", "Bravo"]
    assert [p["titulo"] for p in pagina.lista.pistas] == ["Alfa", "Bravo", "Charly"]


def test_mover_a_otra_lista_quita_de_esta_y_se_deshace(app, datos_aislados):
    ctx, v = _montar(app)
    col = ctx.coleccion
    pistas = [_pista(i) for i in range(1, 5)]
    pagina, lid = _pagina_mi_lista(app, ctx, v, pistas)
    otra = col.crear_lista("Otra")
    col.agregar_a_lista(otra, [pistas[1]])                    # una ya estaba allí
    n = pagina.mover_a_lista([pistas[1], pistas[2]], otra)
    assert n == 2
    assert [p["clave"] for p in col.pistas_de_lista(lid)] == [pistas[0]["clave"], pistas[3]["clave"]]
    assert {p["clave"] for p in col.pistas_de_lista(otra)} == {pistas[1]["clave"], pistas[2]["clave"]}
    texto, _acc, deshacer = v.aviso.textos[-1]
    assert "movidas" in texto and "Otra" in texto
    deshacer()
    assert [p["clave"] for p in col.pistas_de_lista(lid)] == [p["clave"] for p in pistas]
    assert [p["clave"] for p in col.pistas_de_lista(otra)] == [pistas[1]["clave"]]   # la que ya estaba, sigue


def test_ordenes_nuevos_de_la_vista(app, datos_aislados):
    from descargador.ui.paginas.coleccion import ORDENES
    claves = [c for c, _t in ORDENES]
    assert {"bpm", "energia", "reproducciones"} <= set(claves) and claves[0] == "personalizado"
    ctx, v = _montar(app)
    pistas = [_pista(i) for i in range(1, 4)]
    pagina, _lid = _pagina_mi_lista(app, ctx, v, pistas)
    ctx.coleccion.con.execute("INSERT INTO reproducciones (clave, fecha) VALUES (?, ?)",
                              (pistas[2]["clave"], time.time()))
    pagina._ordenar("reproducciones")
    assert pagina.lista.pistas[0]["clave"] == pistas[2]["clave"]
    pagina._ordenar("bpm")                                       # sin tempo medido: no falla, queda igual
    assert len(pagina.lista.pistas) == 3


# ================================================================ listas inteligentes (pantalla)

def test_pagina_lista_inteligente_arma_la_lista_y_se_edita(app, datos_aislados):
    from descargador import listas_inteligentes as LI
    from descargador.ui.paginas.lista_inteligente import DialogoListaInteligente, PaginaListaInteligente
    ctx, v = _montar(app)
    col = ctx.coleccion
    for p in (_pista(1, "Uno", "Rosalía"), _pista(2, "Dos", "Bad Bunny"), _pista(3, "Tres", "Rosalía")):
        ctx.alternar_me_gusta(p, avisar=False) if "avisar" in ctx.alternar_me_gusta.__code__.co_varnames \
            else ctx.alternar_me_gusta(p)
    d = LI.guardar(col, dict(LI.nueva("De Rosalía"), reglas=[{"campo": "artista", "op": "contiene",
                                                              "valor": "rosal"}]))
    pagina = PaginaListaInteligente(ctx, {"pagina": "lista_inteligente", "id": d["id"]})
    pagina.resize(1100, 800)
    pagina.show()
    assert _esperar(app, lambda: pagina.lista is not None)
    assert sorted(p["titulo"] for p in pagina.pistas) == ["Tres", "Uno"]
    assert pagina.contexto()["tipo"] == "lista_inteligente"
    dlg = DialogoListaInteligente(ctx, d, pagina)
    assert _esperar(app, lambda: dlg._pares is not None)
    dlg._contar()
    assert "2" in dlg.cuenta.text()
    dlg.filas[0]._valor[0].setText("bunny")
    dlg._contar()
    assert "1 canción" in dlg.cuenta.text()
    dlg._anadir({"campo": "me_gusta", "op": "es", "valor": False})
    dlg._contar()
    assert "Ninguna" in dlg.cuenta.text()
    dlg.close()


def test_fila_regla_cambia_de_campo_y_da_su_regla(app):
    from descargador.ui.paginas.lista_inteligente import FilaRegla
    cambios = []
    f = FilaRegla({"campo": "bpm", "op": "entre", "valor": [120, 128]}, lambda: cambios.append(1), lambda _f: None)
    assert f.regla() == {"campo": "bpm", "op": "entre", "valor": [120.0, 128.0]}
    f.campo.setCurrentIndex(f.campo.findData("ultima_escucha"))
    r = f.regla()
    assert r["campo"] == "ultima_escucha" and r["op"] in ("hace_mas", "hace_menos", "nunca") and cambios
    f.op.setCurrentIndex(f.op.findData("nunca"))
    assert f.regla()["valor"] is None


# ================================================================ canciones repetidas

def _wav(ruta, x, hz):
    pcm = (np.clip(x, -1, 1) * 32767).astype("<i2").tobytes()
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(hz)
        w.writeframes(pcm)
    return str(ruta)


@pytest.mark.skipif(not os.path.exists(FFMPEG), reason="sin bin/ffmpeg.exe")
def test_analizar_encuentra_la_misma_grabacion_y_respeta_lo_de_internet(app, datos_aislados, tmp_path):
    from test_huella_acustica import cancion
    from descargador import huella_acustica as HA
    from descargador.ui.paginas.duplicados import acciones_con, analizar
    ctx, _v = _montar(app)
    col = ctx.coleccion
    a = _wav(tmp_path / "a.wav", cancion(1, 70), HA.HZ)
    b = _wav(tmp_path / "b.wav", cancion(9, 70), HA.HZ)
    origenes = {"vid00000001": a, "vid00000002": a, "vid00000003": b}
    for p in (_pista(1, "Mi canción"), _pista(2, "Mi canción (Video oficial)"), _pista(3, "Otra cosa")):
        p["duracion"] = 70
        ctx.alternar_me_gusta(p, avisar=False)
    cache = HA.CacheHuellas(str(tmp_path / "huellas.db"))
    sin = analizar(col, cache, False, exe=FFMPEG, origen_internet=lambda p: (origenes[p["video_id"]], None))
    assert sin["items"] == [] and sin["solo_internet"] == 3 and sin["grupos"] == []
    pasos = []
    r = analizar(col, cache, True, avance=lambda i, n, t: pasos.append(t), exe=FFMPEG,
                 origen_internet=lambda p: (origenes[p["video_id"]], None))
    assert len(r["items"]) == 3 and r["fallidas"] == 0 and pasos
    assert len(r["grupos"]) == 1
    g = r["grupos"][0]
    titulos = sorted(r["items"][i]["titulo"] for i in g["miembros"])
    assert titulos == ["Mi canción", "Mi canción (Video oficial)"]
    acciones = acciones_con(g, r["items"], g["miembros"][0])
    assert sorted(acciones.values()) == ["conservar", "quitar"]
    # la segunda vez sale de la caché: sin «Escuchando…»
    pasos.clear()
    analizar(col, cache, False, avance=lambda i, n, t: pasos.append(t), exe=FFMPEG,
             origen_internet=lambda p: (None, None))
    assert not any(t.startswith("Escuchando") for t in pasos)


def test_tarjeta_de_grupo_marca_solo_la_misma_grabacion(app, datos_aislados):
    from descargador.ui.paginas.duplicados import PaginaDuplicados, TarjetaGrupo
    ctx, v = _montar(app)
    items = [dict(_pista(1, "Canción"), archivo="C:/x/cancion.mp3", _origen="archivo"),
             dict(_pista(2, "Canción (Lyrics)"), _origen="internet"),
             dict(_pista(3, "Canción (En vivo)"), _origen="internet")]
    grupo = {"miembros": [0, 1, 2], "parecidos": {(0, 1): {"parecido": 0.97}, (0, 2): {"parecido": 0.45},
                                                  (1, 2): {"parecido": 0.44}}}

    class _Pag:
        pass
    pag = _Pag()
    pag.ctx = ctx
    pag.tras_quitar = lambda _n: None
    t = TarjetaGrupo(pag, grupo, items)
    assert t.conservar == 0                                     # el archivo descargado se queda
    assert [p["clave"] for p in t.marcadas()] == [items[1]["clave"]]
    assert "parecida" in t.cabeza.text()
    t._conservar(1)
    assert not t.casillas[1].isEnabled() and t.casillas[0].isChecked()
    _ = PaginaDuplicados


# ================================================================ etiquetas

def test_revisar_usa_solo_titulo_artista_y_duracion(app, tmp_path):
    from descargador.ui.paginas.etiquetas import revisar
    pedido = {}

    def buscar(titulo, artista, duracion):
        pedido.update(titulo=titulo, artista=artista, duracion=duracion)
        return [{"titulo": "Despacito", "artista": "Luis Fonsi", "album": "VIDA", "anio": "2019", "pista": 1,
                 "pistas": 13, "confianza": 0.95, "release_id": "x"}]
    archivo = str(tmp_path / "despacito.mp3")
    r = revisar({"archivo": archivo, "titulo": "despacito", "artista": "fonsi", "duracion": 229}, None,
                buscar=buscar, bajar=lambda _p: b"img")
    assert pedido == {"titulo": "despacito", "artista": "fonsi", "duracion": 229}
    assert r["elegida"] == 0 and r["portada"] == b"img"


def test_tarjeta_de_etiquetas_propone_y_marca_lo_que_cambia(app, tmp_path):
    from descargador.ui.paginas.etiquetas import TarjetaArchivo

    class _Pag:
        def buscar(self, _i):
            pass

        def aplicar(self, _i):
            pass

        def bajar_portada(self, _i):
            pass
    pag = _Pag()
    pista = {"archivo": str(tmp_path / "x.mp3"), "titulo": "despacito", "artista": "", "duracion": 229}
    t = TarjetaArchivo(pag, 0, pista)
    t.poner({"actuales": {"titulo": "despacito", "artista": "Luis Fonsi", "portada": False},
             "propuestas": [{"titulo": "Despacito", "artista": "Luis Fonsi", "album": "VIDA", "anio": "2019",
                             "pista": 1, "pistas": 13, "confianza": 0.95}],
             "elegida": 0, "portada": None})
    cambios, tapa = t.cambios_marcados()
    assert cambios["titulo"] == "Despacito" and "artista" not in cambios and cambios["album"] == "VIDA"
    assert cambios.get("pistas") == 13 and tapa is None
    t.casillas["album"].setChecked(False)
    assert "album" not in t.cambios_marcados()[0]
    t.poner([] if False else {"actuales": {}, "propuestas": [], "elegida": None, "portada": None})
    assert "Sin coincidencias" in t.estado.text()


# ================================================================ búsqueda por ánimo y Seleccionar

def test_buscar_por_animo_enseña_lo_entendido_y_el_porque(app, datos_aislados, monkeypatch):
    from descargador.ui.paginas import buscar as B
    ctx, v = _montar(app)
    pistas = [_pista(1, "Lágrimas de lluvia"), _pista(2, "Fiesta total")]
    monkeypatch.setattr(B, "_buscar_animo_fondo",
                        lambda col, frase: __import__("descargador.busqueda_animo", fromlist=["x"]).buscar(
                            frase, [(pistas[0], {"clave": pistas[0]["clave"], "animo": "triste", "bpm": 100,
                                                 "energia": 0.5, "genero": None}),
                                    (pistas[1], {"clave": pistas[1]["clave"], "animo": "fiesta", "bpm": 128,
                                                 "energia": 0.9, "genero": None})]))
    pagina = B.PaginaBuscar(ctx, "noche lluviosa, triste pero no lenta", "animo")
    pagina.resize(1100, 800)
    pagina.show()
    from descargador.ui.componentes import ListaPistas
    assert _esperar(app, lambda: pagina.findChildren(ListaPistas))
    lp = pagina.findChildren(ListaPistas)[0]
    assert [p["titulo"] for p in lp.pistas] == ["Lágrimas de lluvia"]
    assert lp.notas[pistas[0]["clave"]]
    from PySide6.QtWidgets import QLabel, QPushButton
    textos = [l.text() for l in pagina.findChildren(QLabel)]
    assert any("triste" in t and "BPM" in t for t in textos)
    assert any(b.text().strip() == "Seleccionar" for b in pagina.findChildren(QPushButton))


def test_buscar_por_animo_sin_entender_ofrece_ejemplos(app, datos_aislados):
    from descargador.ui.paginas.buscar import EJEMPLOS_ANIMO, PaginaBuscar
    from PySide6.QtWidgets import QLabel
    ctx, v = _montar(app)
    pagina = PaginaBuscar(ctx, "zzzz qqqq", "animo")
    textos = [l.text() for l in pagina.findChildren(QLabel)]
    assert any("No entendí" in t for t in textos)
    from descargador.ui.componentes import Chip
    assert {c.text() for c in pagina.findChildren(Chip)} >= set(EJEMPLOS_ANIMO)


def test_canciones_de_busqueda_tienen_boton_seleccionar(app, datos_aislados):
    from descargador.ui.paginas import buscar as B
    from PySide6.QtWidgets import QPushButton
    ctx, v = _montar(app)
    pagina = B.PaginaBuscar.__new__(B.PaginaBuscar)
    B.Pagina.__init__(pagina, ctx)
    pagina.consulta, pagina.filtro = "x", "canciones"
    from PySide6.QtWidgets import QVBoxLayout, QWidget
    pagina.zona = QWidget()
    pagina.zv = QVBoxLayout(pagina.zona)
    pagina.cuerpo.addWidget(pagina.zona)
    pagina._resultados([_pista(1), _pista(2)])
    boton = next(b for b in pagina.findChildren(QPushButton) if b.text().strip() == "Seleccionar")
    pagina.resize(1000, 700)
    pagina.show()
    boton.click()
    from descargador.ui.componentes import ListaPistas
    assert pagina.findChildren(ListaPistas)[0].modo_sel


def test_biblioteca_muestra_las_listas_inteligentes_y_los_botones(app, datos_aislados):
    from descargador import listas_inteligentes as LI
    from descargador.ui.paginas.biblioteca import PaginaBiblioteca
    from PySide6.QtWidgets import QPushButton
    ctx, v = _montar(app)
    LI.guardar(ctx.coleccion, dict(LI.nueva("Para correr"), reglas=[{"campo": "bpm", "op": "mayor", "valor": 140}]))
    pagina = PaginaBiblioteca(ctx)
    textos = {b.text().strip() for b in pagina.findChildren(QPushButton)}
    assert {"Lista inteligente", "Canciones repetidas", "Arreglar etiquetas"} <= textos
    from descargador.ui.componentes import Tarjeta
    tarjetas = [t.el for t in pagina.findChildren(Tarjeta)]
    assert any(e.get("tipo") == "lista_inteligente" and e["subtitulo"] == "Lista inteligente • 1 regla"
               for e in tarjetas)


def test_rutas_de_la_biblioteca_crean_cada_pantalla(app, datos_aislados, monkeypatch):
    from descargador.ui.paginas import biblioteca_rutas as R
    from descargador.ui.paginas import duplicados as D
    monkeypatch.setattr(D.PaginaDuplicados, "buscar", lambda self, solo_lo_guardado=False: None)
    ctx, v = _montar(app)
    assert R.fabricar(ctx, {"pagina": "nada"}) is None
    assert type(R.fabricar(ctx, {"pagina": "duplicados"})).__name__ == "PaginaDuplicados"
    assert type(R.fabricar(ctx, {"pagina": "etiquetas"})).__name__ == "PaginaEtiquetas"
    p = R.fabricar(ctx, {"pagina": "lista_inteligente", "id": "no-existe"})
    assert type(p).__name__ == "PaginaListaInteligente" and p.lista is None
