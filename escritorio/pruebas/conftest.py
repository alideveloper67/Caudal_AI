# -*- coding: utf-8 -*-
"""Lo común a todas las pruebas.

Los adornos de temporada (gorro de Navidad, sombrero de bruja...) dependen de la fecha real y achican
la foto de los avatares para que quepan: aquí se apagan, para que las pruebas que miran píxeles de un
avatar den lo mismo en diciembre que en mayo. test_tema_adornos.py los enciende a propósito."""

import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


@pytest.fixture(autouse=True)
def _adornos_de_temporada_apagados():
    try:
        from descargador.ui import adorno_temporada as AT
    except Exception:  # noqa: BLE001 - pruebas sin Qt: no hay avatares que cuidar
        yield
        return
    antes = AT.activos()
    AT.poner_activos(False)
    yield
    AT.poner_activos(antes)


def pytest_sessionfinish(session, exitstatus):
    """Al terminar, se cierran y borran las ventanas que dejaron las pruebas mientras Qt sigue vivo.
    Si no, Python las destruye al apagarse en cualquier orden (después de la QApplication) y el
    proceso sale con «access violation» aunque todas las pruebas pasaran."""
    QApplication = sys.modules.get("PySide6.QtWidgets") and sys.modules["PySide6.QtWidgets"].QApplication
    app = QApplication.instance() if QApplication else None
    if app is None:
        return
    from PySide6.QtCore import QCoreApplication, QEvent
    for w in list(app.topLevelWidgets()):
        try:
            w.close()
            w.deleteLater()
        except RuntimeError:
            pass
    for _ in range(3):
        QCoreApplication.sendPostedEvents(None, QEvent.DeferredDelete)
        app.processEvents()


@pytest.fixture(scope="session")
def _carpeta_traducciones(tmp_path_factory):
    return tmp_path_factory.mktemp("traducciones")


@pytest.fixture(autouse=True)
def _traducciones_aparte(_carpeta_traducciones, monkeypatch):
    """Las letras traducidas se guardan en una carpeta de las pruebas (no en la de verdad), cada prueba
    empieza sin ninguna, el idioma de la PC es el español y no se sale a internet (traductor.py)."""
    try:
        from descargador import traductor as T
    except Exception:  # noqa: BLE001
        yield
        return
    monkeypatch.setitem(T._GUARDADAS, "ruta", str(_carpeta_traducciones / "traducciones_letra.json"))
    monkeypatch.setitem(T._GUARDADAS, "datos", {})
    monkeypatch.setattr(T, "idioma_del_sistema", lambda: "es")

    def _sin_red(*_a, **_k):
        raise OSError("las pruebas no salen a internet")
    monkeypatch.setattr(T, "_google", _sin_red)       # quien lo necesite, lo finge en su prueba
    monkeypatch.setattr(T, "_mymemory", _sin_red)
    yield
