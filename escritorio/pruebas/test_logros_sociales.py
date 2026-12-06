# -*- coding: utf-8 -*-
"""Logros de la comunidad (descargador/logros.py + ui/logros_ui.py): los concede el servidor
(supabase/logros_sociales.sql), la app nunca los desbloquea sola, llegan con aviso una sola vez, se
guardan en el disco, nunca bajan y el vigía los pregunta como mucho cada 10 minutos (salvo al abrir la
pantalla). Sin ventanas a la vista (Qt offscreen) y sin internet."""

import os
import sys

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, Signal  # noqa: E402
from PySide6.QtWidgets import QApplication, QLabel, QWidget  # noqa: E402

from descargador import logros as L  # noqa: E402
from descargador.logros_dibujos import DIBUJOS  # noqa: E402

SOCIALES = ["soc_amigo_1", "soc_amigos_10", "soc_historia_1", "soc_historia_10", "soc_historia_50",
            "soc_comparte_3", "soc_comparte_7", "soc_nota_20", "soc_encuesta_1", "soc_mural_5"]


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def datos_aislados(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    yield tmp_path


def _logros(tmp_path):
    return L.Logros(str(tmp_path / "logros.json"))


def _remoto(desb=(), **contadores):
    return {"contadores": {k: contadores.get(k, 0) for k in L.METRICAS_SOCIALES},
            "racha_compartir_actual": contadores.get("actual", 0),
            "desbloqueados": {k: 1764000000 + i for i, k in enumerate(desb)}}


# ---------------------------------------------------------------- catálogo
def test_catalogo_social_completo_y_con_dibujo():
    ids = [l.id for l in L.CATALOGO if l.categoria == "social"]
    assert ids == SOCIALES
    assert ("social", "En la comunidad") in L.CATEGORIAS
    for l in L.CATALOGO:
        assert L.es_logro_social(l.id) == (l.categoria == "social")
        if l.categoria == "social":
            assert l.metrica in L.METRICAS_SOCIALES and l.id in DIBUJOS


def test_la_app_nunca_los_concede_sola(tmp_path):
    lg = _logros(tmp_path)
    lg.sociales["amigos"] = 50          # aunque alguien toque el archivo
    lg.sociales["historia_vistas"] = 999
    nuevos = lg.revisar()
    assert not any(L.es_logro_social(l.id) for l in nuevos)
    assert not any(L.es_logro_social(k) for k in lg.desbloqueados)


# ---------------------------------------------------------------- lo que llega del servidor
def test_mezclar_sociales_avisa_una_vez_y_nunca_baja(tmp_path):
    lg = _logros(tmp_path)
    lg.mezclar_sociales(_remoto(["soc_amigo_1", "soc_historia_1"], amigos=3, historias=2, actual=2))
    assert lg.conseguido("soc_amigo_1") and lg.conseguido("soc_historia_1")
    assert lg.valor("amigos") == 3 and lg.racha_compartir_actual == 2
    lg.pendiente_nube = False
    nuevos = lg.tomar_sociales_nuevos()
    assert [l.id for l in nuevos] == ["soc_amigo_1", "soc_historia_1"]      # en el orden del catálogo
    assert lg.pendiente_nube                                                 # viajan con la vitrina
    assert lg.tomar_sociales_nuevos() == []                                  # una sola vez
    # el mismo repaso otra vez: nada nuevo; contadores menores no bajan nada
    lg.mezclar_sociales(_remoto(["soc_amigo_1", "soc_historia_1"], amigos=1))
    assert lg.tomar_sociales_nuevos() == [] and lg.valor("amigos") == 3
    # llega uno más
    lg.mezclar_sociales(_remoto(["soc_amigo_1", "soc_historia_1", "soc_comparte_3"], amigos=3, racha_compartir=3))
    assert [l.id for l in lg.tomar_sociales_nuevos()] == ["soc_comparte_3"]
    # basura del servidor: se ignora
    lg.mezclar_sociales(None)
    lg.mezclar_sociales({"desbloqueados": {"soc_inventado": 1, "otro": 2}, "contadores": "x"})
    assert "soc_inventado" not in lg.desbloqueados and lg.valor("amigos") == 3


def test_tambien_llegan_por_la_sincronizacion_normal(tmp_path):
    lg = _logros(tmp_path)
    lg.mezclar({"contadores": {}, "desbloqueados": {"soc_encuesta_1": 1764000000, "primera_nota": 1764000000}})
    assert [l.id for l in lg.tomar_sociales_nuevos()] == ["soc_encuesta_1"]   # «primera_nota» no es social


def test_se_guardan_en_el_disco(tmp_path):
    lg = _logros(tmp_path)
    lg.mezclar_sociales(_remoto(["soc_nota_20"], nota_reacciones=21, actual=4))
    lg.guardar()
    otra = _logros(tmp_path)
    assert otra.conseguido("soc_nota_20") and otra.valor("nota_reacciones") == 21
    assert otra.racha_compartir_actual == 4
    _, meta, frac = otra.progreso(L.POR_ID["soc_mural_5"])
    assert meta == 5 and frac == 0


def test_revisar_sociales_solo_red_y_sin_romper():
    assert L.revisar_sociales(None) is None

    class SinToken:
        access = ""
    assert L.revisar_sociales(SinToken()) is None

    class Vieja:
        access = "t"

        def rpc(self, nombre, **kw):
            raise RuntimeError("no existe la función")
    assert L.revisar_sociales(Vieja()) is None

    class Buena:
        access = "t"
        llamadas = []

        def rpc(self, nombre, **kw):
            self.llamadas.append(nombre)
            return _remoto(["soc_amigo_1"], amigos=1)
    b = Buena()
    assert L.revisar_sociales(b)["desbloqueados"] and b.llamadas == ["logros_sociales_revisar"]


# ---------------------------------------------------------------- vigía y pantalla
class Repro(QObject):
    pista_cambio = Signal(object)
    estado_cambio = Signal(str)

    def __init__(self):
        super().__init__()
        self.estado = "parado"


class Ctx(QObject):
    me_gusta_cambio = Signal(str, bool)
    listas_cambio = Signal()
    descargas_cambio = Signal()
    aviso = Signal(str)

    def __init__(self, sesion=None):
        super().__init__()
        self.reproductor = Repro()
        self.coleccion = None
        self.cuenta = {"usuario": "ana", "sesion": sesion}
        self.ventana = QWidget()
        self.ventana.resize(1000, 700)


class SesionSocial:
    access = "token"

    def __init__(self, respuesta):
        self.respuesta = respuesta
        self.llamadas = 0

    def rpc(self, nombre, **kw):
        assert nombre == "logros_sociales_revisar"
        self.llamadas += 1
        return self.respuesta


def _esperar(app):
    from descargador.hilos import esperar_todo
    for _ in range(3):
        esperar_todo(3000)
        app.processEvents()


def test_vigia_pregunta_como_mucho_cada_10_minutos_y_avisa(app, tmp_path, monkeypatch):
    from descargador.ui import logros_ui as LU
    reloj = {"t": 5000.0}
    monkeypatch.setattr(LU.time, "monotonic", lambda: reloj["t"])
    ses = SesionSocial(_remoto(["soc_amigo_1"], amigos=1))
    ctx = Ctx(ses)
    lg = _logros(tmp_path)
    vigia = LU.VigiaLogros(ctx, lg, importar=False)
    vigia._sincronizar()
    _esperar(app)
    assert ses.llamadas == 1 and lg.conseguido("soc_amigo_1")
    assert vigia.avisos.actual is not None and vigia.avisos.actual.logro.id == "soc_amigo_1"
    # dentro de los 10 minutos no se vuelve a preguntar...
    reloj["t"] += 120
    vigia._sincronizar()
    _esperar(app)
    assert ses.llamadas == 1
    # ...salvo al abrir la pantalla de logros
    d = LU.abrir_logros(ctx)
    _esperar(app)
    assert ses.llamadas == 2
    d.close()
    reloj["t"] += LU.SOCIALES_CADA + 1
    vigia._sincronizar()
    _esperar(app)
    assert ses.llamadas == 3


def test_pantalla_explica_la_comunidad_y_sus_unidades(app, tmp_path):
    from descargador.ui import logros_ui as LU
    lg = _logros(tmp_path)
    lg.mezclar_sociales(_remoto(["soc_comparte_3"], racha_compartir=3, historia_vistas=12, actual=3))
    pag = LU.PaginaLogros(lg)
    pag.resize(820, 680)
    textos = " ".join(w.text() for w in pag.findChildren(QLabel))
    assert "EN LA COMUNIDAD" in textos
    assert "Llevas 3 días seguidos compartiendo" in textos and "mandar una canción por un chat" in textos
    assert "12 de 50 personas" in textos
    assert "3 de 7 días" in textos
    pag.grab()
