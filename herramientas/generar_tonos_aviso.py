# -*- coding: utf-8 -*-
"""Fabrica los tonos de notificación de los donadores («Tono de notificación propio»).

Todos salen de cero por síntesis (sin muestras ni melodías de nadie): ondas, envolventes y un poco de
eco. Cada uno dura como mucho 1,5 s. Se guardan en dos sitios con el mismo sonido:

  - app/android/app/src/main/res/raw/tono_<clave>.ogg  -> el canal de Android de ese tono (suena con la
    app cerrada),
  - app/assets/tonos/<clave>.ogg                       -> la escucha previa en Beneficios de donador.

Las claves son las mismas que supabase/tono_donador.sql, app/lib/nucleo/tonos_aviso.dart y
NotificacionesCaudal.kt. Si cambias un sonido, sube la versión del canal en NotificacionesCaudal.kt
(Android no deja cambiar el sonido de un canal que ya existe).

    python herramientas/generar_tonos_aviso.py

Necesita numpy y ffmpeg (en el PATH o en C:/Users/USER/DescargadorVideos/bin).
"""

import shutil
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

RAIZ = Path(__file__).resolve().parent.parent
RAW = RAIZ / "app" / "android" / "app" / "src" / "main" / "res" / "raw"
ASSETS = RAIZ / "app" / "assets" / "tonos"
SR = 44100
MAX_S = 1.5


def nota(n):
    """Frecuencia de una nota MIDI (69 = La 440)."""
    return 440.0 * 2 ** ((n - 69) / 12)


def t_de(dur):
    return np.arange(int(SR * dur)) / SR


def env(dur, ataque=0.004, caida=6.0):
    t = t_de(dur)
    e = np.exp(-caida * t)
    a = int(SR * ataque)
    if a > 0:
        e[:a] *= np.linspace(0, 1, a)
    return e


def mezclar(total, piezas):
    """piezas: [(inicio_s, señal)]"""
    out = np.zeros(int(SR * total))
    for ini, s in piezas:
        i = int(SR * ini)
        f = min(len(out), i + len(s))
        out[i:f] += s[: f - i]
    return out


def eco(x, retardo=0.11, ganancia=0.28, veces=3):
    out = x.copy()
    d = int(SR * retardo)
    for k in range(1, veces + 1):
        if d * k >= len(x):
            break
        out[d * k:] += x[: len(x) - d * k] * (ganancia ** k)
    return out


# ---------------------------------------------------------------- instrumentos

def campana(f, dur=1.0, caida=4.0):
    t = t_de(dur)
    parciales = [(1.0, 1.0), (2.756, 0.45), (5.404, 0.22), (8.933, 0.08)]
    s = sum(a * np.sin(2 * np.pi * f * r * t) * np.exp(-caida * r ** 0.6 * t) for r, a in parciales)
    return s * env(dur, 0.002, 0.0)


def marimba(f, dur=0.6):
    t = t_de(dur)
    s = np.sin(2 * np.pi * f * t) * np.exp(-7 * t) + 0.35 * np.sin(2 * np.pi * f * 4 * t) * np.exp(-22 * t)
    return s * env(dur, 0.002, 0.0)


def kalimba(f, dur=0.8):
    t = t_de(dur)
    s = (np.sin(2 * np.pi * f * t) * np.exp(-5 * t)
         + 0.25 * np.sin(2 * np.pi * f * 5.95 * t) * np.exp(-30 * t)
         + 0.1 * np.sin(2 * np.pi * f * 2 * t) * np.exp(-9 * t))
    return s * env(dur, 0.0015, 0.0)


def pulso(f, dur, ciclo=0.5):
    """Onda cuadrada suave (8 bits) con un poco de redondeo para que no raspe."""
    t = t_de(dur)
    fase = (f * t) % 1.0
    s = np.where(fase < ciclo, 1.0, -1.0)
    k = 12
    s = np.convolve(s, np.ones(k) / k, mode="same")
    return s * 0.5


def cuerda(f, dur=1.0, brillo=0.996):
    """Cuerda pulsada (Karplus-Strong): un arpa pequeña."""
    n = int(SR * dur)
    p = max(2, int(SR / f))
    rng = np.random.default_rng(int(f))
    buf = rng.uniform(-1, 1, p)
    out = np.zeros(n)
    for i in range(n):
        out[i] = buf[i % p]
        buf[i % p] = brillo * 0.5 * (buf[i % p] + buf[(i + 1) % p])
    return out * env(dur, 0.001, 1.5)


def triangulo(f, dur):
    t = t_de(dur)
    return 2 * np.abs(2 * ((f * t) % 1.0) - 1) - 1


# ---------------------------------------------------------------- los tonos

def tono_gota():
    def gota(f0, f1, dur, vol):
        t = t_de(dur)
        f = f0 + (f1 - f0) * (1 - np.exp(-t * 40))
        fase = 2 * np.pi * np.cumsum(f) / SR
        return vol * np.sin(fase) * env(dur, 0.002, 22)
    return eco(mezclar(0.9, [(0.0, gota(500, 1500, 0.22, 1.0)), (0.2, gota(700, 1900, 0.18, 0.55))]), 0.09, 0.25)


def tono_campanita():
    return mezclar(1.4, [(0.0, campana(nota(88), 1.1, 3.5)), (0.16, campana(nota(93), 1.2, 3.0) * 0.8)])


def tono_burbujas():
    def blip(f, dur=0.09):
        t = t_de(dur)
        fr = f * (1 + 1.2 * t / dur)
        fase = 2 * np.pi * np.cumsum(fr) / SR
        return np.sin(fase) * np.sin(np.pi * t / dur) ** 2
    piezas = [(i * 0.085, blip(f) * (0.9 - i * 0.1)) for i, f in enumerate([520, 660, 600, 820, 980])]
    return eco(mezclar(0.8, piezas), 0.07, 0.2, 2)


def tono_arpa():
    notas = [60, 64, 67, 72, 76]  # Do mayor subiendo
    return mezclar(1.45, [(i * 0.08, cuerda(nota(n + 12), 1.0) * 0.8) for i, n in enumerate(notas)])


def tono_marimba():
    return mezclar(1.0, [(0.0, marimba(nota(79))), (0.13, marimba(nota(84))), (0.26, marimba(nota(88)) * 0.9)])


def tono_estrella():
    piezas = []
    for i, n in enumerate([84, 88, 91, 96, 100, 103]):
        piezas.append((i * 0.055, campana(nota(n), 0.7, 6.0) * (0.55 + 0.07 * i)))
    return eco(mezclar(1.3, piezas), 0.12, 0.3, 3)


def tono_pixel():
    d = 0.075
    notas = [76, 83, 88, 91]
    piezas = [(i * d, pulso(nota(n), d * (2.6 if i == len(notas) - 1 else 1.0), 0.25) * env(d * (2.6 if i == len(notas) - 1 else 1.0), 0.002, 4))
              for i, n in enumerate(notas)]
    return mezclar(0.7, piezas)


def tono_cristal():
    t = t_de(1.4)
    f = nota(91)
    s = (np.sin(2 * np.pi * f * t) + np.sin(2 * np.pi * f * 1.003 * t)) * 0.5 * np.exp(-3.2 * t)
    s += 0.3 * np.sin(2 * np.pi * f * 2.52 * t) * np.exp(-6 * t)
    s += 0.15 * np.sin(2 * np.pi * f * 4.1 * t) * np.exp(-11 * t)
    s2 = campana(nota(96), 1.0, 4.5) * 0.4
    return mezclar(1.4, [(0.0, s * env(1.4, 0.001, 0.0)), (0.12, s2)])


def tono_silbido():
    dur = 0.95
    t = t_de(dur)
    # sube, baja un poco y vuelve a subir (un «¡fiu-fiuu!» amable)
    base = np.interp(t, [0, 0.18, 0.3, 0.42, 0.75, dur], [nota(79), nota(86), nota(86), nota(81), nota(91), nota(91)])
    f = base * (1 + 0.012 * np.sin(2 * np.pi * 6 * t))
    fase = 2 * np.pi * np.cumsum(f) / SR
    vol = np.interp(t, [0, 0.03, 0.3, 0.36, 0.44, 0.8, dur], [0, 1, 0.9, 0.15, 0.9, 0.8, 0])
    return np.sin(fase) * vol * 0.8


def tono_acorde():
    notas = [60, 64, 67, 72]  # Do mayor rasgueado
    piezas = []
    for i, n in enumerate(notas):
        d = 1.25 - i * 0.04
        s = (triangulo(nota(n + 12), d) * 0.6 + np.sin(2 * np.pi * nota(n + 24) * t_de(d)) * 0.2) * env(d, 0.01, 2.6)
        piezas.append((i * 0.035, s * 0.55))
    return mezclar(1.4, piezas)


def tono_kalimba():
    return eco(mezclar(1.2, [(0.0, kalimba(nota(84))), (0.12, kalimba(nota(88))), (0.24, kalimba(nota(91))),
                             (0.42, kalimba(nota(96)) * 0.8)]), 0.13, 0.22, 2)


TONOS = {
    "gota": tono_gota,
    "campanita": tono_campanita,
    "burbujas": tono_burbujas,
    "arpa": tono_arpa,
    "marimba": tono_marimba,
    "estrella": tono_estrella,
    "pixel": tono_pixel,
    "cristal": tono_cristal,
    "silbido": tono_silbido,
    "acorde": tono_acorde,
    "kalimba": tono_kalimba,
}


def terminar(x):
    x = x[: int(SR * MAX_S)]
    # sin clic al final y a -2 dBFS de pico
    f = min(len(x), int(SR * 0.04))
    x[-f:] *= np.linspace(1, 0, f)
    x = x / (np.max(np.abs(x)) or 1.0) * 0.79
    return x


def buscar_ffmpeg():
    f = shutil.which("ffmpeg")
    if f:
        return f
    alt = Path("C:/Users/USER/DescargadorVideos/bin/ffmpeg.exe")
    if alt.exists():
        return str(alt)
    sys.exit("No encuentro ffmpeg: instálalo o ponlo en el PATH.")


def main():
    ffmpeg = buscar_ffmpeg()
    RAW.mkdir(parents=True, exist_ok=True)
    ASSETS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for clave, fn in TONOS.items():
            x = terminar(fn())
            wav = Path(tmp) / f"{clave}.wav"
            with wave.open(str(wav), "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(SR)
                w.writeframes((x * 32767).astype("<i2").tobytes())
            destino = RAW / f"tono_{clave}.ogg"
            subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-i", str(wav), "-c:a", "libvorbis", "-q:a", "4",
                            "-map_metadata", "-1", str(destino)], check=True)
            shutil.copyfile(destino, ASSETS / f"{clave}.ogg")
            print(f"{clave:10s} {len(x) / SR:.2f} s  {destino.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
