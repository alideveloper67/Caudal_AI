# -*- coding: utf-8 -*-
"""Banco de pruebas de audio del DJ: canciones sintéticas y el `Reproductor` de verdad con libmpv.

* `cancion_dj(...)`: bombo en cada pulso, bajo a contratiempo, charles, acordes en el cuerpo y una
  «marca» (pitido corto) en cada «uno».
* `BancoMpv`: los motores suenan por la salida nula de mpv CON RELOJ (`ao=null`, consume a ritmo
  real, como una tarjeta, sin que se oiga nada) y cada motor lleva al final de su cadena una
  «sonda» que no toca el sonido: escribe a un archivo, cada 128 muestras, el pico y el nivel de la
  banda de la marca, de los graves (< 150 Hz) y de la señal entera, con el segundo de la canción
  de ese trozo. Un hilo lee además, cada 2 ms, en qué segundo suena cada motor (`audio-pts`):
  con eso cada trozo medido tiene su instante de reloj y los dos motores quedan en un mismo eje.
* `salida_cruda(...)`: mpv sin reloj escribiendo a archivo (para medir el estirador contra lo
  ideal, muestra a muestra).

Lo usa `test_dj_mpv.py`."""

import glob
import os
import re
import subprocess
import threading
import time

import numpy as np

SR = 44100
MARCA_HZ = 3000.0
TROZO = 128


# ================================================================ canciones

def _pegar(x, golpe, t):
    i = int(round(t * SR))
    if i < 0 or i >= len(x):
        return
    j = min(len(x), i + len(golpe))
    x[i:j] += golpe[:j - i]


def _bombo(fuerza=0.55):
    n = int(0.16 * SR)
    t = np.arange(n) / SR
    f = 48 + 100 * np.exp(-t / 0.025)
    return fuerza * np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.07)


def _charles(fuerza=0.06, semilla=1):
    rnd = np.random.RandomState(semilla)
    n = int(0.04 * SR)
    t = np.arange(n) / SR
    r = np.diff(np.concatenate([[0.0], rnd.uniform(-1, 1, n)]))
    return fuerza * r * np.exp(-t / 0.01)


def _tono(f, seg, amp):
    n = int(seg * SR)
    t = np.arange(n) / SR
    env = np.minimum(1.0, t / 0.003) * np.minimum(1.0, (seg - t) / 0.005)
    return amp * np.sin(2 * np.pi * f * t) * np.clip(env, 0, 1)


def cancion_dj(bpm, uno, marca_hz=MARCA_HZ, intro=8, cuerpo=16, salida=8, tonica=9, pico=0.89):
    """(audio mono float32, {"uno", "periodo", "inicios": {parte: segundo}, "fin"}). El bajo suena en
    toda la canción (así el cambio de graves de la mezcla se puede medir); los acordes, solo en el cuerpo."""
    p = 60.0 / bpm
    compas = 4 * p
    total = uno + compas * (intro + cuerpo + salida) + 1.5
    x = np.zeros(int(total * SR))
    bombo, charles = _bombo(), _charles()
    palmada = _charles(0.25, semilla=7) * np.hanning(int(0.04 * SR))
    marca = _tono(marca_hz, 0.03, 0.12)
    nota_bajo = 440.0 * 2 ** ((tonica + 12 * 2 - 69 + 12) / 12.0)     # tónica en la octava 2 (~55 Hz)
    acordes = [(tonica, (0, 3, 7)), ((tonica + 5) % 12, (0, 3, 7)), ((tonica + 7) % 12, (0, 4, 7)), (tonica, (0, 3, 7))]
    inicios = {}
    t = uno
    k = 0
    for parte, n in (("intro", intro), ("cuerpo", cuerpo), ("salida", salida)):
        inicios[parte] = t
        for _c in range(n):
            if parte == "cuerpo":
                ton, tipo = acordes[k % 4]
                for i in tipo:
                    f = 440.0 * 2 ** ((ton + 60 + i - 69) / 12.0)
                    _pegar(x, _tono(f, compas * 0.95, 0.05), t)
            for q in range(4):
                tq = t + q * p
                _pegar(x, bombo * (1.0 if parte == "cuerpo" else 0.8), tq)
                _pegar(x, charles, tq + p / 2)
                if q == 0:
                    _pegar(x, marca, tq)
                if parte == "cuerpo":
                    if q in (1, 3):
                        _pegar(x, palmada, tq)          # palmada en el 2 y el 4
                    _pegar(x, charles * 0.6, tq + p / 4)
                    _pegar(x, charles * 0.6, tq + 3 * p / 4)
                if parte == "cuerpo":
                    _pegar(x, _tono(nota_bajo, p * 0.45, 0.22), tq + p / 2)     # bajo a contratiempo
                else:
                    _pegar(x, _tono(nota_bajo, p * 0.9, 0.1), tq)              # bajo largo, en el pulso
            t += compas
            k += 1
    m = float(np.max(np.abs(x))) or 1.0
    x *= pico / m
    return x.astype(np.float32), {"uno": uno, "periodo": p, "inicios": inicios, "fin": t}


def escribir_flac(ruta, x, ffmpeg):
    est = np.stack([x, x], 1).astype(np.float32)
    r = subprocess.run([ffmpeg, "-y", "-loglevel", "error", "-f", "f32le", "-ar", str(SR), "-ac", "2", "-i", "-",
                        "-c:a", "flac", "-sample_fmt", "s16", str(ruta)], input=est.tobytes(), capture_output=True)
    assert r.returncode == 0, r.stderr


# ================================================================ mpv sin reloj a archivo

def salida_cruda(mpv_mod, ruta, destino, velocidad=1.0, af=""):
    """Toca `ruta` entera a `velocidad` sin reloj y devuelve lo que salió (mono, 44,1 kHz)."""
    m = mpv_mod.MPV(video=False, ao="pcm", ao_pcm_file=destino, ao_pcm_waveheader="no", audio_samplerate=SR,
                    audio_format="float", audio_channels="stereo", audio_pitch_correction="yes",
                    speed=velocidad, af=af)
    try:
        # Sin reloj el archivo se toca en un instante: se espera el evento de fin (preparado ANTES de
        # cargar, para no perderlo). Leer `time_pos` en bucle mientras el núcleo cierra el archivo
        # tumbaba el proceso de vez en cuando (access violation dentro de libmpv).
        with m.prepare_and_wait_for_event("end_file", timeout=60):
            m.loadfile(ruta)
    finally:
        m.terminate()
    with open(destino, "rb") as f:
        datos = f.read()
    datos = datos[:len(datos) // 8 * 8]
    return np.frombuffer(datos, np.float32).reshape(-1, 2).mean(1).astype(np.float64)


# ================================================================ mpv con reloj + sondas

def _sonda(archivo_base, marca_hz):
    """Entrada de la cadena que mide sin tocar: tres ramas (marca, graves, todo) a archivos."""
    est = "astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=Peak_level+RMS_level"

    def rama(entrada, filtro, sufijo):
        f = f"{filtro}," if filtro else ""
        return f"[{entrada}]{f}{est},ametadata=mode=print:file={archivo_base}_{sufijo}.txt,anullsink"
    return ("@sonda:lavfi=[asplit=2[so][sm];"
            f"[sm]asetnsamples=n={TROZO}:p=0,asplit=3[s1][s2][s3];"
            + rama("s1", f"bandpass=f={marca_hz:.0f}:width_type=h:w=300,bandpass=f={marca_hz:.0f}:width_type=h:w=300", "marca") + ";"
            + rama("s2", "lowpass=f=150:p=2,lowpass=f=150:p=2", "graves") + ";"
            + rama("s3", "", "todo") + ";"
            "[so]anull]")


class BancoMpv:
    """Prepara `reproduccion` para que cada motor suene por `ao=null` con reloj y lleve su sonda."""

    def __init__(self, carpeta, monkeypatch, marca_hz=MARCA_HZ):
        from descargador import mpv_carga
        from descargador import reproduccion as R
        mpv_real = mpv_carga.modulo()
        self.carpeta = str(carpeta)
        self.motores = []
        self.pts = {}                # índice de motor -> [(reloj, audio-pts, pausado)]
        self._fin = threading.Event()
        banco = self
        monkeypatch.chdir(self.carpeta)     # las sondas escriben con nombre relativo (sin «C:» en el filtro)

        class Modulo:
            def __getattr__(self, nombre):
                return getattr(mpv_real, nombre)

            @staticmethod
            def MPV(**opciones):           # noqa: N802 - imita a python-mpv
                opciones.update(ao="null", ao_null_untimed="no")
                return mpv_real.MPV(**opciones)

        class MotorSonda(R.Motor):
            def __init__(self, *a, **k):
                super().__init__(*a, **k)
                self.indice = len(banco.motores)
                self._cadenas = 0
                banco.motores.append(self)
                banco.pts[self.indice] = []

            def fijar_filtros(self, af):
                # la sonda va justo antes del estirador (mide en el tiempo de la canción, como las ganancias)
                self._cadenas += 1
                sonda = _sonda(f"m{self.indice}_{self._cadenas:03d}", marca_hz)
                partes = [p for p in (af or "").split(",@djr:")]
                af2 = f"{partes[0]},{sonda}" if partes[0] else sonda
                if len(partes) > 1:
                    af2 += ",@djr:" + partes[1]
                super().fijar_filtros(af2)

        self._modulo = Modulo()
        monkeypatch.setattr(mpv_carga, "modulo", lambda: self._modulo)
        monkeypatch.setattr(R, "Motor", MotorSonda)
        self._hilo = threading.Thread(target=self._leer_pts, daemon=True)
        self._hilo.start()

    def _leer_pts(self):
        while not self._fin.is_set():
            for m in list(self.motores):
                try:
                    v = m.mpv._get_property("audio-pts")
                    pausa = bool(m.mpv._get_property("pause"))
                except Exception:  # noqa: BLE001
                    continue
                if isinstance(v, (int, float)):
                    self.pts[m.indice].append((time.perf_counter(), float(v), pausa))
            time.sleep(0.002)

    def parar(self):
        self._fin.set()
        self._hilo.join(2)

    # ---------------------------------------------------------------- lectura
    @staticmethod
    def _leer_sonda(ruta):
        """[(pts, pico, rms)] lineales de un archivo de `ametadata`."""
        salida = []
        pts = pico = rms = None
        with open(ruta, encoding="utf-8", errors="replace") as f:
            for linea in f:
                if linea.startswith("frame:"):
                    if pts is not None and pico is not None and rms is not None:
                        salida.append((pts, pico, rms))
                    m = re.search(r"pts_time:([-\d.e]+)", linea)
                    pts = float(m.group(1)) if m else None
                    pico = rms = None
                elif "Peak_level=" in linea:
                    pico = _lineal(linea.split("=", 1)[1])
                elif "RMS_level=" in linea:
                    rms = _lineal(linea.split("=", 1)[1])
        if pts is not None and pico is not None and rms is not None:
            salida.append((pts, pico, rms))
        return salida

    def _tramos(self, indice):
        """Tramos en que el motor sonó seguido: (relojes, pts) crecientes."""
        datos = [(t, p) for t, p, pausa in self.pts[indice] if not pausa]
        tramos, actual = [], []
        for t, p in datos:
            if actual:
                dt, dp = t - actual[-1][0], p - actual[-1][1]
                if dp <= 0 and dt > 0.03:         # quieto (cargando o detenido)
                    continue
                if dp < -0.002 or dp > dt * 1.2 + 0.03:   # salto
                    tramos.append(actual)
                    actual = []
            actual.append((t, p))
        if actual:
            tramos.append(actual)
        return [(np.array([a for a, _b in tr]), np.array([b for _a, b in tr])) for tr in tramos if len(tr) > 5]

    def medidas(self, indice, rama):
        """[(reloj, pico, rms)] de lo que sonó por ese motor en esa rama («marca», «graves», «todo»),
        en orden. Cada trozo medido se pone en el instante en que mpv dice que sonó su pts."""
        tramos = self._tramos(indice)
        salida = []
        for ruta in sorted(glob.glob(os.path.join(self.carpeta, f"m{indice}_*_{rama}.txt"))):
            puntero = 0
            for pts, pico, rms in self._leer_sonda(ruta):
                pts_c = pts + TROZO / SR / 2          # el centro del trozo
                for k in range(puntero, len(tramos)):
                    rel, ps = tramos[k]
                    if ps[0] - 0.003 <= pts_c <= ps[-1] + 0.003:
                        salida.append((float(np.interp(pts_c, ps, rel)), pico, rms))
                        puntero = k
                        break
        salida.sort()
        return salida


    @staticmethod
    def grafo(cadena, bloque):
        """El grafo de ffmpeg equivalente a la cadena de un motor (`lavfi=[...]` de la canción y, detrás,
        el bloque DJ con sus ganancias de la mezcla)."""
        entradas, nivel, actual = [], 0, ""
        for ch in cadena:                       # partir por las comas de fuera de los corchetes
            if ch == "," and nivel == 0:
                entradas.append(actual)
                actual = ""
                continue
            nivel += (ch == "[") - (ch == "]")
            actual += ch
        if actual:
            entradas.append(actual)
        trozos = []
        for e in entradas:
            if e.startswith("@djr:"):
                continue                        # el estirador (mpv); aquí se recoloca en el tiempo
            if e.startswith("@dj:"):
                e = bloque
            if e.startswith("@"):
                e = e.split(":", 1)[1]
            assert e.startswith("lavfi=[") and e.endswith("]"), e
            trozos.append(e[len("lavfi=["):-1])
        return ",".join(trozos)

    def reconstruir(self, indice, ruta, grafo, ffmpeg, t0, t1):
        """Lo que sonó por un motor entre los instantes de reloj t0 y t1, muestra a muestra: la canción
        pasada por el MISMO grafo de filtros con ffmpeg (las ganancias son expresiones sobre el tiempo
        de la canción, así que dan lo mismo fuera de mpv) y colocada en el reloj con lo que mpv dijo
        que sonaba en cada momento (`audio-pts`). Lo estirado se recoloca por interpolación (para
        picos y graves da igual que mpv lo estire sin cambiar el tono)."""
        # en estéreo y la media aquí (la mezcla a mono de ffmpeg suma los canales a -3 dB, no a -6)
        r = subprocess.run([ffmpeg, "-loglevel", "error", "-i", str(ruta), "-af", grafo, "-ac", "2",
                            "-ar", str(SR), "-f", "f32le", "-"], capture_output=True)
        assert r.returncode == 0, r.stderr
        y = np.frombuffer(r.stdout, np.float32).reshape(-1, 2).mean(1).astype(np.float64)
        eje = t0 + np.arange(int(round((t1 - t0) * SR))) / SR
        salida = np.zeros(len(eje))
        for rel, ps in self._tramos(indice):
            sel = (eje >= rel[0]) & (eje <= rel[-1])
            if not sel.any():
                continue
            pos = np.interp(eje[sel], rel, ps) * SR
            salida[sel] = np.interp(pos, np.arange(len(y)), y, left=0.0, right=0.0)
        return salida


def _lineal(texto):
    texto = texto.strip()
    if texto in ("-inf", "inf", "nan", "-nan"):
        return 0.0
    try:
        return 10 ** (float(texto) / 20.0)
    except ValueError:
        return 0.0


# ================================================================ medidas

def banda(y, f0, f1):
    """La señal filtrada a la banda [f0, f1] Hz (por FFT, sin desfase)."""
    n = len(y)
    Y = np.fft.rfft(y)
    fr = np.fft.rfftfreq(n, 1 / SR)
    Y[(fr < f0) | (fr > f1)] = 0
    return np.fft.irfft(Y, n)


def graves_lr4(y, fc=150.0):
    """Los graves como los mide la sonda (dos pasa-bajos de 2.º orden a `fc`: |H| = 1/(1+(f/fc)^4))."""
    n = len(y)
    Y = np.fft.rfft(y)
    fr = np.fft.rfftfreq(n, 1 / SR)
    return np.fft.irfft(Y / (1.0 + (fr / fc) ** 4), n)


def envolvente(z, ventana=0.001):
    """RMS por bloques de `ventana` s (redondeada a muestras enteras: ver `ventana_real`)."""
    b = max(1, int(round(ventana * SR)))
    m = len(z) // b
    return np.sqrt((z[:m * b].reshape(m, b) ** 2).mean(1))


def ventana_real(ventana=0.001):
    return max(1, int(round(ventana * SR))) / SR


def ataques(env, ventana=0.001, umbral=None, umbral_rel=0.3, minimo=0.25):
    """Instantes (s desde el inicio de la señal) en que la envolvente cruza el umbral hacia arriba."""
    ventana = ventana_real(ventana)
    u = umbral if umbral is not None else umbral_rel * (float(np.percentile(env, 99.9)) or 1.0)
    salida, ultimo = [], -1e9
    for i in range(1, len(env)):
        if env[i] >= u > env[i - 1] and (i * ventana - ultimo) > minimo:
            frac = (u - env[i - 1]) / max(1e-12, env[i] - env[i - 1])
            ti = (i - 1 + frac) * ventana + ventana / 2
            salida.append(ti)
            ultimo = ti
    return salida


def ataques_medidos(medidas, piso, minimo=0.25):
    """Instantes de reloj de cada marca de un motor (lista de `BancoMpv.medidas` de la rama «marca»):
    cada vez que el nivel pasa de `piso`, se busca su máximo y se toma el instante en que llegó a la
    mitad de ese máximo (así no depende de lo fuerte que suene: el fader la sube o la baja).
    [(instante, máximo)]."""
    salida, i, n = [], 1, len(medidas)
    while i < n:
        if medidas[i][2] >= piso > medidas[i - 1][2]:
            j = i
            while j + 1 < n and medidas[j + 1][2] >= medidas[j][2] and medidas[j + 1][0] - medidas[j][0] < 0.02:
                j += 1
            tope = medidas[j][2]
            mitad = tope / 2
            k = i
            while k > 0 and medidas[k - 1][2] >= mitad and medidas[k][0] - medidas[k - 1][0] < 0.02:
                k -= 1
            while k <= j and medidas[k][2] < mitad:
                k += 1
            if 0 < k <= j and medidas[k][0] - medidas[k - 1][0] < 0.02:
                (t0, _a, r0), (t1, _b, r1) = medidas[k - 1], medidas[k]
                t = t0 + (mitad - r0) / max(1e-12, r1 - r0) * (t1 - t0)
            else:
                t = medidas[k if k <= j else j][0]
            if not salida or t - salida[-1][0] > minimo:
                salida.append((t, tope))
            i = j + 1
        i += 1
    return salida
