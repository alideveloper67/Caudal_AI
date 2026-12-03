# -*- coding: utf-8 -*-
"""Lo que suena en el Modo ensayo (para músicos): tempo sin cambiar el tono, tono sin cambiar el tempo, bucle A–B
con cuenta previa y metrónomo, y quitar o dejar solo un instrumento.

Todo aquí es cuenta pura (sin Qt ni mpv): la pantalla (`ui/ensayo.py`) y el reproductor lo usan, y se prueba solo.

- **Tempo**: 50–150 % con la velocidad de mpv (que corrige el tono con scaletempo2).
- **Tono**: ±12 semitonos con `rubberband` (sin tocar el tempo). Cambia al momento con `af-command`.
- **Partes**:
  - *al momento* (sin separar): el bajo es la banda grave (cruce Linkwitz–Riley de 4.º orden a 150 Hz: con todo al
    100 % la suma es plana), la voz es el centro del estéreo en la banda media y el resto, los lados y el aire
    (> 7 kHz). La batería no se puede quitar así.
  - *separadas* (`separacion.py`): el FLAC de 8 canales con un volumen por parte. Es lo bueno; tarda ~25 s por
    cada 4 minutos la primera vez y queda guardado.
- **Bucle A–B**: lo hace mpv (`ab-loop-a`/`ab-loop-b`, sin cortes); aquí se cuentan las vueltas, se ajustan los
  puntos y se calcula la cuenta previa y el metrónomo con el BPM del análisis guardado.
"""

import math
import struct
import wave
from pathlib import Path

from . import separacion

PARTES = separacion.PARTES
NOMBRES = separacion.NOMBRES
ETIQUETA = "ensayo"

TEMPO_MIN, TEMPO_MAX, TEMPO_PASO, TEMPO_PASO_FINO = 50, 150, 5, 1
TONO_MAX = 12
CRUCE_BAJO = 150          # Hz
CORTE_AIRE = 7000         # Hz
BUCLE_MIN_S = 0.25


# ================================================================ tempo y tono

def tempo_valido(pct):
    try:
        return max(TEMPO_MIN, min(TEMPO_MAX, int(round(float(pct)))))
    except (TypeError, ValueError):
        return 100


def velocidad_de(pct):
    """Porcentaje de tempo -> velocidad de mpv."""
    return tempo_valido(pct) / 100.0


def tempo_de(velocidad):
    """Velocidad de mpv -> porcentaje (redondeado y dentro del rango)."""
    try:
        return tempo_valido(float(velocidad) * 100.0)
    except (TypeError, ValueError):
        return 100


def tono_valido(n):
    try:
        return max(-TONO_MAX, min(TONO_MAX, int(n)))
    except (TypeError, ValueError):
        return 0


def factor_tono(semitonos):
    """Semitonos -> factor de frecuencia de rubberband (12 = una octava = ×2)."""
    return 2.0 ** (tono_valido(semitonos) / 12.0)


def texto_tono(n):
    n = tono_valido(n)
    return "Tono original" if n == 0 else f"{n:+d} semitono" + ("" if abs(n) == 1 else "s")


def filtro_tono(semitonos):
    return f"rubberband@tono=pitch={factor_tono(semitonos):.6f}"


# ================================================================ partes: volumen, silencio y solo

class Mezcla:
    """Volumen (0..1), silencio y solo de cada parte. `ganancias()` da lo que de verdad suena."""

    def __init__(self):
        self.volumen = {p: 1.0 for p in PARTES}
        self.silencio = {p: False for p in PARTES}
        self.solo = {p: False for p in PARTES}

    def poner_volumen(self, parte, v):
        self.volumen[parte] = max(0.0, min(1.0, float(v)))

    def alternar_silencio(self, parte):
        self.silencio[parte] = not self.silencio[parte]
        if self.silencio[parte]:
            self.solo[parte] = False

    def alternar_solo(self, parte):
        self.solo[parte] = not self.solo[parte]
        if self.solo[parte]:
            self.silencio[parte] = False

    def quitar(self, parte):
        """Atajo de «Sin voz / Sin batería / Sin bajo»: solo esa parte callada, el resto normal."""
        self.reiniciar()
        self.silencio[parte] = True

    def reiniciar(self):
        self.__init__()

    def ganancias(self):
        hay_solo = any(self.solo.values())
        g = {}
        for p in PARTES:
            suena = (self.solo[p] if hay_solo else True) and not self.silencio[p]
            g[p] = self.volumen[p] if suena else 0.0
        return g

    def es_normal(self):
        return all(v == 1.0 for v in self.ganancias().values())

    def como_dict(self):
        return {"volumen": dict(self.volumen), "silencio": dict(self.silencio), "solo": dict(self.solo)}


# ================================================================ cadenas de filtros (mpv `af`)

def _vol(nombre, v):
    return f"volume@{nombre}=volume={max(0.0, float(v)):.4f}"


def ganancias_al_momento(g):
    """Las partes, sin separar: {volume@x: ganancia}. La batería no tiene control al momento."""
    return {"bajo": g.get("bajo", 1.0), "voz": g.get("voz", 1.0),
            "lados": g.get("resto", 1.0), "aire": g.get("resto", 1.0)}


def filtro_al_momento(g, semitonos=0):
    """Cadena `af` con las partes al momento (sin separar) y el tono. Con todo al 100 % suena como el original
    (solo cambia la fase en los cruces)."""
    v = ganancias_al_momento(g)
    lp = f"lowpass=f={CRUCE_BAJO}:p=2,lowpass=f={CRUCE_BAJO}:p=2"
    hp = f"highpass=f={CRUCE_BAJO}:p=2,highpass=f={CRUCE_BAJO}:p=2"
    lp_a = f"lowpass=f={CORTE_AIRE}:p=2,lowpass=f={CORTE_AIRE}:p=2"
    hp_a = f"highpass=f={CORTE_AIRE}:p=2,highpass=f={CORTE_AIRE}:p=2"
    grafo = (f"aformat=channel_layouts=stereo,asplit=2[eg][ea];"
             f"[eg]{lp},{_vol('bajo', v['bajo'])}[gb];"
             f"[ea]{hp},asplit=2[em][ex];"
             f"[ex]{hp_a},{_vol('aire', v['aire'])}[ga];"
             # banda media: centro (voz) y lados por separado, y se vuelve a L/R
             f"[em]{lp_a},asplit=2[mm][ms];"
             f"[mm]pan=mono|c0=0.5*c0+0.5*c1,{_vol('voz', v['voz'])}[cm];"
             f"[ms]pan=mono|c0=0.5*c0-0.5*c1,{_vol('lados', v['lados'])}[cs];"
             f"[cm][cs]amerge=inputs=2,pan=stereo|c0=c0+c1|c1=c0-c1[gm];"
             f"[gb][gm][ga]amix=inputs=3:normalize=0")
    if tono_valido(semitonos):
        grafo += "," + filtro_tono(semitonos)
    return f"@{ETIQUETA}:lavfi=[{grafo}]"


def filtro_separado(g, semitonos=0):
    """Cadena `af` para el FLAC de 8 canales de `separacion` con el tono."""
    extra = (filtro_tono(semitonos),) if tono_valido(semitonos) else ()
    return separacion.filtro_mezcla(g, ETIQUETA, extra)


def filtro(g, semitonos=0, separado=False):
    return filtro_separado(g, semitonos) if separado else filtro_al_momento(g, semitonos)


def ordenes_cambio(antes, despues, separado):
    """Órdenes `af-command` para pasar de un estado a otro sin rehacer la cadena, o None si hace falta rehacerla
    (al poner o quitar el tono: rubberband solo está en la cadena mientras el tono no es 0).

    `antes`/`despues`: (ganancias, semitonos). Cada orden: (comando, valor, filtro)."""
    (g0, t0), (g1, t1) = antes, despues
    if bool(tono_valido(t0)) != bool(tono_valido(t1)):
        return None
    ordenes = []
    if separado:
        v0, v1 = g0, g1
    else:
        v0, v1 = ganancias_al_momento(g0), ganancias_al_momento(g1)
    for nombre in v1:
        if abs(v1[nombre] - v0.get(nombre, 1.0)) > 1e-6:
            ordenes.append(("volume", f"{v1[nombre]:.4f}", f"volume@{nombre}"))
    if tono_valido(t1) != tono_valido(t0):
        ordenes.append(("pitch", f"{factor_tono(t1):.6f}", "rubberband@tono"))
    return ordenes


# ================================================================ bucle A–B

class Bucle:
    """Los puntos A y B, cuántas vueltas y cuántas van. `al_avanzar` detecta cada vuelta (mpv salta de B a A)."""

    def __init__(self, duracion=0.0):
        self.duracion = float(duracion or 0.0)
        self.a = None
        self.b = None
        self.vueltas = 0              # 0 = sin fin
        self.hechas = 0

    @property
    def listo(self):
        return self.a is not None and self.b is not None and self.b - self.a >= BUCLE_MIN_S

    def _acotar(self, t):
        t = max(0.0, float(t))
        return min(t, self.duracion) if self.duracion > 0 else t

    def poner_a(self, t):
        self.a = self._acotar(t)
        if self.b is not None and self.b - self.a < BUCLE_MIN_S:
            self.b = None
        self.hechas = 0

    def poner_b(self, t):
        t = self._acotar(t)
        if self.a is None:
            self.a = 0.0
        if t < self.a:
            self.a, t = t, self.a
        self.b = t if t - self.a >= BUCLE_MIN_S else None
        self.hechas = 0

    def poner_tramo(self, a, b):
        a, b = sorted((self._acotar(a), self._acotar(b)))
        if b - a < BUCLE_MIN_S:
            return False
        self.a, self.b = a, b
        self.hechas = 0
        return True

    def empujar(self, cual, segundos):
        """Mueve A o B un poco (las flechas), sin cruzarlos."""
        if cual == "a" and self.a is not None:
            limite = (self.b - BUCLE_MIN_S) if self.b is not None else self.duracion or float("inf")
            self.a = max(0.0, min(limite, self.a + segundos))
        elif cual == "b" and self.b is not None:
            self.b = self._acotar(max((self.a or 0.0) + BUCLE_MIN_S, self.b + segundos))

    def limpiar(self):
        self.a = self.b = None
        self.hechas = 0

    def al_avanzar(self, antes, ahora):
        """Llamar con cada posición nueva. Devuelve "vuelta" (empezó otra vuelta), "fin" (ya dio las pedidas: hay
        que quitar el bucle) o None."""
        if not self.listo or antes is None:
            return None
        salto_atras = ahora < antes - 0.2
        if salto_atras and abs(antes - self.b) <= 0.6 and abs(ahora - self.a) < 0.6:
            self.hechas += 1
            if self.vueltas and self.hechas >= self.vueltas:
                return "fin"
            return "vuelta"
        return None

    def texto(self):
        if not self.listo:
            return "Sin bucle"
        total = f" de {self.vueltas}" if self.vueltas else ""
        return f"{tiempo(self.a)} – {tiempo(self.b)} · vuelta {self.hechas + 1}{total}"


def tiempo(s):
    s = max(0.0, float(s or 0.0))
    m = int(s // 60)
    return f"{m}:{s - m * 60:04.1f}".replace(".", ",")


# ================================================================ pulso: cuenta previa y metrónomo

def pulso_de(analisis):
    """(bpm, primer tiempo en s) del análisis guardado (`analisis_audio.analisis_guardado`), o None."""
    if not analisis:
        return None
    try:
        bpm = float(analisis.get("bpm") or 0.0)
    except (TypeError, ValueError):
        return None
    if not 40.0 <= bpm <= 240.0:
        return None
    try:
        fase = float(analisis.get("fase") or 0.0)
    except (TypeError, ValueError):
        fase = 0.0
    return bpm, fase


def intervalo_s(bpm, velocidad=1.0):
    """Segundos reales entre dos tiempos (la canción va a `velocidad`)."""
    return 60.0 / float(bpm) / max(0.05, float(velocidad))


def siguiente_tiempo(t, bpm, fase):
    """El primer tiempo (en segundos de la canción) en `t` o después."""
    p = 60.0 / bpm
    k = math.ceil((t - fase) / p - 1e-9)
    return fase + k * p


def tiempo_anterior(t, bpm, fase):
    """El último tiempo en `t` o antes."""
    p = 60.0 / bpm
    return fase + math.floor((t - fase) / p + 1e-9) * p


def tiempos_entre(desde, hasta, bpm, fase):
    """Los tiempos de la canción en [desde, hasta)."""
    p = 60.0 / bpm
    t = siguiente_tiempo(desde, bpm, fase)
    salida = []
    while t < hasta - 1e-9:
        salida.append(round(t, 6))
        t += p
    return salida


def es_primero_del_compas(t, bpm, uno, compas=4):
    """¿Ese tiempo es el «uno» del compás? (para el clic acentuado)."""
    p = 60.0 / bpm
    n = round((t - uno) / p)
    return n % compas == 0


def cuenta_previa(bpm, velocidad=1.0, tiempos=4):
    """Instantes (s desde ahora) de los clics de la cuenta previa; la música entra en `tiempos * intervalo`."""
    if not bpm:
        return []
    i = intervalo_s(bpm, velocidad)
    return [round(k * i, 6) for k in range(int(tiempos))]


# ================================================================ forma de onda

TASA_ONDA = 8000


def picos(muestras, puntos):
    """`puntos` valores 0..1: el pico de cada tramo de una lista/array de muestras de 16 bits."""
    import numpy as np
    m = np.abs(np.asarray(muestras, np.float32)) / 32768.0
    if not len(m) or puntos <= 0:
        return []
    bordes = np.linspace(0, len(m), int(puntos) + 1).astype(int)
    salida = [float(m[a:b].max()) if b > a else 0.0 for a, b in zip(bordes[:-1], bordes[1:])]
    tope = max(salida) or 1.0
    return [round(v / tope, 4) for v in salida]


def forma_de_onda(origen, cabeceras=None, puntos=1600, exe=None):
    """Los picos de la canción para dibujarla (lee todo el audio con ffmpeg, a 8 kHz mono). Bloquea: en un hilo.
    Devuelve (picos, duración en s) o None."""
    import subprocess
    import numpy as np
    exe = exe or separacion._ffmpeg()
    if not exe or not origen:
        return None
    cabeceras = cabeceras or {}
    cmd = [exe, "-hide_banner", "-nostats", "-nostdin", "-loglevel", "error"]
    import os
    if not os.path.exists(origen):
        if cabeceras.get("User-Agent"):
            cmd += ["-user_agent", cabeceras["User-Agent"]]
        otras = "".join(f"{k}: {v}\r\n" for k, v in cabeceras.items()
                        if v and k.lower() not in ("user-agent", "accept-encoding"))
        if otras:
            cmd += ["-headers", otras]
        cmd += ["-rw_timeout", "15000000"]
    cmd += ["-i", origen, "-vn", "-sn", "-dn", "-ac", "1", "-ar", str(TASA_ONDA), "-f", "s16le", "-"]
    try:
        r = subprocess.run(cmd, capture_output=True, timeout=180, creationflags=separacion._sin_ventana())
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0 or len(r.stdout) < TASA_ONDA:
        return None
    m = np.frombuffer(r.stdout[:len(r.stdout) // 2 * 2], "<i2")
    return picos(m, puntos), len(m) / TASA_ONDA


# ================================================================ clic

def escribir_clic(ruta, agudo=False, tasa=22050):
    """Un clic corto de metrónomo (WAV mono 16 bits). `agudo` = el uno del compás."""
    f = 1760.0 if agudo else 1180.0
    n = int(tasa * 0.045)
    muestras = []
    for i in range(n):
        t = i / tasa
        env = math.exp(-t * 90.0) * min(1.0, t * 2000.0)
        muestras.append(int(0.55 * 32767 * env * math.sin(2 * math.pi * f * t)))
    ruta = Path(ruta)
    ruta.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(tasa)
        w.writeframes(struct.pack(f"<{n}h", *muestras))
    return str(ruta)
