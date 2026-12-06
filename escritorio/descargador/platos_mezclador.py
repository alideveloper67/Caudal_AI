# -*- coding: utf-8 -*-
"""La tercera salida de los Platos: lo que mpv no puede hacer, hecho muestra a muestra.

mpv no reproduce hacia atrás ni sigue la mano (su velocidad mínima es positiva y cada salto rehace la cadena), así
que el scratch, el giro hacia atrás (backspin) y el sampler salen por aquí:

* `Mezclador` suma «fuentes» y las manda a la tarjeta con QAudioSink (bloques de 512 muestras, ~45 ms en cola).
  Sin tarjeta (pruebas) se usa igual llamando a `generar(n)`.
* `Muestra`: un sonido de una vez (sampler).
* `Rasgado`: el scratch. Lee el WAV del plato (mapeado en memoria, sin cargarlo entero) en la posición que marca la
  mano: el ratón sobre la onda o la rueda del controlador. La posición sigue a la mano con una inercia de ~12 ms
  (como el plato de un tocadiscos), así que se puede ir hacia atrás, parar en seco o «soltar» el disco.
* `Recorrido`: una trayectoria ya calculada (el giro hacia atrás: arranca a −3× y frena hasta parar).

Todo lo que suena por aquí lleva la ganancia del canal de su plato (fader × crossfader × máster), así que el
crossfader corta el scratch como en una mesa. Lo que NO lleva es el ecualizador ni los efectos del plato (eso vive
dentro de mpv): mientras se rasga, las perillas de graves/medios/agudos no actúan. Se explica en el informe.

Si se está grabando el set, cada bloque que suena se anota en la grabadora (`"S", "audio"`) y `platos_grabar` lo
suma a la mezcla en su instante: la grabación lleva el scratch, el giro y el sampler tal como se oyeron.
"""

import math
import mmap
import os
import wave

import numpy as np
from PySide6.QtCore import QObject, QTimer

SR = 44100
BLOQUE = 512
COLA_SALIDA = 2048            # muestras que se dejan en la tarjeta (≈ 46 ms)
INERCIA = 0.012               # s: lo que tarda el disco en alcanzar a la mano
SEG_POR_PASO_JOG = 1.8 / 128  # una vuelta de rueda (128 pasos) = 1,8 s de canción, como un disco a 33⅓


# ================================================================ leer el WAV del plato sin cargarlo entero

class Disco:
    """El audio de un plato en memoria mapeada: lee cualquier posición fraccionaria (también hacia atrás).

    Con el WAV de 4 canales (voz + música separadas) suma lo que esté encendido."""

    def __init__(self, ruta):
        self.ruta = ruta
        with wave.open(ruta, "rb") as w:
            self.canales = w.getnchannels()
            self.n = w.getnframes()
            self.sr = w.getframerate()
        tam = os.path.getsize(ruta)
        self._f = open(ruta, "rb")
        self._m = mmap.mmap(self._f.fileno(), 0, access=mmap.ACCESS_READ)
        inicio = self._m.find(b"data") + 8
        cuantos = min(self.n, (tam - inicio) // (2 * self.canales))
        self.datos = np.frombuffer(self._m, "<i2", count=cuantos * self.canales, offset=inicio).reshape(-1, self.canales)
        self.n = len(self.datos)
        self.voz = True
        self.musica = True

    @property
    def duracion(self):
        return self.n / float(self.sr)

    def leer(self, posiciones):
        """posiciones: array de muestras (float). Devuelve [len, 2] float32 (interpolación lineal; fuera, silencio)."""
        p = np.asarray(posiciones, np.float64)
        dentro = (p >= 0) & (p < self.n - 1)
        pc = np.clip(p, 0, max(0, self.n - 2))
        i = pc.astype(np.int64)
        f = (pc - i)[:, None].astype(np.float32)
        a = self.datos[i].astype(np.float32)
        b = self.datos[i + 1].astype(np.float32)
        x = (a + (b - a) * f) / 32768.0
        if self.canales >= 4:
            x = x[:, :2] * (1.0 if self.voz else 0.0) + x[:, 2:4] * (1.0 if self.musica else 0.0)
        elif self.canales == 1:
            x = np.repeat(x, 2, axis=1)
        x[~dentro] = 0.0
        return x

    def cerrar(self):
        try:
            self.datos = None
            self._m.close()
            self._f.close()
        except (OSError, ValueError, BufferError):
            pass


# ================================================================ fuentes

class Fuente:
    terminada = False
    ganancia = None           # callable -> float (la del canal de su plato) o None
    volumen = 1.0

    def generar(self, n):
        raise NotImplementedError

    def _g(self):
        g = self.volumen
        if self.ganancia is not None:
            try:
                g *= float(self.ganancia())
            except Exception:  # noqa: BLE001
                pass
        return g


class Muestra(Fuente):
    def __init__(self, audio, volumen=1.0, ganancia=None, etiqueta=""):
        a = np.asarray(audio, np.float32)
        self.audio = np.repeat(a[:, None], 2, axis=1) if a.ndim == 1 else a[:, :2]
        self.i = 0
        self.volumen = volumen
        self.ganancia = ganancia
        self.etiqueta = etiqueta
        self.terminada = len(self.audio) == 0

    def generar(self, n):
        trozo = self.audio[self.i:self.i + n]
        self.i += n
        if self.i >= len(self.audio):
            self.terminada = True
        if len(trozo) < n:
            trozo = np.concatenate([trozo, np.zeros((n - len(trozo), 2), np.float32)])
        return trozo * self._g()


class Recorrido(Fuente):
    """Una trayectoria de posiciones ya calculada sobre un disco (el giro hacia atrás)."""

    def __init__(self, disco, posiciones, envolvente=None, ganancia=None, volumen=1.0):
        self.disco = disco
        self.pos = np.asarray(posiciones, np.float64)
        self.env = np.ones(len(self.pos), np.float32) if envolvente is None else np.asarray(envolvente, np.float32)
        self.i = 0
        self.ganancia = ganancia
        self.volumen = volumen

    def generar(self, n):
        p = self.pos[self.i:self.i + n]
        e = self.env[self.i:self.i + n]
        self.i += n
        if self.i >= len(self.pos):
            self.terminada = True
        x = self.disco.leer(p) * e[:, None] if len(p) else np.zeros((0, 2), np.float32)
        if len(x) < n:
            x = np.concatenate([x, np.zeros((n - len(x), 2), np.float32)])
        return x * self._g()

    @property
    def posicion_final(self):
        return float(self.pos[-1]) if len(self.pos) else 0.0


class Rasgado(Fuente):
    """Scratch: la posición sigue a la mano (`objetivo`) con la inercia de un plato de verdad.

    `soltar(tasa, durante)`: el disco vuelve a girar solo a `tasa` y se apaga en `durante` s (mientras mpv arranca
    para seguir desde ahí)."""

    def __init__(self, disco, pos_segundos, ganancia=None, volumen=1.0):
        self.disco = disco
        self.pos = float(pos_segundos) * disco.sr
        self.objetivo = self.pos
        self.ganancia = ganancia
        self.volumen = volumen
        self._libre = None       # (tasa, muestras que quedan, muestras totales) tras soltar
        self.recorrido = 0.0     # muestras movidas en total (para medir)

    @property
    def segundos(self):
        return self.pos / self.disco.sr

    def mover(self, delta_segundos):
        if self._libre is None:
            self.objetivo += float(delta_segundos) * self.disco.sr

    def poner(self, segundos):
        if self._libre is None:
            self.objetivo = float(segundos) * self.disco.sr

    def soltar(self, tasa=1.0, durante=0.08):
        total = max(1, int(durante * SR))
        self._libre = (float(tasa), total, total)

    def generar(self, n):
        sr = self.disco.sr
        if self._libre is not None:
            tasa, quedan, total = self._libre
            pasos = self.pos + np.arange(1, n + 1) * tasa * sr / SR
            env = np.clip((quedan - np.arange(n)) / total, 0.0, 1.0).astype(np.float32)
            env = np.minimum(env * 4.0, 1.0)            # suena entero y se apaga en el último cuarto
            self.pos = float(pasos[-1])
            quedan -= n
            self._libre = (tasa, quedan, total)
            if quedan <= 0:
                self.terminada = True
            return self.disco.leer(pasos) * env[:, None] * self._g()
        # inercia: la posición se acerca a la mano exponencialmente (constante INERCIA)
        k = 1.0 - math.exp(-n / (INERCIA * SR))
        destino = self.pos + (self.objetivo - self.pos) * k
        pasos = np.linspace(self.pos, destino, n + 1)[1:]
        self.recorrido += abs(destino - self.pos)
        self.pos = destino
        return self.disco.leer(pasos) * self._g()


def trayectoria_giro(pos_segundos, segundos_salida, velocidad=3.0, sr=SR):
    """El giro hacia atrás: la canción arranca a −`velocidad`× y frena (cuadrático, como un disco empujado con la
    mano que se para por el roce) hasta pararse en `segundos_salida`. Devuelve (posiciones en muestras,
    envolvente, posición final en segundos)."""
    n = max(1, int(segundos_salida * SR))
    t = np.arange(n) / SR
    T = float(segundos_salida)
    # v(t) = −v0 (1 − t/T)²  →  x(t) = x0 − v0 T/3 (1 − (1 − t/T)³)
    x = pos_segundos - velocidad * T / 3.0 * (1.0 - (1.0 - t / T) ** 3)
    env = np.ones(n, np.float32)
    cola = max(1, int(0.35 * n))
    env[-cola:] = np.linspace(1.0, 0.0, cola) ** 1.5      # se apaga mientras frena
    ataque = min(n, int(0.004 * SR))
    env[:ataque] *= np.linspace(0.0, 1.0, ataque)
    return x * sr, env, float(max(0.0, x[-1]))


# ================================================================ el mezclador

class Mezclador(QObject):
    """Suma las fuentes y las manda a la tarjeta. `salida=False`: sin tarjeta (pruebas: se llama a `generar`)."""

    def __init__(self, grabadora=None, salida=True, padre=None):
        super().__init__(padre)
        self.grabadora = grabadora
        self.fuentes = []
        self.volumen = 1.0
        self.pico = 0.0
        self._sink = None
        self._io = None
        self._error = ""
        self._t = QTimer(self)
        self._t.setInterval(5)
        self._t.timeout.connect(self._alimentar)
        self._quiere_salida = salida

    # ------------------------------------------------------------ fuentes
    def agregar(self, fuente):
        self.fuentes.append(fuente)
        self._encender()
        return fuente

    def tocar(self, audio, volumen=1.0, ganancia=None, etiqueta=""):
        return self.agregar(Muestra(audio, volumen, ganancia, etiqueta))

    def quitar(self, fuente):
        if fuente in self.fuentes:
            self.fuentes.remove(fuente)

    def callar(self, etiqueta=None):
        self.fuentes = [f for f in self.fuentes if etiqueta is not None and getattr(f, "etiqueta", "") != etiqueta]

    @property
    def sonando(self):
        return bool(self.fuentes)

    def generar(self, n):
        sal = np.zeros((n, 2), np.float32)
        for f in list(self.fuentes):
            try:
                sal += f.generar(n)
            except Exception:  # noqa: BLE001 - una fuente rota (archivo borrado) no tumba el resto
                f.terminada = True
            if f.terminada:
                self.quitar(f)
        sal *= self.volumen
        # techo suave: nada pasa de 0,98 (tanh por encima de 0,8, lineal por debajo)
        a = np.abs(sal)
        if a.size and a.max() > 0.8:
            exceso = a > 0.8
            sal[exceso] = np.sign(sal[exceso]) * (0.8 + 0.18 * np.tanh((a[exceso] - 0.8) / 0.18))
        self.pico = float(a.max()) if a.size else 0.0
        g = self.grabadora
        if g is not None and getattr(g, "activa", False) and self.pico > 1e-5:
            g.anotar("S", "audio", sal.copy())
        return sal

    # ------------------------------------------------------------ la tarjeta
    def _encender(self):
        if not self._quiere_salida:
            return
        if self._sink is None and not self._error:
            self._abrir()
        if self._io is not None and not self._t.isActive():
            self._t.start()

    def _abrir(self):
        try:
            from PySide6.QtMultimedia import QAudio, QAudioFormat, QAudioSink, QMediaDevices
        except ImportError:
            self._error = "Falta el módulo de sonido de Qt."
            return
        dispositivo = QMediaDevices.defaultAudioOutput()
        if dispositivo.isNull():
            self._error = "No hay salida de sonido."
            return
        fmt = QAudioFormat()
        fmt.setSampleRate(SR)
        fmt.setChannelCount(2)
        fmt.setSampleFormat(QAudioFormat.Int16)
        self._sink = QAudioSink(dispositivo, fmt, self)
        self._sink.setBufferSize(COLA_SALIDA * 4 * 2)
        self._io = self._sink.start()
        if self._io is None or self._sink.error() != QAudio.NoError:
            self._error = "No se pudo abrir la salida de sonido."
            self._sink = None
            self._io = None

    def _alimentar(self):
        if self._io is None:
            return
        libres = self._sink.bytesFree() // 4
        if not self.fuentes and libres * 4 >= self._sink.bufferSize():
            self._t.stop()              # todo sonó y la tarjeta está vacía: a descansar
            return
        while libres >= BLOQUE:
            x = self.generar(BLOQUE)
            self._io.write((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())
            libres -= BLOQUE

    def cerrar(self):
        self._t.stop()
        self.fuentes = []
        if self._sink is not None:
            try:
                self._sink.stop()
            except RuntimeError:
                pass
        self._sink = None
        self._io = None
