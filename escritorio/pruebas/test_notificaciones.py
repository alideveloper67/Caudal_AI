# -*- coding: utf-8 -*-
"""Avisos sociales del escritorio (descargador/notificaciones.py y ui/notificaciones_ui.py): una sola vez
por evento, agrupados, interruptores, primera vez sin avisos viejos, cambio de cuenta y la bandeja."""

import os

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

import pytest  # noqa: E402

from descargador import notificaciones as N  # noqa: E402

RESPUESTA = {
    "solicitudes": [{"id": 7, "usuario": "fan", "nombre": "Fan"}],
    "mensajes": [{"chat": "c1", "ultimo": 10, "cuantos": 2, "usuario": "beto", "nombre": "Beto", "texto": "hola"}],
    "likes": [{"usuario": "ana", "nombre": "Ana"}, {"usuario": "dani", "nombre": "Dani"},
              {"usuario": "eva", "nombre": "Eva"}],
    "likes_total": 3,
    "reacciones": [{"nota": 1, "usuario": "beto", "nombre": "Beto", "emoji": "🔥"}],
    "mural": [{"id": 5, "usuario": "beto", "nombre": "Beto", "titulo": "Canción linda", "mensaje": "para ti",
               "de_cumple": False}],
    "grupos": [{"grupo": "g1", "nombre": "Rockeros", "ultimo": 30, "cuantos": 3, "menciones": 1,
                "autor": "Dani", "texto": "mira @yo"}],
    "resumen": {"clave": "2026-49", "visitas": 3, "escuchas": 1, "reacciones": 0},
    "cursores": {"likes": "2026-12-05T10:00:00Z", "mural": 5},
}


@pytest.fixture(autouse=True)
def _datos(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))


def test_arma_todo_agrupado_y_una_vez():
    estado = {}
    avisos = N.armar(RESPUESTA, estado)
    tipos = [a["tipo"] for a in avisos]
    assert tipos == ["amigos", "mensajes", "likes", "reacciones", "mural", "grupos", "resumen"]
    por = {a["tipo"]: a for a in avisos}
    assert por["likes"]["titulo"] == "3 personas le dieron me gusta a tu perfil"
    assert por["likes"]["texto"] == "Ana, Dani y 1 más"
    assert por["mensajes"]["texto"] == "hola (+1 más)"
    assert por["reacciones"]["titulo"] == "A Beto le gustó tu nota"
    assert por["mural"]["titulo"] == "Beto te dejó una canción en tu mural"
    assert por["mural"]["texto"] == "♪ Canción linda — para ti"
    assert por["grupos"]["titulo"] == "Te mencionaron en Rockeros"
    assert por["resumen"]["texto"] == "Esta semana 3 personas vieron tu perfil, 1 escuchó tu música"
    # el aviso abre justo ese chat, no solo la lista de mensajes
    assert por["mensajes"]["destino"] == {"pagina": "mensajes", "chat": "c1", "usuario": "beto", "nombre": "Beto"}
    assert estado["cursores"]["mural"] == 5
    # lo mismo otra vez: nada nuevo (salvo el mural y el resumen, que dependen del cursor del servidor)
    otra = {k: v for k, v in RESPUESTA.items() if k not in ("mural", "resumen")}
    assert N.armar(otra, estado) == []


def test_un_me_gusta_y_dos():
    assert N.texto_likes(["Ana"], 1) == ("A Ana le gustó tu perfil", "Toca para ver tu perfil")
    assert N.texto_likes(["Ana", "Beto"], 2)[0] == "A Ana y Beto les gustó tu perfil"
    assert N.texto_mural([{"nombre": "Ana", "de_cumple": True}])[0] == "Ana te dedicó una canción por tu cumple 🎂"
    assert N.texto_resumen(0, 0, 0) is None


def test_quien_quita_y_vuelve_a_dar_me_gusta_no_repite():
    estado = {}
    N.armar({"likes": [{"usuario": "ana", "nombre": "Ana"}], "likes_total": 1}, estado)
    assert N.armar({"likes": [{"usuario": "ana", "nombre": "Ana"}], "likes_total": 1}, estado) == []


def test_mensaje_nuevo_en_el_mismo_chat_si_avisa():
    estado = {}
    N.armar({"mensajes": RESPUESTA["mensajes"]}, estado)
    nuevo = [{**RESPUESTA["mensajes"][0], "ultimo": 11, "cuantos": 1, "texto": "¿estás?"}]
    avisos = N.armar({"mensajes": nuevo}, estado)
    assert [a["texto"] for a in avisos] == ["¿estás?"]


def test_grupo_sin_mencion_y_mencion_despues():
    estado = {}
    g = {"grupo": "g1", "nombre": "Rock", "ultimo": 1, "cuantos": 1, "menciones": 0, "autor": "Ana", "texto": "hola"}
    assert N.armar({"grupos": [g]}, estado)[0]["titulo"] == "Rock"
    g2 = {**g, "ultimo": 2, "cuantos": 2, "menciones": 1, "texto": "@yo mira"}
    a = N.armar({"grupos": [g2]}, estado)[0]
    assert a["titulo"] == "Te mencionaron en Rock" and a["texto"] == "Ana: @yo mira (+1 más)"


def test_interruptores():
    estado = {"tipos": {"likes": False, "grupos": False}}
    tipos = {a["tipo"] for a in N.armar(RESPUESTA, estado)}
    assert "likes" not in tipos and "grupos" not in tipos and "mensajes" in tipos
    assert N.armar(RESPUESTA, {"activos": False}) == []


class _Sesion:
    def __init__(self, user_id="u1", respuesta=None):
        self.user_id, self.respuesta, self.llamadas = user_id, respuesta, []

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        if nombre in ("novedades_dispositivo_v2", "novedades_dispositivo_v3", "novedades_dispositivo_v6"):
            return self.respuesta
        return None


def test_revisar_primera_vez_sin_avisos_viejos_y_luego_si():
    s = _Sesion(respuesta=RESPUESTA)
    assert N.revisar(s) == []                      # la primera vez solo toma nota
    assert s.llamadas[0][0] == "registrar_dispositivo_aviso"
    token = s.llamadas[0][1]["p_token"]
    nuevo = {"mensajes": [{**RESPUESTA["mensajes"][0], "ultimo": 99, "texto": "nuevo"}],
             "cursores": RESPUESTA["cursores"]}
    s.respuesta = nuevo
    avisos = N.revisar(s)
    assert [a["texto"] for a in avisos] == ["nuevo (+1 más)"]
    llamadas = [n for n, _p in s.llamadas]
    assert llamadas.count("registrar_dispositivo_aviso") == 1   # se registra una vez por cuenta
    assert s.llamadas[-1][1]["p_token"] == token
    assert s.llamadas[-1][1]["p_desde"] == RESPUESTA["cursores"]


def test_cambio_de_cuenta_olvida_lo_avisado():
    N.revisar(_Sesion("u1", RESPUESTA))
    estado = N.leer_estado()
    assert estado["cuenta"] == "u1" and estado.get("chats")
    s2 = _Sesion("u2", RESPUESTA)
    assert N.revisar(s2) == []                     # cuenta nueva: otra vez «primera vez»
    assert [n for n, _p in s2.llamadas][0] == "registrar_dispositivo_aviso"
    assert N.leer_estado()["token"] == estado["token"]


def test_token_desconocido_vuelve_a_registrar():
    s = _Sesion(respuesta=None)
    N.revisar(s)
    N.revisar(s)
    assert [n for n, _p in s.llamadas].count("registrar_dispositivo_aviso") == 2


def test_apagado_no_pregunta():
    N.poner_activos(False)
    s = _Sesion(respuesta=RESPUESTA)
    assert N.revisar(s) == [] and s.llamadas == []
    assert N.activos() is False


def test_bandeja_muestra_y_el_clic_abre_la_pagina():
    from PySide6.QtWidgets import QApplication, QMenu, QWidget
    from descargador.ui import notificaciones_ui as U

    QApplication.instance() or QApplication([])

    class _Bandeja:
        def __init__(self):
            self.mensajes = []
            self.messageClicked = _Senal()

        def showMessage(self, *a):
            self.mensajes.append(a)

    class _Senal:
        def __init__(self):
            self.f = None

        def connect(self, f):
            self.f = f

    class _Ventana(QWidget):
        def __init__(self):
            super().__init__()
            self.bandeja = _Bandeja()
            self._menu_bandeja = QMenu()
            self._menu_bandeja.addAction("Mostrar Caudal")
            self._menu_bandeja.addAction("Salir")
            self.ido = []

        def traer_al_frente(self):
            self.ido.append("frente")

        def navegar(self, d):
            self.ido.append(d)

    class _Ctx:
        cuenta = None

    v = _Ventana()
    g = U.GestorNotificaciones(_Ctx(), v)
    nombres = [a.text() for a in v._menu_bandeja.actions()]
    assert nombres.index("Avisos de mensajes y amigos") == nombres.index("Salir") - 1
    g.mostrar(N.armar(RESPUESTA, {}))
    titulo, texto = v.bandeja.mensajes[-1][:2]
    assert titulo == "Tu semana en Caudal" and "(+6 avisos más)" in texto
    v.bandeja.messageClicked.f()
    assert v.ido == ["frente", {"pagina": "perfil"}]
    g.revisar()  # sin sesión no hace nada ni falla


def test_me_gusta_a_historias_y_v2_de_reserva():
    from descargador import nube
    estado = {"cursores": {"likes": "x"}}
    r = {"likes_historias": [{"historia": 4, "usuario": "beto", "nombre": "Beto"},
                             {"historia": 4, "usuario": "dani", "nombre": "Dani"}], "cursores": {"likes_historias": "y"}}
    avisos = N.armar(r, estado)
    assert [(a["tipo"], a["titulo"]) for a in avisos] == [("reacciones", "A 2 personas les gustó tu historia")]
    assert N.armar(r, estado) == []                    # una vez por persona e historia
    assert N.texto_likes_historia(["Ana"]) == ("A Ana le gustó tu historia", "Toca para ver tu perfil")

    class SinV3(_Sesion):
        def rpc(self, nombre, **p):
            if nombre in ("novedades_dispositivo_v6", "novedades_dispositivo_v3"):
                self.llamadas.append((nombre, p))
                raise nube.ErrorNube("Esta función todavía no está activa en el servidor de Caudal.")
            return super().rpc(nombre, **p)
    s = SinV3(respuesta=RESPUESTA)
    assert N.revisar(s) == []
    llamadas = [n for n, _p in s.llamadas]
    assert "novedades_dispositivo_v3" in llamadas and "novedades_dispositivo_v2" in llamadas
    assert llamadas.index("novedades_dispositivo_v6") < llamadas.index("novedades_dispositivo_v3")


def test_musica_nueva_agrupada_una_vez_y_resumen():
    estado = {"cursores": {"musica": 1}}
    r = {"musica": [{"usuario": "beto", "nombre": "Beto", "nuevas": 2, "total": 3,
                     "canciones": [{"id": "c3", "titulo": "Tercera"}, {"id": "c2", "titulo": "Segunda"}]},
                    {"usuario": "ana", "nombre": "Ana", "nuevas": 1, "total": 1,
                     "canciones": [{"id": "a1", "titulo": "Luna"}]}],
         "musica_resumen": {"canciones": 5, "personas": 3}, "cursores": {"musica": 9}}
    avisos = N.armar(r, estado)
    assert [(a["tipo"], a["titulo"], a["texto"]) for a in avisos] == [
        ("musica", "Beto subió 3 canciones nuevas", "“Tercera”, “Segunda” y 1 más · Escúchalas en Caudal"),
        ("musica", "Ana subió “Luna”", "Escúchala en Caudal"),
        ("musica", "Música nueva en la comunidad", "5 canciones de 3 personas · Escúchalas en Caudal"),
    ]
    # una canción abre esa canción; varias, lo nuevo de esa persona; el resumen, la comunidad
    assert [a["destino"] for a in avisos] == [
        {"pagina": "comunidad", "usuario": "beto"},
        {"pagina": "comunidad", "usuario": "ana", "id": "a1"},
        {"pagina": "comunidad"},
    ]
    sin_resumen = {k: v for k, v in r.items() if k != "musica_resumen"}
    assert N.armar(sin_resumen, estado) == []           # una vez por canción
    # con más de 3 personas, un solo aviso agrupado
    muchos = {"musica": [{"usuario": u, "nombre": u.title(), "nuevas": 1, "canciones": [{"id": u + "x", "titulo": "T"}]}
                         for u in ("eli", "fer", "gus", "hugo")]}
    a = N.armar(muchos, estado)
    assert [(x["titulo"], x["texto"]) for x in a] == [("Música nueva de Eli, Fer y 2 más", "4 canciones nuevas · Escúchalas en Caudal")]
    # el interruptor la apaga
    estado["tipos"] = {"musica": False}
    assert N.armar({"musica_resumen": {"canciones": 4, "personas": 2}}, estado) == []
    assert N.texto_musica_resumen(1, 1) == ("Música nueva en la comunidad", "1 canción de 1 persona · Escúchalas en Caudal")
