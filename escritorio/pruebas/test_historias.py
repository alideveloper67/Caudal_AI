# -*- coding: utf-8 -*-
"""Historias musicales de 24 horas en el escritorio (descargador/historias.py y ui/paginas/historias_ui.py),
igual que en la app.

Sin internet ni ventanas (Qt offscreen): la sesión de la nube es un doble que contesta lo que contestaría
supabase/historias.sql, y el reproductor es otro doble. Con CAPTURAS=<carpeta> guarda imágenes para
revisarlas a ojo.
"""

import os
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, QPoint, Qt, Signal  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
from PySide6.QtWidgets import QApplication, QDialog, QLabel, QPushButton  # noqa: E402

from descargador import historias as H  # noqa: E402
from descargador import nube  # noqa: E402

CAPTURAS = os.environ.get("CAPTURAS")


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")


# ====================================================================== dobles
class SesionFalsa:
    user_id = "yo-id"
    access = "token"

    def __init__(self, datos=None):
        self.datos = datos or {}
        self.llamadas = []

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        r = self.datos.get(nombre)
        if isinstance(r, Exception):
            raise r
        return r(p) if callable(r) else r

    def nombres(self):
        return [n for n, _p in self.llamadas]

    def params(self, nombre):
        return [p for n, p in self.llamadas if n == nombre]


class ReproductorFalso(QObject):
    estado_cambio = Signal(str)
    pista_cambio = Signal(object)

    def __init__(self, estado="parado", actual=None):
        super().__init__()
        self.estado = estado
        self.actual = actual
        self.tramos = []
        self.pausas = 0
        self.reanudadas = 0
        self.devueltas = []
        self.soltados = 0
        self.cast = None

    def probar_tramo(self, pista, inicio, segundos=12.0, contexto=None, aviso_fin=""):
        self.tramos.append((pista["video_id"], inicio, segundos, contexto, aviso_fin))
        self.actual = pista
        self.estado = "sonando"

    def pausar(self):
        self.pausas += 1
        self.estado = "pausa"

    def reanudar(self):
        self.reanudadas += 1
        self.estado = "sonando"

    def soltar_tramo(self):
        self.soltados += 1
        return True

    def recordar_cola(self):
        return {"secuencia": ["lo-mio"], "actual": self.actual, "posicion": 83.0}

    def devolver_cola(self, foto):
        self.devueltas.append(foto)
        self.actual = (foto or {}).get("actual")
        self.estado = "parado"


class CtxFalso(QObject):
    aviso = Signal(str)

    def __init__(self, sesion, reproductor=None):
        super().__init__()
        self.cuenta = {"usuario": "ana", "nombre": "Ana", "sesion": sesion}
        self.avisos = []
        self.aviso.connect(self.avisos.append)
        self.navegaciones = []
        self.reproductor = reproductor
        self.ajustes = {}
        self.ventana = None

    def navegar(self, d):
        self.navegaciones.append(d)


def esperar(app, cond, que, maximo=10):
    fin = time.time() + maximo
    while not cond():
        app.processEvents()
        if time.time() > fin:
            pytest.fail(f"No pasó a tiempo: {que}")
        time.sleep(0.02)


def dejar_correr(app, segundos=0.3):
    fin = time.time() + segundos
    while time.time() < fin:
        app.processEvents()
        time.sleep(0.02)


def textos(widget):
    return " | ".join(x.text() for x in widget.findChildren(QLabel)) + " | " + " | ".join(
        b.text() for b in widget.findChildren(QPushButton))


def captura(w, nombre):
    if CAPTURAS:
        os.makedirs(CAPTURAS, exist_ok=True)
        w.grab().save(os.path.join(CAPTURAS, nombre + ".png"))


# ====================================================================== datos de ejemplo
def _iso(d):
    return d.astimezone(timezone.utc).isoformat()


AHORA = datetime.now(timezone.utc)
CANCION = {"video_id": "abc12345678", "titulo": "Jeremías 17-5", "artista": "Canserbero", "miniatura": ""}


def _h(i, mia=False, vista=False, inicio=30, texto="", emoji=None, letra=(), estilo="aurora", vence=None):
    d = {"id": i, "cancion": dict(CANCION, video_id=f"vid{i:08d}", titulo=f"Canción {i}"), "inicio": inicio,
         "largo": 15, "texto": texto, "emoji": emoji, "estilo": estilo, "letra": [list(x) for x in letra],
         "creado": _iso(AHORA - timedelta(hours=2)), "vence": _iso(vence or AHORA + timedelta(hours=22)),
         "es_mia": mia, "vista": vista}
    if mia:
        d["vistas"] = 4
    return d


def _g(usuario, hs, mio=False):
    return {"usuario": usuario, "nombre": usuario.capitalize(), "foto_url": "", "user_id": f"id_{usuario}",
            "marco": "ninguno", "es_mio": mio, "historias": hs}


def grupos():
    return [H.grupo_limpio(_g("carla", [_h(1, texto="Esta me encanta", emoji="🔥",
                                           letra=[(0, "Primera línea"), (6000, "Segunda línea")]),
                                        _h(2, texto="La segunda")])),
            H.grupo_limpio(_g("beto", [_h(3, texto="La de Beto")]))]


# ====================================================================== datos
def test_modelos_tolerantes():
    h = H.historia_limpia(dict(_h(1, letra=[(9000, "tercera"), (0, "primera"), (99999, "muy tarde"), (500, "  ")]),
                               emoji="💩", estilo="RARO", inicio=99999))
    assert h["emoji"] is None and h["estilo"] == "portada" and h["inicio"] == H.MAX_INICIO
    assert [t for _ms, t in h["letra"]] == ["primera", "tercera", "muy tarde"]
    assert h["letra"][-1][0] == 15000                       # nada pasa del final del fragmento
    assert h["vistas"] is None                              # a quien no es dueño no le llega el número
    mia = H.historia_limpia(_h(2, mia=True))
    assert mia["vista"] and mia["vistas"] == 4
    assert H.historia_limpia({"id": 3, "cancion": {"titulo": "sin video"}}) is None
    assert H.historia_limpia("nada") is None
    g = H.grupo_limpio(_g("ana", [_h(1, vista=True), _h(2, vence=AHORA - timedelta(minutes=1)), _h(3), _h(4)]))
    assert [x["id"] for x in g["historias"]] == [1, 3, 4]
    assert H.sin_ver(g) == 2 and H.hay_sin_ver(g) and H.primera_sin_ver(g) == 1


def test_letra_del_tramo_e_inicio():
    lineas = [(10000, "muy vieja"), (55000, "la que sonaba"), (61000, "dentro uno"), (70000, "  dentro   dos "),
              (75000, "justo al final"), (80000, "fuera")]
    t = H.letra_del_tramo(lineas, 60)
    assert t == [(0, "la que sonaba"), (1000, "dentro uno"), (10000, "dentro dos")]
    assert H.letra_del_tramo(lineas, 20) == []
    assert len(H.letra_del_tramo([(i * 500, f"l{i}") for i in range(30)], 0)) == H.MAX_LINEAS
    assert (H.linea_activa(t, 0), H.linea_activa(t, 1500), H.linea_activa(t, 14000)) == (0, 1, 2)
    assert H.linea_activa([(2000, "x")], 500) == -1
    assert H.inicio_sugerido(0, []) == 0 and H.inicio_sugerido(180, []) == 60
    assert H.inicio_sugerido(180, [(55000, "a"), (66000, "b")]) == 55
    assert H.inicio_sugerido(3000, []) == H.MAX_INICIO


def test_vistas_y_respuesta():
    v = H.vistas_limpias({"total": 5, "sin_nombre": 3, "personas": [{"usuario": "beto", "nombre": "Beto"},
                                                                    {"nombre": "sin usuario"}]})
    assert H.resumen_vistas(v) == "La vieron 5 personas" and len(v["personas"]) == 1
    assert "3 personas más" in H.nota_sin_nombre(v)
    assert H.resumen_vistas({"total": 0}) == "Nadie la ha visto todavía"
    assert H.resumen_vistas({"total": 1}) == "La vio 1 persona"
    p = dict(CANCION, historia={"id": 4, "inicio": 45, "texto": "hola"})
    assert H.es_respuesta(p) and not H.es_respuesta(CANCION) and H.texto_respuesta(p) == "hola"
    assert "historia" not in H.pista_sin_respuesta(p)
    assert H.limpiar_texto("  hola \n  mundo  ") == "hola mundo"
    assert H.limpiar_respuesta("a\r\n\n\n\nb") == "a\n\nb"


def test_secuencia():
    gs = [H.grupo_limpio(_g("ana", [_h(1, vista=True), _h(2), _h(3)])), H.grupo_limpio(_g("nadie", [])),
          H.grupo_limpio(_g("beto", [_h(4), _h(5)]))]
    s = H.Secuencia(gs)
    assert len(s.grupos) == 2 and s.actual["id"] == 2      # empieza en la primera sin ver
    assert s.siguiente() and s.actual["id"] == 3
    assert s.siguiente() and s.actual["id"] == 4 and s.actual_grupo["persona"]["usuario"] == "beto"
    assert s.anterior() and s.actual["id"] == 3
    s.siguiente(), s.siguiente()
    assert not s.siguiente()
    s2 = H.Secuencia(gs, grupo=2)
    assert s2.actual_grupo["persona"]["usuario"] == "beto"
    assert s2.anterior_persona() and s2.actual["id"] == 2
    s2.marcar_vista()
    assert H.sin_ver(s2.actual_grupo) == 1
    assert s2.quitar_actual() and [x["id"] for x in s2.actual_grupo["historias"]] == [1, 3]
    assert gs[0]["historias"][1]["id"] == 2                # no toca lo que se le pasó
    sola = H.Secuencia([H.grupo_limpio(_g("eva", [_h(9)]))])
    assert not sola.quitar_actual()
    assert H.Secuencia([]).vacia


# ====================================================================== API
def test_api():
    ses = SesionFalsa({"publicar_historia": _h(7, mia=True), "responder_historia": {"chat": "c1", "mensaje": 9},
                       "historias_amigos": [_g("yo", [_h(1, mia=True)], mio=True), _g("ana", []),
                                            _g("beto", [_h(2)])],
                       "historias_de": nube.ErrorNube("no existe"), "vistas_historia": {"total": 2}})
    api = H.HistoriasApi(ses)
    h = api.publicar(CANCION, 9999, "  hola   ", "💩", "SAKURA", [(i * 100, f"l{i}") for i in range(20)])
    assert h["id"] == 7
    p = ses.params("publicar_historia")[0]
    assert p["p_inicio"] == H.MAX_INICIO and p["p_texto"] == "hola" and p["p_emoji"] is None
    assert p["p_estilo"] == "sakura" and len(p["p_letra"]) == H.MAX_LINEAS
    assert p["p_cancion"]["video_id"] == "abc12345678"
    assert [g["persona"]["usuario"] for g in api.amigos()] == ["yo", "beto"]
    assert api.de("@Ana") is None and ses.params("historias_de")[0] == {"p_usuario": "ana"}
    assert api.responder(4, "  🔥  ") == "c1" and ses.params("responder_historia")[0] == {"p_id": 4, "p_texto": "🔥"}
    assert api.vistas(4)["total"] == 2
    sin_red = H.HistoriasApi(SesionFalsa({"historias_amigos": nube.SinConexion("x"),
                                          "ver_historia": nube.SinConexion("x")}))
    with pytest.raises(nube.SinConexion):
        sin_red.amigos()
    sin_red.ver(3)                                         # nunca lanza
    assert H.api_de(CtxFalso(None)) is None and H.api_de(CtxFalso(ses)) is not None


# ====================================================================== sonido
H1 = H.historia_limpia(_h(1, inicio=42))


def test_sonido_pausa_y_devuelve_lo_que_sonaba():
    r = ReproductorFalso("sonando", {"video_id": "antes"})
    s = H.SonadorHistorias(r)
    s.abrir()
    assert r.pausas == 1 and s.sonaba
    assert s.sonar(H1) and r.tramos[-1][:2] == ("vid00000001", 42) and s.sonando()
    assert r.tramos[-1][3]["id"] == "historia" and r.tramos[-1][4] == ""
    s.pausar()
    assert r.estado == "pausa"
    s.reanudar()
    assert r.estado == "sonando"
    s.cerrar()
    assert r.devueltas and r.devueltas[-1]["actual"] == {"video_id": "antes"}
    assert r.estado == "sonando" and r.reanudadas == 2      # sigue sonando en su segundo


def test_sonido_sin_nada_antes_y_en_pausa():
    r = ReproductorFalso()
    s = H.SonadorHistorias(r)
    s.abrir()
    s.sonar(H1)
    s.cerrar()
    assert not r.devueltas and r.estado == "pausa" and r.soltados == 1
    r2 = ReproductorFalso("pausa", {"video_id": "antes"})
    s2 = H.SonadorHistorias(r2)
    s2.abrir()
    assert r2.pausas == 0
    s2.sonar(H1)
    s2.cerrar()
    assert r2.devueltas and r2.estado == "parado" and r2.reanudadas == 0   # vuelve en pausa


def test_sonido_respeta_lo_que_pone_la_persona():
    r = ReproductorFalso("sonando", {"video_id": "antes"})
    s = H.SonadorHistorias(r)
    s.abrir()
    s.sonar(H1)
    r.actual = {"video_id": "otra"}
    assert not s.sonar(H.historia_limpia(_h(2)))           # no se pisa
    s.cerrar()
    assert not r.devueltas and r.actual == {"video_id": "otra"}
    # abrir y cerrar sin que suene ninguna: lo de antes sigue
    r2 = ReproductorFalso("sonando", {"video_id": "antes"})
    s2 = H.SonadorHistorias(r2)
    s2.abrir()
    s2.cerrar()
    assert r2.estado == "sonando" and r2.reanudadas == 1
    # enviando la música a otro aparato no se toca nada
    r3 = ReproductorFalso("sonando", {"video_id": "antes"})
    r3.cast = type("Cast", (), {"activo": True})()
    s3 = H.SonadorHistorias(r3)
    s3.abrir()
    assert not s3.sonar(H1) and r3.pausas == 0
    s3.cerrar()
    assert H.SonadorHistorias(None).sonar(H1) is False


# ====================================================================== pantallas
def _clic(w, x, y):
    QTest.mouseClick(w, Qt.LeftButton, Qt.NoModifier, QPoint(int(x), int(y)))


def test_visor_avanza_pausa_y_cierra(app):
    from descargador.ui.paginas.historias_ui import VisorHistorias
    ses = SesionFalsa()
    ctx = CtxFalso(ses)
    d = VisorHistorias(ctx, grupos(), H.HistoriasApi(ses), puede_responder=lambda _g: True, con_sonido=False,
                       con_paleta=False)
    d.reloj.stop()                                          # el tiempo lo movemos a mano
    d.show()
    app.processEvents()
    assert not d.pausado                                    # abrir no deja el foco en el campo (ni pausa)
    t = textos(d)
    assert "Carla" in t and "Canción 1 · Canserbero" in t and "Enviar" in t
    assert d.pie_responder.isVisible() and not d.pie_mio.isVisible() and not d.bt_borrar.isVisible()
    esperar(app, lambda: ses.params("ver_historia") == [{"p_id": 1}], "anota lo visto")
    d.avanzar(7000)
    assert d.lienzo.ms == 7000 and abs(d.barras.fraccion - 7000 / 15000) < 0.01
    captura(d, "historia_visor_escritorio")
    # mantener pulsado pausa; al soltar sigue
    QTest.mousePress(d.lienzo, Qt.LeftButton, Qt.NoModifier, QPoint(200, 380))
    dejar_correr(app, 0.45)
    assert d.pausado
    QTest.mouseRelease(d.lienzo, Qt.LeftButton, Qt.NoModifier, QPoint(200, 380))
    assert not d.pausado and d.actual["id"] == 1             # soltar no pasa de historia
    # clic a la derecha: la siguiente; a la izquierda: vuelve
    _clic(d.lienzo, d.lienzo.width() * 0.8, 380)
    assert d.actual["id"] == 2 and d.ms == 0
    _clic(d.lienzo, 20, 380)
    assert d.actual["id"] == 1
    # al acabar el fragmento pasa sola, y de persona en persona
    d.avanzar(15000)
    d.avanzar(15000)
    assert d.actual["id"] == 3 and "Beto" in d.et_nombre.text()
    esperar(app, lambda: [p["p_id"] for p in ses.params("ver_historia")] == [1, 2, 3], "las tres vistas")
    assert all(not H.hay_sin_ver(g) for g in d.grupos_final)
    # espacio pausa
    QTest.keyClick(d, Qt.Key_Space)
    assert d.pausado
    QTest.keyClick(d, Qt.Key_Space)
    assert not d.pausado
    # arrastrar hacia abajo cierra
    QTest.mousePress(d.lienzo, Qt.LeftButton, Qt.NoModifier, QPoint(200, 200))
    QTest.mouseRelease(d.lienzo, Qt.LeftButton, Qt.NoModifier, QPoint(205, 380))
    assert d.result() == QDialog.Rejected and not d.isVisible()


def test_visor_responder_y_lo_mio(app, monkeypatch):
    from descargador.ui.paginas import historias_ui as HU
    ses = SesionFalsa({"responder_historia": {"chat": "c1"}, "borrar_historia": True,
                       "vistas_historia": {"total": 4, "sin_nombre": 2,
                                           "personas": [{"usuario": "beto", "nombre": "Beto"},
                                                        {"usuario": "dani", "nombre": "Dani"}]}})
    ctx = CtxFalso(ses)
    api = H.HistoriasApi(ses)
    d = HU.VisorHistorias(ctx, grupos(), api, puede_responder=lambda _g: True, con_sonido=False, con_paleta=False)
    d.reloj.stop()
    assert not hasattr(d, "botones_emoji")              # ya no hay emojis de reacción
    d.campo.setText("Qué temazo")
    d.bt_enviar.click()
    esperar(app, lambda: d.aviso_texto is not None, "avisa")
    assert ses.params("responder_historia") == [{"p_id": 1, "p_texto": "Qué temazo"}] and d.campo.text() == ""
    assert d.aviso_texto == "Enviado. A Carla le llega por el chat."
    # sin likes_respuestas.sql (la sesión falsa no sabe likes_historia): no sale el corazón
    dejar_correr(app, 0.1)
    assert d.bt_me_gusta.isHidden() and d.pie_like.isHidden()
    d.reject()
    # quien no es amigo no ve dónde responder
    d2 = HU.VisorHistorias(ctx, grupos(), api, con_sonido=False, con_paleta=False)
    assert d2.pie_responder.isHidden()
    d2.reject()
    # las mías: «Visto por», cuánto le queda y borrar
    mias = [H.grupo_limpio(_g("yo", [_h(5, mia=True), _h(6, mia=True)], mio=True))]
    d3 = HU.VisorHistorias(ctx, mias, api, con_sonido=False, con_paleta=False)
    d3.reloj.stop()
    assert "Tu historia" in d3.et_nombre.text() and d3.bt_vistas.text() == "Visto por 4"
    assert "Quedan" in d3.et_quedan.text() and not d3.bt_borrar.isHidden()
    dejar_correr(app, 0.1)
    assert {"p_id": 5} not in ses.params("ver_historia")    # lo mío no se anota como visita
    v = HU.DialogoVistoPor(ctx, lambda: api.vistas(5))
    esperar(app, lambda: v.vistas is not None, "carga las vistas")
    t = textos(v)
    assert "La vieron 4 personas" in t and "Beto" in t and "Dani" in t and "2 personas más" in t
    captura(v, "historia_visto_por_escritorio")
    v.reject()
    cambios = []
    d3.cambio.connect(lambda: cambios.append(1))
    d3.borrar(confirmado=True)
    esperar(app, lambda: cambios, "borra")
    assert ses.params("borrar_historia") == [{"p_id": 5}] and d3.actual["id"] == 6
    d3.borrar(confirmado=True)
    esperar(app, lambda: len(cambios) == 2, "borra la última")
    esperar(app, lambda: d3.result() == QDialog.Accepted, "se cierra al no quedar nada")


def test_visor_suena_y_devuelve_la_musica(app):
    from descargador.ui.paginas.historias_ui import abrir_historias, VisorHistorias
    r = ReproductorFalso("sonando", {"video_id": "antes"})
    ctx = CtxFalso(SesionFalsa(), r)
    d = VisorHistorias(ctx, grupos(), H.HistoriasApi(SesionFalsa()), con_paleta=False)
    assert r.pausas == 1 and r.tramos[-1][:2] == ("vid00000001", 30)
    d.pausar(True)
    assert r.estado == "pausa"
    d.pausar(False)
    d.siguiente()
    assert r.tramos[-1][0] == "vid00000002"
    d.reject()
    assert r.devueltas and r.actual == {"video_id": "antes"} and r.estado == "sonando"
    assert abrir_historias(ctx, [], None) == ([], False)


def test_creador(app):
    from descargador.ui.paginas.historias_ui import DialogoCrearHistoria
    ses = SesionFalsa({"publicar_historia": _h(10, mia=True)})
    ctx = CtxFalso(ses)
    lineas = [(55000, "Antes del estribillo"), (61000, "El estribillo"), (66000, "Sigue")]
    d = DialogoCrearHistoria(ctx, H.HistoriasApi(ses), CANCION, 180, cargar_letra=lambda _c: lineas,
                             con_sonido=False, con_paleta=False)
    esperar(app, lambda: d.letra_lista, "carga la letra")
    assert d.inicio == 61 and d.et_tramo.text() == "1:01 – 1:16"
    assert d.barra.lineas == lineas and "2 líneas" in d.et_letra.text()
    d.poner_inicio(d.inicio - 5)
    assert d.inicio == 56 and "3 líneas" in d.et_letra.text()
    d.poner_inicio(9999)
    assert d.inicio == 165                                  # no se pasa del final
    d.poner_inicio(56)
    # sin selector de emojis: si se quieren, se escriben con el teclado dentro del texto
    assert not hasattr(d, "fichas")
    d.texto.setText("Mi canción del día 🌙")
    d.muestras["sakura"].click()
    assert d.vista.h["emoji"] is None and d.vista.h["estilo"] == "sakura" and d.vista.h["texto"] == "Mi canción del día 🌙"
    d.show()
    d.vista.poner_ms(1200)
    app.processEvents()
    captura(d, "historia_creador_escritorio")
    d.publicar()
    esperar(app, lambda: d.historia is not None, "publica")
    p = ses.params("publicar_historia")[0]
    assert p["p_inicio"] == 56 and p["p_texto"] == "Mi canción del día 🌙" and p["p_emoji"] is None
    assert p["p_estilo"] == "sakura"
    assert p["p_letra"] == [[0, "Antes del estribillo"], [5000, "El estribillo"], [10000, "Sigue"]]
    # sin letra con tiempos lo avisa claro
    d2 = DialogoCrearHistoria(ctx, None, CANCION, 0, cargar_letra=lambda _c: [], con_sonido=False, con_paleta=False)
    esperar(app, lambda: d2.letra_lista, "sin letra")
    assert "no tiene letra con tiempos" in d2.et_letra.text()
    d2.reject()


def test_fila_de_notas_con_historias(app):
    from descargador import perfil_social as PS
    from descargador.ui.paginas.notas_fila import FilaNotas
    ctx = CtxFalso(SesionFalsa())
    gs = [H.grupo_limpio(_g("yo", [_h(1, mia=True)], mio=True)), H.grupo_limpio(_g("carla", [_h(2)])),
          H.grupo_limpio(_g("dani", [_h(3, vista=True)])), H.grupo_limpio(_g("bea", [_h(4)]))]
    nota_bea = PS.nota_limpia({"id": 9, "cancion": CANCION, "texto": "hola", "usuario": "bea", "nombre": "Bea",
                               "es_mia": False, "creado": _iso(AHORA), "vence": _iso(AHORA + timedelta(hours=3))})
    f = FilaNotas(ctx, None, notas=[nota_bea], historias=gs, historias_api=H.HistoriasApi(SesionFalsa()),
                  mi_nombre="Ana")
    assert not f.isHidden()
    nombres = [p.findChildren(QLabel)[-1].text() for p in f.personas]
    assert nombres == ["Tu nota", "Carla", "Bea", "Dani"]   # sin ver, notas, ya vistas
    aros = [p.aro for p in f.personas]
    assert all(a is not None and a.hay for a in aros)
    assert [a.sin_ver for a in aros] == [True, True, True, False]
    assert f.personas[0].mas is not None                     # el «+» para crear la mía
    f.resize(700, 220)
    captura(f, "historia_fila_escritorio")
    assert [g["persona"]["usuario"] for g in f.orden_historias()] == ["yo", "carla", "bea", "dani"]
    # sin historias ni notas de amigos sigue sin ocupar lugar; sin la API, como siempre
    vacia = FilaNotas(ctx, None, notas=[], historias=[], historias_api=H.HistoriasApi(SesionFalsa()))
    assert vacia.isHidden()
    vieja = FilaNotas(ctx, None, notas=[nota_bea])
    assert vieja.personas[0].aro is None and vieja.personas[0].foto.width() == 68
    # con la API de la cuenta pide las historias solo
    ses = SesionFalsa({"notas_amigos": [], "historias_amigos": [_g("carla", [_h(2)])]})
    f2 = FilaNotas(CtxFalso(ses), PS.PerfilSocialApi(ses))
    esperar(app, lambda: not f2.isHidden(), "aparece con historias aunque no haya notas")
    assert "historias_amigos" in ses.nombres()


def test_aro_del_perfil(app):
    from PySide6.QtWidgets import QWidget
    from descargador.ui.paginas import perfil_comun as PC
    from descargador.ui.paginas.historias_ui import HistoriasEnAvatar
    ctx = CtxFalso(SesionFalsa())
    cont = QWidget()
    cont.resize(400, 300)
    av = PC.Avatar(148, "Ana", None, None, padre=cont)
    av.move(26, 60)
    g = H.grupo_limpio(_g("carla", [_h(1)]))
    x = HistoriasEnAvatar(ctx, av, "carla", grupo=g, cargar=False, api=H.HistoriasApi(SesionFalsa()))
    assert x.aro.hay and x.aro.sin_ver and x.mas is None and not x.aro.testAttribute(Qt.WA_TransparentForMouseEvents)
    assert x.aro.geometry().center() == av.geometry().center()
    mio = HistoriasEnAvatar(ctx, av, "ana", propio=True, cargar=False, api=H.HistoriasApi(SesionFalsa()))
    assert not mio.aro.hay and mio.mas is not None
    # con la API: sin el SQL no sale nada
    ses = SesionFalsa({"historias_de": nube.ErrorNube("no existe")})
    y = HistoriasEnAvatar(CtxFalso(ses), av, "carla")
    esperar(app, lambda: "historias_de" in ses.nombres(), "pide")
    dejar_correr(app, 0.2)
    assert not y.aro.hay and y.aro.isHidden()


def test_lienzo_aguanta_tamanos(app):
    from descargador.ui.paginas.historias_ui import LienzoHistoria
    h = H.historia_limpia(_h(1, texto="Un texto bastante largo para ver que no se sale de su sitio", emoji="🎧",
                             letra=[(0, "Una línea de la letra muy pero muy larga que tiene que caber como sea")]))
    for w, alto in ((160, 284), (390, 760), (900, 500)):
        lz = LienzoHistoria(h, con_paleta=False)
        lz.resize(w, alto)
        lz.poner_ms(3000)
        assert not lz.grab().isNull()
    sin_letra = LienzoHistoria(H.historia_limpia(_h(2, estilo="portada")), con_paleta=False)
    sin_letra.resize(300, 540)
    sin_letra.grab()


def test_disenos_nuevos_en_el_visor(app):
    """Los 17 diseños (los 10 nuevos con su adorno sencillo) se pintan sin errores; uno desconocido es la carátula."""
    from descargador.ui.paginas.historias_ui import LienzoHistoria
    assert len(H.ESTILOS) == 17 and H.ESTILOS_DISENO == H.ESTILOS[7:]
    assert set(H.NOMBRES_ESTILO) == set(H.ESTILOS) and set(H.COLORES_ESTILO) == set(H.ESTILOS) - {"portada"}
    assert H.estilo_valido("VINILO") == "vinilo" and H.estilo_valido("galaxia") == "portada"
    assert H.historia_limpia(_h(1, estilo="de-una-app-futura"))["estilo"] == "portada"
    for e in H.ESTILOS:
        for w, alto in ((160, 284), (390, 760)):
            lz = LienzoHistoria(H.historia_limpia(_h(1, estilo=e, texto="Hola", emoji="🎧")), con_paleta=False)
            lz.resize(w, alto)
            lz.poner_ms(6000)
            assert not lz.grab().isNull(), e


def test_disenos_exclusivos_en_el_visor(app):
    """Los 12 exclusivos de donadores (disenos_donador.sql y disenos_donador_2.sql) tienen nombre, colores y
    pariente sencillo, y se pintan sin errores (también las historias viejas con emoji)."""
    from descargador.ui.paginas.historias_ui import LienzoHistoria
    assert H.ESTILOS_EXCLUSIVOS == ["aurora_boreal", "cosmos", "fuego_liquido", "disco_oro", "lluvia_neon", "prisma",
                                    "duotono", "papel", "marmol", "grano", "seda", "crepusculo"]
    exc = set(H.ESTILOS_EXCLUSIVOS)
    assert set(H.NOMBRES_EXCLUSIVOS) == exc and set(H.COLORES_EXCLUSIVOS) == exc and set(H.RESPALDO_EXCLUSIVO) == exc
    assert all(r in H.ESTILOS for r in H.RESPALDO_EXCLUSIVO.values())
    assert H.RESPALDO_EXCLUSIVO["papel"] == "minimal" and H.RESPALDO_EXCLUSIVO["crepusculo"] == "atardecer"
    assert H.nombre_estilo("marmol") == "Mármol" and H.estilo_valido("GRANO") == "grano"
    for e in H.ESTILOS_EXCLUSIVOS:
        for w, alto in ((160, 284), (390, 760)):
            lz = LienzoHistoria(H.historia_limpia(_h(1, estilo=e, texto="Hola", emoji="🎧")), con_paleta=False)
            lz.resize(w, alto)
            lz.poner_ms(6000)
            assert not lz.grab().isNull(), e


def test_respuesta_en_el_chat_del_escritorio():
    """La tarjeta que llega por el chat se reconoce (el chat de escritorio pone «Respondió a tu historia»)."""
    import inspect
    from descargador.ui.paginas import mensajes
    assert "H.es_respuesta(p)" in inspect.getsource(mensajes)


# ====================================================================== me gusta (likes_respuestas.sql)
def test_me_gusta_a_una_historia(app):
    from descargador.ui.paginas import historias_ui as HU
    estado = {"me_gusta": False}

    def me_gusta(p):
        estado["me_gusta"] = p["p_si"]
        return {"id": p["p_id"], "es_mia": False, "me_gusta": p["p_si"]}
    ses = SesionFalsa({"likes_historia": lambda p: {"id": p["p_id"], "es_mia": False, "me_gusta": estado["me_gusta"]},
                       "me_gusta_historia": me_gusta})
    ctx = CtxFalso(ses)
    api = H.HistoriasApi(ses)
    d = HU.VisorHistorias(ctx, grupos(), api, puede_responder=lambda _g: True, con_sonido=False, con_paleta=False)
    d.reloj.stop()
    esperar(app, lambda: not d.bt_me_gusta.isHidden(), "sale el corazón")
    assert d.bt_me_gusta.toolTip() == "Me gusta"
    d.bt_me_gusta.click()
    assert d.bt_me_gusta.toolTip() == "Quitar me gusta"            # al momento
    esperar(app, lambda: ses.params("me_gusta_historia"), "lo manda")
    assert ses.params("me_gusta_historia") == [{"p_id": 1, "p_si": True}]
    # si el servidor falla, vuelve como estaba y sin avisos
    ses.datos["me_gusta_historia"] = nube.ErrorNube("Esa historia ya no está.")
    dejar_correr(app, 0.2)
    d.bt_me_gusta.click()
    esperar(app, lambda: len(ses.params("me_gusta_historia")) == 2, "lo intenta")
    esperar(app, lambda: d.bt_me_gusta.toolTip() == "Quitar me gusta", "vuelve como estaba")
    assert d.aviso_texto is None and not ctx.avisos
    d.reject()
    # quien no puede responder (no es su amigo) ve solo el corazón
    d2 = HU.VisorHistorias(ctx, grupos(), api, con_sonido=False, con_paleta=False)
    d2.reloj.stop()
    esperar(app, lambda: not d2.pie_like.isHidden(), "corazón suelto")
    assert d2.pie_responder.isHidden()
    d2.reject()


def test_me_gusta_en_las_mias(app):
    from descargador.ui.paginas import historias_ui as HU
    ses = SesionFalsa({"likes_historia": {"id": 5, "es_mia": True, "me_gusta": False, "total": 2,
                                          "personas": [{"usuario": "beto", "nombre": "Beto"},
                                                       {"usuario": "dani", "nombre": "Dani"}]}})
    ctx = CtxFalso(ses)
    api = H.HistoriasApi(ses)
    mias = [H.grupo_limpio(_g("yo", [_h(5, mia=True)], mio=True))]
    d = HU.VisorHistorias(ctx, mias, api, con_sonido=False, con_paleta=False)
    d.reloj.stop()
    esperar(app, lambda: not d.bt_likes.isHidden(), "sale el contador")
    assert d.bt_likes.text().strip() == "2" and d.bt_likes.toolTip() == "Le gustó a 2 personas"
    assert d.bt_me_gusta.isHidden() and d.pie_like.isHidden()       # a lo mío no se le da me gusta
    v = HU.DialogoMeGusta(ctx, lambda: api.likes(5))
    esperar(app, lambda: v.likes is not None, "carga quién")
    t = textos(v)
    assert "Le gustó a 2 personas" in t and "Beto" in t and "Dani" in t
    d.reject()


def test_respuesta_a_una_nota_en_el_chat_del_escritorio():
    import inspect
    from descargador import perfil_social as PS
    from descargador.ui.paginas import mensajes
    assert "PSN.es_respuesta_nota(p)" in inspect.getsource(mensajes)
    nota = PS.nota_limpia({"id": 7, "cancion": {"video_id": "abc12345678", "titulo": "T", "artista": "A"},
                           "texto": "Para bailar"})
    t = PS.tarjeta_respuesta_nota(nota)
    assert PS.es_respuesta_nota(t) and PS.texto_respuesta_nota(t) == "Para bailar"
    assert not H.es_respuesta(t) and "nota" not in PS.pista_sin_nota(t)


def test_modelo_me_gusta():
    assert H.me_gusta_limpio(None) is None
    otra = H.me_gusta_limpio({"id": 1, "me_gusta": True})
    assert otra["total"] is None and otra["me_gusta"] is True and otra["personas"] == []
    mia = H.me_gusta_limpio({"id": 1, "es_mia": True, "total": "3", "personas": [{"usuario": "x"}, {"nombre": "sin"}]})
    assert mia["total"] == 3 and len(mia["personas"]) == 1
    assert H.resumen_me_gusta({"total": 0}) == "A nadie le gustó todavía"
    assert H.resumen_me_gusta({"total": 1}) == "Le gustó a 1 persona"
    assert H.HistoriasApi(SesionFalsa({"likes_historia": nube.ErrorNube("x")})).likes(1) is None
