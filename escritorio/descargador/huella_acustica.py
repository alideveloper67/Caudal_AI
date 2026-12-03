# -*- coding: utf-8 -*-
"""Canciones repetidas por su sonido, no por su nombre (mismas cuentas en la app:
app/lib/nucleo/huella_acustica.dart).

Cada canción se resume en una «huella»: del audio en mono a 5512 Hz se toman cuadros de 0,37 s
cada 23 ms, se mide la energía de 33 bandas entre 300 y 2000 Hz y se guardan 32 bits por cuadro:
el signo de cómo cambia la diferencia entre bandas vecinas en ~90 ms (la idea de Haitsma y
Kalker). Ese signo no cambia al recomprimir, al subir o bajar el volumen ni al pasar por otro
formato; sí cambia con otra interpretación (en vivo, otra mezcla, otro tempo).

Dos huellas se comparan deslizando una sobre la otra (hasta ±20 s: intros de distinto largo) y
contando cuántos bits difieren (tasa de error de bits, BER). Medido con audio sintético pasado por
MP3 de 64 y 128 kbps: BER 0,07-0,13; canciones distintas: 0,45-0,48; la misma melodía tocada de
otra forma queda en medio. Para no comparar todo con todo, antes se mira el «contorno» (cómo sube
y baja la energía cada medio segundo en 4 bandas): si no se parece en ningún desfase, no se
escucha más. La decisión siempre es acústica; título y duración solo dicen qué comparar.
"""

import base64
import os
import re
import sqlite3
import threading
import time
import unicodedata

HZ = 5512
VENTANA = 2048               # 0,37 s
SALTO = 128                  # 23 ms
PASO_T = 4                   # los bits miran cómo cambia en 4 cuadros (~93 ms)
SEGUNDOS = 90                # lo que se escucha de cada canción (desde el principio)
F_MIN, F_MAX = 300.0, 2000.0
BANDAS = 33                  # 33 bandas -> 32 bits por cuadro
PISO = 1e-2                  # piso de energía relativo: las bandas casi vacías no deciden
GRUPOS = ((0, 8), (8, 16), (16, 24), (24, 33))   # bandas del contorno
CONTORNO_CUADROS = 22           # cuadros por bloque del contorno
CONTORNO_S = CONTORNO_CUADROS * SALTO / HZ     # ~0,51 s
VERSION = 1
MAX_DESFASE_S = 20.0         # cuánto puede estar corrida una respecto a la otra
SOLAPE_MIN_S = 20.0          # lo mínimo que tienen que coincidir en el tiempo
CONTORNO_MIN = 0.45          # parecido del contorno para merecer la comparación fina

# BER -> parecido: 0,10 o menos es 100 %, 0,42 o más es 0 %
BER_IGUAL, BER_NADA = 0.10, 0.42
MISMA_GRABACION = 0.62       # parecido desde el que es la misma grabación (BER <= ~0,22)
PARECIDA = 0.28              # desde aquí se enseña como «parecida» (¿otra versión?), sin proponer borrar


# ================================================================ huella

def _energias(x):
    """Energía (log, con piso) de las 33 bandas en cada cuadro: matriz cuadros x 33."""
    import numpy as np
    n = 1 + (len(x) - VENTANA) // SALTO
    w = np.hanning(VENTANA).astype(np.float32)
    bordes = np.round(np.geomspace(F_MIN, F_MAX, BANDAS + 1) / (HZ / VENTANA)).astype(int)
    e = np.zeros((n, BANDAS), np.float32)
    for k in range(0, n, 1000):
        idx = np.arange(VENTANA)[None] + SALTO * np.arange(k, min(n, k + 1000))[:, None]
        p = np.abs(np.fft.rfft(x[idx] * w, axis=1)) ** 2
        for b in range(BANDAS):
            e[k:k + len(p), b] = p[:, bordes[b]:max(bordes[b] + 1, bordes[b + 1])].sum(1)
    return np.log10(e + PISO * float(e.mean()) + 1e-12)


def analizar_muestras(muestras, hz=HZ):
    """{'huella': [enteros de 32 bits], 'contorno': [[...] x 4]} de audio mono a 5512 Hz
    (float de -1 a 1 o enteros de 16 bits), o None si dura menos de ~5 s."""
    import numpy as np
    if hz != HZ:
        raise ValueError("la huella espera audio a 5512 Hz")
    x = np.asarray(muestras, dtype=np.float32)
    if x.size and np.abs(x).max() > 2.0:          # llegó en enteros de 16 bits
        x = x / 32768.0
    if 1 + (len(x) - VENTANA) // SALTO < 200:
        return None
    e = _energias(x)
    d = e[:, :-1] - e[:, 1:]                       # diferencia entre bandas vecinas
    bits = (d[PASO_T:] - d[:-PASO_T]) > 0          # cómo cambia en ~90 ms
    pesos = (1 << np.arange(32, dtype=np.uint64)).astype(np.uint64)
    huella = [int(v) for v in (bits.astype(np.uint64) * pesos).sum(1)]
    return {"huella": huella, "contorno": _contorno(e)}


def huella_de_muestras(muestras, hz=HZ):
    r = analizar_muestras(muestras, hz)
    return r["huella"] if r else None


def _contorno(e):
    import numpy as np
    por_bloque = CONTORNO_CUADROS
    nb = e.shape[0] // por_bloque
    salida = []
    for a, b in GRUPOS:
        g = e[:nb * por_bloque, a:b].mean(1).reshape(nb, por_bloque).mean(1)
        g = g - g.mean()
        s = float(g.std()) or 1.0
        salida.append([round(float(v) / s, 3) for v in g])
    return salida


def _arr(h):
    import numpy as np
    return np.asarray(h, dtype=np.uint32)


def _popcount(x):
    import numpy as np
    return int(np.unpackbits(np.ascontiguousarray(x).view(np.uint8)).sum())


def _ber_en(a, b, d, paso=1):
    """BER de `a[i]` contra `b[i - d]` en lo que se solapan, y cuántos cuadros."""
    i0, i1 = max(0, d), min(len(a), len(b) + d)
    if i1 - i0 <= 0:
        return 1.0, 0
    ta, tb = a[i0:i1:paso], b[i0 - d:i1 - d:paso]
    return _popcount(ta ^ tb) / (32.0 * len(ta)), i1 - i0


def parecido_de_ber(ber):
    return max(0.0, min(1.0, (BER_NADA - ber) / (BER_NADA - BER_IGUAL)))


def comparar(h1, h2, max_desfase_s=MAX_DESFASE_S, desfases_s=None):
    """{'parecido' 0..1, 'ber', 'desfase_s' (cuánto empieza después la segunda), 'solape_s'}.
    Con `desfases_s` (lo que sugiere el contorno) solo se busca a ±0,75 s de esos; si no, en
    todo ±`max_desfase_s`, primero a saltos (1 de cada 4 cuadros) y luego fino."""
    nada = {"parecido": 0.0, "ber": 0.5, "desfase_s": 0.0, "solape_s": 0.0}
    if not h1 or not h2:
        return nada
    a, b = _arr(h1), _arr(h2)
    cps = HZ / SALTO
    tope = int(max_desfase_s * cps)
    minimo = int(min(SOLAPE_MIN_S * cps, 0.6 * min(len(a), len(b))))
    if desfases_s:
        radio = int(0.75 * cps)
        centros = sorted({int(round(-s * cps)) for s in desfases_s})
        probar = sorted({d for c in centros for d in range(c - radio, c + radio + 1) if -tope <= d <= tope})
    else:
        probar = range(-tope, tope + 1)
    mejor = (1.0, 0, 0)
    for d in probar:
        ber, n = _ber_en(a, b, d, paso=4)
        if n >= minimo and ber < mejor[0]:
            mejor = (ber, d, n)
    if mejor[2] == 0:
        return nada
    finos = []
    for d in range(mejor[1] - 4, mejor[1] + 5):
        ber, n = _ber_en(a, b, d)
        if n >= minimo:
            finos.append((ber, d, n))
    ber, d, n = min(finos) if finos else mejor
    return {"parecido": round(parecido_de_ber(ber), 3), "ber": round(ber, 4),
            "desfase_s": round(-d / cps, 2), "solape_s": round(n / cps, 1)}


def desfases_por_contorno(c1, c2, max_desfase_s=MAX_DESFASE_S, n=2):
    """[(parecido del contorno -1..1, desfase en s)] de los `n` mejores desfases (el desfase dice
    cuánto empieza después la segunda). Barato: sirve para decidir si vale la pena comparar fino."""
    import numpy as np
    if not c1 or not c2 or len(c1) != len(c2):
        return []
    a = np.asarray(c1, np.float32)
    b = np.asarray(c2, np.float32)
    la, lb = a.shape[1], b.shape[1]
    tope = int(max_desfase_s / CONTORNO_S)
    minimo = int(min(SOLAPE_MIN_S / CONTORNO_S, 0.6 * min(la, lb)))
    if minimo <= 0:
        return []
    total = np.zeros(la + lb - 1, np.float32)
    for k in range(a.shape[0]):
        total += np.correlate(a[k], b[k], "full")     # índice t -> desfase d = t - (lb - 1)
    salida = []
    for t in range(len(total)):
        d = t - (lb - 1)
        if abs(d) > tope:
            continue
        solape = min(la, lb + d) - max(0, d)
        if solape < minimo:
            continue
        salida.append((float(total[t]) / (a.shape[0] * solape), -d * CONTORNO_S))
    salida.sort(reverse=True)
    elegidos = []
    for p, s in salida:
        if all(abs(s - s2) > 2.0 for _p, s2 in elegidos):
            elegidos.append((round(p, 3), s))
        if len(elegidos) >= n:
            break
    return elegidos


# ================================================================ empaquetar

def a_texto(h):
    """La huella en base64 (4 bytes por cuadro, little endian): lo que se guarda."""
    import struct
    return base64.b64encode(struct.pack(f"<{len(h)}I", *h)).decode("ascii")


def de_texto(t):
    import struct
    datos = base64.b64decode(t or "")
    return list(struct.unpack(f"<{len(datos) // 4}I", datos[:len(datos) // 4 * 4]))


# ================================================================ quién se compara con quién

_ADORNOS = re.compile(r"[\(\[][^\)\]]*(official|oficial|video|vídeo|lyrics?|letra|audio|hd|hq|4k|mv|"
                      r"visualizer|remaster(ed)?|en vivo|live|directo|version|versión)[^\)\]]*[\)\]]", re.I)


def titulo_normal(p):
    t = _ADORNOS.sub("", str((p or {}).get("titulo") or ""))
    t = unicodedata.normalize("NFD", t.lower())
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    t = re.sub(r"[^a-z0-9]+", " ", t).strip()
    artista = re.sub(r"[^a-z0-9]+", " ", unicodedata.normalize("NFD", str((p or {}).get("artista") or "").lower()))
    artista = "".join(c for c in artista if unicodedata.category(c) != "Mn").strip()
    if artista and t.startswith(artista + " ") and len(t) > len(artista) + 2:
        t = t[len(artista):].strip()           # «Artista - Canción» de los videos subidos
    return t


def duracion_cercana(d1, d2):
    """Duraciones que podrían ser la misma grabación (±10 % o ±15 s; sin dato, sí)."""
    if not d1 or not d2:
        return True
    return abs(d1 - d2) <= max(15.0, 0.10 * max(d1, d2))


def pares_candidatos(items, contorno_min=CONTORNO_MIN):
    """[(i, j, [desfases en s])] que merece la pena escuchar. `items`: [{'duracion', 'contorno',
    'titulo_n'}]. Entran si la duración encaja (o se llaman igual) y el contorno se parece en algún
    desfase; si se llaman igual pero el contorno no se parece, igual se comparan (para enseñar
    «otra versión» con su porcentaje bajo)."""
    pares = []
    n = len(items)
    for i in range(n):
        for j in range(i + 1, n):
            ti, tj = items[i].get("titulo_n"), items[j].get("titulo_n")
            mismo_titulo = bool(ti) and ti == tj
            if not mismo_titulo and not duracion_cercana(items[i].get("duracion"), items[j].get("duracion")):
                continue
            lags = desfases_por_contorno(items[i].get("contorno"), items[j].get("contorno"))
            buenos = [s for p, s in lags if p >= contorno_min]
            if buenos:
                pares.append((i, j, buenos))
            elif mismo_titulo:
                pares.append((i, j, None))
    return pares


def agrupar(items, comparar_par=None, contorno_min=CONTORNO_MIN, al_avanzar=None):
    """Grupos de canciones que suenan igual (o parecido). `items`: [{'clave', 'huella', 'contorno',
    'duracion', 'titulo_n', ...}]. Devuelve [{'miembros': [indices], 'parecidos': {(i, j): resultado}}],
    solo los de 2 o más, del más seguro al menos."""
    if comparar_par is None:
        def comparar_par(a, b, desfases):
            return comparar(a["huella"], b["huella"], desfases_s=desfases)
    pares = pares_candidatos(items, contorno_min)
    padre = list(range(len(items)))

    def raiz(i):
        while padre[i] != i:
            padre[i] = padre[padre[i]]
            i = padre[i]
        return i
    resultados = {}
    for k, (i, j, desfases) in enumerate(pares):
        if al_avanzar:
            al_avanzar(k + 1, len(pares))
        r = comparar_par(items[i], items[j], desfases)
        if r["parecido"] >= PARECIDA:
            resultados[(i, j)] = r
            padre[raiz(i)] = raiz(j)
    grupos = {}
    for i in range(len(items)):
        grupos.setdefault(raiz(i), []).append(i)
    salida = []
    for miembros in grupos.values():
        if len(miembros) < 2:
            continue
        propios = {k: v for k, v in resultados.items() if k[0] in miembros}
        salida.append({"miembros": sorted(miembros), "parecidos": propios})
    salida.sort(key=lambda g: -max(r["parecido"] for r in g["parecidos"].values()))
    return salida


def parecido_entre(grupo, i, j):
    """El parecido medido entre dos miembros de un grupo (None si no se comparó directo)."""
    r = grupo["parecidos"].get((min(i, j), max(i, j)))
    return r["parecido"] if r else None


# ================================================================ con cuál quedarse

def puntos_para_quedarse(p, me_gusta=False, escuchas=0):
    """Cuál conviene conservar: el archivo descargado (suena sin internet), de más calidad,
    el que te gusta y el que más escuchas."""
    puntos = 0.0
    if p.get("archivo"):
        puntos += 100
    calidad = str(p.get("calidad") or "")
    m = re.search(r"(\d{2,4})\s*k", calidad.lower())
    if m:
        puntos += min(40, int(m.group(1)) / 8)
    elif "flac" in calidad.lower() or "wav" in calidad.lower():
        puntos += 45
    puntos += min(20, (p.get("tamano") or 0) / 1e6)
    if me_gusta:
        puntos += 15
    puntos += min(15, escuchas)
    return puntos


def proponer(grupo, items, me_gusta=lambda _c: False, escuchas=lambda _c: 0):
    """[(indice, accion)] con accion 'conservar' | 'quitar' | 'otra_version'. Se conserva la mejor;
    se propone quitar SOLO lo que es la misma grabación que esa. Lo parecido pero no igual
    (en vivo, remasterizada, otra mezcla) se deja como «otra versión»: decide la persona."""
    miembros = grupo["miembros"]
    mejor = max(miembros, key=lambda i: puntos_para_quedarse(items[i], me_gusta(items[i].get("clave")),
                                                             escuchas(items[i].get("clave"))))
    salida = []
    for i in miembros:
        if i == mejor:
            salida.append((i, "conservar"))
            continue
        par = parecido_entre(grupo, i, mejor)
        if par is None:
            # sin medición directa con la elegida: vale la más baja del camino (prudencia)
            par = min(r["parecido"] for k, r in grupo["parecidos"].items() if i in k)
        salida.append((i, "quitar" if par >= MISMA_GRABACION else "otra_version"))
    return mejor, salida


# ================================================================ audio con ffmpeg

def decodificar(origen, exe, segundos=SEGUNDOS, cabeceras=None):
    """Audio mono a 5512 Hz (numpy float32) de los primeros `segundos`, o None."""
    import subprocess
    import numpy as np
    if not exe or not origen:
        return None
    cmd = [exe, "-hide_banner", "-nostats", "-nostdin", "-loglevel", "error"]
    if cabeceras:
        if cabeceras.get("User-Agent"):
            cmd += ["-user_agent", cabeceras["User-Agent"]]
        otras = "".join(f"{k}: {v}\r\n" for k, v in cabeceras.items()
                        if v and k.lower() not in ("user-agent", "accept-encoding"))
        if otras:
            cmd += ["-headers", otras]
        cmd += ["-rw_timeout", "15000000"]
    cmd += ["-t", str(int(segundos)), "-i", origen, "-vn", "-sn", "-dn", "-ac", "1",
            "-ar", str(HZ), "-f", "s16le", "-"]
    banderas = getattr(subprocess, "CREATE_NO_WINDOW", 0) | getattr(subprocess, "IDLE_PRIORITY_CLASS", 0)
    try:
        r = subprocess.run(cmd, capture_output=True, timeout=180, creationflags=banderas)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0 or len(r.stdout) < HZ * 2 * 5:
        return None
    return np.frombuffer(r.stdout[:len(r.stdout) // 2 * 2], dtype="<i2").astype(np.float32) / 32768.0


def ffmpeg_exe():
    """El ffmpeg que trae Caudal (bin/ffmpeg.exe) o el del sistema."""
    try:
        from .reproduccion import _ffmpeg_exe
        exe = _ffmpeg_exe()
        if exe:
            return exe
    except Exception:  # noqa: BLE001
        pass
    import shutil
    return shutil.which("ffmpeg")


def numpy_disponible():
    try:
        import numpy  # noqa: F401
        return True
    except ImportError:
        return False


# ================================================================ caché (base propia, junto a la colección)

class CacheHuellas:
    """Huellas ya calculadas, por clave de pista, en `huellas_acusticas.db` (aparte de la colección:
    10 KB por canción no caben bien en el estado)."""

    def __init__(self, archivo):
        self.archivo = str(archivo)
        self._cerrojo = threading.RLock()
        self.con = sqlite3.connect(self.archivo, check_same_thread=False, timeout=10)
        self.con.execute("""CREATE TABLE IF NOT EXISTS huellas (
            clave TEXT PRIMARY KEY, version INTEGER, duracion REAL, contorno TEXT,
            huella TEXT, origen TEXT, fecha REAL)""")
        self.con.commit()

    @classmethod
    def de_coleccion(cls, col):
        arch = str(getattr(col, "archivo", "") or "")
        if not arch or arch == ":memory:":
            return cls(":memory:")
        return cls(os.path.join(os.path.dirname(arch), "huellas_acusticas.db"))

    def leer(self, clave):
        with self._cerrojo:
            f = self.con.execute("SELECT version, duracion, contorno, huella, origen FROM huellas WHERE clave = ?",
                                 (clave,)).fetchone()
        if not f or f[0] != VERSION:
            return None
        import json
        return {"duracion": f[1], "contorno": json.loads(f[2] or "[]"), "huella": de_texto(f[3]),
                "origen": f[4] or ""}

    def claves(self):
        with self._cerrojo:
            return {f[0] for f in self.con.execute("SELECT clave FROM huellas WHERE version = ?", (VERSION,))}

    def guardar(self, clave, duracion, contorno, huella, origen):
        import json
        with self._cerrojo:
            self.con.execute("INSERT OR REPLACE INTO huellas VALUES (?,?,?,?,?,?,?)",
                             (clave, VERSION, float(duracion or 0), json.dumps(contorno), a_texto(huella),
                              origen, time.time()))
            self.con.commit()

    def olvidar(self, clave):
        with self._cerrojo:
            self.con.execute("DELETE FROM huellas WHERE clave = ?", (clave,))
            self.con.commit()

    def cerrar(self):
        with self._cerrojo:
            self.con.close()


def calcular(origen, exe=None, cabeceras=None):
    """(segundos analizados, contorno, huella) de un archivo o enlace, o None."""
    x = decodificar(origen, exe or ffmpeg_exe(), cabeceras=cabeceras)
    if x is None:
        return None
    r = analizar_muestras(x)
    if not r:
        return None
    return len(x) / HZ, r["contorno"], r["huella"]


# ================================================================ qué se analiza

def canciones_propias(col):
    """Lo que es tuyo: archivos descargados (o importados), Tus me gusta y lo que está en tus listas.
    Sin repetir clave. Cada una lleva 'origen': 'archivo' o 'internet'."""
    vistas, salida = set(), []

    def poner(p):
        c = p.get("clave")
        if not c or c in vistas:
            return
        vistas.add(c)
        local = bool(p.get("archivo")) or (p.get("video_id") and col.copia_local(p["video_id"]) is not None)
        salida.append(dict(p, _origen="archivo" if local else "internet"))
    for p in col.descargadas(solo_audio=True):
        poner(p)
    for p in col.lista_me_gusta():
        poner(p)
    for l in col.listas():
        for p in col.pistas_de_lista(l["id"]):
            poner(p)
    return salida


def archivo_de(col, p):
    """Ruta del archivo en el disco de esa canción (descargada o con copia local), o None."""
    a = p.get("archivo")
    if a and os.path.exists(a):
        return a
    if p.get("video_id"):
        c = col.copia_local(p["video_id"])
        if c and os.path.exists(c[0]):
            return c[0]
    return None
