# -*- coding: utf-8 -*-
"""Palabra a palabra: en qué instante se canta cada palabra de la letra.

Los tiempos por palabra salen de lo que oye el reconocedor de voz (sincronia_letra.escuchar_palabras: cada
palabra oída con su principio y su fin). Aquí se emparejan las palabras de la letra con las oídas, en orden,
aunque el reconocedor entienda mal algunas («corazón» → «corazon», «baby» → «baybe»), se salte otras o
invente coletillas que la letra no trae (ad-libs). Los coros repetidos no confunden: cada palabra solo se
puede emparejar con lo que suena cerca de su verso (los versos ya tienen tiempo).

Lo que se guarda, junto a la letra (formato de catalogo.letras):

    datos["palabras"] = [ [[desde, hasta], …] o None ]   una lista por verso, en el orden de datos["lineas"]
    datos["palabras_huella"] = huella de los textos       (si la letra cambia, no se usan)

`desde` y `hasta` son milisegundos RELATIVOS al principio del verso: si la letra se corre entera (el ajuste
fino de la persona o la sincronía automática), las palabras se corren con ella. Cada verso lleva un par por
cada palabra de `texto.split()` (lo que pintan todas las vistas). Mismo formato en el teléfono, que lo usa
cuando lo tiene (app/lib/nucleo/palabras_letra.dart).

Todo es puro (sin Qt ni audio) y se prueba con listas inventadas: pruebas/test_palabras_letra.py.
"""

import bisect
import difflib
import hashlib
import re
import statistics
import unicodedata

BANDA_S = 2.6                  # una palabra solo se busca entre lo que suena cerca de su verso (± esto)
PARECIDO_MIN = 0.72            # cuánto se tiene que parecer lo oído a la palabra para contar
MS_POR_LETRA = 70              # ritmo con que se canta, para repartir lo que no se oyó
MS_PALABRA_MIN = 120
MS_ULTIMA_MAX = 1600           # lo que como mucho dura la última palabra de un verso si no se oyó su final
CORRER_MIN_MS = 300            # corrimientos menores no se aplican (margen normal del reconocedor)
APOYOS_CORRER = 4              # versos que tienen que estar de acuerdo para correr la letra entera

_CJK = re.compile(r"[぀-ヿ㐀-䶿一-鿿豈-﫿가-힣]")


# ------------------------------------------------------------------ texto

def unidades(texto):
    """Las palabras de un verso tal como se pintan (separadas por espacios)."""
    return str(texto or "").split()


def huella_textos(textos):
    """Identifica los textos de una letra (no sus tiempos: si se corre entera, sigue siendo la misma)."""
    t = "\n".join(str(x or "").strip() for x in textos or [])
    return hashlib.sha1(t.encode("utf-8")).hexdigest()[:12]


def fichas(palabra):
    """Lo comparable de una palabra: minúsculas, sin tildes ni signos, y el chino/japonés/coreano letra a
    letra (el reconocedor no pone espacios en esos idiomas). «¡Corazón,» → ['corazon']."""
    t = unicodedata.normalize("NFKC", str(palabra or "")).lower()
    t = unicodedata.normalize("NFD", t)
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    t = unicodedata.normalize("NFC", t)
    salida = []
    actual = []
    for c in t:
        if _CJK.match(c):
            if actual:
                salida.append("".join(actual))
                actual = []
            salida.append(c)
        elif c.isalnum() or c == "'":
            actual.append(c)
        elif actual:
            salida.append("".join(actual))
            actual = []
    if actual:
        salida.append("".join(actual))
    return [x.strip("'") for x in salida if x.strip("'")]


def _parecido(a, b, memoria):
    if a == b:
        return 1.0
    k = (a, b)
    r = memoria.get(k)
    if r is None:
        r = 0.0
        if len(a) >= 3 and len(b) >= 3 and abs(len(a) - len(b)) <= 3:
            r = difflib.SequenceMatcher(None, a, b, autojunk=False).ratio()
            r = r if r >= PARECIDO_MIN else 0.0
        memoria[k] = r
    return r


# ------------------------------------------------------------------ emparejar

def casar(letra, oidas, ventanas=None):
    """Parejas (i, j), en orden: la ficha i de la letra es la j de lo oído (alineación global).

    letra, oidas: listas de fichas (texto). ventanas: [(j_desde, j_hasta)] por ficha de la letra, o None: la
    ficha i solo puede casar con oídas de ese tramo (lo que suena cerca de su verso). Lo que no casa se salta
    sin castigo (palabras mal oídas, coletillas), así que gana la cadena con más (y mejores) parecidos."""
    n, m = len(letra), len(oidas)
    if not n or not m:
        return []
    memoria = {}
    previa = [0.0] * (m + 1)
    camino = []
    for i in range(1, n + 1):
        actual = [0.0] * (m + 1)
        fila = bytearray(m + 1)
        a = letra[i - 1]
        peso = 0.6 if len(a) <= 2 and not _CJK.match(a) else 1.0      # «de», «la»… casan en cualquier sitio
        lo, hi = (0, m) if ventanas is None else ventanas[i - 1]
        for j in range(1, m + 1):
            mejor, paso = previa[j], 1
            if actual[j - 1] > mejor:
                mejor, paso = actual[j - 1], 2
            if lo <= j - 1 < hi:
                r = _parecido(a, oidas[j - 1], memoria)
                if r:
                    v = previa[j - 1] + r * peso
                    if v > mejor:
                        mejor, paso = v, 3
            actual[j], fila[j] = mejor, paso
        camino.append(fila)
        previa = actual
    parejas, i, j = [], n, m
    while i > 0 and j > 0:
        paso = camino[i - 1][j]
        if paso == 3:
            parejas.append((i - 1, j - 1))
            i, j = i - 1, j - 1
        elif paso == 2:
            j -= 1
        else:
            i -= 1
    parejas.reverse()
    return parejas


def _oidas_en_fichas(oidas):
    """[(desde_s, hasta_s, ficha)] de lo oído: cada palabra oída en sus fichas, repartiendo su tiempo."""
    salida = []
    for o in oidas or []:
        if len(o) >= 3:
            t0, t1, w = float(o[0]), float(o[1]), o[2]
        else:
            t0, w = float(o[0]), o[1]
            t1 = t0 + 0.3
        t1 = max(t1, t0 + 0.05)
        fs = fichas(w)
        for k, f in enumerate(fs):
            a = t0 + (t1 - t0) * k / len(fs)
            b = t0 + (t1 - t0) * (k + 1) / len(fs)
            salida.append((a, b, f))
    return salida


# ------------------------------------------------------------------ tiempos por palabra

def tiempos_palabras(lineas, oidas, banda_s=BANDA_S, corregir=True):
    """Los tiempos de cada palabra de una letra que ya tiene un tiempo por verso.

    lineas: [(ms, texto)] en orden. oidas: [(desde_s, hasta_s, palabra)] (o [(s, palabra)]) de lo que se oyó,
    en el tiempo de la canción. Con `corregir`, si casi todos los versos empiezan corridos lo mismo respecto a
    lo que se oye, se corren (la letra de LRCLIB a veces va adelantada o atrasada entera).

    Devuelve {"lineas": [(ms, texto)] (corridas si hizo falta), "palabras": [[[desde, hasta], …] o None],
    "corrimiento_ms": int, "casadas": n, "total": n} (tiempos relativos al verso, como se guardan)."""
    lineas = [(int(ms), str(tx)) for ms, tx in lineas or []]
    oido = sorted(_oidas_en_fichas(oidas), key=lambda x: x[0])
    vacio = {"lineas": lineas, "palabras": [None] * len(lineas), "corrimiento_ms": 0, "casadas": 0,
             "total": sum(len(unidades(tx)) for _ms, tx in lineas)}
    if not lineas or len(oido) < 4:
        return vacio
    corr = _corrimiento(lineas, oido) if corregir else 0
    if corr:
        lineas = [(max(0, ms + corr), tx) for ms, tx in lineas]
    parejas, dueno = _casar_lineas(lineas, oido, banda_s)
    tiempos = {}                                   # (verso, palabra) -> (desde_ms, hasta_ms) absolutos
    for i, j in parejas:
        v, w = dueno[i]
        a, b = oido[j][0], oido[j][1]
        previo = tiempos.get((v, w))
        if previo is None:
            tiempos[(v, w)] = (a * 1000.0, b * 1000.0)
        else:                                      # una palabra con varias fichas: de la primera a la última
            tiempos[(v, w)] = (min(previo[0], a * 1000.0), max(previo[1], b * 1000.0))
    palabras = []
    casadas = 0
    for v, (ms, tx) in enumerate(lineas):
        sig = lineas[v + 1][0] if v + 1 < len(lineas) else None
        conocidas = {w: t for (vv, w), t in tiempos.items() if vv == v}
        casadas += len(conocidas)
        palabras.append(_completar(ms, sig, unidades(tx), conocidas))
    return {"lineas": lineas, "palabras": palabras, "corrimiento_ms": corr, "casadas": casadas,
            "total": vacio["total"]}


def _corrimiento(lineas, oido):
    """ms que hay que sumar a todos los versos para que empiecen donde se oyen (0 si no está claro)."""
    textos = [w for _a, _b, w in oido]
    tiempos = [a for a, _b, _w in oido]
    votos = []
    for ms, tx in lineas:
        fs = [f for u in unidades(tx) for f in fichas(u)]
        if len(fs) < 3:
            continue
        cabeza = fs[:3]
        t = ms / 1000.0
        lo = bisect.bisect_left(tiempos, t - 25.0)
        hi = bisect.bisect_right(tiempos, t + 25.0)
        mejor = None
        for j in range(lo, min(hi, len(textos) - 2)):
            r = sum(1 for k in range(3) if cabeza[k] == textos[j + k]
                    or difflib.SequenceMatcher(None, cabeza[k], textos[j + k]).ratio() >= 0.8)
            if r >= 3 and (mejor is None or abs(tiempos[j] - t) < abs(mejor - t)):
                mejor = tiempos[j]
        if mejor is not None:
            votos.append(mejor - t)
    if len(votos) < APOYOS_CORRER:
        return 0
    # el corrimiento en el que más versos se ponen de acuerdo (±0,5 s)
    grupo = max(([v for v in votos if abs(v - c) <= 0.5] for c in votos), key=len)
    if len(grupo) < APOYOS_CORRER or len(grupo) < 0.4 * len(votos):
        return 0
    c = int(round(statistics.median(grupo) * 1000))
    return c if abs(c) >= CORRER_MIN_MS else 0


def _casar_lineas(lineas, oido, banda_s):
    letra, dueno, ventanas = [], [], []
    tiempos = [a for a, _b, _w in oido]
    for v, (ms, tx) in enumerate(lineas):
        desde = ms / 1000.0 - banda_s
        hasta = (lineas[v + 1][0] / 1000.0 if v + 1 < len(lineas) else ms / 1000.0 + 12.0) + banda_s
        lo = bisect.bisect_left(tiempos, desde)
        hi = bisect.bisect_right(tiempos, hasta)
        for w, u in enumerate(unidades(tx)):
            for f in fichas(u):
                letra.append(f)
                dueno.append((v, w))
                ventanas.append((lo, hi))
    return casar(letra, [w for _a, _b, w in oido], ventanas), dueno


def _peso(u):
    return max(1, sum(1 for c in u if c.isalnum()))


def _completar(ms, sig, palabras, conocidas):
    """[[desde, hasta], …] relativos al verso para todas sus palabras: las oídas con su tiempo y las demás
    repartidas entre las vecinas, en proporción a sus letras. None si no se oyó ninguna."""
    n = len(palabras)
    if not n or not conocidas:
        return None
    techo = (sig - 40) if sig is not None else None
    # lo oído, en orden y dentro del verso
    inicio = [None] * n
    fin = [None] * n
    ultimo = None
    for w in range(n):
        t = conocidas.get(w)
        if t is None:
            continue
        a, b = t
        if techo is not None:
            a, b = min(a, techo - 60), min(b, techo)
        if ultimo is not None and a < ultimo:
            continue                                  # fuera de orden: no se fía
        inicio[w], fin[w] = a, max(b, a + 60)
        ultimo = a
    if all(x is None for x in inicio):
        return None
    # el verso empieza en su tiempo o en la primera palabra oída, lo que llegue antes
    primera = next(w for w in range(n) if inicio[w] is not None)
    if primera > 0:
        hueco = sum(_peso(palabras[k]) for k in range(primera)) * MS_POR_LETRA
        arranque = max(ms - 300, inicio[primera] - hueco)
        _repartir(inicio, fin, palabras, 0, primera, max(0.0, arranque), inicio[primera])
    k = primera
    while k < n:
        sig_k = next((w for w in range(k + 1, n) if inicio[w] is not None), None)
        if sig_k is None:
            break
        if sig_k > k + 1:
            _repartir(inicio, fin, palabras, k + 1, sig_k, fin[k], inicio[sig_k])
        k = sig_k
    ultima_oida = k
    if ultima_oida < n - 1:
        resto = sum(_peso(palabras[w]) for w in range(ultima_oida + 1, n)) * MS_POR_LETRA
        hasta = fin[ultima_oida] + resto
        if techo is not None:
            hasta = min(hasta, techo)
        hasta = max(hasta, fin[ultima_oida] + (n - 1 - ultima_oida) * MS_PALABRA_MIN)
        _repartir(inicio, fin, palabras, ultima_oida + 1, n, fin[ultima_oida], hasta)
    # cada palabra dura hasta que empieza la siguiente (como mucho lo que se oyó, si se oyó)
    salida = []
    for w in range(n):
        a = inicio[w]
        b = fin[w]
        if w + 1 < n:
            b = min(max(b, a + MS_PALABRA_MIN), inicio[w + 1]) if inicio[w + 1] > a else a + MS_PALABRA_MIN
        else:
            b = max(b, a + MS_PALABRA_MIN)
            b = min(b, a + MS_ULTIMA_MAX) if conocidas.get(w) is None else b
            if techo is not None:
                b = min(b, max(techo, a + 60))
        salida.append([int(round(a - ms)), int(round(max(b, a + 1) - ms))])
    # en orden y sin pisarse
    for w in range(1, n):
        if salida[w][0] < salida[w - 1][0]:
            salida[w][0] = salida[w - 1][0]
        if salida[w][1] <= salida[w][0]:
            salida[w][1] = salida[w][0] + 1
    return salida


def _repartir(inicio, fin, palabras, desde, hasta, t0, t1):
    """Reparte el tramo [t0, t1] entre las palabras desde..hasta-1 según sus letras."""
    if hasta <= desde:
        return
    t1 = max(t1, t0 + (hasta - desde) * 60)
    pesos = [_peso(palabras[w]) for w in range(desde, hasta)]
    total = float(sum(pesos))
    acum = 0.0
    for k, w in enumerate(range(desde, hasta)):
        inicio[w] = t0 + (t1 - t0) * acum / total
        acum += pesos[k]
        fin[w] = t0 + (t1 - t0) * acum / total


# ------------------------------------------------------------------ letra sin nada: la transcripción

def de_transcripcion(grupos):
    """Versos y palabras de lo que se transcribió.

    grupos: [[(desde_s, hasta_s, palabra), …], …] (un verso por grupo). Devuelve ([(ms, verso)], palabras) con
    las palabras exactamente como se oyeron: cada una ya trae su tiempo."""
    lineas, palabras = [], []
    for g in grupos or []:
        piezas = []
        for o in g:
            t0 = float(o[0])
            t1 = float(o[1]) if len(o) >= 3 else t0 + 0.3
            w = o[2] if len(o) >= 3 else o[1]
            trozos = str(w or "").split()
            for k, tr in enumerate(trozos):
                a = t0 + (t1 - t0) * k / len(trozos)
                b = t0 + (t1 - t0) * (k + 1) / len(trozos)
                piezas.append((a, max(b, a + 0.05), tr))
        if not piezas:
            continue
        ms = int(round(piezas[0][0] * 1000))
        lineas.append((ms, " ".join(p[2] for p in piezas)))
        rel = [[int(round(a * 1000)) - ms, int(round(b * 1000)) - ms] for a, b, _w in piezas]
        for k in range(1, len(rel)):
            rel[k][0] = max(rel[k][0], rel[k - 1][0])
            rel[k][1] = max(rel[k][1], rel[k][0] + 1)
        palabras.append(rel)
    return lineas, palabras


# ------------------------------------------------------------------ lo que usan las vistas

def de_datos(datos):
    """Las palabras de una letra (formato de catalogo.letras) si son de ESTA letra: lista paralela a
    datos["lineas"], o None."""
    d = datos or {}
    pal = d.get("palabras")
    lineas = d.get("lineas") or []
    if not pal or not lineas or len(pal) != len(lineas):
        return None
    if d.get("palabras_huella") and d["palabras_huella"] != huella_textos(tx for _ms, tx in lineas):
        return None
    salida = []
    for (_ms, tx), p in zip(lineas, pal):
        ok = isinstance(p, (list, tuple)) and len(p) == len(unidades(tx)) and all(
            isinstance(x, (list, tuple)) and len(x) == 2 for x in p)
        salida.append([(int(a), int(b)) for a, b in p] if ok else None)
    return salida if any(x is not None for x in salida) else None


def poner(datos, lineas, palabras):
    """Copia de `datos` con estos versos y sus palabras (lo que se guarda en la caché)."""
    d = dict(datos or {})
    d["lineas"] = [(int(ms), str(tx)) for ms, tx in lineas]
    d["palabras"] = [None if p is None else [[int(a), int(b)] for a, b in p] for p in palabras]
    d["palabras_huella"] = huella_textos(tx for _ms, tx in d["lineas"])
    return d


def tiene_palabras(datos):
    return de_datos(datos) is not None


def absolutas(ms, rel):
    """De relativos al verso a ms de la canción."""
    return [(ms + a, ms + b) for a, b in rel or []]


def avance(texto, palabras, ms):
    """Cuánto del verso se ha cantado (0..1, por letras) en el ms `ms`, con los tiempos ABSOLUTOS de sus
    palabras: lo ya dicho entero, la palabra que suena en proporción a lo que lleva y, entre palabras, quieto."""
    us = unidades(texto)
    if not us or not palabras or len(palabras) != len(us):
        return None
    total = sum(len(u) for u in us) + len(us) - 1
    hecho = 0.0
    for k, (u, (a, b)) in enumerate(zip(us, palabras)):
        largo = len(u) + (1 if k + 1 < len(us) else 0)
        if ms >= b:
            hecho += largo
            continue
        if ms > a:
            hecho += len(u) * (ms - a) / max(1, b - a)
        break
    return max(0.0, min(1.0, hecho / max(1, total)))


def palabra_en(palabras, ms):
    """Índice de la palabra que suena (o la última ya dicha) en `ms`; -1 si aún no empieza."""
    i = -1
    for k, (a, _b) in enumerate(palabras or []):
        if a <= ms:
            i = k
        else:
            break
    return i


# ------------------------------------------------------------------ LRC con marcas por palabra

_MARCA = re.compile(r"<(\d+):(\d+(?:[.:]\d+)?)>")


def de_lrc_mejorado(fila, ms_verso):
    """Las palabras de una fila de LRC «mejorado» (`[00:12.00]<00:12.00>Hola <00:12.40>amor <00:13.10>`):
    [[desde, hasta], …] relativos al verso para cada palabra de su texto limpio, o None si no trae marcas."""
    marcas = list(_MARCA.finditer(fila or ""))
    if not marcas:
        return None
    cuerpo = re.sub(r"\[\d+:\d+(?:[.:]\d+)?\]", "", fila)
    trozos = []                                       # (ms, texto que sigue a la marca)
    for m in _MARCA.finditer(cuerpo):
        fin = len(cuerpo)
        siguiente = _MARCA.search(cuerpo, m.end())
        if siguiente:
            fin = siguiente.start()
        t = int((int(m.group(1)) * 60 + float(m.group(2).replace(":", "."))) * 1000)
        trozos.append((t, cuerpo[m.end():fin]))
    texto = re.sub(r"\s+", " ", _MARCA.sub("", cuerpo)).strip()
    us = unidades(texto)
    if not us:
        return None
    # a qué marca pertenece el principio de cada palabra
    salida = []
    pos = 0
    acumulado = ""
    inicios = []
    for t, tx in trozos:
        inicios.append((len(acumulado), t))
        acumulado += tx
    limpio = re.sub(r"\s+", " ", acumulado).strip()
    if limpio != texto:
        return None
    for u in us:
        k = acumulado.find(u, pos)
        if k < 0:
            return None
        pos = k + len(u)
        t0 = max((t for p, t in inicios if p <= k), default=trozos[0][0])
        t1 = min((t for p, t in inicios if p >= pos), default=None)
        salida.append([t0, t1])
    ultimo = trozos[-1][0]
    for k, par in enumerate(salida):
        if par[1] is None:
            par[1] = salida[k + 1][0] if k + 1 < len(salida) else max(ultimo, par[0] + 400)
        if par[1] <= par[0]:
            par[1] = par[0] + 1
    return [[a - ms_verso, b - ms_verso] for a, b in salida]
