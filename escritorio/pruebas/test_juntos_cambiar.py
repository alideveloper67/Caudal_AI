# -*- coding: utf-8 -*-
"""«Escuchar juntos»: cualquiera de la sala cambia la canción (evento `pedir`,
ver supabase/JUNTOS.md). Sin red y sin esperas: dos salas se hablan por un bus
en memoria (cada mensaje pasa por JSON, como por el cable) y el reloj es de
mentira, así que los 2 s entre cambios y los 4 s de espera pasan al instante.
"""

import json
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import juntos as J  # noqa: E402
from pruebas.test_juntos import ReproductorFalso  # noqa: E402

A = {"video_id": "dQw4w9WgXcQ", "titulo": "Prueba", "artista": "Caudal", "duracion": 213}
B = {"video_id": "kJQP7kiw5Fk", "titulo": "Otra", "artista": "Luis", "duracion": 280}
C = {"video_id": "JGwWNGJdvx8", "titulo": "Tercera", "artista": "Ed", "duracion": 240}


class Reloj:
    def __init__(self):
        self.t = 1_700_000_000_000

    def __call__(self):
        return self.t


@pytest.fixture
def reloj(monkeypatch):
    r = Reloj()
    monkeypatch.setattr(J, "ahora_ms", r)
    return r


class Bus:
    """Imita Supabase Realtime: presencia compartida y broadcast a los demás."""

    def __init__(self):
        self.canales = []
        self.cola = []
        self.transformar = None      # para imitar a un anfitrión de una versión vieja

    def unir(self, c):
        self.canales.append(c)
        for x in self.canales:
            for y in self.canales:
                x.presentes[y.clave] = dict(y.meta)
        for x in self.canales:
            x.al_presencia()

    def salir(self, c):
        if c in self.canales:
            self.canales.remove(c)
        for x in self.canales:
            x.presentes.pop(c.clave, None)
            x.al_presencia()

    def difundir(self, de, ev, d):
        d = json.loads(json.dumps(d))
        if self.transformar:
            d = self.transformar(de, ev, d)
            if d is None:
                return
        for x in self.canales:
            if x is not de:
                self.cola.append((x, ev, json.loads(json.dumps(d))))

    def entregar(self):
        while self.cola:
            x, ev, d = self.cola.pop(0)
            if x.unido:
                x.al_mensaje(ev, d)


class CanalBus:
    def __init__(self, bus, sala):
        self.bus = bus
        self.clave = sala.mi_id
        self.al_mensaje = sala._al_mensaje
        self.al_presencia = sala._al_presencia
        self.presentes = {}
        self.meta = {}
        self.unido = False
        self.enviado = []

    def presentarme(self, d):
        self.meta = d

    def abrir(self):
        self.unido = True
        self.bus.unir(self)

    def difundir(self, ev, d):
        if self.unido:
            self.enviado.append((ev, d))
            self.bus.difundir(self, ev, d)

    def cerrar(self):
        self.unido = False
        self.bus.salir(self)


class Escena:
    """Ana (anfitriona) y Beto (invitado) en la misma sala."""

    def __init__(self, reloj, transformar=None):
        self.reloj = reloj
        self.bus = Bus()
        self.bus.transformar = transformar
        self.a = ReproductorFalso(demora_carga=0)
        self.b = ReproductorFalso(demora_carga=0)
        self.a.poner(A, 30000)
        self.anf = self._sala(self.a, "Ana", True)
        reloj.t += 50
        self.inv = self._sala(self.b, "Beto", False)
        self.paso(1500)
        assert self.b.pista and self.b.pista["video_id"] == A["video_id"]
        assert self.inv.anfitrion_id == self.anf.mi_id

    def _sala(self, control, nombre, anfitrion):
        s = J.SalaJuntos("ABC234", control, nombre, anfitrion=anfitrion)
        s.canal = CanalBus(self.bus, s)
        s.abrir()
        s._al_abierto(None)
        self.bus.entregar()
        return s

    def paso(self, ms=500):
        """Deja correr el tiempo de 0,5 en 0,5 s (como el bucle de la app)."""
        for _ in range(max(1, ms // 500)):
            self.reloj.t += 500
            for s in (self.anf, self.inv):
                s.tic()
            self.bus.entregar()


# ---------------------------------------------------------------- piezas

def test_pedido_valido():
    p = J.pedido_valido({"de": "BETO", "a": "ANA", "accion": "pista", "n": "BETO-1",
                         "nombre": "  Beto  ", "desde": "v:x",
                         "pista": {"video_id": "abc", "titulo": "T", "archivo": "/x.m4a", "raro": [1]}})
    assert p["pista"] == {"video_id": "abc", "titulo": "T"} and p["nombre"] == "Beto" and p["a"] == "ANA"
    assert J.pedido_valido({"de": "B", "n": "1", "accion": "bailar"}) is None
    assert J.pedido_valido({"de": "B", "accion": "pausa"}) is None
    assert J.pedido_valido({"n": "1", "accion": "pausa"}) is None
    assert J.pedido_valido({"de": "B", "n": "1", "accion": "pista", "pista": {"titulo": "demo"}}) is None
    assert J.pedido_valido({"de": "B", "n": "1", "accion": "ir", "pos": -5}) is None
    assert J.pedido_valido({"de": "B", "n": "1", "accion": "ir", "pos": True}) is None
    assert J.pedido_valido({"de": "B", "n": "1", "accion": "ir", "pos": 61234.7})["pos"] == 61235
    assert J.pedido_valido({"de": "B", "n": "1", "accion": "siguiente", "nombre": ""})["nombre"] == "Alguien"
    assert J.pedido_valido("basura") is None


def test_filtro_de_pedidos():
    f = J.FiltroPedidos()
    assert f.admitir("B-1", "B", 1000)
    assert not f.admitir("B-1", "B", 9000)          # mismo n
    assert not f.admitir("B-2", "B", 2000)          # muy seguido
    assert f.admitir("C-1", "C", 2000)              # otra persona
    assert f.admitir("B-3", "B", 3000)


def test_textos_de_los_avisos():
    assert J.texto_cambio({"nombre": "Ana", "accion": "pista", "titulo": "Flores"}) == "Ana puso «Flores»."
    assert J.texto_cambio({"nombre": "Ana", "accion": "siguiente"}) == "Ana pasó a la siguiente canción."
    assert J.texto_cambio({"nombre": "Ana", "accion": "ir", "pos": 83000}) == "Ana movió la canción a 1:23."
    assert J.texto_cambio({"accion": "pausa"}) == "Alguien pausó la música."


# ---------------------------------------------------------------- sala en memoria

def test_invitado_elige_otra_cancion(reloj):
    e = Escena(reloj)
    assert e.inv.puedo_cambiar and e.anf.texto_puesta_por == "La pusiste tú"
    assert e.inv.texto_puesta_por == "Puesta por Ana"
    assert e.inv.cambiar("pista", pista=B) is None
    assert e.inv.esperando_cambio
    e.bus.entregar()
    assert e.a.pista["video_id"] == B["video_id"] and e.a.tocadas == 1
    e.paso()
    assert e.b.pista["video_id"] == B["video_id"]
    assert not e.inv.esperando_cambio
    assert e.anf.texto_puesta_por == "Puesta por Beto" and e.inv.texto_puesta_por == "La pusiste tú"
    assert e.anf.aviso == "Beto puso «Otra»."
    ultimo = [d for ev, d in e.anf.canal.enviado if ev == "estado"][-1]
    assert ultimo["todos"] is True and ultimo["por"]["nombre"] == "Beto"
    assert ultimo["ult"]["accion"] == "pista"


def test_siguiente_pausa_seguir_ir_y_anterior(reloj):
    e = Escena(reloj)
    e.a.cola.append(dict(C))
    assert e.inv.cambiar("siguiente") is None
    e.paso(1000)
    assert e.b.pista["video_id"] == C["video_id"] and e.a.siguientes == 1
    e.paso(2000)
    assert e.inv.cambiar("pausa") is None
    e.paso(1000)
    assert not e.a.sonando and not e.b.sonando
    e.paso(2000)
    assert e.inv.cambiar("seguir") is None
    e.paso(1000)
    assert e.a.sonando and e.b.sonando
    e.paso(2000)
    assert e.inv.cambiar("ir", pos_ms=100000) is None
    e.paso(1000)
    assert e.a.posicion_ms >= 100000 and abs(e.b.posicion_ms - e.a.posicion_ms) < 1500
    e.paso(2000)
    assert e.inv.cambiar("anterior") is None
    e.paso(1000)
    assert e.b.pista["video_id"] == A["video_id"] and e.a.anteriores == 1
    assert not e.inv.esperando_cambio


def test_un_cambio_cada_2_s_por_persona(reloj):
    e = Escena(reloj)
    e.a.cola += [dict(B), dict(C)]
    assert e.inv.cambiar("siguiente") is None
    assert "Espera un momento" in e.inv.cambiar("siguiente")
    e.paso(1000)
    assert e.a.siguientes == 1 and e.b.pista["video_id"] == B["video_id"]


def test_anfitrion_ignora_repetidos_seguidos_y_tardios(reloj):
    e = Escena(reloj)
    e.a.cola += [dict(B), dict(C)]
    pedido = {"de": e.inv.mi_id, "a": e.anf.mi_id, "accion": "siguiente", "nombre": "Beto",
              "n": "X-1", "desde": J.clave_pista(A)}
    e.inv.canal.difundir("pedir", pedido)
    e.inv.canal.difundir("pedir", pedido)                                        # repetido
    e.inv.canal.difundir("pedir", dict(pedido, n="X-2", desde=J.clave_pista(B)))  # muy seguido
    e.bus.entregar()
    assert e.a.siguientes == 1 and e.a.pista["video_id"] == B["video_id"]
    e.paso(2500)
    e.inv.canal.difundir("pedir", dict(pedido, n="X-3"))     # sobre una canción que ya no suena
    e.bus.entregar()
    assert e.a.siguientes == 1
    # dirigido a otro anfitrión: tampoco
    e.inv.canal.difundir("pedir", dict(pedido, n="X-4", a="OTRO", desde=J.clave_pista(B)))
    e.bus.entregar()
    assert e.a.siguientes == 1


def test_solo_yo(reloj):
    e = Escena(reloj)
    e.anf.fijar_todos_pueden(False)
    e.bus.entregar()
    assert not e.inv.puedo_cambiar
    assert e.inv.cambiar("siguiente") == "En esta sala solo Ana cambia la canción."
    e.inv.canal.difundir("pedir", {"de": e.inv.mi_id, "accion": "pausa", "nombre": "Beto", "n": "F-1"})
    e.bus.entregar()
    assert e.a.sonando
    # el anfitrión sí puede, y al pasar el mando el ajuste sigue
    assert e.anf.cambiar("pausa") is None and not e.a.sonando
    e.anf.ceder_anfitrion(e.inv.mi_id)
    e.bus.entregar()
    assert e.inv.soy_anfitrion and e.inv.todos_pueden is False


def test_anfitrion_de_version_vieja(reloj):
    def vieja(_de, ev, d):
        if ev == "pedir":
            return None
        if ev == "estado":
            for k in ("todos", "por", "ult"):
                d.pop(k, None)
        return d
    e = Escena(reloj, transformar=vieja)
    assert e.inv.puedo_cambiar      # no se sabe hasta probar
    assert e.inv.cambiar("siguiente") is None
    e.paso(3000)
    assert e.inv.esperando_cambio and not e.inv.aviso
    e.paso(1500)
    assert not e.inv.esperando_cambio
    assert "versión de Caudal" in e.inv.aviso
    assert e.b.pista["video_id"] == A["video_id"]


def test_invitado_toca_su_reproductor(reloj):
    e = Escena(reloj)
    e.paso(2000)                      # pasa el margen de lo que hizo la sala sola
    e.b.pausar()                      # el usuario pausa en su reproductor
    e.inv.al_cambiar_reproductor()    # (en la app llega por la señal del Reproductor)
    e.bus.entregar()
    assert not e.a.sonando
    e.paso(1500)
    assert not e.b.sonando            # no se deshizo
    e.paso(1000)
    e.b.poner(B, 0)                   # elige otra canción en su app (sin señal: lo nota el tic)
    e.paso()
    assert e.a.pista["video_id"] == B["video_id"]
    e.paso(1000)
    assert e.b.pista["video_id"] == B["video_id"] and e.inv.texto_puesta_por == "La pusiste tú"
    e.paso(2500)
    e.b.buscar(150000)                # mueve la barra
    e.paso(1000)
    assert e.a.posicion_ms >= 150000


def test_siguiente_en_su_reproductor_y_final_natural(reloj):
    e = Escena(reloj)
    e.a.cola.append(dict(C))
    e.paso(2000)
    # en la app, «siguiente» sin cola trae una canción de la radio (marcada _auto)
    e.b.poner(dict(B, _auto=True), 0)
    e.paso()
    assert e.a.siguientes == 1 and e.a.pista["video_id"] == C["video_id"]
    e.paso(1000)
    assert e.b.pista["video_id"] == C["video_id"]
    # la canción acaba sola en el invitado un poco antes: no se pide nada
    e.paso(2500)
    e.b.buscar(C["duracion"] * 1000 - 1000)
    e.a.buscar(C["duracion"] * 1000 - 1000)
    e.paso(3000)
    antes = len([1 for ev, _ in e.inv.canal.enviado if ev == "pedir"])
    e.b.poner(dict(B, _auto=True), 0)
    e.paso()
    assert len([1 for ev, _ in e.inv.canal.enviado if ev == "pedir"]) == antes
    assert e.a.siguientes == 1


def test_cancion_solo_del_aparato_no_se_pide(reloj):
    e = Escena(reloj)
    no = e.inv.cambiar("pista", pista={"titulo": "Mi demo", "clave": "local:3"})
    assert "solo en tu aparato" in no and not e.inv.esperando_cambio
