# -*- coding: utf-8 -*-
"""«Fiesta» por QR (anfitrión en Windows).

El anfitrión abre la fiesta y enseña un QR; los invitados entran desde la web
(/fiesta/<CODIGO>, sin instalar nada), piden canciones y votan. Esta PC pone la
cola de la fiesta en su reproductor y dice qué suena.

Las reglas viven en la base de datos (supabase/fiesta.sql): aquí solo se llaman
sus funciones con la clave pública. El anfitrión se identifica con la `clave`
secreta que devuelve fiesta_crear (solo en memoria: al cerrar Caudal la fiesta
sigue abierta para los invitados, pero esta PC deja de poner su música).

La parte de arriba no usa Qt (se prueba sola); `ControlFiesta` ata la fiesta al
Reproductor y al hilo de la interfaz.
"""

import random
import time

from . import nube

SITIO = "https://caudal-musica.netlify.app"
ALFABETO = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
UMBRAL_S = 25            # con tan poco por delante se pide la siguiente de la fiesta
CONSULTA_MS = 20000      # además del tiempo real, se pregunta cada 20 s
LIMITE_DEFECTO = 5


class ErrorFiesta(Exception):
    """Algo que se le puede contar tal cual al usuario."""


# ================================================================ sin Qt

def normalizar_codigo(texto):
    t = "".join(str(texto or "").upper().split()).replace("-", "")
    return t if len(t) == 6 and all(c in ALFABETO for c in t) else ""


def enlace(codigo):
    return f"{SITIO}/fiesta/{codigo}"


def mensaje_de_error(estado, cuerpo):
    """La frase para la persona a partir de la respuesta de la base."""
    d = cuerpo
    if isinstance(cuerpo, (str, bytes)):
        try:
            import json
            d = json.loads(cuerpo)
        except ValueError:
            d = None
    msg = str(d.get("message") or "") if isinstance(d, dict) else ""
    codigo = str(d.get("code") or "") if isinstance(d, dict) else ""
    if codigo == "P0001" and msg:
        return msg
    if codigo == "PGRST202" or "could not find the function" in msg.lower():
        return "La fiesta todavía no está activa en el servidor de Caudal."
    if estado == 429:
        return "Demasiados intentos seguidos. Espera un momento."
    if estado >= 500 or estado == 0:
        return "No pudimos hablar con Caudal. Revisa tu internet y vuelve a probar."
    return "Algo falló. Vuelve a intentarlo."


def llamar(nombre, **parametros):
    """POST /rest/v1/rpc/<nombre>. Devuelve el JSON; lanza ErrorFiesta con una frase."""
    try:
        r = nube._peticion("POST", f"/rest/v1/rpc/{nombre}", json=parametros)
    except nube.ErrorNube as e:
        raise ErrorFiesta(str(e) or mensaje_de_error(0, None)) from e
    if r.status_code >= 400:
        raise ErrorFiesta(mensaje_de_error(r.status_code, r.text))
    if not (r.text or "").strip():
        return None
    try:
        return r.json()
    except ValueError:
        return None


def _n(v, defecto=0):
    try:
        return int(float(v))
    except (TypeError, ValueError):
        return defecto


def _https(u):
    u = u if isinstance(u, str) else ""
    return u if u.startswith("https://") and len(u) <= 500 and not any(c in u for c in ' "\'<>') else ""


def _real(v):
    try:
        return None if v is None else float(v)
    except (TypeError, ValueError):
        return None


def leer_cancion(c):
    return {
        "id": _n(c.get("id")), "video_id": str(c.get("video_id") or ""),
        "titulo": str(c.get("titulo") or "Sin título"), "artista": str(c.get("artista") or ""),
        "miniatura": _https(c.get("miniatura")), "duracion": _n(c.get("duracion")),
        "nombre": str(c.get("nombre") or ""), "votos": _n(c.get("votos")),
        "estado": str(c.get("estado") or "cola"), "de_anfitrion": c.get("de_anfitrion") is True,
        # fiesta_dj.sql: por qué no entró, su puesto en el orden de DJ y el ritmo que mandó quien la pidió
        "motivo": str(c.get("motivo") or ""),
        "puesto": None if c.get("puesto") is None else _n(c.get("puesto")),
        "bpm": _real(c.get("bpm")), "energia": _real(c.get("energia")),
        "camelot": str(c.get("camelot") or ""), "tono_conf": _real(c.get("tono_conf")),
        "mia": c.get("mia") is True, "vote": c.get("vote") is True,
    }


def ritmo_de_cancion(c):
    """El ritmo que trae una canción de la fiesta (o None)."""
    from . import fiesta_dj
    return fiesta_dj.ritmo(c.get("bpm"), c.get("energia"), c.get("camelot"), c.get("tono_conf"))


def ordenar_cola(cola, orden_dj=False):
    """Como sonarán: con orden de DJ, por su puesto (las que no tienen, detrás); luego más
    votos primero y, a igualdad, la que llegó antes. Igual que la base."""
    if orden_dj:
        return sorted(cola, key=lambda c: (c.get("puesto") if c.get("puesto") is not None else 1000000,
                                           -c["votos"], c["id"]))
    return sorted(cola, key=lambda c: (-c["votos"], c["id"]))


def texto_pedido(c):
    """Qué pasó con un pedido, para quien lo hizo."""
    if c.get("estado") == "pendiente":
        return "Esperando que el anfitrión la apruebe"
    if c.get("estado") == "rechazada":
        return "Nadie la aprobó a tiempo" if c.get("motivo") == "caducada" else "El anfitrión no la aprobó"
    return ""


def leer_fiesta(d):
    """Lo que devuelve fiesta_ver, limpio. None si la fiesta no existe."""
    if not isinstance(d, dict):
        return None
    lista = lambda v: [leer_cancion(c) for c in (v if isinstance(v, list) else []) if isinstance(c, dict)]  # noqa: E731
    s = d.get("sonando") if isinstance(d.get("sonando"), dict) else None
    orden_dj = d.get("orden_dj") is True
    return {
        "codigo": str(d.get("codigo") or ""), "nombre": str(d.get("nombre") or "Fiesta"),
        "abierta": d.get("abierta") is not False, "limite": _n(d.get("limite")),
        "version": _n(d.get("version")), "invitados": _n(d.get("invitados")),
        "sonando": None if s is None else {
            "video_id": str(s.get("video_id") or ""), "titulo": str(s.get("titulo") or ""),
            "artista": str(s.get("artista") or ""), "miniatura": _https(s.get("miniatura")),
            "duracion": _n(s.get("duracion")), "pausa": s.get("pausa") is True,
            "fiesta_id": None if s.get("fiesta_id") is None else _n(s.get("fiesta_id")),
            "nombre": str(s.get("nombre") or ""),
        },
        "cola": ordenar_cola(lista(d.get("cola")), orden_dj),
        "sonadas": [c for c in lista(d.get("sonadas")) if c["estado"] == "sonada"],
        # fiesta_dj.sql (si el servidor aún no lo tiene, todo queda apagado)
        "aprobar": d.get("aprobar") is True, "orden_dj": orden_dj,
        "caduca": _n(d.get("caduca")), "caducada": d.get("caducada") is True, "ahora": _n(d.get("ahora")),
        "esperando": _n(d.get("esperando")),
        "pendientes": None if not isinstance(d.get("pendientes"), list) else
        [c for c in lista(d.get("pendientes")) if c["estado"] == "pendiente"],
        "mis_pedidos": lista(d.get("mis_pedidos")), "mias": _n(d.get("mias")), "rechazos": _n(d.get("rechazos")),
    }


def minutos_restantes(f):
    """Minutos que le quedan a la fiesta (None si no se sabe)."""
    if not f or f.get("caduca", 0) <= 0 or f.get("ahora", 0) <= 0:
        return None
    return max(0, (f["caduca"] - f["ahora"]) // 60000)


def pista_de_cancion(c):
    """Una canción de la fiesta como pista del reproductor (con su fiesta_id)."""
    from .catalogo import nueva_pista
    artistas = [{"nombre": c.get("artista"), "id": ""}] if c.get("artista") else []
    p = nueva_pista(c["video_id"], titulo=c.get("titulo") or "", artistas=artistas,
                    duracion=c.get("duracion") or 0, miniatura=c.get("miniatura") or "")
    p["fiesta_id"] = c.get("id")
    if c.get("nombre"):
        p["fiesta_nombre"] = c["nombre"]
    return p


def pista_para_sonando(pista, pos_ms=0, pausa=False):
    """Lo que se manda a fiesta_sonando (None = no suena nada)."""
    if not pista:
        return None
    d = {
        "video_id": str(pista.get("video_id") or ""),
        "titulo": str(pista.get("titulo") or "")[:200],
        "artista": str(pista.get("artista") or "")[:200],
        "miniatura": _https(pista.get("miniatura")),
        "duracion": max(0, _n(pista.get("duracion"))),
        "pos_ms": max(0, int(pos_ms or 0)),
        "pausa": bool(pausa),
    }
    if pista.get("fiesta_id") is not None:
        d["fiesta_id"] = pista.get("fiesta_id")
    return d


def hay_pendiente(proximas):
    """¿Ya hay una canción de la fiesta esperando en la cola del reproductor?"""
    return any(isinstance(p, dict) and p.get("fiesta_id") is not None for p in (proximas or []))


def debe_tomar(hay_actual, estado, restante_s, pendiente):
    """¿Toca pedir la siguiente canción de la fiesta?

    Sí cuando no suena nada, o cuando a la canción actual le quedan UMBRAL_S
    segundos o menos; nunca si ya hay una de la fiesta esperando, ni en pausa."""
    if pendiente:
        return False
    if not hay_actual or estado == "parado":
        return True
    if estado == "pausa":
        return False
    return restante_s is not None and restante_s <= UMBRAL_S


def nuevo_id():
    return "".join(random.SystemRandom().choice(ALFABETO) for _ in range(12))


# las llamadas de la base, una por una
def crear(nombre="", limite=LIMITE_DEFECTO):
    d = llamar("fiesta_crear", p_nombre=nombre or None, p_limite=int(limite))
    if not isinstance(d, dict) or not d.get("codigo") or not d.get("clave"):
        raise ErrorFiesta("No se pudo crear la fiesta. Vuelve a intentarlo.")
    return str(d["codigo"]), str(d["clave"])


def ver(codigo):
    return leer_fiesta(llamar("fiesta_ver", p_codigo=codigo))


def quitar(codigo, clave, cancion_id):
    return leer_fiesta(llamar("fiesta_quitar", p_codigo=codigo, p_clave=clave, p_cancion=int(cancion_id)))


def poner_limite(codigo, clave, limite):
    return leer_fiesta(llamar("fiesta_limite", p_codigo=codigo, p_clave=clave, p_limite=int(limite)))


def cerrar(codigo, clave):
    return leer_fiesta(llamar("fiesta_cerrar", p_codigo=codigo, p_clave=clave))


def tomar(codigo, clave):
    d = llamar("fiesta_tomar", p_codigo=codigo, p_clave=clave)
    return leer_cancion(d) if isinstance(d, dict) else None


def sonando(codigo, clave, datos):
    return leer_fiesta(llamar("fiesta_sonando", p_codigo=codigo, p_clave=clave, p_pista=datos))


# fiesta_dj.sql: aprobar pedidos, orden de DJ y caducidad
def ver_anfitrion(codigo, clave):
    return leer_fiesta(llamar("fiesta_ver_anfitrion", p_codigo=codigo, p_clave=clave))


def ajustes(codigo, clave, aprobar=None, orden_dj=None):
    return leer_fiesta(llamar("fiesta_ajustes", p_codigo=codigo, p_clave=clave,
                              p_aprobar=aprobar, p_orden_dj=orden_dj))


def decidir(codigo, clave, cancion_id, aprobar):
    return leer_fiesta(llamar("fiesta_decidir", p_codigo=codigo, p_clave=clave,
                              p_cancion=int(cancion_id), p_aprobar=bool(aprobar)))


def aprobar_todos(codigo, clave):
    return leer_fiesta(llamar("fiesta_aprobar_todos", p_codigo=codigo, p_clave=clave))


def poner_orden(codigo, clave, ids):
    return leer_fiesta(llamar("fiesta_orden", p_codigo=codigo, p_clave=clave, p_ids=[int(i) for i in ids]))


def alargar(codigo, clave):
    return leer_fiesta(llamar("fiesta_alargar", p_codigo=codigo, p_clave=clave))


# el invitado (unirse desde esta PC a la fiesta de un amigo), como la web /fiesta
def nuevo_token():
    abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    return "".join(random.SystemRandom().choice(abc) for _ in range(32))


def token_valido(t):
    import re
    return isinstance(t, str) and re.fullmatch(r"[A-Za-z0-9_-]{16,64}", t) is not None


def codigo_de_texto(texto):
    """Código escrito o el enlace entero (…/fiesta/ABC234) → «ABC234», o ''."""
    import re
    t = str(texto or "").strip()
    m = re.search(r"/fiesta/([^/?#\s]+)", t, re.IGNORECASE)
    if m:
        t = m.group(1)
    return normalizar_codigo(t)


def pista_para_pedir(pista, an=None):
    """Lo que se manda al pedir: lo de siempre y, si se sabe, su ritmo."""
    from . import armonia, fiesta_dj
    d = {
        "video_id": str(pista.get("video_id") or ""), "titulo": str(pista.get("titulo") or ""),
        "artista": str(pista.get("artista") or ""), "miniatura": str(pista.get("miniatura") or ""),
        "duracion": max(0, _n(pista.get("duracion"))),
    }
    r = fiesta_dj.ritmo(*(an.get(k) for k in ("bpm", "energia", "camelot", "tono_conf"))) if isinstance(an, dict) else None
    if r is not None:
        d["bpm"] = round(r["bpm"], 2)
        d["energia"] = round(r["energia"], 3)
        tono = armonia.tono_fiable(r)
        if tono:
            d["camelot"] = tono
            d["tono_conf"] = round(r["tono_conf"], 3)
    return d


def quedan_por_pedir(f):
    """Cuántas puede pedir todavía (None = sin límite)."""
    if not f or not f.get("abierta"):
        return 0
    if f.get("limite", 0) <= 0:
        return None
    return max(0, f["limite"] - f.get("mias", 0))


def texto_quedan(f):
    if not f or not f.get("abierta"):
        return ""
    if f.get("rechazos", 0) >= 3:
        return "El anfitrión no aprobó 3 de tus pedidos: ahora solo puedes votar."
    q = quedan_por_pedir(f)
    if q is None:
        return "Puedes pedir todas las que quieras."
    if q == 0:
        return ("Ya pediste tu canción. Ahora toca votar." if f["limite"] == 1
                else f"Ya pediste tus {f['limite']} canciones. Ahora toca votar.")
    return "Te queda 1 canción por pedir." if q == 1 else f"Te quedan {q} canciones por pedir."


def ya_pedida(f, video_id):
    if not f:
        return False
    s = f.get("sonando") or {}
    return (any(c["video_id"] == video_id for c in f.get("cola", []))
            or any(c["video_id"] == video_id and c["estado"] == "pendiente" for c in f.get("mis_pedidos", []))
            or s.get("video_id") == video_id
            or any(c["video_id"] == video_id for c in f.get("sonadas", [])))


def entrar(codigo, token, nombre=""):
    return leer_fiesta(llamar("fiesta_entrar", p_codigo=codigo, p_invitado=token, p_nombre=(nombre or "").strip()))


def ver_invitado(codigo, token):
    return leer_fiesta(llamar("fiesta_ver", p_codigo=codigo, p_invitado=token))


def pedir(codigo, token, pista, nombre="", an=None):
    return leer_fiesta(llamar("fiesta_anadir", p_codigo=codigo, p_invitado=token,
                              p_pista=pista_para_pedir(pista, an), p_nombre=(nombre or "").strip()))


def votar(codigo, token, cancion_id, voto):
    return leer_fiesta(llamar("fiesta_votar", p_codigo=codigo, p_invitado=token,
                              p_cancion=int(cancion_id), p_voto=bool(voto)))


# ================================================================ con Qt

try:
    from PySide6.QtCore import QObject, QTimer, Signal, Slot
except ImportError:  # pragma: no cover
    QObject = object


if QObject is not object:

    class _Puente(QObject):
        """Lleva funciones del hilo del websocket al de la interfaz."""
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

    class ControlFiesta(QObject):
        """La fiesta abierta en esta PC (una a la vez) atada al reproductor."""
        cambio = Signal()          # llegó un estado nuevo de la fiesta (o se abrió/cerró)
        error = Signal(str)
        aviso = Signal(str)

        def __init__(self, ctx, padre=None, api=None, en_fondo=None, ritmos=None):
            super().__init__(padre)
            self.ctx = ctx
            self.r = getattr(ctx, "reproductor", None)
            # `api`, `en_fondo` y `ritmos` se cambian en las pruebas
            self.api = api or {"crear": crear, "ver": ver, "quitar": quitar, "limite": poner_limite,
                               "cerrar": cerrar, "tomar": tomar, "sonando": sonando,
                               "ver_anfitrion": ver_anfitrion, "ajustes": ajustes, "decidir": decidir,
                               "aprobar_todos": aprobar_todos, "orden": poner_orden, "alargar": alargar}
            # los ritmos que ya midió esta PC: {clave de canción: análisis}
            self._cargar_ritmos = ritmos if ritmos is not None else self._ritmos_de_la_coleccion
            self.ritmos = {}
            self.sin_funciones_dj = "ver_anfitrion" not in self.api
            self._ultimo_orden = ""
            self._ordenando = False
            self._vueltas = 0
            if en_fondo is None:
                from .hilos import en_segundo_plano
                en_fondo = lambda f, *a, ok=None, error=None: en_segundo_plano(  # noqa: E731
                    f, *a, ok=ok, error=error, dueno=self, urgente=True)
            self._en_fondo = en_fondo
            self.codigo = None
            self.clave = None
            self.fiesta = None
            self.auto = True
            self.creando = False
            self._tomando = False
            self._ultimo_tomar = 0.0
            self._posicion = 0.0
            self._duracion = 0.0
            self._canal = None
            self._puente = _Puente(self)
            self._consulta = QTimer(self)
            self._consulta.setInterval(CONSULTA_MS)
            self._consulta.timeout.connect(self.refrescar)
            self._tic = QTimer(self)
            self._tic.setInterval(1000)
            self._tic.timeout.connect(self.revisar)
            self._aviso_sonando = QTimer(self)
            self._aviso_sonando.setSingleShot(True)
            self._aviso_sonando.setInterval(400)
            self._aviso_sonando.timeout.connect(self._mandar_sonando)
            self._orden_pendiente = QTimer(self)
            self._orden_pendiente.setSingleShot(True)
            self._orden_pendiente.setInterval(800)
            self._orden_pendiente.timeout.connect(self._mandar_orden_calculado)
            self._atado = False

        # ------------------------------------------------------------ ritmo y orden de DJ
        def _ritmos_de_la_coleccion(self):
            col = getattr(self.ctx, "coleccion", None)
            if col is None:
                return {}
            from . import analisis_audio
            return analisis_audio.leer_cache(col) or {}

        def recargar_ritmos(self):
            try:
                self.ritmos = self._cargar_ritmos() or {}
            except Exception:  # noqa: BLE001 - sin ritmos se ordena por votos
                self.ritmos = {}

        def _ritmo_guardado(self, clave):
            from . import fiesta_dj
            a = self.ritmos.get(clave) if clave else None
            if not isinstance(a, dict):
                return None
            return fiesta_dj.ritmo(a.get("bpm"), a.get("energia"), a.get("camelot"), a.get("tono_conf"))

        def ritmo_de(self, c):
            """Lo que midió esta PC de la canción o, si no, lo que mandó quien la pidió."""
            return self._ritmo_guardado("yt:" + str(c.get("video_id") or "")) or \
                self._ritmo_guardado(str(c.get("video_id") or "")) or ritmo_de_cancion(c)

        def ritmo_actual(self):
            p = getattr(self.r, "actual", None) if self.r is not None else None
            if not p:
                return None
            r = self._ritmo_guardado(str(p.get("clave") or "")) or self._ritmo_guardado(str(p.get("video_id") or ""))
            if r is not None:
                return r
            fid = p.get("fiesta_id")
            for c in (self.fiesta or {}).get("sonadas", []) + (self.fiesta or {}).get("cola", []):
                if c["id"] == fid:
                    return ritmo_de_cancion(c)
            return None

        def orden_calculado(self):
            from . import fiesta_dj
            f = self.fiesta or {}
            return fiesta_dj.orden([(c["id"], c["votos"], self.ritmo_de(c)) for c in f.get("cola", [])],
                                   self.ritmo_actual())

        def _revisar_orden(self):
            f = self.fiesta
            if not f or not f.get("orden_dj") or not self.abierta or self.sin_funciones_dj or len(f["cola"]) < 2:
                return
            clave = ",".join(map(str, self.orden_calculado()))
            if clave == ",".join(str(c["id"]) for c in f["cola"]) or clave == self._ultimo_orden:
                return
            self._orden_pendiente.start()

        def _mandar_orden_calculado(self):
            if self._ordenando or not self.abierta:
                return
            orden = self.orden_calculado()
            self._ultimo_orden = ",".join(map(str, orden))
            self._ordenando = True

            def fin(res):
                self._ordenando = False
                self._aplicar(res)

            def mal(e):
                self._ordenando = False
            self._en_fondo(self.api["orden"], self.codigo, self.clave, orden, ok=fin, error=mal)

        # ------------------------------------------------------------ estado
        @property
        def abierta(self):
            return bool(self.codigo and self.fiesta and self.fiesta["abierta"])

        @property
        def enlace(self):
            return enlace(self.codigo) if self.codigo else ""

        def _llamar(self, que, *args, ok=None, avisar_error=True):
            def bien(res):
                if ok:
                    ok(res)

            def mal(e):
                if avisar_error:
                    self.error.emit(str(e) if isinstance(e, ErrorFiesta) else
                                    "No pudimos hablar con Caudal. Revisa tu internet y vuelve a probar.")
            self._en_fondo(self.api[que], *args, ok=bien, error=mal)

        def _aplicar(self, f):
            if f is None:
                return
            if self.fiesta and f["version"] < self.fiesta["version"] and f["abierta"]:
                return                       # respuesta vieja
            self.fiesta = f
            if not f["abierta"] and not f.get("caducada"):
                self._parar()
            self.cambio.emit()
            self.revisar()
            self._revisar_orden()

        # ------------------------------------------------------------ abrir y cerrar
        def crear(self, nombre="", limite=LIMITE_DEFECTO, aprobar=False, orden_dj=False):
            if self.creando:
                return
            self.creando = True
            self.cambio.emit()

            def listo(res):
                self.creando = False
                self.codigo, self.clave = res
                self.fiesta = leer_fiesta({"codigo": self.codigo, "nombre": (nombre or "").strip() or "Fiesta",
                                           "abierta": True, "limite": int(limite)})
                self.recargar_ritmos()
                self._empezar()
                self.cambio.emit()
                if (aprobar or orden_dj) and not self.sin_funciones_dj:
                    self.ajustar(aprobar=True if aprobar else None, orden_dj=True if orden_dj else None)
                else:
                    self.refrescar()

            def fallo(e):
                self.creando = False
                self.cambio.emit()
                self.error.emit(str(e) if isinstance(e, ErrorFiesta) else "No se pudo crear la fiesta.")
            self._en_fondo(self.api["crear"], nombre, int(limite), ok=listo, error=fallo)

        def _empezar(self):
            self._consulta.start()
            self._tic.start()
            if self.r is not None and not self._atado:
                self._atado = True
                for senal, f in self._senales():
                    senal.connect(f)
            self._abrir_canal()
            self._avisar_sonando()

        def _senales(self):
            r = self.r
            lista = []
            for nombre, f in (("pista_cambio", self._al_pista), ("estado_cambio", self._al_estado),
                              ("posicion_cambio", self._al_posicion), ("duracion_cambio", self._al_duracion)):
                s = getattr(r, nombre, None)
                if s is not None:
                    lista.append((s, f))
            return lista

        def _abrir_canal(self):
            try:
                from .juntos import CanalRealtime
            except Exception:  # noqa: BLE001 - sin tiempo real sigue la consulta cada 20 s
                return
            try:
                self._canal = CanalRealtime(f"realtime:fiesta-{self.codigo}", nuevo_id(),
                                            al_mensaje=self._al_mensaje,
                                            despachar=self._puente.llega.emit)
                self._canal.abrir()
            except Exception:  # noqa: BLE001
                self._canal = None

        def _al_mensaje(self, evento, datos):
            if evento != "cambio":
                return
            v = _n((datos or {}).get("version"))
            if not self.fiesta or v > self.fiesta["version"]:
                self.refrescar()

        def _parar(self):
            self._consulta.stop()
            self._tic.stop()
            self._orden_pendiente.stop()
            if self._canal is not None:
                try:
                    self._canal.cerrar()
                except Exception:  # noqa: BLE001
                    pass
                self._canal = None
            if self._atado:
                self._atado = False
                for senal, f in self._senales():
                    try:
                        senal.disconnect(f)
                    except (RuntimeError, TypeError):
                        pass

        def cerrar(self):
            if not self.codigo:
                return
            self._llamar("cerrar", self.codigo, self.clave, ok=self._aplicar)

        def olvidar(self):
            """Deja la fiesta (ya cerrada) para poder abrir otra."""
            self._parar()
            self.codigo = self.clave = self.fiesta = None
            self.cambio.emit()

        # ------------------------------------------------------------ anfitrión
        def refrescar(self):
            if not self.codigo:
                return
            self._vueltas += 1
            if self._vueltas % 3 == 0:
                self.recargar_ritmos()
            if self.sin_funciones_dj:
                self._llamar("ver", self.codigo, ok=self._aplicar, avisar_error=False)
                return

            def mal(e):
                if isinstance(e, ErrorFiesta) and "todavía no está activa" in str(e):
                    self.sin_funciones_dj = True      # servidor sin fiesta_dj.sql: como antes
                    self.cambio.emit()
                    self._llamar("ver", self.codigo, ok=self._aplicar, avisar_error=False)
            self._en_fondo(self.api["ver_anfitrion"], self.codigo, self.clave, ok=self._aplicar, error=mal)

        def ajustar(self, aprobar=None, orden_dj=None):
            """Enciende o apaga «aprobar pedidos» y el «orden de DJ» (None = no se toca)."""
            if self.sin_funciones_dj:
                self.error.emit("Esto todavía no está activo en el servidor de Caudal.")
                return
            self._ultimo_orden = ""
            self._llamar("ajustes", self.codigo, self.clave, aprobar, orden_dj, ok=self._aplicar)

        def decidir(self, cancion_id, aprobar):
            if self.fiesta and self.fiesta.get("pendientes"):
                self.fiesta = dict(self.fiesta, pendientes=[c for c in self.fiesta["pendientes"] if c["id"] != cancion_id])
                self.cambio.emit()
            self._llamar("decidir", self.codigo, self.clave, cancion_id, bool(aprobar), ok=self._aplicar)

        def aprobar_todos(self):
            self._llamar("aprobar_todos", self.codigo, self.clave, ok=self._aplicar)

        def alargar(self):
            self._llamar("alargar", self.codigo, self.clave, ok=self._aplicar)

        def quitar(self, cancion_id):
            if self.fiesta:
                self.fiesta = dict(self.fiesta, cola=[c for c in self.fiesta["cola"] if c["id"] != cancion_id])
                self.cambio.emit()
            self._llamar("quitar", self.codigo, self.clave, cancion_id, ok=self._aplicar)

        def poner_limite(self, limite):
            if self.fiesta and self.fiesta["limite"] == int(limite):
                return
            self._llamar("limite", self.codigo, self.clave, int(limite), ok=self._aplicar)

        def poner_auto(self, si):
            self.auto = bool(si)
            self.revisar()

        def poner_ahora(self, cancion):
            """Suena ya esta canción de la cola (sale de la cola al avisar qué suena)."""
            if self.r is None:
                return
            self.r.reproducir_pista(pista_de_cancion(cancion), con_radio=False)

        # ------------------------------------------------------------ reproductor
        def _al_pista(self, *_):
            self._posicion = 0.0
            self._avisar_sonando()
            self._revisar_orden()             # el orden de DJ parte de lo que suena

        def _al_estado(self, *_):
            self._avisar_sonando()
            self.revisar()

        def _al_posicion(self, s):
            self._posicion = float(s or 0)

        def _al_duracion(self, s):
            self._duracion = float(s or 0)

        def _avisar_sonando(self):
            if self.abierta:
                self._aviso_sonando.start()

        def _mandar_sonando(self):
            if not self.abierta or self.r is None:
                return
            p = getattr(self.r, "actual", None)
            estado = getattr(self.r, "estado", "parado")
            datos = None if (p is None or estado == "parado") else pista_para_sonando(
                p, int(self._posicion * 1000), estado == "pausa")
            self._llamar("sonando", self.codigo, self.clave, datos, ok=self._aplicar, avisar_error=False)

        def restante(self):
            dur = self._duracion or float((getattr(self.r, "actual", None) or {}).get("duracion") or 0)
            if dur <= 0:
                return None
            return max(0.0, dur - self._posicion)

        def revisar(self):
            """Cada segundo (y en cada cambio): ¿hay que poner la siguiente de la fiesta?"""
            if not (self.auto and self.abierta and self.r is not None) or self._tomando:
                return
            if not self.fiesta["cola"] or time.monotonic() - self._ultimo_tomar < 3:
                return
            if not debe_tomar(getattr(self.r, "actual", None) is not None, getattr(self.r, "estado", "parado"),
                              self.restante(), hay_pendiente(getattr(self.r, "proximas", []))):
                return
            self._tomando = True
            self._ultimo_tomar = time.monotonic()

            def listo(c):
                self._tomando = False
                if c and c.get("video_id"):
                    self._poner(c)
                self.refrescar()

            def fallo(_e):
                self._tomando = False
            self._en_fondo(self.api["tomar"], self.codigo, self.clave, ok=listo, error=fallo)

        def _poner(self, c):
            pista = pista_de_cancion(c)
            if getattr(self.r, "actual", None) is None or getattr(self.r, "estado", "parado") == "parado":
                self.r.reproducir_lista([pista], 0, {"tipo": "cola", "id": "", "titulo": "Fiesta"})
            else:
                self.r.reproducir_despues([pista])
            quien = f" (la pidió {c['nombre']})" if c.get("nombre") else ""
            self.aviso.emit(f"De la fiesta: «{c['titulo']}»{quien}")

    def control(ctx):
        """El ControlFiesta de la app (uno solo)."""
        c = getattr(ctx, "_control_fiesta", None)
        if c is None:
            c = ControlFiesta(ctx, ctx if isinstance(ctx, QObject) else None)
            ctx._control_fiesta = c
            aviso = getattr(ctx, "aviso", None)
            if aviso is not None:
                c.aviso.connect(aviso.emit)
        return c
