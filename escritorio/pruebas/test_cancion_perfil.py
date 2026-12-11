# -*- coding: utf-8 -*-
"""La canción de fondo del perfil de un donador en el escritorio: se limpia lo que llega de la nube y la franja
se ve con «Escuchar su canción» (o no se ve si no hay canción). Sin internet ni ventanas (Qt offscreen)."""

import os
import sys
import tempfile
import time

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("APPDATA", tempfile.mkdtemp(prefix="caudal_pruebas_"))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, Signal  # noqa: E402
from PySide6.QtWidgets import QApplication, QLabel, QPushButton  # noqa: E402

from descargador.ui.paginas import cancion_perfil_ui as CP  # noqa: E402

YT = {"cancion": {"video_id": "abc12345678", "titulo": "Luz", "artista": "Ana", "miniatura": ""},
      "inicio": 42, "largo": 90}
SUB = {"cancion": {"subida_id": "0e9b2c3d-1111-2222-3333-444455556666", "titulo": "Barrio", "artista": "",
                   "audio": "u/a.mp3", "portada": "u/a.jpg", "duracion": 200, "subido_por": "beto"},
       "inicio": 10, "largo": 20}


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


class ApiFalsa:
    def __init__(self, respuesta):
        self.respuesta = respuesta
        self.pedidos = []

    def _leer(self, nombre, **p):
        self.pedidos.append((nombre, p))
        return self.respuesta


class CtxFalso(QObject):
    aviso = Signal(str)

    def __init__(self):
        super().__init__()
        self.reproductor = None
        self.reproducidas = []

    def reproducir_pista(self, p, contexto=None):
        self.reproducidas.append(p)


def esperar(app, cond, maximo=20):
    fin = time.time() + maximo
    while not cond():
        app.processEvents()
        assert time.time() < fin, "no pasó a tiempo"
        time.sleep(0.02)


def test_limpia_lo_de_la_nube():
    c = CP.cancion_perfil_limpia(YT)
    assert c["video_id"] == "abc12345678" and c["inicio"] == 42 and c["largo"] == 30
    s = CP.cancion_perfil_limpia([SUB])
    assert s["subida_id"] and s["audio"] == "u/a.mp3" and s["subido_por"] == "beto"
    assert CP.cancion_perfil_limpia(None) is None
    assert CP.cancion_perfil_limpia({"cancion": {"titulo": "sin nada"}}) is None
    assert CP.cancion_perfil_limpia({"cancion": {"subida_id": "x"}}) is None   # sin audio no suena


def test_la_franja_se_ve_y_ofrece_escucharla(app):
    api = ApiFalsa(YT)
    ctx = CtxFalso()
    f = CP.FranjaCancionPerfil(ctx, api, "Beto", "#FF5FA2")
    esperar(app, lambda: f.c is not None)
    assert api.pedidos == [("cancion_perfil_donador", {"p_usuario": "beto"})]
    assert f.isVisibleTo(f.parentWidget()) or not f.isHidden()
    textos = " | ".join(l.text() for l in f.findChildren(QLabel))
    assert "SU CANCIÓN DE PERFIL" in textos and "Luz · Ana" in textos
    bts = [b for b in f.findChildren(QPushButton) if "Escuchar su canción" in b.text()]
    assert bts
    # sin reproductor que pueda tocar el tramo: se pone completa
    bts[0].click()
    assert ctx.reproducidas and ctx.reproducidas[0]["video_id"] == "abc12345678"
    f.salir()


def test_sin_cancion_no_se_ve(app):
    f = CP.FranjaCancionPerfil(CtxFalso(), ApiFalsa(None), "beto", "#FF5FA2")
    fin = time.time() + 1
    while time.time() < fin:
        app.processEvents()
        time.sleep(0.02)
    assert f.c is None and f.isHidden()
