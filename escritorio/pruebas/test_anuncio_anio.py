"""Al abrir solo salen «Tu año en Caudal» (en temporada, una vez por año) y «Gracias, donador»."""
import os
from datetime import datetime

import pytest
from PySide6.QtWidgets import QApplication, QDialog

from descargador.ui import anuncio_anio as A


class _Ajustes(dict):
    def guardar(self):
        self["_guardado"] = True

    def get(self, k, d=None):
        return dict.get(self, k, d)


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def test_solo_en_temporada_y_una_vez_por_anio():
    aj = _Ajustes()
    assert A.toca(aj, datetime(2026, 12, 2))
    assert A.toca(aj, datetime(2027, 1, 10))          # primera quincena de enero: el año que terminó
    assert not A.toca(aj, datetime(2026, 11, 30))
    assert not A.toca(aj, datetime(2027, 1, 16))
    aj[A.CLAVE] = 2026
    assert not A.toca(aj, datetime(2026, 12, 20))
    assert not A.toca(aj, datetime(2027, 1, 3))
    assert A.toca(aj, datetime(2027, 12, 1))          # el año siguiente vuelve a salir


def test_fuera_de_temporada_sigue_enseguida(app):
    class V:
        ajustes = _Ajustes()
        ctx = None
    llamado = []
    A.revisar(V(), despues=lambda: llamado.append(1), ahora=datetime(2026, 6, 1))
    assert llamado == [1]


def test_el_dialogo_muestra_el_anio_y_las_cifras(app):
    d = A.DialogoAnuncioAnio({"anio": 2026, "minutos": 1500, "artista_top": {"nombre": "Bad Bunny", "veces": 40}})
    textos = " ".join(w.text() for w in d.findChildren(type(d.findChildren(__import__("PySide6.QtWidgets",
                                                                                     fromlist=["QLabel"]).QLabel)[0])))
    assert "2026" in textos and "Tu año en Caudal ya está listo" in textos
    assert "25 h" in textos and "Bad Bunny" in textos
    assert d.isModal()
    d.reject()
    assert d.result() == QDialog.Rejected


def test_ventana_ya_no_pide_somos_100_ni_avisos_ni_regalo():
    ruta = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "descargador", "ui", "ventana.py")
    texto = open(ruta, encoding="utf-8").read()
    assert "revisar_hito_100(" not in texto
    assert "from .anuncio_anio import revisar" in texto
    # los avisos de la nube y el de regalar códigos se cortan al empezar
    i = texto.index("def _buscar_avisos(self):")
    assert "\n        return\n" in texto[i:i + 400]
    j = texto.index("def _avisar_regalo(self):")
    assert "        return " in texto[j:j + 300]
