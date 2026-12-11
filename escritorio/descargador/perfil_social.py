# -*- coding: utf-8 -*-
"""Lo social del perfil que es para TODOS (supabase/perfil_social.sql), capa de datos.

Igual que app/lib/nucleo/perfil_social.dart: notas musicales de 24 horas, canción de presentación,
racha, vitrina musical, estado de ánimo, mural de canciones dedicadas, visitas y «quién te escuchó»,
el perfil completo (Aro Caudal) y el cumpleaños.

El servidor manda (privacidad, bloqueos, menores, topes); aquí solo se pregunta, se convierte en
diccionarios tolerantes (un campo raro no rompe nada) y se guardan un par de preferencias del equipo.
Si la base todavía no tiene el archivo aplicado, las lecturas devuelven None o vacío y las pantallas
siguen como siempre. No toca la interfaz.
"""

import re
from datetime import date, datetime, timezone

from .nube import ErrorNube, SinConexion

# ============================================================ paletas curadas
# Las mismas listas que el servidor (perfil_animo_emojis, perfil_animo_colores, nota_emojis).

EMOJIS_ANIMO = ["😊", "😌", "🥰", "🔥", "😴", "😢", "🤩", "😎", "🥳", "🎧", "💭", "🌙", "💪", "🫶", "🤘", "🌈"]

NOMBRES_ANIMO = {
    "😊": "Contento", "😌": "Tranquilo", "🥰": "Enamorado", "🔥": "Con todo", "😴": "Con sueño",
    "😢": "Nostálgico", "🤩": "Emocionado", "😎": "Relajado", "🥳": "De fiesta", "🎧": "En mi mundo",
    "💭": "Pensativo", "🌙": "Noche tranquila", "💪": "Motivado", "🫶": "Agradecido", "🤘": "Rockero",
    "🌈": "Feliz",
}

COLORES_ANIMO = [("Rosa", "#FF5C8A"), ("Coral", "#FF7A45"), ("Oro", "#FFC857"), ("Menta", "#7CFFB2"),
                 ("Cian", "#22D3EE"), ("Azul", "#4DA8FF"), ("Lila", "#A78BFA"), ("Fucsia", "#FF4DD2")]

EMOJIS_NOTA = ["💖", "🔥", "😍", "😂", "😮", "😢", "🙌", "🎶"]

MAX_TEXTO_NOTA = 60          # letras del texto de una nota (el servidor corta igual)

# Los diseños de la burbuja de la nota (supabase/disenos_historias_notas.sql, igual que la app).
ESTILOS_NOTA = ["clasica", "degradado", "neon", "cristal", "vinilo", "pastel", "noche", "fuego", "holograma", "minimal"]
NOMBRES_ESTILO_NOTA = {"clasica": "Clásica", "degradado": "Degradado", "neon": "Neón", "cristal": "Cristal",
                       "vinilo": "Vinilo", "pastel": "Pastel", "noche": "Noche", "fuego": "Fuego",
                       "holograma": "Holograma", "minimal": "Minimal"}


# Los exclusivos de donadores (supabase/disenos_donador.sql): aquí se ven con sus colores; quien no dona y
# los manda, el servidor se los cambia por su pariente de siempre.
# Los seis últimos, sobrios y de color entero, llegaron con supabase/disenos_donador_notas.sql.
ESTILOS_NOTA_EXCLUSIVOS = ["aurora_boreal", "cosmos", "oro", "prisma",
                           "duotono", "papel", "atardecer", "marmol", "seda", "tinta"]
NOMBRES_NOTA_EXCLUSIVOS = {"aurora_boreal": "Aurora boreal", "cosmos": "Galaxia", "oro": "Oro", "prisma": "Prisma",
                           "duotono": "Duotono", "papel": "Papel", "atardecer": "Atardecer", "marmol": "Mármol",
                           "seda": "Seda", "tinta": "Tinta"}

# El diseño de siempre más parecido a cada exclusivo (lo que publica el servidor si no hay beneficios,
# nota_diseno_respaldo; y lo que se dibuja si aquí no se conoce su aspecto).
RESPALDO_NOTA_EXCLUSIVO = {"aurora_boreal": "noche", "cosmos": "noche", "tinta": "noche",
                           "oro": "vinilo", "seda": "vinilo", "prisma": "holograma",
                           "duotono": "degradado", "atardecer": "degradado",
                           "papel": "minimal", "marmol": "minimal"}


def estilo_nota_valido(v):
    """Uno desconocido (de una app más nueva) cae a la clásica; los exclusivos se respetan."""
    t = ("" if v is None else str(v)).strip().lower()
    return t if t in ESTILOS_NOTA or t in ESTILOS_NOTA_EXCLUSIVOS else ESTILOS_NOTA[0]
MAX_MENSAJE_MURAL = 140      # letras del mensaje de una canción en el mural
DURACION_PRESENTACION = 15   # segundos que suena el fragmento de la canción de presentación
MAX_INICIO = 600             # segundo máximo donde puede empezar el fragmento
MAX_VITRINA = 3

# los colores del Aro Caudal (perfil completo)
COLORES_ARO = ["#22D3EE", "#7C5CFF", "#FF4FA3", "#FFC857", "#22D3EE"]

PASOS = ["foto", "descripcion", "nota", "vitrina", "presentacion", "animo"]
NOMBRES_PASOS = {
    "foto": "Foto de perfil",
    "descripcion": "Descripción",
    "nota": "Una nota musical",
    "vitrina": "Tu vitrina",
    "presentacion": "Canción de presentación",
    "animo": "Tu ánimo",
}

_VIDEO_ID = re.compile(r"^[A-Za-z0-9_-]{1,32}$")
_HEX = re.compile(r"^#[0-9A-Fa-f]{6}$")


# ============================================================ ayudas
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


def fecha(v):
    """Texto ISO del servidor -> datetime con zona (o None)."""
    if not v:
        return None
    try:
        d = datetime.fromisoformat(str(v).strip().replace("Z", "+00:00"))
    except ValueError:
        return None
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)


def _ahora():
    return datetime.now(timezone.utc)


def color_animo(v):
    """El color si es de la paleta («#RRGGBB» en mayúsculas), o None."""
    t = _s(v).strip().upper()
    return t if any(hexa == t for _n, hexa in COLORES_ANIMO) else None


def mezclar_hex(a, b, t):
    """Color entre a y b (t=0 -> a, t=1 -> b) como #RRGGBB. Si uno no vale, devuelve el otro."""
    def rgb(x):
        x = _s(x).strip()
        if not _HEX.match(x):
            return None
        return int(x[1:3], 16), int(x[3:5], 16), int(x[5:7], 16)
    ra, rb = rgb(a), rgb(b)
    if ra is None or rb is None:
        return a if ra is not None else b
    return "#" + "".join(f"{int(round(x + (y - x) * t)):02X}" for x, y in zip(ra, rb))


def color_con_animo(base, animo):
    """El color del perfil teñido suavemente por el ánimo (si tiene)."""
    if not animo:
        return base
    return mezclar_hex(base, animo.get("color"), 0.45)


# ============================================================ modelos (diccionarios limpios)
def cancion_limpia(c):
    """Una canción {video_id, titulo, artista, miniatura}; None si no tiene un video_id válido."""
    c = _mapa(c)
    if c is None:
        return None
    vid = _s(c.get("video_id")).strip()
    if not _VIDEO_ID.match(vid):
        return None
    return {"video_id": vid, "titulo": _s(c.get("titulo")).strip()[:150] or "Canción",
            "artista": _s(c.get("artista")).strip()[:150],
            "miniatura": _s(c.get("miniatura")).strip()[:300] or f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg"}


def cancion_para_enviar(c):
    """Lo que se manda al servidor (solo sus claves)."""
    c = cancion_limpia(c) or {}
    return {k: c.get(k, "") for k in ("video_id", "titulo", "artista", "miniatura")}


def pista_de_cancion(c):
    """La canción lista para el reproductor (como las favoritas)."""
    c = cancion_limpia(c)
    if not c:
        return None
    vid = c["video_id"]
    return {"tipo": "pista", "clave": f"yt:{vid}", "video_id": vid, "titulo": c["titulo"],
            "artista": c["artista"], "artistas": [{"nombre": c["artista"], "id": ""}] if c["artista"] else [],
            "album": {}, "duracion": 0, "miniatura": c["miniatura"]}


def persona_breve(v):
    m = _mapa(v)
    if m is None or not _s(m.get("usuario")):
        return None
    from .premium_datos import marco_valido
    return {"usuario": _s(m.get("usuario")), "nombre": _s(m.get("nombre")),
            "foto_url": m.get("foto_url") or None, "marco": marco_valido(m.get("marco"))}


def etiquetas_limpias(v):
    """Amigos etiquetados en una historia o nota ([{usuario, nombre, foto_url}]); sin repetidos ni basura."""
    salida, vistos = [], set()
    for x in v if isinstance(v, list) else []:
        p = persona_breve(x)
        if p is not None and p["usuario"].lower() not in vistos:
            vistos.add(p["usuario"].lower())
            salida.append(p)
    return salida


def frase_etiquetas(etiquetas):
    """«con @beto, @caro y @dani» (vacío si no hay nadie)."""
    u = [f"@{p['usuario']}" for p in etiquetas or []]
    if not u:
        return ""
    return "con " + (u[0] if len(u) == 1 else ", ".join(u[:-1]) + " y " + u[-1])


def visible(persona):
    if not persona:
        return ""
    return (persona.get("nombre") or "").strip() or persona.get("usuario") or ""


def nota_limpia(v):
    """Una nota musical; None si no sirve. En la fila de notas trae además su autor."""
    m = _mapa(v)
    if m is None or _i(m.get("id")) <= 0:
        return None
    c = cancion_limpia(m.get("cancion"))
    if c is None:
        return None
    mi = _s(m.get("mi_reaccion"))
    reacciones = []
    for x in m.get("reacciones") if isinstance(m.get("reacciones"), list) else []:
        p = persona_breve(x)
        if p is not None:
            reacciones.append({"persona": p, "emoji": _s(x.get("emoji"))})
    return {"id": _i(m.get("id")), "cancion": c, "texto": _s(m.get("texto"))[:MAX_TEXTO_NOTA],
            "creado": fecha(m.get("creado")), "vence": fecha(m.get("vence")),
            "es_mia": _b(m.get("es_mia")), "mi_reaccion": mi or None,
            "total_reacciones": max(0, _i(m.get("total_reacciones"))), "reacciones": reacciones,
            "autor": persona_breve(m), "autor_id": _s(m.get("user_id")),
            "etiquetas": etiquetas_limpias(m.get("etiquetas")),
            "estilo": estilo_nota_valido(m.get("estilo"))}


def horas_restantes(nota, ahora=None):
    """Las horas que le quedan a una nota (0 si ya venció o no se sabe)."""
    v = (nota or {}).get("vence")
    if v is None:
        return 0
    seg = (v - (ahora or _ahora())).total_seconds()
    if seg <= 0:
        return 0
    minutos = int(seg // 60)
    return -(-minutos // 60)          # hacia arriba, como la app


def texto_horas(horas):
    if horas <= 0:
        return ""
    return "Queda menos de 1 hora" if horas == 1 else f"Quedan {horas} horas"


def con_reaccion(nota, emoji, total):
    n = dict(nota)
    n["mi_reaccion"] = emoji or None
    n["total_reacciones"] = max(0, int(total))
    return n


# ============================================================ me gusta y respuestas (likes_respuestas.sql)
# Las notas ya no se reaccionan con emojis: un me gusta se guarda como la reacción de siempre con 💖 y
# una reacción vieja con cualquier emoji cuenta como me gusta. Igual que la app.
EMOJI_ME_GUSTA = "💖"
MAX_RESPUESTA_NOTA = 300


def me_gusta(nota):
    """¿Le di me gusta? (una reacción vieja con cualquier emoji también cuenta)."""
    return bool((nota or {}).get("mi_reaccion"))


def con_me_gusta(nota, si):
    """La nota con mi me gusta puesto o quitado (para pintarlo antes de que conteste el servidor)."""
    if bool(si) == me_gusta(nota):
        return nota
    total = int((nota or {}).get("total_reacciones") or 0) + (1 if si else -1)
    return con_reaccion(nota, EMOJI_ME_GUSTA if si else None, max(0, total))


def falta_en_servidor(e):
    """¿El error dice que esa función todavía no está en el servidor? (el SQL nuevo aún no se aplicó)."""
    return isinstance(e, ErrorNube) and not isinstance(e, SinConexion) and "todavía no está activa" in str(e)


def limpiar_respuesta_nota(t):
    limpio = re.sub(r"\n{3,}", "\n\n", str(t or "").replace("\r", "")).strip()
    return limpio if len(limpio) <= MAX_RESPUESTA_NOTA else limpio[:MAX_RESPUESTA_NOTA].rstrip()


def es_respuesta_nota(pista):
    """¿Esta canción del chat es la tarjeta de una respuesta a una nota? (clave `nota` en su pista)."""
    return isinstance(pista, dict) and isinstance(pista.get("nota"), dict)


def texto_respuesta_nota(pista):
    return _s(((pista or {}).get("nota") or {}).get("texto"))


def pista_sin_nota(pista):
    return {k: v for k, v in (pista or {}).items() if k != "nota"}


def tarjeta_respuesta_nota(nota):
    """La tarjeta que se manda por el chat (camino de reserva, sin responder_nota)."""
    c = (nota or {}).get("cancion") or {}
    vid = c.get("video_id", "")
    return {"tipo": "pista", "clave": f"yt:{vid}", "video_id": vid, "titulo": c.get("titulo", ""),
            "artista": c.get("artista", ""), "miniatura": c.get("miniatura", ""),
            "nota": {"id": (nota or {}).get("id"), "texto": (nota or {}).get("texto", "")}}


def presentacion_limpia(v):
    m = _mapa(v)
    c = cancion_limpia(m)
    if m is None or c is None:
        return None
    return {"cancion": c, "inicio": max(0, min(MAX_INICIO, _i(m.get("inicio")))),
            "de_portada": _b(m.get("de_portada"))}


def presentacion_para_enviar(p):
    if not p:
        return None
    return dict(cancion_para_enviar(p["cancion"]), inicio=max(0, min(MAX_INICIO, _i(p.get("inicio")))))


def racha_limpia(v):
    m = _mapa(v)
    if m is None:
        return None
    a = max(0, min(100000, _i(m.get("actual"))))
    return {"actual": a, "record": max(a, min(100000, _i(m.get("record"))))}


def texto_racha(racha):
    n = (racha or {}).get("actual", 0)
    return "1 día seguido" if n == 1 else f"{n} días seguidos"


def animo_limpio(v):
    m = _mapa(v)
    e = _s((m or {}).get("emoji"))
    if m is None or e not in EMOJIS_ANIMO:
        return None
    return {"emoji": e, "color": color_animo(m.get("color")) or COLORES_ANIMO[0][1]}


def nombre_animo(animo):
    return NOMBRES_ANIMO.get((animo or {}).get("emoji"), "Mi ánimo")


def pieza_vitrina(v):
    """Una pieza de la vitrina musical: {tipo: 'cancion', cancion} o {tipo: 'lista', id, nombre...}."""
    m = _mapa(v)
    if m is None:
        return None
    if m.get("tipo") == "lista":
        lid = _s(m.get("id")).strip()
        if not lid:
            return None
        return {"tipo": "lista", "id": lid, "nombre": _s(m.get("nombre")), "total": max(0, _i(m.get("total"))),
                "miniatura": _s(m.get("miniatura")), "publica": _b(m.get("publica"), True)}
    c = cancion_limpia(m)
    return None if c is None else {"tipo": "cancion", "cancion": c}


def clave_pieza(x):
    return f"l:{x['id']}" if x["tipo"] == "lista" else f"c:{x['cancion']['video_id']}"


def titulo_pieza(x):
    return (x.get("nombre") or "Lista") if x["tipo"] == "lista" else x["cancion"]["titulo"]


def detalle_pieza(x):
    if x["tipo"] == "lista":
        return "1 canción" if x.get("total") == 1 else f"{x.get('total', 0)} canciones"
    return x["cancion"]["artista"]


def imagen_pieza(x):
    return x.get("miniatura") or "" if x["tipo"] == "lista" else x["cancion"]["miniatura"]


def pieza_para_enviar(x):
    if x["tipo"] == "lista":
        return {"tipo": "lista", "id": x["id"]}
    return dict(cancion_para_enviar(x["cancion"]), tipo="cancion")


def pasos_limpios(v):
    m = _mapa(v)
    if m is None:
        return None
    return {k: _b(m.get(k)) for k in PASOS}


def porcentaje_pasos(pasos):
    listos = sum(1 for k in PASOS if (pasos or {}).get(k))
    return int(round(listos * 100 / len(PASOS)))


def perfil_social_limpio(v):
    """Todo lo social de un perfil (`perfil_social`), o None si no llegó nada útil."""
    m = _mapa(v)
    if m is None:
        return None
    vit = []
    for x in m.get("vitrina") if isinstance(m.get("vitrina"), list) else []:
        p = pieza_vitrina(x)
        if p is not None:
            vit.append(p)
    return {
        "es_mio": _b(m.get("es_mio")),
        "nota": nota_limpia(m.get("nota")),
        "presentacion": presentacion_limpia(m.get("presentacion")),
        "racha": racha_limpia(m.get("racha")),
        "animo": animo_limpio(m.get("animo")),
        "vitrina": vit[:MAX_VITRINA],
        "mural_abierto": _b(m.get("mural_abierto"), True),
        "puedo_escribir_mural": _b(m.get("puedo_escribir_mural")),
        "cumple_hoy": _b(m.get("cumple_hoy")),
        "completo": _b(m.get("completo")),
        "aro": _b(m.get("aro")),
        "pasos": pasos_limpios(m.get("pasos")),
        "ocultar_visitas": _b(m.get("ocultar_visitas")),
        "usar_aro_completo": _b(m.get("usar_aro_completo"), True),
        # perfil_v2.sql: la presentación solo suena sola si el DUEÑO tiene beneficios de donador (sin la clave,
        # base sin actualizar, nunca suena sola); cuántos amigos tiene (None si la base no lo cuenta)
        "suena_sola": _b(m.get("suena_sola")),
        "dueno_premium": _b(m.get("dueno_premium")),
        "amigos": _entero_o_nada(m.get("amigos")),
    }


def _entero_o_nada(v):
    if isinstance(v, bool) or v is None:
        return None
    try:
        return max(0, int(v))
    except (TypeError, ValueError):
        return None


def entrada_mural(v):
    m = _mapa(v)
    if m is None or _i(m.get("id")) <= 0:
        return None
    c = cancion_limpia(m.get("cancion"))
    a = persona_breve(m.get("autor"))
    if c is None or a is None:
        return None
    return {"id": _i(m.get("id")), "cancion": c, "autor": a, "mensaje": _s(m.get("mensaje"))[:MAX_MENSAJE_MURAL],
            "de_cumple": _b(m.get("de_cumple")), "creado": fecha(m.get("creado")),
            "es_mia": _b(m.get("es_mia")), "puedo_borrar": _b(m.get("puedo_borrar"))}


def mural_limpio(v):
    m = _mapa(v)
    if m is None:
        return None
    entradas = []
    for x in m.get("entradas") if isinstance(m.get("entradas"), list) else []:
        e = entrada_mural(x)
        if e is not None:
            entradas.append(e)
    return {"abierto": _b(m.get("abierto"), True), "puedo_escribir": _b(m.get("puedo_escribir")),
            "cumple_hoy": _b(m.get("cumple_hoy")), "entradas": entradas}


def actividad_limpia(v):
    m = _mapa(v)
    if m is None:
        return None
    personas = []
    for x in m.get("personas") if isinstance(m.get("personas"), list) else []:
        p = persona_breve(x)
        if p is None:
            continue
        tipos = {str(t) for t in (x.get("tipos") if isinstance(x.get("tipos"), list) else [])}
        personas.append({"persona": p, "tipos": tipos, "ultimo": fecha(x.get("ultimo"))})
    return {"dias": _i(m.get("dias"), 7), "visitas": max(0, _i(m.get("visitas"))),
            "escuchas": max(0, _i(m.get("escuchas"))), "reacciones": max(0, _i(m.get("reacciones"))),
            "personas": personas}


def hay_algo(actividad):
    a = actividad or {}
    return bool(a.get("visitas") or a.get("escuchas") or a.get("reacciones"))


def _juntar(partes):
    if not partes:
        return ""
    if len(partes) == 1:
        return partes[0]
    return ", ".join(partes[:-1]) + " y " + partes[-1]


def resumen_visita(v):
    """«vio tu perfil, escuchó tu música y reaccionó a tu nota»."""
    tipos = (v or {}).get("tipos") or set()
    partes = []
    if "visita" in tipos:
        partes.append("vio tu perfil")
    if "play_nota" in tipos or "play_presentacion" in tipos:
        partes.append("escuchó tu música")
    if "reaccion_nota" in tipos:
        partes.append("reaccionó a tu nota")
    return _juntar(partes) or "pasó por tu perfil"


def frase_actividad(a):
    """«Esta semana 3 personas vieron tu perfil y a 2 les gustó tu nota.» Vacío si no pasó nada."""
    a = a or {}

    def personas(n):
        return "1 persona" if n == 1 else f"{n} personas"
    v, e, r = a.get("visitas", 0), a.get("escuchas", 0), a.get("reacciones", 0)
    partes = []
    if v > 0:
        partes.append(f"{personas(v)} {'vio' if v == 1 else 'vieron'} tu perfil")
    if e > 0:
        partes.append(f"{personas(e)} {'escuchó' if e == 1 else 'escucharon'} tu música")
    if r > 0:
        partes.append("a 1 le gustó tu nota" if r == 1 else f"a {r} les gustó tu nota")
    return f"Esta semana {_juntar(partes)}." if partes else ""


def hace_cuanto(t, ahora=None):
    """«hace un momento», «hace 5 min», «hace 3 h», «hace 2 días»."""
    if t is None:
        return ""
    seg = ((ahora or _ahora()) - t).total_seconds()
    minutos = int(seg // 60)
    if minutos < 1:
        return "hace un momento"
    if minutos < 60:
        return f"hace {minutos} min"
    horas = minutos // 60
    if horas < 24:
        return f"hace {horas} h"
    dias = horas // 24
    return "hace 1 día" if dias == 1 else f"hace {dias} días"


def tiempo(segundos):
    s = max(0, int(segundos or 0))
    return f"{s // 60}:{s % 60:02d}"


def limpiar_texto_nota(texto):
    t = re.sub(r"\s+", " ", _s(texto)).strip()
    return t[:MAX_TEXTO_NOTA]


def limpiar_mensaje_mural(texto):
    t = re.sub(r"[\r\n]+", " ", _s(texto)).strip()
    return t[:MAX_MENSAJE_MURAL]


def _u(usuario):
    return _s(usuario).strip().lstrip("@").lower()


# ============================================================ preferencias del equipo
CLAVE_SUENAN = "presentaciones_suenan_solas"
CLAVE_SEMANA = "resumen_perfil_semana"


def presentaciones_suenan(ajustes):
    """¿Las canciones de presentación de otros suenan solas en este equipo? (sí, salvo que se apague)."""
    try:
        v = ajustes[CLAVE_SUENAN] if ajustes is not None else None
    except Exception:  # noqa: BLE001
        v = None
    return True if v is None else bool(v)


def poner_presentaciones_suenan(ajustes, si):
    if ajustes is None:
        return
    try:
        ajustes[CLAVE_SUENAN] = bool(si)
        ajustes.guardar()
    except Exception:  # noqa: BLE001
        pass


def clave_semana(d):
    """La semana (lunes a domingo) como texto: «2026-W49». Con la fecha LOCAL."""
    if isinstance(d, datetime):
        d = d.date()
    anio, semana, _dia = d.isocalendar()
    return f"{anio}-W{semana:02d}"


def toca_resumen(ajustes, cuenta, ahora=None):
    """¿Toca enseñar el aviso de la semana? (y si toca, lo marca como enseñado)."""
    if ajustes is None or not cuenta:
        return False
    try:
        marcas = ajustes[CLAVE_SEMANA]
        marcas = dict(marcas) if isinstance(marcas, dict) else {}
        semana = clave_semana(ahora or date.today())
        if marcas.get(cuenta) == semana:
            return False
        marcas[cuenta] = semana
        ajustes[CLAVE_SEMANA] = marcas
        ajustes.guardar()
        return True
    except Exception:  # noqa: BLE001
        return False


# ============================================================ redes sociales (supabase/redes_perfil.sql)
# Se muestran en el perfil y se editan en «Editar perfil» (ui/paginas/redes_perfil_ui.py). Al guardar, el
# servidor normaliza «@usuario» o el enlace pegado y responde con un mensaje claro si algo no vale; al
# enseñarlas se vuelve a comprobar que cada enlace sea http(s) y del dominio de su red.

REDES = [("instagram", "Instagram"), ("tiktok", "TikTok"), ("x", "X"), ("facebook", "Facebook"),
         ("youtube", "YouTube"), ("spotify", "Spotify"), ("soundcloud", "SoundCloud"), ("web", "Web")]
NOMBRES_RED = dict(REDES)
MAX_REDES = 8

_HOSTS_RED = {
    "instagram": {"www.instagram.com"}, "tiktok": {"www.tiktok.com"}, "x": {"x.com"},
    "facebook": {"www.facebook.com"}, "youtube": {"www.youtube.com"}, "spotify": {"open.spotify.com"},
    "soundcloud": {"soundcloud.com"},
}
_DOMINIO = re.compile(r"^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}|xn--[a-z0-9-]{1,59})$")
_RUTA_SEGURA = re.compile(r"^[-A-Za-z0-9._~:/?@!$&()*+,;=%]*$")


def red_url_valida(red, url):
    """¿Se puede abrir este enlace como la red [red]? Solo http(s), sin usuario:clave, del dominio de la red."""
    from urllib.parse import urlsplit
    if red not in NOMBRES_RED or not isinstance(url, str) or len(url) > 320:
        return False
    try:
        u = urlsplit(url)
    except ValueError:
        return False
    host = (u.hostname or "").lower()
    if u.scheme not in ("https", "http") or u.username or u.password or u.port or not _DOMINIO.match(host):
        return False
    resto = url[len(u.scheme) + 3 + len(u.netloc):]
    if not _RUTA_SEGURA.match(resto):
        return False
    if red == "web":
        return True
    return u.scheme == "https" and host in _HOSTS_RED[red] and len(u.path.strip("/")) > 0


def visible_red(red, url):
    """Lo que se lee: «@usuario» en las redes, el dominio en la web."""
    from urllib.parse import urlsplit
    u = urlsplit(url)
    partes = [x for x in u.path.split("/") if x]
    if red == "web":
        host = (u.hostname or "")
        host = host[4:] if host.startswith("www.") else host
        return host + ("" if u.path in ("", "/") else u.path)
    if not partes or partes[0] in ("profile.php", "channel", "artist"):
        return NOMBRES_RED[red]
    if red == "spotify":
        return partes[1] if len(partes) > 1 else NOMBRES_RED[red]
    if red in ("tiktok", "youtube") and partes[0].startswith("@"):
        return partes[0]
    if red == "youtube":
        return partes[-1]
    return partes[0] if red == "facebook" else "@" + partes[0]


def redes_limpias(v):
    """[{red, url, nombre, visible}] en el orden de REDES, una por red, como mucho 8; lo raro se descarta."""
    vistos = {}
    for x in (v if isinstance(v, list) else []):
        if not isinstance(x, dict):
            continue
        red, url = _s(x.get("red")).lower(), x.get("url")
        if red in vistos or not red_url_valida(red, url):
            continue
        vistos[red] = url
    return [{"red": r, "url": vistos[r], "nombre": NOMBRES_RED[r], "visible": visible_red(r, vistos[r])}
            for r, _ in REDES if r in vistos][:MAX_REDES]


# ============================================================ la capa de datos
class PerfilSocialApi:
    """Llama a las funciones de supabase/perfil_social.sql. Si el servidor aún no tiene el archivo
    aplicado, las lecturas devuelven None o vacío (nada se rompe); sin red, se lanza SinConexion.
    Las llamadas bloquean: úsalas con `en_segundo_plano`."""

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

    # ---- leer
    def de(self, usuario):
        return perfil_social_limpio(self._leer("perfil_social", p_usuario=_u(usuario)))

    def redes(self, usuario):
        """Las redes que puedo ver de [usuario] (supabase/redes_perfil.sql): vacío si no se pueden ver o el
        servidor aún no las tiene."""
        return redes_limpias(self._leer("redes_perfil", p_usuario=_u(usuario)))

    def mis_redes(self, usuario):
        """Mis redes para editarlas, o None si el servidor aún no tiene redes_perfil.sql (no se enseña
        el editor)."""
        r = self._leer("redes_perfil", p_usuario=_u(usuario))
        return None if r is None else redes_limpias(r)

    def guardar_redes(self, valores):
        """Guarda TODAS mis redes ({red: "@usuario" o enlace}; lo vacío se borra). Devuelve cómo quedaron.
        Si algo no vale, ErrorNube con el mensaje del servidor («Ese enlace no es de Instagram…»)."""
        limpio = {r: str(valores.get(r) or "").strip() for r, _n in REDES}
        return redes_limpias(self._rpc("guardar_redes_perfil", p_redes=limpio))

    def notas_amigos(self):
        r = self._leer("notas_amigos")
        return [n for n in (nota_limpia(x) for x in (r if isinstance(r, list) else [])) if n]

    def actividad(self, dias=7):
        return actividad_limpia(self._leer("actividad_mi_perfil", p_dias=int(dias)))

    def mural(self, usuario, limite=30, antes=None):
        return mural_limpio(self._leer("mural_de", p_usuario=_u(usuario), p_limite=int(limite), p_antes=antes))

    def revisar_completo(self):
        """Por si el perfil se completó con un cambio hecho en «Editar perfil» (foto, descripción)."""
        r = _mapa(self._leer("revisar_perfil_completo"))
        if r is None:
            return None
        return {"completo": _b(r.get("completo")), "pasos": pasos_limpios(r.get("pasos"))}

    # ---- notas
    def publicar_nota(self, cancion, texto="", estilo="clasica"):
        """`p_estilo` solo va si no es la clásica (así sigue sirviendo con un servidor sin los diseños)."""
        extra = {}
        est = estilo_nota_valido(estilo)
        if est != ESTILOS_NOTA[0]:
            extra["p_estilo"] = est
        return nota_limpia(self._rpc("publicar_nota", p_cancion=cancion_para_enviar(cancion),
                                     p_texto=limpiar_texto_nota(texto), **extra))

    def borrar_nota(self):
        self._rpc("borrar_nota")

    def reaccionar(self, nota_id, emoji):
        """Emoji vacío o None = quitar la reacción."""
        return nota_limpia(self._rpc("reaccionar_nota", p_nota=int(nota_id), p_emoji=emoji or ""))

    def me_gusta_nota(self, nota_id, si=True):
        """Me gusta a una nota (me_gusta_nota). Si el servidor aún no la tiene, usa la reacción de siempre
        con 💖 (que cuenta igual)."""
        try:
            return nota_limpia(self._rpc("me_gusta_nota", p_nota=int(nota_id), p_si=bool(si)))
        except SinConexion:
            raise
        except ErrorNube as e:
            if not falta_en_servidor(e):
                raise
            return self.reaccionar(nota_id, EMOJI_ME_GUSTA if si else None)

    def responder_nota(self, nota_id, texto):
        """Responder a una nota: llega como mensaje al chat con su autor. Devuelve el id del chat. Sin
        responder_nota en el servidor lanza el ErrorNube de «todavía no está activa» (ver falta_en_servidor)."""
        r = _mapa(self._rpc("responder_nota", p_nota=int(nota_id), p_texto=limpiar_respuesta_nota(texto)))
        return _s((r or {}).get("chat"))

    # ---- guardar lo mío
    def guardar(self, cambios):
        """Guarda solo lo que se pase; devuelve cómo quedó el perfil social."""
        return perfil_social_limpio(self._rpc("guardar_perfil_social", p_cambios=dict(cambios or {})))

    def guardar_presentacion(self, presentacion):
        return self.guardar({"presentacion": presentacion_para_enviar(presentacion)})

    def guardar_animo(self, animo):
        return self.guardar({"animo_emoji": (animo or {}).get("emoji"), "animo_color": (animo or {}).get("color")})

    def guardar_vitrina(self, piezas):
        return self.guardar({"vitrina": [pieza_para_enviar(x) for x in list(piezas or [])[:MAX_VITRINA]]})

    # ---- visitas y escuchas: nunca lanzan (no deben estorbar a nadie)
    def registrar_visita(self, usuario):
        try:
            return self._rpc("registrar_visita_perfil", p_usuario=_u(usuario)) is True
        except Exception:  # noqa: BLE001
            return False

    def registrar_escucha(self, usuario, que):
        """`que`: 'nota' o 'presentacion'."""
        try:
            return self._rpc("registrar_escucha_perfil", p_usuario=_u(usuario), p_que=que) is True
        except Exception:  # noqa: BLE001
            return False

    # ---- mural
    def dejar_en_mural(self, usuario, cancion, mensaje=""):
        return self._rpc("dejar_en_mural", p_usuario=_u(usuario), p_cancion=cancion_para_enviar(cancion),
                         p_mensaje=limpiar_mensaje_mural(mensaje))

    def borrar_de_mural(self, entrada_id):
        return self._rpc("borrar_de_mural", p_id=int(entrada_id)) is True

    def reportar_mural(self, entrada_id, motivo=""):
        self._rpc("reportar_mural", p_id=int(entrada_id), p_motivo=_s(motivo).strip()[:300])


def api_de(ctx):
    """La API de la cuenta con internet, o None si no hay sesión."""
    cuenta = getattr(ctx, "cuenta", None) or {}
    s = cuenta.get("sesion")
    if s is not None and getattr(s, "access", ""):
        return PerfilSocialApi(s)
    return None
