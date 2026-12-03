# -*- coding: utf-8 -*-
"""Preparar una canción para los Platos: el audio en un WAV local (saltos instantáneos y exactos, nada de red a
mitad del set) y la forma de onda por bandas para dibujarla (graves, medios y agudos, como en los programas de DJ).

Todo esto es trabajo de fondo (no toca la interfaz ni la colección):

    ruta = preparar_wav(fuente, clave, exe, progreso=None, cancelar=None)
    onda = forma_de_onda(ruta)       # {"bajo", "medio", "agudo", "pico"}: arrays float32 a COLUMNAS_SEG por segundo
"""

import hashlib
import os
import subprocess
import time
import wave

import numpy as np

SR = 44100
COLUMNAS_SEG = 100            # columnas de la onda por segundo (10 ms cada una)
MAX_SEGUNDOS = 20 * 60
GUARDADAS = 14                # canciones preparadas que se guardan en el disco
HZ_GRAVES, HZ_AGUDOS = 200.0, 2000.0


def carpeta_cache():
    from .config import carpeta_datos
    c = os.path.join(str(carpeta_datos()), "platos")
    os.makedirs(c, exist_ok=True)
    return c


def nombre_de(clave):
    return hashlib.sha1(str(clave).encode("utf-8")).hexdigest()[:20]


def en_cache(clave):
    ruta = os.path.join(carpeta_cache(), nombre_de(clave) + ".wav")
    return ruta if os.path.exists(ruta) and os.path.getsize(ruta) > 44 + SR else None


def _limpiar(carpeta, quedan=GUARDADAS):
    archivos = sorted((os.path.join(carpeta, f) for f in os.listdir(carpeta) if f.endswith(".wav")),
                      key=os.path.getmtime, reverse=True)
    for viejo in archivos[quedan:]:
        for ext in (".wav", ".npz"):
            try:
                os.remove(viejo[:-4] + ext)
            except OSError:
                pass


def preparar_wav(fuente, clave, exe, progreso=None, cancelar=None, carpeta=None):
    """WAV 44,1 kHz estéreo de 16 bits de la canción. Devuelve su ruta o lanza RuntimeError con la explicación."""
    carpeta = carpeta or carpeta_cache()
    destino = os.path.join(carpeta, nombre_de(clave) + ".wav")
    if os.path.exists(destino) and os.path.getsize(destino) > 44 + SR:
        os.utime(destino, None)
        return destino
    origen = (fuente or {}).get("archivo") or (fuente or {}).get("audio_url") or (fuente or {}).get("url")
    if not exe:
        raise RuntimeError("Falta ffmpeg para preparar la canción. Reinstala Caudal.")
    if not origen:
        raise RuntimeError("No se encontró el audio de esta canción. Descárgala o vuelve a buscarla.")
    cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-y"]
    if not fuente.get("archivo"):
        cab = fuente.get("cabeceras") or {}
        if cab.get("User-Agent"):
            cmd += ["-user_agent", cab["User-Agent"]]
        otras = "".join(f"{k}: {v}\r\n" for k, v in cab.items()
                        if v and k.lower() not in ("user-agent", "accept-encoding"))
        if otras:
            cmd += ["-headers", otras]
        cmd += ["-rw_timeout", "15000000"]
    temporal = destino + ".parte.wav"
    cmd += ["-t", str(MAX_SEGUNDOS), "-i", origen, "-vn", "-sn", "-dn", "-ac", "2", "-ar", str(SR),
            "-c:a", "pcm_s16le", "-map_metadata", "-1", "-fflags", "+bitexact", "-progress", "pipe:1", temporal]
    banderas = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=banderas, text=True,
                            errors="replace")
    dur = float((fuente or {}).get("duracion") or 0.0)
    try:
        for linea in proc.stdout:
            if cancelar is not None and cancelar():
                proc.kill()
                raise InterruptedError("Cancelado")
            if linea.startswith("out_time_ms=") and progreso and dur > 0:
                try:
                    progreso(min(0.99, int(linea.split("=")[1]) / 1e6 / dur))
                except ValueError:
                    pass
        proc.wait(timeout=600)
    finally:
        if proc.poll() is None:
            proc.kill()
    if proc.returncode != 0 or not os.path.exists(temporal) or os.path.getsize(temporal) < 44 + SR:
        error = (proc.stderr.read() or "")[-300:] if proc.stderr else ""
        try:
            os.remove(temporal)
        except OSError:
            pass
        if "403" in error or "HTTP" in error or "timed out" in error.lower():
            raise RuntimeError("No se pudo bajar el audio de esta canción (la conexión falló). Revisa internet "
                               "y vuelve a intentarlo, o descárgala antes.")
        raise RuntimeError("No se pudo leer el audio de esta canción. Prueba con otra o descárgala de nuevo.")
    os.replace(temporal, destino)
    _limpiar(carpeta)
    return destino


def leer_mono(ruta):
    with wave.open(ruta, "rb") as w:
        n = w.getnframes()
        datos = np.frombuffer(w.readframes(n), "<i2")
        canales = w.getnchannels()
    x = datos.reshape(-1, canales).astype(np.float32).mean(axis=1) / 32768.0
    return x


def forma_de_onda(ruta, guardar=True):
    """Energía por banda en columnas de 10 ms (graves < 200 Hz, medios, agudos > 2 kHz) y el pico de cada
    columna, todo de 0 a 1. Se guarda junto al WAV para la próxima vez."""
    npz = ruta[:-4] + ".npz"
    if os.path.exists(npz) and os.path.getmtime(npz) >= os.path.getmtime(ruta):
        try:
            d = np.load(npz)
            return {k: d[k] for k in ("bajo", "medio", "agudo", "pico")}
        except Exception:  # noqa: BLE001 - archivo a medias: se recalcula
            pass
    x = leer_mono(ruta)
    salto = SR // COLUMNAS_SEG
    n = len(x) // salto
    ventana = 1024
    hann = np.hanning(ventana).astype(np.float32)
    fr = np.fft.rfftfreq(ventana, 1 / SR)
    b_g = fr < HZ_GRAVES
    b_a = fr >= HZ_AGUDOS
    b_m = ~(b_g | b_a)
    rell = np.concatenate([np.zeros(ventana // 2, np.float32), x, np.zeros(ventana, np.float32)])
    bajo = np.empty(n, np.float32)
    medio = np.empty(n, np.float32)
    agudo = np.empty(n, np.float32)
    pico = np.abs(x[:n * salto]).reshape(n, salto).max(axis=1).astype(np.float32)
    trozo = 2048
    for i0 in range(0, n, trozo):
        i1 = min(n, i0 + trozo)
        idx = (np.arange(i0, i1) * salto)[:, None] + np.arange(ventana)[None, :]
        marcos = rell[idx] * hann
        pot = np.abs(np.fft.rfft(marcos, axis=1)) ** 2
        bajo[i0:i1] = np.sqrt(pot[:, b_g].sum(axis=1))
        medio[i0:i1] = np.sqrt(pot[:, b_m].sum(axis=1))
        agudo[i0:i1] = np.sqrt(pot[:, b_a].sum(axis=1))
    # cada banda a 0..1 con su propio techo (percentil alto: un golpe suelto no aplasta el resto), y los agudos
    # algo realzados (tienen mucha menos energía y si no, ni se verían)
    salida = {}
    for nombre, v, realce in (("bajo", bajo, 1.0), ("medio", medio, 1.0), ("agudo", agudo, 1.4)):
        techo = float(np.percentile(v, 99.5)) if len(v) else 1.0
        salida[nombre] = np.clip(v / max(techo, 1e-9) * realce, 0, 1).astype(np.float32) ** 0.8
    salida["pico"] = np.clip(pico / max(float(np.percentile(pico, 99.8)) if len(pico) else 1.0, 1e-9), 0, 1)
    if guardar:
        try:
            np.savez(npz[:-4], **salida)
        except OSError:
            pass
    return salida


def duracion_wav(ruta):
    with wave.open(ruta, "rb") as w:
        return w.getnframes() / float(w.getframerate())


def esperar_archivo(ruta, segundos=5.0):
    fin = time.monotonic() + segundos
    while time.monotonic() < fin and not os.path.exists(ruta):
        time.sleep(0.05)
    return os.path.exists(ruta)
