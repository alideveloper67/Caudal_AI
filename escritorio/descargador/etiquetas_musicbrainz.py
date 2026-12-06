# -*- coding: utf-8 -*-
"""Arreglar las etiquetas de lo descargado con MusicBrainz (mismas reglas en la app:
app/lib/nucleo/etiquetas_musicbrainz.dart).

* Se busca la grabación en MusicBrainz con SOLO título, artista y duración (nada más sale del
  equipo), a 1 petición por segundo y con un User-Agent que dice quiénes somos, como piden.
* De sus lanzamientos se elige el más «original» (oficial, álbum antes que recopilatorio, el más
  antiguo) y la carátula grande sale del Cover Art Archive.
* Se escribe con ffmpeg copiando el audio tal cual (`-c copy`): el sonido no se toca. El archivo
  nuevo se escribe aparte, se comprueba (mismo audio, mismas etiquetas) y solo entonces reemplaza
  al original; el original queda guardado en «respaldo_etiquetas» para poder deshacer.
"""

import json
import os
import re
import shutil
import subprocess
import threading
import time
import unicodedata

USER_AGENT = "Caudal/1.0 ( https://github.com/alideveloper67/Caudal_AI )"
API = "https://musicbrainz.org/ws/2/recording"
CAA = "https://coverartarchive.org"
CLAVE_RESPALDOS = "etiquetas_respaldos"
FORMATOS = {".mp3", ".m4a", ".mp4", ".flac", ".ogg", ".opus", ".wav", ".aac", ".webm", ".mka", ".wma"}
CON_PORTADA = {".mp3", ".m4a", ".mp4", ".flac"}          # ffmpeg puede incrustar la carátula aquí
SIN_ETIQUETAS = {".aac"}                                 # ADTS suelto: no guarda etiquetas

_cerrojo = threading.Lock()
_ultima = [0.0]


def _esperar_turno(intervalo=1.05):
    """Una petición por segundo para todo Caudal (lo que pide MusicBrainz)."""
    with _cerrojo:
        # En Windows time.monotonic() avanza a saltos de ~15 ms: tras un sleep exacto puede leer
        # algo menos del intervalo. Se espera hasta que el reloj lo marque de verdad.
        while True:
            falta = _ultima[0] + intervalo - time.monotonic()
            if falta <= 0:
                break
            time.sleep(max(falta, 0.005))
        _ultima[0] = time.monotonic()


# ================================================================ qué se pregunta

_ADORNOS = re.compile(
    r"\s*[\(\[][^\)\]]*(official|oficial|video|vídeo|lyrics?|letra|audio|hd|hq|4k|mv|visualizer|"
    r"remaster(ed)?|explicit|clean|en vivo|live|videoclip|clip)[^\)\]]*[\)\]]", re.I)
_SOBRA_ARTISTA = re.compile(r"\s*(-\s*topic|vevo|official|oficial)\s*$", re.I)


def limpiar(titulo, artista, duracion=0):
    """(título, artista) listos para preguntar: sin «(Official Video)», «Artista - Título» separado
    y sin el «- Topic» de los canales de YouTube."""
    t = _ADORNOS.sub("", str(titulo or "")).strip()
    a = _SOBRA_ARTISTA.sub("", str(artista or "")).strip()
    if " - " in t:
        izq, der = [x.strip() for x in t.split(" - ", 1)]
        if not a or _plano(a) in _plano(izq) or _plano(izq) in _plano(a):
            a, t = a or izq, der
    t = re.sub(r"\s*[\(\[]\s*(feat|ft)\.?[^\)\]]*[\)\]]", "", t, flags=re.I).strip()
    t = re.sub(r"\s+(feat|ft)\.?\s+.*$", "", t, flags=re.I).strip()
    return t, a


def _plano(t):
    t = unicodedata.normalize("NFD", str(t or "").lower())
    return re.sub(r"[^a-z0-9]+", " ", "".join(c for c in t if unicodedata.category(c) != "Mn")).strip()


def _lucene(t):
    return re.sub(r'([+\-&|!(){}\[\]^"~*?:\\/])', r"\\\1", t)


def consulta(titulo, artista, duracion=0):
    """La consulta de búsqueda (Lucene) para MusicBrainz."""
    t, a = limpiar(titulo, artista)
    partes = [f'recording:"{_lucene(t)}"']
    if a:
        partes.append(f'artist:"{_lucene(a)}"')
    if duracion and duracion > 20:
        ms = int(duracion * 1000)
        partes.append(f"dur:[{ms - 4000} TO {ms + 4000}]")
    return " AND ".join(partes)


def url_busqueda(titulo, artista, duracion=0, limite=25):
    from urllib.parse import urlencode
    return API + "?" + urlencode({"query": consulta(titulo, artista, duracion), "fmt": "json",
                                  "limit": str(limite)})


# ================================================================ leer la respuesta

def _anio(fecha):
    m = re.match(r"(\d{4})", str(fecha or ""))
    return int(m.group(1)) if m else None


def _artista(credito):
    return "".join((c.get("name") or (c.get("artist") or {}).get("name") or "") + (c.get("joinphrase") or "")
                   for c in credito or []).strip()


def _puntos_lanzamiento(r):
    """Cuanto menos, mejor: oficial, álbum, sin «recopilatorio/en vivo», el más antiguo."""
    grupo = r.get("release-group") or {}
    tipo = (grupo.get("primary-type") or "").lower()
    secundarios = [s.lower() for s in grupo.get("secondary-types") or []]
    puntos = 0
    if (r.get("status") or "").lower() != "official":
        puntos += 100
    puntos += {"album": 0, "ep": 10, "single": 20}.get(tipo, 30)
    if "compilation" in secundarios:
        puntos += 40
    if "live" in secundarios:
        puntos += 60
    if secundarios and not ({"compilation", "live"} & set(secundarios)):
        puntos += 25                                     # banda sonora, remix…
    anio = _anio(r.get("date"))
    puntos += (anio - 1900) / 1000 if anio else 0.5
    return puntos


def _pista_en(r):
    """(número, total) de la canción dentro del lanzamiento."""
    for m in r.get("media") or []:
        pistas = m.get("track") or m.get("tracks") or []
        if pistas:
            num = None
            # «number» puede ser «B1» en un vinilo: entonces vale la posición en el disco
            for v in (pistas[0].get("number"), pistas[0].get("position"),
                      (m.get("track-offset") + 1) if isinstance(m.get("track-offset"), int) else None):
                try:
                    num = int(str(v).strip())
                    break
                except (TypeError, ValueError):
                    continue
            total = m.get("track-count")
            return num, int(total) if total else None
    return None, None


_OTRA_VERSION = re.compile(r"karaoke|instrumental|en vivo|live|remix|cover|demo|acoustic|acústic|"
                           r"5\.1|mix|edit|version|versión|tribute|tributo|cappella|sped up|slowed", re.I)


def interpretar(datos, duracion=0, titulo="", artista=""):
    """Las propuestas (de más a menos fiable) de una respuesta de /ws/2/recording en JSON:
    [{'titulo', 'artista', 'album', 'anio', 'pista', 'pistas', 'mbid', 'lanzamiento', 'grupo',
      'portada', 'confianza' 0..1, 'duracion'}].

    Muchas grabaciones salen con puntuación 100 (la misma canción en recopilatorios, karaokes…):
    a igual confianza gana la que tiene un lanzamiento más «original» y más antiguo, y se castiga
    la grabación marcada como karaoke, en vivo, remix… salvo que el título pedido lo diga."""
    pedido = limpiar(titulo, artista)[0] if titulo else ""
    pedido_otra = bool(_OTRA_VERSION.search(str(titulo or "")))
    salida = []
    for rec in (datos or {}).get("recordings") or []:
        puntos = float(rec.get("score") or 0) / 100.0
        largo = (rec.get("length") or 0) / 1000.0
        if duracion and largo:
            dif = abs(largo - duracion)
            if dif > 10:
                continue                                  # otra grabación (otra duración)
            puntos *= 1.0 if dif <= 3 else 0.85
        elif duracion:
            puntos *= 0.9
        if pedido and _plano(pedido) not in _plano(rec.get("title")) \
                and _plano(rec.get("title")) not in _plano(pedido):
            puntos *= 0.8
        desambiguacion = f"{rec.get('disambiguation') or ''} {rec.get('title') or ''}"
        castigo = 0
        if _OTRA_VERSION.search(desambiguacion) and not pedido_otra:
            puntos *= 0.7
            castigo = 80
        lanzamientos = sorted(rec.get("releases") or [], key=_puntos_lanzamiento)
        r = lanzamientos[0] if lanzamientos else {}
        num, total = _pista_en(r)
        grupo = (r.get("release-group") or {}).get("id") or ""
        anio = _anio(r.get("date")) or _anio(rec.get("first-release-date"))
        estreno = _anio(rec.get("first-release-date")) or anio or 2100
        calidad = (_puntos_lanzamiento(r) if r else 200) + castigo
        salida.append({
            "titulo": rec.get("title") or "",
            "artista": _artista(rec.get("artist-credit")),
            "album": r.get("title") or "",
            "artista_album": _artista(r.get("artist-credit")) or _artista(rec.get("artist-credit")),
            "anio": anio,
            "pista": num, "pistas": total,
            "mbid": rec.get("id") or "",
            "lanzamiento": r.get("id") or "",
            "grupo": grupo,
            "portada": f"{CAA}/release/{r['id']}/front-1200" if r.get("id") else "",
            "portada_grupo": f"{CAA}/release-group/{grupo}/front-1200" if grupo else "",
            "confianza": round(min(1.0, puntos), 3),
            "duracion": largo,
            "_orden": (1.0 - min(1.0, puntos)) * 200 + calidad + (estreno - 1900) / 50.0,
        })
    salida.sort(key=lambda p: p["_orden"])
    for p in salida:
        p.pop("_orden", None)
    return salida


def es_fiable(propuesta, minimo=0.85):
    return bool(propuesta) and propuesta.get("confianza", 0) >= minimo


# ================================================================ internet

def _sesion():
    import requests
    s = requests.Session()
    s.headers.update({"User-Agent": USER_AGENT, "Accept": "application/json"})
    return s


def buscar(titulo, artista, duracion=0, sesion=None):
    """Propuestas de MusicBrainz para una canción (solo viaja título, artista y duración)."""
    s = sesion or _sesion()
    for intento in range(3):
        _esperar_turno()
        r = s.get(url_busqueda(titulo, artista, duracion), timeout=20)
        if r.status_code == 503 and intento < 2:          # demasiado rápido: esperar y repetir
            time.sleep(2 + intento * 2)
            continue
        r.raise_for_status()
        return interpretar(r.json(), duracion, titulo, artista)
    return []


def bajar_portada(propuesta, sesion=None):
    """Los bytes de la carátula grande (JPEG/PNG) del lanzamiento o de su grupo, o None."""
    s = sesion or _sesion()
    for url in (propuesta.get("portada"), propuesta.get("portada_grupo")):
        if not url:
            continue
        _esperar_turno()
        try:
            r = s.get(url, timeout=30, allow_redirects=True)
        except Exception:  # noqa: BLE001
            continue
        if r.status_code == 200 and r.content[:3] in (b"\xff\xd8\xff", b"\x89PN"):
            return r.content
    return None


# ================================================================ leer y escribir con ffmpeg

def _ffprobe(ffmpeg):
    if not ffmpeg:
        return None
    carpeta, nombre = os.path.split(ffmpeg)
    probe = os.path.join(carpeta, nombre.replace("ffmpeg", "ffprobe"))
    return probe if os.path.exists(probe) else shutil.which("ffprobe")


def _correr(cmd, timeout=120):
    banderas = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    return subprocess.run(cmd, capture_output=True, timeout=timeout, creationflags=banderas)


def leer(archivo, ffmpeg):
    """{'etiquetas': {...}, 'audio': {codec, hz, canales}, 'duracion', 'portada': bool} o None."""
    probe = _ffprobe(ffmpeg)
    if not probe:
        return None
    try:
        r = _correr([probe, "-v", "error", "-print_format", "json", "-show_format", "-show_streams", archivo], 60)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    d = json.loads(r.stdout.decode("utf-8", "replace") or "{}")
    fmt = d.get("format") or {}
    etiquetas = {k.lower(): v for k, v in (fmt.get("tags") or {}).items()}
    audio = next((s for s in d.get("streams") or [] if s.get("codec_type") == "audio"), None)
    for s in d.get("streams") or []:                  # ogg/opus: las etiquetas van en la pista
        if s.get("codec_type") == "audio":
            for k, v in (s.get("tags") or {}).items():
                etiquetas.setdefault(k.lower(), v)
    portada = any(s.get("codec_type") == "video" and (s.get("disposition") or {}).get("attached_pic")
                  for s in d.get("streams") or [])
    return {"etiquetas": etiquetas,
            "audio": {"codec": (audio or {}).get("codec_name"), "hz": (audio or {}).get("sample_rate"),
                      "canales": (audio or {}).get("channels")} if audio else None,
            "duracion": float(fmt.get("duration") or 0), "portada": portada}


def etiquetas_actuales(archivo, ffmpeg):
    """Lo que el archivo dice hoy, con los nombres de Caudal."""
    info = leer(archivo, ffmpeg) or {}
    e = info.get("etiquetas") or {}
    pista = str(e.get("track") or "")
    return {"titulo": e.get("title") or "", "artista": e.get("artist") or "", "album": e.get("album") or "",
            "anio": _anio(e.get("date") or e.get("year")), "pista": _numero(pista.split("/")[0]),
            "portada": bool(info.get("portada"))}


def _numero(t):
    try:
        return int(str(t).strip())
    except (TypeError, ValueError):
        return None


def metadatos(cambios):
    """Pares -metadata de ffmpeg para los campos que cambian."""
    salida = []
    if cambios.get("titulo"):
        salida += ["-metadata", f"title={cambios['titulo']}"]
    if cambios.get("artista"):
        salida += ["-metadata", f"artist={cambios['artista']}"]
    if cambios.get("album"):
        salida += ["-metadata", f"album={cambios['album']}"]
    if cambios.get("artista_album"):
        salida += ["-metadata", f"album_artist={cambios['artista_album']}"]
    if cambios.get("anio"):
        salida += ["-metadata", f"date={cambios['anio']}"]
    if cambios.get("pista"):
        total = f"/{cambios['pistas']}" if cambios.get("pistas") else ""
        salida += ["-metadata", f"track={cambios['pista']}{total}"]
    return salida


def comando(ffmpeg, origen, destino, cambios, portada=None):
    """La orden de ffmpeg que reescribe las etiquetas copiando el audio sin recomprimir."""
    ext = os.path.splitext(origen)[1].lower()
    cmd = [ffmpeg, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", origen]
    if portada and ext in CON_PORTADA:
        cmd += ["-i", portada, "-map", "0:a", "-map", "1:0", "-c", "copy",
                "-disposition:v:0", "attached_pic", "-metadata:s:v", "title=Album cover",
                "-metadata:s:v", "comment=Cover (front)"]
    else:
        cmd += ["-map", "0:a", "-map", "0:v?", "-c", "copy"] if ext in CON_PORTADA else ["-map", "0:a", "-c", "copy"]
    cmd += ["-map_metadata", "0"] + metadatos(cambios)
    if ext == ".mp3":
        cmd += ["-id3v2_version", "3"]
    if ext in (".m4a", ".mp4"):
        cmd += ["-movflags", "+faststart"]
    if ext in (".ogg", ".opus"):
        # en Ogg las etiquetas viven en la pista de audio: se escriben ahí también
        cmd += [x.replace("-metadata", "-metadata:s:a:0") if x == "-metadata" else x for x in metadatos(cambios)]
    cmd.append(destino)
    return cmd


def huella_audio(archivo, ffmpeg):
    """MD5 de los paquetes de audio (sin decodificar): igual antes y después si no se tocó el sonido."""
    try:
        r = _correr([ffmpeg, "-hide_banner", "-nostdin", "-loglevel", "error", "-i", archivo, "-map", "0:a:0",
                     "-c", "copy", "-f", "md5", "-"], 180)
    except (OSError, subprocess.SubprocessError):
        return None
    return r.stdout.decode().strip() if r.returncode == 0 else None


def carpeta_respaldo(col):
    base = os.path.dirname(str(col.archivo)) if str(col.archivo) != ":memory:" else os.path.join(
        os.path.expanduser("~"), ".caudal_pruebas")
    ruta = os.path.join(base, "respaldo_etiquetas")
    os.makedirs(ruta, exist_ok=True)
    return ruta


class ErrorEtiquetas(Exception):
    pass


def aplicar(archivo, cambios, ffmpeg, portada_bytes=None, carpeta_respaldos=None):
    """Escribe las etiquetas. Devuelve la ruta del respaldo del original.

    1. Se escribe un archivo nuevo junto al original (`.caudal-nuevo`), con el audio copiado.
    2. Se comprueba: el audio es idéntico (MD5 de los paquetes), dura lo mismo y dice lo pedido.
    3. Solo entonces el original pasa a la carpeta de respaldo y el nuevo ocupa su lugar.
    Si algo falla, el original no se toca."""
    ext = os.path.splitext(archivo)[1].lower()
    if ext in SIN_ETIQUETAS:
        raise ErrorEtiquetas("Este formato (AAC suelto) no guarda etiquetas.")
    if not os.path.isfile(archivo):
        raise ErrorEtiquetas("El archivo ya no está en el disco.")
    carpeta, nombre = os.path.split(archivo)
    base = os.path.splitext(nombre)[0]
    nuevo = os.path.join(carpeta, f"{base}.caudal-nuevo{ext}")
    tapa = None
    try:
        if portada_bytes and ext in CON_PORTADA:
            tapa = os.path.join(carpeta, f"{base}.caudal-portada"
                                + (".png" if portada_bytes[:3] == b"\x89PN" else ".jpg"))
            with open(tapa, "wb") as f:
                f.write(portada_bytes)
        r = _correr(comando(ffmpeg, archivo, nuevo, cambios, tapa), 300)
        if r.returncode != 0 or not os.path.isfile(nuevo) or os.path.getsize(nuevo) == 0:
            raise ErrorEtiquetas("ffmpeg no pudo escribir las etiquetas: "
                                 + r.stderr.decode("utf-8", "replace")[-200:].strip())
        antes, despues = huella_audio(archivo, ffmpeg), huella_audio(nuevo, ffmpeg)
        if not antes or antes != despues:
            raise ErrorEtiquetas("El audio del archivo nuevo no salió idéntico; no se cambió nada.")
        info_a, info_n = leer(archivo, ffmpeg), leer(nuevo, ffmpeg)
        if info_a and info_n and abs(info_a["duracion"] - info_n["duracion"]) > 0.5:
            raise ErrorEtiquetas("El archivo nuevo no dura lo mismo; no se cambió nada.")
        if info_n is not None and cambios.get("titulo") \
                and (info_n["etiquetas"].get("title") or "") != cambios["titulo"]:
            raise ErrorEtiquetas("Las etiquetas no quedaron escritas; no se cambió nada.")
        respaldos = carpeta_respaldos or os.path.join(carpeta, ".caudal-respaldo")
        os.makedirs(respaldos, exist_ok=True)
        respaldo = os.path.join(respaldos, f"{int(time.time() * 1000)}_{nombre}")
        shutil.move(archivo, respaldo)
        try:
            os.replace(nuevo, archivo)
        except OSError:
            shutil.move(respaldo, archivo)                # vuelve el original
            raise
        return respaldo
    finally:
        for resto in (nuevo, tapa):
            if resto and os.path.exists(resto):
                try:
                    os.remove(resto)
                except OSError:
                    pass


def deshacer(archivo, respaldo):
    """Devuelve el original guardado a su sitio."""
    if not respaldo or not os.path.isfile(respaldo):
        raise ErrorEtiquetas("La copia del original ya no está.")
    os.replace(respaldo, archivo) if os.path.splitdrive(respaldo)[0] == os.path.splitdrive(archivo)[0] \
        else shutil.move(respaldo, archivo)


# ================================================================ cambios propuestos

CAMPOS = (("titulo", "Título"), ("artista", "Artista"), ("album", "Álbum"), ("anio", "Año"),
          ("pista", "N.º de pista"))


def cambios_propuestos(actuales, propuesta):
    """{campo: (antes, después)} de lo que de verdad cambia."""
    salida = {}
    for campo, _t in CAMPOS:
        nuevo = propuesta.get(campo)
        viejo = actuales.get(campo)
        if nuevo in (None, ""):
            continue
        if str(viejo or "").strip() != str(nuevo).strip():
            salida[campo] = (viejo, nuevo)
    return salida


def anotar_respaldo(col, archivo, respaldo, descarga_id, antes):
    lista = col.estado(CLAVE_RESPALDOS, None) or []
    lista.append({"archivo": archivo, "respaldo": respaldo, "descarga_id": descarga_id,
                  "antes": antes, "fecha": time.time()})
    col.guardar_estado(CLAVE_RESPALDOS, lista[-500:])


def respaldos(col):
    return [r for r in (col.estado(CLAVE_RESPALDOS, None) or []) if os.path.isfile(r.get("respaldo") or "")]


def vaciar_respaldos(col):
    """Borra las copias de los originales (cuando ya todo está bien). Devuelve bytes liberados."""
    total = 0
    for r in col.estado(CLAVE_RESPALDOS, None) or []:
        try:
            total += os.path.getsize(r["respaldo"])
            os.remove(r["respaldo"])
        except OSError:
            pass
    col.guardar_estado(CLAVE_RESPALDOS, [])
    return total


DIAS_RESPALDO = 30


def caducar_respaldos(col, ahora=None, dias=DIAS_RESPALDO):
    """Las copias de los originales se borran solas a los 30 días (antes de eso se puede deshacer).
    Se llama al abrir Caudal. Devuelve cuántas copias se borraron."""
    ahora = time.time() if ahora is None else ahora
    limite = ahora - dias * 86400
    quedan, borradas = [], 0
    for r in col.estado(CLAVE_RESPALDOS, None) or []:
        try:
            viejo = float(r.get("fecha") or 0) < limite
        except (TypeError, ValueError):
            viejo = False
        if not viejo:
            quedan.append(r)
            continue
        try:
            if os.path.isfile(r.get("respaldo") or ""):
                os.remove(r["respaldo"])
            borradas += 1
        except OSError:
            quedan.append(r)               # si no se pudo borrar (archivo en uso), se reintenta otro día
    if borradas:
        col.guardar_estado(CLAVE_RESPALDOS, quedan)
    return borradas


def poner_en_coleccion(col, descarga_id, titulo=None, artista=None):
    """Lo que enseña Caudal (título y artista de la descarga) sigue a la etiqueta nueva."""
    if not descarga_id:
        return
    if titulo:
        col.con.execute("UPDATE descargas SET titulo = ? WHERE id = ?", (titulo, descarga_id))
    if artista:
        col.con.execute("UPDATE descargas SET autor = ? WHERE id = ?", (artista, descarga_id))
    col.con.commit()
