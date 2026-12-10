# -*- coding: utf-8 -*-
"""Mascotitas propias en el escritorio: las que el equipo de Caudal crea con sus imágenes en el teléfono
se bajan de la nube a la carpeta de la cuenta y salen en el catálogo, en la barra y en el fondo."""

import json
import os
import sys
from pathlib import Path

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import pytest
from PySide6.QtCore import QBuffer, QIODevice
from PySide6.QtGui import QColor, QImage
from PySide6.QtWidgets import QApplication

from descargador import mascotas as M

APP = QApplication.instance() or QApplication([])


def _png(ancho, alto, color="#e03030"):
    img = QImage(ancho, alto, QImage.Format_ARGB32)
    img.fill(QColor(color))
    buf = QBuffer()
    buf.open(QIODevice.WriteOnly)
    img.save(buf, "PNG")
    return bytes(buf.data())


class _Sesion:
    def __init__(self, filas=None, falla=False):
        self.filas, self.falla = filas or [], falla

    def rpc(self, nombre, **_k):
        assert nombre == "mascotas_propias_ver"
        if self.falla:
            raise RuntimeError("sin red")
        return self.filas


FILA = {"id": "abc", "user_id": "u1", "nombre": "Gatito", "hoja": "u1/mascotas/1.png",
        "grande": "u1/mascotas/1_grande.png", "ancho": 50, "alto": 52, "cuadros": 4, "densidad": 4,
        "para_todos": False, "mia": True}


@pytest.fixture(autouse=True)
def carpeta(tmp_path, monkeypatch):
    monkeypatch.setattr(M, "carpeta_perfil", lambda: tmp_path)
    M.poner_propias([])
    yield tmp_path
    M.poner_propias([])


class _Ctx:
    def __init__(self, cuenta_id="u1"):
        self.cuenta = {"id": cuenta_id}
        self.fondo = None


def test_ficha_propia_solo_de_su_duena():
    m = M.ficha_propia(FILA)
    assert m["clave"] == "propia_abc"
    assert m["cuadros"] == 4 and m["densidad"] == 4
    assert M.es_exclusiva(m) and M.cuentas_de(m) == ["u1"]
    assert M.ficha_propia({**FILA, "para_todos": True})["solo_cuentas"] == []
    assert M.ficha_propia({"id": "x"}) is None


def test_traer_baja_las_imagenes_y_las_suma_al_catalogo(carpeta):
    pedidas = []

    def bajar(url):
        pedidas.append(url)
        return _png(4 * 200, 208) if not url.endswith("_grande.png") else _png(160, 160)

    filas = M.traer_propias(_Sesion([FILA]), descargar=bajar)
    assert len(filas) == 1 and len(pedidas) == 2
    assert all("/storage/v1/object/public/avatares/u1/mascotas/" in u for u in pedidas)
    M.poner_propias([M.ficha_propia(f) for f in filas])
    assert M.por_clave("propia_abc")["nombre"] == "Gatito"
    assert M.catalogo()[0]["clave"] == "propia_abc"          # las propias primero
    cuadros = M.cuadros("propia_abc")
    assert cuadros is not None and len(cuadros) == 4
    assert M.ruta_grande("propia_abc").exists()
    # la copia local queda para abrir sin red
    assert json.loads((carpeta / "mascotas_propias" / "propias.json").read_text(encoding="utf-8"))[0]["id"] == "abc"
    # la segunda vez no se vuelve a bajar nada
    M.traer_propias(_Sesion([FILA]), descargar=bajar)
    assert len(pedidas) == 2


def test_sin_red_se_queda_lo_guardado():
    assert M.traer_propias(_Sesion(falla=True), descargar=lambda u: b"") is None


def test_gestor_elige_la_propia_y_la_pone_de_personaje(carpeta):
    M.traer_propias(_Sesion([FILA]), descargar=lambda u: _png(800, 208) if "grande" not in u else _png(160, 160))
    g = M.GestorMascota(_Ctx("u1"))          # lee la copia local al nacer
    assert M.por_clave("propia_abc") is not None
    assert g.elegir("propia_abc") is True    # exclusiva suya: la elige aunque no sea donadora
    assert g.activa and g.datos()["clave"] == "propia_abc"
    assert g.personaje_fondo() == M.ruta_grande("propia_abc")
    g.poner_en_fondo(False)
    assert g.personaje_fondo() is None
    # otra cuenta no la puede elegir
    otra = M.GestorMascota(_Ctx("u2"))
    assert otra.elegir("propia_abc") is False


def test_las_del_catalogo_siguen_igual():
    claves = [m["clave"] for m in M.catalogo()]
    assert "pikachu" in claves and "nyan" in claves
    assert M.ruta_hoja("pikachu") == M.ARTE / "pikachu.png"
    assert M.ruta_grande("pikachu") is None
