# -*- coding: utf-8 -*-
"""Encuestas musicales de los grupos en Windows (descargador/grupos.py y ui/paginas/encuesta_grupo.py).

Sin internet ni ventanas (Qt offscreen): la sesión de la nube es un doble que contesta como
supabase/grupos_encuestas.sql y apunta lo que se le pide."""

import os
import sys
import tempfile
import time

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QEvent, QObject, Signal  # noqa: E402
from PySide6.QtWidgets import QApplication, QLabel, QPushButton  # noqa: E402

from descargador import grupos as G  # noqa: E402
from descargador import nube  # noqa: E402

DESPACITO = {"video_id": "kJQP7kiw5Fk", "titulo": "Despacito", "artista": "Luis Fonsi", "miniatura": "", "duracion": 282}
GASOLINA = {"video_id": "CCF1_jI8Prk", "titulo": "Gasolina", "artista": "Daddy Yankee", "miniatura": "", "duracion": 192}
TEXTO_VIEJO = ("📊 Encuesta: ¿Cuál ponemos?\n1. ♪ Despacito — Luis Fonsi\n2. ♪ Gasolina — Daddy Yankee\n3. Salsa\n"
               "Actualiza Caudal para votar.")


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")


def _grupo(rol="miembro"):
    return {"id": "g1", "nombre": "Reggaetón Lima", "descripcion": "", "tipo": "abierto", "miembros": 3, "rol": rol,
            "codigo": None, "cerrado": False, "ultimo": "2026-12-05T15:00:00Z", "sin_leer": 0, "ultimo_mensaje": None}


def _mensaje(mid, autor="ana", mio=False, texto="hola"):
    return {"id": mid, "texto": texto, "pista": None, "audio": None, "audio_seg": None, "fijado": False,
            "oculto": False, "creado": f"2026-12-05T15:0{mid % 10}:00Z", "mio": mio,
            "autor": {"id": f"id-{autor}", "usuario": autor, "nombre": autor.upper(), "foto_url": None, "rol": "miembro"}}


def _opcion(n, pista=None, texto="", votos=0, mio=False, ganadora=False, votantes=(), sin_nombre=0):
    return {"n": n, "texto": texto, "pista": pista, "votos": votos, "mio": mio, "ganadora": ganadora,
            "votantes": list(votantes), "sin_nombre": sin_nombre}


def _encuesta(mid, abierta=True, varias=False, anonima=False, he_votado=False, puedo_cerrar=False, mia=False,
              votantes=0, opciones=None, cierra="2099-01-01T00:00:00Z"):
    return {"mensaje": mid, "grupo": "g1", "pregunta": "¿Cuál ponemos?", "varias": varias, "anonima": anonima,
            "cierra": cierra, "abierta": abierta, "cerrada_en": None if abierta else "2026-12-05T16:00:00Z",
            "votantes": votantes, "he_votado": he_votado, "mia": mia, "puedo_cerrar": puedo_cerrar,
            "opciones": opciones if opciones is not None else
            [_opcion(0, DESPACITO), _opcion(1, GASOLINA), _opcion(2, texto="Salsa")]}


class SesionFalsa:
    user_id = "yo"
    access = "token"

    def __init__(self):
        self.llamadas = []
        self.mensajes = []
        self.encuestas = {}
        self.fallar_encuestas = None

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        if nombre == "mis_grupos":
            return []
        if nombre == "grupo_mensajes":
            return list(reversed(self.mensajes))
        if nombre in ("grupo_mensajes_desde", "grupo_fijados"):
            return []
        if nombre == "grupo_encuestas_ver":
            if self.fallar_encuestas:
                raise self.fallar_encuestas
            return [self.encuestas[i] for i in p["p_mensajes"] if i in self.encuestas]
        if nombre == "grupo_encuesta_votar":
            e = dict(self.encuestas[p["p_encuesta"]])
            el = p["p_opciones"]
            e["opciones"] = [dict(o, mio=o["n"] in el, votos=1 if o["n"] in el else 0) for o in e["opciones"]]
            e["votantes"] = 1 if el else 0
            e["he_votado"] = bool(el)
            self.encuestas[p["p_encuesta"]] = e
            return e
        if nombre == "grupo_encuesta_cerrar":
            e = dict(self.encuestas[p["p_encuesta"]], abierta=False, puedo_cerrar=False)
            self.encuestas[p["p_encuesta"]] = e
            return e
        if nombre == "grupo_encuesta_crear":
            e = _encuesta(77, mia=True, puedo_cerrar=True)
            self.encuestas[77] = e
            return dict(_mensaje(77, "yo", True, "📊 Encuesta: " + p["p_pregunta"]), encuesta=e)
        return None

    def pedir(self, metodo, ruta, **kw):
        return self.rpc(ruta[4:], **(kw.get("json") or {}))


class ColeccionFalsa:
    def __init__(self):
        self.listas = {}

    def crear_lista(self, nombre, descripcion=""):
        if nombre in self.listas:
            raise ValueError("Ya tienes una lista con ese nombre.")
        self.listas[nombre] = []
        return nombre

    def agregar_a_lista(self, lid, pistas):
        self.listas[lid].extend(pistas)
        return len(pistas)


class ReproductorFalso:
    def __init__(self):
        self.tramos = []
        self.actual = None
        self.estado = "parado"
        self.pausas = 0

    def probar_tramo(self, pista, inicio, segundos=12.0, contexto=None, aviso_fin=""):
        self.tramos.append((pista["video_id"], inicio, segundos, aviso_fin))
        self.actual = pista
        self.estado = "sonando"

    def pausar(self):
        self.pausas += 1
        self.estado = "pausado"


class CtxFalso(QObject):
    cambio = Signal()

    def __init__(self, sesion):
        super().__init__()
        self.cuenta = {"usuario": "yo", "nombre": "Yo", "sesion": sesion}
        self.avisos = []
        self.reproducidas = []
        self.reproductor = ReproductorFalso()
        self.coleccion = ColeccionFalsa()

    def avisar(self, texto, deshacer=None):
        self.avisos.append(texto)

    def reproducir_pista(self, p, contexto=None):
        self.reproducidas.append(p)


def esperar(app, cond, que, maximo=8):
    fin = time.time() + maximo
    while not cond():
        app.processEvents()
        if time.time() > fin:
            pytest.fail(f"No pasó a tiempo: {que}")
        time.sleep(0.02)


def asentar(app):
    """Que se muestren los widgets nuevos y se borren de verdad los viejos (deleteLater)."""
    for _ in range(3):
        app.sendPostedEvents(None, QEvent.DeferredDelete)
        app.processEvents()


def textos(w):
    asentar(QApplication.instance())
    return " | ".join(l.text() for l in w.findChildren(QLabel) if l.isVisibleTo(w))


def botones(w, texto):
    asentar(QApplication.instance())
    return [b for b in w.findChildren(QPushButton) if b.text().strip() == texto or b.toolTip() == texto]


# ================================================================ lógica

def test_que_parece_encuesta_y_vista_previa():
    assert G.parece_encuesta(_mensaje(1, texto=TEXTO_VIEJO))
    assert not G.parece_encuesta(_mensaje(1, texto="Encuesta: no"))
    assert not G.parece_encuesta(dict(_mensaje(1, texto=TEXTO_VIEJO), pista=DESPACITO))
    # en la lista de grupos solo la primera línea de la encuesta
    g = dict(_grupo(), ultimo_mensaje={"nombre": "Ana", "texto": TEXTO_VIEJO})
    assert G.vista_previa(g) == "Ana: 📊 Encuesta: ¿Cuál ponemos?"


def test_lo_que_falta_antes_de_publicar():
    a, b = G.opcion_texto("Rock"), G.opcion_texto("Pop")
    assert "pregunta" in G.problema_encuesta("ab", [a, b])
    assert "al menos 2" in G.problema_encuesta("¿Cuál?", [a, G.opcion_texto("  ")])
    assert "iguales" in G.problema_encuesta("¿Cuál?", [a, G.opcion_texto("rock")])
    assert "iguales" in G.problema_encuesta("¿Cuál?", [G.opcion_cancion(DESPACITO), G.opcion_cancion(DESPACITO)])
    assert G.problema_encuesta("¿Cuál?", [a] * 7)
    assert G.problema_encuesta("¿Cuál?", [a, b]) is None


def test_partes_ganadora_y_canciones_por_votos():
    e = G.encuesta(_encuesta(5, abierta=False, votantes=3, opciones=[
        _opcion(0, DESPACITO, votos=1), _opcion(1, GASOLINA, votos=2, ganadora=True), _opcion(2, texto="Salsa")]))
    assert G.porcentaje(e, e["opciones"][1]) == 67
    assert G.parte(e, e["opciones"][2]) == 0
    assert G.cancion_ganadora(e)["video_id"] == "CCF1_jI8Prk"
    assert [p["video_id"] for p in G.canciones_por_votos(e)] == ["CCF1_jI8Prk", "kJQP7kiw5Fk"]
    assert e["opciones"][0]["pista"]["clave"] == "yt:kJQP7kiw5Fk"      # lista para sonar o guardar
    assert G.texto_cierre(e) == "Cerrada"
    # empate: la primera canción empatada (no un texto)
    em = G.encuesta(_encuesta(6, abierta=False, opciones=[_opcion(0, texto="Salsa", votos=2, ganadora=True),
                                                          _opcion(1, GASOLINA, votos=2, ganadora=True)]))
    assert G.cancion_ganadora(em)["titulo"] == "Gasolina"


def test_tocar_y_voto_al_instante():
    una = G.encuesta(_encuesta(1, he_votado=True, votantes=3, opciones=[
        _opcion(0, texto="a", votos=2, mio=True), _opcion(1, texto="b", votos=1)]))
    assert G.al_tocar(una, 1) == [1] and G.al_tocar(una, 0) == []
    c = G.con_voto(una, [1])
    assert [o["votos"] for o in c["opciones"]] == [1, 2] and c["votantes"] == 3 and G.mis_votos(c) == [1]
    q = G.con_voto(una, [])
    assert q["votantes"] == 2 and not q["he_votado"]
    varias = G.encuesta(_encuesta(1, varias=True, opciones=[_opcion(0, texto="a", mio=True, votos=1),
                                                             _opcion(1, texto="b"), _opcion(2, texto="c", mio=True, votos=1)]))
    assert G.al_tocar(varias, 1) == [0, 1, 2] and G.al_tocar(varias, 2) == [0]


def test_cierre_en_palabras_y_fragmento():
    assert G.tiempo_restante(20) == "menos de un minuto"
    assert G.tiempo_restante(25 * 60) == "25 min"
    assert G.tiempo_restante(3 * 3600 + 600) == "3 h"
    assert G.tiempo_restante(30 * 3600) == "2 días"
    assert G.texto_cierre(G.encuesta(_encuesta(1, cierra=None))) == "Sin cierre"
    assert G.texto_cierre(G.encuesta(_encuesta(1, cierra="2000-01-01T00:00:00Z"))) == "Cerrada"
    assert G.texto_cierre(G.encuesta(_encuesta(1))).startswith("Cierra en ")
    assert G.inicio_fragmento(DESPACITO) == 85
    assert G.inicio_fragmento({"duracion": 40}) == 0
    assert G.inicio_fragmento({"duracion": "3000"}) == 600


def test_servicio_crear_ver_votar_cerrar():
    s = SesionFalsa()
    api = G.Grupos(s)
    m, e = api.crear_encuesta("g1", "  ¿Cuál ponemos?  ",
                              [G.opcion_cancion(dict(DESPACITO, letra="mucho")), G.opcion_texto(" Salsa "),
                               G.opcion_texto("  ")], varias=True, anonima=True, horas=72)
    nombre, p = s.llamadas[-1]
    assert nombre == "grupo_encuesta_crear"
    assert p == {"p_grupo": "g1", "p_pregunta": "¿Cuál ponemos?", "p_varias": True, "p_anonima": True, "p_horas": 72,
                 "p_opciones": [{"pista": {"video_id": "kJQP7kiw5Fk", "titulo": "Despacito", "artista": "Luis Fonsi",
                                           "miniatura": "", "duracion": "282"}}, {"texto": "Salsa"}]}
    assert m["id"] == 77 and e["mensaje"] == 77
    n = len(s.llamadas)
    assert api.encuestas("g1", []) == {} and len(s.llamadas) == n       # sin ids no se llama
    assert list(api.encuestas("g1", [77, 78, 77])) == [77]
    assert s.llamadas[-1][1]["p_mensajes"] == [77, 78]
    v = api.votar(77, [1])
    assert s.llamadas[-1] == ("grupo_encuesta_votar", {"p_encuesta": 77, "p_opciones": [1]}) and G.mis_votos(v) == [1]
    assert api.cerrar_encuesta(77)["abierta"] is False


def test_errores_en_lenguaje_normal():
    class R:
        status_code = 400
        text = "x"

        def __init__(self, m):
            self.m = m

        def json(self):
            return {"message": self.m, "code": "P0001"}
    assert str(nube._traducir(R("esta encuesta ya cerró"))) == "Esta encuesta ya cerró. Mira cómo quedó."
    assert "10 encuestas hoy" in str(nube._traducir(R("ya hiciste 10 encuestas hoy; prueba mañana")))
    assert "pregunta" in str(nube._traducir(R("la pregunta es muy corta")))
    assert str(nube._traducir(R("en esta encuesta se elige una sola opción"))) == "En esta encuesta se elige una sola opción."
    # lo de antes sigue igual
    assert "nombre del grupo" in str(nube._traducir(R("el nombre del grupo necesita al menos 3 letras")))


# ================================================================ pantalla

def _pagina(app, s, rol="miembro"):
    from descargador.ui.paginas import grupos as P
    ctx = CtxFalso(s)
    pag = P.PaginaGrupos(ctx)
    pag.resize(1100, 800)
    pag.show()
    pag.abrir(_grupo(rol))
    return pag, ctx


def test_la_encuesta_se_ve_como_tarjeta_y_se_vota(app):
    from descargador.ui.paginas.encuesta_grupo import TarjetaEncuesta
    s = SesionFalsa()
    s.mensajes = [_mensaje(1, texto="Hola"), _mensaje(2, texto=TEXTO_VIEJO)]
    s.encuestas = {2: _encuesta(2)}
    pag, ctx = _pagina(app, s)
    esperar(app, lambda: "Encuesta · Una respuesta" in textos(pag.panel), "tarjeta")
    t = textos(pag.panel)
    assert "Encuesta · Una respuesta · Con nombres" in t and "Despacito" in t and "Salsa" in t
    assert "Actualiza Caudal" not in t                      # el texto viejo se esconde
    assert "%" not in t                                     # antes de votar no hay porcentajes
    assert len(botones(pag.panel, "Escuchar un fragmento")) == 2
    tarjeta = pag.panel.findChildren(TarjetaEncuesta)[0]
    tarjeta.filas[1].click()
    assert pag.encuestas[2]["opciones"][1]["votos"] == 1    # al instante, antes de que conteste la base
    assert "100 %" in textos(pag.panel)
    esperar(app, lambda: any(n == "grupo_encuesta_votar" for n, _p in s.llamadas), "voto")
    assert [p for n, p in s.llamadas if n == "grupo_encuesta_votar"][-1] == {"p_encuesta": 2, "p_opciones": [1]}
    esperar(app, lambda: "1 persona votó" in textos(pag.panel), "respuesta de la base")
    assert pag.encuestas[2]["he_votado"] is True             # la página guarda lo último
    # el fragmento suena desde el 30 % y 20 segundos, sin aviso
    botones(pag.panel, "Escuchar un fragmento")[0].click()
    assert ctx.reproductor.tramos == [("kJQP7kiw5Fk", 85, 20, "")]
    botones(pag.panel, "Callar el fragmento")[0].click()
    assert ctx.reproductor.pausas == 1
    pag.close()


def test_sin_encuestas_en_la_base_se_ve_el_texto(app):
    s = SesionFalsa()
    s.mensajes = [_mensaje(2, texto=TEXTO_VIEJO)]
    s.fallar_encuestas = RuntimeError("Could not find the function")
    pag, _ctx = _pagina(app, s)
    esperar(app, lambda: any(n == "grupo_encuestas_ver" for n, _p in s.llamadas), "pide la encuesta")
    for _ in range(10):
        app.processEvents()
        time.sleep(0.02)
    assert "Actualiza Caudal para votar." in textos(pag.panel).replace("<br>", "\n")
    pag.close()


def test_cerrada_ganadora_poner_y_hacer_lista(app):
    s = SesionFalsa()
    s.mensajes = [_mensaje(2, texto=TEXTO_VIEJO)]
    s.encuestas = {2: _encuesta(2, abierta=False, votantes=3, opciones=[
        _opcion(0, DESPACITO, votos=1), _opcion(1, GASOLINA, votos=2, ganadora=True), _opcion(2, texto="Salsa")])}
    pag, ctx = _pagina(app, s)
    esperar(app, lambda: "Ganadora" in textos(pag.panel), "ganadora")
    t = textos(pag.panel)
    assert "Cerrada" in t and "67 %" in t and "Ya hay ganadora." in t
    botones(pag.panel, "Poner la ganadora")[0].click()
    assert ctx.reproducidas[-1]["video_id"] == "CCF1_jI8Prk"
    botones(pag.panel, "Hacer lista con las opciones")[0].click()
    botones(pag.panel, "Hacer lista con las opciones")[0].click()
    assert list(ctx.coleccion.listas) == ["Encuesta: ¿Cuál ponemos?", "Encuesta: ¿Cuál ponemos? (2)"]
    assert [p["video_id"] for p in ctx.coleccion.listas["Encuesta: ¿Cuál ponemos?"]] == ["CCF1_jI8Prk", "kJQP7kiw5Fk"]
    # cerrada: tocar una opción no vota
    from descargador.ui.paginas.encuesta_grupo import TarjetaEncuesta
    pag.panel.findChildren(TarjetaEncuesta)[0].filas[0].click()
    app.processEvents()
    assert not any(n == "grupo_encuesta_votar" for n, _p in s.llamadas)
    pag.close()


def test_anonima_sin_ver_votos_y_cerrar(app, monkeypatch):
    from descargador.ui.paginas import encuesta_grupo as E
    s = SesionFalsa()
    s.mensajes = [_mensaje(2, texto=TEXTO_VIEJO)]
    s.encuestas = {2: _encuesta(2, anonima=True, he_votado=True, votantes=2, puedo_cerrar=True, opciones=[
        _opcion(0, texto="Rock", votos=2, mio=True, sin_nombre=2), _opcion(1, texto="Pop")])}
    pag, _ctx = _pagina(app, s, rol="moderador")
    esperar(app, lambda: "Anónima" in textos(pag.panel), "tarjeta")
    assert not botones(pag.panel, "Ver votos")
    monkeypatch.setattr(E.QMessageBox, "question", lambda *a, **k: E.QMessageBox.Yes)
    botones(pag.panel, "Cerrar")[0].click()
    esperar(app, lambda: "Cerrada" in textos(pag.panel), "cerrada")
    assert ("grupo_encuesta_cerrar", {"p_encuesta": 2}) in s.llamadas
    pag.close()


def test_texto_que_imita_la_marca_sigue_siendo_texto(app):
    from descargador.ui.paginas.encuesta_grupo import TarjetaEncuesta
    s = SesionFalsa()
    s.mensajes = [_mensaje(3, texto="📊 Encuesta: ¿broma?")]
    pag, _ctx = _pagina(app, s)
    esperar(app, lambda: any(n == "grupo_encuestas_ver" for n, _p in s.llamadas), "pregunta una vez")
    for _ in range(10):
        app.processEvents()
        time.sleep(0.02)
    assert not pag.panel.findChildren(TarjetaEncuesta)
    assert "¿broma?" in textos(pag.panel)
    assert 3 in pag._sin_encuesta                           # no se vuelve a preguntar
    pag.close()


def test_dialogo_crear_encuesta(app):
    from descargador.ui.paginas import grupos as P
    from descargador.ui.paginas.encuesta_grupo import DialogoCrearEncuesta, TarjetaEncuesta
    s = SesionFalsa()
    pag, ctx = _pagina(app, s)
    esperar(app, lambda: pag.bt_encuesta.isEnabled(), "abierto")
    assert pag.bt_encuesta.toolTip().startswith("Hacer una encuesta")
    d = DialogoCrearEncuesta(ctx, pag.api, "g1", pag, elegir=lambda: dict(DESPACITO))
    d.pregunta.setText("¿Qué ponemos?")
    d._anadir_cancion()
    d._publicar()
    assert "al menos 2" in d.error.text() and not any(n == "grupo_encuesta_crear" for n, _p in s.llamadas)
    d._anadir_cancion()
    assert "ya está en la encuesta" in d.error.text()
    d._anadir_texto().setText("Salsa")
    d.varias.setChecked(True)
    d.radios_cierre[1].setChecked(True)
    d._publicar()
    esperar(app, lambda: d.resultado is not None, "publicada")
    p = [p for n, p in s.llamadas if n == "grupo_encuesta_crear"][-1]
    assert p["p_pregunta"] == "¿Qué ponemos?" and p["p_horas"] == 1 and p["p_varias"] is True
    assert p["p_anonima"] is False and len(p["p_opciones"]) == 2
    # al volver a la página, la encuesta publicada aparece como tarjeta
    m, e = d.resultado
    pag.encuestas[m["id"]] = e
    pag._llegan("g1", [m])
    esperar(app, lambda: pag.panel.findChildren(TarjetaEncuesta), "tarjeta nueva")
    assert P.G.parece_encuesta(m)
    d.close()
    pag.close()


def test_seis_opciones_como_mucho(app):
    from descargador.ui.paginas.encuesta_grupo import DialogoCrearEncuesta
    d = DialogoCrearEncuesta(CtxFalso(SesionFalsa()), G.Grupos(SesionFalsa()), "g1")
    for i in range(6):
        d._anadir_texto(f"op {i}")
    assert d._anadir_texto("otra") is None
    assert not d.bt_texto.isEnabled() and not d.bt_cancion.isEnabled()
    assert d.et_cuantas.text() == "6 de 6"
    d.close()
