# -*- coding: utf-8 -*-
"""El karaoke con los tiempos reales de cada palabra, la pronunciación bajo el verso y el modo aprender.
Sin red, sin audio y sin micrófono."""

import os
import sys
import tempfile

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", r"C:\Windows\Fonts")
os.environ.setdefault("APPDATA", tempfile.mkdtemp(prefix="caudal_pruebas_"))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PySide6.QtCore import QPointF  # noqa: E402
from PySide6.QtGui import QImage  # noqa: E402

import test_karaoke as base  # noqa: E402
from test_karaoke import app  # noqa: E402,F401
from descargador import palabras_letra  # noqa: E402

LRC = [(12000, "사랑해 너를 정말 많이"), (16000, "Cuando la noche cae"), (20500, "te busco entre la gente"),
       (40000, "baila conmigo")]
REALES = [[[0, 400], [900, 1300], [2600, 3000], [3100, 3500]], None, None, None]


@pytest.fixture
def pagina(app, monkeypatch, tmp_path):                           # noqa: F811
    from descargador import catalogo, paleta_caratula, palabras_aprendidas, traductor
    from descargador.ui import imagenes, karaoke as K, letra_viva as L
    paleta_caratula.CACHE.clear()
    L.CACHE_LETRAS.clear()
    datos = palabras_letra.poner({"sincronizada": True, "lineas": LRC, "texto": "", "fuente": "LRCLIB",
                                  "escuchada": True}, LRC, REALES)
    monkeypatch.setattr(catalogo, "letras", lambda p: dict(datos))
    monkeypatch.setattr(imagenes, "imagen", lambda url, cb: cb(base.caratula()))
    monkeypatch.setattr(imagenes, "pedir", lambda *a, **k: None)
    monkeypatch.setattr(traductor, "traducir", lambda c, l, destino="es": ["Te amo de verdad" if "사랑" in x else ""
                                                                          for x in l])
    monkeypatch.setattr(traductor, "pronunciar", lambda c, l: ["saranghae neoreul jeongmal mani" if "사랑" in x
                                                               else "" for x in l])
    monkeypatch.setattr(palabras_aprendidas, "_GLOBAL", palabras_aprendidas.PalabrasAprendidas(tmp_path / "p.json"))
    ctx = base._Ctx()
    ctx.ajustes["karaoke_vista"] = "escenario"
    ctx.ajustes["letra_pronunciacion"] = True
    ctx.ajustes["traducir_letra"] = True
    ctx.reproductor.fijar_karaoke = lambda voz="original", tono=0: None
    ctx.reproductor.fijar_velocidad = lambda v, guardar=True: None
    w = K.PaginaKaraoke(ctx)
    w.resize(1280, 720)
    w.ctx_falso = ctx
    yield w
    w.hide()
    w.deleteLater()


def test_cada_palabra_se_enciende_cuando_se_canta_de_verdad(app, pagina):   # noqa: F811
    w = pagina
    base.abrir(app, w, 12.1)
    lc = w.lienzo
    assert lc.en_escenario() and lc.lineas[lc._actual]["texto"] == LRC[0][1]
    v = lc._verso(lc._actual)
    # los tiempos de la escucha, no repartidos a ojo
    assert [p[1] for p in v.palabras] == [12000, 12900, 14600, 15100]


def test_pronunciacion_y_traduccion_bajo_el_verso(app, pagina):          # noqa: F811
    w = pagina
    base.abrir(app, w, 12.5)
    lc = w.lienzo
    assert lc._traduccion(lc._actual) == [("pron", "saranghae neoreul jeongmal mani"), ("trad", "Te amo de verdad")]
    img = QImage(lc.size(), QImage.Format_RGB32)
    lc.render(img)                                               # se pinta sin errores
    # sin el original, se canta la pronunciación
    from descargador.ui import letra_idiomas
    letra_idiomas.poner(w.ctx_falso, "letra_ver_original", False)
    base.bombear(app, 0.3)
    assert lc._principal(lc._actual) == "saranghae neoreul jeongmal mani"
    assert len(lc._verso(lc._actual).palabras) == 4
    letra_idiomas.poner(w.ctx_falso, "letra_ver_original", True)


def test_modo_aprender_en_el_escenario(app, pagina, monkeypatch):        # noqa: F811
    from descargador import traductor
    from descargador.ui import letra_idiomas
    monkeypatch.setattr(traductor, "traducir_palabra", lambda p, d="es", i="": {
        "palabra": p, "pronunciacion": "jeongmal", "significado": "de verdad", "idioma": "ko"})
    w = pagina
    letra_idiomas.poner(w.ctx_falso, "letra_aprender", True)
    base.abrir(app, w, 13.0)
    lc = w.lienzo
    lc.repaint()
    base.bombear(app, 0.2)
    hallada = None
    for y in range(0, lc.height(), 4):
        for x in range(0, lc.width(), 6):
            r = lc.palabra_en(QPointF(x, y))
            if r is not None and r[3] == "정말":
                hallada = QPointF(x, y)
                break
        if hallada:
            break
    assert hallada is not None, "la palabra del verso tenía que poder tocarse"
    t = lc.abrir_palabra(lc.palabra_en(hallada), lc.mapToGlobal(hallada.toPoint()))
    base.bombear(app, 0.4)
    assert t.et_palabra.text() == "정말" and t.et_sig.text() == "de verdad"
    t.close()
    letra_idiomas.poner(w.ctx_falso, "letra_aprender", False)


def test_el_boton_traducir_sigue_en_su_sitio(app, pagina):               # noqa: F811
    w = pagina
    base.abrir(app, w)
    assert w.bt_traducir.isChecked()
    w.bt_traducir.setChecked(False)
    assert w.ctx_falso.ajustes["traducir_letra"] is False
    assert w.lienzo._traduccion(w.lienzo._actual) in ([], [("pron", "saranghae neoreul jeongmal mani")])
