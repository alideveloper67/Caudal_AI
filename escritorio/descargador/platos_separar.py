# -*- coding: utf-8 -*-
"""Separar la voz de la música (acapella e instrumental) para los Platos de la PC.

Hay dos caminos, y la pantalla dice siempre cuál se está usando:

* **Rápido (al instante, aproximado)**: lo hace la cadena de filtros del plato (`platos_dsp`): «sin voz» quita lo
  que está en el centro de la mezcla (donde casi siempre va la voz) dejando los graves enteros; «solo voz» deja el
  centro en la banda de la voz. Funciona con cualquier canción y no gasta nada, pero es una aproximación: se lleva
  también lo demás que esté en el centro (caja, bajo alto) y deja la reverberación de la voz.
* **De calidad (este módulo)**: una red neuronal de separación (MDX-Net «Kim Vocal 2», del repositorio público de
  modelos de Ultimate Vocal Remover) que corre en el procesador con onnxruntime. Nada de esto va en el instalador:
  el modelo (≈ 64 MB) y, si hace falta, el motor onnxruntime (≈ 13 MB, la rueda oficial de PyPI) se bajan la
  primera vez que se pide, a la carpeta de datos de Caudal. El resultado queda guardado: un WAV de 4 canales
  (voz izquierda/derecha + música izquierda/derecha) que el plato carga en lugar del original y mezcla a su gusto.

Medido en esta PC (Ryzen 7 8700F, 6 hilos; sin GPU útil: la GT 730 no tiene CUDA moderna ni Vulkan) con una
canción con voz de 3:40 (licencia CC BY 4.0): 105 s, o sea ~0,48 s de proceso por segundo de canción (con 4 hilos
0,60; con 8, 0,51). En los tramos instrumentales la pista de voz queda ~40 dB por debajo de la música: separa de
verdad. Con 16 GB de memoria va holgado (una canción de 5 min ocupa ~200 MB mientras se separa).

Uso (todo en un hilo de fondo):

    preparar(progreso, cancelar)                 # baja lo que falte (motor y modelo)
    separar(wav, destino, progreso, cancelar)    # escribe el WAV de 4 canales
"""

import glob
import json
import os
import sys
import time
import wave
import zipfile

import numpy as np

SR = 44100
MODELO = {
    "archivo": "Kim_Vocal_2.onnx",
    "url": "https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/Kim_Vocal_2.onnx",
    "bytes": 66759214,
    "n_fft": 7680, "hop": 1024, "dim_f": 3072, "dim_t": 256,
    "compensar": 1.009,                 # la red devuelve la voz un pelo baja (dato del autor del modelo)
}
GUARDADAS = 10                          # canciones separadas que se guardan en el disco (cada una ~75 MB)
VERSION_ORT = "1.27.0"


class SinMotor(RuntimeError):
    """No se pudo poner en marcha el separador (sin internet, disco lleno...). El texto es para la persona."""


# ================================================================ dónde vive cada cosa

def carpeta():
    from .config import carpeta_datos
    c = os.path.join(str(carpeta_datos()), "separador")
    os.makedirs(c, exist_ok=True)
    return c


def ruta_modelo():
    return os.path.join(carpeta(), MODELO["archivo"])


def modelo_listo():
    r = ruta_modelo()
    return os.path.exists(r) and os.path.getsize(r) == MODELO["bytes"]


def ruta_stems(clave, carpeta_platos=None):
    from .platos_preparar import carpeta_cache, nombre_de
    return os.path.join(carpeta_platos or carpeta_cache(), nombre_de(clave) + ".stems.wav")


def en_cache(clave, carpeta_platos=None):
    r = ruta_stems(clave, carpeta_platos)
    return r if os.path.exists(r) and os.path.getsize(r) > 44 + SR else None


def _limpiar(carpeta_platos, quedan=GUARDADAS):
    archivos = sorted(glob.glob(os.path.join(carpeta_platos, "*.stems.wav")), key=os.path.getmtime, reverse=True)
    for viejo in archivos[quedan:]:
        try:
            os.remove(viejo)
        except OSError:
            pass


# ================================================================ el motor (onnxruntime)

def _importar_ort():
    """onnxruntime necesita el runtime de C++ moderno: PySide6 trae uno y se carga antes (si no, en equipos con
    el de 2017 falla al iniciar la DLL; medido en esta PC)."""
    try:
        import PySide6.QtCore  # noqa: F401
    except ImportError:
        pass
    import onnxruntime
    return onnxruntime


def motor_disponible():
    try:
        _importar_ort()
        return True
    except Exception:  # noqa: BLE001
        pass
    extra = os.path.join(carpeta(), "py")
    if os.path.isdir(os.path.join(extra, "onnxruntime")):
        if extra not in sys.path:
            sys.path.insert(0, extra)
        try:
            _importar_ort()
            return True
        except Exception:  # noqa: BLE001
            return False
    return False


def listo():
    """True si ya se puede separar sin bajar nada."""
    return modelo_listo() and motor_disponible()


def falta_bajar():
    """Megas que hay que bajar la primera vez (0 si nada)."""
    mb = 0
    if not modelo_listo():
        mb += MODELO["bytes"] / 1e6
    if not motor_disponible():
        mb += 13
    return int(round(mb))


def _bajar(url, destino, progreso=None, cancelar=None, esperado=None):
    import requests
    temporal = destino + ".parte"
    try:
        with requests.get(url, stream=True, timeout=30, headers={"User-Agent": "Caudal"}) as r:
            r.raise_for_status()
            total = int(r.headers.get("Content-Length") or esperado or 0)
            hecho = 0
            with open(temporal, "wb") as f:
                for trozo in r.iter_content(1 << 16):
                    if cancelar is not None and cancelar():
                        raise InterruptedError("Cancelado")
                    f.write(trozo)
                    hecho += len(trozo)
                    if progreso and total:
                        progreso(min(1.0, hecho / total))
        if esperado and os.path.getsize(temporal) != esperado:
            raise SinMotor("La descarga del separador llegó incompleta. Vuelve a intentarlo.")
        os.replace(temporal, destino)
    except InterruptedError:
        raise
    except SinMotor:
        raise
    except OSError as e:
        raise SinMotor("No hay espacio en el disco para el separador de voces." if getattr(e, "errno", 0) == 28
                       else "No se pudo bajar el separador de voces. Revisa tu conexión a internet.") from e
    except Exception as e:  # noqa: BLE001 - requests: sin red, 404...
        raise SinMotor("No se pudo bajar el separador de voces. Revisa tu conexión a internet.") from e
    finally:
        if os.path.exists(temporal):
            try:
                os.remove(temporal)
            except OSError:
                pass


def _rueda_ort():
    """URL de la rueda oficial de onnxruntime para este Python (Windows de 64 bits)."""
    import requests
    etiqueta = f"cp{sys.version_info.major}{sys.version_info.minor}"
    r = requests.get(f"https://pypi.org/pypi/onnxruntime/{VERSION_ORT}/json", timeout=20)
    r.raise_for_status()
    for u in r.json().get("urls", []):
        if f"-{etiqueta}-{etiqueta}-win_amd64.whl" in u.get("filename", ""):
            return u["url"], int(u.get("size") or 0)
    raise SinMotor("No hay separador de voces para esta versión de Windows.")


def _instalar_motor(progreso=None, cancelar=None):
    extra = os.path.join(carpeta(), "py")
    os.makedirs(extra, exist_ok=True)
    try:
        url, tam = _rueda_ort()
    except SinMotor:
        raise
    except Exception as e:  # noqa: BLE001
        raise SinMotor("No se pudo bajar el separador de voces. Revisa tu conexión a internet.") from e
    rueda = os.path.join(carpeta(), "onnxruntime.whl")
    _bajar(url, rueda, progreso, cancelar, tam or None)
    try:
        with zipfile.ZipFile(rueda) as z:
            for nombre in z.namelist():
                if nombre.startswith("onnxruntime/"):
                    z.extract(nombre, extra)
    except (zipfile.BadZipFile, OSError) as e:
        raise SinMotor("El separador de voces se bajó dañado. Vuelve a intentarlo.") from e
    finally:
        try:
            os.remove(rueda)
        except OSError:
            pass
    if not motor_disponible():
        raise SinMotor("El separador de voces no pudo arrancar en este equipo.")


def preparar(progreso=None, cancelar=None):
    """Baja lo que falte. `progreso(fracción, texto)`."""
    def avisar(x, texto):
        if progreso:
            progreso(x, texto)
    necesita_motor = not motor_disponible()
    if necesita_motor:
        _instalar_motor(lambda x: avisar(0.15 * x, "Bajando el separador de voces…"), cancelar)
    if not modelo_listo():
        base = 0.15 if necesita_motor else 0.0
        _bajar(MODELO["url"], ruta_modelo(), lambda x: avisar(base + (1 - base) * x, "Bajando el modelo de voces…"),
               cancelar, MODELO["bytes"])


# ================================================================ la separación

_sesion = None


def _abrir_sesion(hilos=None):
    global _sesion
    if _sesion is not None:
        return _sesion
    ort = _importar_ort()
    op = ort.SessionOptions()
    # deja dos núcleos libres: los platos y la interfaz siguen fluidos mientras separa
    op.intra_op_num_threads = hilos or max(1, (os.cpu_count() or 4) - 2)
    op.inter_op_num_threads = 1
    op.log_severity_level = 3
    _sesion = ort.InferenceSession(ruta_modelo(), op, providers=["CPUExecutionProvider"])
    return _sesion


def _ventana():
    n = MODELO["n_fft"]
    return (0.5 - 0.5 * np.cos(2 * np.pi * np.arange(n) / n)).astype(np.float32)   # Hann periódica


def _stft(x, win):
    """x [2, trozo] → [1, 4, dim_f, dim_t] (izq. real, izq. imaginaria, der. real, der. imaginaria)."""
    n_fft, hop, dim_f, dim_t = MODELO["n_fft"], MODELO["hop"], MODELO["dim_f"], MODELO["dim_t"]
    pad = n_fft // 2
    xp = np.pad(x, ((0, 0), (pad, pad)), mode="reflect")
    idx = np.arange(dim_t)[:, None] * hop + np.arange(n_fft)[None, :]
    espec = np.fft.rfft(xp[:, idx] * win, axis=-1)                 # [2, T, bins]
    espec = espec.transpose(0, 2, 1)[:, :dim_f, :]                  # [2, F, T]
    return np.stack([espec.real, espec.imag], axis=1).reshape(1, 4, dim_f, dim_t).astype(np.float32)


def _istft(y, win, largo):
    n_fft, hop, dim_f, dim_t = MODELO["n_fft"], MODELO["hop"], MODELO["dim_f"], MODELO["dim_t"]
    y = y.reshape(2, 2, dim_f, dim_t)
    completo = np.zeros((2, n_fft // 2 + 1, dim_t), np.complex64)
    completo[:, :dim_f] = y[:, 0] + 1j * y[:, 1]
    marcos = np.fft.irfft(completo.transpose(0, 2, 1), n=n_fft, axis=-1).astype(np.float32) * win   # [2, T, n_fft]
    total = n_fft + hop * (dim_t - 1)
    sal = np.zeros((2, total), np.float32)
    peso = np.zeros(total, np.float32)
    w2 = win * win
    for t in range(dim_t):
        sal[:, t * hop:t * hop + n_fft] += marcos[:, t]
        peso[t * hop:t * hop + n_fft] += w2
    sal /= np.maximum(peso, 1e-8)
    pad = n_fft // 2
    return sal[:, pad:pad + largo]


def separar_array(mezcla, progreso=None, cancelar=None, hilos=None):
    """mezcla [2, n] float32 → (voz, música), cada una [2, n]."""
    sesion = _abrir_sesion(hilos)
    nombre = sesion.get_inputs()[0].name
    n_fft, hop, dim_t = MODELO["n_fft"], MODELO["hop"], MODELO["dim_t"]
    win = _ventana()
    recorte = n_fft // 2
    trozo = hop * (dim_t - 1)
    util = trozo - 2 * recorte
    n = mezcla.shape[1]
    relleno = util - n % util
    mp = np.concatenate([np.zeros((2, recorte), np.float32), mezcla.astype(np.float32),
                         np.zeros((2, relleno + recorte), np.float32)], axis=1)
    partes = []
    pasos = list(range(0, n + relleno, util))
    for k, i in enumerate(pasos):
        if cancelar is not None and cancelar():
            raise InterruptedError("Cancelado")
        espec = _stft(mp[:, i:i + trozo], win)
        pred = sesion.run(None, {nombre: espec})[0]
        partes.append(_istft(pred, win, trozo)[:, recorte:-recorte])
        if progreso:
            progreso((k + 1) / len(pasos))
    voz = np.concatenate(partes, axis=1)[:, :n] * MODELO["compensar"]
    musica = mezcla[:, :n] - voz
    return voz.astype(np.float32), musica.astype(np.float32)


def leer_estereo(ruta):
    with wave.open(ruta, "rb") as w:
        canales, sr = w.getnchannels(), w.getframerate()
        datos = np.frombuffer(w.readframes(w.getnframes()), "<i2").reshape(-1, canales).astype(np.float32) / 32768.0
    if sr != SR:
        raise SinMotor("La canción preparada no tiene el formato esperado. Vuelve a cargarla.")
    if canales == 1:
        datos = np.repeat(datos, 2, axis=1)
    return datos[:, :2].T.copy()


def escribir_stems(destino, voz, musica):
    """WAV de 4 canales de 16 bits: voz izq., voz der., música izq., música der."""
    todo = np.stack([voz[0], voz[1], musica[0], musica[1]], axis=1)
    pico = float(np.max(np.abs(todo))) if todo.size else 0.0
    if pico > 0.999:                    # la resta puede pasarse un pelo: se baja todo igual, sin recortar
        todo = todo * (0.999 / pico)
    temporal = destino + ".parte"
    with wave.open(temporal, "wb") as w:
        w.setnchannels(4)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.clip(todo, -1, 1) * 32767).astype("<i2").tobytes())
    os.replace(temporal, destino)


def separar(wav, destino, progreso=None, cancelar=None, hilos=None):
    """Separa el WAV preparado del plato y escribe el de 4 canales. Devuelve {"segundos", "tardo"}."""
    if not listo():
        raise SinMotor("Falta bajar el separador de voces.")
    t0 = time.monotonic()
    mezcla = leer_estereo(wav)
    voz, musica = separar_array(mezcla, progreso, cancelar, hilos)
    escribir_stems(destino, voz, musica)
    _limpiar(os.path.dirname(destino))
    return {"segundos": mezcla.shape[1] / SR, "tardo": time.monotonic() - t0}


def cuanto_tardara(segundos):
    """Estimación para la pantalla (medida en esta PC: 0,48 s por segundo de canción; se redondea a la mitad)."""
    return max(5.0, segundos * 0.5)


def resumen_medicion(segundos, tardo):
    return json.dumps({"segundos": round(segundos, 1), "tardo": round(tardo, 1),
                       "por_segundo": round(tardo / max(1e-6, segundos), 3)})

