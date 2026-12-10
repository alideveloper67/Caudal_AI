# -*- coding: utf-8 -*-
"""La insignia de mensajes sin leer (descargador/insignia_mensajes.py): misma regla que la app
(app/lib/nucleo/insignia_mensajes.dart, probada en app/test/likes_respuestas_test.dart)."""

import os
import sys

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador.insignia_mensajes import descripcion_insignia, texto_insignia, total_sin_leer  # noqa: E402


def test_regla_del_numero():
    assert texto_insignia(0) is None
    assert texto_insignia(-3) is None
    assert texto_insignia(None) is None
    assert texto_insignia("raro") is None
    assert texto_insignia(1) == "1"
    assert texto_insignia(42) == "42"
    assert texto_insignia(99) == "99"
    assert texto_insignia(100) == "+99"
    assert texto_insignia(5000) == "+99"


def test_descripcion_y_suma():
    assert descripcion_insignia(0) == "Mensajes"
    assert descripcion_insignia(3) == "Mensajes, 3 sin leer"
    assert descripcion_insignia(120) == "Mensajes, más de 99 sin leer"
    assert total_sin_leer(3, 4) == 7
    assert total_sin_leer(None, 4) == 4
    assert total_sin_leer(2, None) == 2
    assert total_sin_leer(-1, None) == 0


def test_el_boton_pinta_el_globito():
    from PySide6.QtGui import QImage
    from PySide6.QtWidgets import QApplication
    from descargador.ui.componentes import BotonIcono
    app = QApplication.instance() or QApplication([])
    b = BotonIcono("chat", 20, "Mensajes", 42)
    b.set_insignia(texto_insignia(150))
    assert b._insignia == "+99"
    img = QImage(42, 42, QImage.Format_ARGB32)
    img.fill(0)
    b.render(img)
    rojos = sum(1 for x in range(42) for y in range(42)
                if img.pixelColor(x, y).red() > 200 and img.pixelColor(x, y).green() < 90)
    assert rojos > 20, "se ve el globito rojo"
    b.set_insignia(texto_insignia(0))
    assert b._insignia is None
    app.processEvents()
