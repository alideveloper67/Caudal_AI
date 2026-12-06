# -*- coding: utf-8 -*-
"""El sampler de los Platos: 8 sonidos cortos para disparar encima de la mezcla.

Todos los de fábrica se generan aquí por síntesis (osciladores, ruido y envolventes): no hay ninguna grabación ni
nada con derechos de autor. Cada hueco se puede cambiar por otro sonido de fábrica o por un archivo tuyo (se pasa a
WAV con ffmpeg y se guarda en la carpeta de datos, recortado a 12 s).

    audio = sintetizar("bocina")          # [n, 2] float32 a 44,1 kHz
    huecos = Huecos(coleccion)            # los 8 huecos (se guardan en la colección: «platos_sampler»)
    huecos.audio(3)                       # el sonido del hueco 4
"""

import os
import subprocess

import numpy as np

SR = 44100
HUECOS = 8
MAX_SEGUNDOS = 12.0
CLAVE = "platos_sampler"

# nombre interno -> nombre en pantalla (el orden es el de fábrica)
SONIDOS = {
    "bocina": "Bocina",
    "sirena": "Sirena",
    "laser": "Láser",
    "bombo": "Bombo 808",
    "platillo": "Platillo",
    "aplausos": "Aplausos",
    "subida": "Subida",
    "caida": "Caída",
    "campana": "Campana",
    "zap": "Zap",
}
DE_FABRICA = ("bocina", "sirena", "laser", "bombo", "platillo", "aplausos", "subida", "caida")


def _t(seg):
    return np.arange(int(seg * SR)) / SR


def _env(n, ataque=0.005, caida=None, sostenido=1.0):
    """Envolvente: ataque lineal y caída exponencial (o recta al final)."""
    e = np.ones(n)
    a = max(1, int(ataque * SR))
    e[:a] = np.linspace(0, 1, a)
    if caida:
        e *= np.exp(-np.arange(n) / (caida * SR)) * sostenido + (1 - sostenido)
    f = min(n, int(0.01 * SR))
    e[-f:] *= np.linspace(1, 0, f)
    return e


def _ruido(n, semilla):
    return np.random.default_rng(semilla).standard_normal(n)


def _paso_bajo_rapido(x, hz):
    """Paso bajo por FFT (fase cero, pendiente de 2.º orden): sin scipy y rápido en Python."""
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    X *= 1.0 / np.sqrt(1.0 + (f / hz) ** 4)
    return np.fft.irfft(X, len(x))


def _sierra(fase):
    return 2.0 * (fase % 1.0) - 1.0


def _estereo(x, ancho=0.0, semilla=0):
    """Mono → estéreo, con un poco de diferencia entre canales si `ancho`."""
    if ancho <= 0:
        return np.stack([x, x], 1)
    r = np.roll(x, int(0.0007 * SR * ancho))
    return np.stack([x, r], 1)


def _normalizar(x, pico=0.85):
    m = float(np.max(np.abs(x))) if x.size else 0.0
    return (x * (pico / m) if m > 1e-9 else x).astype(np.float32)


def sintetizar(nombre):
    """El sonido de fábrica `nombre` (ver SONIDOS), estéreo float32."""
    if nombre == "bocina":                       # bocina de estadio: tres sierras desafinadas que caen un poco
        t = _t(1.1)
        f0 = 466.0 * (1 - 0.06 * np.clip((t - 0.75) / 0.35, 0, 1))
        x = sum(_sierra(np.cumsum(f0 * m / SR)) for m in (1.0, 1.006, 1.26))
        x = _paso_bajo_rapido(x, 2600) * _env(len(t), 0.02)
        return _normalizar(_estereo(np.tanh(1.6 * x), 0.6))
    if nombre == "sirena":                       # sube y baja dos veces
        t = _t(1.6)
        f = 700 + 500 * np.sin(2 * np.pi * 1.25 * t - np.pi / 2)
        x = np.sin(2 * np.pi * np.cumsum(f) / SR) + 0.3 * np.sin(4 * np.pi * np.cumsum(f) / SR)
        return _normalizar(_estereo(x * _env(len(t), 0.03), 0.4))
    if nombre == "laser":                        # barrido de 3 kHz a 120 Hz con eco corto
        t = _t(0.45)
        f = 120 + 2900 * np.exp(-t / 0.07)
        x = _sierra(np.cumsum(f) / SR) * _env(len(t), 0.002, 0.18)
        d = int(0.11 * SR)
        y = x.copy()
        y[d:] += 0.45 * x[:-d]
        return _normalizar(_estereo(_paso_bajo_rapido(y, 6000), 1.0))
    if nombre == "bombo":                        # 808: seno con caída de tono y cola larga
        t = _t(1.4)
        f = 48 + 110 * np.exp(-t / 0.035)
        x = np.sin(2 * np.pi * np.cumsum(f) / SR) * _env(len(t), 0.001, 0.45)
        return _normalizar(_estereo(np.tanh(1.8 * x)))
    if nombre == "platillo":                     # ruido brillante con caída larga
        n = int(2.2 * SR)
        x = _ruido(n, 7)
        x = x - _paso_bajo_rapido(x, 3500)
        return _normalizar(_estereo(x * _env(n, 0.001, 0.5), 1.0), 0.7)
    if nombre == "aplausos":                     # muchas palmadas cortas al azar
        n = int(2.4 * SR)
        rng = np.random.default_rng(11)
        x = np.zeros(n)
        golpe = _ruido(int(0.012 * SR), 3) * np.exp(-np.arange(int(0.012 * SR)) / (0.003 * SR))
        golpe = golpe - _paso_bajo_rapido(golpe, 900)
        for _ in range(260):
            i = int(rng.uniform(0, n - len(golpe)))
            x[i:i + len(golpe)] += golpe * rng.uniform(0.3, 1.0)
        x *= np.minimum(1, np.linspace(0, 6, n)) * np.minimum(1, np.linspace(5, 0, n))
        return _normalizar(_estereo(x, 1.2), 0.7)
    if nombre == "subida":                       # ruido que se abre en 4 s (para antes de una caída)
        n = int(4.0 * SR)
        x = _ruido(n, 5)
        t = np.arange(n) / n
        bloques = 64
        y = np.zeros(n)
        for b in range(bloques):
            a, c = b * n // bloques, (b + 1) * n // bloques
            hz = 300 * (12000 / 300) ** (b / bloques)
            y[a:c] = (x[a:c] - _paso_bajo_rapido(x[a:c], hz))
        y += 0.3 * _sierra(np.cumsum(200 + 1800 * t ** 2) / SR)
        return _normalizar(_estereo(y * t ** 1.5, 1.0), 0.75)
    if nombre == "caida":                        # golpe grave con barrido hacia abajo
        t = _t(2.0)
        f = 30 + 300 * np.exp(-t / 0.25)
        x = np.sin(2 * np.pi * np.cumsum(f) / SR) * _env(len(t), 0.002, 0.7)
        r = _ruido(len(t), 9) * np.exp(-t / 0.4)
        x += 0.25 * _paso_bajo_rapido(r, 1200)
        return _normalizar(_estereo(np.tanh(1.5 * x), 0.5))
    if nombre == "campana":                      # parciales inarmónicos (como una campana)
        t = _t(2.5)
        x = sum(a * np.sin(2 * np.pi * 523.0 * m * t) * np.exp(-t / d)
                for m, a, d in ((1, 1, 1.2), (2.76, 0.5, 0.6), (5.4, 0.3, 0.3), (8.93, 0.2, 0.15)))
        return _normalizar(_estereo(x * _env(len(t), 0.001), 0.8))
    if nombre == "zap":                          # chispazo corto
        t = _t(0.25)
        f = 2000 * np.exp(-t / 0.02) + 80
        x = np.sign(np.sin(2 * np.pi * np.cumsum(f) / SR)) * _env(len(t), 0.001, 0.05)
        return _normalizar(_estereo(_paso_bajo_rapido(x, 5000), 0.5))
    raise KeyError(nombre)


_cache = {}


def sonido(nombre):
    if nombre not in _cache:
        _cache[nombre] = sintetizar(nombre)
    return _cache[nombre]


# ================================================================ archivos propios

def carpeta():
    from .config import carpeta_datos
    c = os.path.join(str(carpeta_datos()), "platos", "sampler")
    os.makedirs(c, exist_ok=True)
    return c


def importar_archivo(ruta, hueco, exe, destino_carpeta=None):
    """Pasa un archivo tuyo a WAV estéreo de 44,1 kHz (como mucho 12 s). Devuelve la ruta nueva."""
    if not exe:
        raise RuntimeError("Falta ffmpeg para leer el archivo. Reinstala Caudal.")
    destino = os.path.join(destino_carpeta or carpeta(), f"hueco{int(hueco) + 1}.wav")
    cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-t", str(MAX_SEGUNDOS), "-i", ruta,
           "-vn", "-ac", "2", "-ar", str(SR), "-c:a", "pcm_s16le", destino]
    r = subprocess.run(cmd, capture_output=True, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    if r.returncode != 0 or not os.path.exists(destino) or os.path.getsize(destino) < 1000:
        raise RuntimeError("No se pudo leer ese archivo de sonido. Prueba con otro (MP3, WAV, OGG…).")
    return destino


def leer_wav(ruta):
    import wave
    with wave.open(ruta, "rb") as w:
        c = w.getnchannels()
        x = np.frombuffer(w.readframes(w.getnframes()), "<i2").reshape(-1, c).astype(np.float32) / 32768.0
    return np.repeat(x, 2, axis=1) if c == 1 else x[:, :2]


# ================================================================ los 8 huecos

class Huecos:
    """Qué suena en cada hueco: {"tipo": "fabrica", "nombre": "bocina"} o {"tipo": "archivo", "ruta", "titulo"}."""

    def __init__(self, almacen=None):
        self.almacen = almacen
        self.huecos = [{"tipo": "fabrica", "nombre": n} for n in DE_FABRICA]
        self._audio = {}
        guardado = None
        try:
            guardado = almacen.estado(CLAVE, None) if almacen is not None else None
        except Exception:  # noqa: BLE001
            guardado = None
        if isinstance(guardado, list):
            for i, h in enumerate(guardado[:HUECOS]):
                if self._valido(h):
                    self.huecos[i] = dict(h)

    @staticmethod
    def _valido(h):
        if not isinstance(h, dict):
            return False
        if h.get("tipo") == "fabrica":
            return h.get("nombre") in SONIDOS
        return h.get("tipo") == "archivo" and isinstance(h.get("ruta"), str)

    def _guardar(self):
        if self.almacen is not None:
            self.almacen.guardar_estado(CLAVE, self.huecos)

    def nombre(self, i):
        h = self.huecos[i]
        if h["tipo"] == "fabrica":
            return SONIDOS[h["nombre"]]
        return h.get("titulo") or os.path.splitext(os.path.basename(h["ruta"]))[0]

    def poner_fabrica(self, i, nombre):
        if nombre not in SONIDOS:
            raise KeyError(nombre)
        self.huecos[i] = {"tipo": "fabrica", "nombre": nombre}
        self._audio.pop(i, None)
        self._guardar()

    def poner_archivo(self, i, ruta, titulo=""):
        self.huecos[i] = {"tipo": "archivo", "ruta": ruta, "titulo": titulo}
        self._audio.pop(i, None)
        self._guardar()

    def audio(self, i):
        """El sonido del hueco (si el archivo propio ya no está, vuelve el de fábrica)."""
        if i in self._audio:
            return self._audio[i]
        h = self.huecos[i]
        if h["tipo"] == "archivo":
            try:
                a = leer_wav(h["ruta"])
            except (OSError, EOFError, ValueError):
                self.huecos[i] = {"tipo": "fabrica", "nombre": DE_FABRICA[i]}
                self._guardar()
                a = sonido(DE_FABRICA[i])
        else:
            a = sonido(h["nombre"])
        self._audio[i] = a
        return a
