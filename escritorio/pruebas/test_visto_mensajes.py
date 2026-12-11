# -*- coding: utf-8 -*-
"""«Visto» en los mensajes (descargador/chat.py y grupos.py; reglas en supabase/visto_mensajes.sql).

Sin internet: la sesión es un doble que contesta como la base y apunta lo que se le pide."""

import os
import sys
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import chat as CH  # noqa: E402
from descargador import grupos as G  # noqa: E402
from descargador.nube import ErrorNube, SinConexion  # noqa: E402

LIMA = timezone(timedelta(hours=-5))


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

    def rpc(self, nombre, **p):
        return self.pedir("POST", "rpc/" + nombre, json=p)

    def nombres(self):
        return [n for n, _ in self.llamadas]


def _f(h, m, dia=11):
    return datetime(2026, 12, dia, h, m, tzinfo=LIMA)


def setup_function(_f_):
    CH.Chat._con_visto = True


# ---------------------------------------------------------------- textos
def test_texto_visto_segun_el_dia():
    ahora = _f(20, 0)
    assert CH.texto_visto(_f(14, 32), ahora) == "Visto 14:32"
    assert CH.texto_visto(_f(9, 5, dia=10), ahora) == "Visto ayer a las 09:05"
    assert CH.texto_visto(_f(9, 5, dia=7), ahora) == "Visto el lunes a las 09:05"
    assert CH.texto_visto(_f(9, 5, dia=1), ahora) == "Visto el 1/12 a las 09:05"


def test_linea_bajo_mi_ultimo_mensaje():
    ahora = _f(20, 0)
    v = CH.visto_de({"activo": True, "mias": True, "visto": "2026-12-11T19:32:00Z"})   # 14:32 en Lima
    mio = {"autor": "yo", "fecha": _f(14, 0)}
    assert CH.linea_visto(v, mio, "yo", ahora).startswith("✓✓ Visto ")
    nuevo = {"autor": "yo", "fecha": _f(15, 0)}
    assert CH.linea_visto(v, nuevo, "yo", ahora) == "✓ Enviado"
    # el último es del otro, o la base es vieja: no se pinta nada
    assert CH.linea_visto(v, {"autor": "ana", "fecha": _f(15, 0)}, "yo", ahora) == ""
    assert CH.linea_visto(None, mio, "yo", ahora) == ""
    assert CH.linea_visto(v, None, "yo", ahora) == ""


def test_con_las_confirmaciones_apagadas_solo_enviado():
    v = CH.visto_de({"activo": False, "mias": False, "visto": None})
    assert CH.linea_visto(v, {"autor": "yo", "fecha": _f(14, 0)}, "yo") == "✓ Enviado"
    assert not CH.lo_vio(v, {"autor": "yo", "fecha": _f(14, 0)})


def test_marca_en_la_lista():
    assert CH.marca_lista({"confirmaciones": True, "ultimo_autor": "yo", "ultimo_visto": True}, "yo") == "✓✓ "
    assert CH.marca_lista({"confirmaciones": True, "ultimo_autor": "yo", "ultimo_visto": False}, "yo") == "✓ "
    assert CH.marca_lista({"confirmaciones": True, "ultimo_autor": "ana", "ultimo_visto": False}, "yo") == ""
    # base vieja o privacidad: sin check
    assert CH.marca_lista({"ultimo_autor": "yo"}, "yo") == ""


# ---------------------------------------------------------------- llamadas a la base
def test_mis_chats_usa_la_v2_y_cae_a_la_de_siempre():
    fila = {"id": "c1", "otro": "ana", "usuario": "ana", "nombre": "Ana", "ultimo": "2026-12-11T19:00:00Z",
            "ultimo_autor": "yo", "ultimo_visto": True, "confirmaciones": True}
    s = SesionFalsa({"mis_chats_v2": [fila]})
    l = CH.Chat(s).mis_chats()
    assert l[0]["ultimo_visto"] is True and s.nombres() == ["mis_chats_v2"]

    vieja = SesionFalsa({"mis_chats_v2": ErrorNube("no existe"), "mis_chats": [dict(fila, ultimo_visto=None)]})
    l = CH.Chat(vieja).mis_chats()
    assert vieja.nombres() == ["mis_chats_v2", "mis_chats"] and l[0]["visible"] == "Ana"
    # ya no se insiste con la v2 ni con el visto
    CH.Chat(vieja).mis_chats()
    assert vieja.nombres()[-1] == "mis_chats" and "mis_chats_v2" not in vieja.nombres()[2:]
    assert CH.Chat(vieja).visto("c1") is None


def test_sin_conexion_no_desactiva_la_v2():
    s = SesionFalsa({"mis_chats_v2": SinConexion("sin red")})
    try:
        CH.Chat(s).mis_chats()
    except SinConexion:
        pass
    assert CH.Chat._con_visto is True


def test_visto_y_ajuste():
    s = SesionFalsa({"chat_visto": {"activo": True, "mias": True, "visto": "2026-12-11T19:32:00Z", "ultimo_mio": 7,
                                    "ultimo_mio_visto": True},
                     "mi_ajuste_confirmaciones": False, "ajustar_confirmaciones": lambda j: j["p_activar"]})
    c = CH.Chat(s)
    v = c.visto("c1")
    assert v["visto"].tzinfo is not None and v["ultimo_mio_visto"] is True
    assert ("chat_visto", {"p_chat": "c1"}) in s.llamadas
    assert c.ajuste_confirmaciones() is False
    assert c.ajustar_confirmaciones(True) is True
    assert ("ajustar_confirmaciones", {"p_activar": True}) in s.llamadas


def test_visto_con_error_no_rompe():
    s = SesionFalsa({"chat_visto": ErrorNube("no es tu chat")})
    assert CH.Chat(s).visto("c1") is None


# ---------------------------------------------------------------- grupos
def test_texto_vistos_de_grupo():
    assert G.texto_vistos(0, 3) == "✓"
    assert G.texto_vistos(2, 3) == "✓✓ Visto por 2"
    assert G.texto_vistos(3, 3) == "✓✓ Visto por todos"
    assert G.texto_vistos(1, 1) == "✓✓ Visto por 1"


def test_vistos_de_grupo():
    s = SesionFalsa({"grupo_vistos": lambda j: [{"id": i, "vistos": 1, "total": 2} for i in j["p_ids"]]})
    api = G.Grupos(s)
    r = api.vistos("g1", [5, 3, -1, 3])
    assert r == {3: (1, 2), 5: (1, 2)}
    assert s.llamadas[-1] == ("grupo_vistos", {"p_grupo": "g1", "p_ids": [3, 5]})
    assert api.vistos("g1", []) == {}
    # como mucho los 100 más nuevos
    api.vistos("g1", range(1, 300))
    assert s.llamadas[-1][1]["p_ids"] == list(range(200, 300))


def test_vistos_con_base_vieja_se_apaga():
    s = SesionFalsa({"grupo_vistos": ErrorNube("no existe")})
    api = G.Grupos(s)
    assert api.vistos("g1", [1]) == {}
    assert api.vistos("g1", [1]) == {}
    assert s.nombres() == ["grupo_vistos"]


def test_vistos_sin_red_sigue_probando():
    s = SesionFalsa({"grupo_vistos": SinConexion("sin red")})
    api = G.Grupos(s)
    api.vistos("g1", [1])
    api.vistos("g1", [1])
    assert s.nombres() == ["grupo_vistos", "grupo_vistos"]


def test_info_mensaje():
    s = SesionFalsa({"grupo_visto_mensaje": {"total": 2, "vistos": [{"usuario": "ana"}], "faltan": [{"usuario": "beto"}]}})
    r = G.Grupos(s).info_mensaje(9)
    assert r["total"] == 2 and s.llamadas[-1] == ("grupo_visto_mensaje", {"p_mensaje": 9})
