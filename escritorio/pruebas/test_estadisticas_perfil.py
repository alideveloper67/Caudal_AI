# -*- coding: utf-8 -*-
"""«Su música esta semana» en el perfil del escritorio (descargador/estadisticas_perfil.py +
ui/paginas/estadisticas_perfil_ui.py): lo que contesta supabase/estadisticas_perfil.sql limpio, las mismas
frases que la app y la tarjeta. Sin ventanas a la vista (Qt offscreen) y sin internet."""

import os
import sys
import tempfile
from datetime import date

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtWidgets import QApplication, QLabel, QPushButton  # noqa: E402

from descargador import estadisticas_perfil as E  # noqa: E402
from descargador.nube import ErrorNube, SinConexion  # noqa: E402

RESPUESTA = {
    "es_mio": False, "sonando": None,
    "semana": {"minutos": 135, "minutos_anterior": 100, "escuchas": 40,
               "dias": [{"dia": f"2026-12-{d:02d}", "minutos": m}
                        for d, m in zip(range(5, 12), [0, 10, 20, 15, 30, 25, 35])]},
    "artista": {"nombre": "Bad Bunny", "veces": 20,
                "cancion": {"clave": "yt:abc12345678", "video_id": "abc12345678", "titulo": "Monaco"}},
    "cancion": {"clave": "sub:0d9f4a3e-1111-2222-3333-444455556666", "subida_id": "0d9f4a3e-1111-2222-3333-444455556666",
                "titulo": "Canción del barrio", "artista": "Los Vecinos", "ruta": "u1/a.mp3", "portada": "u1/a.jpg",
                "duracion": 150, "veces": 7},
    "racha_artista": {"nombre": "Bad Bunny", "dias": 3,
                      "cancion": {"clave": "yt:abc12345678", "video_id": "abc12345678", "titulo": "Monaco"}},
    "racha_dias": 6, "hora": {"hora": 23, "veces": 9},
    "generos": [{"genero": "urbano", "nombre": "Urbano", "veces": 20}],
}


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def test_limpia_lo_que_llega():
    e = E.estadisticas_limpias(RESPUESTA)
    assert e["minutos"] == 135 and len(e["dias"]) == 7 and e["dias"][-1] == (date(2026, 12, 11), 35)
    assert e["racha_artista"]["dias"] == 3 and e["veces_cancion"] == 7 and e["hora"] == 23
    assert e["generos"] == ["Urbano"] and e["nivel"] is None
    assert E.estadisticas_limpias(None) is None and E.estadisticas_limpias("x") is None
    raro = E.estadisticas_limpias({"semana": {"dias": [{"dia": "mal"}, 3]}, "racha_artista": {"nombre": "X", "dias": 1},
                                   "artista": {"nombre": " "}, "cancion": {"titulo": ""}})
    assert raro["dias"] == [] and raro["racha_artista"] is None and raro["artista"] is None and raro["cancion"] is None
    propio = E.estadisticas_limpias(dict(RESPUESTA, es_mio=True, nivel="raro", menor=True))
    assert propio["nivel"] == "amigos" and propio["menor"] is True


def test_frases_iguales_que_la_app():
    e = E.estadisticas_limpias(RESPUESTA)
    assert E.frase_destacada(e) == "Lleva 3 días seguidos escuchando a Bad Bunny"
    assert E.frase_destacada(e, propio=True) == "Llevas 3 días seguidos escuchando a Bad Bunny"
    assert E.frase_destacada(e, nombre="Ana") == "Ana lleva 3 días seguidos escuchando a Bad Bunny"
    e2 = dict(e, racha_artista=None)
    assert E.frase_destacada(e2) == "Su artista de la semana es Bad Bunny"
    assert E.texto_hora(23) == "las 11 de la noche" and E.texto_hora(1) == "la 1 de la madrugada"
    assert E.texto_hora(12) == "las 12 del mediodía" and E.texto_hora(0) == "las 12 de la noche"
    assert E.texto_minutos(135) == "2 h 15 min" and E.texto_minutos(120) == "2 h" and E.texto_minutos(45) == "45 min"
    assert E.texto_cambio(e) == "35 % más que la semana pasada"
    assert E.pastillas(e) == ["Sobre las 11 de la noche", "6 días seguidos con música", "Urbano"]
    assert "solo te ven tus amigos" in E.explicacion_nivel("todos", menor=True)


def test_canciones_para_sonar():
    e = E.estadisticas_limpias(RESPUESTA)
    assert E.pista_de(e["artista"]["cancion"])["video_id"] == "abc12345678"
    assert E.es_comunidad(e["cancion"])
    s = E.subida_de(e["cancion"])
    assert s["id"] == "0d9f4a3e-1111-2222-3333-444455556666" and s["ruta"] == "u1/a.mp3"


class _Sesion:
    access = "a"

    def __init__(self, respuestas):
        self.respuestas, self.llamadas = respuestas, []

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        r = self.respuestas.get(nombre)
        if isinstance(r, Exception):
            raise r
        return r


def test_api():
    s = _Sesion({"perfil_estadisticas": RESPUESTA, "ajustar_estadisticas": {"nivel": "nadie"}})
    api = E.EstadisticasApi(s)
    assert api.de("@Ana ")["artista"]["nombre"] == "Bad Bunny"
    assert s.llamadas[0] == ("perfil_estadisticas", {"p_usuario": "ana"})
    api.ajustar("nadie")
    assert s.llamadas[-1] == ("ajustar_estadisticas", {"p_nivel": "nadie"})
    with pytest.raises(ValueError):
        api.ajustar("vecinos")
    assert E.EstadisticasApi(_Sesion({"perfil_estadisticas": ErrorNube("no existe")})).de("ana") is None
    with pytest.raises(SinConexion):
        E.EstadisticasApi(_Sesion({"perfil_estadisticas": SinConexion()})).de("ana")


class _Ctx:
    cuenta = {}

    def __init__(self):
        self.sonadas = []

    def reproducir_pista(self, p, *_a):
        self.sonadas.append(p)


def _textos(w):
    return " | ".join(x.text() for x in w.findChildren(QLabel))


def test_tarjeta(app):
    from descargador.ui.paginas.estadisticas_perfil_ui import SeccionEstadisticas
    ctx = _Ctx()
    w = SeccionEstadisticas(ctx, "ana", False, "#FF5C8A", datos=E.estadisticas_limpias(RESPUESTA))
    t = _textos(w)
    assert "Su música esta semana" in t and "Bad Bunny" in t and "2 h 15 min" in t
    assert "Canción del barrio" in t and "Sobre las 11 de la noche" in t
    assert not w.isHidden()
    filas = [b for b in w.findChildren(QPushButton) if b.objectName() == "fila_estadistica"]
    filas[0].click()
    assert ctx.sonadas and ctx.sonadas[0]["video_id"] == "abc12345678"


def test_tarjeta_se_esconde_o_invita(app):
    from descargador.ui.paginas.estadisticas_perfil_ui import SeccionEstadisticas
    vacio = E.estadisticas_limpias({"semana": {"escuchas": 0}})
    assert SeccionEstadisticas(_Ctx(), "ana", False, "#FF5C8A", datos=vacio).isHidden()
    assert SeccionEstadisticas(_Ctx(), "ana", False, "#FF5C8A", datos=None).isHidden()
    mio = E.estadisticas_limpias({"es_mio": True, "semana": {"escuchas": 0}, "nivel": "todos", "menor": True})
    w = SeccionEstadisticas(_Ctx(), "yo", True, "#FF5C8A", datos=mio)
    t = _textos(w)
    assert not w.isHidden() and "aún no hay música que contar" in t and "La ven: tus amigos." in t
