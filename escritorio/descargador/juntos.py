# -*- coding: utf-8 -*-
"""«Escuchar juntos»: salas sin tablas sobre Supabase Realtime (Broadcast +
Presence) por websocket, con el protocolo de Phoenix.

Es el mismo protocolo que la app movil (app/lib/nucleo/juntos.dart), descrito
en supabase/JUNTOS.md: la PC y el telefono pueden estar en la misma sala.

- Presence dice quien esta en la sala (cada aparato es un miembro).
- El anfitrion manda por Broadcast lo que suena (pista, posicion, pausa) cada
  2,5 s y al instante si cambia algo; los demas lo siguen.
- Cada invitado mide la diferencia entre su reloj y el del anfitrion con
  ping/pong y salta a su posicion si se aleja mas de 1,5 s.
- Si el anfitrion se va, lo es el miembro que lleva mas tiempo en la sala.
- Cualquiera de la sala puede cambiar la cancion (si el anfitrion no puso «Solo
  yo»): se lo pide al anfitrion con `pedir`, el lo hace en su reproductor y su
  `estado` lo lleva a todos. Asi sigue habiendo una sola fuente de verdad.

Hilos: el websocket vive en un hilo propio. Todo lo que llega se entrega con
`despachar(funcion)`, que debe ejecutarla en el hilo del dueno (en la app, el
hilo de la interfaz: ver `SalaQt`). La sala (`SalaJuntos`) solo se toca desde
ese hilo y nunca bloquea: abrir, mandar y salir vuelven al instante.
"""

import itertools
import json
import queue
import random
import re
import threading
import time
from urllib.parse import parse_qs, urlparse

from PySide6.QtCore import QObject, QTimer, Signal, Slot

from . import nube

def _websocket():
    """websocket-client, importado al abrir una sala (None si falta: se avisa al abrir).
    No al arrancar: arrastra numpy y costaba ~110 ms al construir la ventana."""
    try:
        import websocket  # websocket-client
        return websocket
    except ImportError:  # pragma: no cover
        return None

DESFASE_MAXIMO_MS = 1500
EMOJIS = ["❤️", "🔥", "😂", "😍", "👏", "🎉", "😮", "🕺"]

# El chat de la sala: mensajes cortos que no se guardan en ningun sitio.
# Quien pone la musica guarda los ultimos y se los pasa a quien entra.
LARGO_CHAT = 500
HISTORIAL_CHAT = 40


def mensaje_chat_valido(d):
    """{'de', 'nombre', 'texto', 't'} limpio, o None si no sirve."""
    if not isinstance(d, dict):
        return None
    texto = str(d.get("texto") or "").strip()[:LARGO_CHAT]
    if not texto:
        return None
    return {"de": str(d.get("de") or ""), "nombre": str(d.get("nombre") or "Alguien")[:40],
            "texto": texto, "t": _entero(d.get("t"), ahora_ms())}
ALFABETO = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # sin 0/O ni 1/I
_azar = random.SystemRandom()

TIC_MS = 500
PING_MS = 4000
ESTADO_MS = 2500
ESPERA_ANFITRION_MS = 5000
LATIDO_S = 25
ESPERA_UNION_S = 12


def ahora_ms():
    return int(time.time() * 1000)


def nuevo_codigo():
    """Codigo corto de sala: 6 caracteres faciles de dictar."""
    return "".join(_azar.choice(ALFABETO) for _ in range(6))


def nuevo_id():
    return "".join(_azar.choice(ALFABETO) for _ in range(12))


def enlace_sala(codigo):
    return f"caudal://juntos?sala={codigo}"


def codigo_de_texto(texto):
    """Saca el codigo de un enlace (caudal://juntos?sala=…, https://…?sala=…)
    o de lo que se escribio a mano. None si no parece un codigo."""
    t = (texto or "").strip()
    try:
        sala = parse_qs(urlparse(t).query).get("sala")
    except ValueError:
        sala = None
    if sala:
        t = sala[0]
    t = re.sub(r"[\s-]", "", t.upper())
    return t if re.fullmatch(f"[{ALFABETO}]{{6}}", t) else None


def pista_para_compartir(p):
    """Solo datos sencillos y nunca rutas de archivos de este aparato."""
    return {k: v for k, v in (p or {}).items()
            if k != "archivo" and isinstance(v, (str, int, float, bool))}


def clave_pista(p):
    if not p:
        return ""
    v = str(p.get("video_id") or "")
    if v:
        return "v:" + v
    c = str(p.get("clave") or "")
    if c:
        return "c:" + c
    return f"t:{p.get('titulo') or ''}|{p.get('artista') or ''}"


def posicion_esperada(pos_ms, sonando, enviado_ms, diferencia, ahora_local=None, velocidad=1.0):
    """Donde deberia ir la cancion del anfitrion AHORA en este aparato (ms).
    `diferencia` = reloj del anfitrion - reloj local (ms)."""
    if not sonando:
        return int(pos_ms)
    local = ahora_ms() if ahora_local is None else ahora_local
    transcurrido = max(0, local + diferencia - enviado_ms)
    return int(pos_ms + round(transcurrido * velocidad))


def _entero(v, defecto=0):
    try:
        return int(v)
    except (TypeError, ValueError):
        return defecto


# ======================================================== cambiar la cancion

# Lo que cualquiera de la sala puede pedirle al anfitrion (evento `pedir`).
ACCIONES_PEDIR = ("pista", "siguiente", "anterior", "pausa", "seguir", "ir")
INTERVALO_PEDIDOS_MS = 2000          # lo minimo entre dos cambios de una persona (quien pide)
INTERVALO_ANFITRION_MS = 1800        # el anfitrion admite algo menos: la red junta pedidos
ESPERA_PEDIDO_MS = 4000              # sin `estado` con el cambio en este tiempo: no se aplico


def pedido_valido(d):
    """Un pedido limpio, o None si no sirve. Una cancion pedida debe estar en
    internet (`video_id`): un archivo de quien pide no le sirve a nadie mas."""
    if not isinstance(d, dict):
        return None
    accion = str(d.get("accion") or "")
    if accion not in ACCIONES_PEDIR:
        return None
    de = str(d.get("de") or "")
    n = str(d.get("n") or "")
    if not de or not n or len(n) > 64:
        return None
    nombre = str(d.get("nombre") or "").strip()[:40] or "Alguien"
    r = {"de": de, "n": n, "accion": accion, "nombre": nombre,
         "a": str(d.get("a") or ""), "desde": str(d.get("desde") or "")}
    if accion == "pista":
        p = d.get("pista")
        if not isinstance(p, dict):
            return None
        limpia = pista_para_compartir(p)
        if not str(limpia.get("video_id") or ""):
            return None
        r["pista"] = limpia
    if accion == "ir":
        pos = d.get("pos")
        if isinstance(pos, bool) or not isinstance(pos, (int, float)) or pos < 0:
            return None
        r["pos"] = int(round(pos))
    return r


def texto_cambio(ult):
    """Lo que ve la sala cuando alguien cambia algo («Ana puso «Flores».»)."""
    quien = str((ult or {}).get("nombre") or "").strip() or "Alguien"
    accion = str((ult or {}).get("accion") or "")
    if accion == "pista":
        t = str(ult.get("titulo") or "").strip()
        return f"{quien} puso «{t}»." if t else f"{quien} cambió la canción."
    if accion == "siguiente":
        return f"{quien} pasó a la siguiente canción."
    if accion == "anterior":
        return f"{quien} volvió a la canción anterior."
    if accion == "pausa":
        return f"{quien} pausó la música."
    if accion == "seguir":
        return f"{quien} reanudó la música."
    if accion == "ir":
        s = _entero(ult.get("pos")) // 1000
        return f"{quien} movió la canción a {s // 60}:{s % 60:02d}."
    return f"{quien} cambió la canción."


class FiltroPedidos:
    """El anfitrion no aplica dos veces el mismo pedido (mismo `n`) ni mas de
    uno cada `intervalo_ms` de una misma persona: sin bucles ni dobles cambios."""

    def __init__(self, intervalo_ms=INTERVALO_ANFITRION_MS, recordar=200):
        self.intervalo_ms = intervalo_ms
        self.recordar = recordar
        self._vistos = {}        # n -> None, en orden de llegada
        self._ultimo = {}

    def admitir(self, n, de, ahora):
        if n in self._vistos:
            return False
        self._vistos[n] = None
        if len(self._vistos) > self.recordar:
            del self._vistos[next(iter(self._vistos))]
        u = self._ultimo.get(de)
        if u is not None and ahora - u < self.intervalo_ms:
            return False
        self._ultimo[de] = ahora
        return True


class ErrorJuntos(Exception):
    """Algo que se le puede contar tal cual al usuario."""


# ====================================================================== canal

class CanalRealtime:
    """Un canal de Supabase Realtime (Phoenix vsn 1.0.0) con latido y
    reconexion. Sin tablas: solo Broadcast y Presence.

    Las funciones `al_*` se llaman a traves de `despachar`, en el hilo del dueno.
    `presentes` (clave -> ultima meta) solo cambia en ese hilo.
    """

    def __init__(self, tema, clave_presencia, al_mensaje=None, al_presencia=None,
                 al_estado_conexion=None, al_abierto=None, despachar=None,
                 url_base=None, clave=None):
        self.tema = tema
        self.clave_presencia = clave_presencia
        self.al_mensaje = al_mensaje
        self.al_presencia = al_presencia
        self.al_estado_conexion = al_estado_conexion
        self.al_abierto = al_abierto          # (error o None) una sola vez
        self.despachar = despachar or (lambda f: f())
        self._url_base = url_base or nube.URL
        self._clave = clave or nube.CLAVE_PUBLICA
        self.presentes = {}
        self.unido = False
        self._ws = None
        self._refs = itertools.count(1)
        self._ref_union = None
        self._latido_pendiente = None
        self._mi_presencia = None
        self._cerrado = threading.Event()
        self._envio = threading.Lock()
        self._abierto_avisado = False
        self._hilo = None

    @property
    def url(self):
        u = urlparse(self._url_base)
        esquema = "ws" if u.scheme == "http" else "wss"
        return f"{esquema}://{u.netloc}/realtime/v1/websocket?apikey={self._clave}&vsn=1.0.0"

    # ---------------------------------------------------------------- abrir
    def abrir(self):
        """Conecta en segundo plano; `al_abierto(None)` al entrar, o con el error."""
        if _websocket() is None:
            self._avisar_abierto(ErrorJuntos(
                "Falta el componente websocket-client: reinstala Caudal."))
            return
        self._cerrado.clear()
        self._hilo = threading.Thread(target=self._bucle, name=f"juntos-{self.tema}", daemon=True)
        self._hilo.start()

    def _siguiente_ref(self):
        return str(next(self._refs))

    def _avisar_abierto(self, error):
        if self._abierto_avisado:
            return
        self._abierto_avisado = True
        if self.al_abierto:
            self.despachar(lambda: self.al_abierto(error))

    def _bucle(self):
        intentos = 0
        while not self._cerrado.is_set():
            try:
                ws = _websocket().create_connection(self.url, timeout=10, enable_multithread=True)
            except Exception as e:  # noqa: BLE001
                texto = str(e)
                if not self._abierto_avisado:
                    if "404" in texto or "403" in texto:
                        self._avisar_abierto(ErrorJuntos(
                            "El servicio de salas (Supabase Realtime) no está habilitado."))
                    else:
                        self._avisar_abierto(ErrorJuntos(
                            "Sin conexión con el servicio de salas. Revisa tu internet."))
                    return
                espera = [1, 2, 4, 8, 15][min(intentos, 4)]
                intentos += 1
                if self._cerrado.wait(espera):
                    return
                continue
            if self._cerrado.is_set():
                self._cerrar_ws(ws)
                return
            intentos = 0
            self._ws = ws
            fin_conexion = threading.Event()
            latido = threading.Thread(target=self._latir, args=(ws, fin_conexion), daemon=True)
            try:
                ws.settimeout(None)
                self._ref_union = self._siguiente_ref()
                self._enviar_crudo("phx_join", {"config": {
                    "broadcast": {"self": False, "ack": False},
                    "presence": {"key": self.clave_presencia, "enabled": True},
                    "postgres_changes": [], "private": False}}, ref=self._ref_union)
                latido.start()
                while not self._cerrado.is_set():
                    crudo = ws.recv()
                    if not crudo:
                        break
                    self._recibir(crudo)
            except Exception:  # noqa: BLE001 - conexion caida
                pass
            fin_conexion.set()
            self._ws = None
            self._cerrar_ws(ws)
            if self.unido:
                self.unido = False
                if self.al_estado_conexion:
                    self.despachar(lambda: self.al_estado_conexion(False))
            if self._cerrado.is_set():
                return
            if not self._abierto_avisado:
                self._avisar_abierto(ErrorJuntos("Se cortó la conexión con la sala."))
                return
            espera = [1, 2, 4, 8, 15][min(intentos, 4)]
            intentos += 1
            if self._cerrado.wait(espera):
                return

    def _latir(self, ws, fin):
        self._latido_pendiente = None
        inicio = ultimo = time.monotonic()
        while not fin.wait(1):
            ahora = time.monotonic()
            if not self._abierto_avisado and ahora - inicio > ESPERA_UNION_S:
                self._avisar_abierto(ErrorJuntos(
                    "La sala no respondió. Revisa tu conexión a internet."))
                self._cerrado.set()
                self._cerrar_ws(ws)
                return
            if ahora - ultimo < LATIDO_S:
                continue
            ultimo = ahora
            if self._latido_pendiente is not None:
                # el anterior no volvio: la conexion esta muerta aunque no lo parezca
                self._cerrar_ws(ws)
                return
            self._latido_pendiente = self._siguiente_ref()
            self._mandar(ws, {"topic": "phoenix", "event": "heartbeat", "payload": {},
                              "ref": self._latido_pendiente})

    def _mandar(self, ws, mensaje):
        if ws is None:
            return False
        try:
            with self._envio:
                ws.send(json.dumps(mensaje, ensure_ascii=False))
            return True
        except Exception:  # noqa: BLE001
            return False

    @staticmethod
    def _cerrar_ws(ws):
        try:
            ws.abort()
        except Exception:  # noqa: BLE001
            pass
        try:
            ws.close(timeout=0.5)
        except Exception:  # noqa: BLE001
            pass

    def _enviar_crudo(self, evento, datos, ref=None):
        return self._mandar(self._ws, {"topic": self.tema, "event": evento, "payload": datos,
                                       "ref": ref or self._siguiente_ref(),
                                       "join_ref": self._ref_union})

    # ---------------------------------------------------------------- enviar
    def difundir(self, evento, datos):
        """Manda un aviso a todos los demas de la sala (no vuelve a uno mismo)."""
        if not self.unido:
            return
        self._enviar_crudo("broadcast", {"type": "broadcast", "event": evento, "payload": datos})

    def presentarme(self, datos):
        """Anuncia (o actualiza) quien soy en la lista de la sala."""
        self._mi_presencia = datos
        if self.unido:
            self._enviar_crudo("presence", {"type": "presence", "event": "track",
                                            "payload": datos})

    # ---------------------------------------------------------------- recibir
    def _recibir(self, crudo):
        try:
            m = json.loads(crudo)
        except ValueError:
            return
        if not isinstance(m, dict):
            return
        evento = str(m.get("event"))
        datos = m.get("payload") if isinstance(m.get("payload"), dict) else {}
        if m.get("topic") == "phoenix":
            if evento == "phx_reply" and m.get("ref") == self._latido_pendiente:
                self._latido_pendiente = None
            return
        if m.get("topic") != self.tema:
            return
        if evento == "phx_reply":
            if m.get("ref") != self._ref_union:
                return
            if datos.get("status") == "ok":
                self.unido = True
                if self._mi_presencia is not None:
                    self.presentarme(self._mi_presencia)
                if self.al_estado_conexion:
                    self.despachar(lambda: self.al_estado_conexion(True))
                self._avisar_abierto(None)
            else:
                resp = datos.get("response")
                r = str((resp.get("reason") if isinstance(resp, dict) else resp) or "")
                if not self._abierto_avisado:
                    self._cerrado.set()
                self._avisar_abierto(ErrorJuntos(
                    "La sala rechazó la entrada" + (f": {r}." if r else ".")))
                raise ConnectionError("union rechazada")
        elif evento == "presence_state":
            self.despachar(lambda: self._estado_presencia(datos))
        elif evento == "presence_diff":
            self.despachar(lambda: self._diferencia_presencia(datos))
        elif evento == "broadcast":
            ev = str(datos.get("event") or "")
            p = datos.get("payload") if isinstance(datos.get("payload"), dict) else {}
            if self.al_mensaje:
                self.despachar(lambda: self.al_mensaje(ev, p))
        elif evento in ("phx_error", "phx_close"):
            if not self._cerrado.is_set():
                raise ConnectionError(evento)
        elif evento == "system" and datos.get("status") == "error":
            self._avisar_abierto(ErrorJuntos(
                f"El servicio de salas falló: {datos.get('message') or ''}"))

    # --- en el hilo del dueno
    def _sumar(self, entradas):
        for clave, v in (entradas or {}).items():
            metas = v.get("metas") if isinstance(v, dict) else None
            if metas and isinstance(metas[-1], dict):
                self.presentes[clave] = metas[-1]

    def _estado_presencia(self, datos):
        self.presentes.clear()
        self._sumar(datos)
        if self.al_presencia:
            self.al_presencia()

    def _diferencia_presencia(self, datos):
        for k in (datos.get("leaves") or {}):
            self.presentes.pop(k, None)
        self._sumar(datos.get("joins") or {})
        if self.al_presencia:
            self.al_presencia()

    # ---------------------------------------------------------------- cerrar
    def cerrar(self):
        """Sale de la sala sin esperar a la red."""
        if self._cerrado.is_set():
            return
        ws = self._ws
        if ws is not None and self.unido:
            self._enviar_crudo("phx_leave", {})
        self._cerrado.set()
        self.unido = False
        if ws is not None:
            threading.Thread(target=self._cerrar_ws, args=(ws,), daemon=True).start()


# ================================================================ reproductor

class Control:
    """Lo que la sala necesita del reproductor (asi se prueba sin libmpv).
    Posiciones en milisegundos."""

    pista = None          # dict o None
    posicion_ms = 0
    sonando = False
    cargando = False      # cargando una pista: no se corrige la posicion

    def cargar(self, pista, inicio_ms=0, pausado=False):
        raise NotImplementedError

    def buscar(self, ms):
        raise NotImplementedError

    def pausar(self):
        raise NotImplementedError

    def reanudar(self):
        raise NotImplementedError

    def tocar_ahora(self, pista):
        """El anfitrion pone ya esta cancion (lo que tenia en la cola sigue detras)."""
        self.cargar(pista)

    def siguiente(self):
        raise NotImplementedError

    def anterior(self):
        raise NotImplementedError


def _pista_local(pista):
    """La pista que llega por la sala, como la que usa el Reproductor de la app."""
    from .catalogo import nueva_pista
    vid = str(pista.get("video_id") or "")
    artista = str(pista.get("artista") or "")
    return nueva_pista(vid, str(pista.get("titulo") or ""),
                       [{"nombre": a.strip(), "id": ""} for a in artista.split(",") if a.strip()],
                       duracion=_entero(pista.get("duracion")),
                       miniatura=str(pista.get("miniatura") or ""),
                       es_video=bool(pista.get("es_video")))


class ControlReproductor(Control):
    """El Reproductor de la app visto como Control (hilo de la interfaz)."""

    def __init__(self, r, titulo="Escuchar juntos"):
        self.r = r
        self.titulo = titulo

    @property
    def pista(self):
        return self.r.actual

    @property
    def posicion_ms(self):
        return int(float(self.r._posicion or 0) * 1000)

    @property
    def sonando(self):
        return self.r.estado == "sonando"

    @property
    def cargando(self):
        return self.r.estado == "cargando"

    def cargar(self, pista, inicio_ms=0, pausado=False):
        p = _pista_local(pista)
        r = self.r
        r.original = [p]
        r.secuencia = [p]
        r.pos = 0
        r.contexto = {"tipo": "juntos", "id": "", "titulo": self.titulo}
        inicio = max(0.0, inicio_ms / 1000.0)
        r._cargar(p, inicio=inicio if inicio > 1 else 0.0, pausado=pausado)
        r.cola_cambio.emit()

    def buscar(self, ms):
        self.r.buscar(max(0.0, ms / 1000.0))

    def pausar(self):
        self.r.pausar()

    def reanudar(self):
        self.r.reanudar()

    def tocar_ahora(self, pista):
        p = _pista_local(pista)
        r = self.r
        if r.actual is None:
            r.reproducir_lista([p], 0, {"tipo": "juntos", "id": "", "titulo": self.titulo})
            return
        # suena ya y lo que estaba en la cola sigue detras
        r.proximas[0:0] = [p]
        r.saltar_a_proxima(0)

    def siguiente(self):
        self.r.siguiente()

    def anterior(self):
        self.r.anterior()


# ======================================================================= sala

class Miembro:
    __slots__ = ("id", "nombre", "usuario", "entro")

    def __init__(self, id, nombre, usuario, entro):  # noqa: A002
        self.id, self.nombre, self.usuario, self.entro = id, nombre, usuario, entro

    @classmethod
    def desde(cls, clave, d):
        return cls(clave, str(d.get("nombre") or "Alguien"), str(d.get("usuario") or ""),
                   _entero(d.get("entro")))

    def orden(self):
        return (self.entro, self.id)

    def __repr__(self):
        return f"Miembro({self.nombre!r})"


class SalaJuntos:
    """Una sala de «Escuchar juntos». Se usa siempre desde un mismo hilo (el del
    dueno), que debe llamar a `tic()` cada 0,5 s y a `al_cambiar_reproductor()`
    cuando cambie la pista o la pausa.

    Avisos al dueno (todos en su hilo):
      al_abierta(error|None)        una vez: ya se esta dentro, o por que no
      al_cambio()                   cambio la lista, el anfitrion, la conexion…
      al_reaccion(emoji, nombre, de_mi)
    """

    def __init__(self, codigo, control, nombre, usuario="", anfitrion=False, despachar=None,
                 url_base=None, clave=None, al_abierta=None, al_cambio=None, al_reaccion=None,
                 al_chat=None):
        self.codigo = codigo
        self.control = control
        self.nombre = nombre or "Alguien"
        self.usuario = usuario or ""
        self.mi_id = nuevo_id()
        self._anfitrion_inicial = anfitrion
        self.al_abierta = al_abierta
        self.al_cambio = al_cambio
        self.al_reaccion = al_reaccion
        self.al_chat = al_chat
        self.chat = []
        self.canal = CanalRealtime(f"realtime:juntos-{codigo}", self.mi_id,
                                   al_mensaje=self._al_mensaje, al_presencia=self._al_presencia,
                                   al_estado_conexion=self._al_conexion,
                                   al_abierto=self._al_abierto, despachar=despachar,
                                   url_base=url_base, clave=clave)
        self.conectado = False
        self.abierta = False
        self.cerrada = False
        self.anfitrion_id = None
        self._rango_anfitrion = 0
        self._entro = 0
        self.diferencia_reloj = 0
        self._mejor_ida = None
        self._medidas = []
        self.ultimo_estado = None
        self._recibido_en = 0
        self.aviso = None
        self._seq = 0
        self._ultimo_salto = 0
        self._cargando_clave = ""
        self._cargando_desde = 0
        self._env_clave = ""
        self._env_sonando = False
        self._env_pos = 0
        self._env_en = 0
        self._env_forzado = 0
        self._proximo_ping = 0
        self._espera_anfitrion = 0
        self._aplicando = False
        # --- cambiar la cancion entre todos (evento `pedir`)
        self.todos_pueden = True          # ajuste del anfitrion: True = todos, False = «Solo yo»
        self._filtro = FiltroPedidos()
        self._ult_pedido = None           # ultimo pedido aplicado: viaja en `estado` como `ult`
        self._por = None                  # quien puso la cancion que suena {de, nombre}
        self._por_clave = ""
        self._por_esperado = None         # (clave, {de, nombre}) de la que se esta poniendo
        self._contador_pedidos = 0
        self._ultimo_pedido_en = 0
        self._pendiente = None            # el pedido mandado que espera su `estado`
        self._ult_vistos = {}
        self._estado_visto = False
        # lo ultimo visto en el reproductor del invitado (para notar lo que toca el usuario)
        self._clave_local = ""
        self._sonando_local = False
        self._clave_tic = ""
        self._pos_local = 0
        self._pos_local_en = 0
        self._cargaba_local = False
        self._accion_propia_en = 0

    # ------------------------------------------------------------ datos
    @property
    def enlace(self):
        return enlace_sala(self.codigo)

    @property
    def soy_anfitrion(self):
        return self.anfitrion_id == self.mi_id

    @property
    def miembros(self):
        return sorted((Miembro.desde(k, v) for k, v in self.canal.presentes.items()),
                      key=Miembro.orden)

    @property
    def anfitrion(self):
        for m in self.miembros:
            if m.id == self.anfitrion_id:
                return m
        return None

    @property
    def pista_sala(self):
        if self.soy_anfitrion:
            return self.control.pista
        p = (self.ultimo_estado or {}).get("pista")
        return p if isinstance(p, dict) else None

    @property
    def puedo_cambiar(self):
        """El anfitrion siempre; los demas si el no puso «Solo yo»."""
        return self.soy_anfitrion or (self.ultimo_estado or {}).get("todos") is not False

    @property
    def sala_suena(self):
        if self.soy_anfitrion:
            return bool(self.control.sonando)
        return (self.ultimo_estado or {}).get("sonando") is True

    @property
    def esperando_cambio(self):
        return self._pendiente is not None

    @property
    def por_sala(self):
        """Quien puso la cancion que suena: {de, nombre} o None."""
        if self.soy_anfitrion:
            return self._por
        p = (self.ultimo_estado or {}).get("por")
        return p if isinstance(p, dict) else None

    @property
    def texto_puesta_por(self):
        """«Puesta por Ana» / «La pusiste tú», o None."""
        p = self.por_sala
        if not p or not self.pista_sala:
            return None
        if p.get("de") == self.mi_id:
            return "La pusiste tú"
        n = str(p.get("nombre") or "").strip()
        return f"Puesta por {n}" if n else None

    @property
    def _nombre_anfitrion(self):
        a = self.anfitrion
        return a.nombre if a is not None else "quien pone la música"

    def _avisar(self):
        if self.al_cambio:
            self.al_cambio()

    # ------------------------------------------------------------ abrir
    def abrir(self):
        self._entro = ahora_ms()
        if self._anfitrion_inicial:
            self.anfitrion_id = self.mi_id
            self._rango_anfitrion = self._entro
        self.canal.presentarme(self._mi_presencia())
        self.canal.abrir()

    def _mi_presencia(self):
        return {"nombre": self.nombre, "usuario": self.usuario, "entro": self._entro}

    def _al_abierto(self, error):
        if self.cerrada:
            return
        if error is not None:
            self.cerrada = True
            self.canal.cerrar()
            if self.al_abierta:
                self.al_abierta(error)
            return
        self.abierta = True
        self.conectado = True
        ahora = ahora_ms()
        self._proximo_ping = ahora + PING_MS
        if self.soy_anfitrion:
            self._mandar_estado()
        else:
            self.canal.difundir("hola", {"de": self.mi_id})
            self._medir_reloj()
            # si nadie responde (sala vacia), uno mismo pasa a ser el anfitrion
            self._espera_anfitrion = ahora + ESPERA_ANFITRION_MS
        if self.al_abierta:
            self.al_abierta(None)
        self._avisar()

    def _al_conexion(self, conectado):
        if self.cerrada:
            return
        self.conectado = conectado
        if conectado and self.abierta:
            if self.soy_anfitrion:
                self._mandar_estado()
            else:
                self.canal.difundir("hola", {"de": self.mi_id})
        self._avisar()

    # ------------------------------------------------------------ anfitrion
    def _al_presencia(self):
        if self.cerrada:
            return
        if (self.anfitrion_id is not None and self.anfitrion_id != self.mi_id
                and self.anfitrion_id not in self.canal.presentes):
            # el anfitrion se fue: le toca al que lleva mas tiempo
            self.anfitrion_id = None
            self._elegir_anfitrion()
        self._avisar()

    def _elegir_anfitrion(self):
        ms = self.miembros
        if not any(m.id == self.mi_id for m in ms):
            ms.append(Miembro(self.mi_id, self.nombre, self.usuario, self._entro))
        ms.sort(key=Miembro.orden)
        nuevo = ms[0]
        self.anfitrion_id = nuevo.id
        self._rango_anfitrion = nuevo.entro
        self._reiniciar_reloj()
        if nuevo.id == self.mi_id:
            self.aviso = "Ahora eres quien pone la música."
            self._heredar_sala()
            self._mandar_estado()
        self._avisar()

    def _heredar_sala(self):
        """Al pasar a poner la musica se sigue con el ajuste de la sala y con
        quien puso lo que suena."""
        self._pendiente = None
        e = self.ultimo_estado
        if not e:
            return
        if isinstance(e.get("todos"), bool):
            self.todos_pueden = e["todos"]
        p = e.get("pista")
        self._por_clave = clave_pista(p if isinstance(p, dict) else None)
        self._por = e.get("por") if isinstance(e.get("por"), dict) else None

    def fijar_todos_pueden(self, v):
        """Anfitrion: «Todos pueden cambiar la canción» (True) o «Solo yo» (False)."""
        v = bool(v)
        if not self.soy_anfitrion or self.todos_pueden == v:
            return
        self.todos_pueden = v
        self._mandar_estado()
        self._avisar()

    def _reiniciar_reloj(self):
        self._medidas.clear()
        self._mejor_ida = None
        self.diferencia_reloj = 0

    def ceder_anfitrion(self, id_):
        """El anfitrion le pasa el mando a otro miembro."""
        if not self.soy_anfitrion or id_ == self.mi_id or id_ not in self.canal.presentes:
            return
        self.canal.difundir("ceder", {"a": id_, "de": self.mi_id})
        self.anfitrion_id = id_
        self._rango_anfitrion = Miembro.desde(id_, self.canal.presentes[id_]).entro
        self._reiniciar_reloj()
        self.aviso = None
        self._avisar()

    def al_cambiar_reproductor(self):
        if not self.abierta or self.cerrada:
            return
        if not self.soy_anfitrion:
            self._vigilar_invitado()
            return
        if (clave_pista(self.control.pista) != self._env_clave
                or self.control.sonando != self._env_sonando):
            self._mandar_estado()

    def _mandar_estado(self):
        if not self.soy_anfitrion or self.cerrada:
            return
        p = self.control.pista
        ahora = ahora_ms()
        self._env_clave = clave_pista(p)
        self._env_sonando = bool(self.control.sonando)
        self._env_pos = int(self.control.posicion_ms)
        self._env_en = ahora
        self._seq += 1
        # quien puso lo que suena: el que lo pidio, o el anfitrion si lo puso el
        if self._env_clave != self._por_clave:
            self._por_clave = self._env_clave
            esperado, self._por_esperado = self._por_esperado, None
            if not p:
                self._por = None
            elif esperado and esperado[0] == self._env_clave:
                self._por = esperado[1]
            else:
                self._por = {"de": self.mi_id, "nombre": self.nombre}
            cambio_por = True
        else:
            cambio_por = False
        self.canal.difundir("estado", {
            "de": self.mi_id, "rango": self._rango_anfitrion, "seq": self._seq,
            "pista": pista_para_compartir(p) if p else None,
            "pos": self._env_pos, "sonando": self._env_sonando, "t": ahora,
            # campos nuevos (las versiones viejas los ignoran)
            "todos": self.todos_pueden, "por": self._por, "ult": self._ult_pedido})
        if cambio_por:
            self._avisar()       # la pantalla muestra quien la puso

    # ------------------------------------------------------------ cambiar la cancion
    def cambiar(self, accion, pista=None, pos_ms=None):
        """Cambia lo que suena en la sala (`accion` de ACCIONES_PEDIR). Quien pone
        la musica lo hace en su reproductor; los demas se lo piden y su `estado`
        lo trae a todos. Devuelve un texto si no se pudo, o None si salio."""
        if self.cerrada or not self.abierta or accion not in ACCIONES_PEDIR:
            return None
        if self.soy_anfitrion:
            if accion == "pista" and not pista:
                return None
            p = {"accion": accion, "de": self.mi_id, "nombre": self.nombre}
            if pista:
                p["pista"] = dict(pista)
            if pos_ms is not None:
                p["pos"] = int(pos_ms)
            self._aplicar(p, propio=True)
            return None
        no = self._motivo_no_pedir(accion, pista)
        if no:
            return no
        self._enviar_pedido(accion, pista=pista, pos_ms=pos_ms, local=False)
        return None

    def _motivo_no_pedir(self, accion, pista):
        if self.anfitrion_id is None:
            return "Aún no hay nadie poniendo la música. Espera un momento."
        if not self.puedo_cambiar:
            return f"En esta sala solo {self._nombre_anfitrion} cambia la canción."
        if accion == "pista" and not str((pista or {}).get("video_id") or ""):
            return ("Esa canción está solo en tu aparato: los demás no la pueden oír. "
                    "Elige una de internet.")
        if ahora_ms() - self._ultimo_pedido_en < INTERVALO_PEDIDOS_MS:
            return "Espera un momento antes de volver a cambiar la canción."
        return None

    def _enviar_pedido(self, accion, pista=None, pos_ms=None, local=False):
        ahora = ahora_ms()
        self._contador_pedidos += 1
        n = f"{self.mi_id}-{self._contador_pedidos}"
        desde = clave_pista(self.pista_sala)
        limpia = pista_para_compartir(pista) if pista else None
        d = {"de": self.mi_id, "a": self.anfitrion_id, "accion": accion,
             "nombre": self.nombre, "n": n, "desde": desde}
        if limpia is not None:
            d["pista"] = limpia
        if pos_ms is not None:
            d["pos"] = max(0, int(pos_ms))
        self.canal.difundir("pedir", d)
        self._ultimo_pedido_en = ahora
        self._pendiente = {"n": n, "accion": accion, "en": ahora, "desde": desde,
                           "local": local, "clave": clave_pista(limpia)}
        self._avisar()

    def _al_pedir(self, d):
        """Anfitrion: llega un pedido de alguien de la sala."""
        if not self.soy_anfitrion:
            return
        p = pedido_valido(d)
        if p is None or p["de"] == self.mi_id:
            return
        if p["a"] and p["a"] != self.mi_id:
            return
        if not self.todos_pueden:
            return
        if not self._filtro.admitir(p["n"], p["de"], ahora_ms()):
            return
        # pedido sobre una cancion que ya no suena (p. ej. acabo a la vez): se ignora
        if (p["accion"] != "pista" and p["desde"]
                and p["desde"] != clave_pista(self.control.pista)):
            return
        self._aplicar(p)

    def _aplicar(self, p, propio=False):
        """Hace en el reproductor propio lo pedido y lo anuncia con un `estado`
        (que lleva `ult`)."""
        accion = p["accion"]
        pista = p.get("pista") if isinstance(p.get("pista"), dict) else None
        if not propio:
            self._ult_pedido = {"n": p["n"], "de": p["de"], "nombre": p["nombre"],
                                "accion": accion}
            if pista:
                self._ult_pedido["titulo"] = str(pista.get("titulo") or "")
            if p.get("pos") is not None:
                self._ult_pedido["pos"] = p["pos"]
            self.aviso = texto_cambio(self._ult_pedido)
            self._avisar()
        c = self.control
        try:
            if accion == "pista":
                if not pista:
                    return
                self._por_esperado = (clave_pista(pista),
                                      {"de": p["de"], "nombre": p["nombre"]})
                c.tocar_ahora(pista)
            elif accion == "siguiente":
                c.siguiente()
            elif accion == "anterior":
                c.anterior()
            elif accion == "pausa":
                c.pausar()
            elif accion == "seguir":
                c.reanudar()
            elif accion == "ir":
                c.buscar(_entero(p.get("pos")))
        except Exception:  # noqa: BLE001 - un fallo del reproductor no tumba la sala
            self._por_esperado = None
        # siempre: asi quien lo pidio sabe que llego (aunque no cambiara nada)
        self._mandar_estado()

    # --- invitado: lo que el usuario toca en su reproductor se pide, no se deshace
    def _vigilar_invitado(self):
        c = self.control
        clave = clave_pista(c.pista)
        sonando = bool(c.sonando)
        clave_antes, sonaba_antes = self._clave_local, self._sonando_local
        self._clave_local, self._sonando_local = clave, sonando
        e = self.ultimo_estado
        if not e or self.soy_anfitrion or self.cerrada or self.anfitrion_id is None:
            return
        if (self._aplicando or self._cargando_clave
                or ahora_ms() - self._accion_propia_en < 1500):
            return
        if self._pendiente and self._pendiente["local"]:
            return
        sala_p = e.get("pista") if isinstance(e.get("pista"), dict) else None
        clave_sala = clave_pista(sala_p)
        # la cancion de la sala acabo sola en este aparato: no es un cambio del usuario
        if self._cerca_del_final(sala_p):
            return
        if clave != clave_antes and clave and clave != clave_sala:
            p = c.pista or {}
            accion = "siguiente" if p.get("_auto") and clave_antes == clave_sala else "pista"
            self._pedir_desde_reproductor(accion, pista=p if accion == "pista" else None)
        elif clave == clave_sala and clave and clave == clave_antes and not c.cargando:
            sala_suena = e.get("sonando") is True
            if sonaba_antes and not sonando and sala_suena:
                self._pedir_desde_reproductor("pausa")
            elif not sonaba_antes and sonando and not sala_suena:
                self._pedir_desde_reproductor("seguir")

    def _cerca_del_final(self, p):
        dur = _entero((p or {}).get("duracion")) * 1000
        return dur > 0 and self._pos_local >= dur - 4000

    def _vigilar_salto(self, ahora):
        """Invitado: el usuario movio la barra de su reproductor (cada 0,5 s)."""
        c = self.control
        clave = clave_pista(c.pista)
        pos = int(c.posicion_ms)
        sonando = bool(c.sonando)
        antes, antes_en = self._pos_local, self._pos_local_en
        misma = clave == self._clave_tic
        cargaba = self._cargaba_local
        self._clave_tic, self._pos_local, self._pos_local_en = clave, pos, ahora
        self._cargaba_local = bool(c.cargando)
        e = self.ultimo_estado
        if (not e or not misma or not antes_en or cargaba or c.cargando or self._aplicando
                or self._cargando_clave or ahora - self._ultimo_salto < 2500
                or ahora - self._accion_propia_en < 1500):
            return
        if self._pendiente and self._pendiente["local"]:
            return
        sala_p = e.get("pista") if isinstance(e.get("pista"), dict) else None
        if not clave or clave != clave_pista(sala_p):
            return
        avance = pos - antes
        esperado = ahora - antes_en if sonando else 0
        # un corte de red solo frena la cancion (avance ~0): un salto la mueve de golpe
        if avance > esperado + 3000 or avance < -2000:
            self._pedir_desde_reproductor("ir", pos_ms=pos)

    def _pedir_desde_reproductor(self, accion, pista=None, pos_ms=None):
        no = self._motivo_no_pedir(accion, pista)
        if no:
            # no se puede: el siguiente paso de _seguir lo deja como en la sala
            self.aviso = no
            self._avisar()
            return
        self._enviar_pedido(accion, pista=pista, pos_ms=pos_ms, local=True)

    def _texto_sin_respuesta(self):
        e = self.ultimo_estado or {}
        quien = self._nombre_anfitrion
        if self.ultimo_estado is not None and "todos" not in e:
            return (f"{quien} tiene una versión de Caudal que aún no deja a los demás "
                    "cambiar la canción. Pídele que actualice la app.")
        if e.get("todos") is False:
            return f"En esta sala solo {quien} cambia la canción."
        return f"Tu cambio no llegó a {quien}. Inténtalo otra vez."

    def tic(self):
        """Cada 0,5 s desde el hilo del dueno."""
        if self.cerrada or not self.abierta:
            return
        ahora = ahora_ms()
        if self._espera_anfitrion and ahora >= self._espera_anfitrion:
            self._espera_anfitrion = 0
            if self.anfitrion_id is None:
                self._elegir_anfitrion()
        if ahora >= self._proximo_ping:
            self._proximo_ping = ahora + PING_MS
            self._medir_reloj()
        if self.soy_anfitrion:
            esperada = self._env_pos + (ahora - self._env_en) if self._env_sonando else self._env_pos
            salto = abs(self.control.posicion_ms - esperada) > DESFASE_MAXIMO_MS
            if ((salto and not self.control.cargando) or ahora - self._env_en > ESTADO_MS
                    or (self._env_forzado and ahora > self._env_forzado)):
                self._env_forzado = 0
                self._mandar_estado()
        else:
            pend = self._pendiente
            if pend and ahora - pend["en"] > ESPERA_PEDIDO_MS:
                # no volvio: version vieja del anfitrion, «Solo yo» o se perdio
                self._pendiente = None
                self.aviso = self._texto_sin_respuesta()
                self._avisar()
            self._vigilar_invitado()
            self._vigilar_salto(ahora)
            self._seguir()

    # ------------------------------------------------------------ invitados
    def _al_mensaje(self, ev, d):
        if self.cerrada:
            return
        if ev == "estado":
            self._al_estado(d)
        elif ev == "pedir":
            self._al_pedir(d)
        elif ev == "hola":
            # alguien entro: que reciba ya lo que suena (y lo ultimo del chat)
            if self.soy_anfitrion:
                self._env_forzado = ahora_ms() + 150
                if self.chat:
                    self.canal.difundir("chat_historial", {"para": d.get("de"),
                                                           "mensajes": self.chat[-HISTORIAL_CHAT:]})
        elif ev == "chat":
            m = mensaje_chat_valido(d)
            if m and m["de"] != self.mi_id:
                self._sumar_chat(m)
        elif ev == "chat_historial":
            if d.get("para") == self.mi_id and not self.chat:
                for m in d.get("mensajes") or []:
                    m = mensaje_chat_valido(m)
                    if m:
                        self._sumar_chat(m)
        elif ev == "ping":
            if self.soy_anfitrion and d.get("a") == self.mi_id:
                self.canal.difundir("pong", {"para": d.get("de"), "t0": d.get("t0"),
                                             "th": ahora_ms()})
        elif ev == "pong":
            if d.get("para") == self.mi_id:
                self._al_pong(d)
        elif ev == "ceder":
            self.anfitrion_id = str(d.get("a") or "")
            m = self.canal.presentes.get(self.anfitrion_id)
            if m is not None:
                self._rango_anfitrion = Miembro.desde(self.anfitrion_id, m).entro
            self._reiniciar_reloj()
            if self.soy_anfitrion:
                self.aviso = "Te pasaron el mando: ahora pones la música."
                self._heredar_sala()
                self._mandar_estado()
            self._avisar()
        elif ev == "reaccion":
            e = str(d.get("emoji") or "")
            if e and len(e) <= 8 and self.al_reaccion:
                self.al_reaccion(e, str(d.get("nombre") or ""), False)

    def _al_estado(self, d):
        de = str(d.get("de") or "")
        rango = _entero(d.get("rango"))
        if self.soy_anfitrion and de != self.mi_id:
            # dos anfitriones a la vez (p. ej. tras un corte): se queda el mas antiguo
            gana_el = (rango, de) < (self._rango_anfitrion, self.mi_id)
            if not gana_el:
                self._mandar_estado()
                return
        if self.anfitrion_id != de:
            self.anfitrion_id = de
            self._rango_anfitrion = rango
            self._reiniciar_reloj()
            self._medir_reloj()
        self._espera_anfitrion = 0
        self.ultimo_estado = d
        self._recibido_en = ahora_ms()
        self._al_ultimo_cambio(d)
        self._seguir()
        self._avisar()

    def _al_ultimo_cambio(self, d):
        """Invitado: el `estado` trae el ultimo cambio pedido (`ult`): si es el
        mio, ya llego; si es de otro, se avisa. Lo que habia al entrar no."""
        ult = d.get("ult")
        pend = self._pendiente
        if isinstance(ult, dict):
            n = str(ult.get("n") or "")
            if n and n not in self._ult_vistos:
                self._ult_vistos[n] = None
                if len(self._ult_vistos) > 200:
                    del self._ult_vistos[next(iter(self._ult_vistos))]
                if pend and pend["n"] == n:
                    self._pendiente = None
                elif self._estado_visto and ult.get("de") != self.mi_id:
                    self.aviso = texto_cambio(ult)
        p = d.get("pista")
        clave = clave_pista(p if isinstance(p, dict) else None)
        if self._pendiente:
            # la sala ya paso a otra cosa: lo pedido sobre la anterior ya no cuenta
            if (clave == pend["clave"]) if pend["accion"] == "pista" else (clave != pend["desde"]):
                self._pendiente = None
        self._estado_visto = True

    def _medir_reloj(self):
        if self.soy_anfitrion or self.anfitrion_id is None or self.cerrada:
            return
        self.canal.difundir("ping", {"de": self.mi_id, "a": self.anfitrion_id, "t0": ahora_ms()})

    def _al_pong(self, d):
        t0 = d.get("t0")
        th = d.get("th")
        if not isinstance(t0, (int, float)) or not isinstance(th, (int, float)):
            return
        t0, th = int(t0), int(th)
        t1 = ahora_ms()
        ida = t1 - t0
        if ida < 0 or ida > 10000:
            return
        self._medidas.append((ida, th - (t0 + t1) // 2))
        if len(self._medidas) > 10:
            self._medidas.pop(0)
        # la medida con menos demora es la mas fiable
        mejor = min(self._medidas, key=lambda x: x[0])
        self._mejor_ida, self.diferencia_reloj = mejor

    def _seguir(self):
        """Lleva el reproductor local a lo que dice el anfitrion."""
        e = self.ultimo_estado
        if e is None or self.soy_anfitrion or self.cerrada or self._aplicando:
            return
        # lo que toco el usuario espera su respuesta (max. ESPERA_PEDIDO_MS) sin deshacerse
        if self._pendiente and self._pendiente["local"]:
            return
        c = self.control
        self._aplicando = True
        actuo = False        # lo que se hace aqui no es del usuario (ver _vigilar_invitado)
        try:
            pista = e.get("pista") if isinstance(e.get("pista"), dict) else None
            sonando = e.get("sonando") is True
            t = _entero(e.get("t"), self._recibido_en)
            esperada = posicion_esperada(
                _entero(e.get("pos")), sonando, t,
                # sin medida del reloj todavia: se asume que el aviso tardo poco
                t - self._recibido_en if self._mejor_ida is None else self.diferencia_reloj)
            if pista is None:
                if c.sonando:
                    actuo = True
                    c.pausar()
                return
            clave = clave_pista(pista)
            if clave_pista(c.pista) != clave:
                if self._cargando_clave == clave and ahora_ms() - self._cargando_desde < 20000:
                    return
                if not str(pista.get("video_id") or ""):
                    texto = ("Quien pone la música está oyendo un archivo suyo "
                             "que no está en internet.")
                    if self.aviso != texto:
                        self.aviso = texto
                        self._avisar()
                    return
                self._cargando_clave = clave
                self._cargando_desde = ahora_ms()
                actuo = True
                c.cargar(dict(pista), inicio_ms=esperada, pausado=not sonando)
                self._ultimo_salto = 0
                return
            self._cargando_clave = ""
            if c.cargando:
                return
            if sonando and not c.sonando:
                actuo = True
                c.reanudar()
            elif not sonando and c.sonando:
                actuo = True
                c.pausar()
            desfase = abs(c.posicion_ms - esperada)
            ahora = ahora_ms()
            if desfase > DESFASE_MAXIMO_MS and ahora - self._ultimo_salto > 2000:
                self._ultimo_salto = ahora
                actuo = True
                # un poco por delante: el salto tarda en hacerse
                c.buscar(esperada + (150 if sonando else 0))
        except Exception:  # noqa: BLE001 - un fallo del reproductor no tumba la sala
            self._cargando_clave = ""
        finally:
            self._aplicando = False
            if actuo:
                self._accion_propia_en = ahora_ms()
                self._clave_local = clave_pista(c.pista)
                self._sonando_local = bool(c.sonando)

    # ------------------------------------------------------------ reacciones
    def reaccionar(self, emoji):
        if self.cerrada:
            return
        self.canal.difundir("reaccion", {"emoji": emoji, "nombre": self.nombre,
                                         "de": self.mi_id})
        if self.al_reaccion:
            self.al_reaccion(emoji, self.nombre, True)

    def enviar_chat(self, texto):
        texto = (texto or "").strip()[:LARGO_CHAT]
        if self.cerrada or not texto:
            return False
        m = {"de": self.mi_id, "nombre": self.nombre, "texto": texto, "t": ahora_ms()}
        self.canal.difundir("chat", m)
        self._sumar_chat(m)
        return True

    def _sumar_chat(self, m):
        self.chat.append(m)
        del self.chat[:-HISTORIAL_CHAT * 3]
        if self.al_chat:
            self.al_chat(m)

    def salir(self):
        if self.cerrada:
            return
        self.cerrada = True
        self.abierta = False
        self.conectado = False
        self.canal.cerrar()
        self._avisar()


# ============================================================= bucle simple

class BucleSimple:
    """Hilo dueno sin Qt (pruebas y guiones): ejecuta lo despachado y llama a
    `tic()` de las salas cada 0,5 s."""

    def __init__(self):
        self._cola = queue.Queue()
        self.salas = []
        self._fin = threading.Event()
        self._hilo = threading.Thread(target=self._correr, daemon=True)
        self._hilo.start()

    def despachar(self, f):
        self._cola.put(f)

    def llamar(self, f, espera=10):
        """Ejecuta `f` en el bucle y devuelve su resultado."""
        listo = threading.Event()
        caja = {}

        def envoltura():
            try:
                caja["r"] = f()
            except Exception as e:  # noqa: BLE001
                caja["e"] = e
            listo.set()

        self._cola.put(envoltura)
        if not listo.wait(espera):
            raise TimeoutError("el bucle no respondió")
        if "e" in caja:
            raise caja["e"]
        return caja.get("r")

    def _correr(self):
        siguiente = time.monotonic() + TIC_MS / 1000
        while not self._fin.is_set():
            try:
                f = self._cola.get(timeout=max(0.0, min(0.05, siguiente - time.monotonic())))
                f()
            except queue.Empty:
                pass
            except Exception:  # noqa: BLE001
                import traceback
                traceback.print_exc()
            if time.monotonic() >= siguiente:
                siguiente = time.monotonic() + TIC_MS / 1000
                for s in list(self.salas):
                    try:
                        s.tic()
                    except Exception:  # noqa: BLE001
                        import traceback
                        traceback.print_exc()

    def parar(self):
        self._fin.set()


# ================================================================== con Qt

class _Puente(QObject):
    """Lleva funciones del hilo del websocket al hilo de la interfaz."""
    llega = Signal(object)

    def __init__(self, padre=None):
        super().__init__(padre)
        self.llega.connect(self._ejecutar)

    @Slot(object)
    def _ejecutar(self, f):
        try:
            f()
        except Exception:  # noqa: BLE001
            import traceback
            traceback.print_exc()


class SalaQt(QObject):
    """Una SalaJuntos atada al Reproductor y al hilo de la interfaz."""
    abierta = Signal(object)            # None o el texto del error
    cambio = Signal()
    reaccion = Signal(str, str, bool)   # emoji, nombre, de_mi
    chat = Signal(dict)                 # un mensaje del chat de la sala

    def __init__(self, reproductor, nombre, usuario="", codigo=None, padre=None, control=None):
        super().__init__(padre)
        self._puente = _Puente(self)
        self.r = reproductor
        self.control = control or ControlReproductor(reproductor)
        self.sala = SalaJuntos(codigo or nuevo_codigo(), self.control, nombre, usuario,
                               anfitrion=codigo is None, despachar=self._puente.llega.emit,
                               al_abierta=self._al_abierta, al_cambio=self.cambio.emit,
                               al_reaccion=self.reaccion.emit, al_chat=self.chat.emit)
        self._tic = QTimer(self)
        self._tic.setInterval(TIC_MS)
        self._tic.timeout.connect(self.sala.tic)
        if reproductor is not None:
            reproductor.pista_cambio.connect(self._al_reproductor)
            reproductor.estado_cambio.connect(self._al_reproductor)

    def abrir(self):
        self.sala.abrir()

    def _al_reproductor(self, *_):
        self.sala.al_cambiar_reproductor()

    def _al_abierta(self, error):
        if error is None:
            self._tic.start()
            self.abierta.emit(None)
        else:
            self._soltar_reproductor()
            self.abierta.emit(str(error))

    def _soltar_reproductor(self):
        self._tic.stop()
        if self.r is not None:
            for s in (self.r.pista_cambio, self.r.estado_cambio):
                try:
                    s.disconnect(self._al_reproductor)
                except (RuntimeError, TypeError):
                    pass

    def salir(self):
        self._soltar_reproductor()
        self.sala.salir()
