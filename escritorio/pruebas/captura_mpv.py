# -*- coding: utf-8 -*-
"""Captura en tiempo real de lo que sale de uno o varios libmpv, para medir el sonido de verdad en las pruebas.

Cada mpv escribe con `ao=pcm` en una tubería con nombre de Windows; un hilo lee todas las tuberías a la vez, al
ritmo del reloj (como lo haría una tarjeta de sonido), así que mpv va a velocidad real y los comandos que se le dan
caen donde caerían al oírlo. Lo leído de cada mpv queda alineado muestra a muestra con lo de los demás: sirve para
medir desfases entre platos, latencias y lo que hace cada filtro.

    cap = Captura(["a", "b"])            # crea las tuberías
    m = mpv.MPV(**cap.opciones("a"), af=...)
    cap.empezar()                        # el lector arranca (mpv se queda esperando hasta entonces)
    ...
    datos = cap.parar()                  # {"a": array (n, 2) float32, ...}
"""

import ctypes
import os
import threading
import time
from ctypes import wintypes

import numpy as np

SR = 44100
_k32 = ctypes.WinDLL("kernel32", use_last_error=True)
_k32.CreateNamedPipeW.restype = wintypes.HANDLE
_k32.CreateNamedPipeW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.DWORD,
                                  wintypes.DWORD, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p]
_k32.ConnectNamedPipe.argtypes = [wintypes.HANDLE, ctypes.c_void_p]
_k32.ReadFile.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD),
                          ctypes.c_void_p]
_k32.PeekNamedPipe.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.c_void_p,
                               ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p]
_k32.CloseHandle.argtypes = [wintypes.HANDLE]
_INVALIDO = wintypes.HANDLE(-1).value


class Captura:
    def __init__(self, nombres, buffer_bytes=1024, bloque_ms=5.0):
        self.nombres = list(nombres)
        self.bloque = bloque_ms / 1000.0
        self.tubos = {}
        self.rutas = {}
        self.datos = {n: [] for n in self.nombres}
        self.leidas = 0                       # cuadros leídos de cada mpv (los mismos para todos)
        self._parar = threading.Event()
        self._hilo = None
        self._listos = {}
        self.inicio = None                    # instante (monotonic) del primer cuadro leído
        sufijo = f"{os.getpid()}_{time.monotonic_ns()}"
        for n in self.nombres:
            ruta = rf"\\.\pipe\caudal_captura_{n}_{sufijo}"
            h = _k32.CreateNamedPipeW(ruta, 1, 0, 1, buffer_bytes, buffer_bytes, 0, None)   # entrante, bytes, espera
            if h == _INVALIDO or not h:
                raise OSError(ctypes.get_last_error(), "no se pudo crear la tubería")
            self.tubos[n] = h
            self.rutas[n] = ruta
            ev = threading.Event()
            self._listos[n] = ev
            threading.Thread(target=self._conectar, args=(n, ev), daemon=True).start()

    def _conectar(self, n, ev):
        _k32.ConnectNamedPipe(self.tubos[n], None)
        ev.set()

    def opciones(self, nombre):
        """Opciones de mpv para que escriba en la tubería `nombre`."""
        return dict(ao="pcm", ao_pcm_file=self.rutas[nombre], ao_pcm_waveheader="no", audio_format="float",
                    audio_samplerate=SR, audio_channels="stereo", vo="null", video="no",
                    # sin esto mpv adelanta más de un segundo de audio y los comandos llegarían tarde
                    audio_buffer=0.01, cache="no", demuxer_readahead_secs=0)

    def _leer(self, h, n_bytes):
        buf = (ctypes.c_char * n_bytes)()
        hecho = 0
        leido = wintypes.DWORD(0)
        while hecho < n_bytes and not self._parar.is_set():
            ok = _k32.ReadFile(h, ctypes.byref(buf, hecho), n_bytes - hecho, ctypes.byref(leido), None)
            if not ok:
                return None
            hecho += leido.value
        return bytes(buf[:hecho])

    def empezar(self, esperar=15.0):
        for n, ev in self._listos.items():
            if not ev.wait(esperar):
                raise TimeoutError(f"mpv no abrió la tubería «{n}»")
        self._hilo = threading.Thread(target=self._bucle, daemon=True)
        self._hilo.start()

    def _bucle(self):
        self.inicio = t0 = time.perf_counter()
        self.inicio_mono = time.monotonic()
        while not self._parar.is_set():
            debidas = int((time.perf_counter() - t0) * SR) - self.leidas
            if debidas < int(self.bloque * SR):
                time.sleep(self.bloque / 2)
                continue
            for n in self.nombres:
                b = self._leer(self.tubos[n], debidas * 8)
                if b is None or len(b) < debidas * 8:
                    self._parar.set()
                    return
                self.datos[n].append(np.frombuffer(b, np.float32).reshape(-1, 2))
            self.leidas += debidas

    def momento(self, cuadro):
        """Instante (monotonic) en que se «oyó» el cuadro `cuadro`."""
        return self.inicio_mono + cuadro / SR

    def parar(self):
        self._parar.set()
        if self._hilo is not None:
            self._hilo.join(3)
        for h in self.tubos.values():
            _k32.CloseHandle(h)
        return {n: (np.concatenate(v) if v else np.zeros((0, 2), np.float32)) for n, v in self.datos.items()}
