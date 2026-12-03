# -*- coding: utf-8 -*-
"""Lo que se sabe de cada canción de tu biblioteca, junto en un solo lugar: si te gusta, si está
descargada, artista, género, ánimo, tempo y energía (del análisis del DJ, solo se lee), veces
escuchada, última escucha, cuándo la añadiste, duración y de dónde viene.

Lo usan las listas inteligentes, la búsqueda por ánimo y el «Ordenar» del modo selección (mismas
cuentas en la app: app/lib/nucleo/rasgos_biblioteca.dart)."""

import time

FUENTES = (("archivo", "Archivo en tu equipo"), ("youtube", "YouTube"),
           ("soundcloud", "SoundCloud"), ("otra", "Otra"))


def fuente_de(p):
    """'archivo' (descargada o importada), 'youtube', 'soundcloud' u 'otra'."""
    clave = str((p or {}).get("clave") or "")
    if clave.startswith("local:") or (p or {}).get("archivo"):
        return "archivo"
    if clave.startswith("yt:") or (p or {}).get("video_id"):
        return "youtube"
    if clave.startswith("sc:") or "soundcloud" in str((p or {}).get("url") or ""):
        return "soundcloud"
    return "otra"


def _vigente(a):
    """Un análisis que todavía vale (el del DJ acepta versiones viejas que ya traen tempo)."""
    from . import analisis_audio
    minima = getattr(analisis_audio, "VERSION_MINIMA", analisis_audio.VERSION_ANALISIS)
    try:
        return bool(a) and int(a.get("version") or 0) >= minima
    except (TypeError, ValueError):
        return False


def _num(v):
    try:
        f = float(v)
    except (TypeError, ValueError):
        return None
    return f if f == f else None


def camelot_de(analisis):
    """La tonalidad en notación Camelot (8A, 11B…) si el análisis la trae; si no, None."""
    if not analisis:
        return None
    for k in ("camelot", "tonalidad", "clave_camelot"):
        v = analisis.get(k)
        if v:
            return str(v).upper().strip()
    return None


def rasgos_de(p, *, me_gusta=False, descargada=False, analisis=None, reproducciones=0,
              ultima_escucha=None, agregada=None, conocidos=None):
    """Los rasgos de una pista (dict plano y serializable)."""
    from . import generos
    from .recomendador import animo_de
    a = analisis or {}
    bpm = _num(a.get("bpm"))
    energia = _num(a.get("energia"))
    return {
        "clave": (p or {}).get("clave") or "",
        "titulo": (p or {}).get("titulo") or "",
        "artista": (p or {}).get("artista") or ", ".join(
            x.get("nombre", "") for x in (p or {}).get("artistas") or []),
        "me_gusta": bool(me_gusta),
        "descargada": bool(descargada),
        "genero": generos.genero_de(p, conocidos) or "",
        "animo": animo_de(f"{(p or {}).get('titulo') or ''} {(p or {}).get('artista') or ''}"),
        "bpm": bpm if bpm and bpm > 0 else None,
        "tonalidad": camelot_de(a),
        "energia": energia,
        "reproducciones": int(reproducciones or 0),
        "ultima_escucha": ultima_escucha,
        "agregada": agregada,
        "duracion": int((p or {}).get("duracion") or 0) or None,
        "fuente": fuente_de(p),
    }


def biblioteca(col, ahora=None):
    """[(pista, rasgos)] de todo lo tuyo: descargas de audio, Tus me gusta y tus listas, sin repetir.
    Lee la colección y la caché del análisis de audio (sin calcular nada nuevo)."""
    from .analisis_audio import leer_cache
    ahora = ahora or time.time()
    cache = leer_cache(col)
    gustan = {f["clave"]: f["fecha"] for f in col.con.execute("SELECT clave, fecha FROM me_gusta")}
    agregadas = {}
    for f in col.con.execute("SELECT clave, MIN(agregada) a FROM lista_items GROUP BY clave"):
        agregadas[f["clave"]] = f["a"]
    escuchas = {f["clave"]: (f["n"], f["u"]) for f in col.con.execute(
        "SELECT clave, COUNT(*) n, MAX(fecha) u FROM reproducciones GROUP BY clave")}
    vistas, salida = set(), []

    def poner(p, fecha=None):
        c = p.get("clave")
        if not c or c in vistas:
            return
        vistas.add(c)
        a = cache.get(c) or cache.get(p.get("video_id") or "")
        if not _vigente(a):
            a = None
        fechas = [x for x in (fecha, gustan.get(c), agregadas.get(c)) if x]
        n, ultima = escuchas.get(c, (0, None))
        descargada = bool(p.get("archivo")) or col.esta_descargada(p)
        salida.append((p, rasgos_de(p, me_gusta=c in gustan, descargada=descargada, analisis=a,
                                    reproducciones=n, ultima_escucha=ultima,
                                    agregada=min(fechas) if fechas else None)))
    for p in col.descargadas(solo_audio=True):
        poner(p, p.get("fecha"))
    for p in col.lista_me_gusta():
        poner(p)
    for l in col.listas():
        for p in col.pistas_de_lista(l["id"]):
            poner(p)
    return salida


def rasgos_de_pistas(col, pistas):
    """Rasgos de unas pistas cualquiera (las de una lista, resultados de búsqueda…), para ordenar."""
    from .analisis_audio import leer_cache
    cache = leer_cache(col)
    claves = [p.get("clave") for p in pistas if p.get("clave")]
    gustan, escuchas, agregadas = {}, {}, {}
    for i in range(0, len(claves), 400):
        tanda = claves[i:i + 400]
        marcas = ",".join("?" * len(tanda))
        for f in col.con.execute(f"SELECT clave, fecha FROM me_gusta WHERE clave IN ({marcas})", tanda):
            gustan[f["clave"]] = f["fecha"]
        for f in col.con.execute(f"SELECT clave, COUNT(*) n, MAX(fecha) u FROM reproducciones "
                                 f"WHERE clave IN ({marcas}) GROUP BY clave", tanda):
            escuchas[f["clave"]] = (f["n"], f["u"])
        for f in col.con.execute(f"SELECT clave, MIN(agregada) a FROM lista_items WHERE clave IN ({marcas}) "
                                 "GROUP BY clave", tanda):
            agregadas[f["clave"]] = f["a"]
    salida = []
    for p in pistas:
        c = p.get("clave") or ""
        a = cache.get(c) or cache.get(p.get("video_id") or "")
        if not _vigente(a):
            a = None
        n, ultima = escuchas.get(c, (0, None))
        fechas = [x for x in (p.get("fecha") if c.startswith("local:") else None, gustan.get(c),
                              agregadas.get(c)) if x]
        salida.append(rasgos_de(p, me_gusta=c in gustan, descargada=bool(p.get("archivo")),
                                analisis=a, reproducciones=n, ultima_escucha=ultima,
                                agregada=min(fechas) if fechas else None))
    return salida
