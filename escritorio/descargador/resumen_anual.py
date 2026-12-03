# -*- coding: utf-8 -*-
"""«Tu año en Caudal»: el resumen del año calculado de tus escuchas locales (sin Qt, sin red).

Recibe el historial como lo da `mixes.leer_historial` (lista de {"pista", "fecha": datetime}) y devuelve
un diccionario con todo lo que cuenta la historia del año: minutos, tu canción y tu artista, tus tops, el año
mes a mes, la canción de cada estación (según el hemisferio de tu país), tu racha, tu día, tu tipo de oyente
y, para la edición de donadores, tus horas, tu primera escucha, tus descubrimientos, la canción que más
repetiste en un día y cómo cambió tu ánimo.

Es la misma cuenta que la app móvil (app/lib/nucleo/resumen_anual.dart): mismos umbrales, mismos tipos de
oyente y mismos capítulos, para que el año se cuente igual en el teléfono y en la computadora."""

import math
from datetime import date, datetime, timedelta

from . import mixes
from .recomendador import animo_de

# con menos no hay año que contar (igual que en el teléfono)
MINIMO_ESCUCHAS = 20
MINIMO_DIAS = 3

NOMBRES_ANIMO = {"triste": "Melancólico", "fiesta": "Fiestero", "romantica": "Romántico"}
FRASES_ANIMO = {"triste": "Tu año sonó a sentimientos", "fiesta": "Tu año sonó a fiesta",
                "romantica": "Tu año sonó a amor"}
MESES = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre",
         "noviembre", "diciembre"]
MESES_CORTOS = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]
DIAS_SEMANA = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]

# ---------------------------------------------------------------- estaciones

# Países del hemisferio sur (o casi en la línea, como Ecuador, que se cuenta con el sur). El resto, norte.
HEMISFERIO_SUR = {"PE", "AR", "CL", "UY", "PY", "BO", "BR", "EC", "AU", "NZ", "ZA"}
REGION_POR_DEFECTO = "PE"

# (clave, nombre, meses) en el orden del año: la primera es la que incluye enero
ESTACIONES_SUR = [("verano", "Verano", (12, 1, 2)), ("otono", "Otoño", (3, 4, 5)),
                  ("invierno", "Invierno", (6, 7, 8)), ("primavera", "Primavera", (9, 10, 11))]
ESTACIONES_NORTE = [("invierno", "Invierno", (12, 1, 2)), ("primavera", "Primavera", (3, 4, 5)),
                    ("verano", "Verano", (6, 7, 8)), ("otono", "Otoño", (9, 10, 11))]



def _redondear(x):
    """Medios hacia arriba, como .round() de Dart (round() de Python los lleva al par)."""
    return int(math.floor(x + 0.5))

def hemisferio(region):
    """'sur' o 'norte' según el país del catálogo (sin país: Perú, sur)."""
    r = str(region or "").strip().upper() or REGION_POR_DEFECTO
    return "sur" if r in HEMISFERIO_SUR else "norte"


def estaciones_de(region):
    return ESTACIONES_SUR if hemisferio(region) == "sur" else ESTACIONES_NORTE


def estacion_del_mes(mes, region):
    for clave, nombre, meses in estaciones_de(region):
        if mes in meses:
            return clave, nombre
    return "", ""


# ---------------------------------------------------------------- tipos de oyente

# El orden también desempata: si dos tipos sacan el mismo puntaje gana el de más arriba.
TIPOS = [
    ("explorador", "Explorador", "Siempre buscando lo que sigue: este año llegaron muchos artistas nuevos a tu vida."),
    ("fiel", "Fiel", "Cuando un artista te gusta, te quedas. Tu favorito sonó como ningún otro."),
    ("en_bucle", "En bucle", "Si una canción te atrapa, la pones una y otra vez hasta sabértela entera."),
    ("nocturno", "Alma nocturna", "Tu música suena cuando la ciudad duerme."),
    ("madrugador", "Madrugador", "Arrancas el día con música: tus mañanas tienen banda sonora."),
    ("constante", "Constante", "Casi no hubo día sin música. La escuchas como quien respira."),
    ("sentimental", "Corazón sensible", "Canciones de amor y de despedida: escuchas con el corazón."),
    ("fiestero", "Alma de la fiesta", "Ritmo, baile y buena energía: tu año tuvo ganas de celebrar."),
]
TIPO_POR_DEFECTO = ("ecletico", "Ecléctico", "Un poco de todo, sin etiquetas: tu música no se deja encasillar.")
TIPOS_POR_CLAVE = {t[0]: t for t in TIPOS + [TIPO_POR_DEFECTO]}


def _pct(x):
    """Porcentaje entero redondeado hacia arriba en el medio (igual en Python y en Dart)."""
    return int(math.floor(x * 100 + 0.5))


def _decimal(x):
    """«1,8»: un decimal con coma."""
    return f"{math.floor(x * 10 + 0.5) / 10:.1f}".replace(".", ",")


def senales_de(s):
    """Las cifras del año que deciden el tipo de oyente. `s` trae los conteos crudos (ver `calcular`)."""
    e = max(1, s["escuchas"])
    clasif = s["clasificadas"]
    dias_span = max(1, s["dias_span"])
    return {
        "variedad": s["artistas_distintos"] / e,
        "lealtad": s["escuchas_artista_top"] / e,
        "repeticion": e / max(1, s["canciones_distintas"]),
        "noche": s["escuchas_noche"] / e,
        "manana": s["escuchas_manana"] / e,
        "descubrimiento": (s["artistas_nuevos"] / max(1, s["artistas_distintos"])) if s["hubo_antes"] else None,
        "constancia": s["dias_con_musica"] / dias_span,
        "sentimiento": ((s["animo_triste"] + s["animo_romantica"]) / clasif) if clasif else 0.0,
        "fiesta": (s["animo_fiesta"] / clasif) if clasif else 0.0,
    }


def puntajes_tipo(s):
    """Un puntaje por tipo: 1 o más significa «lo es». Reglas fijas, iguales en la app móvil."""
    x = senales_de(s)
    e = s["escuchas"]
    clasif = s["clasificadas"]
    animo_ok = clasif >= 8 and clasif >= 0.1 * e
    if s["artistas_distintos"] >= 15:
        explorador = (x["descubrimiento"] / 0.55 if x["descubrimiento"] is not None else x["variedad"] / 0.35)
    else:
        explorador = 0.0
    return {
        "explorador": explorador,
        "fiel": x["lealtad"] / 0.30 if e >= 20 else 0.0,
        "en_bucle": x["repeticion"] / 5.0 if s["canciones_distintas"] >= 5 else 0.0,
        "nocturno": x["noche"] / 0.40,
        "madrugador": x["manana"] / 0.40,
        "constante": x["constancia"] / 0.75 if s["dias_span"] >= 30 else 0.0,
        "sentimental": x["sentimiento"] / 0.6 if animo_ok else 0.0,
        "fiestero": x["fiesta"] / 0.5 if animo_ok else 0.0,
    }


def tipo_de_oyente(s, artista_top=""):
    """El tipo de oyente del año: {clave, nombre, descripcion, puntaje, senales: [3 frases]}."""
    p = puntajes_tipo(s)
    mejor, mejor_p = TIPO_POR_DEFECTO[0], 0.0
    for clave, _n, _d in TIPOS:
        if p[clave] > mejor_p:
            mejor, mejor_p = clave, p[clave]
    if mejor_p < 1.0:
        mejor = TIPO_POR_DEFECTO[0]
    _c, nombre, descripcion = TIPOS_POR_CLAVE[mejor]
    x = senales_de(s)
    frases = {
        "explorador": (f"{_pct(x['descubrimiento'])} % de artistas nuevos" if x["descubrimiento"] is not None
                       else f"{s['artistas_distintos']} artistas distintos"),
        "fiel": f"{_pct(x['lealtad'])} % fue {artista_top}" if artista_top else "",
        "en_bucle": f"Cada canción, {_decimal(x['repeticion'])} veces de media",
        "nocturno": f"{_pct(x['noche'])} % de noche",
        "madrugador": f"{_pct(x['manana'])} % de mañana",
        "constante": f"Música {min(10, int(math.floor(x['constancia'] * 10 + 0.5)))} de cada 10 días",
        "sentimental": f"{_pct(x['sentimiento'])} % de amor o despedida",
        "fiestero": f"{_pct(x['fiesta'])} % de fiesta",
    }
    orden = sorted(TIPOS, key=lambda t: (-p[t[0]], TIPOS.index(t)))
    senales = [frases[t[0]] for t in orden if p[t[0]] > 0 and frases[t[0]]][:3]
    return {"clave": mejor, "nombre": nombre, "descripcion": descripcion, "puntaje": round(mejor_p, 3),
            "senales": senales}


# ---------------------------------------------------------------- ayudas

def _titulo(p):
    return str((p or {}).get("titulo") or "").strip()


def _artista_visible(p):
    arts = mixes.artistas_de(p)
    return arts[0][1] if arts else str((p or {}).get("artista") or "").strip()


def mejor_racha(dias):
    """Los días seguidos más largos con escuchas. `dias`: conjunto de date."""
    mejor = actual = 0
    previo = None
    for d in sorted(dias):
        actual = actual + 1 if previo is not None and d - previo == timedelta(days=1) else 1
        mejor = max(mejor, actual)
        previo = d
    return mejor


def texto_fecha(d):
    return f"{d.day} de {MESES[d.month - 1]}"


def _cancion(p, veces, segundos=0):
    return {"titulo": _titulo(p) or "Sin título", "artista": _artista_visible(p), "veces": veces,
            "minutos": _redondear(segundos / 60), "miniatura": str(p.get("miniatura") or ""),
            "clave": str(p.get("clave") or "")}


# ---------------------------------------------------------------- el año

def calcular(historial, anio=None, ahora=None, region=REGION_POR_DEFECTO):
    """El resumen del año `anio` (por defecto el actual). Siempre devuelve el diccionario; `hay_datos` dice si
    alcanza para mostrarlo. El historial puede traer escuchas de antes del año: solo sirven para saber qué
    artistas son nuevos."""
    hoy = ahora or datetime.now()
    anio = int(anio or hoy.year)
    validas = [e for e in historial if isinstance(e.get("fecha"), datetime) and (e.get("pista") or {}).get("clave")]
    antes = [e for e in validas if e["fecha"].year < anio]
    escuchas = sorted((e for e in validas if e["fecha"].year == anio), key=lambda e: e["fecha"])
    artistas_antes = set()
    for e in antes:
        artistas_antes.update(k for k, _n in mixes.artistas_de(e["pista"]))

    por_cancion, seg_cancion, por_artista, por_dia, por_mes, animos = {}, {}, {}, {}, {}, {}
    seg_artista, seg_mes = {}, [0] * 12
    pista_de = {}
    animos_mes = [{"triste": 0, "fiesta": 0, "romantica": 0} for _ in range(12)]
    horas_semana = [[0] * 24 for _ in range(7)]
    por_dia_cancion = {}
    noche = manana = 0
    segundos = 0
    for e in escuchas:
        p = e["pista"]
        f = e["fecha"]
        clave = str(p["clave"])
        seg = mixes.segundos_de(p)
        por_cancion[clave] = por_cancion.get(clave, 0) + 1
        seg_cancion[clave] = seg_cancion.get(clave, 0) + seg
        pista_de.setdefault(clave, p)
        segundos += seg
        arts = mixes.artistas_de(p)
        if arts:
            k, nombre = arts[0]
            prev = por_artista.get(k, [nombre, 0])
            prev[1] += 1
            por_artista[k] = prev
            seg_artista[k] = seg_artista.get(k, 0) + seg
        d = f.date()
        por_dia[d] = por_dia.get(d, 0) + 1
        por_mes[f.month] = por_mes.get(f.month, 0) + 1
        seg_mes[f.month - 1] += seg
        horas_semana[f.weekday()][f.hour] += seg
        por_dia_cancion[(d, clave)] = por_dia_cancion.get((d, clave), 0) + 1
        if f.hour >= 22 or f.hour < 5:
            noche += 1
        elif 5 <= f.hour < 11:
            manana += 1
        a = animo_de(f"{_titulo(p)} {_artista_visible(p)}")
        if a:
            animos[a] = animos.get(a, 0) + 1
            animos_mes[f.month - 1][a] += 1

    def orden_cancion(k):
        return (-por_cancion[k], -seg_cancion[k], _titulo(pista_de[k]).lower())

    claves_orden = sorted(por_cancion, key=orden_cancion)
    top_artistas = sorted(por_artista.values(), key=lambda x: (-x[1], x[0].lower()))[:5]
    cancion = None
    if por_cancion:
        c = claves_orden[0]   # la misma que encabeza el top (igual que en el teléfono)
        cancion = {"titulo": _titulo(pista_de[c]) or "Sin título", "artista": _artista_visible(pista_de[c]),
                   "veces": por_cancion[c], "miniatura": str(pista_de[c].get("miniatura") or "")}
    dia = None
    if por_dia:
        d = sorted(por_dia, key=lambda k: (-por_dia[k], k))[0]
        dia = {"fecha": d, "escuchas": por_dia[d], "texto": texto_fecha(d),
               "dia_semana": DIAS_SEMANA[d.weekday()]}
    mes = None
    if por_mes:
        m = sorted(por_mes, key=lambda k: (-por_mes[k], k))[0]
        mes = {"mes": m, "nombre": MESES[m - 1], "escuchas": por_mes[m], "minutos": _redondear(seg_mes[m - 1] / 60)}
    animo = None
    clasificadas = sum(animos.values())
    if clasificadas >= 3 and len(escuchas) >= 5:
        a = sorted(animos, key=lambda k: (-animos[k], k))[0]
        animo = {"clave": a, "nombre": NOMBRES_ANIMO[a], "frase": FRASES_ANIMO[a],
                 "porcentaje": _redondear(100 * animos[a] / clasificadas)}

    # estaciones: la canción que más sonó en cada una (según el hemisferio)
    estaciones = []
    for clave_est, nombre_est, meses in estaciones_de(region):
        cuenta, seg_est = {}, {}
        n = 0
        for e in escuchas:
            if e["fecha"].month in meses:
                k = str(e["pista"]["clave"])
                cuenta[k] = cuenta.get(k, 0) + 1
                seg_est[k] = seg_est.get(k, 0) + mixes.segundos_de(e["pista"])
                n += 1
        if not n:
            continue
        k = sorted(cuenta, key=lambda k: (-cuenta[k], -seg_est[k], _titulo(pista_de[k]).lower()))[0]
        estaciones.append({"clave": clave_est, "nombre": nombre_est, "meses": list(meses), "escuchas": n,
                           "cancion": _cancion(pista_de[k], cuenta[k], seg_est[k])})

    # la canción que más repetiste en un solo día (desde 3 veces)
    repetida = None
    if por_dia_cancion:
        (d, k), veces = sorted(por_dia_cancion.items(), key=lambda x: (-x[1], x[0][0],
                                                                         _titulo(pista_de[x[0][1]]).lower()))[0]
        if veces >= 3:
            repetida = dict(_cancion(pista_de[k], veces), fecha=d, texto=texto_fecha(d))

    primera = None
    if escuchas:
        e0 = escuchas[0]
        primera = dict(_cancion(e0["pista"], por_cancion[str(e0["pista"]["clave"])]),
                       fecha=e0["fecha"], texto=texto_fecha(e0["fecha"]), hora=f"{e0['fecha'].hour:02d}:{e0['fecha'].minute:02d}")

    hubo_antes = bool(antes)
    nuevos = [k for k in por_artista if k not in artistas_antes] if hubo_antes else list(por_artista)
    nuevos.sort(key=lambda k: (-por_artista[k][1], por_artista[k][0].lower()))
    descubiertos = {"total": len(nuevos), "primer_anio": not hubo_antes,
                    "artistas": [{"nombre": por_artista[k][0], "veces": por_artista[k][1],
                                  "minutos": _redondear(seg_artista[k] / 60)} for k in nuevos[:6]]}

    dias_con_musica = len(por_dia)
    if por_dia:
        fin = min(hoy.date(), date(anio, 12, 31)) if hoy.year == anio else date(anio, 12, 31)
        fin = max(fin, max(por_dia))
        dias_span = (fin - min(por_dia)).days + 1
    else:
        dias_span = 0
    artista_top = ({"nombre": top_artistas[0][0], "veces": top_artistas[0][1]} if top_artistas else None)
    crudo = {
        "escuchas": len(escuchas), "canciones_distintas": len(por_cancion), "artistas_distintos": len(por_artista),
        "escuchas_artista_top": top_artistas[0][1] if top_artistas else 0,
        "escuchas_noche": noche, "escuchas_manana": manana,
        "artistas_nuevos": len(nuevos), "hubo_antes": hubo_antes,
        "dias_con_musica": dias_con_musica, "dias_span": dias_span,
        "clasificadas": clasificadas, "animo_triste": animos.get("triste", 0),
        "animo_fiesta": animos.get("fiesta", 0), "animo_romantica": animos.get("romantica", 0),
    }
    meses_con_animo = sum(1 for m in animos_mes if sum(m.values()))
    artistas_min = sorted(por_artista, key=lambda k: (-seg_artista[k], por_artista[k][0].lower()))
    return {
        "anio": anio,
        "region": str(region or REGION_POR_DEFECTO).upper(),
        "hemisferio": hemisferio(region),
        "escuchas": len(escuchas),
        "minutos": _redondear(segundos / 60),
        "canciones_distintas": len(por_cancion),
        "artistas_distintos": len(por_artista),
        "dias_con_musica": dias_con_musica,
        "artista_top": artista_top,
        "top_artistas": [{"nombre": n, "veces": v} for n, v in top_artistas],
        "cancion_top": cancion,
        "top_canciones": [_cancion(pista_de[k], por_cancion[k], seg_cancion[k]) for k in claves_orden[:5]],
        "top_pistas": [pista_de[k] for k in claves_orden[:25]],
        "top_pistas_veces": [por_cancion[k] for k in claves_orden[:25]],
        "animo": animo,
        "racha": mejor_racha(set(por_dia)),
        "dia_top": dia,
        "mes_top": mes,
        "por_mes": [_redondear(s / 60) for s in seg_mes],
        "estaciones": estaciones,
        "tipo": tipo_de_oyente(crudo, artista_top["nombre"] if artista_top else ""),
        "crudo": crudo,
        # edición de donadores
        "primera": primera,
        "repetida_dia": repetida,
        "descubiertos": descubiertos,
        "horas_semana": [[_redondear(s / 60) for s in fila] for fila in horas_semana],
        "animos_mes": animos_mes,
        "animo_evolucion": clasificadas >= 8 and meses_con_animo >= 2,
        # para «El año de Caudal» (solo si eliges compartirlo)
        "artistas_minutos": [{"nombre": por_artista[k][0], "minutos": _redondear(seg_artista[k] / 60)}
                             for k in artistas_min[:50] if _redondear(seg_artista[k] / 60) >= 1],
        "hay_datos": len(escuchas) >= MINIMO_ESCUCHAS and dias_con_musica >= MINIMO_DIAS,
    }


# ---------------------------------------------------------------- capítulos

CAPITULOS_DONADOR = ("primera", "horas", "repetida", "descubiertos", "animos", "mezcla")
CAPITULOS_VIDEO = ("portada", "minutos", "meses", "canciones", "artistas", "tipo", "cierre")

NOMBRES_CAPITULO = {
    "portada": "Tu año", "minutos": "Minutos", "primera": "Tu primera escucha", "meses": "Mes a mes",
    "horas": "Tus horas", "canciones": "Tus canciones", "repetida": "En repetición", "artistas": "Tus artistas",
    "descubiertos": "Descubrimientos", "estaciones": "Tus estaciones", "animos": "Tu ánimo", "racha": "Tu racha",
    "tipo": "Tu tipo de oyente", "comunidad": "El año de Caudal", "mezcla": "Tu año mezclado", "cierre": "Tu año",
}


def capitulos_de(res, donador=False, comunidad=False):
    """Los capítulos de la historia, en orden. Todos ven la edición completa; los donadores, además, los
    capítulos extra. Los que no tienen nada que contar no salen."""
    if not res or not res.get("hay_datos"):
        return []
    c = ["portada", "minutos"]
    if donador and res.get("primera"):
        c.append("primera")
    c.append("meses")
    if donador:
        c.append("horas")
    if res.get("top_canciones"):
        c.append("canciones")
    if donador and res.get("repetida_dia"):
        c.append("repetida")
    if res.get("top_artistas"):
        c.append("artistas")
    if donador and (res.get("descubiertos") or {}).get("artistas"):
        c.append("descubiertos")
    if res.get("estaciones"):
        c.append("estaciones")
    if donador and res.get("animo_evolucion"):
        c.append("animos")
    c += ["racha", "tipo"]
    if comunidad:
        c.append("comunidad")
    if donador and len(res.get("top_pistas") or []) >= 2:
        c.append("mezcla")
    c.append("cierre")
    return c


def capitulos_video(capitulos):
    """Los capítulos que van en el video (los que se entienden en 2-3 segundos)."""
    return [c for c in capitulos if c in CAPITULOS_VIDEO]


def pistas_para_mezcla(res, n=25):
    """Las canciones de «Tu año mezclado»: tu top 25 (lo que el DJ recibe)."""
    return [p for p in (res.get("top_pistas") or [])[:n] if p.get("clave")]


# ---------------------------------------------------------------- temporada

def anio_del_resumen(ahora):
    """El año que se resume: el de hoy, salvo en la primera quincena de enero (todavía es el que terminó)."""
    return ahora.year - 1 if ahora.month == 1 and ahora.day <= 15 else ahora.year


def es_temporada(ahora):
    """Diciembre y la primera quincena de enero: entonces se destaca el acceso."""
    return ahora.month == 12 or (ahora.month == 1 and ahora.day <= 15)


# ---------------------------------------------------------------- leer

def leer(coleccion, anio=None, ahora=None, region=REGION_POR_DEFECTO):
    """Lee las escuchas del año (y las del anterior, para saber qué artistas son nuevos) y calcula el
    resumen. Bloquea (pesa): llamarlo en segundo plano."""
    hoy = ahora or datetime.now()
    anio = int(anio or anio_del_resumen(hoy))
    historial = mixes.leer_historial(coleccion, desde=datetime(anio - 1, 1, 1), limite=300000)
    return calcular(historial, anio, hoy, region)


def texto_horas(minutos):
    """«1 234 min» o «20 h 34 min» legible."""
    minutos = int(minutos or 0)
    if minutos < 120:
        return f"{minutos} min"
    h, m = divmod(minutos, 60)
    return f"{h} h {m:02d} min" if m else f"{h} h"


def miles(n):
    """«12.345»."""
    return f"{int(n or 0):,}".replace(",", ".")
