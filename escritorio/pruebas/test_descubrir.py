# -*- coding: utf-8 -*-
"""El modo «Descubrir»: el mazo (con fuentes inventadas, sin internet) y la ventana con teclado y ratón.
Sin ventanas a la vista (Qt offscreen)."""

import os
import sys
import tempfile
import time

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("APPDATA", tempfile.mkdtemp(prefix="caudal_pruebas_"))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QPointF, Qt  # noqa: E402
from PySide6.QtGui import QKeyEvent  # noqa: E402
from PySide6.QtCore import QEvent  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

from descargador import descubrir as D  # noqa: E402


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def p(n, dur=210):
    return {"video_id": f"v{n}", "titulo": f"Canción {n}", "artista": f"Artista {n}", "duracion": dur,
            "miniatura": ""}


class Fuentes:
    def __init__(self, hoy, parecidas=None, oidas=(), vistas=(), gustan=()):
        self.hoy = hoy
        self.par = parecidas or {}
        self._oidas = set(oidas)
        self.vistas = list(vistas)
        self.gustan = list(gustan)
        self.saltos = []
        self.pedidas = []

    def de_hoy(self):
        if isinstance(self.hoy, Exception):
            raise self.hoy
        return list(self.hoy)

    def parecidas(self, s):
        self.pedidas.append(s["video_id"])
        return list(self.par.get(s["video_id"], []))

    def oidas(self):
        return self._oidas

    def me_gusta(self):
        return self.gustan

    def leer_vistas(self):
        return list(self.vistas)

    def guardar_vistas(self, v):
        self.vistas = list(v)

    def anotar_salto(self, pista):
        self.saltos.append(pista["video_id"])


def test_nuevas_quita_oidas_vistas_repetidas_y_sin_video():
    c = [p(1), p(2), p(1), {"titulo": "sin video"}, p(3), p(4)]
    r = D.nuevas(c, vistas={"v2"}, oidas={"v3"}, fuera={"v4"})
    assert [x["video_id"] for x in r] == ["v1"]
    assert r[0]["clave"] == "yt:v1"                          # lista para la colección
    assert D.pista_lista({"video_id": "x", "clave": "local:1"})["clave"] == "local:1"


def test_inicio_hacia_un_tercio():
    assert D.inicio(p(1, 210)) == 70
    assert D.inicio(p(1, 18)) == 0
    assert D.inicio({"video_id": "x"}) == 45


def test_el_mazo_salta_anota_y_recuerda_lo_visto():
    f = Fuentes([p(1), p(2), p(3), p(4), p(5)], oidas={"v2"}, vistas=["v5"])
    m = D.Mazo(f)
    assert m.preparar()
    assert [x["video_id"] for x in m.mazo] == ["v1", "v3", "v4"]
    ida = m.quitar("saltar")
    assert ida["video_id"] == "v1" and m.actual["video_id"] == "v3"
    m.despues_de_quitar(ida, "saltar")
    assert f.saltos == ["v1"] and f.vistas == ["v5", "v1"]
    m.despues_de_quitar(m.quitar("me_gusta"), "me_gusta")
    assert m.gustadas == 1 and f.saltos == ["v1"]
    # lo visto no vuelve en otra sesión
    m2 = D.Mazo(Fuentes([p(1), p(3), p(4)], vistas=f.vistas))
    m2.preparar()
    assert [x["video_id"] for x in m2.mazo] == ["v4"]


def test_cuando_quedan_pocas_busca_parecidas_a_lo_que_te_gusto():
    f = Fuentes([p(1), p(2)], parecidas={"v1": [p(1), p(10), p(11)], "g": [p(20)]},
                gustan=[{"video_id": "g", "titulo": "fav"}])
    m = D.Mazo(f)
    m.preparar()                                             # con 2 no alcanza: pide parecidas a un me gusta
    assert f.pedidas[0] == "g" and "v20" in [x["video_id"] for x in m.mazo]
    m.despues_de_quitar(m.quitar("me_gusta"), "me_gusta")    # le gustó la v1: se usa de semilla
    assert "v1" in f.pedidas
    ids = [x["video_id"] for x in m.mazo]
    assert "v10" in ids and "v11" in ids and ids.count("v1") == 0


def test_sin_red_ni_semillas_el_mazo_queda_vacio():
    m = D.Mazo(Fuentes(OSError("sin red")))
    assert not m.preparar() and m.actual is None
    assert m.quitar("saltar") is None


def test_el_tope_de_vistas():
    m = D.Mazo(Fuentes([]))
    m.vistas = [f"x{i}" for i in range(D.TOPE_VISTAS)]
    m.mazo = [p(1)]
    m.quitar("saltar")
    assert len(m.vistas) == D.TOPE_VISTAS and m.vistas[-1] == "v1" and m.vistas[0] == "x1"


# ------------------------------------------------------------------ la ventana

class Sonador:
    def __init__(self):
        self.abierto = False
        self.sonadas = []
        self.cerrado = False
        self.pausas = 0

    def abrir(self):
        self.abierto = True

    def sonar_pista(self, pista, inicio, largo=15, titulo=""):
        self.sonadas.append((pista["video_id"], inicio))
        return True

    def sonando(self):
        return True

    def es_nuestra(self):
        return True

    def pausar(self):
        self.pausas += 1

    def reanudar(self):
        pass

    def cerrar(self):
        self.cerrado = True


class Col:
    def __init__(self):
        self.gustan = set()

    def me_gusta(self, clave):
        return clave in self.gustan


class Rep:
    def __init__(self):
        self.cola = []
        self.buscadas = []

    def agregar_a_cola(self, pistas):
        self.cola.extend(pistas)

    def buscar(self, s):
        self.buscadas.append(s)


class Ctx:
    def __init__(self):
        self.coleccion = Col()
        self.reproductor = Rep()
        self.avisos = []
        self.gustadas = []

    def alternar_me_gusta(self, pista, avisar=True):
        self.gustadas.append(pista["video_id"])
        self.coleccion.gustan.add(pista["clave"])

    def avisar(self, t):
        self.avisos.append(t)


def esperar(app, cond, maximo=6.0):
    fin = time.time() + maximo
    while not cond() and time.time() < fin:
        app.processEvents()
        time.sleep(0.01)
    return cond()


def tecla(w, k):
    w.keyPressEvent(QKeyEvent(QEvent.KeyPress, k, Qt.NoModifier))


def test_ventana_con_teclado_me_gusta_saltar_y_cola(app, monkeypatch):
    from descargador.ui import descubrir as U
    ctx, son = Ctx(), Sonador()
    f = Fuentes([p(i) for i in range(1, 8)])
    v = U.VentanaDescubrir(ctx, fuentes=f, sonador=son)
    assert son.abierto
    assert esperar(app, lambda: v.estado == "listo")
    assert son.sonadas[0] == ("v1", 70)
    tecla(v, Qt.Key_Right)                                   # me gusta
    assert esperar(app, lambda: v.mazo.actual and v.mazo.actual["video_id"] == "v2")
    assert ctx.gustadas == ["v1"] and son.sonadas[-1][0] == "v2"
    assert esperar(app, lambda: not v.ocupada)
    tecla(v, Qt.Key_Left)                                    # saltar
    assert esperar(app, lambda: v.mazo.actual["video_id"] == "v3")
    assert esperar(app, lambda: f.saltos == ["v2"])
    monkeypatch.setattr(v, "_donde_guardar", lambda: "cola")
    assert esperar(app, lambda: not v.ocupada)
    tecla(v, Qt.Key_Up)                                      # guardar en la cola
    assert esperar(app, lambda: v.mazo.actual["video_id"] == "v4")
    assert ctx.reproductor.cola == []                        # se añade al salir
    tecla(v, Qt.Key_Space)
    assert v.pausado and son.pausas == 1
    v.reject()
    assert son.cerrado and [x["video_id"] for x in ctx.reproductor.cola] == ["v3"]
    assert "♥ 1" in v.contador.text()


def test_ventana_arrastrar_con_el_raton_y_volver(app, monkeypatch):
    from descargador.ui import descubrir as U
    ctx, son = Ctx(), Sonador()
    v = U.VentanaDescubrir(ctx, fuentes=Fuentes([p(i) for i in range(1, 8)]), sonador=son)
    v.resize(560, 820)
    assert esperar(app, lambda: v.estado == "listo")
    w = v.tarjetas.width()
    v.soltar(QPointF(w * 0.1, 0), QPointF(0, 0))             # poco: vuelve a su sitio
    assert esperar(app, lambda: v.tarjetas.desplazamiento.manhattanLength() < 1)
    assert v.mazo.actual["video_id"] == "v1"
    v.soltar(QPointF(-w * 0.5, 0), QPointF(0, 0))            # a la izquierda: salta
    assert esperar(app, lambda: v.mazo.actual["video_id"] == "v2")
    monkeypatch.setattr(v, "_donde_guardar", lambda: None)  # arriba y cancela: vuelve
    assert esperar(app, lambda: not v.ocupada)
    v.soltar(QPointF(0, -400), QPointF(0, 0))
    assert esperar(app, lambda: not v.ocupada)
    assert v.mazo.actual["video_id"] == "v2"
    img = v.grab()
    assert img.width() > 0
    v.reject()


def test_ventana_sin_canciones_lo_explica(app):
    from descargador.ui import descubrir as U
    v = U.VentanaDescubrir(Ctx(), fuentes=Fuentes(OSError("sin red")), sonador=Sonador())
    assert esperar(app, lambda: v.estado == "vacio")
    assert "No hay canciones nuevas" in v.mensaje.text() and not v.bt_reintentar.isHidden()
    v.reject()


def test_el_fragmento_vuelve_a_empezar_a_los_15_s(app, monkeypatch):
    from descargador.ui import descubrir as U
    ctx, son = Ctx(), Sonador()
    v = U.VentanaDescubrir(ctx, fuentes=Fuentes([p(i) for i in range(1, 8)]), sonador=son)
    assert esperar(app, lambda: v.estado == "listo")
    v._tic()                                                  # ya suena: empieza el reloj
    assert v._desde is not None
    v._desde -= 16
    v._tic()
    assert ctx.reproductor.buscadas == [70] and v.progreso < 0.1
    v.reject()
