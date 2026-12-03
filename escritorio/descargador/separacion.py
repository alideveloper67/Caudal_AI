# -*- coding: utf-8 -*-
"""Separar una canción en sus partes: voz, batería, bajo y resto (lo usan el Modo ensayo y, más adelante, la mezcla DJ).

Cómo se separa (modo «normal», solo numpy, sin modelos que bajar):

1. **Lo que se sostiene y lo que cambia** (HPSS en dos pasadas, FitzGerald). Primero con ventanas largas (8192
   muestras): lo que se mantiene igual en el tiempo (acordes, bajo, colchones) queda aparte de lo que cambia (voz
   con vibrato, golpes). Luego, con ventanas cortas (1024), lo que cambia se divide otra vez: lo que dura un poco y
   tiene tono (la voz) y lo que es un golpe ancho en frecuencias (la batería).
2. **Dónde está en el estéreo**: la voz casi siempre va al centro; lo que es «voz» por tono pero suena a un lado
   pasa al resto.
3. **En qué frecuencias**: el bajo es lo sostenido por debajo de ~160 Hz; la voz vive entre ~120 Hz y ~12 kHz.

Todas las máscaras son suaves (Wiener) y cada paso deja el sobrante como resta exacta: **las cuatro partes suman la
canción original** (con todo al 100 % suena igual que siempre).

Se trabaja por bloques de 60 s (con bordes que se funden), así la memoria no crece con canciones largas, se puede
cancelar entre bloques y se avisa el progreso.

Las partes se guardan en caché en un solo FLAC de 8 canales (voz, batería, bajo y resto, en pares estéreo):
reproducirlo es perfectamente sincrónico y mpv mezcla las partes con volúmenes que se cambian al momento
(`filtro_mezcla` + `af-command`). Para usar una parte suelta (p. ej. la mezcla DJ: la voz de A sobre el
instrumental de B) se exporta a su propio archivo estéreo con `exportar`.

API (ver también `Separacion`):

    sep = separar(pista_o_archivo, progreso=fn(0..1, texto), cancelar=threading.Event())
    sep.archivo                      # FLAC de 8 canales
    sep.exportar(["voz"])            # {"voz": ruta FLAC estéreo}
    sep.exportar(["instrumental"])   # batería + bajo + resto juntos
    buscar_en_cache(pista_o_archivo) # Separacion o None, sin calcular nada
    filtro_mezcla({"voz": 0.0})      # filtro lavfi para mpv que mezcla las partes del FLAC de 8 canales
"""

import hashlib
import json
import os
import shutil
import subprocess
import threading
import time
from pathlib import Path

import numpy as np

PARTES = ("voz", "bateria", "bajo", "resto")
NOMBRES = {"voz": "Voz", "bateria": "Batería", "bajo": "Bajo", "resto": "Resto"}
TASA = 44100
VERSION = 1                       # súbela si cambia el algoritmo: lo guardado antes se vuelve a calcular
CALIDADES = ("normal",)          # «alta» (modelo ONNX) queda fuera por ahora: ver el informe del Modo ensayo
BLOQUE_S = 60.0
BORDE_S = 2.0
MAX_CACHE_BYTES = 1_500_000_000   # ~50 canciones de 4 minutos
EPS = 1e-10

# pasada del bajo: ventanas de 4096 con saltos cortos (el bombo, aunque se repita, deja huecos; el bajo no)
N0, SALTO0, KT0, KF0, Q0 = 4096, 512, 87, 9, 0.3
# primera pasada: ventanas largas (lo sostenido)
N1, SALTO1, KT1, KF1, Q1 = 8192, 2048, 31, 31, 0.3
# segunda pasada: ventanas cortas (voz frente a golpes)
N2, SALTO2, KT2, KF2 = 1024, 256, 17, 17
CORTE_BAJO = 160.0                # Hz
VOZ_DESDE, VOZ_HASTA = 120.0, 12000.0
CENTRO_A_VOZ = 0.75               # cuánto de lo sostenido y centrado (en la banda de la voz) se ofrece a la voz


class Cancelado(Exception):
    """Se pidió parar la separación."""


class ErrorSeparacion(Exception):
    """No se pudo separar (texto para la persona)."""


# ================================================================ DSP (solo numpy)

def _ventana(n):
    return (0.5 - 0.5 * np.cos(2.0 * np.pi * np.arange(n) / n)).astype(np.float32)


def stft(x, n, salto):
    """x: (canales, muestras) -> (canales, cuadros, n//2+1) complejo. Relleno de n//2 a cada lado."""
    x = np.asarray(x, np.float32)
    if x.ndim == 1:
        x = x[None, :]
    largo = x.shape[1]
    cuadros = int(np.ceil((largo + n) / salto))
    total = (cuadros - 1) * salto + n
    xp = np.zeros((x.shape[0], total), np.float32)
    xp[:, n // 2:n // 2 + largo] = x
    vistas = np.lib.stride_tricks.sliding_window_view(xp, n, axis=1)[:, ::salto][:, :cuadros]
    return np.fft.rfft(vistas * _ventana(n), axis=-1).astype(np.complex64)


def istft(X, n, salto, largo):
    """Inversa de `stft` (suma solapada con normalización por la ventana): reconstrucción exacta."""
    canales, cuadros, _ = X.shape
    w = _ventana(n)
    y = np.fft.irfft(X, n=n, axis=-1).astype(np.float32) * w
    r = n // salto
    total = (cuadros - 1 + r) * salto
    salida = np.zeros((canales, cuadros - 1 + r, salto), np.float32)
    pesos = np.zeros((cuadros - 1 + r, salto), np.float32)
    trozos = y.reshape(canales, cuadros, r, salto)
    w2 = (w * w).reshape(r, salto)
    for s in range(r):
        salida[:, s:s + cuadros] += trozos[:, :, s]
        pesos[s:s + cuadros] += w2[s]
    salida = salida.reshape(canales, total)
    pesos = pesos.reshape(total)
    salida /= np.maximum(pesos, 1e-6)
    return salida[:, n // 2:n // 2 + largo]


def mediana(M, k, eje, cancelar=None, cuantil=0.5):
    """Filtro de mediana de largo `k` (impar) a lo largo de `eje` (0 = tiempo, 1 = frecuencia) de una matriz
    (cuadros, frecuencias). Con `cuantil` < 0,5 es un percentil bajo: solo queda lo que está en casi toda la
    ventana. Por trozos para no gastar memoria."""
    k = int(k) | 1
    m = k // 2
    q = max(0, min(k - 1, int(round(cuantil * (k - 1)))))
    if eje == 0:
        M = M.T
    filas, cols = M.shape
    relleno = np.pad(M, ((0, 0), (m, m)), mode="reflect" if cols > m else "edge")
    salida = np.empty_like(M)
    paso = max(1, 4_000_000 // max(1, cols * k))
    for i in range(0, filas, paso):
        if cancelar is not None and cancelar.is_set():
            raise Cancelado()
        v = np.lib.stride_tricks.sliding_window_view(relleno[i:i + paso], k, axis=1)
        salida[i:i + paso] = np.partition(v, q, axis=-1)[..., q]
    return salida.T if eje == 0 else salida


def mascaras_hpss(mag, kt, kf, potencia=2.0, cancelar=None, cuantil=0.5):
    """Máscaras suaves (sostenido, golpe) de un espectrograma de magnitud (cuadros, frecuencias)."""
    h = mediana(mag, kt, 0, cancelar, cuantil)
    p = mediana(mag, kf, 1, cancelar)
    hp = h ** potencia
    pp = p ** potencia
    total = hp + pp + EPS
    return hp / total, pp / total


def _frecuencias(n):
    return np.fft.rfftfreq(n, 1.0 / TASA).astype(np.float32)


def paso_bajo(f, corte, orden=8):
    return (1.0 / (1.0 + (np.maximum(f, 0.0) / corte) ** orden)).astype(np.float32)


def banda(f, desde, hasta, orden=6):
    return ((1.0 - paso_bajo(f, desde, orden)) * paso_bajo(f, hasta, orden)).astype(np.float32)


def centro(XL, XR):
    """0..1 por punto: 1 = suena igual en los dos canales (centro), 0 = solo en uno o en contrafase."""
    a = np.abs(XL)
    b = np.abs(XR)
    return np.clip(1.0 - np.abs(XL - XR) / (a + b + EPS), 0.0, 1.0)


def separar_muestras(x, cancelar=None, progreso=None):
    """Separa audio estéreo (2, muestras) a 44,1 kHz en {parte: (2, muestras)}. Las cuatro suman `x`."""
    x = np.asarray(x, np.float32)
    if x.ndim == 1:
        x = np.stack([x, x])
    if x.shape[0] == 1:
        x = np.concatenate([x, x])
    largo = x.shape[1]

    def aviso(f):
        if progreso is not None:
            progreso(f)
        if cancelar is not None and cancelar.is_set():
            raise Cancelado()

    # ---- pasada 0: el bajo es lo grave que se sostiene casi todo el tiempo (el bombo deja huecos entre golpe y
    # golpe). Solo se miran las frecuencias graves: es barata.
    X = stft(x, N0, SALTO0)
    f0 = _frecuencias(N0)
    nb = int(np.searchsorted(f0, CORTE_BAJO * 3.0))
    graves0 = paso_bajo(f0[:nb], CORTE_BAJO)
    mag = np.abs(X[0, :, :nb]) + np.abs(X[1, :, :nb])
    mh0, _mp0 = mascaras_hpss(mag, KT0, KF0, cancelar=cancelar, cuantil=Q0)
    # el bajo se queda como mucho con su nivel de fondo: si un golpe de bombo cae encima, lo que sobra es golpe
    piso = mediana(mag, KT0, 0, cancelar, Q0)
    mh0 = np.minimum(mh0, np.clip(1.25 * piso / (mag + EPS), 0.0, 1.0))
    m0 = np.zeros(X.shape[1:], np.float32)
    m0[:, :nb] = mh0 * graves0
    bajo = istft(X * m0[None], N0, SALTO0, largo)
    del X, mag, mh0, m0
    x1 = x - bajo
    aviso(0.12)

    # ---- pasada 1: lo sostenido (acordes, colchones) frente a lo que cambia (voz, golpes)
    X = stft(x1, N1, SALTO1)
    mag = np.abs(X[0]) + np.abs(X[1])
    aviso(0.15)
    mh, _mp = mascaras_hpss(mag, KT1, KF1, cancelar=cancelar, cuantil=Q1)
    aviso(0.4)
    f1 = _frecuencias(N1)
    graves = paso_bajo(f1, CORTE_BAJO)
    # lo sostenido y centrado en la banda de la voz puede ser voz sin vibrato: se le ofrece a la segunda pasada;
    # lo grave que no se quedó el bajo (golpes de bombo largos) también pasa: allí va a la batería
    ofrecer = CENTRO_A_VOZ * centro(X[0], X[1]) * banda(f1, VOZ_DESDE * 1.5, VOZ_HASTA) * (1.0 - graves)
    mh = mh * (1.0 - ofrecer) * (1.0 - graves)
    resto = istft(X * mh[None], N1, SALTO1, largo)
    del X, mag, mh, ofrecer
    r1 = x1 - resto
    aviso(0.5)

    # ---- pasada 2: en lo que cambia, la voz (tono que dura) frente a la batería (golpes anchos)
    R = stft(r1, N2, SALTO2)
    mag = np.abs(R[0]) + np.abs(R[1])
    mh2, _mp2 = mascaras_hpss(mag, KT2, KF2, cancelar=cancelar)
    aviso(0.85)
    f2 = _frecuencias(N2)
    c = centro(R[0], R[1])
    voz_m = mh2 * banda(f2, VOZ_DESDE, VOZ_HASTA) * (c * c)
    # lo sostenido por debajo de la voz que no aguantó la primera pasada es casi siempre el bombo
    bat_m = (1.0 - mh2) + mh2 * paso_bajo(f2, VOZ_DESDE)
    voz = istft(R * voz_m[None], N2, SALTO2, largo)
    bateria = istft(R * np.clip(bat_m, 0.0, 1.0)[None], N2, SALTO2, largo)
    del R, mag, mh2, c, voz_m, bat_m
    resto = resto + (r1 - voz - bateria)
    aviso(1.0)
    return {"voz": voz, "bateria": bateria, "bajo": bajo, "resto": resto}


# ================================================================ por bloques

class _PorBloques:
    """Recibe audio a trozos, separa por bloques de BLOQUE_S con BORDE_S de margen y entrega las partes ya
    fundidas en orden (cada muestra sale una sola vez). Los fundidos suman 1: las partes siguen sumando la
    canción."""

    def __init__(self, separador, entregar, cancelar=None, progreso_bloque=None):
        self.separador = separador
        self.entregar = entregar
        self.cancelar = cancelar
        self.progreso_bloque = progreso_bloque
        self.bloque = int(BLOQUE_S * TASA)
        self.borde = int(BORDE_S * TASA)
        self.buf = np.zeros((2, 0), np.float32)
        self.inicio_buf = 0           # muestra absoluta donde empieza buf
        self.entregado = 0            # muestras absolutas ya entregadas
        self.cola = None              # (partes del bloque anterior en la zona de fundido)

    def meter(self, trozo):
        self.buf = np.concatenate([self.buf, trozo], axis=1)
        while self.buf.shape[1] >= self.bloque + 2 * self.borde:
            self._procesar(final=False)

    def terminar(self):
        while self.buf.shape[1] > 0:
            if self.buf.shape[1] >= self.bloque + 2 * self.borde:
                self._procesar(final=False)
            else:
                self._procesar(final=True)
                break

    def _procesar(self, final):
        n = self.buf.shape[1] if final else self.bloque + 2 * self.borde
        trozo = self.buf[:, :n]
        partes = self.separador(trozo, self.cancelar, self.progreso_bloque)
        # zona del bloque: [inicio_buf, inicio_buf+n). Lo que ya se entregó del anterior llega a self.entregado.
        desde = self.entregado - self.inicio_buf          # dentro del trozo: lo que solapa con la cola
        fundido = 0 if self.cola is None else self.cola[PARTES[0]].shape[1]
        if final:
            hasta = n
        else:
            hasta = n - 2 * self.borde                    # deja 2 bordes: fundido con el siguiente + margen
        salida = {}
        for p in PARTES:
            s = partes[p][:, desde:hasta].copy()
            if fundido:
                w = np.linspace(0.0, 1.0, fundido, dtype=np.float32)[None]
                s[:, :fundido] = self.cola[p] * (1.0 - w) + s[:, :fundido] * w
            salida[p] = s
        if not final:
            self.cola = {p: partes[p][:, hasta:hasta + self.borde].copy() for p in PARTES}
        else:
            self.cola = None
        self.entregar(salida)
        self.entregado += hasta - desde
        if final:
            self.buf = np.zeros((2, 0), np.float32)
            self.inicio_buf += n
            return
        # el siguiente bloque empieza un borde antes de la cola (margen) y la cola es su zona de fundido
        corte = hasta - self.borde
        self.buf = self.buf[:, corte:]
        self.inicio_buf += corte


def separar_todo(x, cancelar=None):
    """Toda una señal en memoria (para pruebas y señales cortas), por bloques como en la app."""
    salidas = {p: [] for p in PARTES}

    def entregar(d):
        for p in PARTES:
            salidas[p].append(d[p])
    pb = _PorBloques(separar_muestras, entregar, cancelar)
    pb.meter(np.asarray(x, np.float32))
    pb.terminar()
    return {p: np.concatenate(salidas[p], axis=1) for p in PARTES}


# ================================================================ mezcla para mpv

def filtro_mezcla(ganancias=None, etiqueta="ensayo", extra=()):
    """Filtro `af` de mpv que mezcla el FLAC de 8 canales con un volumen por parte (0..1+). Cada volumen lleva su
    nombre (`volume@voz`…): se cambia al momento con `af-command <etiqueta> volume <v> volume@<parte>`.
    `extra`: más filtros al final (p. ej. el tono)."""
    g = {p: 1.0 for p in PARTES}
    g.update({k: float(v) for k, v in (ganancias or {}).items() if k in g})
    ramas = "".join(f"[e{i}]pan=stereo|c0=c{2 * i}|c1=c{2 * i + 1},volume@{p}=volume={g[p]:.4f}[s{i}];"
                    for i, p in enumerate(PARTES))
    entradas = "".join(f"[e{i}]" for i in range(len(PARTES)))
    salidas = "".join(f"[s{i}]" for i in range(len(PARTES)))
    cola = "".join("," + e for e in extra)
    pre = f"@{etiqueta}:" if etiqueta else ""
    # aformat: si por un instante le llega audio estéreo (mientras se cambia de archivo) no falla la cadena
    return (f"{pre}lavfi=[aformat=channel_layouts=7.1,asplit={len(PARTES)}{entradas};{ramas}"
            f"{salidas}amix=inputs={len(PARTES)}:normalize=0{cola}]")


# ================================================================ caché y archivos

def _ffmpeg():
    from .config import ruta_ffmpeg
    carpeta = ruta_ffmpeg()
    for nombre in ("ffmpeg.exe", "ffmpeg"):
        r = os.path.join(carpeta, nombre) if carpeta else ""
        if r and os.path.exists(r):
            return r
    return ""


def carpeta_cache():
    from .config import carpeta_datos
    c = Path(carpeta_datos()) / "separacion"
    c.mkdir(parents=True, exist_ok=True)
    return c


def clave_de(pista_o_archivo):
    """Texto que identifica la canción: la clave o el video de la pista, o la ruta (con tamaño y fecha) de un
    archivo."""
    p = pista_o_archivo
    if isinstance(p, (str, os.PathLike)):
        ruta = os.path.abspath(str(p))
        try:
            st = os.stat(ruta)
            return f"archivo:{ruta.lower()}:{st.st_size}:{int(st.st_mtime)}"
        except OSError:
            return f"archivo:{ruta.lower()}"
    if isinstance(p, dict):
        for k in ("clave", "video_id"):
            if p.get(k):
                return f"{k}:{p[k]}"
        if p.get("archivo"):
            return clave_de(p["archivo"])
        if p.get("url"):
            return "url:" + str(p["url"]).split("?")[0]
    return ""


def _nombre_carpeta(clave, calidad):
    return hashlib.sha1(f"{clave}|{calidad}".encode("utf-8")).hexdigest()[:20]


class Separacion:
    """Lo que dejó una separación en la caché."""

    def __init__(self, carpeta, info):
        self.carpeta = Path(carpeta)
        self.info = dict(info)
        self.archivo = str(self.carpeta / "partes.flac")
        self.calidad = info.get("calidad", "normal")
        self.duracion = float(info.get("duracion") or 0.0)

    @property
    def rutas(self):
        """{parte: ruta} de las partes ya exportadas a su propio archivo (ver `exportar`)."""
        return {p: str(self.carpeta / f"{p}.flac") for p in PARTES + ("instrumental",)
                if (self.carpeta / f"{p}.flac").exists()}

    def exportar(self, partes=PARTES, carpeta=None):
        """Escribe cada parte pedida en un FLAC estéreo (o «instrumental» = batería + bajo + resto) y devuelve
        {parte: ruta}. Las ya escritas no se repiten."""
        exe = _ffmpeg()
        if not exe:
            raise ErrorSeparacion("Falta ffmpeg para guardar las partes.")
        destino = Path(carpeta) if carpeta else self.carpeta
        destino.mkdir(parents=True, exist_ok=True)
        hechas = {}
        for p in partes:
            ruta = destino / f"{p}.flac"
            if not ruta.exists():
                if p == "instrumental":
                    pan = "pan=stereo|c0=c2+c4+c6|c1=c3+c5+c7"
                elif p in PARTES:
                    i = PARTES.index(p)
                    pan = f"pan=stereo|c0=c{2 * i}|c1=c{2 * i + 1}"
                else:
                    raise ValueError(f"parte desconocida: {p}")
                tmp = ruta.with_suffix(".tmp.flac")
                r = subprocess.run([exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", self.archivo,
                                    "-af", pan, "-c:a", "flac", "-sample_fmt", "s16", str(tmp)],
                                   capture_output=True, creationflags=_sin_ventana(), timeout=300)
                if r.returncode != 0 or not tmp.exists():
                    raise ErrorSeparacion("No se pudo guardar la parte.")
                os.replace(tmp, ruta)
            hechas[p] = str(ruta)
        return hechas

    def tocar(self):
        """Marca la separación como usada ahora (la caché borra primero lo que lleva más tiempo sin usarse)."""
        try:
            os.utime(self.carpeta / "info.json", None)
        except OSError:
            pass


def buscar_en_cache(pista_o_archivo, calidad=None, base=None):
    """La separación guardada de esa canción (la de mejor calidad si no se pide una), o None."""
    return buscar_por_clave(clave_de(pista_o_archivo), calidad, base)


def buscar_por_clave(clave, calidad=None, base=None):
    if not clave:
        return None
    base = Path(base) if base else carpeta_cache()
    for cal in ((calidad,) if calidad else tuple(reversed(CALIDADES))):
        c = base / _nombre_carpeta(clave, cal)
        try:
            info = json.loads((c / "info.json").read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if info.get("version") != VERSION or not (c / "partes.flac").exists():
            continue
        s = Separacion(c, info)
        s.tocar()
        return s
    return None


def tamano_cache(base=None):
    base = Path(base) if base else carpeta_cache()
    return sum(f.stat().st_size for f in base.rglob("*") if f.is_file())


def limpiar_cache(max_bytes=MAX_CACHE_BYTES, base=None, conservar=()):
    """Borra las separaciones que llevan más tiempo sin usarse hasta quedar por debajo de `max_bytes`.
    Devuelve cuántas borró."""
    base = Path(base) if base else carpeta_cache()
    conservar = {Path(c).resolve() for c in conservar}
    carpetas = []
    for c in base.iterdir() if base.exists() else ():
        if not c.is_dir():
            continue
        tam = sum(f.stat().st_size for f in c.rglob("*") if f.is_file())
        try:
            uso = (c / "info.json").stat().st_mtime
        except OSError:
            uso = 0.0                     # a medias o rota: lo primero en irse
        carpetas.append((uso, tam, c))
    total = sum(t for _u, t, _c in carpetas)
    borradas = 0
    for _uso, tam, c in sorted(carpetas, key=lambda x: x[0]):
        if total <= max_bytes:
            break
        if c.resolve() in conservar:
            continue
        shutil.rmtree(c, ignore_errors=True)
        total -= tam
        borradas += 1
    return borradas


def borrar_cache(base=None):
    base = Path(base) if base else carpeta_cache()
    shutil.rmtree(base, ignore_errors=True)


# ================================================================ separar una canción

def _sin_ventana():
    import sys
    if sys.platform != "win32":
        return 0
    return getattr(subprocess, "CREATE_NO_WINDOW", 0) | getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)


def _origen_de(pista_o_archivo, coleccion=None, ajustes=None):
    """(origen para ffmpeg, cabeceras) de lo que se quiere separar."""
    p = pista_o_archivo
    if isinstance(p, (str, os.PathLike)):
        return str(p), {}
    if not isinstance(p, dict):
        raise ErrorSeparacion("No sé qué canción separar.")
    if p.get("archivo") and os.path.exists(p["archivo"]):
        return p["archivo"], {}
    if p.get("audio_url") or p.get("url"):
        return p.get("audio_url") or p.get("url"), dict(p.get("cabeceras") or {})
    if coleccion is not None and p.get("video_id"):
        copia = coleccion.copia_local(p["video_id"], False)
        if copia:
            return copia[0], {}
    if ajustes is not None and p.get("video_id"):
        from . import catalogo
        f = catalogo.resolver(p["video_id"], "audio", ajustes["calidad_audio"], ajustes["codec_video"], ajustes)
        return f.get("audio_url") or f.get("url"), dict(f.get("cabeceras") or {})
    raise ErrorSeparacion("Esta canción no tiene de dónde leerse.")


def _abrir_lectura(exe, origen, cabeceras):
    cmd = [exe, "-hide_banner", "-nostats", "-nostdin", "-loglevel", "error"]
    if not os.path.exists(origen):
        if cabeceras.get("User-Agent"):
            cmd += ["-user_agent", cabeceras["User-Agent"]]
        otras = "".join(f"{k}: {v}\r\n" for k, v in cabeceras.items()
                        if v and k.lower() not in ("user-agent", "accept-encoding"))
        if otras:
            cmd += ["-headers", otras]
        cmd += ["-rw_timeout", "20000000"]
    cmd += ["-i", origen, "-vn", "-sn", "-dn", "-ac", "2", "-ar", str(TASA), "-f", "f32le", "-"]
    return subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            creationflags=_sin_ventana())


def _abrir_escritura(exe, ruta):
    cmd = [exe, "-hide_banner", "-nostats", "-loglevel", "error", "-y", "-f", "f32le", "-ar", str(TASA),
           "-ch_layout", "7.1", "-i", "-", "-c:a", "flac", "-sample_fmt", "s16", "-compression_level", "5",
           str(ruta)]
    return subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                            creationflags=_sin_ventana())


def _leer_exacto(flujo, n):
    trozos = []
    falta = n
    while falta > 0:
        b = flujo.read(falta)
        if not b:
            break
        trozos.append(b)
        falta -= len(b)
    return b"".join(trozos)


def separador_de(calidad):
    """La función que separa un bloque según la calidad pedida (hoy solo «normal»)."""
    if calidad not in CALIDADES:
        raise ValueError(f"calidad desconocida: {calidad}")
    return separar_muestras


def separar(pista_o_archivo, calidad="normal", progreso=None, cancelar=None, duracion=None, coleccion=None,
            ajustes=None, base=None, por_separado=(), forzar=False, clave=None):
    """Separa la canción (o la toma de la caché) y devuelve su `Separacion`. Bloquea: llámala en un hilo.

    - `pista_o_archivo`: ruta de un archivo, una fuente de mpv ({"archivo"} o {"url"/"audio_url", "cabeceras"})
      o una pista de la colección ({"clave"/"video_id", "archivo"}; con `coleccion`/`ajustes` se busca su copia o
      su dirección).
    - `progreso(fraccion, texto)`: se llama desde este hilo.
    - `cancelar`: un `threading.Event`; si se activa, para entre trozos y lanza `Cancelado` (no queda nada a
      medias en la caché).
    - `duracion`: segundos (si se sabe) para el progreso.
    - `por_separado`: partes que además se exportan a su propio archivo (p. ej. ("voz", "instrumental")).
    - `clave`: con qué se guarda en la caché (p. ej. `clave_de(pista)` cuando se separa la fuente que suena, cuya
      dirección cambia cada vez).
    """
    if calidad not in CALIDADES:
        raise ValueError(f"calidad desconocida: {calidad}")
    clave = clave or clave_de(pista_o_archivo)
    if not clave:
        raise ErrorSeparacion("No sé qué canción separar.")
    cancelar = cancelar or threading.Event()
    if not forzar:
        hecha = buscar_por_clave(clave, calidad, base)
        if hecha is not None:
            if por_separado:
                hecha.exportar(por_separado)
            if progreso:
                progreso(1.0, "Listo")
            return hecha
    exe = _ffmpeg()
    if not exe:
        raise ErrorSeparacion("Falta ffmpeg para leer la canción.")
    separador = separador_de(calidad)
    origen, cabeceras = _origen_de(pista_o_archivo, coleccion, ajustes)
    if not duracion and isinstance(pista_o_archivo, dict):
        duracion = pista_o_archivo.get("duracion")
    duracion = float(duracion or 0.0)

    base = Path(base) if base else carpeta_cache()
    carpeta = base / _nombre_carpeta(clave, calidad)
    if carpeta.exists():
        shutil.rmtree(carpeta, ignore_errors=True)
    carpeta.mkdir(parents=True, exist_ok=True)
    tmp = carpeta / "partes.tmp.flac"
    t0 = time.monotonic()
    lector = _abrir_lectura(exe, origen, cabeceras)
    escritor = _abrir_escritura(exe, tmp)
    estado = {"hecho": 0, "bloque": 0.0}

    def avisar(extra=0.0):
        if not progreso:
            return
        if duracion > 1:
            f = (estado["hecho"] + extra * BLOQUE_S * TASA) / (duracion * TASA)
        else:
            f = 0.0
        progreso(max(0.0, min(0.99, f)), "Separando las partes…")

    def entregar(d):
        intercalado = np.empty((d["voz"].shape[1], 8), np.float32)
        for i, p in enumerate(PARTES):
            intercalado[:, 2 * i] = d[p][0]
            intercalado[:, 2 * i + 1] = d[p][1]
        np.clip(intercalado, -1.0, 1.0, out=intercalado)
        escritor.stdin.write(intercalado.tobytes())
        estado["hecho"] += intercalado.shape[0]
        avisar()

    pb = _PorBloques(separador, entregar, cancelar, progreso_bloque=lambda f: avisar(f))
    leidas = 0
    try:
        if progreso:
            progreso(0.0, "Leyendo la canción…")
        trozo = int(10 * TASA) * 2 * 4
        while True:
            if cancelar.is_set():
                raise Cancelado()
            datos = _leer_exacto(lector.stdout, trozo)
            if not datos:
                break
            n = len(datos) // 8
            leidas += n
            pb.meter(np.frombuffer(datos[:n * 8], np.float32).reshape(-1, 2).T.copy())
        lector.wait(timeout=30)
        if leidas < TASA:
            error = (lector.stderr.read() or b"").decode("utf-8", "replace").strip()
            raise ErrorSeparacion("No se pudo leer la canción." + (f" ({error[-160:]})" if error else ""))
        pb.terminar()
        escritor.stdin.close()
        if escritor.wait(timeout=120) != 0 or not tmp.exists():
            raise ErrorSeparacion("No se pudo guardar el resultado.")
    except BaseException:
        for proc in (lector, escritor):
            try:
                proc.kill()
            except OSError:
                pass
        for proc in (lector, escritor):
            try:
                proc.wait(timeout=5)
            except Exception:  # noqa: BLE001
                pass
        shutil.rmtree(carpeta, ignore_errors=True)
        raise
    os.replace(tmp, carpeta / "partes.flac")
    info = {"version": VERSION, "clave": clave, "calidad": calidad, "duracion": round(leidas / TASA, 3),
            "segundos_calculo": round(time.monotonic() - t0, 1), "creado": time.time(),
            "partes": list(PARTES), "canales": {p: [2 * i, 2 * i + 1] for i, p in enumerate(PARTES)}}
    (carpeta / "info.json").write_text(json.dumps(info, ensure_ascii=False), encoding="utf-8")
    sep = Separacion(carpeta, info)
    if por_separado:
        sep.exportar(por_separado)
    try:
        limpiar_cache(base=base, conservar=(carpeta,))
    except OSError:
        pass
    if progreso:
        progreso(1.0, "Listo")
    return sep


class Tarea:
    """Una separación en un hilo propio, con progreso y cancelación (para la interfaz).

        t = Tarea(pista_o_archivo, al_progreso=fn(f, texto), al_terminar=fn(sep|None, error|None))
        t.empezar(); ... t.cancelar()

    Los avisos llegan desde el hilo de la tarea: la interfaz los pasa a su hilo (p. ej. con una señal)."""

    def __init__(self, pista_o_archivo, al_progreso=None, al_terminar=None, **opciones):
        self.objetivo = pista_o_archivo
        self.al_progreso = al_progreso
        self.al_terminar = al_terminar
        self.opciones = opciones
        self.parar = threading.Event()
        self.hilo = None
        self.resultado = None
        self.error = None

    def empezar(self):
        self.hilo = threading.Thread(target=self._correr, name="separacion", daemon=True)
        self.hilo.start()
        return self

    def cancelar(self):
        self.parar.set()

    @property
    def activa(self):
        return self.hilo is not None and self.hilo.is_alive()

    def _correr(self):
        try:
            self.resultado = separar(self.objetivo, progreso=self.al_progreso, cancelar=self.parar, **self.opciones)
        except Cancelado:
            self.error = Cancelado()
        except ErrorSeparacion as e:
            self.error = e
        except Exception as e:  # noqa: BLE001
            self.error = ErrorSeparacion(f"No se pudo separar: {e}")
        if self.al_terminar is not None:
            try:
                self.al_terminar(self.resultado, self.error)
            except Exception:  # noqa: BLE001
                pass
