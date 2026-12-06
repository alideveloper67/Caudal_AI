# -*- coding: utf-8 -*-
"""Grabar el set de los Platos y exportarlo en MP3 con marcas de canción.

Cómo se graba (y por qué así): mientras se pincha se anota cada cosa que pasa en la mesa (`Grabadora` de
`platos_motor`: transporte, perillas, faders, cargas) con su instante. Al exportar se vuelve a calcular la mezcla
sin prisa con los MISMOS filtros (la misma cadena de `platos_dsp`, con ffmpeg y `asendcmd` en los instantes
anotados). Se eligió así porque:

* capturar la salida de Windows (bucle de WASAPI) mete cualquier otro sonido de la PC (avisos, otra app) y
  depende de la tarjeta; aquí el resultado no depende de nada más;
* sale sin pérdidas y sin cortes aunque la PC vaya cargada mientras se pincha;
* lo que suena coincide con lo que se oyó: mismas canciones, mismos saltos, bucles, perillas, efectos y faders,
  en los mismos instantes (con la misma latencia fija de los mandos para todo). Lo único que se hace con otra
  receta es el cambio de velocidad: sin keylock se remuestrea (igual que mpv); con keylock se usa `atempo` de
  ffmpeg en lugar del `scaletempo2` de mpv (mismo tempo, otra receta para conservar el tono).

Cada tramo continuo de un plato (de un salto, bucle o pausa al siguiente) se calcula aparte y se suma con su
cola (ecos y reverberación siguen sonando al saltar, como en vivo). Después va la ganancia del canal y el
limitador, y se suman los dos platos (los techos de los limitadores suman 0,95: no satura).

Lo que suena por el mezclador propio (scratch, giro hacia atrás y sampler, ver `platos_mezclador`) no se vuelve a
calcular: se anotó muestra a muestra mientras sonaba y se suma tal cual en su instante.

    plan = planificar(eventos, fin)                    # puro: tramos, marcas (se prueba sin audio)
    renderizar(eventos, fin, destino_wav, progreso)   # ffmpeg + numpy
    exportar(wav, carpeta, titulo, marcas, ...)       # MP3 (o M4A) con capítulos, .cue y lista en texto
"""

import math
import os
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np

from . import platos_dsp as D

SR = D.SR
COLA_FX = 2.5             # s de cola que se calcula tras un tramo con ecos o reverberación
COLA_SECA = 0.03
TOLERANCIA_SALTO = 0.03   # s: menos que esto entre lo anotado y lo previsto no es un salto
MIN_CAPITULO = 8.0        # s: una canción que asoma menos que esto no es una marca nueva
UMBRAL_AUDIBLE = 0.1      # ganancia del canal (−20 dB)


def _banderas():
    return getattr(subprocess, "CREATE_NO_WINDOW", 0)


def ffmpeg_exe():
    from .reproduccion import _ffmpeg_exe
    return _ffmpeg_exe()


# ================================================================ plan (puro)

class Tramo:
    """Un trozo continuo de canción en un plato."""

    def __init__(self, ruta, keylock, t0, m0, tasa):
        self.ruta = ruta
        self.keylock = keylock
        self.t0, self.m0 = t0, m0
        self.t1, self.m1 = t0, m0
        self.tasas = [(t0, tasa)]        # (instante, velocidad) desde ese instante
        self.corte = False               # acabó en un salto: sin cola de efectos

    def media_en(self, t):
        """Segundo de la canción que suena en el instante t (puede pasar de t1: la cola sigue a la última tasa)."""
        m = self.m0
        for i, (ti, r) in enumerate(self.tasas):
            fin = self.tasas[i + 1][0] if i + 1 < len(self.tasas) else math.inf
            if t <= fin:
                return m + (t - ti) * r
            m += (fin - ti) * r
        return m

    def __repr__(self):
        return f"Tramo({self.t0:.3f}-{self.t1:.3f} s, canción {self.m0:.3f}-{self.m1:.3f})"


def _por_plato(eventos):
    salida = {}
    for t, plato, tipo, datos in sorted(eventos, key=lambda e: e[0]):
        if tipo == "audio":            # lo que sonó por el mezclador propio: se suma aparte (ver `audio_propio`)
            continue
        salida.setdefault(plato, []).append((t, tipo, datos))
    return salida


def audio_propio(eventos):
    """[(instante, bloque [n, 2])] de lo que sonó por el mezclador propio (scratch, giro hacia atrás, sampler):
    ya lleva la ganancia de su canal y el máster, así que se suma tal cual."""
    return [(t, d) for t, _p, tipo, d in eventos if tipo == "audio"]


def sumar_audio_propio(salida, eventos):
    for t, bloque in audio_propio(eventos):
        i0 = int(round(t * SR))
        if i0 >= len(salida) or i0 < 0:
            continue
        j = min(len(salida), i0 + len(bloque))
        salida[i0:j] += np.asarray(bloque, np.float32)[:j - i0]
    return salida


def tramos_de(eventos_plato, fin):
    """Tramos de un plato a partir de sus eventos [(t, tipo, datos)]."""
    tramos = []
    ruta, dur = "", 0.0
    actual = None
    trans = None               # último transporte
    t_trans = 0.0
    previsto = None            # dónde debería ir la canción según lo anterior

    def cerrar():
        nonlocal actual
        if actual is not None and actual.t1 > actual.t0 + 1e-4:
            tramos.append(actual)
        actual = None

    def avanzar(hasta):
        """Hace sonar desde t_trans hasta `hasta` con el transporte actual."""
        nonlocal actual, previsto, trans
        if trans is None or not trans["sonando"] or not ruta:
            return
        t, m, r = t_trans, previsto, trans["tasa"]
        bucle = trans.get("bucle")
        while t < hasta - 1e-9:
            if actual is None:
                actual = Tramo(ruta, trans["keylock"], t, m, r)
            if bucle and bucle[1] > bucle[0] and m >= bucle[1]:
                m = bucle[0] + (m - bucle[0]) % (bucle[1] - bucle[0])
                cerrar()
                continue
            limite = hasta
            if bucle and bucle[1] > bucle[0] and m < bucle[1]:
                limite = min(limite, t + (bucle[1] - m) / r)
            if dur:
                limite = min(limite, t + max(0.0, dur - m) / r)
            m_fin = m + (limite - t) * r
            actual.t1, actual.m1 = limite, m_fin
            t, m = limite, m_fin
            if bucle and abs(m - bucle[1]) < 1e-9 and t < hasta - 1e-9:
                m = bucle[0]
                cerrar()
            elif dur and m >= dur - 1e-9:
                cerrar()
                trans = None
                break
        previsto = m

    for t, tipo, datos in eventos_plato:
        if t > fin:
            break
        avanzar(t)
        t_trans = t
        if tipo == "carga":
            if actual is not None:
                actual.corte = True
            cerrar()
            ruta, dur = datos["ruta"], float(datos.get("duracion") or 0.0)
            trans, previsto = None, 0.0
        elif tipo == "transporte":
            nuevo = dict(datos)
            salto = previsto is None or abs(float(nuevo["pos"]) - previsto) > TOLERANCIA_SALTO
            if (trans is None or not nuevo["sonando"] or not trans["sonando"] or salto
                    or nuevo["keylock"] != trans["keylock"]):
                if salto and actual is not None:
                    actual.corte = True      # un salto de mpv rehace la cadena: los ecos se cortan (como en vivo)
                cerrar()
                previsto = float(nuevo["pos"])
            elif actual is not None and abs(nuevo["tasa"] - trans["tasa"]) > 1e-9:
                actual.tasas.append((t, float(nuevo["tasa"])))
            trans = nuevo
    avanzar(fin)
    cerrar()
    return tramos


def estados_de(eventos_plato):
    return [(t, d) for t, tipo, d in eventos_plato if tipo == "estado"]


def estado_en(estados, t):
    previo = None
    for ti, st in estados:
        if ti > t + 1e-9:
            break
        previo = st
    return previo if previo is not None else D.EstadoPlato()


def marcas(eventos, fin):
    """Capítulos [(inicio, titulo, artista)]: en cada momento manda la canción que más se oye."""
    por = _por_plato(eventos)
    lineas = {}
    for plato, evs in por.items():
        tramos = tramos_de(evs, fin)
        cargas = [(t, d) for t, tipo, d in evs if tipo == "carga"]
        estados = estados_de(evs)
        lineas[plato] = (tramos, cargas, estados)
    paso = 0.25
    dominante = []
    t = 0.0
    while t < fin:
        mejor, g_mejor = None, UMBRAL_AUDIBLE
        for plato, (tramos, cargas, estados) in lineas.items():
            if not any(tr.t0 <= t < tr.t1 for tr in tramos):
                continue
            g = estado_en(estados, t).ganancia
            if g > g_mejor:
                carga = None
                for tc, d in cargas:
                    if tc <= t:
                        carga = d
                if carga is not None:
                    mejor, g_mejor = (carga.get("clave") or carga["ruta"], carga.get("titulo") or "Sin título",
                                      carga.get("artista") or ""), g
        dominante.append((t, mejor))
        t += paso
    # un silencio (pausa, fader abajo un momento) no cambia de canción: sigue la que sonaba
    dominante = [(t, q) for t, q in dominante if q is not None]
    capitulos = []
    i = 0
    while i < len(dominante):
        t, quien = dominante[i]
        j = i
        while j < len(dominante) and dominante[j][1] == quien:
            j += 1
        largo = (j - i) * paso
        if quien is not None and (largo >= MIN_CAPITULO or not capitulos):
            if not capitulos or capitulos[-1][3] != quien[0]:
                capitulos.append((t, quien[1], quien[2], quien[0]))
        i = j
    if capitulos:
        capitulos[0] = (0.0,) + capitulos[0][1:]
    return [(round(c[0], 2), c[1], c[2]) for c in capitulos]


def planificar(eventos, fin):
    por = _por_plato(eventos)
    return {plato: tramos_de(evs, fin) for plato, evs in por.items()}, marcas(eventos, fin)


# ================================================================ cálculo del audio

def _comillas(arg):
    return "'" + str(arg).replace("\\", "\\\\").replace("'", "\\'") + "'"


def _ordenes_tramo(tramo, estados, etiqueta="pl"):
    """Líneas de asendcmd (en segundos de la canción) con los cambios de perillas durante el tramo."""
    lineas = []
    previo = estado_en(estados, tramo.t0)
    for t, st in estados:
        if t <= tramo.t0 or t >= tramo.t1:
            continue
        ords = D.ordenes(previo, st) or []
        m = tramo.media_en(t)
        for etq, cmd, arg, filtro in ords:
            if etq == etiqueta:
                lineas.append(f"{m:.6f} {filtro} {cmd} {_comillas(arg)};")
        previo = st
    return previo, lineas


def _tiene_cola(tramo, estados):
    for t, st in [(tramo.t0, estado_en(estados, tramo.t0))] + [(t, s) for t, s in estados
                                                                  if tramo.t0 < t < tramo.t1]:
        if st.eco or st.reverb or st.flanger:
            return True
    return False


def _correr(cmd, entrada=None):
    r = subprocess.run(cmd, input=entrada, capture_output=True, creationflags=_banderas())
    if r.returncode != 0:
        raise RuntimeError("ffmpeg no pudo calcular la mezcla: " + r.stderr.decode("utf-8", "replace")[-600:])
    return r.stdout


def _calcular_tramo(exe, tramo, estados, carpeta, n):
    st0 = estado_en(estados, tramo.t0)
    _ultimo, lineas = _ordenes_tramo(tramo, estados)
    cola = COLA_FX if (_tiene_cola(tramo, estados) and not tramo.corte) else COLA_SECA
    f_ord = os.path.join(carpeta, f"t{n}.cmd")
    with open(f_ord, "w", encoding="utf-8") as f:
        f.write("\n".join(lineas) + ("\n" if lineas else "0.0 volume@seco volume '1.0';\n"))
    # la cola: silencio DESPUÉS del tramo y ANTES de los filtros, para que ecos y reverberación se apaguen solos
    grafo = (f"atrim=start={tramo.m0:.6f}:end={tramo.m1:.6f},apad=pad_dur={cola},asetnsamples=n={D.CUADRO}:p=0,"
             f"asendcmd=f=t{n}.cmd,{D.grafo_pl(st0)}")
    if tramo.keylock and any(abs(r - 1.0) > 1e-6 for _t, r in tramo.tasas):
        f_tp = os.path.join(carpeta, f"t{n}.tp")
        with open(f_tp, "w", encoding="utf-8") as f:
            for t, r in tramo.tasas[1:]:
                f.write(f"{tramo.media_en(t):.6f} atempo@tp tempo {r:.6f};\n")
            f.write(f"{tramo.m0:.6f} atempo@tp tempo {tramo.tasas[0][1]:.6f};\n")
        grafo += f",asendcmd=f=t{n}.tp,atempo@tp=tempo={tramo.tasas[0][1]:.6f}"
    desde = max(0.0, tramo.m0 - 1.0)
    cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-ss", f"{desde:.3f}", "-copyts",
           "-i", tramo.ruta, "-filter_complex", f"[0:a]{grafo}[o]", "-map", "[o]",
           "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"]
    datos = subprocess.run(cmd, capture_output=True, creationflags=_banderas(), cwd=carpeta)
    if datos.returncode != 0:
        raise RuntimeError("ffmpeg no pudo calcular un tramo: " + datos.stderr.decode("utf-8", "replace")[-600:])
    y = np.frombuffer(datos.stdout, np.float32).reshape(-1, 2)
    if tramo.keylock and any(abs(r - 1.0) > 1e-6 for _t, r in tramo.tasas):
        return y, True
    return _a_tiempo_de_salida(y, tramo), True


def _a_tiempo_de_salida(y, tramo):
    """Sin keylock, la velocidad es remuestreo (como mpv): cada muestra de salida toma la canción en m(t)."""
    if all(abs(r - 1.0) < 1e-9 for _t, r in tramo.tasas):
        return y
    largo_s = (tramo.t1 - tramo.t0) + (len(y) / SR - (tramo.m1 - tramo.m0)) / max(0.2, tramo.tasas[-1][1])
    n = int(round(largo_s * SR))
    t = tramo.t0 + np.arange(n) / SR
    m = np.empty(n)
    base = tramo.m0
    for i, (ti, r) in enumerate(tramo.tasas):
        fin = tramo.tasas[i + 1][0] if i + 1 < len(tramo.tasas) else math.inf
        sel = (t >= ti) & (t < fin)
        m[sel] = base + (t[sel] - ti) * r
        if fin < math.inf:
            base += (fin - ti) * r
    x = (m - tramo.m0) * SR
    x = np.clip(x, 0, len(y) - 2)
    i = np.floor(x).astype(np.int64)
    f = (x - i)[:, None]
    im1 = np.clip(i - 1, 0, len(y) - 1)
    ip2 = np.clip(i + 2, 0, len(y) - 1)
    a, b, c, d = y[im1], y[i], y[i + 1], y[ip2]
    # Catmull-Rom
    return (b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)))).astype(np.float32)


def _etapa_canal(exe, mezcla, estados, carpeta, nombre):
    """Ganancia del canal y limitador, en el tiempo de la salida (como el @pg de vivo)."""
    st0 = estado_en(estados, 0.0)
    lineas = []
    previo = st0
    for t, st in estados:
        if t <= 0:
            continue
        for etq, cmd, arg, filtro in (D.ordenes(previo, st) or []):
            if etq == "pg":
                lineas.append(f"{t:.6f} {filtro} {cmd} {_comillas(arg)};")
        previo = st
    f_ord = os.path.join(carpeta, f"canal_{nombre}.cmd")
    with open(f_ord, "w", encoding="utf-8") as f:
        f.write("\n".join(lineas) + ("\n" if lineas else "0.0 volume@gan volume '%.6f';\n" % st0.ganancia))
    crudo = os.path.join(carpeta, f"canal_{nombre}.f32")
    mezcla.astype(np.float32).tofile(crudo)
    grafo = f"asetnsamples=n={D.CUADRO}:p=0,asendcmd=f=canal_{nombre}.cmd,{D.grafo_pg(st0)}"
    cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-f", "f32le", "-ar", str(SR), "-ac", "2",
           "-i", f"canal_{nombre}.f32", "-filter_complex", f"[0:a]{grafo}[o]", "-map", "[o]",
           "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"]
    r = subprocess.run(cmd, capture_output=True, creationflags=_banderas(), cwd=carpeta)
    if r.returncode != 0:
        raise RuntimeError("ffmpeg no pudo aplicar el canal: " + r.stderr.decode("utf-8", "replace")[-600:])
    return np.frombuffer(r.stdout, np.float32).reshape(-1, 2)


def renderizar(eventos, fin, destino_wav, progreso=None, cancelar=None, exe=None):
    """Calcula la mezcla grabada en un WAV estéreo de 32 bits flotantes. Devuelve (pico, marcas)."""
    exe = exe or ffmpeg_exe()
    if not exe:
        raise RuntimeError("Falta ffmpeg para calcular la grabación. Reinstala Caudal.")
    por = _por_plato(eventos)
    marcas_ = marcas(eventos, fin)
    total = int(math.ceil(fin * SR))
    salida = np.zeros((total, 2), np.float32)
    carpeta = tempfile.mkdtemp(prefix="caudal_set_")
    try:
        trabajos = []
        for plato, evs in por.items():
            for tr in tramos_de(evs, fin):
                trabajos.append((plato, tr, estados_de(evs)))
        hechos = 0
        canales = {p: np.zeros((total + int(COLA_FX * SR) + SR, 2), np.float32) for p in por}

        def uno(arg):
            n, (plato, tr, estados) = arg
            if cancelar is not None and cancelar():
                return None
            y, _ok = _calcular_tramo(exe, tr, estados, carpeta, n)
            return plato, tr, y
        with ThreadPoolExecutor(max_workers=max(1, min(4, (os.cpu_count() or 2) - 1))) as pool:
            for res in pool.map(uno, enumerate(trabajos)):
                if res is None:
                    raise InterruptedError("Cancelado")
                plato, tr, y = res
                i0 = int(round(tr.t0 * SR))
                destino = canales[plato]
                j = min(len(destino), i0 + len(y))
                if j > i0:
                    destino[i0:j] += y[:j - i0]
                hechos += 1
                if progreso:
                    progreso(0.85 * hechos / max(1, len(trabajos)), "Calculando la mezcla…")
        for k, (plato, buf) in enumerate(canales.items()):
            if cancelar is not None and cancelar():
                raise InterruptedError("Cancelado")
            y = _etapa_canal(exe, buf[:total], estados_de(por[plato]), carpeta, plato)
            n = min(total, len(y))
            salida[:n] += y[:n]
            if progreso:
                progreso(0.85 + 0.1 * (k + 1) / len(canales), "Mezclando los platos…")
        sumar_audio_propio(salida, eventos)
        pico = float(np.max(np.abs(salida))) if len(salida) else 0.0
        escribir_wav(destino_wav, salida)
        if progreso:
            progreso(1.0, "Listo")
        return pico, marcas_
    finally:
        shutil.rmtree(carpeta, ignore_errors=True)


def escribir_wav(ruta, datos):
    """WAV de 32 bits flotantes (formato 3)."""
    datos = np.ascontiguousarray(datos, np.float32)
    import struct
    n = len(datos) * 8
    with open(ruta, "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 36 + n) + b"WAVE")
        f.write(b"fmt " + struct.pack("<IHHIIHH", 16, 3, 2, SR, SR * 8, 8, 32))
        f.write(b"data" + struct.pack("<I", n))
        f.write(datos.tobytes())


def leer_wav(ruta):
    """Lee lo que escribe `escribir_wav` (o un WAV de 16 bits)."""
    with open(ruta, "rb") as f:
        crudo = f.read()
    i = crudo.find(b"data")
    fmt = crudo.find(b"fmt ")
    import struct
    formato, canales = struct.unpack("<HH", crudo[fmt + 8:fmt + 12])
    bits = struct.unpack("<H", crudo[fmt + 22:fmt + 24])[0]
    datos = crudo[i + 8:]
    if formato == 3:
        return np.frombuffer(datos, np.float32).reshape(-1, canales)
    return (np.frombuffer(datos[:len(datos) // 2 * 2], "<i2").astype(np.float32) / 32768.0).reshape(-1, canales) \
        if bits == 16 else None


# ================================================================ exportar

def tiempo_texto(s):
    s = int(round(s))
    h, m, x = s // 3600, (s // 60) % 60, s % 60
    return f"{h}:{m:02d}:{x:02d}" if h else f"{m:02d}:{x:02d}"


def lista_texto(titulo, marcas_):
    lineas = [titulo, ""]
    for t, tit, art in marcas_:
        lineas.append(f"{tiempo_texto(t)}  {art + ' – ' if art else ''}{tit}")
    return "\n".join(lineas) + "\n"


def hoja_cue(archivo, titulo, interprete, marcas_):
    def esc(x):
        return str(x).replace('"', "'")
    lineas = [f'PERFORMER "{esc(interprete)}"', f'TITLE "{esc(titulo)}"',
              f'FILE "{os.path.basename(archivo)}" MP3']
    for i, (t, tit, art) in enumerate(marcas_, 1):
        cuadros = int(round(t * 75))
        mm, ss, ff = cuadros // (75 * 60), (cuadros // 75) % 60, cuadros % 75
        lineas += [f"  TRACK {i:02d} AUDIO", f'    TITLE "{esc(tit)}"', f'    PERFORMER "{esc(art)}"',
                   f"    INDEX 01 {mm:02d}:{ss:02d}:{ff:02d}"]
    return "\n".join(lineas) + "\n"


def metadatos(titulo, interprete, marcas_, duracion):
    def esc(x):
        return str(x).replace("\\", "\\\\").replace("=", "\\=").replace(";", "\\;").replace("#", "\\#") \
            .replace("\n", " ")
    lineas = [";FFMETADATA1", f"title={esc(titulo)}", f"artist={esc(interprete)}", "album=Sets de Caudal"]
    for i, (t, tit, art) in enumerate(marcas_):
        fin = marcas_[i + 1][0] if i + 1 < len(marcas_) else duracion
        lineas += ["[CHAPTER]", "TIMEBASE=1/1000", f"START={int(t * 1000)}", f"END={int(fin * 1000)}",
                   f"title={esc((art + ' – ' if art else '') + tit)}"]
    return "\n".join(lineas) + "\n"


def codificador_mp3(exe):
    try:
        r = subprocess.run([exe, "-hide_banner", "-encoders"], capture_output=True, text=True,
                           creationflags=_banderas(), timeout=20)
    except (OSError, subprocess.SubprocessError):
        return None
    for nombre in ("libmp3lame", "mp3_mf"):
        if f" {nombre} " in r.stdout:
            return nombre
    return None


def exportar(wav, destino_base, titulo, interprete, marcas_, kbps=192, exe=None):
    """MP3 con capítulos ID3 (CHAP) + .cue + lista en texto. Sin codificador MP3, M4A (AAC) con capítulos.
    Devuelve {"audio", "cue", "lista", "formato", "aviso"}."""
    exe = exe or ffmpeg_exe()
    datos = leer_wav(wav)
    duracion = len(datos) / SR if datos is not None else 0.0
    meta = destino_base + ".ffmeta.txt"
    with open(meta, "w", encoding="utf-8") as f:
        f.write(metadatos(titulo, interprete, marcas_, duracion))
    enc = codificador_mp3(exe)
    aviso = ""
    if enc:
        audio = destino_base + ".mp3"
        codec = ["-c:a", enc, "-b:a", f"{int(kbps)}k", "-id3v2_version", "3", "-write_id3v1", "1"]
        formato = "MP3"
    else:
        audio = destino_base + ".m4a"
        codec = ["-c:a", "aac", "-b:a", f"{int(kbps)}k", "-movflags", "+faststart"]
        formato = "M4A"
        aviso = "Este equipo no tiene codificador MP3: se guardó en M4A (AAC), que suena igual y lleva las marcas."
    cmd = [exe, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", wav, "-i", meta,
           "-map", "0:a", "-map_metadata", "1", "-map_chapters", "1"] + codec + [audio]
    _correr(cmd)
    try:
        os.remove(meta)
    except OSError:
        pass
    cue = destino_base + ".cue"
    with open(cue, "w", encoding="utf-8") as f:
        f.write(hoja_cue(audio, titulo, interprete, marcas_))
    lista = destino_base + " - lista.txt"
    with open(lista, "w", encoding="utf-8") as f:
        f.write(lista_texto(titulo, marcas_))
    return {"audio": audio, "cue": cue, "lista": lista, "formato": formato, "aviso": aviso}


def kbps_para_compartir(duracion, tope_bytes):
    """La mayor calidad MP3 que cabe en el tope de la comunidad, o None si ni a 64 kb/s cabe."""
    for kb in (192, 160, 128, 112, 96, 80, 64):
        if duracion * kb * 1000 / 8 * 1.02 + 64 * 1024 < tope_bytes:
            return kb
    return None


def capitulos_de_mp3(ruta, exe=None):
    """[(inicio, titulo)] leídos del archivo (para comprobar)."""
    exe = exe or ffmpeg_exe()
    probe = os.path.join(os.path.dirname(exe), "ffprobe.exe")
    if not os.path.exists(probe):
        probe = os.path.join(os.path.dirname(exe), "ffprobe")
    r = subprocess.run([probe, "-v", "error", "-show_chapters", "-of", "json", ruta], capture_output=True,
                       text=True, encoding="utf-8", errors="replace", creationflags=_banderas())
    import json
    try:
        caps = json.loads(r.stdout or "{}").get("chapters") or []
    except ValueError:
        return []
    return [(float(c.get("start_time") or 0), (c.get("tags") or {}).get("title", "")) for c in caps]
