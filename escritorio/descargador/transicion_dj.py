# -*- coding: utf-8 -*-
"""Transiciones de DJ «finas»: lógica pura (sin mpv ni Qt), probada sin audio.

Lo que hace un DJ al pasar de una canción (A) a la siguiente (B), en números:

* **Dónde**: A empieza a irse en un inicio de frase (`salida_inicio` del análisis v3,
  o la última frase que deja sitio a la mezcla) y B entra en un inicio de compás o de
  frase elegido para que su intro acabe justo cuando acaba la mezcla (`intro_fin`).
* **A tempo y en fase**: B suena al tempo de A (hasta ±8 %, con el tono intacto: mpv
  corrige el tono al cambiar la velocidad) y sus golpes caen sobre los de A: el «uno» de
  un compás de B sobre el «uno» de uno de A. La correspondencia se hace pulso a pulso
  con las rejillas (`rejilla` + `uno`), así que aguanta tramos con el tempo que deriva.
  Con tempos a la mitad o al doble, un pulso de A son dos (o medio) de B.
* **Cómo**: ganancias continuas (nada de escalones) que se escriben como expresiones de
  ffmpeg sobre el tiempo de la propia canción (`t`): el filtro las evalúa en trozos de
  256 muestras (5,8 ms) con el audio que procesa, así que el cambio de graves cae
  exactamente en el compás aunque el sistema de audio vaya 200 ms por detrás. Solo los
  barridos de filtro (frecuencia de un pasa-bajos/pasa-altos) van por `af-command` a
  ~30 Hz, interpolados.
* **Sin saturar**: el cruce de medios y agudos es de igual potencia limitado para que la
  suma de amplitudes no pase de `margen` (1 = nunca suma más que una sola canción); los
  graves tienen un único dueño cada vez (cambio de graves en la frontera de un compás).
* **Al acabar**: B vuelve a su tempo poco a poco (16 compases, en curva de coseno).

El bloque de filtros (`bloque_dj`) va en la cadena de cada motor mientras se mezcla:

    @dj:lavfi=[asetnsamples → graves (pasa-bajos LR4 a 150 Hz, «lo») y resto (señal − graves, «v»)
               → barridos
               lp/hp → envío al eco (aecho a 1, 2, 3 y 4 pulsos) → suma]

y se programa con `af-command dj volume <expresión> volume@v` (y `volume@lo`, `volume@envio`).

Lo usan `dj_vivo.py` (reproducción) y quien quiera alinear dos canciones (platos a mano,
mashups): `Rejilla`, `emparejar_tempo`, `planificar`, `Plan.destino_b`, `Plan.ganancias`,
`curva_fader`, `Enganche`.
"""

import bisect
import math

# ---------------------------------------------------------------- constantes
MAX_ESTIRAR = 0.08          # nunca se estira más de un 8 % (más allá suena raro)
COMPASES_LARGA = 16         # mezcla larga (canciones que encajan)
COMPASES_MEDIA = 8
COMPASES_CORTA = 4
COMPASES_VUELTA = 16        # lo que tarda B en volver a su tempo tras la mezcla
COMPASES_ECO = 1            # el eco «suena» durante un compás tras el corte
PULSOS_ECO_LARGO = 8        # «Eco largo» (plantilla): la cola del eco dura dos compases
CAIDA_ENERGIA = 0.35        # la siguiente es mucho más tranquila: la que sale se cierra con filtro
SEG_PREPARAR = 6.0          # B se abre en pausa estos segundos antes de arrancar
SEG_RAMPA_CORTE = 0.012     # un corte en el compás no es un clic: 12 ms de rampa
CRUCE_HZ = 150              # graves por debajo de esto (cruce Linkwitz-Riley de 4.º orden)
MARGEN_DEFECTO = 1.0        # suma de amplitudes de los dos faders sin saber los picos: nunca más que una sola
MARGEN_SEGURIDAD = 0.85     # con los picos medidos, este colchón (el cruce de graves gira la fase y puede
                            # subir algo los picos del bombo; medido con mpv en test_dj_mpv.py)
MARGEN_MIN = 0.8            # canciones muy subidas de volumen: a mitad de mezcla, como mucho -2 dB
MARGEN_MAX = math.sqrt(2.0)  # igual potencia pura (solo si los picos dejan sitio)
MUESTRAS_BLOQUE = 256       # el filtro evalúa las ganancias cada 256 muestras (5,8 ms a 44,1 kHz)
FRACCION_INICIO = 0.35      # la mezcla nunca empieza antes del 35 % de la canción que sale
ETIQUETA = "dj"
TIPOS = ("graves", "fundido", "filtro", "eco", "corte")


def _f(x):
    """Número para una expresión de ffmpeg: punto decimal y sin notación científica."""
    v = float(x)
    if abs(v) < 1e-9:
        return "0"
    return f"{v:.6f}".rstrip("0").rstrip(".")


def _limitar(v, a, b):
    return a if v < a else b if v > b else v


# ================================================================ la rejilla de pulsos

def _pulsos(an):
    """Pulsos (segundos) de un análisis: su rejilla o, si es viejo, `uno` + tempo."""
    try:
        from .analisis_audio import pulsos
    except ImportError:          # pragma: no cover - fuera del paquete
        from analisis_audio import pulsos
    try:
        return [float(x) for x in pulsos(an or {})]
    except (TypeError, ValueError):
        return []


def analisis_util(an):
    """¿Sirve para mezclar a golpe? (tempo, pulsos suficientes y fase conocida)."""
    if not an or an.get("sin_fase") or an.get("pendiente"):
        return False
    try:
        if float(an.get("bpm") or 0) <= 0:
            return False
    except (TypeError, ValueError):
        return False
    return len(_pulsos(an)) >= 16


class Rejilla:
    """Los pulsos de una canción como una función continua: el pulso «x» (con decimales)
    en el segundo t y al revés. Fuera de los pulsos medidos se sigue con el periodo del
    borde. `j0` es el índice del «uno» (primer tiempo fuerte): un compás empieza en cada
    pulso j con (j − j0) múltiplo de 4."""

    def __init__(self, an):
        self.an = dict(an or {})
        self.t = sorted(_pulsos(an))
        if len(self.t) < 2:
            raise ValueError("la canción no tiene pulsos")
        uno = self.an.get("uno")
        if uno is None:
            uno = self.an.get("fase") or self.t[0]
        uno = float(uno)
        self.j0 = min(range(len(self.t)), key=lambda j: abs(self.t[j] - uno))
        self.p0 = self.t[1] - self.t[0]
        self.p1 = self.t[-1] - self.t[-2]
        try:
            self.duracion = float(self.an.get("duracion") or 0) or self.t[-1] + self.p1
        except (TypeError, ValueError):
            self.duracion = self.t[-1] + self.p1

    # ---- pulso ↔ segundo
    def x_de(self, t):
        T = self.t
        if t <= T[0]:
            return (t - T[0]) / self.p0
        if t >= T[-1]:
            return len(T) - 1 + (t - T[-1]) / self.p1
        i = bisect.bisect_right(T, t) - 1
        return i + (t - T[i]) / (T[i + 1] - T[i])

    def t_de(self, x):
        T = self.t
        n = len(T)
        if x <= 0:
            return T[0] + x * self.p0
        if x >= n - 1:
            return T[-1] + (x - (n - 1)) * self.p1
        i = int(math.floor(x))
        return T[i] + (x - i) * (T[i + 1] - T[i])

    def periodo_en(self, t):
        """Segundos entre pulsos alrededor de t."""
        T = self.t
        if t <= T[0]:
            return self.p0
        if t >= T[-1]:
            return self.p1
        i = bisect.bisect_right(T, t) - 1
        return T[i + 1] - T[i]

    # ---- compases
    def x_compas_hasta(self, t, tol=1e-3):
        """Pulso (entero) del inicio de compás más cercano a t sin pasarse."""
        x = self.x_de(t + tol)
        return self.j0 + 4 * math.floor((x - self.j0) / 4.0)

    def x_compas_desde(self, t, tol=1e-3):
        """Pulso del primer inicio de compás ≥ t."""
        x = self.x_de(t - tol)
        return self.j0 + 4 * math.ceil((x - self.j0) / 4.0)

    def compas_hasta(self, t):
        return self.t_de(self.x_compas_hasta(t))

    def compas_desde(self, t):
        return self.t_de(self.x_compas_desde(t))

    def segundos_compas(self, t):
        return 4.0 * self.periodo_en(t)

    def frases(self):
        """Inicios de frase (segundos) del análisis, o cada 8 compases desde el «uno»."""
        fr = [float(x) for x in (self.an.get("frases") or []) if x is not None]
        if fr:
            return sorted(fr)
        salida, x = [], float(self.j0)
        while self.t_de(x) < self.duracion:
            salida.append(self.t_de(x))
            x += 32
        return salida


# ================================================================ tempo

def emparejar_tempo(rA, tA, rB, tB, maximo=MAX_ESTIRAR):
    """(f, k) para que B vaya al paso de A alrededor de tA (en A) y tB (en B):

    * f: factor de velocidad de B respecto de la de A (B suena a velocidad_A · f);
    * k: pulsos de B por cada pulso de A (1, o 2 / 0,5 con tempos al doble o a la mitad).

    None si haría falta estirar más de `maximo`."""
    pA, pB = rA.periodo_en(tA), rB.periodo_en(tB)
    if pA <= 0 or pB <= 0:
        return None
    mejor = None
    for k in (1.0, 2.0, 0.5):
        f = k * pB / pA
        if mejor is None or abs(f - 1) < abs(mejor[0] - 1):
            mejor = (f, k)
    if abs(mejor[0] - 1) <= maximo + 1e-9:
        return mejor
    return None


# ================================================================ qué transición

def _energia(an):
    try:
        return _limitar(float((an or {}).get("energia")), 0.0, 1.0)
    except (TypeError, ValueError):
        return 0.5


def elegir_transicion(anA, anB):
    """El estilo de la unión A→B según lo que encajan (tempo, tono Camelot, energía y
    las partes de cada canción). {"tipo", "compases", "tempo", "curva", "motivo"}.

    * encajan en tempo y tono → mezcla larga con cambio de graves (16 compases; 8 si el
      tono solo «ajusta», la energía salta mucho o no hay intro/outro que dé para más);
    * el tono choca → 4 compases con filtro (tapa el choque armónico);
    * el tempo choca (más de un 8 %) → eco de salida sobre el compás y B entra seca;
    * la siguiente es mucho más tranquila (la energía cae más de 0,35) → 8 compases con filtro: la
      que sale se cierra poco a poco y la bajada no suena a golpe (un cambio de graves la delata);
    * sin pulso en alguna → un fundido sencillo."""
    from . import mezcla_dj
    comp = mezcla_dj.compatibilidad(anA, anB)
    if not (analisis_util(anA) and analisis_util(anB)):
        return {"tipo": "fundido", "compases": COMPASES_CORTA, "tempo": False, "curva": "suave",
                "motivo": "sin pulso medido"}
    if comp["tempo"] not in ("encaja", "ajusta"):
        return {"tipo": "eco", "compases": COMPASES_ECO, "tempo": False, "curva": "corte",
                "motivo": "los tempos no encajan: eco de salida y entrada en el compás"}
    if comp["nivel_tono"] == "choca":
        return {"tipo": "filtro", "compases": COMPASES_CORTA, "tempo": True, "curva": "suave",
                "motivo": "los tonos chocan: mezcla corta con filtro"}
    if _energia(anA) - _energia(anB) > CAIDA_ENERGIA:
        return {"tipo": "filtro", "compases": COMPASES_MEDIA, "tempo": True, "curva": "suave",
                "motivo": "la siguiente es mucho más tranquila: la que suena se cierra con filtro"}
    compases = COMPASES_LARGA
    motivos = []
    if comp["nivel_tono"] == "ajusta":
        compases = COMPASES_MEDIA
        motivos.append("tono cercano")
    if abs(_energia(anB) - _energia(anA)) > 0.35:
        compases = min(compases, COMPASES_MEDIA)
        motivos.append("salto de energía")
    # lo que dan de sí la salida de A y la intro de B
    try:
        rA, rB = Rejilla(anA), Rejilla(anB)
        sal = anA.get("salida_inicio")
        fin = float(anA.get("fin_musica") or rA.duracion)
        if sal is not None:
            outro = (fin - float(sal)) / rA.segundos_compas(float(sal))
            if outro < compases - 0.5 and outro >= COMPASES_CORTA:
                compases = COMPASES_MEDIA if outro >= COMPASES_MEDIA - 0.5 else COMPASES_CORTA
                motivos.append("salida corta")
        intro = anB.get("intro_fin")
        if intro is not None:
            ini = rB.t_de(rB.j0)
            bars = (float(intro) - ini) / rB.segundos_compas(float(intro))
            if bars < COMPASES_MEDIA - 0.5:
                compases = min(compases, COMPASES_MEDIA)
                motivos.append("intro corta")
    except ValueError:
        pass
    return {"tipo": "graves", "compases": compases, "tempo": True, "curva": "suave",
            "motivo": "encajan: mezcla larga con cambio de graves" + (
                f" ({', '.join(motivos)})" if motivos else "")}


# ================================================================ las curvas

def curva_fader(curva, u):
    """(ganancia de la que sale, de la que entra) sin margen, para el avance u (0..1)."""
    u = _limitar(u, 0.0, 1.0)
    if curva == "lineal":
        return 1.0 - u, u
    if curva == "corte":
        return (_limitar(1.0 - (u - 0.5) / 0.15, 0.0, 1.0), _limitar((u - 0.45) / 0.15, 0.0, 1.0))
    return math.cos(u * math.pi / 2), math.sin(u * math.pi / 2)


def _expr_fader(curva, lado, U):
    """Lo mismo que `curva_fader` como expresión de ffmpeg sobre la expresión U."""
    if curva == "lineal":
        return f"(1-{U})" if lado == "a" else f"({U})"
    if curva == "corte":
        if lado == "a":
            return f"clip(1-(({U})-0.5)/0.15,0,1)"
        return f"clip((({U})-0.45)/0.15,0,1)"
    return f"cos(PI/2*{U})" if lado == "a" else f"sin(PI/2*{U})"


def margen_de_picos(pico_a=None, pico_b=None):
    """Cuánto pueden sumar los dos faders sin saturar, según los picos (dBFS) de las dos
    canciones tal como suenan. Sin datos, `MARGEN_DEFECTO`."""
    picos = [p for p in (pico_a, pico_b) if p is not None]
    if len(picos) < 2:
        return MARGEN_DEFECTO
    try:
        peor = max(float(p) for p in picos)
    except (TypeError, ValueError):
        return MARGEN_DEFECTO
    return _limitar(10 ** (-peor / 20.0) * MARGEN_SEGURIDAD, MARGEN_MIN, MARGEN_MAX)


# ================================================================ el plan

class Plan:
    """Una transición A→B ya decidida. Todos los tiempos son segundos de la propia
    canción (de A con `tA…`, de B con `tB…`). Ver `planificar`."""

    def __init__(self, **kw):
        self.__dict__.update(kw)

    def __repr__(self):  # pragma: no cover - ayuda al depurar
        return (f"Plan({self.tipo}, {self.compases} compases, A {self.tA0:.2f}→{self.tA1:.2f}, "
                f"B {self.tB0:.2f}, f={self.f:.4f}, k={self.k})")

    # ---- dónde debe ir B
    def destino_b(self, posA):
        """Segundo de B que debe sonar cuando A suena en `posA`."""
        if self.a_golpe:
            xA = self.rA.x_de(posA)
            return self.rB.t_de(self.xB0 + self.k * (xA - self.xA0))
        return self.tB0 + (posA - self.tA0) * self.f

    def velocidad_b(self, posA, vel_a):
        """Velocidad nominal de B (sin corrección de fase) con A en `posA` a `vel_a`."""
        if not self.a_golpe:
            return vel_a * self.f
        d = 0.05
        return vel_a * (self.destino_b(posA + d) - self.destino_b(posA)) / d

    def avance(self, posA):
        """De 0 (empieza la mezcla) a 1 (acaba), según dónde va A."""
        if self.tA1 <= self.tA0:
            return 1.0 if posA >= self.tA0 else 0.0
        return _limitar((posA - self.tA0) / (self.tA1 - self.tA0), 0.0, 1.0)

    def vuelta(self, posB):
        """Factor de velocidad de B (sobre la del usuario) después de la mezcla: de f a 1
        en `COMPASES_VUELTA` compases, en curva de coseno. 1 si no se estiró."""
        if abs(self.f - 1.0) < 1e-6 or not self.estira:
            return 1.0
        w = _limitar((posB - self.tB1) / max(1e-3, self.seg_vuelta), 0.0, 1.0)
        return self.f + (1.0 - self.f) * (1 - math.cos(math.pi * w)) / 2

    @property
    def fin_vuelta_b(self):
        return self.tB1 + (self.seg_vuelta if self.estira else 0.0)

    # ---- las ganancias (la verdad está aquí; las expresiones se comprueban contra esto)
    def _u(self, lado, t):
        t0, t1 = (self.tA0, self.tA1) if lado == "a" else (self.tB0, self.tB1)
        if t1 <= t0:
            return 1.0 if t >= t0 else 0.0
        return _limitar((t - t0) / (t1 - t0), 0.0, 1.0)

    def _m(self, u):
        """El margen en el avance u: si es menor que 1 se llega a él poco a poco (sin escalón al
        empezar ni al acabar la mezcla, donde suena una sola)."""
        if self.margen >= 1.0:
            return self.margen
        return 1.0 - (1.0 - self.margen) * math.sin(math.pi * u)

    def _h(self, u):
        a, b = curva_fader(self.curva, u)
        s = a + b
        m = self._m(u)
        return 1.0 if s <= m else m / s

    def ganancias(self, lado, t):
        """{"v": resto, "lo": graves, "envio": al eco} de A («a») o B («b») en el segundo t
        de esa canción. Es lo que evalúa ffmpeg con `expresiones`."""
        tipo = self.tipo
        r = SEG_RAMPA_CORTE
        if tipo in ("corte", "eco"):
            tc = self.tA0 if lado == "a" else self.tB0
            if lado == "a":
                v = _limitar((tc - t) / r, 0.0, 1.0)
                envio = 0.0
                if tipo == "eco":
                    pe = self.pulso_a * (2 if getattr(self, "eco_largo", False) else 1)
                    envio = _limitar((t - (tc - pe)) / pe, 0.0, 1.0) * _limitar((tc + r - t) / r, 0.0, 1.0)
                return {"v": v, "lo": v, "envio": envio}
            v = _limitar((t - tc) / r, 0.0, 1.0)
            return {"v": v, "lo": v, "envio": 0.0}
        u = self._u(lado, t)
        a, b = curva_fader(self.curva, u)
        h = self._h(u)
        v = (a if lado == "a" else b) * h
        if tipo == "fundido":
            lo = v
        else:
            sw0, sw1 = (self.tA_g0, self.tA_g1) if lado == "a" else (self.tB_g0, self.tB_g1)
            if lado == "a":
                lo = _limitar((sw1 - t) / (sw1 - sw0), 0.0, 1.0) * h
            else:
                lo = _limitar((t - sw0) / (sw1 - sw0), 0.0, 1.0) * h
        return {"v": v, "lo": lo, "envio": 0.0}

    def expresiones(self, lado):
        """Las mismas ganancias como expresiones de ffmpeg sobre `t` (segundos de la canción)."""
        tipo = self.tipo
        r = _f(SEG_RAMPA_CORTE)
        if tipo in ("corte", "eco"):
            tc = _f(self.tA0 if lado == "a" else self.tB0)
            if lado == "a":
                v = f"clip(({tc}-t)/{r},0,1)"
                envio = "0"
                if tipo == "eco":
                    pe = _f(self.pulso_a * (2 if getattr(self, "eco_largo", False) else 1))
                    envio = f"clip((t-({tc}-{pe}))/{pe},0,1)*clip(({tc}+{r}-t)/{r},0,1)"
                return {"v": v, "lo": v, "envio": envio}
            v = f"clip((t-{tc})/{r},0,1)"
            return {"v": v, "lo": v, "envio": "0"}
        t0, t1 = (self.tA0, self.tA1) if lado == "a" else (self.tB0, self.tB1)
        if t1 <= t0:
            U = f"gte(t,{_f(t0)})"
        else:
            U = f"clip((t-{_f(t0)})/{_f(t1 - t0)},0,1)"
        fa, fb = _expr_fader(self.curva, "a", U), _expr_fader(self.curva, "b", U)
        m = _f(self.margen) if self.margen >= 1.0 else f"(1-{_f(1.0 - self.margen)}*sin(PI*{U}))"
        h = f"min(1,{m}/max(1e-6,{fa}+{fb}))"
        v = f"{fa if lado == 'a' else fb}*{h}"
        if tipo == "fundido":
            lo = v
        else:
            sw0, sw1 = (self.tA_g0, self.tA_g1) if lado == "a" else (self.tB_g0, self.tB_g1)
            d = _f(sw1 - sw0)
            if lado == "a":
                lo = f"clip(({_f(sw1)}-t)/{d},0,1)*{h}"
            else:
                lo = f"clip((t-{_f(sw0)})/{d},0,1)*{h}"
        return {"v": v, "lo": lo, "envio": "0"}

    def barridos(self, lado, t):
        """Filtros que se barren (solo en «filtro»): {"lp": (mezcla, Hz), "hp": (mezcla, Hz)};
        mezcla 0 = filtro apagado (sonido intacto)."""
        apagado = {"lp": (0.0, 20000.0), "hp": (0.0, 20.0)}
        if self.tipo != "filtro":
            return apagado
        u = self._u(lado, t)
        if lado == "a":
            if u <= 0.2:
                return apagado
            w = (u - 0.2) / 0.8
            return {"lp": (1.0, 20000.0 * (250.0 / 20000.0) ** w), "hp": (0.0, 20.0)}
        if u >= 0.75:
            return apagado
        w = u / 0.75
        return {"lp": (0.0, 20000.0), "hp": (1.0, 1500.0 * (20.0 / 1500.0) ** w)}

    def resumen(self):
        """Lo que se puede contar de esta unión (para avisos y la interfaz)."""
        nombres = {"graves": "mezcla con cambio de graves", "fundido": "fundido",
                   "filtro": "mezcla con filtro", "eco": "eco de salida", "corte": "corte en el compás"}
        texto = nombres.get(self.tipo, self.tipo)
        if self.tipo == "eco" and getattr(self, "eco_largo", False):
            texto = "eco largo de salida"
        if self.compases and self.tipo not in ("corte", "eco"):
            texto += f" de {self.compases} compases"
        if self.estira and abs(self.f - 1) > 0.001:
            texto += f", a tempo ({(self.f - 1) * 100:+.1f} %)"
        return texto


def _primer_compas(r, desde):
    """Pulso del primer inicio de compás en o después de `desde` (≥ 0)."""
    x = r.x_compas_desde(max(0.0, desde))
    while r.t_de(x) < -1e-6:
        x += 4
    return x


def planificar(anA, anB, paso=None, fin_a=None, entrada_b=None, desde=0.0, margen=None,
               automatico=None):
    """El plan de la unión A→B, o None si no se puede hacer a golpe (falta el pulso de
    alguna o no queda sitio en A después de `desde`).

    * paso: el del Mezclador (tipo, curva, tempo, entra, dur): manda lo que eligió el
      usuario. Sin paso, el estilo lo decide `elegir_transicion` (o `automatico`, un
      dict como el que devuelve).
    * fin_a: segundo en que acaba la música de A (por defecto su `fin_musica`).
    * entrada_b: lo más pronto que puede entrar B (su punto de entrada elegido o donde
      empieza su música); se lleva al compás siguiente.
    * desde: segundo de A a partir del cual hay tiempo de preparar B.
    * margen: suma máxima de los dos faders (ver `margen_de_picos`)."""
    if not (analisis_util(anA) and analisis_util(anB)):
        return None
    rA, rB = Rejilla(anA), Rejilla(anB)
    fin = float(fin_a if fin_a is not None else (anA.get("fin_musica") or rA.duracion))
    dur_a = rA.duracion
    estilo = None
    if paso:
        tipo = paso.get("tipo") if paso.get("tipo") in TIPOS else ("graves" if paso.get("graves") else "fundido")
        curva = paso.get("curva") or "suave"
        quiere_tempo = bool(paso.get("tempo"))
    else:
        estilo = automatico or elegir_transicion(anA, anB)
        tipo, curva, quiere_tempo = estilo["tipo"], estilo["curva"], bool(estilo["tempo"])
    barA = rA.segundos_compas(fin)
    if tipo == "corte":
        compases = 0
    elif tipo == "eco":
        compases = COMPASES_ECO
    elif paso and paso.get("compases"):
        compases = max(1, min(32, int(paso["compases"])))      # plantilla o cambio grabado: en compases
    elif paso:
        compases = max(1, int(round(float(paso.get("dur") or 8) / barA)))
    else:
        compases = int(estilo["compases"])
    desde = float(desde or 0.0)

    # ---- dónde empieza la mezcla en A (tA0: siempre en un inicio de compás)
    def cabe(x0, n, auto):
        """¿Cabe la mezcla de n compases que empieza en el pulso x0 de A? (después de
        `desde`, no demasiado pronto en la canción y acabando con su música)."""
        t0 = rA.t_de(x0)
        if t0 < desde + 0.3:
            return False
        if auto and t0 < dur_a * FRACCION_INICIO:
            return False
        largo = n if tipo not in ("corte", "eco") else 0
        return rA.t_de(x0 + 4 * largo) <= fin + 0.25 * barA

    elegido = None
    if paso:
        # (si la mezcla pedida no cabe en lo que queda, se prueba con la mitad de compases)
        while elegido is None:
            largo = compases if tipo not in ("corte", "eco") else 0
            objetivo = fin - max(float(paso.get("entra") or 8), largo * barA)
            x = rA.x_compas_hasta(objetivo)
            # una frase cerca (±2 compases) manda sobre el compás
            cerca = [xf for xf in (rA.x_compas_hasta(fr) for fr in rA.frases())
                     if abs(xf - x) <= 8 and cabe(xf, compases, False)]
            if cerca:
                x = min(cerca, key=lambda xf: (abs(xf - x), xf))
            while not cabe(x, compases, False) and rA.t_de(x) < fin:
                x += 4
            if cabe(x, compases, False):
                elegido = (x, compases)
            elif compases > 1 and tipo not in ("corte", "eco"):
                compases //= 2
            else:
                break
    else:
        n = compases
        while n >= (1 if tipo in ("corte", "eco") else COMPASES_CORTA) and elegido is None:
            candidatos = []
            sal = anA.get("salida_inicio")
            if sal is not None:
                candidatos.append(rA.x_compas_hasta(float(sal)))
            candidatos += sorted({rA.x_compas_hasta(fr) for fr in rA.frases()}, reverse=True)
            for x in candidatos:
                if cabe(x, n, True):
                    elegido = (x, n)
                    break
            if elegido is None:
                largo = n if tipo not in ("corte", "eco") else 1
                x = rA.x_compas_hasta(fin - largo * barA)
                if cabe(x, n, True):
                    elegido = (x, n)
            if elegido is None:
                n //= 2
    if elegido is None:
        return None
    xA0, compases = elegido
    tA0 = rA.t_de(xA0)

    # ---- tempo y correspondencia de pulsos
    durB = rB.duracion
    primer = _primer_compas(rB, float(entrada_b) if entrada_b is not None
                            else float(anB.get("inicio_musica") or 0.0) - 0.05)
    par = emparejar_tempo(rA, tA0, rB, rB.t_de(primer))
    a_golpe = par is not None
    estira = bool(quiere_tempo and par is not None)
    if not estira and tipo not in ("corte", "eco") and par is not None and abs(par[0] - 1) > 0.01:
        # sin estirar, dos tempos distintos se desfasan: solo se alinea el arranque
        a_golpe = False
    if not estira and par is not None and abs(par[0] - 1) > 0.01:
        f, k = 1.0, par[1]
    elif par is not None:
        f, k = par
    else:
        f, k = 1.0, 1.0
    if tipo in ("corte", "eco") and not estira:
        a_golpe = False                  # sin solape largo: basta con clavar el arranque

    # ---- dónde entra B (tB0, en un inicio de compás)
    if entrada_b is not None or paso or tipo in ("corte", "eco"):
        xB0 = primer
    else:
        xB0 = primer
        intro = anB.get("intro_fin")
        if intro is not None and float(intro) <= durB * 0.45:
            xi = rB.x_compas_hasta(float(intro))
            cand = xi - 4 * compases * k
            cand = rB.j0 + 4 * round((cand - rB.j0) / 4.0)
            if cand >= primer:
                xB0 = cand
    tB0 = rB.t_de(xB0)

    plan = Plan(tipo=tipo, curva=curva, compases=compases, rA=rA, rB=rB, xA0=float(xA0),
                xB0=float(xB0), tA0=tA0, tB0=tB0, f=f, k=k, a_golpe=a_golpe, estira=estira,
                margen=float(margen if margen is not None else MARGEN_DEFECTO),
                pulso_a=rA.periodo_en(tA0), fin_a=fin, motivo=(estilo or {}).get("motivo", "paso del set"),
                eco_largo=bool(tipo == "eco" and (paso or {}).get("eco_largo")),
                plantilla=str((paso or {}).get("plantilla") or ""))
    # ---- fin de la mezcla y cambio de graves
    largo = compases if tipo not in ("corte", "eco") else 0
    plan.tA1 = rA.t_de(xA0 + 4 * largo)
    plan.tB1 = plan.destino_b(plan.tA1) if largo else tB0
    if a_golpe:
        plan.tB1 = rB.t_de(xB0 + 4 * largo * k)
    mitad = 4 * (compases // 2) if compases >= 2 else 2
    xsw = xA0 + mitad
    plan.tA_g0, plan.tA_g1 = rA.t_de(xsw - 0.45), rA.t_de(xsw - 0.05)
    plan.tB_g0, plan.tB_g1 = plan.destino_b(plan.tA_g0), plan.destino_b(plan.tA_g1)
    if plan.tB_g1 <= plan.tB_g0:
        plan.tB_g1 = plan.tB_g0 + 0.01
    if tipo == "eco":
        # el eco se apaga en 4 pulsos (8 el largo)
        plan.fin_sale = tA0 + (PULSOS_ECO_LARGO if plan.eco_largo else 4) * plan.pulso_a + 0.3
    elif tipo == "corte":
        plan.fin_sale = tA0 + 0.1
    else:
        plan.fin_sale = plan.tA1
    # ---- la entrada en silencio (un compás antes, para engancharse antes de oírse)
    xl = xA0 - 4
    while xl < xA0 and rA.t_de(xl) < desde:
        xl += 1
    plan.tA_lead = rA.t_de(xl)
    if plan.destino_b(plan.tA_lead) < 0:
        # B empieza enseguida: se engancha desde su segundo 0 (lo que dé de sí)
        lo, hi = plan.tA_lead, tA0
        for _ in range(40):
            medio = (lo + hi) / 2
            if plan.destino_b(medio) < 0:
                lo = medio
            else:
                hi = medio
        plan.tA_lead = hi
    plan.tB_lead = max(0.0, plan.destino_b(plan.tA_lead))
    plan.tA_preparar = max(float(desde), plan.tA_lead - SEG_PREPARAR)
    plan.seg_vuelta = COMPASES_VUELTA * rB.segundos_compas(plan.tB1)
    # si B tiene su propia salida pronto, la vuelta acaba antes de que haya que preparar la siguiente
    # mezcla (como poco 4 compases)
    salida_b = float(anB.get("salida_inicio") or 0.0)
    if salida_b > plan.tB1:
        hueco = salida_b - plan.tB1 - SEG_PREPARAR - 2.0
        plan.seg_vuelta = _limitar(hueco, COMPASES_CORTA * rB.segundos_compas(plan.tB1), plan.seg_vuelta)
    return plan


# ================================================================ el bloque de filtros

def _q(expr):
    """Una expresión entre comillas simples para el grafo de lavfi (lleva comas)."""
    return "'" + str(expr).replace("'", "") + "'"


def ecos_ms(bpm):
    """Retardos (ms) del eco: 1, 2, 3 y 4 pulsos de la canción (o 500 ms si no se sabe)."""
    try:
        p = 60000.0 / float(bpm) if bpm and float(bpm) > 0 else 500.0
    except (TypeError, ValueError):
        p = 500.0
    p = _limitar(p, 250.0, 1000.0)
    return [round(p * i, 1) for i in (1, 2, 3, 4)]


def bloque_dj(expr=None, bpm=None, barrido=None, eco_largo=False):
    """La entrada `@dj` de la cadena de mpv. `expr`: {"v", "lo", "envio"} (por defecto,
    neutras: suena igual que sin el bloque). `barrido`: {"lp": (m, f), "hp": (m, f)}.
    `eco_largo`: los ecos caen más despacio (la cola suena unos dos compases)."""
    e = {"v": "1", "lo": "1", "envio": "0"}
    e.update({k: v for k, v in (expr or {}).items() if v is not None})
    b = {"lp": (0.0, 20000.0), "hp": (0.0, 20.0)}
    b.update(barrido or {})
    d = "|".join(str(x) for x in ecos_ms(bpm))
    caidas = "0.62|0.48|0.36|0.27" if eco_largo else "0.5|0.32|0.2|0.12"
    c = CRUCE_HZ
    # Cruce Linkwitz-Riley: graves y resto suman plano (solo con un giro de fase, que puede subir
    # un poco los picos del bombo: por eso el bloque va ANTES del limitador de la canción, ver
    # `con_bloque`). Probado: «señal menos graves» como resto no sirve (deja pasar los graves).
    return ("@" + ETIQUETA + ":lavfi=["
            f"asetnsamples=n={MUESTRAS_BLOQUE}:p=0,asplit=2[dja][djb];"
            f"[dja]lowpass=f={c}:p=2,lowpass=f={c}:p=2,volume@lo=volume={_q(e['lo'])}:eval=frame[djl];"
            f"[djb]highpass=f={c}:p=2,highpass=f={c}:p=2,volume@v=volume={_q(e['v'])}:eval=frame[djh];"
            "[djl][djh]amix=inputs=2:normalize=0:duration=first,"
            f"lowpass@lp=f={_f(b['lp'][1])}:p=2:m={_f(b['lp'][0])},"
            f"highpass@hp=f={_f(b['hp'][1])}:p=2:m={_f(b['hp'][0])},"
            "asplit=2[djs][djd];"
            f"[djs]volume@envio=volume={_q(e['envio'])}:eval=frame,aecho=0:1:{d}:{caidas}[dje];"
            "[djd][dje]amix=inputs=2:normalize=0:duration=first]")


def con_bloque(cadena, bloque, limitador=None):
    """La cadena de filtros de una canción con el bloque DJ detrás de todo lo suyo (ganancia,
    ecualizador...) pero ANTES de su limitador de picos (`limitador`: el texto con que acaba su
    `lavfi=[...]`), que así sigue siendo lo último: nada de lo que hace el bloque pasa del techo."""
    if not bloque:
        return cadena or ""
    if not cadena:
        return bloque
    if limitador:
        solo = f"lavfi=[{limitador}]"
        if cadena.endswith("," + solo) or cadena == solo:
            previo = cadena[:-len(solo)].rstrip(",")
            return f"{previo},{bloque},{solo}" if previo else f"{bloque},{solo}"
        cola = f",{limitador}]"
        if cadena.endswith(cola):
            return f"{cadena[:-len(cola)]}],{bloque},{solo}"
    return f"{cadena},{bloque}"


# El que estira el tempo de la que entra sin cambiar el tono. mpv usa scaletempo2 si no se le da
# otro, pero ese corre los golpes hasta ±20 ms al estirar (medido); rubberband los deja a ±2 ms.
# Va al final de la cadena (si este mpv no lo trae, el motor lo quita y estira con el suyo).
ESTIRADOR = "@djr:rubberband"


def con_estirador(cadena):
    if ESTIRADOR in (cadena or ""):
        return cadena
    return f"{cadena},{ESTIRADOR}" if cadena else ESTIRADOR


def ordenes_expresiones(expr):
    """[(comando, valor, objetivo)] de `af-command` para poner unas ganancias."""
    salida = []
    for clave, objetivo in (("v", "volume@v"), ("lo", "volume@lo"), ("envio", "volume@envio")):
        if expr.get(clave) is not None:
            salida.append(("volume", str(expr[clave]), objetivo))
    return salida


def ordenes_barrido(barrido):
    salida = []
    for clave in ("lp", "hp"):
        if clave in barrido:
            m, f = barrido[clave]
            objetivo = "lowpass@lp" if clave == "lp" else "highpass@hp"
            salida.append(("f", _f(round(f, 1)), objetivo))
            salida.append(("m", _f(m), objetivo))
    return salida


NEUTRAS = {"v": "1", "lo": "1", "envio": "0"}


# ================================================================ el enganche de fase

class Enganche:
    """Mantiene a B en fase con A: compara dónde va B con dónde debería ir y corrige con
    la velocidad (como el DJ que toca el plato), o con un salto si está muy lejos.

    `paso(error, vel_nominal, audible, ahora)`, con `error` en segundos de reloj (> 0: B
    va adelantada), devuelve ("buscar", None) para saltar, ("velocidad", v) o None."""

    def __init__(self, ganancia=1.5, max_silencio=0.03, max_audible=0.012,
                 buscar_silencio=0.05, buscar_audible=0.25, alfa=0.4, espera=0.35):
        self.ganancia = ganancia
        self.max_silencio = max_silencio
        self.max_audible = max_audible
        self.buscar_silencio = buscar_silencio
        self.buscar_audible = buscar_audible
        self.alfa = alfa
        self.espera = espera
        self.filtrado = None
        self.quieto_hasta = -1.0
        self.ultima_vel = None
        self.saltos = 0

    def reiniciar(self, ahora=0.0):
        self.filtrado = None
        self.quieto_hasta = ahora + self.espera
        self.ultima_vel = None

    def paso(self, error, vel_nominal, audible, ahora):
        if ahora < self.quieto_hasta:
            return None
        if self.filtrado is None:
            self.filtrado = error
        else:
            self.filtrado += self.alfa * (error - self.filtrado)
        e = self.filtrado
        umbral = self.buscar_audible if audible else self.buscar_silencio
        if abs(error) > umbral and abs(e) > umbral * 0.6:
            self.saltos += 1
            self.reiniciar(ahora)
            return ("buscar", None)
        tope = self.max_audible if audible else self.max_silencio
        ajuste = _limitar(self.ganancia * e, -tope, tope)
        v = vel_nominal * (1.0 - ajuste)
        if self.ultima_vel is not None and abs(v - self.ultima_vel) < 0.0004 * vel_nominal:
            return None
        self.ultima_vel = v
        return ("velocidad", v)


# ================================================================ la cola como un DJ

def ordenar_cola(analisis_ancla, pistas, analisis, clave=None):
    """Reordena `pistas` (lo que sigue, sin lo fijado por el usuario) para que cada unión
    encaje, empezando por la canción que suena (`analisis_ancla`). Las que no tienen
    tempo medido quedan al final en su orden. Es la búsqueda del Mezclador (haz + pulido,
    `mezcla_dj.orden_optimo`) sobre el costo de unión (tempo, tono y energía sin saltos),
    con la primera unión desde lo que suena y sin el mismo artista seguido. Sin arco de
    energía: la sesión ya está en marcha. Determinista."""
    from . import mezcla_dj
    clave = clave or mezcla_dj._clave_de

    def an(p):
        return analisis.get(clave(p)) or {}
    con = [p for p in pistas if mezcla_dj._bpm(an(p)) > 0]
    sin = [p for p in pistas if mezcla_dj._bpm(an(p)) <= 0]
    ancla = analisis_ancla if analisis_ancla and mezcla_dj._bpm(analisis_ancla) > 0 else None
    if len(con) < 2 and not (con and ancla):
        return list(pistas)
    artistas = [mezcla_dj._artista(p) for p in con]
    orden = mezcla_dj.orden_optimo([an(p) for p in con], ancla=ancla,
                                   artistas=artistas if any(artistas) else None, arco=False)
    return [con[i] for i in orden] + sin
