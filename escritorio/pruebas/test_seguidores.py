# -*- coding: utf-8 -*-
"""Seguir sin ser amigos en el escritorio (supabase/seguidores.sql): contadores y botón «Seguir» en el
perfil. Sin internet ni ventanas (Qt offscreen): la sesión es el doble de test_social.py.
"""

import os
import sys
import tempfile

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PySide6.QtWidgets import QApplication, QPushButton  # noqa: E402

from descargador import seguidores as SG  # noqa: E402
from test_social import PERFIL, CtxFalso, SesionFalsa, esperar, textos  # noqa: E402


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")


def test_modelo_y_textos():
    assert SG.seguimiento(None) is None
    d = SG.seguimiento({"seguidores": "1", "seguidos": 12345, "lo_sigo": False, "me_sigue": True,
                        "puedo_seguir": True})
    assert d == {"seguidores": 1, "seguidos": 12345, "lo_sigo": False, "me_sigue": True, "puedo_seguir": True}
    assert SG.texto_contadores(d) == "1 seguidor · 12,3 mil seguidos"
    assert SG.texto_boton(d) == "Seguir de vuelta"
    assert SG.texto_boton(dict(d, lo_sigo=True)) == "Siguiendo"
    assert SG.numero_corto(2000000) == "2 M" and SG.numero_corto(-3) == "0"
    assert "privado" in SG.aviso_de("no_disponible") and SG.aviso_de("siguiendo") is None
    ses = SesionFalsa({"perfil_seguimiento": None})
    assert SG.Seguidores(ses).de("@Bea ") is None
    assert ses.llamadas[-1] == ("perfil_seguimiento", {"p_usuario": "bea"})


def _boton(pag, texto):
    return [b for b in pag.findChildren(QPushButton) if b.text().strip() == texto]


def _cifra(pag, clave):
    """(número, rótulo) de una cifra de la cabecera, si se ve."""
    caja, numero, texto = pag.cifras[clave]
    return (numero.text(), texto.text()) if not caja.isHidden() else None


def test_perfil_ajeno_seguir_y_dejar(app):
    seg = {"seguidores": 4, "seguidos": 2, "lo_sigo": False, "me_sigue": False, "puedo_seguir": True}
    ses = SesionFalsa({"ver_perfil": lambda p: PERFIL, "perfil_seguimiento": lambda p: seg,
                       "seguir": {"estado": "siguiendo", "seguidores": 5},
                       "dejar_de_seguir": {"estado": "no_sigues", "seguidores": 4}})
    ctx = CtxFalso(ses)
    from descargador.ui.paginas.perfil import PaginaPerfil
    pag = PaginaPerfil(ctx, "bea")
    pag.resize(1000, 900)
    pag.show()
    esperar(app, lambda: _boton(pag, "Seguir") and _boton(pag, "Seguir")[0].isVisible(), "sale «Seguir»")
    assert _cifra(pag, "seguidores") == ("4", "seguidores") and _cifra(pag, "seguidos") == ("2", "siguiendo")
    assert _boton(pag, "Agregar"), "la amistad sigue aparte"
    _boton(pag, "Seguir")[0].click()
    esperar(app, lambda: _boton(pag, "Siguiendo"), "pasa a «Siguiendo»")
    assert _cifra(pag, "seguidores")[0] == "5"
    assert ("seguir", {"p_usuario": "bea"}) in ses.llamadas
    _boton(pag, "Siguiendo")[0].click()
    esperar(app, lambda: _boton(pag, "Seguir"), "vuelve a «Seguir»")
    assert _cifra(pag, "seguidores")[0] == "4"


def test_no_disponible_avisa_y_sin_funcion_no_sale_nada(app):
    seg = {"seguidores": 0, "seguidos": 0, "lo_sigo": False, "me_sigue": False, "puedo_seguir": True}
    ses = SesionFalsa({"ver_perfil": lambda p: PERFIL, "perfil_seguimiento": lambda p: seg,
                       "seguir": {"estado": "no_disponible", "seguidores": 0}})
    ctx = CtxFalso(ses)
    from descargador.ui.paginas.perfil import PaginaPerfil
    pag = PaginaPerfil(ctx, "bea")
    pag.show()
    esperar(app, lambda: _boton(pag, "Seguir") and _boton(pag, "Seguir")[0].isVisible(), "sale «Seguir»")
    _boton(pag, "Seguir")[0].click()
    esperar(app, lambda: ctx.avisos, "avisa")
    assert "No puedes seguir" in ctx.avisos[-1]
    assert _boton(pag, "Seguir"), "se queda como estaba"
    # la nube aún sin seguidores.sql: el perfil se ve como siempre
    ctx2 = CtxFalso(SesionFalsa({"ver_perfil": lambda p: PERFIL}))
    pag2 = PaginaPerfil(ctx2, "bea")
    pag2.show()
    esperar(app, lambda: pag2.p is not None, "carga")
    for _ in range(20):
        app.processEvents()
    assert not [b for b in _boton(pag2, "Seguir") if b.isVisible()]
    assert pag2.cifras["seguidores"][0].isHidden() and pag2.cifras["seguidos"][0].isHidden()
