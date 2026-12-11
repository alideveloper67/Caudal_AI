# -*- coding: utf-8 -*-
"""Grupos para hablar (igual que app/lib/nucleo/grupos.dart; reglas en supabase/grupos.sql).

Abiertos (cualquiera entra) y privados (con código). Dentro: texto, canciones y notas de voz. No hay
imágenes ni videos: la base no tiene dónde guardarlos y el almacén de audios solo acepta audio."""

import re
import time

from .chat import _fecha, pista_jugable
from .nube import ErrorNube, SinConexion

ALMACEN_AUDIOS = "audios-grupos"
MAX_SEGUNDOS_AUDIO = 180


def limpiar_codigo(c):
    """El código se escribe como sea: minúsculas, con espacios o guiones."""
    return re.sub(r"[^A-Z0-9]", "", str(c or "").upper())


def pista_para_grupo(p):
    """Lo justo para que la canción suene (la base descarta lo demás)."""
    p = p or {}
    artista = str(p.get("artista") or "")
    if not artista and isinstance(p.get("artistas"), list):
        artista = ", ".join(str(a.get("nombre") if isinstance(a, dict) else a) for a in p["artistas"] if a)
    try:
        dur = str(int(round(float(p.get("duracion") or 0))))
    except (TypeError, ValueError):
        dur = "0"
    return {"video_id": str(p.get("video_id") or ""), "titulo": str(p.get("titulo") or ""), "artista": artista,
            "miniatura": str(p.get("miniatura") or ""), "duracion": dur}


def vista_previa(g):
    u = g.get("ultimo_mensaje")
    if not isinstance(u, dict):
        n = int(g.get("miembros") or 0)
        return f"{n} {'persona' if n == 1 else 'personas'}"
    quien = u.get("nombre") or u.get("usuario") or ""
    # solo la primera línea (una encuesta trae varias: la pregunta y sus opciones)
    que = ("🎤 Nota de voz" if u.get("audio") else "♪ Una canción" if u.get("pista")
           else str(u.get("texto") or "").split("\n")[0])
    return f"{quien}: {que}" if quien else que


def modera(g):
    return (g or {}).get("rol") in ("dueno", "moderador")


# ================================================================ encuestas (supabase/grupos_encuestas.sql)
# Igual que en app/lib/nucleo/grupos.dart: la encuesta viaja como un mensaje de texto que empieza por
# MARCA_ENCUESTA (las versiones viejas lo leen tal cual) y sus datos se piden aparte.

MARCA_ENCUESTA = "📊 Encuesta:"
MIN_OPCIONES = 2
MAX_OPCIONES = 6
MAX_PREGUNTA = 200
MAX_TEXTO_OPCION = 80
SEGUNDOS_FRAGMENTO = 20
# (horas que acepta la base, cómo se dice)
CIERRES = ((1, "1 hora"), (24, "24 horas"), (72, "3 días"), (0, "Sin cierre"))


def parece_encuesta(m):
    """Solo un mensaje de texto con la marca (si alguien la escribe a mano, la base dirá que no hay nada)."""
    m = m or {}
    return not m.get("pista") and m.get("audio") is None and str(m.get("texto") or "").startswith(MARCA_ENCUESTA)


def opcion_cancion(p):
    return {"pista": dict(p or {})}


def opcion_texto(t):
    return {"texto": str(t or "")}


def _clave_opcion(o):
    if o.get("pista"):
        return "v:" + str(o["pista"].get("video_id") or "")
    return "t:" + str(o.get("texto") or "").strip().lower()


def _llena(o):
    return bool(o.get("pista")) or bool(str(o.get("texto") or "").strip())


def problema_encuesta(pregunta, opciones):
    """Lo que falta para poder publicarla, o None si está lista."""
    if len(str(pregunta or "").strip()) < 3:
        return "Escribe la pregunta (al menos 3 letras)."
    llenas = [o for o in opciones if _llena(o)]
    if len(llenas) < MIN_OPCIONES:
        return f"Pon al menos {MIN_OPCIONES} opciones."
    if len(llenas) > MAX_OPCIONES:
        return f"Una encuesta lleva como mucho {MAX_OPCIONES} opciones."
    if len({_clave_opcion(o) for o in llenas}) != len(llenas):
        return "Hay dos opciones iguales. Cambia una."
    return None


def _cuando(v):
    if not v:
        return None
    try:
        from datetime import datetime
        return datetime.fromisoformat(str(v).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def encuesta(d):
    """La encuesta como llega de la base, con lo que hace falta para pintarla."""
    d = dict(d or {})
    ops = []
    for o in d.get("opciones") or []:
        if not isinstance(o, dict):
            continue
        o = dict(o)
        if isinstance(o.get("pista"), dict):
            o["pista"] = pista_jugable(o["pista"])
        else:
            o["pista"] = None
        o["votantes"] = [v for v in (o.get("votantes") or []) if isinstance(v, dict)]
        o["titulo"] = (o["pista"].get("titulo") if o["pista"] else o.get("texto")) or ""
        o["artista"] = (o["pista"].get("artista") if o["pista"] else "") or ""
        ops.append(o)
    d["opciones"] = ops
    d["cierra_ts"] = _cuando(d.get("cierra"))
    return d


def abierta_ahora(e, ahora=None):
    ahora = time.time() if ahora is None else ahora
    return bool(e.get("abierta", True)) and (e.get("cierra_ts") is None or e["cierra_ts"] > ahora)


def parte(e, o):
    """Parte de la gente que eligió esa opción (0 a 1)."""
    n = int(e.get("votantes") or 0)
    return 0.0 if n <= 0 else max(0.0, min(1.0, int(o.get("votos") or 0) / n))


def porcentaje(e, o):
    return int(round(parte(e, o) * 100))


def mis_votos(e):
    return [o["n"] for o in e.get("opciones") or [] if o.get("mio")]


def al_tocar(e, n):
    """La elección tras tocar una opción: con una sola respuesta, tocar la elegida la quita."""
    ya = mis_votos(e)
    if e.get("varias"):
        return [x for x in ya if x != n] if n in ya else sorted(ya + [n])
    return [] if n in ya else [n]


def con_voto(e, elegidas):
    """Lo que se ve al instante al votar, antes de que conteste la base."""
    antes, ahora = set(mis_votos(e)), set(elegidas)
    nueva = dict(e)
    nueva["opciones"] = [dict(o, mio=o["n"] in ahora,
                              votos=max(0, int(o.get("votos") or 0) - (o["n"] in antes) + (o["n"] in ahora)))
                         for o in e.get("opciones") or []]
    nueva["votantes"] = max(0, int(e.get("votantes") or 0) - (1 if e.get("he_votado") else 0) + (1 if ahora else 0))
    nueva["he_votado"] = bool(ahora)
    return nueva


def tiempo_restante(seg):
    seg = max(0, int(seg))
    if seg < 60:
        return "menos de un minuto"
    if seg < 3600:
        return f"{seg // 60} min"
    if seg < 86400:
        return f"{seg // 3600} h"
    dias = -(-seg // 86400)
    return "1 día" if dias == 1 else f"{dias} días"


def texto_cierre(e, ahora=None):
    ahora = time.time() if ahora is None else ahora
    if not abierta_ahora(e, ahora):
        return "Cerrada"
    if e.get("cierra_ts") is None:
        return "Sin cierre"
    return "Cierra en " + tiempo_restante(e["cierra_ts"] - ahora)


def reglas(e):
    return " · ".join(("Varias respuestas" if e.get("varias") else "Una respuesta",
                       "Anónima" if e.get("anonima") else "Con nombres"))


def ganadoras(e):
    return [o for o in e.get("opciones") or [] if o.get("ganadora")]


def cancion_ganadora(e):
    """La canción ganadora (en un empate, la primera canción empatada)."""
    for o in ganadoras(e):
        if o.get("pista"):
            return o["pista"]
    return None


def canciones_por_votos(e):
    ops = sorted((o for o in e.get("opciones") or [] if o.get("pista")), key=lambda o: -int(o.get("votos") or 0))
    return [o["pista"] for o in ops]


def inicio_fragmento(p):
    """Hacia el 30 % de la canción (suele caer cerca del coro); desde el inicio si es muy corta."""
    try:
        d = int(float((p or {}).get("duracion") or 0))
    except (TypeError, ValueError):
        d = 0
    return 0 if d < 60 else max(0, min(600, round(d * 0.3)))


def texto_vistos(vistos, total):
    """«✓✓ Visto por 3», «✓✓ Visto por todos» o «✓» mientras nadie lo ve."""
    if vistos <= 0:
        return "✓"
    if total > 1 and vistos >= total:
        return "✓✓ Visto por todos"
    return f"✓✓ Visto por {vistos}"


def _mensaje(d):
    d = dict(d or {})
    if isinstance(d.get("pista"), dict):
        d["pista"] = pista_jugable(d["pista"])
    a = d.get("autor") if isinstance(d.get("autor"), dict) else {}
    d["autor"] = a
    d["visible"] = a.get("nombre") or a.get("usuario") or "Alguien que ya no está"
    d["fecha"] = _fecha(d.get("creado"))
    return d


class Grupos:
    def __init__(self, sesion):
        self.sesion = sesion

    @property
    def yo(self):
        return self.sesion.user_id

    def _rpc(self, nombre, **p):
        return self.sesion.rpc(nombre, **p)

    def mis_grupos(self):
        return [g for g in (self._rpc("mis_grupos") or []) if isinstance(g, dict)]

    def sin_leer(self):
        return sum(int(g.get("sin_leer") or 0) for g in self.mis_grupos())

    def explorar(self, busqueda="", desde=0):
        return [g for g in (self._rpc("grupos_explorar", p_busqueda=str(busqueda or "").strip(), p_desde=desde) or [])
                if isinstance(g, dict)]

    def crear(self, nombre, descripcion="", privado=False):
        return self._rpc("grupo_crear", p_nombre=str(nombre or "").strip(), p_descripcion=str(descripcion or "").strip(),
                         p_tipo="privado" if privado else "abierto")

    def ver(self, gid):
        r = self._rpc("grupo_ver", p_grupo=gid)
        return r if isinstance(r, dict) else None

    def unirse(self, gid):
        return self._rpc("grupo_unirse", p_grupo=gid)

    def unirse_con_codigo(self, codigo):
        return self._rpc("grupo_unirse_codigo", p_codigo=limpiar_codigo(codigo))

    def salir(self, gid):
        self._rpc("grupo_salir", p_grupo=gid)

    def mensajes(self, gid, antes=None, limite=50):
        """Del más viejo al más nuevo."""
        filas = self._rpc("grupo_mensajes", p_grupo=gid, p_antes=antes, p_limite=limite) or []
        return [_mensaje(d) for d in reversed(filas) if isinstance(d, dict)]

    def nuevos(self, gid, desde):
        return [_mensaje(d) for d in (self._rpc("grupo_mensajes_desde", p_grupo=gid, p_desde=desde) or [])
                if isinstance(d, dict)]

    def enviar(self, gid, texto="", pista=None, audio=None, audio_seg=0):
        r = self._rpc("grupo_enviar", p_grupo=gid, p_texto=str(texto or "").strip(),
                      p_pista=pista_para_grupo(pista) if pista else None, p_audio=audio,
                      p_audio_seg=max(1, min(MAX_SEGUNDOS_AUDIO, int(audio_seg or 1))) if audio else None)
        return _mensaje(r)

    def subir_audio(self, gid, datos, tipo="audio/mp4"):
        ext = "webm" if "webm" in tipo else "ogg" if "ogg" in tipo else "wav" if "wav" in tipo else "m4a"
        ruta = f"{gid}/{self.yo}/{int(time.time() * 1000)}.{ext}"
        self.sesion.subir_archivo(ALMACEN_AUDIOS, ruta, datos, tipo)
        return ruta

    def url_audio(self, ruta):
        return self.sesion.url_firmada(ALMACEN_AUDIOS, ruta)

    def leido(self, gid):
        try:
            self._rpc("grupo_leido", p_grupo=gid)
        except Exception:  # noqa: BLE001
            pass

    # ------------------------------------------------------------ «visto» (supabase/visto_mensajes.sql)
    _con_visto = True

    def vistos(self, gid, ids):
        """{id: (vistos, total)} de MIS mensajes (hasta los 100 más nuevos). {} con una base vieja o sin red."""
        ids = sorted({int(i) for i in ids if int(i) > 0})[-100:]
        if not ids or not self._con_visto:
            return {}
        try:
            filas = self._rpc("grupo_vistos", p_grupo=gid, p_ids=ids) or []
        except SinConexion:
            return {}
        except ErrorNube:
            self._con_visto = False
            return {}
        return {int(f["id"]): (int(f.get("vistos") or 0), int(f.get("total") or 0)) for f in filas if isinstance(f, dict)}

    def info_mensaje(self, mid):
        """Quién vio mi mensaje y cuándo: {total, vistos: [...], faltan: [...]}."""
        r = self._rpc("grupo_visto_mensaje", p_mensaje=mid)
        return r if isinstance(r, dict) else {}

    def reportar(self, mid, motivo=""):
        self._rpc("grupo_reportar", p_mensaje=mid, p_motivo=motivo)

    def accion(self, mid, accion):
        """borrar · ocultar · mostrar · fijar · desfijar"""
        self._rpc("grupo_mensaje_accion", p_mensaje=mid, p_accion=accion)

    def fijados(self, gid):
        return [_mensaje(d) for d in (self._rpc("grupo_fijados", p_grupo=gid) or []) if isinstance(d, dict)]

    def reportados(self, gid):
        return [_mensaje(d) for d in (self._rpc("grupo_reportados", p_grupo=gid) or []) if isinstance(d, dict)]

    def miembros(self, gid):
        return [d for d in (self._rpc("grupo_miembros_lista", p_grupo=gid) or []) if isinstance(d, dict)]

    def poner_rol(self, gid, usuario, moderador):
        self._rpc("grupo_poner_rol", p_grupo=gid, p_usuario=usuario, p_rol="moderador" if moderador else "miembro")

    def pasar_dueno(self, gid, usuario):
        self._rpc("grupo_pasar_dueno", p_grupo=gid, p_usuario=usuario)

    def silenciar(self, gid, usuario, minutos):
        self._rpc("grupo_silenciar", p_grupo=gid, p_usuario=usuario, p_minutos=int(minutos))

    def expulsar(self, gid, usuario):
        self._rpc("grupo_expulsar", p_grupo=gid, p_usuario=usuario)

    def editar(self, gid, nombre, descripcion):
        return self._rpc("grupo_editar", p_grupo=gid, p_nombre=str(nombre or "").strip(),
                         p_descripcion=str(descripcion or "").strip())

    def cambiar_codigo(self, gid):
        return str(self._rpc("grupo_cambiar_codigo", p_grupo=gid) or "").strip('"')

    def borrar(self, gid):
        self._rpc("grupo_borrar", p_grupo=gid)

    # ------------------------------------------------------------ encuestas
    def crear_encuesta(self, gid, pregunta, opciones, varias=False, anonima=False, horas=24):
        """Devuelve (mensaje, encuesta). `opciones`: opcion_cancion(p) / opcion_texto(t)."""
        limpias = []
        for o in opciones:
            if o.get("pista"):
                limpias.append({"pista": pista_para_grupo(o["pista"])})
            elif str(o.get("texto") or "").strip():
                limpias.append({"texto": str(o["texto"]).strip()})
        r = self._rpc("grupo_encuesta_crear", p_grupo=gid, p_pregunta=str(pregunta or "").strip(), p_opciones=limpias,
                      p_varias=bool(varias), p_anonima=bool(anonima), p_horas=int(horas))
        return _mensaje(r), encuesta((r or {}).get("encuesta"))

    def encuestas(self, gid, ids):
        """{id de mensaje: encuesta} de esos mensajes (los que no son encuesta no vuelven)."""
        vistos = []
        for i in ids:
            if isinstance(i, int) and i > 0 and i not in vistos:
                vistos.append(i)
        if not vistos:
            return {}
        filas = self._rpc("grupo_encuestas_ver", p_grupo=gid, p_mensajes=vistos[:100]) or []
        return {int(d["mensaje"]): encuesta(d) for d in filas if isinstance(d, dict) and d.get("mensaje")}

    def votar(self, eid, opciones):
        """Vacío = quitar el voto; votar otra vez cambia el voto."""
        return encuesta(self._rpc("grupo_encuesta_votar", p_encuesta=eid, p_opciones=[int(x) for x in opciones]))

    def cerrar_encuesta(self, eid):
        return encuesta(self._rpc("grupo_encuesta_cerrar", p_encuesta=eid))
