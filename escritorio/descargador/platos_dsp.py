# -*- coding: utf-8 -*-
"""Platos (DJ a mano): la parte de cálculo, sin Qt ni mpv, para poder probarla sola.

- Curvas: perillas de ecualizador (corte total a la izquierda, +6 dB a la derecha), fader de canal, crossfader
  (suave, corte seco, potencia constante), filtro de una perilla (paso bajo a la izquierda, paso alto a la derecha)
  y el reparto del techo del limitador entre los dos platos (la suma nunca pasa de 0,95: nada satura).
- Rejilla de pulsos (`Rejilla`) a partir del análisis v3 (`rejilla`/`uno`/`frases`): índice de pulso fraccionario,
  pulso más cercano, bucles a ritmo, SYNC (tempo y fase) y la cuenta de compases.
- `Cue`: el CUE de los CDJ (pulsar parado marca y deja escuchar mientras se mantiene; pulsar sonando vuelve y
  para; PLAY mientras se mantiene CUE deja la canción sonando).
- La cadena de filtros de cada plato (`cadena_af`) y las órdenes `af-command` que pasan de un estado a otro sin
  rehacerla (`ordenes`). La misma cadena sirve al reproducir y al volver a calcular la grabación.

Todo lo que cambia de golpe (ganancias de banda, envíos de efectos, faders) va por un `volume` que se acerca al
valor nuevo de a poco (máximo 4 % por cada 64 muestras): sin chasquidos.
"""

import math
from dataclasses import dataclass, field, replace

SR = 44100
CUADRO = 16                          # muestras por cuadro dentro de la cadena (0,36 ms): la rampa es fina
CRUCE_BAJO, CRUCE_ALTO = 250, 2500   # bandas del ecualizador (aislador de 3 bandas)
TECHO = 0.95                         # suma de los techos de los dos platos
TECHO_MIN = 0.0625                   # el mínimo que acepta alimiter
EQ_MAX_DB = 6.0
EQ_MIN_DB = -26.0                    # justo antes de cortar del todo
CURVAS = ("suave", "corte", "potencia")
NOMBRES_CURVA = {"suave": "Suave", "corte": "Corte seco", "potencia": "Potencia constante"}
DIVISIONES_ECO = (0.25, 0.5, 1.0)
TAPS_ECO = 8
REALIM_ECO = 0.55                    # cuánto queda de cada repetición
COLA_REVERB = 2.4                    # s
RANGOS_PITCH = (0.08, 0.16)
EMPUJE = 0.04                        # empuje/jog: ±4 % mientras se mantiene
TAMANOS_BUCLE = (0.25, 0.5, 1, 2, 4, 8, 16, 32)
# Reverberación: tres etapas de ecos cortos (tiempos primos entre sí) que se multiplican en ~150 reflexiones y
# una cola de algo más de un segundo, oscurecida como una sala. (afir con respuesta generada no daba salida con
# este ffmpeg; así no hace falta ningún archivo y suena igual al grabar.)
REVERB = ("highpass=f=180,lowpass=f=6500,"
          "aecho=0:1:23|31|41|53|67|79:0.62|0.56|0.5|0.45|0.4|0.35,"
          "aecho=1:0.8:113|149|181|227:0.5|0.42|0.35|0.28,"
          "aecho=1:0.7:271|353|443|557:0.45|0.36|0.28|0.2,"
          "lowpass=f=4200")


def limitar(v, a, b):
    return a if v < a else b if v > b else v


# ================================================================ curvas

def ganancia_eq(perilla):
    """Perilla 0..1 → ganancia lineal. 0 corta del todo, 0,5 deja igual, 1 sube 6 dB."""
    p = limitar(float(perilla), 0.0, 1.0)
    if p <= 0.001:
        return 0.0
    if p >= 0.5:
        return 10 ** (EQ_MAX_DB * (p - 0.5) / 0.5 / 20)
    db = EQ_MIN_DB * ((0.5 - p) / 0.5) ** 1.5
    return 10 ** (db / 20)


def ganancia_fader(v):
    """Fader de canal 0..1 con recorrido de audio: a la mitad, −12 dB."""
    v = limitar(float(v), 0.0, 1.0)
    return v * v


def curva_cruce(x, curva="potencia"):
    """Crossfader x en 0..1 (0 = todo A) → (ganancia A, ganancia B)."""
    x = limitar(float(x), 0.0, 1.0)
    if curva == "corte":                     # para cortes y scratch: abre en el primer 4 % del recorrido
        return min(1.0, (1 - x) / 0.04), min(1.0, x / 0.04)
    if curva == "suave":                     # lineal: en el centro cada una a −6 dB
        return 1 - x, x
    return math.cos(x * math.pi / 2), math.sin(x * math.pi / 2)


def frecuencias_filtro(v):
    """Perilla de filtro −1..1 → (paso alto Hz, paso bajo Hz, activo). Centro: sin filtro."""
    v = limitar(float(v), -1.0, 1.0)
    if abs(v) < 0.02:
        return 16.0, 20000.0, False
    if v < 0:
        x = (abs(v) - 0.02) / 0.98
        return 16.0, round(20000.0 * (90.0 / 20000.0) ** (x ** 0.85), 1), True
    x = (v - 0.02) / 0.98
    return round(16.0 * (9000.0 / 16.0) ** (x ** 0.85), 1), 20000.0, True


def techos(ga, gb):
    """Techo del limitador de cada plato según lo que aporta cada uno: la suma es siempre TECHO."""
    total = ga + gb
    if total <= 1e-6:
        return TECHO / 2, TECHO / 2
    la = limitar(TECHO * ga / total, TECHO_MIN, TECHO - TECHO_MIN)
    return la, TECHO - la


def db(v):
    return 20 * math.log10(v) if v > 1e-9 else -120.0


# ================================================================ rejilla de pulsos

class Rejilla:
    """Pulsos de una canción (en segundos de la canción) con su compás y frases."""

    def __init__(self, analisis=None, duracion=0.0):
        an = analisis or {}
        from .analisis_audio import pulsos
        self.pulsos = [float(t) for t in pulsos(an)] if an else []
        self.bpm = float(an.get("bpm") or 0.0)
        self.duracion = float(duracion or an.get("duracion") or 0.0)
        self.frases = [float(f) for f in (an.get("frases") or [])]
        self.secciones = list(an.get("secciones") or [])
        uno = an.get("uno")
        self.uno = float(uno) if uno is not None else (self.pulsos[0] if self.pulsos else 0.0)
        self.camelot = str(an.get("camelot") or "")
        self.tono = str(an.get("tono") or "")
        if self.bpm <= 0 and len(self.pulsos) > 1:
            self.bpm = 60.0 / ((self.pulsos[-1] - self.pulsos[0]) / (len(self.pulsos) - 1))

    @classmethod
    def fija(cls, bpm, primero=0.0, duracion=600.0):
        """Rejilla recta (pruebas y canciones sin análisis con tempo escrito)."""
        r = cls(None, duracion)
        r.bpm = float(bpm)
        p = 60.0 / bpm
        n = int((duracion - primero) / p) + 1
        r.pulsos = [primero + i * p for i in range(max(0, n))]
        r.uno = primero
        return r

    @property
    def valida(self):
        return len(self.pulsos) >= 8

    def periodo(self, t=None):
        if not self.valida:
            return 60.0 / self.bpm if self.bpm > 0 else 0.5
        if t is None:
            return 60.0 / self.bpm if self.bpm > 0 else (self.pulsos[-1] - self.pulsos[0]) / (len(self.pulsos) - 1)
        i = self._buscar(t)
        i = limitar(i, 0, len(self.pulsos) - 2)
        return self.pulsos[i + 1] - self.pulsos[i]

    def _buscar(self, t):
        """Índice del último pulso <= t (−1 si t va antes del primero)."""
        import bisect
        return bisect.bisect_right(self.pulsos, t) - 1

    def indice(self, t):
        """Pulso fraccionario en el instante t (fuera de la rejilla se sigue con el periodo de la punta)."""
        if not self.valida:
            p = self.periodo()
            return (t - self.uno) / p
        P = self.pulsos
        i = self._buscar(t)
        if i < 0:
            return (t - P[0]) / (P[1] - P[0])
        if i >= len(P) - 1:
            return len(P) - 1 + (t - P[-1]) / (P[-1] - P[-2])
        return i + (t - P[i]) / (P[i + 1] - P[i])

    def tiempo(self, indice):
        """Inverso de `indice`."""
        if not self.valida:
            return self.uno + indice * self.periodo()
        P = self.pulsos
        if indice < 0:
            return P[0] + indice * (P[1] - P[0])
        if indice >= len(P) - 1:
            return P[-1] + (indice - (len(P) - 1)) * (P[-1] - P[-2])
        i = int(indice)
        return P[i] + (indice - i) * (P[i + 1] - P[i])

    def cercano(self, t):
        return self.tiempo(round(self.indice(t)))

    def anterior(self, t):
        """El pulso en t o justo antes (con 5 ms de margen: un toque justo después del golpe cuenta como en él)."""
        return self.tiempo(math.floor(self.indice(t) + 0.005 / max(0.05, self.periodo(t))))

    def numero_en_compas(self, indice):
        """0..3: lugar del pulso en su compás, contando desde `uno`."""
        base = round(self.indice(self.uno))
        return int(round(indice) - base) % 4

    def pulsos_entre(self, a, b):
        """[(t, es_compas, es_frase)] de los pulsos visibles entre a y b."""
        salida = []
        if self.bpm <= 0 and not self.valida:
            return salida
        i0, i1 = math.ceil(self.indice(a)), math.floor(self.indice(b))
        frases = set(round(f, 2) for f in self.frases)
        base = round(self.indice(self.uno))
        for i in range(i0, i1 + 1):
            t = self.tiempo(i)
            compas = (i - base) % 4 == 0
            frase = compas and (round(t, 2) in frases or any(abs(t - f) < 0.03 for f in self.frases[:400]))
            salida.append((t, compas, frase))
        return salida


# ================================================================ SYNC

def razon_tempo(bpm_maestro, bpm_esclavo):
    """Factor (1, 2 o 0,5) que deja los dos tempos más cerca: 70 y 140 se sincronizan a doble tiempo."""
    if bpm_maestro <= 0 or bpm_esclavo <= 0:
        return 1.0
    mejor, dist = 1.0, 9.0
    for f in (1.0, 2.0, 0.5):
        d = abs(math.log(bpm_maestro / (bpm_esclavo * f)))
        if d < dist:
            mejor, dist = f, d
    return mejor


def tasa_sync(bpm_maestro_efectivo, bpm_esclavo, rango=0.16):
    """Velocidad del esclavo para igualar el tempo del maestro (None si no se puede dentro del rango)."""
    if bpm_maestro_efectivo <= 0 or bpm_esclavo <= 0:
        return None
    f = razon_tempo(bpm_maestro_efectivo, bpm_esclavo)
    tasa = bpm_maestro_efectivo / (bpm_esclavo * f)
    if abs(tasa - 1) > rango + 1e-9:
        return None
    return tasa


def error_fase(rej_m, pos_m, rej_e, pos_e, factor=1.0):
    """Cuánto va adelantado el esclavo respecto al maestro, en pulsos del esclavo (−0,5..0,5).

    `factor`: la razón de tempo (2 si el esclavo va a doble tiempo del maestro... ver `razon_tempo`)."""
    fm = rej_m.indice(pos_m) * factor
    fe = rej_e.indice(pos_e)
    d = (fe - fm) % 1.0
    return d - 1.0 if d >= 0.5 else d


def error_fase_segundos(rej_m, pos_m, rej_e, pos_e, tasa_e, factor=1.0):
    """El mismo error en segundos de salida (lo que se oye): positivo = el esclavo va antes."""
    return error_fase(rej_m, pos_m, rej_e, pos_e, factor) * rej_e.periodo(pos_e) / max(0.2, tasa_e)


def correccion(err_s, ventana=0.5, maximo=0.02):
    """Ajuste de velocidad pasajero que borra `err_s` en `ventana` segundos sin saltar (≤ 2 %)."""
    return limitar(-err_s / ventana, -maximo, maximo)


# ================================================================ bucles

def bucle_desde(rej, pos, pulsos, cuantizar=True):
    """(a, b) de un bucle de `pulsos` pulsos que empieza en el pulso de `pos` (o en pos, sin cuantizar)."""
    pulsos = float(pulsos)
    if cuantizar and (rej.valida or rej.bpm > 0):
        i = math.floor(rej.indice(pos) + 0.005 / max(0.05, rej.periodo(pos)))
        a = rej.tiempo(i)
        return a, rej.tiempo(i + pulsos)
    p = rej.periodo(pos)
    return pos, pos + pulsos * p


def bucle_mitad(rej, a, b):
    ia, ib = rej.indice(a), rej.indice(b)
    largo = max(1 / 32, (ib - ia) / 2)
    return a, rej.tiempo(ia + largo)


def bucle_doble(rej, a, b, maximo=64):
    ia, ib = rej.indice(a), rej.indice(b)
    largo = min(maximo, (ib - ia) * 2)
    return a, rej.tiempo(ia + largo)


def pulsos_de_bucle(rej, a, b):
    return rej.indice(b) - rej.indice(a)


def posicion_desliz(origen_pos, origen_t, ahora, tasa):
    """Modo desliz (roll): dónde estaría la canción si nunca se hubiera hecho el bucle."""
    return origen_pos + (ahora - origen_t) * tasa


# ================================================================ CUE de CDJ

class Cue:
    """El botón CUE como en un CDJ. Devuelve acciones para el plato: ("ir", s), ("pausa", bool)."""

    def __init__(self):
        self.punto = 0.0
        self.previa = False          # sonando porque se mantiene CUE

    def pulsar(self, pos, sonando, rej=None, cuantizar=True):
        if sonando and not self.previa:
            return [("pausa", True), ("ir", self.punto)]
        if not sonando:
            if abs(pos - self.punto) > 0.02:
                nuevo = pos
                if cuantizar and rej is not None and (rej.valida or rej.bpm > 0):
                    nuevo = rej.cercano(pos)
                    if abs(nuevo - pos) > 0.25 * rej.periodo(pos):
                        nuevo = pos               # muy lejos del pulso: se respeta lo que eligió
                self.punto = max(0.0, nuevo)
                acciones = [("ir", self.punto)] if abs(self.punto - pos) > 1e-4 else []
                self.previa = True
                return acciones + [("pausa", False)]
            self.previa = True
            return [("pausa", False)]
        return []

    def soltar(self):
        if not self.previa:
            return []
        self.previa = False
        return [("pausa", True), ("ir", self.punto)]

    def play(self):
        """PLAY mientras se mantiene CUE: la canción sigue al soltar."""
        if self.previa:
            self.previa = False
            return True
        return False


# ================================================================ estado y cadena de filtros

@dataclass
class EstadoPlato:
    eq: dict = field(default_factory=lambda: {"bajo": 0.5, "medio": 0.5, "agudo": 0.5})
    corte: dict = field(default_factory=lambda: {"bajo": False, "medio": False, "agudo": False})
    filtro: float = 0.0
    barrido: float = 0.0             # 0..1 del barrido (efecto), 0 = sin barrido
    eco: bool = False
    division_eco: float = 0.5
    reverb: bool = False
    flanger: bool = False
    compuerta: bool = False
    division_compuerta: float = 0.25
    mezcla_fx: float = 0.6           # perilla seco/mojado de los efectos
    periodo: float = 0.5             # s por pulso de la canción (para los efectos a ritmo)
    ancla: float = 0.0               # un pulso de la rejilla (para la compuerta)
    ganancia: float = 1.0            # fader × crossfader × máster
    techo: float = TECHO
    entrada: float = 1.0             # lo que entra a los efectos y al seco (0 = el eco de salida suena solo)
    voz: bool = True                 # «VOZ» encendida (acapella e instrumental)
    musica: bool = True              # «MÚSICA» encendida
    stems: bool = False              # el archivo trae voz y música separadas (4 canales, ver platos_separar)

    def copia(self):
        return replace(self, eq=dict(self.eq), corte=dict(self.corte))

    def banda(self, nombre):
        return 0.0 if self.corte[nombre] else ganancia_eq(self.eq[nombre])


RAMPA = 0.035                        # s que tarda como mucho un cambio de ganancia de 0 a 1
PASO_RAMPA = round(CUADRO / (RAMPA * SR), 5)
K_RAMPA = round(0.15 * CUADRO / 64, 5)


def suave(objetivo, paso=PASO_RAMPA, k=K_RAMPA):
    """Expresión de `volume` (evaluada en cada cuadro de CUADRO muestras) que se acerca a `objetivo` en
    escalones diminutos: de 0 a 1 en ~35 ms, cada escalón ≤ 1 % (inaudible)."""
    return f"volume+max(-{paso},min({paso},({objetivo:.6f}-volume)*{k}))"


def expr_compuerta(st):
    """Compuerta a ritmo: abre la primera mitad de cada división, con bordes de ~3 ms. `t` es el tiempo de la
    canción dentro de la cadena (la velocidad se aplica después), así que cae siempre sobre la rejilla."""
    p = max(0.02, st.periodo * st.division_compuerta)
    piso = 1.0 - limitar(0.4 + 0.6 * st.mezcla_fx, 0.0, 1.0)
    # 2,7 ms antes: lo que tarda el borde en llegar a la mitad (medido); así la mitad de la rampa cae en el pulso
    return (f"volume+max(-0.2,min(0.2,(if(lt(mod(t-{st.ancla - 0.0027:.5f},{p:.6f}),{p / 2:.6f}),1,{piso:.3f})"
            f"-volume)*0.3))")


def retardos_eco(periodo, division):
    d = max(0.02, periodo * division)
    ms = [round(1000 * d * (k + 1), 2) for k in range(TAPS_ECO) if 1000 * d * (k + 1) < 89000]
    caidas = [round(REALIM_ECO ** (k + 1), 4) for k in range(len(ms))]
    return "|".join(str(x) for x in ms), "|".join(str(x) for x in caidas)


def _vol(nombre, v):
    return f"volume@{nombre}=volume={v:.6f}:eval=frame:precision=float"


def objetivos(st):
    """{filtro: (etiqueta, comando, valor, suavizado)} de todo lo que se puede cambiar al momento."""
    hp, lp, act = frecuencias_filtro(st.filtro)
    w = limitar(st.mezcla_fx, 0.0, 1.0)
    o = {
        "volume@lo": ("pl", "volume", st.banda("bajo"), True),
        "volume@mi": ("pl", "volume", st.banda("medio"), True),
        "volume@hi": ("pl", "volume", st.banda("agudo"), True),
        "highpass@hp": ("pl", "f", hp, False),
        "lowpass@lp": ("pl", "f", lp, False),
        "highpass@hp#m": ("pl", "mix", 1.0 if act and hp > 16 else 0.0, False),
        "lowpass@lp#m": ("pl", "mix", 1.0 if act and lp < 20000 else 0.0, False),
        "highpass@sw": ("pl", "f", 30.0 * (5000.0 / 30.0) ** st.barrido if st.barrido > 0 else 30.0, False),
        "highpass@sw#m": ("pl", "mix", 1.0 if st.barrido > 0 else 0.0, False),
        "volume@seco": ("pl", "volume", 1.0 - (0.5 * w if st.flanger else 0.0), True),
        "volume@fl": ("pl", "volume", w if st.flanger else 0.0, True),
        "volume@ev": ("pl", "volume", 0.35 + 0.65 * w, True),
        "volume@rv": ("pl", "volume", 0.25 + 0.75 * w, True),
        "volume@rs": ("pl", "volume", 1.0 if st.reverb else 0.0, True),
        "volume@gan": ("pg", "volume", st.ganancia, True),
        "alimiter@lim": ("pg", "limit", round(limitar(st.techo, TECHO_MIN, 1.0), 4), False),
    }
    for i, div in enumerate(DIVISIONES_ECO):
        o[f"volume@e{i}"] = ("pl", "volume", 1.0 if st.eco and abs(st.division_eco - div) < 1e-6 else 0.0, True)
    o["volume@gt"] = ("pl", "volume", expr_compuerta(st) if st.compuerta else 1.0, "expr")
    o["volume@ent"] = ("pl", "volume", limitar(float(st.entrada), 0.0, 1.0), True)
    for clave, v in ganancias_voz(st).items():
        o[f"volume@{clave}"] = ("pl", "volume", v, True)
    return o


def ganancias_voz(st):
    """Ganancias de los caminos de «VOZ» y «MÚSICA».

    Con la canción separada (4 canales): vz = la voz, in = la música, cada una entera o en silencio.
    Sin separar (camino rápido): vo = la canción tal cual (las dos encendidas), in = sin voz (se quita el centro
    de la mezcla y los graves quedan enteros), vz = solo voz (el centro en la banda de la voz)."""
    if st.stems:
        return {"vz": 1.0 if st.voz else 0.0, "in": 1.0 if st.musica else 0.0}
    return {"vo": 1.0 if (st.voz and st.musica) else 0.0,
            "in": 1.0 if (st.musica and not st.voz) else 0.0,
            "vz": 1.0 if (st.voz and not st.musica) else 0.0}


CRUCE_KARAOKE = 140                  # Hz: por debajo, todo se queda (bombo y bajo van al centro)
BANDA_VOZ = (180, 7000)              # Hz: el «solo voz» rápido deja el centro en esta banda


def entrada_voz(st):
    """El principio de la cadena: de dónde sale el estéreo que entra al ecualizador."""
    g = ganancias_voz(st)
    if st.stems:
        return (f"asetnsamples=n={CUADRO}:p=0,asplit=2[sv][si];"
                f"[sv]pan=stereo|c0=c0|c1=c1,{_vol('vz', g['vz'])}[xv];"
                f"[si]pan=stereo|c0=c2|c1=c3,{_vol('in', g['in'])}[xi];"
                f"[xv][xi]amix=inputs=2:normalize=0,aformat=sample_fmts=fltp:channel_layouts=stereo,")
    bv_a, bv_b = BANDA_VOZ
    return (f"asetnsamples=n={CUADRO}:p=0,aformat=sample_fmts=fltp:channel_layouts=stereo,asplit=3[so][sk][sc];"
            f"[so]{_vol('vo', g['vo'])}[xo];"
            f"[sk]acrossover=split={CRUCE_KARAOKE}:order=4th[kb][ka];"
            f"[kb]pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1[kbm];"
            f"[ka]pan=stereo|c0=0.7*c0-0.7*c1|c1=0.7*c0-0.7*c1[kas];"
            f"[kbm][kas]amix=inputs=2:normalize=0,{_vol('in', g['in'])}[xk];"
            f"[sc]pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1,highpass=f={bv_a}:p=2,lowpass=f={bv_b}:p=2,"
            f"{_vol('vz', g['vz'])}[xc];"
            f"[xo][xk][xc]amix=inputs=3:normalize=0,")


def _texto(v):
    return f"{v:.6f}" if isinstance(v, float) else str(v)


def grafo_pl(st):
    """La parte del plato antes del fader: ecualizador, filtro, barrido, compuerta y efectos."""
    o = objetivos(st)

    def val(k):
        return o[k][2]
    hp, lp = val("highpass@hp"), val("lowpass@lp")
    gt = o["volume@gt"][2]
    gt_txt = f"'{gt}'" if isinstance(gt, str) else f"{gt:.6f}"
    ecos = []
    for i, div in enumerate(DIVISIONES_ECO):
        ms, caidas = retardos_eco(st.periodo, div)
        ecos.append(f"[fe{i}]{_vol(f'e{i}', val(f'volume@e{i}'))},aecho=0:1:{ms}:{caidas}[eo{i}]")
    vel_fl = limitar(1.0 / max(0.5, st.periodo * 16), 0.1, 10.0)
    g = (entrada_voz(st) +
         f"acrossover=split={CRUCE_BAJO} {CRUCE_ALTO}:order=4th[b0][b1][b2];"
         f"[b0]{_vol('lo', val('volume@lo'))}[q0];[b1]{_vol('mi', val('volume@mi'))}[q1];"
         f"[b2]{_vol('hi', val('volume@hi'))}[q2];"
         f"[q0][q1][q2]amix=inputs=3:normalize=0,"
         f"highpass@hp=f={hp}:t=q:w=0.9:m={val('highpass@hp#m'):.0f},"
         f"lowpass@lp=f={lp}:t=q:w=0.9:m={val('lowpass@lp#m'):.0f},"
         f"highpass@sw=f={val('highpass@sw'):.1f}:t=q:w=1.6:m={val('highpass@sw#m'):.0f},"
         f"volume@gt=volume={gt_txt}:eval=frame:precision=float,"
         f"{_vol('ent', val('volume@ent'))},"
         f"asplit=6[fs][fl][fe0][fe1][fe2][fr];"
         f"[fs]{_vol('seco', val('volume@seco'))}[s0];"
         f"[fl]flanger=delay=1.5:depth=4:regen=-35:width=80:speed={vel_fl:.3f}:shape=triangular,"
         f"{_vol('fl', val('volume@fl'))}[s1];"
         + ";".join(ecos) + ";"
         f"[eo0][eo1][eo2]amix=inputs=3:normalize=0,{_vol('ev', val('volume@ev'))}[s2];"
         f"[fr]{_vol('rs', val('volume@rs'))},{REVERB},{_vol('rv', val('volume@rv'))}[s3];"
         f"[s0][s1][s2][s3]amix=inputs=4:normalize=0:duration=first,"
         f"astats=metadata=1:reset=1:length=0.05:measure_perchannel=none:measure_overall=Peak_level+RMS_level")
    return g


def grafo_pg(st):
    """Lo que va después del fader: ganancia del canal y limitador (y su medidor)."""
    o = objetivos(st)
    return (f"{_vol('gan', o['volume@gan'][2])},"
            f"alimiter@lim=limit={o['alimiter@lim'][2]:.4f}:level=0:attack=2:release=60,"
            f"astats=metadata=1:reset=1:length=0.05:measure_perchannel=none:measure_overall=Peak_level+RMS_level")


def cadena_af(st):
    return f"@pl:lavfi=[{grafo_pl(st)}],@pg:lavfi=[{grafo_pg(st)}]"


def ordenes(antes, despues):
    """Órdenes (etiqueta, comando, argumento, filtro) para pasar de `antes` a `despues` sin rehacer la cadena.
    None si algo de la estructura cambió (el tempo de los efectos): entonces hay que poner la cadena nueva."""
    if antes is not None and (abs(antes.periodo - despues.periodo) > 1e-6 or antes.stems != despues.stems):
        return None
    o0 = objetivos(antes) if antes is not None else {}
    o1 = objetivos(despues)
    salida = []
    for clave, (etq, cmd, v, modo) in o1.items():
        previo = o0.get(clave)
        if previo is not None and previo[2] == v:
            continue
        filtro = clave.split("#")[0]
        if modo is True:
            arg = suave(v)
        elif modo == "expr":
            arg = v if isinstance(v, str) else suave(1.0, 0.1, 0.3)
        else:
            arg = _texto(v)
        salida.append((etq, cmd, arg, filtro))
    return salida
