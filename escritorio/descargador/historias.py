# -*- coding: utf-8 -*-
"""Historias musicales de 24 horas (supabase/historias.sql), capa de datos.

Igual que app/lib/nucleo/historias.dart: cada historia es una canción del buscador + el segundo donde
empieza su fragmento (15 s) + la letra de ese tramo + un texto y un emoji opcionales + un estilo de
colores. No se sube ningún video: el servidor guarda solo esos datos y cada equipo la reproduce en
vivo (el audio con el reproductor de siempre y la letra animada encima).

Las reglas de quién la ve son las de las notas (perfil_social.sql): amigos y, si el perfil es público
y es mayor de edad, cualquiera con sesión; nunca con bloqueo. El servidor manda; aquí solo se pregunta
y se convierte en diccionarios tolerantes (un campo raro no rompe nada). Si la base todavía no tiene el
archivo aplicado, las lecturas devuelven None o vacío y las pantallas siguen como siempre.

Además, el orden en que se ven (`Secuencia`) y el sonido del fragmento (`SonadorHistorias`: pausa lo
que suena al abrir y lo devuelve al cerrar). No toca la interfaz.
"""

import re

from . import perfil_social as PS
from .nube import ErrorNube, SinConexion

# ============================================================ listas curadas
# Las mismas que el servidor (historia_emojis, historia_estilos) y la app.
EMOJIS = ["💖", "🔥", "😍", "😂", "😮", "😢", "🙌", "🎶", "✨", "🌙", "🥳", "💫", "🎧", "💜", "😎", "🌈"]
REACCIONES = ["💖", "🔥", "😍", "😂", "😮", "😢", "🙌", "🎶"]
ESTILOS = ["portada", "aurora", "atardecer", "sakura", "oceano", "bosque", "medianoche",
           # los diseños con dibujo propio (supabase/disenos_historias_notas.sql)
           "vinilo", "neon", "cristal", "polaroid", "ecualizador", "cassette", "minimal", "holograma", "revista", "ondas"]

# los que tienen dibujo propio (el visor les pone su adorno encima de los colores)
ESTILOS_DISENO = ESTILOS[7:]

NOMBRES_ESTILO = {"portada": "Carátula", "aurora": "Aurora", "atardecer": "Atardecer", "sakura": "Sakura",
                  "oceano": "Océano", "bosque": "Bosque", "medianoche": "Medianoche",
                  "vinilo": "Vinilo", "neon": "Neón", "cristal": "Cristal", "polaroid": "Polaroid",
                  "ecualizador": "Ecualizador", "cassette": "Cassette", "minimal": "Minimal", "holograma": "Holograma",
                  "revista": "Revista", "ondas": "Ondas"}

# los colores de cada estilo: (fondo arriba, fondo abajo, acento). «portada» sale de la carátula.
COLORES_ESTILO = {
    "aurora": ("#0F2A3D", "#3B1E54", "#7CFFB2"),
    "atardecer": ("#4A1530", "#C2410C", "#FFC857"),
    "sakura": ("#4A1D3A", "#8E3B6B", "#FFB3D1"),
    "oceano": ("#0B1E3F", "#0E5A8A", "#4DA8FF"),
    "bosque": ("#0E2A1F", "#245C3A", "#7CFFB2"),
    "medianoche": ("#0B0D1E", "#2A1F5C", "#A78BFA"),
    # los diseños nuevos: en la app usan los colores de la carátula; aquí, unos fijos de su mismo aire
    "vinilo": ("#1C1612", "#0B0908", "#FFC56B"),
    "neon": ("#07060D", "#151024", "#3DF5FF"),
    "cristal": ("#2B3A5C", "#4A3570", "#D7F3FF"),
    "polaroid": ("#B98A5E", "#7D5331", "#FFE57A"),
    "ecualizador": ("#05060A", "#0F2230", "#22D3EE"),
    "cassette": ("#2A2440", "#14101C", "#FF8A3D"),
    "minimal": ("#1B1C20", "#111215", "#F5F5F2"),
    "holograma": ("#2B1E5A", "#0E1838", "#B8A4FF"),
    "revista": ("#3A2220", "#120C0B", "#FFC857"),
    "ondas": ("#0E2238", "#060F1C", "#7CFFB2"),
}

# Los diseños exclusivos de donadores (supabase/disenos_donador.sql y disenos_donador_2.sql). En la app son
# escenas sobrias; aquí se ven con sus colores. El escritorio no los ofrece al crear (no tiene sus dibujos),
# pero los muestra.
ESTILOS_EXCLUSIVOS = ["aurora_boreal", "cosmos", "fuego_liquido", "disco_oro", "lluvia_neon", "prisma",
                      "duotono", "papel", "marmol", "grano", "seda", "crepusculo"]
NOMBRES_EXCLUSIVOS = {"aurora_boreal": "Aurora boreal", "cosmos": "Galaxia", "fuego_liquido": "Fuego líquido",
                      "disco_oro": "Disco de oro", "lluvia_neon": "Lluvia de neón", "prisma": "Cristal prisma",
                      "duotono": "Duotono", "papel": "Papel", "marmol": "Mármol", "grano": "Grano de película",
                      "seda": "Seda", "crepusculo": "Crepúsculo"}
COLORES_EXCLUSIVOS = {
    "aurora_boreal": ("#0A1A30", "#05201A", "#6FE8B8"),
    "cosmos": ("#170C33", "#07041A", "#C3A6FF"),
    "fuego_liquido": ("#3A0F08", "#1A0705", "#FF9A4D"),
    "disco_oro": ("#1F180E", "#0D0A06", "#D4AF6A"),
    "lluvia_neon": ("#16133A", "#0A0C18", "#FF7EB6"),
    "prisma": ("#1A1D28", "#0F1117", "#B8C7FF"),
    # los seis segundos, más quietos. En la app el papel es claro con letra en tinta; aquí la letra siempre
    # es blanca, así que se ve como papel de tinta (oscuro) para que se lea.
    "duotono": ("#1C2A66", "#1C2A66", "#FF8F70"),
    "papel": ("#2B2925", "#1D1B18", "#E8E2D4"),
    "marmol": ("#1B1B1E", "#0E0E10", "#C9A55C"),
    "grano": ("#1E1A16", "#100E0C", "#E8B866"),
    "seda": ("#341634", "#170B1C", "#E7A1B0"),
    "crepusculo": ("#2B2350", "#EFA683", "#FFC9A3"),
}
# si el servidor viejo no los conoce, o para dibujar el adorno: su pariente de siempre
RESPALDO_EXCLUSIVO = {"aurora_boreal": "aurora", "cosmos": "medianoche", "fuego_liquido": "atardecer",
                      "disco_oro": "vinilo", "lluvia_neon": "neon", "prisma": "holograma",
                      "duotono": "portada", "papel": "minimal", "marmol": "medianoche", "grano": "vinilo",
                      "seda": "sakura", "crepusculo": "atardecer"}


def nombre_estilo(v):
    return NOMBRES_ESTILO.get(v) or NOMBRES_EXCLUSIVOS.get(v) or NOMBRES_ESTILO["portada"]


LARGO = 15             # segundos que dura el fragmento
MAX_LARGO = 60         # las del teléfono pueden durar 5, 10, 15, 30 o 60 s
MAX_TEXTO = 80
MAX_LINEAS = 12
MAX_INICIO = 600
MAX_RESPUESTA = 300
TOPE_ACTIVAS = 10      # historias activas a la vez (el servidor manda igual)
CLAVE_RESPUESTA = "historia"


def _s(v, defecto=""):
    return defecto if v is None else str(v)


def _i(v, defecto=0):
    if isinstance(v, bool):
        return defecto
    if isinstance(v, (int, float)):
        return int(v)
    try:
        return int(str(v).strip())
    except (TypeError, ValueError):
        return defecto


def _b(v, defecto=False):
    if isinstance(v, bool):
        return v
    if v is None:
        return defecto
    return str(v) == "true"


def _mapa(v):
    return dict(v) if isinstance(v, dict) else None


def _entre(v, a, b):
    return max(a, min(b, v))


def estilo_valido(v):
    """Uno desconocido (de una app más nueva) cae a la carátula; los exclusivos se respetan."""
    t = _s(v).strip().lower()
    return t if t in ESTILOS or t in ESTILOS_EXCLUSIVOS else ESTILOS[0]


def emoji_valido(v):
    t = _s(v).strip()
    return t if t in EMOJIS else None


def limpiar_texto(t):
    return re.sub(r"\s+", " ", _s(t)).strip()[:MAX_TEXTO].rstrip()


def limpiar_respuesta(t):
    limpio = re.sub(r"\n{3,}", "\n\n", _s(t).replace("\r", "")).strip()
    return limpio[:MAX_RESPUESTA].rstrip()


# ============================================================ la letra del tramo
def letra_del_tramo(lineas, inicio, largo=LARGO):
    """Las líneas de la letra ([(ms, texto)], tiempos de la canción) que caen en el fragmento, con el
    tiempo contado desde su inicio. La línea que ya se cantaba al empezar (si empezó hace menos de 8 s)
    entra en 0. Como mucho MAX_LINEAS; sin líneas vacías."""
    desde = int(inicio) * 1000
    hasta = desde + int(largo) * 1000
    orden = []
    for x in lineas or []:
        try:
            ms, t = int(x[0]), re.sub(r"\s+", " ", str(x[1])).strip()
        except (TypeError, ValueError, IndexError):
            continue
        if t:
            orden.append((ms, t))
    orden.sort(key=lambda l: l[0])
    res = []
    previas = [l for l in orden if l[0] <= desde and desde - l[0] < 8000]
    if previas:
        res.append((0, previas[-1][1]))
    res += [(ms - desde, t) for ms, t in orden if desde < ms < hasta]
    return [(ms, t[:120].rstrip()) for ms, t in res[:MAX_LINEAS]]


def linea_activa(letra, ms):
    """La línea que toca a los `ms` del fragmento (-1 si todavía no empieza ninguna)."""
    i = -1
    for k, (t, _x) in enumerate(letra or []):
        if t <= ms:
            i = k
        else:
            break
    return i


def inicio_sugerido(duracion, lineas):
    """Cerca del estribillo (un tercio de la canción), pegado a una línea de la letra si hay una cerca,
    sin pasarse del final ni de los 10 minutos."""
    duracion = int(duracion or 0)
    if duracion <= 20:
        return 0
    tope = _entre(duracion - LARGO, 0, MAX_INICIO)
    objetivo = round(duracion / 3)
    cercanas = [ms // 1000 for ms, _t in (lineas or []) if abs(ms // 1000 - objetivo) <= 12]
    if cercanas:
        objetivo = min(cercanas, key=lambda s: abs(s - objetivo))
    return _entre(objetivo, 0, tope)


# ============================================================ modelos (diccionarios limpios)
def historia_limpia(v, ahora=None):
    """Una historia; None si no sirve (sin id o sin canción)."""
    m = _mapa(v)
    if m is None or _i(m.get("id")) <= 0:
        return None
    c = PS.cancion_limpia(m.get("cancion"))
    if c is None:
        return None
    largo = _entre(_i(m.get("largo"), LARGO), 5, MAX_LARGO)
    letra = []
    for x in m.get("letra") if isinstance(m.get("letra"), list) else []:
        if isinstance(x, (list, tuple)) and len(x) >= 2 and _s(x[1]).strip():
            letra.append((_entre(_i(x[0]), 0, largo * 1000), _s(x[1]).strip()))
    letra.sort(key=lambda l: l[0])
    mia = _b(m.get("es_mia"))
    return {"id": _i(m.get("id")), "cancion": c, "inicio": _entre(_i(m.get("inicio")), 0, MAX_INICIO),
            "largo": largo, "texto": _s(m.get("texto"))[:MAX_TEXTO], "emoji": emoji_valido(m.get("emoji")),
            "estilo": estilo_valido(m.get("estilo")), "letra": letra,
            "creado": PS.fecha(m.get("creado")), "vence": PS.fecha(m.get("vence")),
            "es_mia": mia, "vista": _b(m.get("vista")) or mia,
            "vistas": _i(m.get("vistas")) if "vistas" in m else None,
            "etiquetas": PS.etiquetas_limpias(m.get("etiquetas"))}


def caducada(h, ahora=None):
    v = (h or {}).get("vence")
    return v is not None and v <= (ahora or PS._ahora())


def horas_restantes(h, ahora=None):
    return PS.horas_restantes(h, ahora)


def grupo_limpio(v, ahora=None):
    """Las historias vigentes de una persona: {persona, user_id, es_mio, historias}. None si no sirve."""
    m = _mapa(v)
    p = PS.persona_breve(m)
    if m is None or p is None:
        return None
    hs = []
    for x in m.get("historias") if isinstance(m.get("historias"), list) else []:
        h = historia_limpia(x)
        if h is not None and not caducada(h, ahora):
            hs.append(h)
    return {"persona": p, "user_id": _s(m.get("user_id")), "es_mio": _b(m.get("es_mio")), "historias": hs}


def sin_ver(g):
    return sum(1 for h in (g or {}).get("historias") or [] if not h["vista"])


def hay_sin_ver(g):
    return sin_ver(g) > 0


def primera_sin_ver(g):
    for i, h in enumerate((g or {}).get("historias") or []):
        if not h["vista"]:
            return i
    return 0


def vistas_limpias(v):
    """Quién vio una historia mía: {total, personas: [(persona, fecha)], sin_nombre}. None si no sirve."""
    m = _mapa(v)
    if m is None:
        return None
    personas = []
    for x in m.get("personas") if isinstance(m.get("personas"), list) else []:
        p = PS.persona_breve(x)
        if p is not None:
            personas.append((p, PS.fecha(x.get("creado"))))
    return {"total": max(0, _i(m.get("total"))), "personas": personas, "sin_nombre": max(0, _i(m.get("sin_nombre")))}


def resumen_vistas(v):
    total = (v or {}).get("total", 0)
    if total <= 0:
        return "Nadie la ha visto todavía"
    return "La vio 1 persona" if total == 1 else f"La vieron {total} personas"


def nota_sin_nombre(v):
    n = (v or {}).get("sin_nombre", 0)
    if n <= 0:
        return ""
    if n == 1:
        return "Y 1 persona más que no sale con nombre (no es tu amiga o esconde sus visitas)."
    return f"Y {n} personas más que no salen con nombre (no son tus amigos o esconden sus visitas)."


# ---- la respuesta que llega por el chat (la tarjeta de la canción lleva la clave «historia»)
def es_respuesta(pista):
    return isinstance(pista, dict) and isinstance(pista.get(CLAVE_RESPUESTA), dict)


def texto_respuesta(pista):
    return _s(((pista or {}).get(CLAVE_RESPUESTA) or {}).get("texto"))


def pista_sin_respuesta(pista):
    return {k: v for k, v in (pista or {}).items() if k != CLAVE_RESPUESTA}


# ============================================================ el orden en que se ven
class Secuencia:
    """Por dónde va el visor: qué persona (`grupo`) y qué historia suya (`indice`). Al acabar las de
    una persona pasa a la siguiente; al acabar todas, `siguiente()` devuelve False (se cierra)."""

    def __init__(self, grupos, grupo=0, indice=None):
        originales = list(grupos or [])
        self.grupos = [dict(g, historias=list(g["historias"])) for g in originales if g and g.get("historias")]
        self.grupo = 0
        self.indice = 0
        if not self.grupos:
            return
        pedido = originales[_entre(int(grupo), 0, len(originales) - 1)] if originales else None
        gi = next((k for k, g in enumerate(self.grupos) if pedido is not None
                   and g["persona"]["usuario"] == (pedido.get("persona") or {}).get("usuario")), 0)
        self.grupo = gi
        n = len(self.grupos[gi]["historias"])
        self.indice = _entre(primera_sin_ver(self.grupos[gi]) if indice is None else int(indice), 0, n - 1)

    @property
    def vacia(self):
        return not self.grupos

    @property
    def actual_grupo(self):
        return self.grupos[self.grupo]

    @property
    def actual(self):
        return self.actual_grupo["historias"][self.indice]

    def siguiente(self):
        if self.vacia:
            return False
        if self.indice + 1 < len(self.actual_grupo["historias"]):
            self.indice += 1
            return True
        return self.siguiente_persona()

    def anterior(self):
        if self.vacia:
            return False
        if self.indice > 0:
            self.indice -= 1
            return True
        if self.grupo > 0:
            self.grupo -= 1
            self.indice = len(self.actual_grupo["historias"]) - 1
            return True
        return False

    def siguiente_persona(self):
        if self.grupo + 1 >= len(self.grupos):
            return False
        self.grupo += 1
        self.indice = primera_sin_ver(self.actual_grupo)
        return True

    def anterior_persona(self):
        if self.grupo <= 0:
            return False
        self.grupo -= 1
        self.indice = primera_sin_ver(self.actual_grupo)
        return True

    def marcar_vista(self):
        if not self.vacia:
            self.actual_grupo["historias"][self.indice] = dict(self.actual, vista=True)

    def quitar_actual(self):
        """Quita la actual (al borrarla). False si ya no queda nada que ver."""
        if self.vacia:
            return False
        hs = self.actual_grupo["historias"]
        hs.pop(self.indice)
        if not hs:
            self.grupos.pop(self.grupo)
            if not self.grupos:
                return False
            self.grupo = min(self.grupo, len(self.grupos) - 1)
            self.indice = primera_sin_ver(self.actual_grupo)
            return True
        self.indice = min(self.indice, len(hs) - 1)
        return True


# ============================================================ me gusta (likes_respuestas.sql)
def me_gusta_limpio(v):
    """Los me gusta de una historia como los ve quien pregunta: {id, es_mia, me_gusta, total, personas}.
    `total` y `personas` solo llegan en las mías (en las de otros, total es None). None si no sirve."""
    m = _mapa(v)
    if m is None:
        return None
    personas = []
    for x in m.get("personas") if isinstance(m.get("personas"), list) else []:
        p = PS.persona_breve(x)
        if p is not None:
            personas.append(p)
    return {"id": _i(m.get("id")), "es_mia": _b(m.get("es_mia")), "me_gusta": _b(m.get("me_gusta")),
            "total": max(0, _i(m.get("total"))) if "total" in m else None, "personas": personas}


def resumen_me_gusta(likes):
    n = (likes or {}).get("total") or 0
    return "A nadie le gustó todavía" if n == 0 else ("Le gustó a 1 persona" if n == 1 else f"Le gustó a {n} personas")


# ============================================================ la capa de datos
class HistoriasApi:
    """Llama a las funciones de supabase/historias.sql. Sin el archivo aplicado, las lecturas devuelven
    None o vacío (nada se rompe); sin red, se lanza SinConexion. Las llamadas bloquean: úsalas con
    `en_segundo_plano`."""

    def __init__(self, sesion):
        self.sesion = sesion

    def _rpc(self, nombre, **p):
        return self.sesion.rpc(nombre, **p)

    def _leer(self, nombre, **p):
        try:
            return self._rpc(nombre, **p)
        except SinConexion:
            raise
        except ErrorNube:
            return None

    def de(self, usuario):
        """Las de una persona (None si no se pueden ver)."""
        return grupo_limpio(self._leer("historias_de", p_usuario=PS._u(usuario)))

    def amigos(self):
        """Las mías primero y luego las de mis amigos (solo personas con alguna vigente)."""
        r = self._leer("historias_amigos")
        res = []
        for x in r if isinstance(r, list) else []:
            g = grupo_limpio(x)
            if g is not None and g["historias"]:
                res.append(g)
        return res

    def publicar(self, cancion, inicio, texto="", emoji=None, estilo="portada", letra=()):
        return historia_limpia(self._rpc(
            "publicar_historia", p_cancion=PS.cancion_para_enviar(cancion), p_inicio=_entre(int(inicio), 0, MAX_INICIO),
            p_texto=limpiar_texto(texto), p_emoji=emoji_valido(emoji), p_estilo=estilo_valido(estilo),
            p_letra=[[int(ms), str(t)] for ms, t in list(letra or [])[:MAX_LINEAS]]))

    def borrar(self, historia_id):
        return self._rpc("borrar_historia", p_id=int(historia_id)) is True

    def ver(self, historia_id):
        """Anotar que la vi: nunca lanza (no debe estorbar a nadie)."""
        try:
            self._rpc("ver_historia", p_id=int(historia_id))
        except Exception:  # noqa: BLE001
            pass

    def vistas(self, historia_id):
        return vistas_limpias(self._leer("vistas_historia", p_id=int(historia_id)))

    def likes(self, historia_id):
        """Los me gusta de una historia (likes_respuestas.sql). None si no se puede ver o si el servidor
        aún no tiene la función: entonces no se enseña el corazón. Nunca lanza."""
        try:
            return me_gusta_limpio(self._rpc("likes_historia", p_id=int(historia_id)))
        except Exception:  # noqa: BLE001
            return None

    def me_gusta(self, historia_id, si=True):
        """Dar o quitar el me gusta. Lanza si no se pudo (la pantalla lo deja como estaba)."""
        return me_gusta_limpio(self._rpc("me_gusta_historia", p_id=int(historia_id), p_si=bool(si)))

    def responder(self, historia_id, texto):
        """Un mensaje: llega por el chat. Devuelve el id del chat."""
        r = _mapa(self._rpc("responder_historia", p_id=int(historia_id), p_texto=limpiar_respuesta(texto)))
        return _s((r or {}).get("chat"))


def api_de(ctx):
    """La API de la cuenta con internet, o None si no hay sesión."""
    cuenta = getattr(ctx, "cuenta", None) or {}
    s = cuenta.get("sesion")
    if s is not None and getattr(s, "access", ""):
        return HistoriasApi(s)
    return None


# ============================================================ el sonido del fragmento
class SonadorHistorias:
    """Suena los fragmentos con el reproductor de la app. Al abrir el visor guarda la cola (y pausa lo
    que sonaba); al cerrar la devuelve tal cual y, si sonaba, sigue desde su segundo. Si la persona pone
    otra cosa mientras ve historias, ya no se mete. Mientras se envía la música a otro aparato no suena
    nada. Nunca lanza."""

    def __init__(self, reproductor):
        self.r = reproductor
        self.foto = None
        self.sonaba = False
        self.abierto = False
        self.tocamos = False          # ¿sonó alguna historia?
        self.actual = None            # el video_id de la historia que suena

    def disponible(self):
        r = self.r
        if r is None or not hasattr(r, "probar_tramo"):
            return False
        cast = getattr(r, "cast", None)
        return not (cast is not None and getattr(cast, "activo", False))

    def _estado(self):
        return getattr(self.r, "estado", "parado")

    def es_nuestra(self):
        a = getattr(self.r, "actual", None) or {}
        return self.actual is not None and isinstance(a, dict) and a.get("video_id") == self.actual

    def sonando(self):
        """¿Ya suena el fragmento? (el visor empieza a contar entonces)."""
        return self.es_nuestra() and self._estado() == "sonando"

    def abrir(self):
        if self.abierto:
            return
        self.abierto = True
        if not self.disponible():
            return
        r = self.r
        try:
            self.sonaba = self._estado() in ("sonando", "cargando") and bool(getattr(r, "actual", None))
            self.foto = r.recordar_cola() if getattr(r, "actual", None) and hasattr(r, "recordar_cola") else None
            if self.sonaba:
                r.pausar()
        except RuntimeError:
            pass

    def sonar(self, h):
        """Suena el fragmento de la historia `h`. False si aquí no se puede."""
        if h is None:
            return False
        return self.sonar_pista(PS.pista_de_cancion(h["cancion"]), h["inicio"], h["largo"])

    def sonar_pista(self, pista, inicio, largo=15, titulo="Historias"):
        """Lo mismo con una canción cualquiera desde su segundo `inicio` (el modo «Descubrir» lo usa con sus
        fragmentos de 15 s). False si aquí no se puede."""
        if not self.abierto or not pista or not self.disponible():
            return False
        if self.tocamos and not self.es_nuestra() and self.actual is not None:
            return False              # la persona puso otra cosa: no se pisa
        try:
            self.r.probar_tramo(pista, inicio, segundos=largo + 45,
                                contexto={"tipo": "perfil", "id": "historia", "titulo": titulo}, aviso_fin="")
        except RuntimeError:
            return False
        self.tocamos = True
        self.actual = pista["video_id"]
        return True

    def pausar(self):
        try:
            if self.es_nuestra() and self._estado() in ("sonando", "cargando"):
                self.r.pausar()
        except RuntimeError:
            pass

    def reanudar(self):
        try:
            if self.es_nuestra() and self._estado() == "pausa" and hasattr(self.r, "reanudar"):
                self.r.reanudar()
        except RuntimeError:
            pass

    def cerrar(self):
        """Deja todo como estaba al abrir."""
        if not self.abierto:
            return
        self.abierto = False
        r = self.r
        if r is None:
            return
        try:
            if not self.tocamos:
                if self.sonaba and self._estado() == "pausa" and hasattr(r, "reanudar"):
                    r.reanudar()
                return
            if not self.es_nuestra():
                if hasattr(r, "soltar_tramo"):
                    r.soltar_tramo()      # ya suena otra cosa: no se toca
                return
            if self.foto and self.foto.get("actual") and hasattr(r, "devolver_cola"):
                r.devolver_cola(self.foto)
                if self.sonaba and hasattr(r, "reanudar"):
                    r.reanudar()          # sigue sonando en su segundo
            else:
                if self._estado() in ("sonando", "cargando"):
                    r.pausar()
                if hasattr(r, "soltar_tramo"):
                    r.soltar_tramo()
        except RuntimeError:
            pass
        finally:
            self.actual = None
