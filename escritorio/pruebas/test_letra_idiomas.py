# -*- coding: utf-8 -*-
"""Idiomas de la letra en el escritorio: capas (original · pronunciación · traducción), el modo aprender
(tocar una palabra), «Mis palabras» y el relleno palabra a palabra. Qt offscreen y sin internet."""

import os
import sys
import time

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, QPointF, Qt, Signal  # noqa: E402
from PySide6.QtGui import QColor, QImage  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

LRC = [(12000, "사랑해 너를 정말"), (16000, "Cuando la noche cae"), (20500, "te busco entre la gente"),
       (25000, "baila conmigo")]


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


class _R(QObject):
    pista_cambio = Signal(object)
    posicion_cambio = Signal(float)
    estado_cambio = Signal(str)

    def __init__(self):
        super().__init__()
        self.actual = None
        self.estado = "sonando"
        self.velocidad = 1.0
        self._posicion = 0.0

    def buscar(self, s):
        self._posicion = s
        self.posicion_cambio.emit(s)


class _Aj(dict):
    def guardar(self):
        pass


class _Ctx:
    def __init__(self):
        self.reproductor = _R()
        self.ajustes = _Aj(traducir_letra=False, letra_sincronia_auto=False)
        self.avisos = []

    def avisar(self, texto, deshacer=None):
        self.avisos.append(texto)


def bombear(app, seg):
    fin = time.time() + seg
    while time.time() < fin:
        app.processEvents()
        time.sleep(0.005)


@pytest.fixture
def almacen(tmp_path, monkeypatch):
    from descargador import palabras_aprendidas
    a = palabras_aprendidas.PalabrasAprendidas(tmp_path / "palabras.json")
    monkeypatch.setattr(palabras_aprendidas, "_GLOBAL", a)
    return a


@pytest.fixture
def pagina(app, monkeypatch, tmp_path, almacen):
    from descargador import catalogo, traductor
    from descargador.ui import imagenes, letra_viva as L
    monkeypatch.setattr(catalogo, "letras", lambda p: {"sincronizada": True, "lineas": LRC, "texto": "",
                                                       "fuente": "LRCLIB"})
    por = QImage(40, 40, QImage.Format_RGB32)
    por.fill(QColor("#DB2777"))
    monkeypatch.setattr(imagenes, "imagen", lambda url, cb: cb(por))
    monkeypatch.setattr(imagenes, "pedir", lambda *a, **k: None)
    monkeypatch.setattr(L, "carpeta_imagenes", lambda: str(tmp_path))
    monkeypatch.setattr(traductor, "traducir", lambda clave, lineas, destino="es":
                        [f"(es) {x}" for x in lineas])
    monkeypatch.setattr(traductor, "pronunciar", lambda clave, lineas:
                        ["saranghae neoreul jeongmal" if "사랑" in x else "" for x in lineas])
    L.CACHE_LETRAS.clear()
    ctx = _Ctx()
    pag = L.PaginaLetra(ctx)
    pag.resize(1100, 680)
    pag.show()
    pista = {"clave": "yt:kpop", "video_id": "kpop", "titulo": "Amor", "artista": "Luna", "miniatura": "u"}
    ctx.reproductor.actual = pista
    ctx.reproductor.pista_cambio.emit(pista)
    bombear(app, 0.4)
    yield pag, ctx
    pag.close()
    pag.deleteLater()


# ------------------------------------------------------------------ lo puro

def test_elegir_capas():
    from descargador.ui.letra_idiomas import elegir_capas
    aj = {"traducir_letra": True, "letra_pronunciacion": True, "letra_ver_original": True}
    assert elegir_capas("사랑해", "saranghae", "te amo", aj) == ("사랑해", [("pron", "saranghae"), ("trad", "te amo")])
    aj["letra_ver_original"] = False
    assert elegir_capas("사랑해", "saranghae", "te amo", aj) == ("saranghae", [("trad", "te amo")])
    # una línea que ya está en letras latinas no se queda vacía
    assert elegir_capas("Baby", "", "", aj) == ("Baby", [])
    aj["letra_pronunciacion"] = False
    assert elegir_capas("사랑해", "saranghae", "te amo", aj) == ("te amo", [])
    # todo apagado: el original
    assert elegir_capas("사랑해", "x", "y", {"traducir_letra": False, "letra_ver_original": False}) == ("사랑해", [])


def test_palabra_en_mide_como_se_pinta():
    from descargador.ui.letra_idiomas import palabra_en
    ancho = lambda t: 10.0 * len(t)                       # noqa: E731 - cada letra 10 px, el espacio también
    assert palabra_en("hola, mundo bonito", ancho, 5)[:2] == (0, "hola")
    assert palabra_en("hola, mundo bonito", ancho, 75)[:2] == (1, "mundo")
    assert palabra_en("hola, mundo bonito", ancho, 125)[:2] == (2, "bonito")
    assert palabra_en("hola, mundo bonito", ancho, 400) is None
    assert palabra_en("— hola", ancho, 3) is None          # un guion suelto no es una palabra


def test_preparar_lineas_con_palabras_reales():
    from descargador import palabras_letra
    from descargador.ui.letra_viva import preparar_lineas
    datos = palabras_letra.poner({"sincronizada": True, "lineas": LRC}, LRC,
                                 [None, [[0, 300], [400, 700], [1800, 2400], [2500, 3100]], None, None])
    lineas, _s = preparar_lineas(datos)
    noche = next(l for l in lineas if l["texto"] == "Cuando la noche cae")
    assert noche["palabras"][2] == (17800, 18400)
    assert noche["canto"] == 3100                         # acaba con la última palabra
    assert "palabras" not in next(l for l in lineas if l["texto"] == "baila conmigo")


# ------------------------------------------------------------------ la página

def test_pronunciacion_y_traduccion_bajo_cada_verso(app, pagina):
    from descargador.ui import letra_idiomas
    pag, ctx = pagina
    lz = pag.lienzo
    letra_idiomas.poner(ctx, "letra_pronunciacion", True)
    letra_idiomas.poner(ctx, "traducir_letra", True)
    bombear(app, 0.4)
    assert pag.bt_traducir.isChecked()                     # el botón se entera aunque no lo tocaran a él
    lz._repartir()
    k = next(i for i, l in enumerate(lz.lineas) if "사랑" in l["texto"])
    # se compara el texto, no dónde parte el renglón (depende del ancho y la fuente del equipo)
    assert " ".join(lz._items[k]["pr"]) == "saranghae neoreul jeongmal"
    assert lz._items[k]["tr"] == ["(es) 사랑해 너를 정말"]
    j = next(i for i, l in enumerate(lz.lineas) if l["texto"] == "baila conmigo")
    assert lz._items[j]["pr"] == []                        # en letras latinas: sin pronunciación
    # sin el original: lo grande es la pronunciación
    letra_idiomas.poner(ctx, "letra_ver_original", False)
    bombear(app, 0.3)
    lz._repartir()
    assert " ".join(lz._items[k]["filas"]) == "saranghae neoreul jeongmal"
    # apagar las tres a la vez no deja la letra en blanco
    letra_idiomas.poner(ctx, "letra_pronunciacion", False)
    letra_idiomas.poner(ctx, "traducir_letra", False)
    assert ctx.ajustes["letra_ver_original"] is True
    assert not pag.bt_traducir.isChecked()


def _buscar_palabra(lz, palabra):
    for y in range(0, lz.height(), 3):
        for x in range(0, lz.width(), 5):
            w = lz.palabra_en(QPointF(x, y))
            if w is not None and w[3] == palabra:
                return QPointF(x, y)
    return None


def test_modo_aprender_toca_una_palabra_y_la_guarda(app, pagina, almacen, monkeypatch):
    from descargador import traductor
    from descargador.ui import letra_idiomas
    pag, ctx = pagina
    lz = pag.lienzo
    monkeypatch.setattr(traductor, "traducir_palabra", lambda p, d="es", i="": {
        "palabra": p, "pronunciacion": "", "significado": "noche" if p == "noche" else "?", "idioma": "es"})
    ctx.reproductor.posicion_cambio.emit(17.0)
    bombear(app, 0.6)
    letra_idiomas.poner(ctx, "letra_aprender", True)
    bombear(app, 0.6)
    punto = _buscar_palabra(lz, "noche")
    assert punto is not None, "la palabra tenía que poder tocarse"
    t = lz.abrir_palabra(lz.palabra_en(punto), lz.mapToGlobal(punto.toPoint()))
    bombear(app, 0.5)
    assert t.et_palabra.text() == "noche"
    assert t.estado == "listo" and t.et_sig.text() == "noche"
    t.bt_guardar.click()
    assert almacen.esta("noche", "es")
    assert t.bt_guardar.text().startswith("Guardada")
    assert any("guardada" in a for a in ctx.avisos)
    t.bt_guardar.click()                                   # otro clic: la quita
    assert not almacen.esta("noche", "es")
    t.close()


def test_tarjeta_sin_red_lo_explica(app, almacen, monkeypatch):
    from descargador import traductor
    from descargador.ui.letra_idiomas import TarjetaPalabra
    monkeypatch.setattr(traductor, "traducir_palabra", lambda *a, **k: None)
    t = TarjetaPalabra(_Ctx(), "사랑", "", "sarang")
    t.show()
    t.buscar()
    bombear(app, 0.4)
    assert "conexión" in t.et_sig.text()
    assert t.et_pron.text() == "sarang"
    t.close()


def test_mis_palabras_y_repaso(app, almacen):
    from descargador.ui.letra_idiomas import DialogoMisPalabras
    almacen.guardar("사랑", "ko", "sarang", "amor", "Canción")
    almacen.guardar("밤", "ko", "bam", "noche")
    almacen.guardar("love", "en", "", "amor")
    d = DialogoMisPalabras(almacen=almacen)
    d.resize(480, 560)
    d.show()
    bombear(app, 0.2)

    def textos():
        from PySide6.QtWidgets import QLabel
        return [w.text() for w in d.lista.findChildren(QLabel) if w.isVisibleTo(d)]
    assert d.idioma == "ko"                                 # el idioma con más palabras primero
    assert "amor" in textos() and "noche" in textos()
    d.bt_repasar.setChecked(True)
    bombear(app, 0.1)
    assert "amor" not in textos() and "noche" not in textos()
    d._descubrir(("ko", "밤"))
    bombear(app, 0.1)
    assert "noche" in textos() and "amor" not in textos()
    d._repasada({"palabra": "밤", "idioma": "ko"}, True)
    bombear(app, 0.1)
    assert next(x for x in almacen.todas("ko") if x["palabra"] == "밤")["sabida"]
    d.poner_idioma("en")
    d.bt_repasar.setChecked(False)
    bombear(app, 0.1)
    assert textos()[0] == "love"
    d.close()


def test_mis_palabras_vacio_explica_como_empezar(app, almacen):
    from descargador.ui.letra_idiomas import DialogoMisPalabras
    d = DialogoMisPalabras(almacen=almacen)
    assert "Modo aprender" in d.et_ayuda.text()
    assert not d.bt_repasar.isEnabled()
    d.close()


def test_relleno_palabra_a_palabra(app, pagina):
    from descargador import palabras_letra
    pag, ctx = pagina
    lz = pag.lienzo
    datos = palabras_letra.poner({"sincronizada": True, "lineas": LRC, "fuente": "LRCLIB", "escuchada": True},
                                 LRC, [None, [[0, 300], [400, 700], [1800, 2400], [2500, 3100]], None, None])
    lz._llegaron(lz.clave, datos)
    ctx.reproductor.estado = "pausa"
    ctx.reproductor.posicion_cambio.emit(17.0)
    bombear(app, 0.3)
    k = next(i for i, l in enumerate(lz.lineas) if l["texto"] == "Cuando la noche cae")
    assert lz._actual == k
    ad = lz._adelanto()
    # entre «la» (acaba en 16,7 s) y «noche» (17,8 s) el relleno espera
    a = lz._progreso(k, 17000 - ad)
    b = lz._progreso(k, 17700 - ad)
    assert a == pytest.approx(len("Cuando la ") / len("Cuando la noche cae")) and a == pytest.approx(b)
    assert lz._progreso(k, 18100 - ad) > b + 0.05           # «noche» se va llenando mientras suena
    assert lz._progreso(k, 19200 - ad) == pytest.approx(1.0)
    assert lz._auto_ms() == 0                               # tiempos de esta grabación: no se corren


def test_boton_idiomas_en_la_cabecera_cabe(app, pagina):
    pag, _ctx = pagina
    for ancho in (1100, 720, 560):
        pag.resize(ancho, 640)
        bombear(app, 0.15)
        b = pag.bt_traducir
        assert b.isVisible()
        assert b.geometry().right() <= pag.width()
    pag.bt_traducir.menu_idiomas.aboutToShow.emit()
    nombres = [a.text() for a in pag.bt_traducir.menu_idiomas.actions()]
    assert "Original" in nombres and "Pronunciación" in nombres and "Traducción" in nombres
    assert any(n.startswith("Modo aprender") for n in nombres) and any(n.startswith("Mis palabras") for n in nombres)
