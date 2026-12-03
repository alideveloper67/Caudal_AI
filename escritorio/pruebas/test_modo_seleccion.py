# -*- coding: utf-8 -*-
"""Modo selección: marcar varias canciones en cualquier lista y descargarlas, quitarlas,
borrarlas, guardarlas en una lista o llevarlas al DJ. Sin red, sin mpv y sin ventanas
visibles (Qt 'offscreen'), con datos temporales."""

import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")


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


def _pista(n, archivo="", descarga_id=None):
    p = {"tipo": "pista", "clave": f"yt:vid{n:08d}", "video_id": f"vid{n:08d}",
         "titulo": f"Canción {n}", "artista": "Artista", "duracion": 200, "miniatura": ""}
    if archivo:
        p["archivo"] = archivo
        p["descarga_id"] = descarga_id
    return p


class _Aviso:
    def __init__(self):
        self.textos = []

    def mostrar(self, texto, ms=0, accion=None, al_pulsar=None):
        self.textos.append((texto, accion, al_pulsar))


def _montar(app):
    """Contexto real + una ventana de mentira que sabe navegar al Mezclador."""
    from PySide6.QtWidgets import QWidget
    from descargador import mpv_carga
    mpv_carga.modulo = lambda: None
    from descargador.coleccion import Coleccion
    from descargador.config import Ajustes
    from descargador.historial import Historial
    from descargador.motor import Gestor
    from descargador.reproduccion import Reproductor
    from descargador.ui import estilos
    from descargador.ui.contexto import Contexto
    ajustes = Ajustes()
    estilos.aplicar_aspecto(ajustes["acento"], ajustes["fondo"])
    historial, coleccion = Historial(), Coleccion()
    ctx = Contexto(ajustes, historial, coleccion, Gestor(ajustes, historial),
                   Reproductor(ajustes, coleccion))

    class Ventana(QWidget):
        def __init__(self):
            super().__init__()
            self.aviso = _Aviso()
            self.historia, self.indice = [], -1

        def navegar(self, destino, reemplazar=False):
            if destino.get("pagina") == "mezclador":
                if not (self.historia and self.historia[self.indice][0] == destino):
                    from descargador.ui.paginas.mezclador import PaginaMezclador
                    self.historia.append((destino, PaginaMezclador(ctx)))
                    self.indice = len(self.historia) - 1

    ventana = Ventana()
    ventana.resize(1200, 800)
    ventana.show()
    ctx.ventana = ventana
    return ctx, ventana


def _lista(ctx, ventana, n=6):
    from descargador.ui.componentes import ListaPistas
    lista = ListaPistas(ctx, mostrar_album=False)
    lista.setParent(ventana)
    lista.resize(900, 500)
    lista.set_pistas([_pista(i) for i in range(1, n + 1)])
    lista.show()
    return lista


def test_marcar_desmarcar_y_tramo_con_mayus(app, datos_aislados):
    ctx, v = _montar(app)
    lista = _lista(ctx, v)
    cambios = []
    lista.seleccion_cambio.connect(cambios.append)
    assert not lista.modo_sel and lista.n_elegidas() == 0
    lista._marcar(1)                                  # Ctrl+clic o «Seleccionar…»: entra al modo
    assert lista.modo_sel and lista.n_elegidas() == 1
    lista._marcar(4, True)                            # Mayús+clic: del 1 al 4
    assert [p["titulo"] for p in lista.elegidas()] == ["Canción 2", "Canción 3", "Canción 4", "Canción 5"]
    lista._marcar(2)                                  # desmarca una
    assert lista.n_elegidas() == 3 and cambios[-1] == 3
    assert all(f.modo_sel for f in lista.filas)
    assert [f.marcada for f in lista.filas] == [False, True, False, True, True, False]
    lista.seleccionar_todo(True)
    assert lista.n_elegidas() == 6
    lista.seleccionar_todo(False)
    assert lista.n_elegidas() == 0 and lista.modo_sel
    lista.salir_seleccion()
    assert not lista.modo_sel and not any(f.modo_sel for f in lista.filas)


def test_el_clic_real_en_la_fila_marca_en_modo_seleccion_y_no_arrastra(app, datos_aislados):
    from PySide6.QtCore import QPoint, Qt
    from PySide6.QtTest import QTest
    ctx, v = _montar(app)
    lista = _lista(ctx, v)
    app.processEvents()
    fila = lista.filas[2]
    # Ctrl+clic en una fila fuera del modo selección: entra y marca esa
    QTest.mouseClick(fila, Qt.LeftButton, Qt.ControlModifier, QPoint(300, 28))
    assert lista.modo_sel and lista.n_elegidas() == 1 and fila.marcada
    # clic normal en otra: la marca (no reproduce)
    reproducidas = []
    lista.al_reproducir = reproducidas.append
    QTest.mouseClick(lista.filas[3], Qt.LeftButton, Qt.NoModifier, QPoint(300, 28))
    assert lista.n_elegidas() == 2 and reproducidas == []
    # doble clic en modo selección no reproduce
    QTest.mouseDClick(lista.filas[4], Qt.LeftButton, Qt.NoModifier, QPoint(300, 28))
    assert reproducidas == []
    # clic otra vez en una marcada: la desmarca
    QTest.mouseClick(fila, Qt.LeftButton, Qt.NoModifier, QPoint(300, 28))
    assert not fila.marcada


def test_barra_cuenta_todas_ninguna_y_se_va_al_terminar(app, datos_aislados):
    ctx, v = _montar(app)
    lista = _lista(ctx, v)
    lista._marcar(0)
    barra = ctx.barra_seleccion()
    app.processEvents()
    assert barra.isVisible() and barra.et_cuenta.text() == "1 seleccionada"
    assert barra.bt_todas.text() == "Todas"
    barra._todas()
    assert barra.et_cuenta.text() == "6 seleccionadas" and barra.bt_todas.text() == "Ninguna"
    barra._todas()
    assert lista.n_elegidas() == 0
    assert not barra.bt_bajar.isEnabled() and not barra.bt_dj.isEnabled()
    lista._marcar(1)
    assert barra.bt_bajar.isEnabled()
    barra.ocultar_y_salir()
    assert not barra.isVisible() and not lista.modo_sel
    lista._marcar(1)                                  # y se puede volver a entrar
    assert barra.isVisible()
    lista.salir_seleccion()
    assert not barra.isVisible()


def test_una_lista_nueva_en_seleccion_termina_la_anterior(app, datos_aislados):
    ctx, v = _montar(app)
    a, b = _lista(ctx, v), _lista(ctx, v)
    a._marcar(0)
    b._marcar(0)
    assert not a.modo_sel and b.modo_sel and ctx.barra_seleccion().lista is b


def test_la_seleccion_sobrevive_a_reordenar_y_se_va_con_la_lista(app, datos_aislados):
    ctx, v = _montar(app)
    lista = _lista(ctx, v)
    lista._marcar(0)
    lista._marcar(2)
    pistas = list(reversed(lista.pistas))
    lista.set_pistas(pistas)                          # otro orden: siguen marcadas las mismas
    assert [p["titulo"] for p in lista.elegidas()] == ["Canción 3", "Canción 1"]
    lista.set_pistas(pistas[-2:])                     # quedan la 2 y la 1: la 3 desaparece y se descuenta
    assert lista.n_elegidas() == 1
    lista.setVisible(False)
    ctx.barra_seleccion()._vigilar()                  # la lista ya no se ve: la selección termina
    assert not lista.modo_sel


def test_quitar_varias_de_una_lista_con_un_solo_deshacer(app, datos_aislados):
    ctx, v = _montar(app)
    col = ctx.coleccion
    pistas = [_pista(i) for i in range(1, 6)]
    lid = col.crear_lista("Prueba")
    col.agregar_a_lista(lid, pistas)
    assert ctx.quitar_varias_de_lista(lid, [pistas[1], pistas[3]]) == 2
    assert [p["clave"] for p in col.pistas_de_lista(lid)] == [pistas[i]["clave"] for i in (0, 2, 4)]
    texto, accion, deshacer = v.aviso.textos[-1]
    assert "2 canciones quitadas" in texto and accion == "Deshacer"
    deshacer()
    assert [p["clave"] for p in col.pistas_de_lista(lid)] == [p["clave"] for p in pistas]   # mismo orden


def test_me_gusta_en_bloque_y_su_deshacer(app, datos_aislados):
    ctx, v = _montar(app)
    pistas = [_pista(i) for i in range(1, 5)]
    assert ctx.guardar_varios_me_gusta(pistas) == 4
    assert all(ctx.coleccion.me_gusta(p["clave"]) for p in pistas)
    assert ctx.guardar_varios_me_gusta(pistas) == 0              # ya estaban
    v.aviso.textos[-1] if v.aviso.textos else None
    assert ctx.quitar_varios_me_gusta(pistas[:2]) == 2
    assert [ctx.coleccion.me_gusta(p["clave"]) for p in pistas] == [False, False, True, True]
    v.aviso.textos[-1][2]()                                      # Deshacer
    assert all(ctx.coleccion.me_gusta(p["clave"]) for p in pistas)


def test_borrar_varios_del_disco_borra_archivos_y_registros(app, datos_aislados, tmp_path):
    ctx, v = _montar(app)
    pistas = []
    for i in range(1, 4):
        ruta = tmp_path / f"c{i}.mp3"
        ruta.write_bytes(b"x" * 10)
        ident = ctx.historial.agregar(f"https://youtu.be/vid{i:08d}", f"Canción {i}", "Artista", str(ruta),
                                      tamano=10, duracion=200, calidad="MP3", es_audio=True)
        pistas.append(_pista(i, str(ruta), ident))
    assert ctx.borrar_varios_del_disco(pistas[:2]) == 2
    assert not (tmp_path / "c1.mp3").exists() and not (tmp_path / "c2.mp3").exists()
    assert (tmp_path / "c3.mp3").exists()
    # una pista sin archivo propio no se toca y se avisa
    assert ctx.borrar_varios_del_disco([_pista(9)]) == 0


def test_borrar_varios_respeta_el_no_del_cuadro(app, datos_aislados, tmp_path, monkeypatch):
    from PySide6.QtWidgets import QMessageBox
    monkeypatch.setattr(QMessageBox, "question", staticmethod(lambda *a, **k: QMessageBox.No))
    ctx, v = _montar(app)
    ruta = tmp_path / "a.mp3"
    ruta.write_bytes(b"x")
    ident = ctx.historial.agregar("https://youtu.be/vid00000001", "A", "B", str(ruta), tamano=1,
                                  duracion=10, calidad="MP3", es_audio=True)
    assert ctx.borrar_varios_del_disco([_pista(1, str(ruta), ident)]) == 0
    assert ruta.exists()


def test_llevar_al_dj_mezcla_o_solo_lleva(app, datos_aislados):
    ctx, v = _montar(app)
    pistas = [_pista(i) for i in range(1, 5)]
    for p in pistas:
        ctx.coleccion.recordar(p)
    avisos = []
    ctx.aviso.connect(avisos.append)
    # con una sola canción no se puede mezclar, pero sí llevarla
    assert ctx.mezclar_con_dj(pistas[:1], "x") is False and "al menos dos" in avisos[-1]
    assert ctx.mezclar_con_dj(pistas[:1], "x", solo_llevar=True) is True
    pagina = v.historia[v.indice][1]
    assert [p["clave"] for p in pagina.pistas] == [pistas[0]["clave"]]
    # llevar sin mezclar suma al set; repetir no duplica
    ctx.mezclar_con_dj(pistas[:3], "x", solo_llevar=True)
    assert len(pagina.pistas) == 3
    # mezclar rehace la mesa con la selección y deja un paso por unión
    llamadas = []
    pagina.mezclar_como_dj = lambda perfil=None: llamadas.append(perfil)
    assert ctx.mezclar_con_dj(pistas, "Mi lista", "club") is True
    assert len(pagina.pistas) == 4 and len(pagina.pasos) == 3 and llamadas == ["club"]
    assert pagina.campo_nombre.text().startswith("Mi lista")


def test_la_barra_manda_la_seleccion_al_dj_y_termina(app, datos_aislados):
    ctx, v = _montar(app)
    lista = _lista(ctx, v, 5)
    lista.contexto = {"tipo": "mi_lista", "id": 1, "titulo": "Fiesta"}
    for i in (0, 1, 2):
        lista._marcar(i)
    barra = ctx.barra_seleccion()
    pagina_llamadas = []
    original = ctx.mezclar_con_dj
    ctx.mezclar_con_dj = lambda *a, **k: (pagina_llamadas.append((len(a[0]), a[1], a[2:])), True)[1]
    barra._mezclar("suave")
    ctx.mezclar_con_dj = original
    assert pagina_llamadas == [(3, "Fiesta", ("suave", False))]
    assert not lista.modo_sel and not barra.isVisible()


def test_acciones_extra_de_la_pagina_aparecen_en_la_barra_y_actuan(app, datos_aislados):
    ctx, v = _montar(app)
    lista = _lista(ctx, v)
    hechas = []
    lista.acciones_sel = lambda: [("papelera", "Quitar de la lista", lambda ps: hechas.append(len(ps)))]
    lista._marcar(0)
    lista._marcar(1)
    barra = ctx.barra_seleccion()
    assert barra.zona_extra.count() == 1
    boton = barra.zona_extra.itemAt(0).widget()
    assert boton.isEnabled()
    boton.click()
    assert hechas == [2] and not lista.modo_sel


def test_pagina_coleccion_ofrece_quitar_en_mi_lista_y_borrar_en_disco(app, datos_aislados):
    from descargador.ui.paginas.coleccion import PaginaColeccion
    ctx, v = _montar(app)
    col = ctx.coleccion
    pistas = [_pista(i) for i in range(1, 4)]
    lid = col.crear_lista("Mía")
    col.agregar_a_lista(lid, pistas)
    pagina = PaginaColeccion(ctx, {"pagina": "mi_lista", "id": lid}, v)
    pagina.resize(1000, 700)
    pagina.show()
    app.processEvents()
    assert pagina.lista is not None and pagina.bt_seleccionar.isEnabled()
    pagina.bt_seleccionar.click()
    assert pagina.lista.modo_sel
    pagina.lista._marcar(0)
    barra = ctx.barra_seleccion()
    extras = [barra.zona_extra.itemAt(i).widget().text() for i in range(barra.zona_extra.count())]
    assert extras == ["Quitar de la lista", "Mover a otra lista"] or extras == ["", ""]   # sin texto si es angosta
    barra.zona_extra.itemAt(0).widget().click()
    assert len(col.pistas_de_lista(lid)) == 2
    me = PaginaColeccion(ctx, {"pagina": "me_gusta"}, v)
    assert [a[1] for a in me._acciones_seleccion()] == ["Quitar de Tus me gusta"]
    disco = PaginaColeccion(ctx, {"pagina": "disco", "solo": True}, v)
    assert [a[1] for a in disco._acciones_seleccion()] == ["Borrar del disco"]
