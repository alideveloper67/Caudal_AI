# -*- coding: utf-8 -*-
"""Tu ADN musical: cómo es tu música en una tarjeta (sin Qt).

Géneros, energía, a qué horas escuchas, tus artistas y tu época, sacados de las escuchas de los últimos
90 días guardadas en esta PC (sin red). La energía es la medida por el análisis de audio cuando la hay; si
no, se estima por el género y el ánimo del título. Mismas cuentas que en el teléfono
(app/lib/nucleo/adn_musical.dart). La tarjeta que se comparte está en ui/adn_musical.py."""

from datetime import datetime, timedelta

from . import generos, mixes

DIAS = 90
MINIMO_ESCUCHAS = 10                  # con menos, la tarjeta no diría nada tuyo

NOMBRES_GENERO = {
    "cumbia": "Cumbia", "salsa": "Salsa", "bachata": "Bachata y merengue", "urbano": "Urbano",
    "hiphop": "Hip hop", "rock": "Rock", "pop": "Pop", "balada": "Baladas", "regional": "Regional mexicano",
    "electronica": "Electrónica", "folclore": "Folclore", "clasica": "Clásica y jazz", "kpop": "K-pop",
    "vallenato": "Vallenato",
}

# energía típica de cada género (0..1), para cuando el análisis de audio aún no la midió
ENERGIA_GENERO = {
    "electronica": 0.88, "urbano": 0.82, "kpop": 0.80, "rock": 0.78, "hiphop": 0.76, "cumbia": 0.74,
    "salsa": 0.72, "pop": 0.64, "vallenato": 0.62, "regional": 0.60, "bachata": 0.55, "folclore": 0.50,
    "balada": 0.34, "clasica": 0.26,
}
ENERGIA_ANIMO = {"fiesta": 0.12, "triste": -0.15, "romantica": -0.06}
ENERGIA_NEUTRA = 0.55

FRANJAS = {"madrugada": "de madrugada", "mañana": "por la mañana", "tarde": "por la tarde", "noche": "de noche"}


def franja_de_hora(h):
    if h < 6:
        return "madrugada"
    if h < 12:
        return "mañana"
    if h < 19:
        return "tarde"
    return "noche"


def nombre_energia(e):
    """El nombre de una energía 0..100."""
    if e < 35:
        return "Tranquila"
    if e < 55:
        return "Equilibrada"
    if e < 72:
        return "Con chispa"
    return "A tope"


def nombre_variedad(r):
    """Cuánto exploras: artistas distintos por escucha."""
    if r >= 0.45:
        return "Exploras sin parar"
    if r >= 0.2:
        return "Entre lo tuyo y lo nuevo"
    return "Fiel a lo tuyo"


def nombre_decada(d):
    """1980 → «Años 80», 2010 → «Años 2010»."""
    return f"Años {d % 100:02d}" if d < 2000 else f"Años {d}"


def energia_de(pista, medida=None):
    """La energía 0..1 de una canción: la medida, o la estimada por su género y el ánimo de su título."""
    if medida is not None:
        try:
            m = float(medida)
            if 0 <= m <= 1:
                return m
        except (TypeError, ValueError):
            pass
    from .recomendador import animo_de
    g = generos.genero_de(pista) or ""
    e = ENERGIA_GENERO.get(g, ENERGIA_NEUTRA)
    e += ENERGIA_ANIMO.get(animo_de(f"{(pista or {}).get('titulo') or ''} {(pista or {}).get('artista') or ''}"), 0)
    return max(0.05, min(0.98, e))


def _porcentajes(cuenta, total, tope):
    pares = sorted(cuenta.items(), key=lambda x: (-x[1], str(x[0])))[:tope]
    return [(k, round(100 * v / total)) for k, v in pares] if total else []


def calcular(historial, energias=None, ahora=None):
    """El ADN de las escuchas de los últimos 90 días. `energias`: {clave o video_id: energía 0..1 medida}."""
    hoy = ahora or datetime.now()
    desde = hoy - timedelta(days=DIAS)
    energias = energias or {}
    escuchas = [e for e in historial if desde <= e["fecha"] <= hoy]
    segundos_total = 0
    por_genero, por_hora, por_artista, nombres_artista, por_decada = {}, [0] * 24, {}, {}, {}
    seg_genero_conocido = 0
    suma_energia, medidas = 0.0, 0
    for e in escuchas:
        p = e["pista"] or {}
        s = mixes.segundos_de(p)
        segundos_total += s
        g = generos.genero_de(p)
        if g:
            por_genero[g] = por_genero.get(g, 0) + s
            seg_genero_conocido += s
        por_hora[e["fecha"].hour] += 1
        arts = mixes.artistas_de(p)
        if arts:
            clave, nombre = arts[0]
            por_artista[clave] = por_artista.get(clave, 0) + 1
            nombres_artista.setdefault(clave, nombre)
        medida = energias.get(p.get("clave") or "")
        if medida is None:
            medida = energias.get(p.get("video_id") or "")
        if medida is not None:
            medidas += 1
        suma_energia += energia_de(p, medida) * s
        anio = generos.epoca_de(p)
        if anio:
            d = anio // 10 * 10
            por_decada[d] = por_decada.get(d, 0) + 1
    n = len(escuchas)
    energia = round(100 * suma_energia / segundos_total) if segundos_total else 0
    horas = [round(100 * x / n) if n else 0 for x in por_hora]
    hora_pico = max(range(24), key=lambda h: (por_hora[h], -h)) if n else 0
    por_franja = {}
    for h, x in enumerate(por_hora):
        f = franja_de_hora(h)
        por_franja[f] = por_franja.get(f, 0) + x
    franja = max(FRANJAS, key=lambda f: por_franja.get(f, 0)) if n else "noche"
    lista_generos = [{"clave": g, "nombre": NOMBRES_GENERO.get(g, g.capitalize()), "porcentaje": pc}
                     for g, pc in _porcentajes(por_genero, seg_genero_conocido, 5)]
    artistas = [{"nombre": nombres_artista[c], "escuchas": v}
                for c, v in sorted(por_artista.items(), key=lambda x: (-x[1], nombres_artista[x[0]].lower()))[:5]]
    con_anio = sum(por_decada.values())
    epoca, decadas = None, []
    if con_anio >= 5 and con_anio >= 0.1 * n:
        decadas = [{"decada": d, "nombre": nombre_decada(d), "porcentaje": pc}
                   for d, pc in _porcentajes(por_decada, con_anio, 3)]
        epoca = decadas[0]
    distintos = len(por_artista)
    r = distintos / n if n else 0
    top = lista_generos[0]["nombre"] if lista_generos else ""
    titular = (f"{top} {FRANJAS[franja]}, {nombre_energia(energia).lower()}" if top
               else f"Tu música {FRANJAS[franja]}, {nombre_energia(energia).lower()}")
    return {
        "desde": desde, "hasta": hoy,
        "escuchas": n, "minutos": round(segundos_total / 60),
        "generos": lista_generos,
        "genero_conocido": round(100 * seg_genero_conocido / segundos_total) if segundos_total else 0,
        "energia": energia, "energia_nombre": nombre_energia(energia),
        "energia_medida": round(100 * medidas / n) if n else 0,
        "horas": horas, "hora_pico": hora_pico, "franja": franja, "franja_texto": FRANJAS[franja],
        "artistas": artistas, "artistas_distintos": distintos,
        "variedad": min(100, round(r * 200)), "variedad_nombre": nombre_variedad(r),
        "epoca": epoca, "decadas": decadas,
        "titular": titular,
        "hay_datos": n >= MINIMO_ESCUCHAS,
    }


def leer(coleccion, ahora=None):
    """Lee el historial y las energías medidas y calcula el ADN. Bloquea: llamarlo en segundo plano."""
    hoy = ahora or datetime.now()
    historial = mixes.leer_historial(coleccion, desde=hoy - timedelta(days=DIAS), limite=40000)
    energias = {}
    try:
        from .analisis_audio import leer_cache
        for k, a in (leer_cache(coleccion) or {}).items():
            e = (a or {}).get("energia") if isinstance(a, dict) else None
            if isinstance(e, (int, float)) and 0 <= e <= 1:
                energias[str(k)] = float(e)
    except Exception:  # noqa: BLE001 - sin análisis: la energía se estima
        energias = {}
    return calcular(historial, energias, hoy)
