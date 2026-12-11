# -*- coding: utf-8 -*-
"""Mensajes entre dos personas y «Mezcla con un amigo» (igual que
app/lib/nucleo/chat.dart). Todo va por Supabase con las reglas de
supabase/esquema.sql: cada uno solo ve sus conversaciones."""

import math
import random
import re
import time
from datetime import datetime

from .nube import ErrorNube, SinConexion


def _fecha(texto):
    try:
        return datetime.fromisoformat(str(texto).replace("Z", "+00:00")).astimezone()
    except (TypeError, ValueError):
        return datetime.now().astimezone()


def pista_jugable(p):
    """Una canción guardada en la nube vuelve a poder sonar."""
    p = dict(p or {})
    clave = str(p.get("clave") or "")
    vid = str(p.get("video_id") or "")
    if not vid and clave.startswith("yt:"):
        vid = clave[3:]
    p.update(tipo="pista", clave=clave or f"yt:{vid}", video_id=vid)
    if not p.get("miniatura") and vid:
        p["miniatura"] = f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg"
    return p


def vista_previa(c, yo):
    quien = "Tú: " if str(c.get("ultimo_autor")) == str(yo) else ""
    if c.get("ultimo_pista"):
        if fragmento_de(c["ultimo_pista"]) is not None:
            return quien + vista_previa_fragmento(c["ultimo_pista"])
        return f"{quien}♪ {c['ultimo_pista'].get('titulo') or 'Una canción'}"
    if c.get("ultimo_lista"):
        return f"{quien}📋 Lista «{c['ultimo_lista'].get('nombre') or 'sin nombre'}»"
    if not c.get("ultimo_texto"):
        return "Di hola 👋"
    if invitacion_de(c["ultimo_texto"]) is not None:
        return f"{quien}🎧 Invitación a escuchar juntos"
    return quien + c["ultimo_texto"]


# ------------------------------------------------------------ «visto» (supabase/visto_mensajes.sql)
_DIAS = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]


def texto_visto(f, ahora=None):
    """«Visto 14:32», «Visto ayer a las 14:32», «Visto el lunes a las 9:05» o «Visto el 3/12 a las 9:05»."""
    ahora = ahora or datetime.now().astimezone()
    hh = f.strftime("%H:%M")
    dias = (ahora.date() - f.date()).days
    if dias <= 0:
        return f"Visto {hh}"
    if dias == 1:
        return f"Visto ayer a las {hh}"
    if dias < 7:
        return f"Visto el {_DIAS[f.weekday()]} a las {hh}"
    return f"Visto el {f.day}/{f.month} a las {hh}"


def visto_de(r):
    """La respuesta de chat_visto con la fecha ya convertida (None si no hay nada que mostrar)."""
    if not isinstance(r, dict):
        return None
    v = dict(r)
    v["visto"] = _fecha(r["visto"]) if r.get("visto") else None
    return v


def lo_vio(v, m):
    """¿La otra persona ya vio este mensaje mío?"""
    return bool(v and v.get("activo") and v.get("visto") and m.get("fecha") and v["visto"] >= m["fecha"])


def linea_visto(v, ultimo, yo, ahora=None):
    """Lo que va bajo mi último mensaje si es lo más nuevo del chat: «✓✓ Visto 14:32» / «✓ Enviado»
    (o "" si no toca: base vieja, chat vacío o el último mensaje es del otro)."""
    if v is None or not ultimo or str(ultimo.get("autor")) != str(yo):
        return ""
    if lo_vio(v, ultimo):
        return "✓✓ " + texto_visto(v["visto"], ahora)
    return "✓ Enviado"


def marca_lista(c, yo):
    """El check delante del último mensaje en la lista de chats: «✓✓ », «✓ » o ""."""
    if not c.get("confirmaciones") or str(c.get("ultimo_autor")) != str(yo):
        return ""
    return "✓✓ " if c.get("ultimo_visto") else "✓ "


def para_nube(p):
    fuera = {"archivo", "descarga_id", "tamano", "calidad", "fecha", "url"}
    return {k: v for k, v in (p or {}).items() if k not in fuera and not str(k).startswith("_")}


class Chat:
    # ¿la base ya conoce mensajes.lista? (supabase/listas.sql). Si todavía no, el chat sigue como antes.
    _con_lista = True

    def __init__(self, sesion):
        self.sesion = sesion

    @property
    def yo(self):
        return self.sesion.user_id

    # ¿la base ya tiene el «visto» (supabase/visto_mensajes.sql)? Si no, todo sigue como antes.
    _con_visto = True

    def mis_chats(self):
        filas = None
        if Chat._con_visto:
            try:
                filas = self.sesion.pedir("POST", "rpc/mis_chats_v2", json={}) or []
            except SinConexion:
                raise
            except ErrorNube:
                Chat._con_visto = False
        if filas is None:
            filas = self.sesion.pedir("POST", "rpc/mis_chats", json={}) or []
        for f in filas:
            f["fecha"] = _fecha(f.get("ultimo"))
            f["visible"] = f.get("nombre") or f.get("usuario") or "?"
        return filas

    def panorama(self):
        """(chats, solicitudes nuevas). Cada chat trae `es_amigo`: solo se escribe a un amigo
        (si se dejó de ser amigo, la conversación se ve pero ya no se puede escribir)."""
        chats = self.mis_chats()
        try:
            r = self.sesion.pedir("POST", "rpc/mis_amigos", json={})
            amigos = None if r is None else {str(a.get("id")) for a in r}   # sin respuesta: no se sabe
        except Exception:  # noqa: BLE001 - sin las funciones nuevas, todo sigue como antes
            amigos = None
        for c in chats:
            c["es_amigo"] = True if amigos is None else str(c.get("otro")) in amigos
        try:
            n = len(self.sesion.pedir("POST", "rpc/mis_solicitudes", json={}) or [])
        except Exception:  # noqa: BLE001
            n = 0
        return chats, n

    def solo_amigos(self):
        """Los chats con quien sigue siendo amigo (para «Enviar en un chat»)."""
        return [c for c in self.panorama()[0] if c.get("es_amigo")]

    def sin_leer(self):
        return sum(int(c.get("sin_leer") or 0) for c in self.mis_chats())

    def buscar(self, usuario):
        """La persona con ese usuario exacto, con su `relacion` (amigo, enviada, recibida, ninguna)."""
        u = (usuario or "").strip().lstrip("@").lower()
        if not u:
            return None
        filas = self.sesion.pedir("POST", "rpc/buscar_persona", json={"p_usuario": u}) or []
        if filas:
            filas[0].setdefault("relacion", "ninguna")
        return filas[0] if filas else None

    def abrir(self, otro):
        r = self.sesion.pedir("POST", "rpc/abrir_chat", json={"p_otro": otro})
        return str(r).strip('"')

    def mensajes(self, chat, desde=0, limite=200):
        filtro = f"&id=gt.{int(desde)}" if desde else ""
        orden = "id.asc" if desde else "id.desc"

        def pedir(columnas):
            return self.sesion.pedir(
                "GET", f"mensajes?chat=eq.{chat}{filtro}&select={columnas}&order={orden}&limit={limite}") or []
        try:
            filas = pedir("id,autor,texto,pista,lista,creado" if Chat._con_lista else "id,autor,texto,pista,creado")
        except ErrorNube:
            if not Chat._con_lista:
                raise
            Chat._con_lista = False       # la base aún no tiene tarjetas de lista
            filas = pedir("id,autor,texto,pista,creado")
        for f in filas:
            f["fecha"] = _fecha(f.get("creado"))
            if f.get("pista"):
                f["pista"] = pista_jugable(f["pista"])
        return filas if desde else list(reversed(filas))

    def enviar(self, chat, texto="", pista=None, lista=None):
        """`lista`: la tarjeta de una lista compartida {codigo, nombre, canciones, rol}."""
        cuerpo = {"chat": chat, "texto": (texto or "").strip()}
        if pista is not None:
            cuerpo["pista"] = para_nube(pista)
        if lista is not None:
            cuerpo["lista"] = lista
        filas = self.sesion.pedir("POST", "mensajes", json=cuerpo,
                                  cabeceras={"Prefer": "return=representation"})
        m = filas[0]
        m["fecha"] = _fecha(m.get("creado"))
        if m.get("pista"):
            m["pista"] = pista_jugable(m["pista"])
        return m

    def marcar_leido(self, chat):
        try:
            self.sesion.pedir("POST", "rpc/marcar_leido", json={"p_chat": chat})
        except Exception:  # noqa: BLE001
            pass

    def mezcla(self, chat):
        return self.sesion.pedir("POST", "rpc/mezcla", json={"p_chat": chat}) or {}

    # ------------------------------------------------------------ «visto» (supabase/visto_mensajes.sql)
    def visto(self, chat):
        """{activo, mias, visto, ultimo_mio, ultimo_mio_visto} o None (base vieja o sin conexión)."""
        if not Chat._con_visto:
            return None
        try:
            return visto_de(self.sesion.pedir("POST", "rpc/chat_visto", json={"p_chat": chat}))
        except Exception:  # noqa: BLE001 - sin «visto» el chat sigue como siempre
            return None

    def ajuste_confirmaciones(self):
        return self.sesion.pedir("POST", "rpc/mi_ajuste_confirmaciones", json={}) is not False

    def ajustar_confirmaciones(self, activar):
        return self.sesion.pedir("POST", "rpc/ajustar_confirmaciones", json={"p_activar": bool(activar)}) is not False

    # ------------------------------------------------------------ chat musical (supabase/chat_musical.sql)
    def lo_que_los_dos_aman(self, otro, limite=5):
        """Hasta 5 canciones que les gustan a los dos (solo las coincidencias). Ver `en_comun_de`."""
        r = self.sesion.pedir("POST", "rpc/lo_que_los_dos_aman", json={"p_otro": otro, "p_limite": limite})
        return en_comun_de(r)

    def mezcla_con(self, otro, chat=None):
        """{permitido, motivo, afinidad, comunes, mias, suyas, artistas_comunes}. Con una base vieja (sin
        chat_musical.sql) y un `chat`, la «Mezcla» de siempre."""
        try:
            r = self.sesion.pedir("POST", "rpc/mezcla_con", json={"p_otro": otro})
            return r if isinstance(r, dict) else {}
        except SinConexion:
            raise
        except ErrorNube:
            if not chat:
                raise
            return dict(self.mezcla(chat) or {}, permitido=True, antigua=True)

    def escuchando_amigos(self):
        """Lo que suenan mis amigos ahora: {id: escuchando}."""
        filas = self.sesion.pedir("POST", "rpc/escuchando_amigos", json={}) or []
        r = {}
        for f in filas:
            e = escuchando_de(f)
            if e:
                r[e["id"]] = e
        return r

    def poner_escuchando(self, pista, sala=None):
        """Sube lo que suena (None: nada). Devuelve si se muestra (False con el ajuste apagado)."""
        r = self.sesion.pedir("POST", "rpc/poner_escuchando",
                              json={"p_pista": para_subir_escuchando(pista) if pista else None, "p_sala": sala})
        return r is not False

    def quitar_escuchando(self):
        self.sesion.pedir("POST", "rpc/quitar_escuchando", json={})

    def ajuste_escuchando(self):
        return self.sesion.pedir("POST", "rpc/mi_ajuste_escuchando", json={}) is not False

    def ajustar_escuchando(self, mostrar):
        return self.sesion.pedir("POST", "rpc/ajustar_escuchando", json={"p_mostrar": bool(mostrar)}) is not False


def mix_de_mezcla(m, nombre_amigo, chat):
    comunes = [x for x in m.get("comunes") or [] if isinstance(x, dict)]
    resto = [x for x in m.get("mezcla") or [] if isinstance(x, dict)]
    pistas, vistas = [], set()
    i = j = 0
    while i < len(comunes) or j < len(resto):
        tanda = []
        if i < len(comunes):
            tanda.append(comunes[i])
            i += 1
        for _ in range(2):
            if j < len(resto):
                tanda.append(resto[j])
                j += 1
        for p in tanda:
            x = pista_jugable(p)
            if x["video_id"] and x["video_id"] not in vistas:
                vistas.add(x["video_id"])
                pistas.append(x)
    afinidad = int(m.get("afinidad") or 0)
    artistas = [str(a) for a in m.get("artistas_comunes") or []]
    miniaturas = []
    for p in pistas:
        if p.get("miniatura") and p["miniatura"] not in miniaturas:
            miniaturas.append(p["miniatura"])
        if len(miniaturas) == 4:
            break
    sub = f"Coinciden en un {afinidad} %"
    if artistas:
        sub += " · Los dos escuchan a " + ", ".join(artistas[:3])
    return {"tipo": "mix", "id": f"mezcla_{chat}", "titulo": f"Tu mezcla con {nombre_amigo}",
            "subtitulo": sub, "miniatura": miniaturas[0] if miniaturas else "",
            "miniaturas": miniaturas, "color": "#FF5C8A", "pistas": pistas, "total": len(pistas),
            "artistas": artistas, "afinidad": afinidad, "minutos": 0}


# ================================================================ fragmentos
# Un FRAGMENTO de canción en el chat (igual que app/lib/nucleo/fragmento_chat.dart): viaja como un mensaje
# con canción que lleva dentro la clave `fragmento` {inicio, duracion (≤30 s), verso}. Las versiones de antes
# ven una canción normal y la tocan entera.
FRAGMENTO = "fragmento"
FRAG_MIN, FRAG_MAX, FRAG_DEFECTO = 5, 30, 15
FRAG_MAX_INICIO = 3600
FRAG_MAX_VERSO = 160
FRAG_DURACIONES = (10, 15, 20, 30)


def _entero(v, defecto=0):
    try:
        return int(round(float(v)))
    except (TypeError, ValueError):
        return defecto


def verso_valido(v):
    t = re.sub(r"\s+", " ", str(v or "")).strip()
    return t if len(t) <= FRAG_MAX_VERSO else t[:FRAG_MAX_VERSO - 1].rstrip() + "…"


def fragmento_de(pista):
    """{inicio, duracion, verso} o None (las dedicatorias no cuentan: llevan su propia tarjeta)."""
    if not isinstance(pista, dict) or isinstance(pista.get("dedicatoria"), dict):
        return None
    d = pista.get(FRAGMENTO)
    if not isinstance(d, dict):
        return None
    dur = _entero(d.get("duracion"))
    return {"inicio": max(0, min(FRAG_MAX_INICIO, _entero(d.get("inicio")))),
            "duracion": FRAG_DEFECTO if dur <= 0 else max(FRAG_MIN, min(FRAG_MAX, dur)),
            "verso": verso_valido(d.get("verso"))}


def pista_limpia(pista):
    """La canción sin fragmento ni dedicatoria (lo que suena o se guarda)."""
    return {k: v for k, v in (pista or {}).items() if k not in (FRAGMENTO, "dedicatoria")}


def con_fragmento(pista, inicio, duracion=FRAG_DEFECTO, verso=""):
    f = fragmento_de({FRAGMENTO: {"inicio": inicio, "duracion": duracion, "verso": verso}})
    d = {"inicio": f["inicio"], "duracion": f["duracion"]}
    if f["verso"]:
        d["verso"] = f["verso"]
    return dict(pista_limpia(pista), **{FRAGMENTO: d})


def tiempo(segundos):
    s = max(0, int(segundos or 0))
    h, m, r = s // 3600, (s % 3600) // 60, s % 60
    return f"{h}:{m:02d}:{r:02d}" if h else f"{m}:{r:02d}"


def tramo(f):
    return f"{tiempo(f['inicio'])} – {tiempo(f['inicio'] + f['duracion'])}"


def vista_previa_fragmento(pista):
    f = fragmento_de(pista)
    t = str((pista or {}).get("titulo") or "").strip()
    cuando = f" ({tiempo(f['inicio'])})" if f else ""
    return f"🎵 Fragmento · {t}{cuando}" if t else f"🎵 Un fragmento{cuando}"


def segundos_de(v):
    """'3:25' -> 205, 205 -> 205, nada -> 0."""
    if isinstance(v, (int, float)):
        return int(v)
    total = 0
    for parte in str(v or "").strip().split(":"):
        if not parte.strip().isdigit():
            return 0
        total = total * 60 + int(parte)
    return total


def ajustar_inicio(inicio, duracion, total):
    i = max(0, min(FRAG_MAX_INICIO, int(inicio)))
    return i if total <= 0 else max(0, min(i, max(0, total - duracion)))


def verso_en(lineas, segundo, desfase_ms=0):
    """La línea de la letra que suena en `segundo` ([(ms, texto)]), o ''."""
    ms = segundo * 1000 + desfase_ms
    verso = ""
    for t, texto in lineas or []:
        if t > ms + 400:
            break
        if str(texto).strip():
            verso = str(texto).strip()
    return verso_valido(verso)


def versos_tocables(lineas, desfase_ms=0):
    r = []
    for t, texto in lineas or []:
        limpio = str(texto).strip()
        if not limpio or (r and r[-1][1] == limpio):
            continue
        r.append((max(0, int((t - desfase_ms) // 1000)), verso_valido(limpio)))
    return r


def forma_de_onda(semilla, n):
    """Barras de adorno (0.18..1), siempre las mismas para la misma canción."""
    h = 2166136261
    for c in str(semilla).encode("utf-8"):
        h = ((h ^ c) * 16777619) & 0xFFFFFFFF
    azar = random.Random(h)
    r, previo = [], 0.5
    for i in range(n):
        ola = 0.55 + 0.3 * math.sin(i / n * math.pi * 3 + (h % 7))
        previo = max(0.18, min(1.0, previo * 0.45 + (ola + (azar.random() - 0.5) * 0.5) * 0.55))
        r.append(previo)
    return r


# ================================================================ invitación a «Escuchar juntos»
_ENLACE_SALA = re.compile(r"caudal://juntos\?sala=([A-Z0-9]{6})")
_CANCION_INV = re.compile(r"«([^»]{1,150})»")


def texto_invitacion(codigo, titulo=""):
    t = (titulo or "").strip()
    return (f"🎧 ¡Escuchemos juntos{f' «{t}»' if t else ''}! Entra en mi sala con el código {codigo} "
            f"o con este enlace: caudal://juntos?sala={codigo}")


def invitacion_de(texto):
    """{codigo, titulo} si el texto es una invitación (empieza con 🎧 y trae el enlace), o None."""
    texto = str(texto or "")
    m = _ENLACE_SALA.search(texto)
    if not m or not texto.startswith("🎧"):
        return None
    c = _CANCION_INV.search(texto)
    return {"codigo": m.group(1), "titulo": c.group(1) if c else ""}


# ================================================================ lo que los dos aman y la mezcla
def en_comun_de(r):
    """{permitido, motivo, canciones (≤5)}."""
    if not isinstance(r, dict):
        return {"permitido": False, "motivo": "no_disponible", "canciones": []}
    canciones = [pista_jugable(c) for c in r.get("canciones") or [] if isinstance(c, dict)]
    return {"permitido": r.get("permitido") is True, "motivo": str(r.get("motivo") or ""),
            "canciones": [c for c in canciones if c["video_id"]][:5]}


def explicacion_en_comun(motivo, nombre):
    if not motivo:
        return ""
    if motivo == "privado":
        return f"El perfil de {nombre} es privado: cuando sean amigos podrán ver lo que tienen en común."
    if motivo == "ocultas":
        return f"{nombre} prefiere no mostrar lo que escucha, así que no se pueden comparar sus gustos."
    return "Ahora no se pueden comparar sus gustos."


def cola_mezcla(m):
    """Lo común primero y luego por turnos lo mío y lo suyo, sin repetir."""
    m = m or {}
    if m.get("antigua") or (m.get("mias") is None and m.get("suyas") is None):
        return list(mix_de_mezcla(m, "", "")["pistas"])
    comunes, mias, suyas = ([x for x in m.get(k) or [] if isinstance(x, dict)] for k in ("comunes", "mias", "suyas"))
    r, vistas = [], set()

    def sumar(p):
        x = pista_jugable(p)
        if x["video_id"] and x["video_id"] not in vistas:
            vistas.add(x["video_id"])
            r.append(x)
    for p in comunes:
        sumar(p)
    for i in range(max(len(mias), len(suyas))):
        if i < len(mias):
            sumar(mias[i])
        if i < len(suyas):
            sumar(suyas[i])
    return r


def mix_de_mezcla_con(m, nombre, ident):
    pistas = cola_mezcla(m)
    afinidad = int((m or {}).get("afinidad") or 0)
    artistas = [str(a) for a in (m or {}).get("artistas_comunes") or []]
    miniaturas = []
    for p in pistas:
        if p.get("miniatura") and p["miniatura"] not in miniaturas:
            miniaturas.append(p["miniatura"])
        if len(miniaturas) == 4:
            break
    sub = f"Coinciden en un {afinidad} %"
    if artistas:
        sub += " · Los dos escuchan a " + ", ".join(artistas[:3])
    return {"tipo": "mix", "id": f"mezcla_{ident}", "titulo": f"Nuestra mezcla con {nombre}",
            "subtitulo": sub, "miniatura": miniaturas[0] if miniaturas else "",
            "miniaturas": miniaturas, "color": "#FF5C8A", "pistas": pistas, "total": len(pistas),
            "artistas": artistas, "afinidad": afinidad, "minutos": 0}


# ================================================================ escuchando ahora
def escuchando_de(f):
    """Lo que suena un amigo: {id, usuario, nombre, visible, pista, sala, actualizado (epoch)} o None."""
    if not isinstance(f, dict) or not isinstance(f.get("pista"), dict) or not f.get("id"):
        return None
    p = dict(f["pista"])
    vid = str(p.get("video_id") or "")
    if not vid:
        return None
    p = pista_jugable(p)
    sala = str(f.get("sala") or "").strip().upper()
    nombre = str(f.get("nombre") or "").strip()
    titulo, artista = str(p.get("titulo") or "").strip(), str(p.get("artista") or "").strip()
    return {"id": str(f["id"]), "usuario": str(f.get("usuario") or ""), "nombre": nombre,
            "visible": nombre or str(f.get("usuario") or ""), "pista": p,
            "sala": sala if re.fullmatch(r"[A-Z0-9]{6}", sala) else None,
            "cancion": f"{titulo} · {artista}" if artista else titulo,
            "actualizado": _fecha(f.get("actualizado")).timestamp()}


def para_subir_escuchando(p):
    """Solo lo sencillo: nunca rutas de archivos."""
    p = p or {}
    vid = str(p.get("video_id") or "")
    r = {"video_id": vid, "clave": f"yt:{vid}" if vid else "", "titulo": str(p.get("titulo") or ""),
         "artista": str(p.get("artista") or "")}
    if str(p.get("miniatura") or "").startswith("https://"):
        r["miniatura"] = p["miniatura"]
    if p.get("duracion") is not None:
        r["duracion"] = str(p["duracion"])
    return r


class PublicadorEscuchando:
    """Decide CUÁNDO subir lo que suena (igual que la app): al cambiar de canción o de sala, un repaso cada
    5 min con la misma, y tras 2 min en pausa se quita. Nunca más de una vez cada 20 s."""
    NADA, PUBLICAR, QUITAR = "nada", "publicar", "quitar"

    def __init__(self, repaso=300, pausa_larga=120, minimo=20):
        self.repaso, self.pausa_larga, self.minimo = repaso, pausa_larga, minimo
        self.reiniciar()

    def reiniciar(self):
        self._clave = self._sala = self._ultima = self._pausa_desde = None
        self._publicado = False

    @staticmethod
    def clave_de(p):
        v = str((p or {}).get("video_id") or "")
        return f"yt:{v}" if v else ""

    def decidir(self, pista, sonando, sala=None, ahora=None):
        ahora = time.time() if ahora is None else ahora
        clave = self.clave_de(pista)
        if not sonando or not clave:
            if not self._publicado:
                return self.NADA
            if not clave:
                return self.QUITAR
            if self._pausa_desde is None:
                self._pausa_desde = ahora
            return self.QUITAR if ahora - self._pausa_desde >= self.pausa_larga else self.NADA
        self._pausa_desde = None
        if self._ultima is not None and ahora - self._ultima < self.minimo:
            return self.NADA
        if not self._publicado or clave != self._clave or sala != self._sala:
            return self.PUBLICAR
        return self.PUBLICAR if ahora - self._ultima >= self.repaso else self.NADA

    def hecho(self, accion, pista=None, sala=None, ahora=None):
        ahora = time.time() if ahora is None else ahora
        if accion == self.PUBLICAR:
            self._clave, self._sala, self._ultima = self.clave_de(pista), sala, ahora
            self._publicado, self._pausa_desde = True, None
        elif accion == self.QUITAR:
            self._publicado = False
            self._clave = self._sala = self._pausa_desde = None
