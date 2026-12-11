# -*- coding: utf-8 -*-
"""Amigos etiquetados en historias y notas (supabase/etiquetas_y_respuestas.sql): en el escritorio solo
se ven (no se etiqueta desde aquí). Sin internet ni ventanas (Qt offscreen)."""

import os

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

import pytest  # noqa: E402
from PySide6.QtWidgets import QApplication, QLabel  # noqa: E402

from test_historias import CtxFalso, SesionFalsa, _g, _h  # noqa: E402

from descargador import historias as H  # noqa: E402
from descargador import perfil_social as PS  # noqa: E402

ETIQUETAS = [{"usuario": "beto", "nombre": "Beto", "foto_url": ""}, {"usuario": "BETO"}, {"nombre": "sin usuario"},
             3, {"usuario": "caro", "nombre": "", "foto_url": ""}]


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")


def test_modelos_con_y_sin_etiquetas():
    h = H.historia_limpia(dict(_h(1), etiquetas=ETIQUETAS))
    assert [p["usuario"] for p in h["etiquetas"]] == ["beto", "caro"]
    assert H.historia_limpia(_h(1))["etiquetas"] == []
    assert H.historia_limpia(dict(_h(1), etiquetas="raro"))["etiquetas"] == []
    nota = {"id": 7, "cancion": _h(1)["cancion"], "texto": "hola", "etiquetas": ETIQUETAS}
    assert [p["usuario"] for p in PS.nota_limpia(nota)["etiquetas"]] == ["beto", "caro"]
    assert PS.nota_limpia(dict(nota, etiquetas=None))["etiquetas"] == []
    assert PS.frase_etiquetas([]) == ""
    assert PS.frase_etiquetas(PS.etiquetas_limpias(ETIQUETAS)) == "con @beto y @caro"


def test_el_visor_y_la_nota_ensenan_con_quien(app):
    from descargador.ui.paginas import historias_ui as HU
    from descargador.ui.paginas import perfil_social_ui as PSU
    ses = SesionFalsa()
    ctx = CtxFalso(ses)
    grupos = [H.grupo_limpio(_g("carla", [_h(1, texto="Con amigos"), _h(2, texto="Sola")]))]
    grupos[0]["historias"][0]["etiquetas"] = PS.etiquetas_limpias(ETIQUETAS)
    d = HU.VisorHistorias(ctx, grupos, H.HistoriasApi(ses), con_sonido=False, con_paleta=False)
    d.reloj.stop()
    d.show()
    app.processEvents()
    assert d.et_etiquetas.isVisible() and d.et_etiquetas.text() == "con @beto y @caro"
    d.siguiente()
    app.processEvents()
    assert not d.et_etiquetas.isVisible()
    d.reject()

    nota = PS.nota_limpia({"id": 7, "cancion": _h(1)["cancion"], "texto": "hola", "usuario": "bea",
                           "etiquetas": ETIQUETAS})
    v = PSU.DialogoVerNota(ctx, PS.PerfilSocialApi(ses), nota, "bea", "Bea")
    et = v.findChild(QLabel, "etiquetas_nota")
    assert et is not None and "@beto" in et.text() and "@caro" in et.text()
    et.linkActivated.emit("caro")
    assert ctx.navegaciones == [{"pagina": "perfil", "usuario": "caro"}]
