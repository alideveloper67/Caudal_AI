# -*- coding: utf-8 -*-
"""«No deja poner foto de perfil» y «mi GIF sale como inicial en la fila de notas del Inicio».

- Editar perfil: un clic en la foto abre el cambio de foto (directo si solo se puede elegir imagen;
  si no, un menú corto con imagen / GIF / quitar).
- Fila de notas: mi burbuja usa mi foto guardada en el equipo (MI_FOTO), también si es GIF, y el
  avatar anima el GIF.

Sin internet ni ventanas (Qt offscreen). Correr este archivo suelto.
"""

import os
import sys
import tempfile
import time

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", r"C:\Windows\Fonts")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PySide6.QtCore import QPoint, Qt  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

from descargador import social as S  # noqa: E402
from descargador.mi_foto import MI_FOTO  # noqa: E402
from test_social import CtxFalso, SesionFalsa, esperar  # noqa: E402


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def _editor(app, puede, foto_url=None):
    from descargador.ui.paginas.perfil_editar import DialogoEditarPerfil
    ses = SesionFalsa({"puede_poner_fondo": puede})
    ctx = CtxFalso(ses)
    perfil = S.perfil_limpio({"id": "yo-id", "usuario": "ana", "nombre": "Ana", "foto_url": foto_url,
                              "color_perfil": "#FF5C8A", "perfil_publico": True})
    d = DialogoEditarPerfil(ctx, S.Social(ses), perfil)
    d.show()
    esperar(app, lambda: ("puede_poner_fondo", {}) in ses.llamadas, "preguntar el permiso")
    for _ in range(20):
        app.processEvents()
        time.sleep(0.01)
    return d


def test_clic_en_la_foto_sin_foto_abre_directo_el_selector(app, monkeypatch):
    d = _editor(app, False)
    llamadas = []
    monkeypatch.setattr(d, "_elegir_foto", lambda: llamadas.append(1))
    assert d.boton_foto.width() >= 48 and d.boton_foto.height() >= 48
    # clic en el centro y en la esquina del lapicito: los dos abren el selector
    QTest.mouseClick(d.boton_foto, Qt.LeftButton, pos=d.boton_foto.rect().center())
    QTest.mouseClick(d.boton_foto, Qt.LeftButton, pos=QPoint(d.boton_foto.width() - 8, d.boton_foto.height() - 8))
    assert llamadas == [1, 1]
    d.close()


def test_con_foto_hay_menu_con_imagen_y_quitar(app):
    d = _editor(app, False, foto_url="yo-id/avatar.jpg")
    textos = [t for t, _a in d.opciones_foto()]
    assert textos == ["Elegir una imagen…", "Quitar foto"]
    dict(d.opciones_foto())["Quitar foto"]()
    assert d.quitar_foto is True
    assert [t for t, _a in d.opciones_foto()] == ["Elegir una imagen…"]
    d.close()


def test_donador_ve_buscar_gif(app):
    d = _editor(app, True)
    esperar(app, lambda: d.puede_gif, "permiso de GIF")
    assert "Buscar un GIF" in [t for t, _a in d.opciones_foto()]
    d.close()


def test_mi_burbuja_de_notas_usa_mi_foto_gif(app):
    from descargador.ui.paginas.notas_fila import FilaNotas
    ses = SesionFalsa({})
    ctx = CtxFalso(ses)
    MI_FOTO.ruta = "yo-id/avatar.gif"
    try:
        f = FilaNotas(ctx, None, notas=[], mostrar_vacia=True)
        from descargador.ui.paginas import perfil_comun as PC
        from descargador.ui.paginas.perfil_social_ui import quieto
        avs = f.findChildren(PC.Avatar)
        assert avs, "la fila debe tener mi foto"
        assert avs[0]._foto_url == "yo-id/avatar.gif"
        assert avs[0].animar is (not quieto(ctx))
    finally:
        MI_FOTO.ruta = ""
