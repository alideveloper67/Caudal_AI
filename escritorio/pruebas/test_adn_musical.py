# -*- coding: utf-8 -*-
"""«Tu ADN musical»: el cálculo con escuchas inventadas, el dibujo real de la tarjeta y su cuadro.
Sin ventanas a la vista (Qt offscreen) y sin internet."""

import os
import sys
import tempfile
import time
from datetime import datetime, timedelta

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", r"C:\Windows\Fonts")
os.environ.setdefault("APPDATA", tempfile.mkdtemp(prefix="caudal_pruebas_"))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtWidgets import QApplication  # noqa: E402

from descargador import adn_musical as A  # noqa: E402
from descargador import mixes  # noqa: E402

CAPTURAS = os.environ.get("CAUDAL_CAPTURAS", "")
AHORA = datetime(2026, 12, 5, 12, 0)


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def pista(n, titulo, artista, dur=200, anio=None):
    p = {"clave": f"yt:{n}", "video_id": f"id{n}", "titulo": titulo, "artista": artista, "duracion": dur,
         "miniatura": "", "artistas": [{"id": f"UC{artista}", "nombre": artista}]}
    if anio:
        p["anio"] = anio
    return p


BAD = pista(1, "Tití Me Preguntó", "Bad Bunny", anio=2022)
KAROL = pista(2, "Provenza", "Karol G", anio=2022)
QUEEN = pista(3, "Bohemian Rhapsody", "Queen", anio=1975)
LUIS = pista(4, "La Incondicional", "Luis Miguel", anio=1989)
RARA = pista(5, "Algo sin pistas", "Nadie Conocido")


def esc(p, dias, hora):
    d = AHORA - timedelta(days=dias)
    return mixes.escucha(p, datetime(d.year, d.month, d.day, hora, 0))


def historial():
    h = []
    for i in range(1, 9):
        h.append(esc(BAD, i, 22))
        h.append(esc(KAROL, i, 23))
    h += [esc(QUEEN, 2, 9), esc(QUEEN, 3, 9), esc(LUIS, 4, 15), esc(RARA, 5, 15)]
    h.append(esc(BAD, 200, 22))                                        # fuera de los 90 días
    return h


def test_generos_energia_horas_artistas_y_epoca():
    r = A.calcular(historial(), ahora=AHORA)
    assert r["hay_datos"] and r["escuchas"] == 20
    assert r["generos"][0]["clave"] == "urbano" and r["generos"][0]["nombre"] == "Urbano"
    assert {g["clave"] for g in r["generos"]} == {"urbano", "rock", "balada"}
    assert sum(g["porcentaje"] for g in r["generos"]) == 100
    assert r["genero_conocido"] == 95                                  # la «rara» no tiene género
    assert r["franja"] == "noche" and r["hora_pico"] == 22
    assert sum(r["horas"]) == 100 and len(r["horas"]) == 24
    assert [a["nombre"] for a in r["artistas"][:2]] == ["Bad Bunny", "Karol G"]
    assert r["artistas"][0]["escuchas"] == 8
    assert r["epoca"]["decada"] == 2020 and r["epoca"]["nombre"] == "Años 2020"
    assert [d["nombre"] for d in r["decadas"]] == ["Años 2020", "Años 70", "Años 80"]
    assert 70 <= r["energia"] <= 85 and r["energia_nombre"] == "A tope"
    assert r["titular"] == "Urbano de noche, a tope"
    assert r["variedad_nombre"] == "Entre lo tuyo y lo nuevo" and r["artistas_distintos"] == 5


def test_la_energia_medida_manda_sobre_la_estimada():
    medida = {"yt:1": 0.1, "id2": 0.1}                       # por clave o por video id
    r = A.calcular(historial(), energias=medida, ahora=AHORA)
    assert r["energia"] < 35 and r["energia_nombre"] == "Tranquila"
    assert r["energia_medida"] == 80


def test_energia_estimada_por_genero_y_animo():
    assert A.energia_de({"titulo": "Algo", "artista": "Bad Bunny"}) == pytest.approx(0.82)
    triste = A.energia_de({"titulo": "Lágrimas", "artista": "Luis Miguel"})
    assert triste == pytest.approx(0.34 - 0.15)
    assert A.energia_de({"titulo": "x", "artista": "y"}) == pytest.approx(A.ENERGIA_NEUTRA)
    assert A.energia_de({"titulo": "x"}, 0.9) == 0.9


def test_sin_anios_no_inventa_epoca_y_pocas_escuchas_no_alcanzan():
    r = A.calcular([esc(RARA, 1, 3), esc(RARA, 2, 4)], ahora=AHORA)
    assert not r["hay_datos"] and r["epoca"] is None and r["generos"] == []
    assert r["franja"] == "madrugada"
    assert r["titular"].startswith("Tu música de madrugada")
    vacio = A.calcular([], ahora=AHORA)
    assert vacio["escuchas"] == 0 and vacio["energia"] == 0 and not vacio["hay_datos"]


def test_nombres():
    assert A.nombre_decada(1980) == "Años 80" and A.nombre_decada(2000) == "Años 2000"
    assert [A.nombre_energia(x) for x in (10, 40, 60, 90)] == ["Tranquila", "Equilibrada", "Con chispa", "A tope"]
    assert [A.franja_de_hora(h) for h in (3, 8, 15, 21)] == ["madrugada", "mañana", "tarde", "noche"]


def test_la_imagen_es_vertical_1080x1920_y_tiene_contenido(app):
    from descargador.ui import adn_musical as T
    img = T.crear_imagen_adn(A.calcular(historial(), ahora=AHORA), "ana")
    assert (img.width(), img.height()) == (1080, 1920)
    colores = {img.pixel(x, y) for x in range(0, 1080, 36) for y in range(0, 1920, 48)}
    assert len(colores) > 40
    if CAPTURAS:
        os.makedirs(CAPTURAS, exist_ok=True)
        img.save(os.path.join(CAPTURAS, "adn_musical.png"))


def test_la_imagen_aguanta_textos_largos_y_sin_generos(app):
    from descargador.ui import adn_musical as T
    larga = pista(9, "Un título larguísimo", "Un artista con un nombre larguísimo que de ninguna manera cabe aquí")
    r = A.calcular([esc(larga, i, 8) for i in range(12)], ahora=AHORA)
    img = T.crear_imagen_adn(r, "")
    assert img.width() == 1080 and img.height() == 1920


class _Ctx:
    def __init__(self):
        self.cuenta = {"usuario": "ana"}
        self.coleccion = None


def esperar(app, cond, maximo=8.0):
    fin = time.time() + maximo
    while not cond() and time.time() < fin:
        app.processEvents()
        time.sleep(0.01)
    return cond()


def test_el_cuadro_guarda_y_copia_la_imagen(app, monkeypatch, tmp_path):
    from descargador.ui import adn_musical as T
    monkeypatch.setattr(A, "leer", lambda col, ahora=None: A.calcular(historial(), ahora=AHORA))
    monkeypatch.setattr(T, "carpeta_imagenes", lambda: str(tmp_path))
    d = T.DialogoAdn(_Ctx())
    assert esperar(app, lambda: d.imagen is not None)
    assert d.bt_guardar.isEnabled() and d.bt_copiar.isEnabled()
    d._guardar()
    d._guardar()
    assert sorted(p.name for p in tmp_path.iterdir()) == ["Mi-ADN-musical-2026-12-05 (2).png",
                                                          "Mi-ADN-musical-2026-12-05.png"]
    d._copiar()
    assert QApplication.clipboard().image().width() == 1080
    d.deleteLater()


def test_el_cuadro_sin_escuchas_lo_explica(app, monkeypatch):
    from descargador.ui import adn_musical as T
    monkeypatch.setattr(A, "leer", lambda col, ahora=None: A.calcular([], ahora=AHORA))
    d = T.DialogoAdn(_Ctx())
    assert esperar(app, lambda: d.res is not None)
    assert d.imagen is None and "se está formando" in d.estado.text() and not d.bt_guardar.isEnabled()
    d.deleteLater()
