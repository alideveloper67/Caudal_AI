# -*- coding: utf-8 -*-
"""Aviso al instante en el escritorio: la misma vía que el teléfono (ConexionAtenta.kt).

Una conexión con Supabase Realtime (Broadcast, protocolo de Phoenix) al tema de ESTE equipo
(`av-` + sha256 de «caudal-aviso:<token>»). El servidor (supabase/notificaciones_v2.sql) manda ahí un ping
vacío cuando pasa algo; al oírlo se llama a `al_ping()` (que pregunta lo nuevo). Latido cada 25 s,
reconexión con espera creciente (2 s … 5 min). Vive en un hilo propio; `al_ping` se llama desde ese hilo
(quien lo use debe pasarlo al de la ventana)."""

import hashlib
import json
import threading
import time

from . import nube

_HAY_WS = None


def _hay_websocket():
    """¿Está websocket-client? Sin importarlo (arrastra numpy: ~110 ms en el hilo de la ventana);
    se importa en el hilo de los avisos, al conectarse."""
    global _HAY_WS
    if _HAY_WS is None:
        try:
            import importlib.util
            _HAY_WS = importlib.util.find_spec("websocket") is not None
        except Exception:  # noqa: BLE001
            _HAY_WS = False
    return _HAY_WS

LATIDO_S = 25
ESPERA_MAX_S = 300


def tema_de(token):
    h = hashlib.sha256(("caudal-aviso:" + str(token).lower()).encode("utf-8")).hexdigest()
    return "av-" + h


def url_socket():
    base = nube.URL.replace("https://", "wss://").replace("http://", "ws://")
    return f"{base}/realtime/v1/websocket?apikey={nube.CLAVE_PUBLICA}&vsn=1.0.0"


def mensaje_union(tema):
    return {"topic": "realtime:" + tema, "event": "phx_join", "ref": "1", "join_ref": "1",
            "payload": {"config": {"broadcast": {"self": False, "ack": False},
                                   "presence": {"key": "", "enabled": False},
                                   "postgres_changes": [], "private": False}}}


def es_ping(texto):
    """¿Este mensaje del servidor es un aviso de novedades?"""
    try:
        m = json.loads(texto)
    except (TypeError, ValueError):
        return False
    return isinstance(m, dict) and m.get("event") == "broadcast"


def es_union_ok(texto):
    try:
        m = json.loads(texto)
    except (TypeError, ValueError):
        return False
    return (isinstance(m, dict) and m.get("event") == "phx_reply" and str(m.get("ref")) == "1"
            and (m.get("payload") or {}).get("status") == "ok")


class Conexion:
    """Abre la conexión en un hilo y llama a `al_ping()` con cada aviso (y una vez al unirse, para
    ponerse al día). `unida` dice si está escuchando ahora."""

    def __init__(self, token, al_ping):
        self.tema = tema_de(token)
        self.al_ping = al_ping
        self.unida = False
        self._parar = threading.Event()
        self._ws = None
        self._hilo = None

    @property
    def disponible(self):
        return _hay_websocket()

    def iniciar(self):
        if not _hay_websocket() or self._hilo is not None:
            return
        self._hilo = threading.Thread(target=self._vivir, name="caudal-avisos", daemon=True)
        self._hilo.start()

    def detener(self):
        self._parar.set()
        try:
            if self._ws is not None:
                self._ws.close()
        except Exception:  # noqa: BLE001
            pass

    def _vivir(self):
        intentos = 0
        while not self._parar.is_set():
            empezo = time.monotonic()
            self._una_vez()
            self.unida = False
            if self._parar.is_set():
                break
            if time.monotonic() - empezo > 60:
                intentos = 0           # estuvo bien un rato: se reintenta rápido
            espera = min(ESPERA_MAX_S, 2 << min(intentos, 8))
            intentos += 1
            self._parar.wait(espera)

    def _una_vez(self):
        ref = [1]
        latido_pendiente = [None]

        def al_abrir(ws):
            ws.send(json.dumps(mensaje_union(self.tema)))

        def al_mensaje(_ws, texto):
            if es_union_ok(texto):
                self.unida = True
                self._avisar()
            elif es_ping(texto):
                self._avisar()
            else:
                try:
                    m = json.loads(texto)
                    if m.get("event") == "phx_reply" and str(m.get("ref")) == latido_pendiente[0]:
                        latido_pendiente[0] = None
                    elif m.get("event") in ("phx_error", "phx_close"):
                        _ws.close()
                except Exception:  # noqa: BLE001
                    pass

        import websocket  # websocket-client: aquí, en el hilo de los avisos
        ws = websocket.WebSocketApp(url_socket(), on_open=al_abrir, on_message=al_mensaje)
        self._ws = ws

        def latir():
            while not self._parar.wait(LATIDO_S):
                if self._ws is not ws:
                    return
                if latido_pendiente[0] is not None:
                    ws.close()           # el anterior no volvió: conexión muerta
                    return
                ref[0] += 1
                latido_pendiente[0] = str(ref[0])
                try:
                    ws.send(json.dumps({"topic": "phoenix", "event": "heartbeat", "payload": {},
                                        "ref": latido_pendiente[0]}))
                except Exception:  # noqa: BLE001
                    return
        threading.Thread(target=latir, daemon=True).start()
        try:
            ws.run_forever()
        except Exception:  # noqa: BLE001
            pass
        self._ws = None

    def _avisar(self):
        try:
            self.al_ping()
        except Exception:  # noqa: BLE001
            pass
