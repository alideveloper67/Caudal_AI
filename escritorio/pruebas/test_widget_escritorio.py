# -*- coding: utf-8 -*-
"""Widget del reproductor en el escritorio (descargador/widget_reproductor.py + ui/widget_escritorio.py).

Mismo diseño que el de Android: color dominante de la carátula oscurecido, 5 próximas de la cola que se pueden
tocar, la mascotita bailando al sonar y quieta en pausa. Y la regla del dueño: el widget solo manda las órdenes
de siempre al reproductor y ningún fallo suyo sale hacia fuera."""

import colorsys
import os
import sys

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, QPoint, QPointF, Qt, Signal  # noqa: E402

from descargador import widget_reproductor as L  # noqa: E402


def _hsv(hexa):
    hexa = hexa.lstrip("#")
    r, g, b = (int(hexa[i:i + 2], 16) / 255 for i in (0, 2, 4))
    return colorsys.rgb_to_hsv(r, g, b)


# ------------------------------------------------------------------ color

def test_color_dominante_premia_lo_saturado_y_brillante():
    gris = [(128, 128, 128)] * 400                    # mucho gris: no cuenta
    azul_palido = [(170, 180, 200)] * 120             # poco saturado
    naranja = [(240, 120, 20)] * 60                    # menos píxeles pero vivo
    h, s, v = L.color_dominante(gris + azul_palido + naranja)
    assert 0.05 < h < 0.11 and s > 0.8               # gana el naranja


def test_color_dominante_de_una_caratula_gris_es_none():
    assert L.color_dominante([(30, 30, 30)] * 100 + [(200, 200, 200)] * 100) is None
    assert L.color_dominante([]) is None
    assert L.color_dominante([None, "x", (1,)]) is None


def test_colores_fondo_oscurecidos_para_leer_blanco():
    arriba, abajo = L.colores_fondo([(255, 0, 40)] * 50)
    h1, s1, v1 = _hsv(arriba)
    h2, s2, v2 = _hsv(abajo)
    assert abs(v1 - 0.36) < 0.01 and abs(v2 - 0.13) < 0.01
    assert s1 <= 0.72 + 0.01 and s2 <= 0.72 + 0.02
    assert abs(h1 - h2) < 0.03                       # mismo tono en las dos puntas


def test_colores_fondo_sin_color_usa_el_neutro():
    arriba, abajo = L.colores_fondo([])
    assert (arriba, abajo) == L.colores_fondo([(90, 90, 90)] * 30)
    assert abs(_hsv(arriba)[2] - 0.36) < 0.01


# ------------------------------------------------------------------ cola

class ReproductorCola:
    """Lo justo de reproduccion.Reproductor para la cola (mismas órdenes y atributos)."""

    def __init__(self, proximas=0, secuencia=8, pos=2):
        self.proximas = [{"titulo": f"cola {i}"} for i in range(proximas)]
        self.secuencia = [{"titulo": f"lista {i}"} for i in range(secuencia)]
        self.pos = pos
        self.ordenes = []

    def siguientes_de_contexto(self, n=80):
        return self.secuencia[self.pos + 1:self.pos + 1 + n]

    def saltar_a_proxima(self, i):
        self.ordenes.append(("proxima", i))

    def saltar_a(self, i):
        self.ordenes.append(("saltar", i))


def test_proximas_primero_la_cola_y_luego_la_lista():
    r = ReproductorCola(proximas=2, secuencia=10, pos=3)
    fila = L.proximas(r)
    assert len(fila) == 5
    assert [e["grupo"] for e in fila] == ["cola", "cola", "contexto", "contexto", "contexto"]
    assert [e["pista"]["titulo"] for e in fila] == ["cola 0", "cola 1", "lista 4", "lista 5", "lista 6"]
    assert [e["indice"] for e in fila] == [0, 1, 4, 5, 6]


def test_proximas_con_menos_de_cinco_y_vacia():
    assert [e["pista"]["titulo"] for e in L.proximas(ReproductorCola(secuencia=5, pos=2))] == ["lista 3", "lista 4"]
    assert L.proximas(ReproductorCola(secuencia=3, pos=2)) == []
    assert L.proximas(ReproductorCola(proximas=7)) == L.proximas(ReproductorCola(proximas=7))[:5]
    assert len(L.proximas(ReproductorCola(proximas=7))) == 5


def test_saltar_a_la_correcta():
    r = ReproductorCola(proximas=2, secuencia=10, pos=3)
    fila = L.proximas(r)
    assert L.saltar_a(r, fila[1])
    assert L.saltar_a(r, fila[3])
    assert r.ordenes == [("proxima", 1), ("saltar", 5)]


def test_saltar_a_busca_la_cancion_si_la_cola_cambio():
    r = ReproductorCola(proximas=3, secuencia=10, pos=3)
    fila = L.proximas(r)
    objetivo = fila[2]                    # «cola 2»
    r.proximas.pop(0)                     # mientras tanto se quitó la primera: ahora está en el índice 1
    assert L.saltar_a(r, objetivo)
    assert r.ordenes == [("proxima", 1)]
    # de la lista: avanzó una canción, «lista 6» sigue siendo la misma pista
    r2 = ReproductorCola(secuencia=10, pos=3)
    entrada = L.proximas(r2)[2]
    r2.secuencia.insert(0, {"titulo": "nueva"})
    r2.pos = 4
    assert L.saltar_a(r2, entrada)
    assert r2.ordenes == [("saltar", 7)]


def test_saltar_a_no_hace_nada_si_ya_no_esta():
    r = ReproductorCola(proximas=2)
    entrada = L.proximas(r)[0]
    r.proximas.clear()
    assert not L.saltar_a(r, entrada)
    assert not L.saltar_a(r, None)
    assert not L.saltar_a(r, {"grupo": "otro", "indice": 0, "pista": {}})
    assert r.ordenes == []


def test_saltar_a_no_deja_escapar_un_fallo_del_reproductor():
    class Roto(ReproductorCola):
        def saltar_a_proxima(self, i):
            raise RuntimeError("mpv se cayó")
    r = Roto(proximas=1)
    assert not L.saltar_a(r, L.proximas(r)[0])


# ------------------------------------------------------------------ mascota

def test_mascota_quieta_en_pausa_y_bailando_al_sonar():
    for estado in ("pausa", "parado", "cargando"):
        assert all(L.cuadro_mascota(estado, t, 4) == 0 for t in range(10))
        assert all(L.salto_mascota(estado, t) == 0 for t in range(10))
    cuadros = [L.cuadro_mascota("sonando", t, 4) for t in range(8)]
    assert cuadros == [0, 1, 2, 3, 0, 1, 2, 3]
    assert any(L.salto_mascota("sonando", t) > 0 for t in range(4))
    assert L.cuadro_mascota("sonando", 5, 0) == 0          # hoja rara: no revienta


def test_posicion_valida():
    pantallas = [(0, 0, 1920, 1040)]
    assert L.posicion_valida([100, 100], pantallas, 380, 190) == (100, 100)
    assert L.posicion_valida([3000, 100], pantallas, 380, 190) is None      # monitor que ya no está
    assert L.posicion_valida(None, pantallas, 380, 190) is None
    assert L.posicion_valida(["a", 1], pantallas, 380, 190) is None


# ------------------------------------------------------------------ la ventana

@pytest.fixture(scope="module")
def app():
    from PySide6.QtWidgets import QApplication
    return QApplication.instance() or QApplication([])


class ReproductorFalso(QObject):
    pista_cambio = Signal(object)
    estado_cambio = Signal(str)
    cola_cambio = Signal()

    def __init__(self):
        super().__init__()
        self.actual = {"titulo": "Ven dale", "artista": "Doony Graff", "miniatura": ""}
        self.estado = "sonando"
        self.proximas = [{"titulo": "En tu cola", "miniatura": ""}]
        self.secuencia = [{"titulo": f"Lista {i}", "miniatura": ""} for i in range(8)]
        self.pos = 0
        self.ordenes = []

    def siguientes_de_contexto(self, n=80):
        return self.secuencia[self.pos + 1:self.pos + 1 + n]

    def alternar(self):
        self.ordenes.append("alternar")

    def siguiente(self):
        self.ordenes.append("siguiente")

    def anterior(self):
        self.ordenes.append("anterior")

    def saltar_a_proxima(self, i):
        self.ordenes.append(("proxima", i))

    def saltar_a(self, i):
        self.ordenes.append(("saltar", i))


class AjustesFalsos(dict):
    guardados = 0

    def __getitem__(self, k):
        from descargador.config import DEFECTOS
        return self.get(k, DEFECTOS.get(k))

    def guardar(self):
        self.guardados += 1


class MascotaFalsa(QObject):
    cambiada = Signal()

    def __init__(self, clave="pikachu"):
        super().__init__()
        self.clave = clave

    def datos(self):
        from descargador import mascotas
        return mascotas.por_clave(self.clave) if self.clave else None


class Ctx:
    def __init__(self, mascota="pikachu"):
        self.reproductor = ReproductorFalso()
        self.ajustes = AjustesFalsos()
        self.mascota = MascotaFalsa(mascota)
        self.ventana = None


@pytest.fixture
def sin_red(monkeypatch):
    from descargador.ui import imagenes
    pedidas = []
    monkeypatch.setattr(imagenes, "pedir", lambda url, *a, **k: pedidas.append(url))
    monkeypatch.setattr(imagenes, "imagen", lambda url, cb: pedidas.append(url))
    return pedidas


def _widget(app, sin_red, **kw):
    from descargador.ui.widget_escritorio import WidgetReproductor
    ctx = Ctx(**kw)
    w = WidgetReproductor(ctx)
    w.abrir()
    app.processEvents()
    w.grab()                       # pinta una vez: así quedan las zonas para los clics
    return ctx, w


def _clic(w, accion):
    from PySide6.QtCore import QEvent
    from PySide6.QtGui import QMouseEvent
    rect = next(r for r, a in w._zonas if a == accion)
    c = rect.center()
    pos = QPointF(c.x(), c.y())
    glob = QPointF(w.mapToGlobal(QPoint(int(c.x()), int(c.y()))))
    for tipo in (QEvent.MouseButtonPress, QEvent.MouseButtonRelease):
        ev = QMouseEvent(tipo, pos, glob, Qt.LeftButton,
                         Qt.LeftButton if tipo == QEvent.MouseButtonPress else Qt.NoButton, Qt.NoModifier)
        if tipo == QEvent.MouseButtonPress:
            w.mousePressEvent(ev)
        else:
            w.mouseReleaseEvent(ev)


def test_widget_baila_al_sonar_y_se_queda_quieto_en_pausa(app, sin_red):
    ctx, w = _widget(app, sin_red)
    assert w.isVisible() and w.size().width() == 380 and w.size().height() == 190
    assert w.bailando()
    ctx.reproductor.estado = "pausa"
    ctx.reproductor.estado_cambio.emit("pausa")
    assert not w.bailando() and w._tic == 0
    ctx.reproductor.estado = "sonando"
    ctx.reproductor.estado_cambio.emit("sonando")
    assert w.bailando()
    ctx.mascota.clave = ""                # sin mascota elegida: no hay nada que animar
    ctx.mascota.cambiada.emit()
    assert not w.bailando()
    w.cerrar()
    assert not w.isVisible() and ctx.ajustes["widget_abierto"] is False


def test_widget_manda_las_ordenes_de_siempre(app, sin_red):
    ctx, w = _widget(app, sin_red)
    for accion in ("play", "anterior", "siguiente"):
        _clic(w, accion)
    _clic(w, ("cola", 0))                 # la que puso la persona en su cola
    _clic(w, ("cola", 3))                 # la 3.ª de la lista que suena (índice absoluto 3)
    assert ctx.reproductor.ordenes == ["alternar", "anterior", "siguiente", ("proxima", 0), ("saltar", 3)]
    assert len(w._proximas) == 5
    w.cerrar()


def test_widget_un_fallo_del_reproductor_no_sale_del_widget(app, sin_red):
    ctx, w = _widget(app, sin_red)

    def roto():
        raise RuntimeError("se cayó")
    ctx.reproductor.alternar = roto
    _clic(w, "play")                      # no lanza
    ctx.reproductor.siguientes_de_contexto = lambda n=80: 1 / 0
    ctx.reproductor.cola_cambio.emit()
    w._rehacer_cola()                     # no lanza
    w.cerrar()


def test_widget_sin_nada_sonando_ofrece_abrir_caudal(app, sin_red):
    ctx, w = _widget(app, sin_red)
    ctx.reproductor.actual = None
    ctx.reproductor.pista_cambio.emit(None)
    w.grab()
    assert [a for _r, a in w._zonas] == ["abrir"]
    abiertos = []

    class V:
        def traer_al_frente(self):
            abiertos.append(1)
    ctx.ventana = V()
    _clic(w, "abrir")
    assert abiertos == [1]
    w.cerrar()


def test_widget_compacto_y_capa(app, sin_red):
    ctx, w = _widget(app, sin_red)
    w.poner_compacto(True)
    assert (w.width(), w.height()) == (380, 76) and ctx.ajustes["widget_compacto"] is True
    w.grab()
    assert {"play", "anterior", "siguiente"} <= {a for _r, a in w._zonas}
    w.poner_capa("encima")
    assert w.windowFlags() & Qt.WindowStaysOnTopHint
    w.poner_capa("escritorio")
    assert w.windowFlags() & Qt.WindowStaysOnBottomHint and not (w.windowFlags() & Qt.WindowStaysOnTopHint)
    assert w.isVisible()
    w.cerrar()


def test_widget_un_fallo_al_pintar_lo_esconde_sin_tumbar_nada(app, sin_red, monkeypatch):
    ctx, w = _widget(app, sin_red)
    monkeypatch.setattr(w, "_pintar", lambda p: 1 / 0)
    for _ in range(3):
        w.grab()
    app.processEvents()
    assert not w.isVisible()
