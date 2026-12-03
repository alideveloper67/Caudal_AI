# -*- coding: utf-8 -*-
"""Traduce la letra de una cancion linea a linea (como YouTube Music Premium).

Dos caminos sin clave, por si uno falla: el traductor publico de Google y, de
respaldo, MyMemory (API gratuita y documentada). La letra se manda por trozos
con sus saltos de linea y cada linea traducida vuelve a su sitio.
"""

import re
import threading

import requests

from .memoria import DiccionarioLimitado

_CACHE = DiccionarioLimitado(300)       # las traducciones de las 300 últimas letras
_CANDADO = threading.Lock()
MISMO_IDIOMA = "mismo"


class _MismoIdioma(Exception):
    pass


def traducir(clave, lineas, destino="es"):
    """Lista con la traduccion de cada linea ('' si esa linea no la necesita),
    MISMO_IDIOMA si la letra ya esta en `destino`, o None si no se pudo."""
    k = f"{clave}|{destino}"
    with _CANDADO:
        if k in _CACHE:
            return _CACHE[k]
    resultado = _traducir(list(lineas), destino)
    if resultado is not None:  # un fallo de red no se guarda: se reintenta
        with _CANDADO:
            _CACHE[k] = resultado
    return resultado


def _traducir(lineas, destino):
    if not any(l.strip() for l in lineas):
        return MISMO_IDIOMA
    for motor, maximo in ((_google, 1400), (_mymemory, 380)):
        try:
            return _por_trozos(lineas, destino, motor, maximo)
        except _MismoIdioma:
            return MISMO_IDIOMA
        except Exception:  # noqa: BLE001 - al siguiente camino
            continue
    return None


def _por_trozos(lineas, destino, motor, maximo):
    trozos, actual, largo = [], [], 0
    for i, l in enumerate(lineas):
        l = l.strip()
        if not l:
            continue
        if actual and largo + len(l) + 1 > maximo:
            trozos.append(actual)
            actual, largo = [], 0
        actual.append(i)
        largo += len(l) + 1
    if actual:
        trozos.append(actual)

    salida = [""] * len(lineas)
    for t in trozos:
        texto = "\n".join(lineas[i].strip() for i in t)
        traducido, origen = motor(texto, destino)
        if origen and origen.split("-")[0] == destino:
            raise _MismoIdioma()
        partes = traducido.split("\n")
        if len(partes) == len(t):
            for k, i in enumerate(t):
                salida[i] = partes[k].strip()
        else:  # el traductor junto o partio lineas: una por una
            for i in t:
                una, _ = motor(lineas[i].strip(), destino)
                salida[i] = una.replace("\n", " ").strip()
    for i, l in enumerate(lineas):
        if _igual(salida[i], l):
            salida[i] = ""
    if not any(salida):
        raise _MismoIdioma()
    return salida


def _igual(a, b):
    def n(s):
        return re.sub(r"[\W_]+", "", (s or "").lower())
    return n(a) == n(b)


def _google(texto, destino):
    r = requests.post(
        "https://translate.googleapis.com/translate_a/single",
        params={"client": "gtx", "sl": "auto", "tl": destino, "dt": "t"},
        data={"q": texto}, timeout=15)
    r.raise_for_status()
    return leer_google(r.json())


def leer_google(d):
    """[[["trad","orig",...],...],None,"en",...] -> (texto, idioma)."""
    if not isinstance(d, list) or not d or not isinstance(d[0], list):
        raise ValueError("respuesta rara")
    texto = "".join(s[0] for s in d[0] if isinstance(s, list) and s and isinstance(s[0], str))
    idioma = d[2] if len(d) > 2 and isinstance(d[2], str) else ""
    return texto, idioma


def leer_romanizacion(d):
    """La pronunciación del texto original que manda Google con dt=rm: [..., [None, None, None, "rom"]]."""
    if not isinstance(d, list) or not d or not isinstance(d[0], list):
        raise ValueError("respuesta rara")
    for s in reversed(d[0]):
        if isinstance(s, list) and len(s) >= 4 and s[0] is None and isinstance(s[3], str):
            return s[3]
    return ""


def _google_rm(texto, destino="es"):
    """(traducción, pronunciación del original, idioma) en una sola pregunta."""
    r = requests.post(
        "https://translate.googleapis.com/translate_a/single",
        params={"client": "gtx", "sl": "auto", "tl": destino, "dt": ["t", "rm"]},
        data={"q": texto}, timeout=15)
    r.raise_for_status()
    d = r.json()
    traducido, idioma = leer_google(d)
    return traducido, leer_romanizacion(d), idioma


# ------------------------------------------------------------------ pronunciación

_CACHE_PRON = DiccionarioLimitado(300)


def pronunciar(clave, lineas):
    """La pronunciación de cada línea en letras latinas ('' si la línea no la necesita).

    El coreano y el cirílico se hacen aquí, exactos y sin internet (pronunciacion.py). El japonés con kanji y
    el chino los lee el traductor público de Google (sabe que 君 es «kimi»); sin red, el kana se hace por
    tabla y el kanji se queda sin pronunciación (y no se guarda: se reintenta luego)."""
    from . import pronunciacion
    lineas = [str(x or "") for x in lineas]
    with _CANDADO:
        if clave in _CACHE_PRON:
            return _CACHE_PRON[clave]
    salida = [""] * len(lineas)
    remotas = []
    for i, l in enumerate(lineas):
        if not pronunciacion.necesita(l):
            continue
        if pronunciacion.local_exacta(l):
            salida[i] = pronunciacion.romanizar_local(l)
        else:
            remotas.append(i)
    completa = True
    if remotas:
        rom = None
        try:
            rom = _pronunciar_remoto([lineas[i] for i in remotas])
        except Exception:  # noqa: BLE001 - sin red: lo que se pueda aquí
            rom = None
        if rom is None:
            completa = False
            for i in remotas:
                if "han" not in pronunciacion.alfabetos(lineas[i]):
                    salida[i] = pronunciacion.romanizar_local(lineas[i])
        else:
            for i, r in zip(remotas, rom):
                salida[i] = r
    salida = ["" if _igual(s, l) else s for s, l in zip(salida, lineas)]
    if completa:
        with _CANDADO:
            _CACHE_PRON[clave] = salida
    return salida


def _pronunciar_remoto(lineas, maximo=1400):
    """La pronunciación de varias líneas (por trozos, como la traducción)."""
    salida = []
    trozo, largo = [], 0
    trozos = []
    for l in lineas:
        if trozo and largo + len(l) + 1 > maximo:
            trozos.append(trozo)
            trozo, largo = [], 0
        trozo.append(l.strip())
        largo += len(l) + 1
    if trozo:
        trozos.append(trozo)
    for t in trozos:
        _tr, rom, _id = _google_rm("\n".join(t))
        partes = rom.split("\n")
        if len(partes) == len(t):
            salida.extend(p.strip() for p in partes)
        else:                                       # juntó o partió líneas: una por una
            for l in t:
                salida.append(_google_rm(l)[1].replace("\n", " ").strip())
    return salida


# ------------------------------------------------------------------ una palabra suelta (modo aprender)

_CACHE_PALABRAS = DiccionarioLimitado(2000)


def limpiar_palabra(palabra):
    """La palabra sin signos alrededor: «¡corazón,» → «corazón»."""
    return re.sub(r"^[\W_]+|[\W_]+$", "", str(palabra or ""))


def traducir_palabra(palabra, destino="es", idioma=""):
    """{"palabra", "pronunciacion", "significado", "idioma"} de una palabra de la letra, o None sin red.
    `idioma`: el de la canción, si se sabe (una palabra sola a veces engaña al detector)."""
    from . import pronunciacion
    p = limpiar_palabra(palabra)
    if not p:
        return None
    k = f"{p.lower()}|{destino}"
    with _CANDADO:
        if k in _CACHE_PALABRAS:
            return dict(_CACHE_PALABRAS[k])
    try:
        tr, rom, origen = _google_rm(p, destino)
    except Exception:  # noqa: BLE001
        try:
            tr, origen = _mymemory(p, destino)
            rom = ""
        except Exception:  # noqa: BLE001
            return None
    if pronunciacion.local_exacta(p):
        rom = pronunciacion.romanizar_local(p)
    elif not pronunciacion.necesita(p):
        rom = ""
    origen = (origen or idioma or "").split("-")[0]
    r = {"palabra": p, "pronunciacion": rom.strip(), "significado": (tr or "").strip(),
         "idioma": origen}
    if _igual(r["significado"], p):
        r["significado"] = ""                    # no tiene traducción (un nombre, una exclamación…)
    with _CANDADO:
        _CACHE_PALABRAS[k] = dict(r)
    return r


def _mymemory(texto, destino):
    r = requests.get("https://api.mymemory.translated.net/get",
                     params={"q": texto, "langpair": f"autodetect|{destino}"}, timeout=15)
    d = r.json()
    if "DISTINCT LANGUAGES" in str(d.get("responseDetails", "")).upper():
        raise _MismoIdioma()
    if str(d.get("responseStatus")) != "200" or d.get("quotaFinished"):
        raise RuntimeError(f"mymemory {d.get('responseStatus')}")
    datos = d.get("responseData") or {}
    return str(datos.get("translatedText") or ""), str(datos.get("detectedLanguage") or "")
