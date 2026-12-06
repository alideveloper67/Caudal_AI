# -*- coding: utf-8 -*-
"""El set de un DJ: lógica pura (sin Qt ni mpv), igual que `app/lib/nucleo/set_dj.dart` en el móvil.

* **¿Qué sigue?** (`que_sigue`, `semaforo`, `rueda`): de unas candidatas, cuáles encajan detrás de la que
  suena por tonalidad (rueda de Camelot) y tempo, con un semáforo verde / amarillo / rojo.
* **Energía del set** (`curva_energia`, `problemas_energia`, `sugerir_subidas`): la curva de energía de
  la cola o de un set, dónde se estanca o cae de golpe y qué canción la levantaría sin chocar.
* **Rotación** (`ya_sono`, `avisos_rotacion`, `espaciar_artistas`): no repetir canción ni artista
  seguido en el mismo set, y avisar si algo ya sonó.
* **Plantillas de transición** (`PLANTILLAS`, `paso_de_plantilla`): «Subida de fiesta», «Corte seco»,
  «Eco largo» (solo en la PC: el móvil no tiene eco), «Filtro lento» y «Fundido largo», como un paso
  del Mezclador aplicable con un toque.
* **Cambios grabados** (`firma`, `guardar_grabada`, `buscar_grabada`): un cambio afinado a mano en el
  Mezclador se guarda con la «firma» de la pareja (tempo, salto de tempo, relación de tonos, salto de
  energía) y el DJ automático lo repite en parejas parecidas.

Los análisis son los de siempre (`bpm`, `camelot`, `tono_conf`, `energia`)."""

import math
import time

from . import armonia, mezcla_dj
from .mix_continuo import titulo_base

# ================================================================ semáforo y «¿Qué sigue?»

ORDEN_COLOR = {"verde": 0, "amarillo": 1, "rojo": 2, "gris": 3}
COLOR_NIVEL = {"encaja": "verde", "ajusta": "amarillo", "choca": "rojo"}
NOMBRE_RELACION = {"misma": "mismo tono", "relativa": "tono relativo", "adyacente": "tono vecino",
                   "impulso": "sube un punto de tono", "diagonal": "tono cercano", "choca": "los tonos chocan"}
COLOR_RELACION = {"misma": "verde", "relativa": "verde", "adyacente": "verde", "impulso": "amarillo",
                  "diagonal": "amarillo", "choca": "rojo"}
PENAL_YA_SONO = 6.0
PENAL_ARTISTA = 2.0


def _bpm(an):
    return mezcla_dj._bpm(an)


def _energia(an):
    return mezcla_dj._energia(an)


def tiene_energia(an):
    return an is not None and (an or {}).get("energia") is not None and _bpm(an) > 0


def semaforo(an_a, an_b):
    """(color, texto) de pasar de a a b: verde = encaja (tempo y tono), amarillo = se puede con cuidado,
    rojo = choca, gris = alguna aún sin escuchar."""
    if _bpm(an_a) <= 0 or _bpm(an_b) <= 0:
        return "gris", "Aún sin escuchar"
    comp = mezcla_dj.compatibilidad(an_a, an_b)
    color = COLOR_NIVEL.get(comp["nivel"], "gris")
    partes = []
    rel = comp["tono"]
    if rel in NOMBRE_RELACION:
        ca, cb = comp["camelot"]
        partes.append(f"{NOMBRE_RELACION[rel].capitalize()} ({ca} → {cb})")
    d = comp["dif"]
    bpm = f"{_bpm(an_a):.0f} → {_bpm(an_b):.0f} BPM"
    if d is None:
        partes.append(bpm)
    elif d <= 0.03:
        partes.append(f"tempo casi igual ({bpm})")
    elif d <= mezcla_dj.MAX_AJUSTE_TEMPO:
        partes.append(f"tempo cercano ({bpm})")
    else:
        partes.append(f"tempos muy distintos ({bpm})")
    de = _energia(an_b) - _energia(an_a)
    if de >= 0.15:
        partes.append("más energía")
    elif de <= -0.15:
        partes.append("más tranquila")
    texto = ", ".join(partes)
    return color, texto[:1].upper() + texto[1:]


def artista_principal(p):
    """Quién canta (minúsculas), para no repetirlo seguido."""
    for a in (p or {}).get("artistas") or []:
        n = str(a.get("id") or a.get("nombre") or "").strip().lower()
        if n:
            return n
    return str((p or {}).get("artista") or "").strip().lower()


def _clave(p):
    return str((p or {}).get("clave") or (p or {}).get("video_id") or "")


def ya_sono(pista, sonadas):
    """¿Esta canción (o otra subida suya, con el mismo título) ya sonó en `sonadas`?"""
    c, t = _clave(pista), titulo_base(pista)
    for s in sonadas or ():
        if s is pista:
            return True
        if c and c == _clave(s):
            return True
        if t and t == titulo_base(s) and artista_principal(s) == artista_principal(pista):
            return True
    return False


def que_sigue(actual, an_actual, candidatas, analisis_de, sonadas=(), n=None):
    """Las candidatas ordenadas de la que mejor encaja detrás de `actual` a la peor:
    [{"pista", "an", "color", "texto", "costo", "ya_sono"}]. `analisis_de(pista)` da su análisis (o None).
    Lo ya sonado y el mismo artista seguido bajan puestos; las que no tienen análisis van al final."""
    salida = []
    artista = artista_principal(actual)
    vistas = set()
    for i, p in enumerate(candidatas or ()):
        if not p or p is actual or _clave(p) and _clave(p) == _clave(actual):
            continue
        if _clave(p) in vistas:
            continue
        vistas.add(_clave(p))
        an = analisis_de(p)
        color, texto = semaforo(an_actual, an)
        costo = mezcla_dj.costo_union(an_actual, an) if color != "gris" else 99.0
        sono = ya_sono(p, sonadas)
        if sono:
            costo += PENAL_YA_SONO
            texto = "Ya sonó en esta sesión · " + texto
        if artista and artista_principal(p) == artista:
            costo += PENAL_ARTISTA
            texto += " · mismo artista"
        salida.append({"pista": p, "an": an, "color": color, "texto": texto, "costo": round(costo, 4),
                       "ya_sono": sono, "orden": i})
    salida.sort(key=lambda s: (ORDEN_COLOR[s["color"]] + (1 if s["ya_sono"] and s["color"] != "gris" else 0),
                               s["costo"], s["orden"]))
    return salida[:n] if n else salida


def rueda(codigo):
    """Los 24 códigos de la rueda de Camelot con su color visto desde `codigo` (el de la que suena):
    [(código, relación, color)]. Sin código, todo gris."""
    salida = []
    for letra in ("B", "A"):
        for num in range(1, 13):
            c = f"{num}{letra}"
            rel = armonia.relacion_camelot(codigo, c) if armonia.leer_camelot(codigo) else "desconocido"
            salida.append((c, rel, COLOR_RELACION.get(rel, "gris")))
    return salida


# ================================================================ energía del set

CAIDA = 0.2          # bajar más de esto de una canción a la siguiente es «caer de golpe»
PLANA = 0.06         # 4 o más seguidas que no se mueven más de esto: «estancada»
SEGUIDAS_PLANA = 4


def curva_energia(pistas, analisis_de):
    """La energía (0..1) de cada canción, o None si aún no se escuchó."""
    salida = []
    for p in pistas or ():
        an = analisis_de(p)
        salida.append(round(_energia(an), 3) if tiene_energia(an) else None)
    return salida


def problemas_energia(energias, titulos=None):
    """Dónde la energía cae de golpe o se queda plana: [{"tipo": cae|plana|baja, "desde", "hasta",
    "texto"}] (índices de canciones)."""
    titulos = list(titulos or [])

    def t(i):
        return f"«{titulos[i]}»" if i < len(titulos) and titulos[i] else f"la n.º {i + 1}"
    salida = []
    conocidas = [(i, e) for i, e in enumerate(energias) if e is not None]
    for (i, a), (j, b) in zip(conocidas, conocidas[1:]):
        if a - b > CAIDA:
            salida.append({"tipo": "cae", "desde": i, "hasta": j,
                           "texto": f"La energía cae de golpe de {t(i)} a {t(j)}"})
    k = 0
    while k < len(conocidas):
        m = k
        lo = hi = conocidas[k][1]
        while m + 1 < len(conocidas):
            e = conocidas[m + 1][1]
            if max(hi, e) - min(lo, e) > PLANA:
                break
            lo, hi = min(lo, e), max(hi, e)
            m += 1
        if m - k + 1 >= SEGUIDAS_PLANA:
            salida.append({"tipo": "plana", "desde": conocidas[k][0], "hasta": conocidas[m][0],
                           "texto": f"La energía se queda plana de {t(conocidas[k][0])} a {t(conocidas[m][0])}"})
            k = m + 1
        else:
            k += 1
    if len(conocidas) >= 6:
        mitad = len(conocidas) // 2
        primera = sum(e for _i, e in conocidas[:mitad]) / mitad
        segunda = sum(e for _i, e in conocidas[mitad:]) / (len(conocidas) - mitad)
        if primera - segunda > 0.15:
            salida.append({"tipo": "baja", "desde": conocidas[mitad][0], "hasta": conocidas[-1][0],
                           "texto": "El set va perdiendo fuerza en la segunda mitad"})
    salida.sort(key=lambda x: (x["desde"], x["tipo"]))
    return salida


def sugerir_subidas(pistas, analisis_de, extras=(), maximo=3):
    """Para cada problema de energía, una canción que la levantaría sin chocar con la de antes:
    [{"texto", "pista", "despues_de" (índice en pistas), "de_extras" (bool)}]. Primero se busca entre
    las que vienen más tarde en la propia lista (moverla) y después entre `extras` (añadirla)."""
    pistas = list(pistas or ())
    energias = curva_energia(pistas, analisis_de)
    titulos = [p.get("titulo") or "" for p in pistas]
    usadas = set()
    salida = []
    for prob in problemas_energia(energias, titulos):
        if len(salida) >= maximo:
            break
        i = prob["desde"] if prob["tipo"] == "cae" else max(prob["desde"], prob["hasta"] - 1)
        base = analisis_de(pistas[i]) if i < len(pistas) else None
        if not tiene_energia(base):
            continue
        objetivo = _energia(base) + 0.08
        mejor = None
        candidatas = [(j, p, False) for j, p in enumerate(pistas) if j > prob["hasta"]]
        candidatas += [(-1, p, True) for p in extras or ()]
        for j, p, de_extras in candidatas:
            if id(p) in usadas or any(p is q for q in pistas[:prob["hasta"] + 1]):
                continue
            an = analisis_de(p)
            if not tiene_energia(an) or _energia(an) < objetivo:
                continue
            color, _texto = semaforo(base, an)
            if color in ("rojo", "gris"):
                continue
            costo = mezcla_dj.costo_union(base, an) + (2.0 if de_extras else 0.0)
            if mejor is None or costo < mejor[0]:
                mejor = (costo, p, de_extras)
        if mejor is None:
            continue
        _c, p, de_extras = mejor
        usadas.add(id(p))
        verbo = "Añade" if de_extras else "Pon"
        salida.append({"texto": f"{verbo} «{p.get('titulo') or 'esta'}» después de «{titulos[i] or 'la n.º ' + str(i + 1)}»"
                                f" para levantar la energía sin chocar",
                       "pista": p, "despues_de": i, "de_extras": de_extras, "problema": prob["texto"]})
    return salida


def mover_detras(pistas, pista, despues_de):
    """La lista con `pista` justo detrás de la posición `despues_de` (si ya estaba, se mueve)."""
    lista = [p for p in pistas if p is not pista]
    ancla = pistas[despues_de] if 0 <= despues_de < len(pistas) else None
    i = next((k for k, p in enumerate(lista) if p is ancla), len(lista) - 1)
    lista.insert(i + 1, pista)
    return lista


# ================================================================ rotación

def avisos_rotacion(pistas, sonadas=(), ventana=3):
    """[(índice, texto)] de lo que se repite: una canción que ya sonó (o va dos veces) y el mismo
    artista a menos de `ventana` canciones."""
    salida = []
    vistas = list(sonadas or ())
    for i, p in enumerate(pistas or ()):
        if ya_sono(p, vistas):
            salida.append((i, f"«{p.get('titulo') or 'Esta canción'}» ya sonó en esta sesión"))
        else:
            a = artista_principal(p)
            antes = [artista_principal(q) for q in pistas[max(0, i - ventana + 1):i]]
            if a and a in antes:
                salida.append((i, f"Otra vez el mismo artista seguido en «{p.get('titulo') or 'esta'}»"))
        vistas.append(p)
    return salida


def espaciar_artistas(pistas, ventana=2, alcance=6):
    """El mismo orden, pero si una canción repite artista con una de las `ventana` anteriores se adelanta
    la primera de las `alcance` siguientes que no lo repite. Nada se quita."""
    resto = list(pistas or ())
    salida = []
    while resto:
        recientes = {artista_principal(p) for p in salida[-ventana:]} - {""}
        k = next((j for j, p in enumerate(resto[:alcance]) if artista_principal(p) not in recientes), 0)
        salida.append(resto.pop(k))
    return salida


def quitar_ya_sonadas(pistas, sonadas):
    """Sin las que ya sonaron (para lo que la app pone sola detrás)."""
    return [p for p in pistas or () if not ya_sono(p, sonadas)]


# ================================================================ resumen de un orden

def resumen_orden(antes, despues, analisis_de, ancla=None):
    """{"verdes_antes", "verdes", "rojos_antes", "rojos", "artistas_antes", "artistas", "texto"} de cómo
    cambia el orden: cuántos cambios encajan (verde) o chocan (rojo) y cuántos artistas van seguidos."""
    def contar(lista):
        verdes = rojos = seguidos = 0
        previo = ancla
        for p in lista:
            if previo is not None:
                color, _t = semaforo(analisis_de(previo), analisis_de(p))
                verdes += color == "verde"
                rojos += color == "rojo"
                if artista_principal(previo) and artista_principal(previo) == artista_principal(p):
                    seguidos += 1
            previo = p
        return verdes, rojos, seguidos
    va, ra, aa = contar(antes)
    vd, rd, ad = contar(despues)
    uniones = max(0, len(despues) - (0 if ancla is not None else 1))
    partes = [f"{vd} de {uniones} cambios encajan (antes {va})"]
    if ra or rd:
        partes.append(f"{rd} chocan (antes {ra})")
    if aa or ad:
        partes.append(f"{ad} con el mismo artista seguido (antes {aa})")
    return {"verdes_antes": va, "verdes": vd, "rojos_antes": ra, "rojos": rd, "artistas_antes": aa,
            "artistas": ad, "texto": "; ".join(partes)}


# ================================================================ plantillas de transición

# clave: (nombre, ayuda, {tipo, compases, curva, tempo, eco_largo?}, solo en la PC)
PLANTILLAS = [
    ("subida", "Subida de fiesta", "Cambio de graves de 8 compases al tempo de la que suena: la siguiente "
     "entra con toda su fuerza.", {"tipo": "graves", "compases": 8, "curva": "suave", "tempo": True}, False),
    ("corte", "Corte seco", "La siguiente entra de golpe en el primer tiempo de un compás.",
     {"tipo": "corte", "compases": 0, "curva": "corte", "tempo": False}, False),
    ("eco", "Eco largo", "La que se va se apaga con un eco largo y la siguiente entra en seco.",
     {"tipo": "eco", "compases": 1, "curva": "corte", "tempo": False, "eco_largo": True}, True),
    ("filtro", "Filtro lento", "Barrido de filtro de 16 compases: la que se va se cierra poco a poco.",
     {"tipo": "filtro", "compases": 16, "curva": "suave", "tempo": True}, False),
    ("fundido", "Fundido largo", "Una baja mientras la otra sube, durante 16 compases.",
     {"tipo": "fundido", "compases": 16, "curva": "lineal", "tempo": True}, False),
]
_SEG_SIN_TEMPO = {"subida": 12, "corte": 4, "eco": 6, "filtro": 16, "fundido": 16}


def plantilla(clave):
    return next((p for p in PLANTILLAS if p[0] == clave), None)


def paso_de_plantilla(clave, an=None, duracion=0):
    """El paso del Mezclador de una plantilla (con `plantilla` y `compases` para el DJ al compás). Los
    segundos salen de los compases al tempo de la canción (o de un valor fijo si no se sabe)."""
    pl = plantilla(clave)
    if pl is None:
        raise ValueError(f"No hay ninguna plantilla «{clave}»")
    datos = pl[3]
    bpm = _bpm(an)
    compases = int(datos["compases"])
    seg = compases * 4 * 60.0 / bpm if bpm > 0 and compases else _SEG_SIN_TEMPO[clave]
    seg = max(mezcla_dj.DUR_MIN_PASO, seg)
    paso = mezcla_dj.normalizar_paso({"entra": int(round(seg)) + 2, "dur": int(round(seg)), "tipo": datos["tipo"],
                                      "curva": datos["curva"], "tempo": datos["tempo"]}, duracion)
    paso["plantilla"] = clave
    if compases:
        paso["compases"] = compases
    if datos.get("eco_largo"):
        paso["eco_largo"] = True
    return paso


# ================================================================ cambios grabados

CLAVE_GRABADAS = "transiciones_grabadas"
MAX_GRABADAS = 40
PARECIDO_MAX = 1.5      # por encima de esta distancia de firma, la pareja no se parece lo bastante


def firma(an_a, an_b):
    """Lo que caracteriza una pareja para reconocer otras parecidas, o None sin tempo en alguna."""
    ba, bb = _bpm(an_a), _bpm(an_b)
    if ba <= 0 or bb <= 0:
        return None
    r = bb / ba
    r = min((r, r * 2, r / 2), key=lambda x: abs(x - 1))
    rel = armonia.compatibilidad_tono(an_a, an_b)["relacion"]
    return {"bpm": round(ba, 2), "dt": round(r - 1.0, 4), "rel": rel,
            "de": round(_energia(an_b) - _energia(an_a), 3)}


def distancia_firma(f1, f2):
    """0 = parejas iguales; ~1 = se notan distintas en una cosa."""
    if not f1 or not f2:
        return math.inf
    d = abs(math.log(max(1e-6, f1["bpm"]) / max(1e-6, f2["bpm"]))) / 0.08
    d += abs(f1["dt"] - f2["dt"]) / 0.04
    if f1["rel"] != f2["rel"]:
        n1 = armonia.NIVEL_RELACION.get(f1["rel"], "desconocido")
        n2 = armonia.NIVEL_RELACION.get(f2["rel"], "desconocido")
        d += 0.5 if n1 == n2 else 1.0
    d += abs(f1["de"] - f2["de"]) / 0.25
    return d


def leer_grabadas(col):
    datos = col.estado(CLAVE_GRABADAS, None) if col is not None else None
    return [g for g in (datos or []) if isinstance(g, dict) and g.get("firma") and g.get("paso")]


def guardar_grabada(col, an_a, an_b, paso, nombre="", eq_b=None, ahora=None):
    """Guarda un cambio afinado a mano para esta clase de pareja (si ya había uno casi igual, lo
    reemplaza). Devuelve lo guardado. ValueError si falta el tempo de alguna."""
    f = firma(an_a, an_b)
    if f is None:
        raise ValueError("Para guardar el cambio hace falta saber el ritmo de las dos canciones")
    p = dict(mezcla_dj.normalizar_paso(paso))
    for extra in ("compases", "eco_largo", "plantilla"):
        if (paso or {}).get(extra) not in (None, False, ""):
            p[extra] = paso[extra]
    g = {"firma": f, "paso": p, "nombre": (nombre or "Cambio guardado")[:120],
         "fecha": float(ahora if ahora is not None else time.time())}
    if eq_b and any(abs(float(x)) >= 0.5 for x in eq_b):
        g["eq"] = [round(float(x), 1) for x in list(eq_b)[:3]]
    viejas = [x for x in leer_grabadas(col) if distancia_firma(x["firma"], f) > 0.25]
    col.guardar_estado(CLAVE_GRABADAS, ([g] + viejas)[:MAX_GRABADAS])
    return g


def borrar_grabada(col, indice):
    todas = leer_grabadas(col)
    if 0 <= indice < len(todas):
        todas.pop(indice)
        col.guardar_estado(CLAVE_GRABADAS, todas)


def buscar_grabada(grabadas, an_a, an_b, maximo=PARECIDO_MAX):
    """El cambio guardado que mejor le va a esta pareja (o None si ninguno se le parece)."""
    f = firma(an_a, an_b)
    if f is None:
        return None
    mejor = None
    for g in grabadas or ():
        d = distancia_firma(g.get("firma"), f)
        if d <= maximo and (mejor is None or d < mejor[0]):
            mejor = (d, g)
    return mejor[1] if mejor else None
