# -*- coding: utf-8 -*-
"""Compatibilidad musical con un amigo y «Escuchando ahora» en el perfil y la lista de amigos
(descargador/compatibilidad.py + ui/compatibilidad_ui.py): lo que contesta supabase/compatibilidad.sql
limpio, las razones sin jerga, la huella (energía y géneros) igual que en la app, que se sube como mucho
cada 12 horas, y las tarjetas. Sin ventanas a la vista (Qt offscreen) y sin internet."""

import os
import re
import sys
import tempfile
import time
from pathlib import Path

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, Signal  # noqa: E402
from PySide6.QtWidgets import QApplication, QLabel, QProgressBar, QPushButton  # noqa: E402

from descargador import compatibilidad as CO  # noqa: E402

APP = Path(__file__).resolve().parents[2] / "app" / "lib" / "nucleo"

RESPUESTA = {
    "permitido": True, "motivo": None, "porcentaje": 72, "nivel": "muy",
    "partes": [{"clave": "artistas", "valor": 80}, {"clave": "canciones", "valor": 60},
               {"clave": "generos", "valor": 67}, {"clave": "energia", "valor": 90}],
    "artistas_comunes": ["Karol G", "Bad Bunny", "Feid", "Rauw"],
    "generos_comunes": ["Urbano", "Pop"], "canciones_comunes": 3,
    "canciones": [{"video_id": "abc12345678", "titulo": "Tema"}],
    "energia": {"mia": 70, "suya": 55},
}


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")
    CO._ultima.clear()


# ---------------------------------------------------------------- lógica
def test_lo_que_contesta_la_base_se_limpia():
    c = CO.compatibilidad_de(RESPUESTA)
    assert c["permitido"] and c["porcentaje"] == 72 and c["nivel"] == "muy"
    assert c["partes"] == [("artistas", 80), ("canciones", 60), ("generos", 67), ("energia", 90)]
    assert c["energia_mia"] == 70 and c["energia_suya"] == 55 and len(c["canciones"]) == 1
    raro = CO.compatibilidad_de({"permitido": "si", "porcentaje": 140, "partes": [{"clave": "x", "valor": -5}, 3],
                                 "artistas_comunes": ["a", " ", None, "b", "c", "d", "e", "f"], "energia": 4})
    assert raro["permitido"] is False and raro["porcentaje"] == 100 and raro["partes"] == [("x", 0)]
    assert raro["artistas_comunes"] == ["a", "None", "b", "c", "d"] and raro["energia_mia"] is None
    assert CO.compatibilidad_de(None) == CO.compatibilidad_de({"permitido": False, "motivo": "no_disponible"})
    assert CO.compatibilidad_de({"permitido": True, "porcentaje": None})["porcentaje"] is None


def test_razones_y_frases_sin_jerga():
    c = CO.compatibilidad_de(RESPUESTA)
    r = CO.razones(c, "Bea")
    assert r == ["Escuchan a los mismos artistas: Karol G, Bad Bunny, Feid.", "Tienen 3 canciones en común.",
                 "Les gusta lo mismo: Urbano, Pop.", "Tu música es más movida que la de Bea."]
    assert CO.frase(c, "Bea") == "Muy compatibles: tienen mucho en común."
    nada = CO.compatibilidad_de({"permitido": True, "partes": [{"clave": "canciones", "valor": 0},
                                                               {"clave": "generos", "valor": 0}],
                                 "canciones_comunes": 1})
    assert CO.razones(nada, "Bea") == ["Tienen una canción en común.", "Les gustan géneros distintos."]
    assert "no hay suficiente" in CO.frase(nada, "Bea")
    assert "Polos opuestos: Bea" in CO.frase({"nivel": "opuestos"}, "Bea")
    assert "solo se ve entre amigos" in CO.explicacion_motivo("solo_amigos", "Bea")
    assert "prefiere no mostrar" in CO.explicacion_motivo("ocultas", "Bea")
    assert CO.explicacion_motivo("no_disponible", "Bea") == "Ahora no se puede comparar con Bea."
    parecida = dict(c, energia_mia=50, energia_suya=58)
    assert CO.razones(parecida, "Bea")[-1] == "Su música tiene una energía parecida."
    suya = dict(c, energia_mia=20, energia_suya=58)
    assert CO.razones(suya, "Bea")[-1] == "La música de Bea es más movida que la tuya."


def test_mismos_textos_que_la_app():
    dart = (APP / "compatibilidad.dart").read_text(encoding="utf-8")
    for texto in ("¡Almas gemelas musicales!", "Muy compatibles: tienen mucho en común.",
                  "Se entienden bien: comparten bastante.", "Gustos distintos: mucho por descubrir juntos.",
                  "Aún no hay suficiente música de los dos para comparar.", "Aún no tienen canciones en común.",
                  "Tienen una canción en común.", "Les gustan géneros distintos.",
                  "Su música tiene una energía parecida.", "Todavía no escuchan a los mismos artistas."):
        assert texto in dart, texto
    assert re.search(r"cada = Duration\(hours: 12\)", dart) and CO.CADA == 12 * 3600


def test_huella_con_lo_medido_y_sin_inventar():
    rasgos = [
        {"energia": 0.8, "reproducciones": 9, "me_gusta": True, "genero": "Urbano"},     # peso 12
        {"energia": 0.2, "reproducciones": 0, "genero": "Urbano"},                       # peso 1
        {"energia": 0.5, "reproducciones": 2, "genero": "Rock"},                         # peso 3
        {"energia": None, "reproducciones": 50, "genero": "Rock"},                       # peso 51, sin energía
        {"energia": 7, "genero": "Pop"},                                                 # energía rara: fuera
        {"genero": "Salsa"},                                                             # una sola: fuera
    ]
    h = CO.huella_de_rasgos(rasgos)
    assert h["energia"] == round((0.8 * 12 + 0.2 * 1 + 0.5 * 3) / 16 * 100)          # 71
    assert h["generos"] == ["Rock", "Urbano"]                                          # Pop y Salsa: 1 canción
    assert CO.huella_de_rasgos(rasgos[:2]) == {"energia": None, "generos": ["Urbano"]}  # < 3 medidas
    assert CO.huella_de_rasgos([]) == {"energia": None, "generos": []}
    muchos = [{"genero": g} for g in "ABCDEFG" for _ in range(2)]
    assert len(CO.huella_de_rasgos(muchos)["generos"]) == 5


class SesionFalsa:
    user_id = "yo"
    access = "token"

    def __init__(self, datos=None):
        self.datos = datos or {}
        self.llamadas = []

    def pedir(self, metodo, ruta, json=None, **_k):
        nombre = ruta.replace("rpc/", "")
        self.llamadas.append((nombre, json))
        r = self.datos.get(nombre)
        if isinstance(r, Exception):
            raise r
        return r(json) if callable(r) else r

    def nombres(self):
        return [n for n, _ in self.llamadas]


def test_la_huella_se_sube_como_mucho_cada_12_horas(monkeypatch):
    from descargador import rasgos_biblioteca
    monkeypatch.setattr(rasgos_biblioteca, "biblioteca",
                        lambda col: [({}, {"energia": 0.5, "genero": "Pop"})] * 3)
    ses = SesionFalsa({"poner_huella_musical": True})
    assert CO.actualizar_huella(ses, object(), ahora=1000)
    assert ses.llamadas == [("poner_huella_musical", {"p_energia": 50, "p_generos": ["Pop"]})]
    assert not CO.actualizar_huella(ses, object(), ahora=1000 + 3600)
    assert CO.actualizar_huella(ses, object(), ahora=1000 + CO.CADA + 1)
    assert CO.actualizar_huella(ses, object(), ahora=1000 + CO.CADA + 2, forzar=True)
    # sin red (o con una base sin compatibilidad.sql) no queda marcada: se intenta la próxima vez
    from descargador.nube import SinConexion
    mala = SesionFalsa({"poner_huella_musical": SinConexion()})
    mala.user_id = "otra"
    assert not CO.actualizar_huella(mala, object(), ahora=50)
    assert "otra" not in CO._ultima
    assert not CO.actualizar_huella(None, object()) and not CO.actualizar_huella(ses, None)


# ---------------------------------------------------------------- tarjetas
class CtxFalso(QObject):
    aviso = Signal(str)

    def __init__(self, sesion=None):
        super().__init__()
        self.cuenta = {"usuario": "yo", "nombre": "Yo", "sesion": sesion}
        self.avisos = []
        self.aviso.connect(self.avisos.append)
        self.navegaciones = []
        self.reproductor = None
        self.coleccion = None
        self.ventana = None

    def navegar(self, d):
        self.navegaciones.append(d)


def _textos(w):
    return " ".join(x.text() for x in w.findChildren(QLabel))


def esperar(app, cond, que, maximo=5):
    fin = time.time() + maximo
    while not cond():
        app.processEvents()
        if time.time() > fin:
            pytest.fail(f"No pasó a tiempo: {que}")
        time.sleep(0.02)


def test_tarjeta_con_porcentaje_partes_razones_y_lista(app):
    from descargador.ui.compatibilidad_ui import TarjetaCompatibilidad
    ses = SesionFalsa({"mezcla_con": {"permitido": True, "comunes": [], "mias": [], "suyas": []}})
    ctx = CtxFalso(ses)
    t = TarjetaCompatibilidad(ctx, "bea-id", "Bea", cargar=lambda: CO.compatibilidad_de(RESPUESTA))
    t.resize(700, 400)
    assert not t.isHidden()
    txt = _textos(t)
    for esperado in ("72%", "Compatibilidad musical", "Muy compatibles", "Artistas", "Energía",
                     "Karol G, Bad Bunny, Feid", "Tienen 3 canciones en común", "Urbano, Pop"):
        assert esperado in txt, esperado
    barras = t.findChildren(QProgressBar)
    assert [b.value() for b in barras] == [80, 60, 67, 90]
    assert barras[0].accessibleName() == "Artistas: 80 por ciento"
    bt = [b for b in t.findChildren(QPushButton) if "lista mezclada" in b.text()]
    assert bt
    bt[0].click()
    esperar(app, lambda: "mezcla_con" in ses.nombres() and ctx.avisos[-1:] != ["Preparando su mezcla…"],
            "pide la mezcla")
    t.grab()


def test_tarjeta_sin_datos_oculta_o_respaldo(app):
    from descargador.ui.compatibilidad_ui import TarjetaCompatibilidad
    ctx = CtxFalso(SesionFalsa())
    sin = TarjetaCompatibilidad(ctx, "x", "Bea", cargar=lambda: CO.compatibilidad_de(
        {"permitido": True, "porcentaje": None, "partes": []}))
    assert "—" in _textos(sin) and "escuchen un poco más" in _textos(sin)
    # no son amigos / base vieja: la afinidad de siempre
    from PySide6.QtWidgets import QLabel as L
    respaldo = L("Os parecéis un 40 %")
    no = TarjetaCompatibilidad(ctx, "x", "Bea", respaldo=respaldo,
                               cargar=lambda: CO.compatibilidad_de({"permitido": False, "motivo": "solo_amigos"}))
    assert not no.isHidden() and "Os parecéis un 40 %" in _textos(no)
    nada = TarjetaCompatibilidad(ctx, "x", "Bea",
                                 cargar=lambda: CO.compatibilidad_de({"permitido": False, "motivo": "no_disponible"}))
    assert nada.isHidden()
    oculta = TarjetaCompatibilidad(ctx, "x", "Bea",
                                   cargar=lambda: CO.compatibilidad_de({"permitido": False, "motivo": "ocultas"}))
    assert "prefiere no mostrar" in _textos(oculta)
    sin_boton = TarjetaCompatibilidad(ctx, "x", "Bea", con_lista=False, cargar=lambda: CO.compatibilidad_de(RESPUESTA))
    assert not [b for b in sin_boton.findChildren(QPushButton) if "lista" in b.text()]


def test_tarjeta_pide_a_la_nube_y_si_falla_usa_el_respaldo(app):
    from descargador.nube import ErrorNube
    from descargador.ui.compatibilidad_ui import TarjetaCompatibilidad
    ses = SesionFalsa({"compatibilidad_con": RESPUESTA, "poner_huella_musical": True})
    t = TarjetaCompatibilidad(CtxFalso(ses), "bea-id", "Bea")
    esperar(app, lambda: not t.isHidden(), "llega la compatibilidad")
    assert ("compatibilidad_con", {"p_otro": "bea-id"}) in ses.llamadas and "72%" in _textos(t)
    vieja = SesionFalsa({"compatibilidad_con": ErrorNube("Could not find the function")})
    respaldo = QLabel("Os parecéis un 40 %")
    t2 = TarjetaCompatibilidad(CtxFalso(vieja), "bea-id", "Bea", respaldo=respaldo)
    esperar(app, lambda: not t2.isHidden(), "enseña el respaldo")
    assert "Os parecéis" in _textos(t2)


class FuenteFalsa(QObject):
    cambio = Signal()

    def __init__(self):
        super().__init__()
        self.datos = {}

    def de(self, i):
        return self.datos.get(i)

    def refrescar(self, *a, **k):
        pass


def _escucha(sala=None):
    return {"id": "bea-id", "usuario": "bea", "nombre": "Bea", "visible": "Bea", "sala": sala,
            "pista": {"video_id": "abc12345678", "titulo": "Provenza", "artista": "Karol G", "miniatura": ""},
            "cancion": "Provenza · Karol G", "actualizado": time.time()}


def test_escuchando_en_perfil_aparece_y_se_va(app):
    from descargador.ui.compatibilidad_ui import EscuchandoEnPerfil
    f = FuenteFalsa()
    w = EscuchandoEnPerfil(CtxFalso(SesionFalsa()), "bea-id", "Bea", fuente=f)
    assert w.isHidden()                                   # sin nada sonando no ocupa lugar
    f.datos["bea-id"] = _escucha()
    f.cambio.emit()
    assert not w.isHidden() and "Provenza" in _textos(w) and "Escuchando ahora" in _textos(w)
    assert w.boton.text() == "Escuchar juntos"
    f.datos["bea-id"] = _escucha("ABC123")
    f.cambio.emit()
    assert w.boton.text() == "Unirme" and "en una sala" in _textos(w)
    f.datos.clear()
    f.cambio.emit()
    assert w.isHidden()


def test_lista_de_amigos_muestra_lo_que_suena(app, monkeypatch):
    from descargador.ui.paginas import amigos as A
    from descargador.ui.paginas import chat_musical as CM
    f = FuenteFalsa()
    monkeypatch.setattr(CM, "escuchando", lambda ctx: f)
    ctx = CtxFalso(SesionFalsa())
    monkeypatch.setattr(A.S, "social_de", lambda c: object())
    panel = A.PanelAmigos(ctx)
    panel.cargado = True
    bea = {"id": "bea-id", "usuario": "bea", "nombre": "Bea"}
    panel._pintar([bea])
    assert "@bea" in _textos(panel)
    f.datos["bea-id"] = _escucha()
    f.cambio.emit()
    from PySide6.QtCore import QCoreApplication, QEvent
    QCoreApplication.sendPostedEvents(None, QEvent.DeferredDelete)      # lo de antes se borra
    assert "Provenza · Karol G" in _textos(panel) and "@bea" not in _textos(panel)
    ayudas = [b.toolTip() for b in panel.findChildren(QPushButton)]
    assert "Escuchar juntos con Bea" in ayudas
