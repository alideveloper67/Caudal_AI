# -*- coding: utf-8 -*-
"""Temporadas del perfil en el escritorio (descargador/temporadas.py y ui/temporadas_ui.py): el calendario
en hora de Lima, qué canción suma para qué insignia, lo ganado, la nube (falsa), y que los marcos, las
insignias, la decoración, el aviso de Inicio, la sección del perfil y el calendario se dibujen.

Además comprueba que el calendario y las palabras sean IGUALES en la app (temporadas.dart), aquí y en el
servidor (supabase/temporadas.sql).

Qt offscreen y datos en carpeta temporal. Se corre solo: python -m pytest pruebas/test_temporadas.py
Con CAPTURAS=<carpeta> guarda imágenes para revisarlas a ojo."""

import os
import re
import sys
from datetime import datetime, timedelta, timezone

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", "C:/Windows/Fonts")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, QPointF, Signal  # noqa: E402
from PySide6.QtGui import QColor, QImage, QPainter  # noqa: E402
from PySide6.QtWidgets import QApplication, QLabel, QPushButton, QWidget  # noqa: E402

from descargador import temporadas as T  # noqa: E402

RAIZ = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DART = os.path.join(RAIZ, "app", "lib", "nucleo", "temporadas.dart")
SQL = os.path.join(RAIZ, "supabase", "temporadas.sql")
CAPTURAS = os.environ.get("CAPTURAS")


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def aislado(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    T.ESTADO.reiniciar()
    T.ESTADO.reloj = lambda: datetime.now(timezone.utc)
    yield
    T.ESTADO.reiniciar()
    T.ESTADO.reloj = lambda: datetime.now(timezone.utc)


def lima(a, m, d, h=12, mi=0):
    """Una hora de Lima (UTC-5) como instante."""
    return datetime(a, m, d, h, mi, tzinfo=timezone.utc) + timedelta(hours=5)


def pista(clave, titulo, artista="Alguien"):
    return {"clave": clave, "titulo": titulo, "artista": artista}


def _dia(a, m, d):
    return datetime(a, m, d)


# ------------------------------------------------------------ iguales en todos lados
def test_calendario_igual_en_la_app_y_el_servidor():
    dart = open(DART, encoding="utf-8").read()
    en_dart = re.findall(r"id: '(\w+)', desde: \((\d+), (\d+)\), hasta: \((\d+), (\d+)\), meta: (\d+)", dart)
    sql = open(SQL, encoding="utf-8").read()
    en_sql = re.findall(r"\('(\w+)', (\d+), (\d+), (\d+), (\d+), (\d+)\)", sql)
    aqui = [(t["id"], *map(str, t["desde"]), *map(str, t["hasta"]), str(t["meta"])) for t in T.CALENDARIO]
    assert en_dart == aqui
    assert en_sql == aqui
    for t in T.CALENDARIO:   # los textos que se ven también son los mismos
        for clave in ("nombre", "insignia", "como", "marco", "llegada"):
            assert f"'{t[clave]}'" in dart, (t["id"], clave)
        assert f"prioridad: {t['prioridad']}" in dart


@pytest.mark.parametrize("nombre_dart,lista", [
    ("palabrasNavidad", T.PALABRAS_NAVIDAD), ("palabrasCriollas", T.PALABRAS_CRIOLLAS),
    ("palabrasPeruanas", T.PALABRAS_PERUANAS)])
def test_palabras_iguales_en_la_app(nombre_dart, lista):
    dart = open(DART, encoding="utf-8").read()
    bloque = re.search(nombre_dart + r" = <String>\[(.*?)\];", dart, re.S).group(1)
    assert re.findall(r"'([^']*)'", bloque) == lista


# ------------------------------------------------------------ calendario
def test_fechas_en_hora_de_lima():
    P = T.POR_ID
    assert T.edicion_de(P["navidad"], _dia(2026, 12, 1)) == 2026
    assert T.edicion_de(P["navidad"], _dia(2026, 12, 27)) is None
    assert T.edicion_de(P["anio_nuevo"], _dia(2027, 1, 2)) == 2026
    assert T.edicion_de(P["anio_nuevo"], _dia(2027, 1, 3)) is None
    assert T.edicion_reclamable(P["anio_nuevo"], _dia(2027, 1, 4)) == 2026
    assert T.edicion_reclamable(P["anio_nuevo"], _dia(2027, 1, 5)) is None
    assert [t["id"] for t in T.activas_el(_dia(2026, 10, 31))] == ["cancion_criolla", "halloween"]
    assert [t["id"] for t in T.activas_el(_dia(2027, 2, 14))] == ["san_valentin", "verano"]
    assert T.activas_el(_dia(2027, 6, 10)) == []
    # las 11 p. m. del 30 de noviembre en Lima son las 4 a. m. del 1 en UTC: aún no es Navidad
    assert T.activas(datetime(2026, 12, 1, 4, tzinfo=timezone.utc)) == []
    assert [t["id"] for t in T.activas(lima(2026, 12, 1, 2))] == ["navidad"]
    assert T.fechas_texto(P["anio_nuevo"]) == "del 27 de diciembre al 2 de enero"
    assert T.proxima(lima(2027, 6, 1))["id"] == "fiestas_patrias"


def test_que_cancion_es_de_que_temporada():
    assert T.es_navidena(pista("a", "Feliz Navidad", "José Feliciano"))
    assert T.es_navidena(pista("a", "Canción NAVIDEÑA"))
    assert not T.es_navidena(pista("a", "Noelia", "Nino Bravo"))
    assert T.es_criolla({"clave": "a", "titulo": "Toro mata", "artistas": [{"nombre": "Eva Ayllón"}]})
    assert T.es_peruana(pista("a", "Cariñito", "Los Mirlos"))
    assert not T.es_peruana(pista("a", "Cariñito", "Los Hijos del Sol"))
    assert T.es_peruana(pista("a", "Mal paso", "Lucha Reyes"))


# ------------------------------------------------------------ lo ganado
def test_navidad_se_gana_una_vez():
    p = T.Progreso()
    for i in range(9):
        assert p.anotar(pista(f"n{i}", f"Feliz Navidad {i}"), lima(2026, 12, 10)) == []
    p.anotar(pista("n0", "Feliz Navidad 0"), lima(2026, 12, 11))
    p.anotar(pista("x", "Despacito"), lima(2026, 12, 11))
    assert p.valor(T.POR_ID["navidad"], 2026) == 9
    assert [t["id"] for t in p.anotar(pista("n9", "Jingle Bells"), lima(2026, 12, 12))] == ["navidad"]
    assert p.anotar(pista("n10", "Noche de paz"), lima(2026, 12, 12)) == []
    assert p.por_reclamar() == ["navidad@2026"]
    assert T.titulo_premio(p.todas()[0]) == "Navidad 2026"


def test_halloween_criolla_anio_nuevo_y_verano():
    p = T.Progreso()
    p.anotar(pista("a", "x"), lima(2026, 10, 25, 20, 59))
    p.anotar(pista("b", "x"), lima(2026, 10, 25, 21))
    p.anotar(pista("c", "x"), lima(2026, 10, 26, 2, 30))
    p.anotar(pista("d", "x"), lima(2026, 10, 26, 3))
    assert p.valor(T.POR_ID["halloween"], 2026) == 2
    for i in range(5):
        p.anotar(pista(f"c{i}", f"Vals criollo {i}"), lima(2026, 10, 30))
    assert not p.tiene("cancion_criolla")
    for i in range(5):
        p.anotar(pista(f"c{i}", f"Vals criollo {i}"), lima(2026, 10, 31, 23))
    assert p.tiene("cancion_criolla")
    for i in range(5):
        p.anotar(pista(f"a{i}", "x"), lima(2026, 12, 31, 23))
        p.anotar(pista(f"b{i}", "x"), lima(2027, 1, 1, 1))
    assert "anio_nuevo@2026" in p.ganadas_aqui
    for d in range(3, 17):
        p.anotar(pista("v", "x"), lima(2027, 1, d))
    assert p.valor(T.POR_ID["verano"], 2027) == 14 and not p.tiene("verano")
    p.anotar(pista("v", "x"), lima(2027, 1, 17))
    assert p.tiene("verano")


def test_marco_visible_y_guardado(tmp_path):
    p = T.Progreso()
    p.marco_elegido = "navidad"
    assert p.marco_visible(lima(2026, 12, 10)) is None
    p.premios_nube = [{"temporada": "navidad", "edicion": 2025, "ganada": 1}]
    assert p.marco_visible(lima(2026, 12, 10)) == "navidad"
    assert p.marco_visible(lima(2026, 12, 27)) is None
    est = T.EstadoTemporadas()
    est.abrir(str(tmp_path / "t.json"))
    for i in range(10):
        est.anotar_pista(pista(f"n{i}", f"Feliz Navidad {i}"), lima(2026, 12, 10))
    est.progreso.banners_cerrados.add("navidad@2026")
    est.guardar()
    otro = T.EstadoTemporadas()
    otro.abrir(str(tmp_path / "t.json"))
    assert otro.progreso.valor(T.POR_ID["navidad"], 2026) == 10
    assert otro.progreso.tiene("navidad") and otro.progreso.banners_cerrados == {"navidad@2026"}


class SesionFalsa:
    user_id = "yo"
    access = "token"

    def __init__(self):
        self.premios = []
        self.elegido = None
        self.llamadas = []

    def rpc(self, nombre, **p):
        self.llamadas.append(nombre)
        if nombre == "temporada_reclamar":
            if p["p_temporada"] == "san_valentin":
                raise RuntimeError("Dedica una canción")
            self.premios.append({"temporada": p["p_temporada"], "edicion": 2026, "ganada": 100})
        elif nombre == "temporada_elegir_marco":
            self.elegido = p["p_marco"]
        elif nombre == "temporada_de":
            return {"marco": "navidad", "premios": [{"temporada": "navidad", "edicion": 2026, "ganada": 5},
                                                    {"temporada": "inventada", "edicion": 1}, "basura"]}
        return {"premios": list(self.premios), "elegido": self.elegido, "marco": self.elegido}


def test_nube_reclama_y_elige_marco(app, tmp_path):
    est = T.EstadoTemporadas()
    est.reloj = lambda: lima(2026, 12, 10)
    est.abrir(str(tmp_path / "t.json"))
    ganadas = []
    est.ganada.connect(lambda t: ganadas.append(t["id"]))
    s = SesionFalsa()
    with pytest.raises(ValueError, match="Primero gana"):
        est.elegir_marco(s, "navidad")
    for i in range(10):
        est.anotar_pista(pista(f"n{i}", f"Feliz Navidad {i}"), lima(2026, 12, 10))
    assert ganadas == ["navidad"]
    est.sincronizar(s)
    assert s.llamadas[:2] == ["temporada_mias", "temporada_reclamar"]
    assert est.progreso.premios_nube[0]["temporada"] == "navidad"
    est.aplicar(est.elegir_marco(s, "navidad"))
    assert est.marco_mio() == "navidad"
    with pytest.raises(ValueError, match="durante Halloween"):
        est.elegir_marco(s, "halloween")
    assert est.banner_pendiente()["id"] == "navidad"
    est.cerrar_banner(T.POR_ID["navidad"])
    assert est.banner_pendiente() is None
    est.reloj = lambda: lima(2026, 12, 27)
    assert est.marco_mio() is None                       # terminó Navidad: vuelve el marco de siempre
    assert est.banner_pendiente()["id"] == "anio_nuevo"
    d = T.de(s, "@Ana")
    assert d["marco"] == "navidad" and [T.titulo_premio(x) for x in d["premios"]] == ["Navidad 2026"]


def test_sin_red_no_rompe(tmp_path):
    class SinRed:
        def rpc(self, *_a, **_k):
            raise ConnectionError("sin red")
    est = T.EstadoTemporadas()
    est.abrir(str(tmp_path / "t.json"))
    assert est.sincronizar(SinRed()) == []
    assert T.de(SinRed(), "ana") is None


# ------------------------------------------------------------ en pantalla
def _pintar(w, nombre=None):
    w.resize(w.sizeHint().expandedTo(w.size()) if w.size().isEmpty() else w.size())
    img = QImage(w.size(), QImage.Format_ARGB32)
    img.fill(QColor("#11131A"))
    w.render(img)
    if CAPTURAS and nombre:
        os.makedirs(CAPTURAS, exist_ok=True)
        img.save(os.path.join(CAPTURAS, nombre + ".png"))
    return img


def _hay_color(img):
    fondo = QColor("#11131A").rgb()
    return any(img.pixel(x, y) != fondo for x in range(0, img.width(), 3) for y in range(0, img.height(), 3))


def test_marcos_insignias_y_decoracion_se_dibujan(app):
    from descargador.ui import temporadas_ui as U
    lienzo = QWidget()
    lienzo.resize(7 * 170, 260)
    for i, t in enumerate(T.CALENDARIO):
        deco = U.DecoracionTemporada(t["id"], False, padre=lienzo)
        deco.setGeometry(i * 170, 0, 170, 150)
        foto = QLabel(lienzo)
        foto.setFixedSize(90, 90)
        foto.move(i * 170 + 40, 30)
        foto.setStyleSheet("background:#3A4150;border-radius:45px;")
        m = U.MarcoTemporada(90, t["id"], False, padre=lienzo)
        m.centrar_en(foto)
        a = U.InsigniaTemporada(t["id"], 54, padre=lienzo)
        a.move(i * 170 + 25, 180)
        b = U.InsigniaTemporada(t["id"], 54, False, padre=lienzo)
        b.move(i * 170 + 90, 180)
        img = QImage(m.size(), QImage.Format_ARGB32)
        img.fill(QColor("#11131A"))
        m.render(img)
        assert _hay_color(img), t["id"]
    _pintar(lienzo, "temporadas_marcos_escritorio")


def test_banner_seccion_y_calendario(app, tmp_path):
    from descargador.ui import temporadas_ui as U
    T.ESTADO.reloj = lambda: lima(2026, 12, 5)
    T.ESTADO.abrir(str(tmp_path / "t.json"))

    class Ctx(QObject):
        aviso = Signal(str)
        ajustes = None
        cuenta = None
    ctx = Ctx()
    ini = U.TemporadaInicio(ctx)
    textos = [l.text() for l in ini.findChildren(QLabel)]
    assert "¡Llegó Navidad! Gana el marco de nieve" in textos
    assert not ini.isHidden()
    ini.resize(560, 90)
    _pintar(ini, "temporadas_banner_escritorio")
    T.ESTADO.cerrar_banner(T.POR_ID["navidad"])
    assert ini.isHidden()
    for i in range(4):
        T.ESTADO.anotar_pista(pista(f"n{i}", f"Feliz Navidad {i}"), lima(2026, 12, 4))
    T.ESTADO.progreso.premios_nube = [{"temporada": "halloween", "edicion": 2026, "ganada": 1761900000}]
    sec = U.SeccionTemporadas(ctx, True)
    textos = [l.text() for l in sec.findChildren(QLabel)]
    assert "Navidad · Espíritu navideño" in textos and "4 de 10" in textos and "Halloween 2026" in textos
    sec.resize(700, 300)
    _pintar(sec, "temporadas_perfil_escritorio")
    for i in range(4, 10):
        T.ESTADO.anotar_pista(pista(f"n{i}", f"Feliz Navidad {i}"), lima(2026, 12, 5))
    assert any(b.text() == "Ponerme el marco" for b in sec.findChildren(QPushButton))
    otra = U.SeccionTemporadas(ctx, False, {"marco": None, "premios": []})
    assert otra.isHidden()
    d = U.DialogoTemporadas(ctx)
    assert sum("· Ahora" in l.text() for l in d.findChildren(QLabel)) == 1
    d.resize(640, 900)
    _pintar(d, "temporadas_calendario_escritorio")


def test_vigia_cuenta_lo_que_suena(app, tmp_path):
    from descargador.ui import temporadas_ui as U

    class Repro(QObject):
        pista_cambio = Signal(object)
        estado_cambio = Signal(object)
        estado = "sonando"

    class Ctx(QObject):
        aviso = Signal(str)
        ajustes = None
        cuenta = None

    ctx = Ctx()
    ctx.reproductor = Repro()
    avisos = []
    ctx.aviso.connect(avisos.append)
    T.ESTADO.reloj = lambda: lima(2026, 12, 10)
    v = U.VigiaTemporadas(ctx, ruta=str(tmp_path / "t.json"), tic_ms=10000)
    for i in range(10):
        ctx.reproductor.pista_cambio.emit(pista(f"n{i}", f"Feliz Navidad {i}"))
        v._marca -= 25          # como si hubieran sonado 25 segundos
        v._al_tic()
    assert T.ESTADO.progreso.tiene("navidad")
    assert any("Espíritu navideño" in a for a in avisos)
    v.tic.stop()
    v.reloj_nube.stop()
