# -*- coding: utf-8 -*-
"""Ventana «Mashup automático» dentro de la ventana real de Caudal (sin pantalla): el botón del Mezclador, las
parejas con su explicación, la estimación de cuánto canta cada una, crear el mashup de verdad (separación + ffmpeg)
con su barra y el resultado, que entra en «En tu disco» y se comparte con la página de subir ya rellenada.

Las capturas se guardan en la carpeta de la variable CAUDAL_CAPTURAS (si existe) para revisarlas a ojo.
"""

import os
import sys
import time
from pathlib import Path

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from descargador import mashup as M  # noqa: E402

needs_ffmpeg = pytest.mark.skipif(not M._ffmpeg(), reason="sin ffmpeg")


@pytest.fixture(autouse=True)
def _sin_cuadros_modales(monkeypatch):
    from PySide6.QtWidgets import QMessageBox
    monkeypatch.setattr(QMessageBox, "warning", staticmethod(lambda *a, **k: 0))
    monkeypatch.setattr(QMessageBox, "information", staticmethod(lambda *a, **k: 0))
    monkeypatch.setattr(QMessageBox, "question", staticmethod(lambda *a, **k: QMessageBox.Yes))


@pytest.fixture(scope="module")
def app():
    from PySide6.QtWidgets import QApplication
    return QApplication.instance() or QApplication([])


def _capturar(widget, nombre, carpeta):
    from PySide6.QtWidgets import QApplication
    _esperar(QApplication.instance(), lambda: False, 0.5)      # el velo del cambio de página se desvanece en 300 ms
    destino = Path(os.environ.get("CAUDAL_CAPTURAS") or carpeta)
    destino.mkdir(parents=True, exist_ok=True)
    widget.grab().save(str(destino / nombre))


def _esperar(app, condicion, segundos):
    fin = time.time() + segundos
    while time.time() < fin:
        app.processEvents()
        if condicion():
            return True
        time.sleep(0.02)
    return condicion()


def _contexto(app):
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
    app.setStyleSheet(estilos.hoja())
    historial, coleccion = Historial(), Coleccion()
    return Contexto(ajustes, historial, coleccion, Gestor(ajustes, historial), Reproductor(ajustes, coleccion))


def _canciones(carpeta):
    """Tres canciones sintéticas: una cantada (120 BPM) y dos instrumentales a 124 BPM (misma tonalidad y dos
    semitonos más arriba). Devuelve (pistas, análisis)."""
    import senales_mashup as SM
    from descargador import analisis_audio as aa
    datos = [("a", "Luz de neón", "Voz Sintética", (120.0, 9, "menor"), dict(voz=True, estilo="a")),
             ("b", "Noche cálida", "Banda Prueba", (124.0, 9, "menor"),
              dict(voz=False, estilo="b", desfase=0.45, semilla=11)),
             ("c", "Marea alta", "Banda Prueba", (124.0, 11, "menor"),
              dict(voz=False, estilo="b", desfase=0.45, semilla=11))]
    pistas, analisis = [], {}
    for k, titulo, artista, (bpm, tonica, modo), op in datos:
        x, _v = SM.cancion(bpm, tonica, modo, **op)
        ruta = Path(carpeta) / f"{k}.wav"
        SM.escribir_wav(ruta, x)
        p = {"tipo": "pista", "clave": f"local:prueba-{k}", "titulo": titulo, "artista": artista,
             "archivo": str(ruta), "duracion": int(x.shape[1] / SM.TASA), "miniatura": "", "es_audio": True}
        pistas.append(p)
        analisis[p["clave"]] = aa.analizar_fuente({"archivo": str(ruta)}, M._ffmpeg())
    return pistas, analisis


@needs_ffmpeg
def test_mashup_desde_el_mezclador_de_punta_a_punta(app, tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path / "appdata"))
    from descargador import analisis_audio as aa
    from descargador import social
    from descargador.ui.mashup_ui import DialogoMashup, TarjetaPar
    from descargador.ui.ventana import Ventana
    from PySide6.QtWidgets import QAbstractScrollArea, QListView
    ctx = _contexto(app)
    ctx.ajustes["carpeta"] = str(tmp_path / "musica")
    pistas, analisis = _canciones(tmp_path)
    for p in pistas:
        aa.guardar_analisis(ctx.coleccion, p, {k: v for k, v in analisis[p["clave"]].items() if k != "version"})
    sonado = []
    monkeypatch.setattr(ctx.reproductor, "probar_tramo", lambda p, i, s=12.0: sonado.append(("prueba", p, i, s)))
    monkeypatch.setattr(ctx.reproductor, "reproducir_pista",
                        lambda p, contexto=None, modo=None, con_radio=True: sonado.append(("play", p)))

    v = Ventana(ctx)
    v.resize(1440, 900)
    v.show()
    app.processEvents()
    v.navegar({"pagina": "mezclador"})
    app.processEvents()
    pag = v.pila.currentWidget()
    assert type(pag).__name__ == "PaginaMezclador"
    pag.anadir(pistas)
    app.processEvents()
    assert pag.bt_mashup.isVisible() and pag.bt_mashup.text().strip() == "Mashup automático"
    _capturar(v, "mashup_0_mezclador.png", tmp_path)

    d = pag.abrir_mashup(ejecutar=False)
    assert isinstance(d, DialogoMashup)
    d.show()
    app.processEvents()
    assert d.c_fuente.currentData() == "set" and len(d.pistas) == 3
    assert not d.bt_crear.isEnabled()                       # aún no hay pareja elegida
    assert len(d.pares) >= 2
    _capturar(d, "mashup_1a_sin_voces.png", tmp_path)
    # cuánto canta cada candidata: un trozo, en segundo plano (y se guarda para la próxima vez)
    assert _esperar(app, lambda: d._midiendo_voz is None and not d._cola_voz, 180)
    voces = M.leer_voces(ctx.coleccion)
    print("\nvoces estimadas:", voces)
    assert voces.get("local:prueba-a", 0) > 0.3
    assert voces.get("local:prueba-b", 1) < 0.1 if "local:prueba-b" in voces else True
    titulos = [M.texto_par(p)[0] for p in d.pares]
    print("parejas:", [(t, round(p["puntos"], 1)) for t, p in zip(titulos, d.pares)])
    assert titulos[0] == "Voz de «Luz de neón» sobre la música de «Noche cálida»"
    assert "Voz de «Noche cálida»" not in " ".join(titulos)          # la instrumental no sale de voz
    assert all(p["a"]["clave"] == "local:prueba-a" for p in d.pares)
    tarjetas = d.tarjetas
    assert len(tarjetas) == len(d.pares) and all(isinstance(t, TarjetaPar) and t.accessibleName() for t in tarjetas)
    # todo lo que es una lista o un desplegable, oscuro
    for w in d.findChildren(QAbstractScrollArea) + d.c_fuente.findChildren(QListView):
        fondo = w.palette().color(w.backgroundRole()) if not w.viewport() else \
            w.viewport().palette().color(w.viewport().backgroundRole())
        assert fondo.lightness() < 90, f"{type(w).__name__} con fondo claro"
    _capturar(d, "mashup_1_parejas.png", tmp_path)

    # elegir la primera y probar 20 s
    tarjetas[0].elegida.emit(0)
    assert d.bt_crear.isEnabled()
    assert d.et_pie.text().startswith("Voz de Luz de neón sobre la música de Noche cálida · 8B→8B · 120→124 BPM")
    _capturar(d, "mashup_2_elegida.png", tmp_path)
    d.empezar(previa=True)
    assert d.caja_trabajo.isVisible() and not d.bt_crear.isEnabled() and not d.c_fuente.isEnabled()
    assert _esperar(app, lambda: d.barra.value() > 50, 120)
    _capturar(d, "mashup_3_trabajando.png", tmp_path)
    assert _esperar(app, lambda: not d.trabajando() and d.tarea is None, 300)
    assert sonado and sonado[-1][0] == "prueba"
    assert sonado[-1][1]["archivo"].endswith(".mp3") and os.path.exists(sonado[-1][1]["archivo"])
    assert sonado[-1][3] == pytest.approx(20.5, abs=0.2)

    # crear el mashup entero
    d.empezar(previa=False)
    assert _esperar(app, lambda: not d.trabajando() and d.tarea is None, 300)
    assert d.caja_resultado.isVisible(), d.et_pie.text()
    res = d.resultado
    assert Path(res["archivos"]["flac"]).parent == tmp_path / "musica" / "Mashups"
    assert os.path.exists(res["archivos"]["mp3"])
    assert Path(res["archivos"]["flac"]).with_suffix(".png").exists()           # su carátula
    # entra en la colección como una canción del disco
    pr = d.pista_resultado
    assert pr["clave"].startswith("local:") and pr["titulo"] == res["titulo"]
    fila = ctx.historial.con.execute("SELECT titulo, archivo, caratula FROM descargas WHERE archivo = ?",
                                     (res["archivos"]["flac"],)).fetchone()
    assert fila is not None and fila[2].endswith(".png")
    hechos = M.leer_hechos(ctx.coleccion)
    assert hechos and hechos[0]["archivo"] == res["archivos"]["flac"]
    _capturar(d, "mashup_4_resultado.png", tmp_path)
    d.bt_res_play.click()
    assert sonado[-1][0] == "play" and sonado[-1][1]["clave"] == pr["clave"]

    # compartir: la página de subir de siempre, ya rellenada (los derechos los marca la persona)
    class _Social:
        def publica_directo(self):
            return False

        def ver_perfil(self, *a, **k):
            return {"subidas": []}
    monkeypatch.setattr(social, "social_de", lambda ctx: _Social())
    d.bt_res_compartir.click()
    app.processEvents()
    sub = v.pila.currentWidget()
    assert type(sub).__name__ == "PaginaSubirMusica"
    assert sub.ruta_audio == res["archivos"]["mp3"] and sub.ruta_portada
    assert sub.titulo_c.text() == res["titulo"] and sub.album.text() == "Mashups de Caudal"
    assert not sub.chk.isChecked() and not sub.bt_subir.isEnabled()
    assert "permiso" in sub.estado.text()
    sub.chk.setChecked(True)
    assert sub.bt_subir.isEnabled()
    app.processEvents()
    _capturar(v, "mashup_5_compartir.png", tmp_path)
    v.close()


def test_portada_y_textos_sin_canciones(app, tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path / "appdata"))
    from PySide6.QtGui import QImage
    from descargador.ui.mashup_ui import DialogoMashup, dibujar_portada
    ruta = dibujar_portada(tmp_path / "p.png", "Una canción con un título larguísimo que no cabe", "Otra")
    img = QImage(ruta)
    assert img.width() == img.height() == 600
    ctx = _contexto(app)
    d = DialogoMashup(ctx, [])
    d.show()
    app.processEvents()
    assert d.c_fuente.currentData() == "gusta"                # sin set, empieza por Tus me gusta
    assert not d.pares and "al menos dos canciones" in d._texto_sin_pares()
    assert not d.bt_crear.isEnabled() and not d.bt_previa.isEnabled()
    _capturar(d, "mashup_vacio.png", tmp_path)
    d.reject()
