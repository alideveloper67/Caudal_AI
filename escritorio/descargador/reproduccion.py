# -*- coding: utf-8 -*-
"""Motor de reproduccion de Caudal (libmpv).

Dos motores de audio (para el fundido entre canciones) y los motores de video
que crean las pantallas que muestran imagen (la vista grande y el mini
reproductor). Todo pasa por `Reproductor`, que lleva la cola como Spotify:

  - la secuencia del contexto (album, lista, radio...) con su orden aleatorio,
  - "Siguiente en tu cola": lo que anadiste a mano, que suena antes,
  - reproduccion automatica: al acabarse, sigue con canciones parecidas.

Lo ya descargado suena desde el disco (sin internet); lo demas se pide a
YouTube en la mejor calidad, sin anuncios y en segundo plano.
"""

import json
import os
import random
import re
import threading
import time
from collections import deque

from PySide6.QtCore import QObject, QTimer, Signal

from . import karaoke_audio
from . import catalogo, eq_avanzado, mezcla_dj, mpv_carga, sonoridad, soundcloud
from . import elegir_letra
from .hilos import en_segundo_plano

FRECUENCIAS_EQ = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
PRESETS_EQ = {
    "Plano":          [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    "Graves potentes": [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
    "Agudos claros":  [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
    "Voces":          [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1],
    "Pop":            [-1, 1, 3, 4, 2, 0, -1, -1, 1, 2],
    "Rock":           [4, 3, 2, 0, -1, -1, 1, 3, 4, 4],
    "Electrónica":    [5, 4, 1, 0, -2, 1, 0, 2, 4, 5],
    "Reguetón":       [6, 5, 3, 1, 0, -1, 0, 2, 3, 3],
    "Hip hop":        [5, 4, 2, 3, -1, -1, 1, 0, 2, 3],
    "Clásica":        [3, 2, 1, 0, 0, 0, -1, -1, 1, 2],
    "Jazz":           [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
    "Acústica":       [3, 2, 1, 1, 2, 2, 3, 3, 2, 1],
    "Noche (suave)":  [-3, -2, -1, 0, 1, 1, 0, -1, -2, -3],
    "Altavoz pequeño": [-6, -4, 0, 3, 4, 3, 2, 1, 0, -2],
}

# (antiguo) nombres del super volumen de 0 a 4; ahora manda «Volumen máximo» (sonoridad.py)
NOMBRES_SUPER_VOLUMEN = {0: "Apagado", 1: "Fuerte", 2: "Muy fuerte", 3: "Fiesta", 4: "Máximo"}
# lo que se ve en los menús: apagado y los tres niveles
NOMBRES_VOLUMEN_MAXIMO = {"no": "Apagado", **sonoridad.NOMBRES_NIVEL}

CATEGORIAS_MUSICA = ["music_offtopic"]
CATEGORIAS_VIDEO = ["sponsor", "selfpromo", "interaction", "music_offtopic"]

NOMBRES_SALTO = {
    "music_offtopic": "parte sin música",
    "sponsor": "patrocinio",
    "selfpromo": "autopromoción",
    "interaction": "recordatorio de suscripción",
    "intro": "intro",
    "outro": "final",
}


# ---------------------------------------------------------------- transiciones DJ
# Al pasar de una cancion a otra se recorta el silencio del final de la que
# acaba y el del principio de la que entra. Primero manda SponsorBlock
# ("music_offtopic": intros habladas y finales sin musica); si no hay datos, se
# escucha el principio y el final con el silencedetect de ffmpeg.

UMBRAL_SILENCIO = "-45dB"
SILENCIO_MINIMO = 0.35       # segundos seguidos bajo el umbral para contar
TRAMO_INICIO = 15.0          # cuanto se escucha del principio
TRAMO_FINAL = 30.0           # y del final
RECORTE_MAX_INICIO = 15.0    # nunca se salta mas que esto al entrar
RECORTE_MINIMO = 0.4         # por debajo de esto no merece la pena recortar
FUNDIDO_DJ_CORTO = 1.2       # fundido minimo al saltar un silencio sin crossfade
APAGADO_SUAVE_SEG = 30.0     # el temporizador baja el volumen estos ultimos segundos
AVISO_POSICION_SEG = 0.2     # la interfaz se entera de la posicion a ~5 avisos/s como mucho
SALTO_POSICION_SEG = 0.75    # (salvo un salto: buscar, cambio de pista), la letra interpola sola


def analizar_silencedetect(texto, desplazamiento=0.0, tramo=None):
    """Lee la salida de `silencedetect` y devuelve [(inicio, fin o None), ...]
    en segundos de la cancion. `desplazamiento` es donde empezo a escucharse;
    si ffmpeg ya dio tiempos absolutos (mayores que el tramo) no se suma."""
    import re
    silencios = []
    abierto = None
    for linea in (texto or "").splitlines():
        m = re.search(r"silence_start:\s*(-?[\d.]+)", linea)
        if m:
            abierto = max(0.0, float(m.group(1)))
            continue
        m = re.search(r"silence_end:\s*(-?[\d.]+)", linea)
        if m:
            fin = float(m.group(1))
            silencios.append((abierto if abierto is not None else 0.0, fin))
            abierto = None
    if abierto is not None:
        silencios.append((abierto, None))     # el silencio llega hasta el final
    if not desplazamiento:
        return silencios
    absolutos = tramo is not None and any(
        (f or i) > tramo + 2 for i, f in silencios)
    if absolutos:
        return silencios
    return [(i + desplazamiento, None if f is None else f + desplazamiento)
            for i, f in silencios]


def bordes_de_musica(duracion, segmentos=(), silencios_inicio=(), silencios_final=()):
    """Donde empieza y donde acaba de verdad la musica: (inicio, fin).

    Sin datos (o si el recorte dejaria la cancion en casi nada) devuelve
    (0, duracion), que es no recortar."""
    dur = float(duracion or 0)
    if dur <= 0:
        return 0.0, 0.0
    inicio, fin = 0.0, dur
    for ini, fi, cat in segmentos or ():
        if cat and cat != "music_offtopic":
            continue
        if ini <= 1.5 and fi < dur * 0.5:
            inicio = max(inicio, float(fi))
        if fi >= dur - 2.0 and ini > dur * 0.5:
            fin = min(fin, float(ini))
    for ini, fi in silencios_inicio or ():
        if ini <= 0.3 and fi is not None:
            inicio = max(inicio, float(fi))
            break
    for ini, fi in silencios_final or ():
        if ini > dur * 0.5 and (fi is None or fi >= dur - 0.5):
            fin = min(fin, float(ini))
            break
    inicio = min(inicio, RECORTE_MAX_INICIO)
    if inicio < RECORTE_MINIMO:
        inicio = 0.0
    if dur - fin < RECORTE_MINIMO:
        fin = dur
    if fin - inicio < max(20.0, dur * 0.4):
        return 0.0, dur
    return round(inicio, 2), round(fin, 2)


def _ffmpeg_exe():
    from .config import ruta_ffmpeg
    carpeta = ruta_ffmpeg()
    if not carpeta:
        return ""
    for nombre in ("ffmpeg.exe", "ffmpeg"):
        ruta = os.path.join(carpeta, nombre)
        if os.path.exists(ruta):
            return ruta
    return ""


def sondear_silencios(fuente, desde, tramo, exe=None):
    """Escucha un tramo de la cancion con ffmpeg (sin ventana y con la prioridad
    mas baja del sistema) y devuelve sus silencios."""
    import subprocess
    exe = exe or _ffmpeg_exe()
    if not exe or not fuente:
        return []
    origen = fuente.get("archivo") or fuente.get("audio_url") or fuente.get("url")
    if not origen:
        return []
    cmd = [exe, "-hide_banner", "-nostats", "-nostdin", "-loglevel", "info"]
    if not fuente.get("archivo"):
        cab = fuente.get("cabeceras") or {}
        if cab.get("User-Agent"):
            cmd += ["-user_agent", cab["User-Agent"]]
        otras = "".join(f"{k}: {v}\r\n" for k, v in cab.items()
                        if v and k.lower() not in ("user-agent", "accept-encoding"))
        if otras:
            cmd += ["-headers", otras]
        cmd += ["-rw_timeout", "15000000"]
    if desde > 0:
        cmd += ["-ss", f"{desde:.2f}"]
    cmd += ["-t", f"{tramo:.2f}", "-i", origen, "-vn", "-sn", "-dn",
            "-af", f"silencedetect=n={UMBRAL_SILENCIO}:d={SILENCIO_MINIMO}",
            "-f", "null", "-"]
    banderas = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    banderas |= getattr(subprocess, "IDLE_PRIORITY_CLASS", 0)
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, errors="replace",
                           timeout=40, creationflags=banderas)
    except (OSError, subprocess.SubprocessError):
        return []
    return analizar_silencedetect(r.stderr, desde, tramo)


def calcular_bordes(fuente, duracion, video_id="", segmentos=None):
    """Trabajo de fondo: (inicio, fin) de la musica de una pista."""
    dur = float(duracion or 0)
    if dur <= 20:
        return 0.0, dur
    if segmentos is None:
        segmentos = catalogo.segmentos_a_saltar(video_id, CATEGORIAS_MUSICA) if video_id else []
    inicio, fin = bordes_de_musica(dur, segmentos)
    exe = _ffmpeg_exe()
    s_ini, s_fin = [], []
    if exe:
        if inicio == 0:
            s_ini = sondear_silencios(fuente, 0.0, TRAMO_INICIO, exe)
        if fin >= dur:
            desde = max(0.0, dur - TRAMO_FINAL + 2)
            s_fin = sondear_silencios(fuente, desde, TRAMO_FINAL, exe)
    return bordes_de_musica(dur, segmentos, s_ini, s_fin)


def _edl(video_url, audio_url):
    """Une la pista de imagen y la de sonido en una sola fuente, como hace mpv
    con YouTube: es lo que permite 4K/8K (YouTube los sirve por separado)."""
    def esc(u):
        return f"%{len(u.encode('utf-8'))}%{u}"
    return ("edl://!new_stream;!no_clip;!no_chapters;" + esc(video_url)
            + ";!new_stream;!no_clip;!no_chapters;" + esc(audio_url))


class _Ordenes:
    """Las órdenes a un mpv, en un hilo suyo y en el orden en que se dieron.

    Hablarle a mpv es esperar a que su núcleo atienda: mientras abre un video o arma la pantalla tarda hasta
    segundo y medio (medido el 25/11/2026: 1,4 s para fijar el volumen al pasar a video), y esa espera era en
    el hilo que pinta. Ahora la interfaz deja la orden y sigue. Las que se repiten (volumen, velocidad) se
    juntan: solo va la última."""

    def __init__(self, nombre):
        self._cola = deque()         # (clave o None, función)
        self._hay = threading.Condition()
        self._trabajando = False
        self._fin = False
        self._hilo = threading.Thread(target=self._trabajar, name=f"mpv-{nombre}", daemon=True)
        self._hilo.start()

    def dar(self, funcion, clave=None):
        with self._hay:
            if self._fin:
                return
            if clave is not None and self._cola and self._cola[-1][0] == clave:
                self._cola[-1] = (clave, funcion)
            else:
                self._cola.append((clave, funcion))
            self._hay.notify_all()

    def _trabajar(self):
        while True:
            with self._hay:
                while not self._cola and not self._fin:
                    self._hay.wait()
                if not self._cola:
                    return
                _clave, funcion = self._cola.popleft()
                self._trabajando = True
            try:
                funcion()
            except Exception:  # noqa: BLE001 - una orden que mpv rechaza no para las demás
                pass
            with self._hay:
                self._trabajando = False
                self._hay.notify_all()

    def esperar(self, segundos=2.0):
        """Hasta que no quede nada por mandar (solo pruebas y cierre). True si terminó."""
        fin = time.monotonic() + segundos
        with self._hay:
            while self._cola or self._trabajando:
                resto = fin - time.monotonic()
                if resto <= 0:
                    return False
                self._hay.wait(resto)
        return True

    def acabar(self, ultima):
        """Nada más entra: se tira lo pendiente y se hace lo último."""
        with self._hay:
            self._cola.clear()
            self._cola.append((None, ultima))
            self._fin = True
            self._hay.notify_all()


class Motor(QObject):
    """Una instancia de mpv con sus avisos convertidos en senales de Qt.

    Nada de lo que llama la interfaz espera a mpv: las órdenes van por `_Ordenes` y lo que se pregunta
    (posición, duración, pausa, códec) sale de lo último que mpv avisó."""

    posicion = Signal(object)
    duracion = Signal(object)
    pausa = Signal(bool)
    esperando = Signal(bool)
    termino = Signal(str, str)        # (eof|error, detalle)
    cargado = Signal()
    params_video = Signal(object)
    tecla = Signal(str)

    def __init__(self, ajustes, wid=None, nombre="audio", padre=None):
        super().__init__(padre)
        self.ajustes = ajustes
        self.nombre = nombre
        self.es_video = wid is not None
        mpv = mpv_carga.modulo()
        if mpv is None:
            raise RuntimeError(mpv_carga.error() or "Falta el motor de reproducción (libmpv).")
        opciones = dict(
            ytdl=False, idle="yes", keep_open="no",
            input_default_bindings=False, input_vo_keyboard=False, osc=False,
            # caché de red: al audio le sobran 32/16 MiB (son ~30 min de música a 160 kb/s); el video
            # necesita más para que 4K no se corte
            cache="yes",
            demuxer_max_bytes="150MiB" if wid is not None else "32MiB",
            demuxer_max_back_bytes="50MiB" if wid is not None else "16MiB",
            demuxer_readahead_secs=40, audio_client_name="Caudal",
            volume_max=100, msg_level="all=no", network_timeout=12,
            # si la conexión se cae a mitad de canción, ffmpeg la retoma solo (sin cortar la música)
            stream_lavf_o="reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,"
                          "reconnect_on_http_error=5xx,reconnect_delay_max=4",
            audio_pitch_correction="yes",
            user_agent="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                       "(KHTML, like Gecko) Chrome/130.0 Safari/537.36",
        )
        if self.es_video:
            opciones.update(
                wid=str(int(wid)), vo="gpu", force_window="yes",
                hwdec="auto-safe" if ajustes["aceleracion"] else "no",
                keepaspect="yes", background="color", background_color="#000000",
                audio_display="no", input_cursor="yes", cursor_autohide=1500,
                sub_auto="no", sub_font_size=44, sub_border_size=2.5,
                hr_seek="yes", video_sync="audio",
            )
        else:
            opciones.update(vo="null", video="no", audio_display="no")
        # mpv exige el formato numerico de C, y Qt lo cambia al del sistema
        # (coma decimal en espanol): sin esto mpv_create devuelve nulo
        import locale
        try:
            locale.setlocale(locale.LC_NUMERIC, "C")
        except locale.Error:
            pass
        # las teclas multimedia las atiende la ventana (una sola vez para todos
        # los motores); si cada mpv se anunciara a Windows habria varias sesiones
        try:
            opciones["media_controls"] = "no"
            self.mpv = mpv.MPV(**opciones)
        except Exception:
            opciones.pop("media_controls", None)
            self.mpv = mpv.MPV(**opciones)

        self._cerrado = False
        self._ignorar_fin = 0
        self._cargando = False
        self._ordenes = _Ordenes(nombre)
        # cargas y saltos: el número del último pedido y el del último que mpv ya recibió (lo primero solo
        # lo escribe la interfaz y lo segundo, el hilo de este motor)
        self._carga_pedida = self._carga_hecha = 0
        self._salto_pedido = self._salto_hecho = 0
        self._pos = None                   # (segundo, instante en que lo dijo) de lo que suena
        self._dur = 0.0
        self._pausado = False
        self._vel = 1.0
        self._pos_aviso = 0.0              # cuándo se pasó la última posición a la interfaz
        self._audio_real = {"codec": None, "params": None, "bitrate": None}
        self._video_real = {}
        self.fuente = None
        self._af_base = ""
        self._espectro = False
        self._nivel = None                 # (RMS, pico) en dB: lo deja mpv por su aviso, nunca se lee a mano

        self.mpv.observe_property("time-pos", self._llego_posicion)
        self.mpv.observe_property("duration", self._llego_duracion)
        self.mpv.observe_property("pause", self._llego_pausa)
        self.mpv.observe_property("paused-for-cache",
                                  lambda _n, v: self._cargas or self._emitir(self.esperando, bool(v)))
        for prop, clave in (("audio-codec-name", "codec"), ("audio-params", "params"),
                            ("audio-bitrate", "bitrate")):
            self.mpv.observe_property(prop, lambda _n, v, c=clave: self._audio_real.__setitem__(c, v))
        if self.es_video:
            self.mpv.observe_property("video-params",
                                      lambda _n, v: self._emitir(self.params_video, v or {}))

        @self.mpv.event_callback("end-file")
        def _fin(evento):
            datos = evento.as_dict() if hasattr(evento, "as_dict") else {}
            razon = datos.get("reason", b"")
            razon = razon.decode() if isinstance(razon, bytes) else str(razon)
            if self._cargas:
                return                    # el final de lo anterior: ya se pidió otra cosa
            if razon == "eof":
                self._emitir(self.termino, "eof", "")
            elif razon == "error":
                detalle = datos.get("file_error", b"")
                detalle = detalle.decode() if isinstance(detalle, bytes) else str(detalle)
                self._emitir(self.termino, "error", detalle)

        @self.mpv.event_callback("file-loaded")
        def _cargado(_evento):
            if not self._cargas:
                self._emitir(self.cargado)

        # teclas multimedia que llegan por los controles de Windows (SMTC) y
        # clics sobre el video
        for t in ("PLAY", "PAUSE", "PLAYPAUSE", "STOP", "NEXT", "PREV",
                  "MBTN_LEFT", "MBTN_LEFT_DBL", "WHEEL_UP", "WHEEL_DOWN",
                  "MBTN_RIGHT"):
            self._ordenes.dar(lambda t=t: self.mpv.register_key_binding(t, self._hacer_tecla(t)))

    # ---- lo que avisa mpv (en su hilo: solo se guarda y se pasa)

    @property
    def _cargas(self):
        """¿Hay una carga pedida que mpv aún no recibió? (lo que avise mientras es de lo anterior)."""
        return self._carga_pedida != self._carga_hecha

    def _llego_posicion(self, _n, v):
        if self._cargas or self._salto_pedido != self._salto_hecho:
            return                        # posiciones de antes de lo que se acaba de pedir
        ahora = time.monotonic()
        if v is None:
            self._pos = None
        else:
            self._pos = (float(v), ahora)
            # ~25 por segundo le bastan a la interfaz (mpv avisa en cada trozo de audio o cuadro)
            if ahora - self._pos_aviso < 0.036:
                return
            self._pos_aviso = ahora
        self._emitir(self.posicion, v)

    def _llego_duracion(self, _n, v):
        if self._cargas:
            return
        self._dur = float(v or 0.0)
        self._emitir(self.duracion, v)

    def _llego_pausa(self, _n, v):
        if self._cargas:
            return
        self._pausado = bool(v)
        self._emitir(self.pausa, bool(v))

    def orden(self, funcion, clave=None):
        """Le da una orden a mpv sin esperarlo: `funcion(mpv)` corre en el hilo de este motor."""
        self._ordenes.dar(lambda: funcion(self.mpv), clave)

    def esperar_ordenes(self, segundos=2.0):
        """Hasta que mpv haya recibido todo lo pedido (para las pruebas)."""
        return self._ordenes.esperar(segundos)

    def _poner(self, propiedad, valor, clave=None):
        def hacer(m):
            m[propiedad] = valor
        self.orden(hacer, clave)

    def _emitir(self, senal, *args):
        """Los avisos de mpv llegan desde su hilo; si Caudal ya se esta
        cerrando y el objeto no existe, se descartan en silencio."""
        if self._cerrado:
            return
        try:
            senal.emit(*args)
        except RuntimeError:
            self._cerrado = True

    def _hacer_tecla(self, nombre):
        def manejar(estado, _nombre, _char=None, _escalado=None, _arg=None):
            # estado: "d-" pulsada, "u-" soltada, "p-" pulsacion completa
            if estado and estado[0] in ("d", "p"):
                self._emitir(self.tecla, nombre)
        return manejar

    # ------------------------------------------------------------ control

    def cargar(self, fuente, inicio=0.0, pausado=False):
        """fuente: {"archivo"} o {"url", "audio_url", "cabeceras", "titulo"}."""
        self.fuente = fuente
        self._carga_pedida += 1
        num = self._carga_pedida
        self._pos = None
        self._dur = 0.0
        self._pausado = bool(pausado)
        self._audio_real = {"codec": None, "params": None, "bitrate": None}
        self._ordenes.dar(lambda: self._cargar_ya(num, dict(fuente), inicio, pausado))
        if fuente.get("subtitulo_url") and self.es_video:
            QTimer.singleShot(800, lambda: self.poner_subtitulo(fuente.get("subtitulo_url")))

    def _cargar_ya(self, num, fuente, inicio, pausado):
        """En el hilo de este motor."""
        try:
            if num != self._carga_pedida:
                return                       # ya se pidió otra cosa encima: esta ni se abre
            opciones = {}
            if inicio and inicio > 1:
                opciones["start"] = f"{inicio:.2f}"
            # el titulo va como propiedad y no como opcion de loadfile: las opciones
            # viajan separadas por comas y "KAROL G, Nicki Minaj" las rompia
            try:
                self.mpv["force-media-title"] = fuente.get("titulo") or ""
            except Exception:
                pass
            try:
                self.mpv.pause = bool(pausado)
            except Exception:
                pass
            if fuente.get("archivo"):
                destino = fuente["archivo"]
            else:
                cab = fuente.get("cabeceras") or {}
                campos = [f"{k}: {v}" for k, v in cab.items()
                          if k.lower() not in ("user-agent", "accept-encoding") and v]
                try:
                    self.mpv["http-header-fields"] = campos
                except Exception:
                    pass
                if cab.get("User-Agent"):
                    try:
                        self.mpv["user-agent"] = cab["User-Agent"]
                    except Exception:
                        pass
                if fuente.get("audio_url") and self.es_video:
                    destino = _edl(fuente["url"], fuente["audio_url"])
                else:
                    destino = fuente["url"]
            self.mpv.loadfile(destino, "replace", **opciones)
        finally:
            self._carga_hecha = num

    def poner_subtitulo(self, url):
        def hacer(m):
            if url:
                m.command("sub-add", url, "select")
            else:
                m["sid"] = "no"
        self.orden(hacer)

    def detener(self):
        self.orden(lambda m: m.command("stop"))
        self._pos = None
        self.fuente = None

    def pausar(self, si=True):
        self._anclar()                     # al reanudar, el reloj cuenta desde ahora (no desde el último aviso)
        self._pausado = bool(si)

        def hacer(m):
            m.pause = bool(si)
        self.orden(hacer, "pausa")

    def en_pausa(self):
        return bool(self._pausado)

    def buscar(self, segundos):
        s = max(0.0, float(segundos))
        if self._pos is not None:
            self._pos = (s, time.monotonic())
        self._salto_pedido += 1
        num = self._salto_pedido

        def saltar(m):
            try:
                m.command("seek", s, "absolute+exact")
            finally:
                self._salto_hecho = num
        self.orden(saltar, "buscar")

    def posicion_actual(self, tope=0.5):
        """Dónde va ahora mismo: lo último que dijo mpv más lo que pasó desde entonces (como mucho
        `tope` segundos: si mpv calla más, algo lo frena; el DJ, que necesita la cuenta seguida, pide más)."""
        p = self._pos
        if p is None:
            return 0.0
        pasado = 0.0 if self._pausado else min(tope, max(0.0, time.monotonic() - p[1]))
        return p[0] + pasado * self._vel

    def _anclar(self, tope=0.5):
        """Fija lo calculado como último aviso (antes de cambiar la pausa o la velocidad): así la cuenta
        siguiente usa la velocidad nueva solo desde ahora."""
        if self._pos is not None:
            self._pos = (self.posicion_actual(tope=tope), time.monotonic())

    def duracion_actual(self):
        return float(self._dur or 0.0)

    def fijar_volumen(self, v):
        self._poner("volume", max(0.0, min(100.0, float(v))), "volumen")

    def fijar_velocidad(self, v):
        if abs(float(v) - self._vel) > 1e-9:
            self._anclar(tope=2.0)
        self._vel = float(v)
        self._poner("speed", float(v), "velocidad")

    def fijar_filtros(self, af):
        self._af_base = af or ""
        self._poner_cadena()

    def comando_filtro(self, etiqueta, comando, valor, objetivo):
        """`af-command`: cambia al momento un filtro con etiqueta (sin rehacer la cadena). Las órdenes
        repetidas al mismo filtro se juntan: solo va la última."""
        def hacer(m):
            m.command("af-command", etiqueta, comando, str(valor), objetivo)
        self.orden(hacer, f"afc:{etiqueta}:{objetivo}:{comando}")

    @property
    def velocidad(self):
        return float(self._vel)

    def pts_audio(self):
        """El segundo que suena AHORA MISMO por el altavoz: mpv lo calcula al pedirlo, descontando lo que
        aún está en camino (exacto al milisegundo; `time-pos` en cambio llega a saltos y con retraso).
        Puede esperar a mpv un momento: no llamarlo desde la interfaz (lo usa el hilo del DJ)."""
        if self._cerrado or self._cargando:
            return None
        try:
            v = self.mpv._get_property("audio-pts")
        except Exception:  # noqa: BLE001 - sin audio todavía, cerrando...
            return None
        return float(v) if isinstance(v, (int, float)) else None

    # El visualizador mide el nivel del audio con un filtro de medición (astats, sin tocar el sonido)
    # que se añade al final de la cadena solo mientras el visualizador está abierto.
    MEDIDOR = ("@vis:lavfi=[astats=metadata=1:reset=1:length=0.05:measure_perchannel=none:"
               "measure_overall=RMS_level+Peak_level]")
    OPCIONALES = ("@djr:",)                # entradas de la cadena que se pueden quitar si mpv las rechaza

    def _poner_cadena(self):
        base = self._af_base
        af = base
        if self._espectro and not self.es_video:
            af = f"{af},{self.MEDIDOR}" if af else self.MEDIDOR

        def hacer(m):
            try:
                m.af = af
            except Exception:
                self._espectro = False
                # el estirador del DJ es opcional (si este mpv no lo trae, mpv estira con el suyo)
                sin_opcional = ",".join(p for p in base.split(",") if not p.startswith(self.OPCIONALES))
                for intento in (base, sin_opcional, ""):
                    try:
                        m.af = intento
                        break
                    except Exception:  # noqa: BLE001
                        continue
        self.orden(hacer, "filtros")

    def fijar_espectro(self, si):
        si = bool(si)
        if si == self._espectro:
            return
        self._espectro = si
        self._nivel = None
        # El nivel llega por el aviso de mpv (una copia hecha por el propio mpv). Leer
        # "af-metadata" a mano mientras se rehace la cadena de filtros (al tocar el ecualizador o el
        # volumen) lee memoria ya liberada y tumba la app.

        def mirar(m):
            if si:
                m.observe_property("af-metadata/vis", self._al_medir)
            else:
                m.unobserve_property("af-metadata/vis", self._al_medir)
        self.orden(mirar)
        self._poner_cadena()

    def _al_medir(self, _nombre, md):
        """Hilo de mpv: solo guarda el número (nada de señales ni lecturas desde aquí)."""
        if not self._espectro or self._cerrado or not md:
            return
        try:
            self._nivel = (float(md["lavfi.astats.Overall.RMS_level"]),
                           float(md["lavfi.astats.Overall.Peak_level"]))
        except (KeyError, TypeError, ValueError):
            pass

    def nivel_audio(self):
        """(RMS, pico) en dB del último trozo de audio, o None si el medidor no está puesto o aún no midió."""
        if not self._espectro or self._cerrado:
            return None
        return self._nivel

    def info_audio(self):
        """Lo que mpv avisó del audio que suena: códec, tasa, formato y tasa de bits (o {})."""
        return {} if self._cerrado else dict(self._audio_real)

    def fijar_aceleracion(self, si):
        if self.es_video:
            self._poner("hwdec", "auto-safe" if si else "no")

    def info_video(self):
        """Lo último leído del video (tamaño, decodificador, cuadros perdidos); la lectura siguiente queda
        pedida: quien pregunta cada 2 s siempre tiene un dato fresco y nunca espera."""
        if not self.es_video or self._cerrado:
            return {}

        def leer(m):
            vp = m.video_params or {}
            self._video_real = {"ancho": vp.get("w"), "alto": vp.get("h"), "hwdec": m.hwdec_current or "no",
                                "fps": m.container_fps or 0, "caidos": m.frame_drop_count or 0}
        self.orden(leer, "leer-video")
        return dict(self._video_real)

    def cerrar(self, al_terminar=None, esperar=True):
        """Apaga mpv sin colgar la salida. `esperar`: hasta 1,5 s (al salir de Caudal; si tarda más se deja
        atrás). Sin esperar, `al_terminar` se llama cuando ya está apagado, DESDE SU HILO."""
        self._cerrado = True
        self._apagado = listo = threading.Event()

        def apagar():
            try:
                self.mpv.command("stop")
            except Exception:
                pass
            try:
                self.mpv.terminate()
            except Exception:
                pass
            listo.set()
            if al_terminar is not None:
                try:
                    al_terminar()
                except Exception:  # noqa: BLE001
                    pass
        self._ordenes.acabar(apagar)
        if esperar:
            listo.wait(1.5)


class EstadoSesion:
    """Lo que comparten la interfaz y el hilo que guarda la sesión (solo Python, sin Qt): cada
    guardado lleva un número y nunca se pisa uno más nuevo con uno más viejo."""

    def __init__(self):
        # `cerrojo` solo protege los números (lo toma la interfaz: nunca se tiene mientras se escribe);
        # `escritor` pone en fila las escrituras al disco (solo lo toman los hilos que escriben y el
        # guardado final). Antes un solo cerrojo cubría también la escritura y la interfaz esperaba al
        # disco al pedir un número nuevo: hasta 1,8 s en trabones.txt con un disco lento.
        self.cerrojo = threading.Lock()
        self.escritor = threading.Lock()
        self.gen = 0
        self.escrita = 0
        self.texto = None        # lo último escrito (para no reescribir lo mismo en pausa)

    def nueva(self):
        with self.cerrojo:
            self.gen += 1
            return self.gen


def _escribir_sesion_aparte(estado, archivo, texto, gen):
    """En su hilo, con su propia conexión: escribe la sesión si nadie guardó una más nueva."""
    import sqlite3
    with estado.escritor:
        with estado.cerrojo:
            if gen <= estado.escrita:
                return
        try:
            con = sqlite3.connect(archivo, timeout=15)
            try:
                con.execute("INSERT OR REPLACE INTO estado (clave, valor) VALUES (?,?)",
                            ("sesion", texto))
                con.commit()
            finally:
                con.close()
            with estado.cerrojo:
                estado.escrita = max(estado.escrita, gen)
                estado.texto = texto
        except Exception:  # noqa: BLE001 - la próxima vez se reintenta
            pass


class Reproductor(QObject):
    _sesion_estado = None            # EstadoSesion (se crea al primer guardado)

    pista_cambio = Signal(object)
    estado_cambio = Signal(str)            # cargando | sonando | pausa | parado
    posicion_cambio = Signal(float)
    duracion_cambio = Signal(float)
    cola_cambio = Signal()
    mix_cambio = Signal()                  # la ficha de lo que sigue solo («Populares», «Descubrir»)
    modo_cambio = Signal(str)              # audio | video
    calidad_cambio = Signal(object)        # datos del stream que suena
    audio_real_cambio = Signal(object)     # códec y tasa del audio que mpv decodifica de verdad
    aviso = Signal(str)
    error = Signal(str)
    temporizador_cambio = Signal(object)   # segundos restantes o None
    video_listo = Signal(object)           # fuente lista para la vista de video

    def __init__(self, ajustes, coleccion, padre=None):
        super().__init__(padre)
        self.ajustes = ajustes
        self.coleccion = coleccion
        self.disponible = mpv_carga.modulo() is not None
        self.motivo_no_disponible = mpv_carga.error()

        self.audio = []                   # dos motores de audio
        self.activo = 0
        self.videos = {}                  # nombre -> Motor de video
        self.destino_video = "principal"

        self.modo = "audio"
        self.actual = None
        self.secuencia = []
        self.original = []
        self.pos = -1
        self.proximas = []
        self.contexto = None
        self.estado = "parado"
        self._duracion = 0.0
        self._posicion = 0.0
        self._gen = 0
        self._fuente = None
        self._segmentos = []
        self._escucha_registrada = False
        self._buscando_radio = False
        self.tipo_mix = "todo"
        self._mix_pendiente = ""
        self._fundido = None
        self._ultimo_guardado = 0.0
        self._sesion_estado = EstadoSesion()
        self._calidad_forzada = None
        self._traspaso = None
        self._est_carga = 1.5           # segundos que suele tardar en abrir un video

        self.volumen = int(ajustes["volumen"])
        self.velocidad = float(ajustes["velocidad"] or 1.0)
        self.aleatorio = bool(ajustes["aleatorio"])
        self.repetir = ajustes["repetir"] or "no"

        self._temporizador = QTimer(self)
        self._temporizador.setInterval(1000)
        self._temporizador.timeout.connect(self._tic_temporizador)
        self._apagar_en = None            # time.time() objetivo
        self._apagar_al_final = False
        self._factor_suave = 1.0          # 1 = volumen normal; baja al final del temporizador

        self._bordes = {}                 # clave de pista -> (inicio, fin) de la musica
        self._salto_dj = -1               # gen en la que ya se salto el silencio final
        self.plan_mezcla = {}             # clave de pista -> paso del Mezclador hacia la siguiente
        self.plan_marcas = {}             # clave -> {"entrada","salida","eq"} del Mezclador
        self.plan_analisis = {}           # clave -> análisis (BPM, compás) que trae el Mezclador
        self._an_cache = {}               # análisis leídos de la caché (None = no hay)
        self._af = {}                     # filtros que lleva puestos cada motor
        self._prueba = None               # prueba de un paso del Mezclador en marcha

        self._pasos_fundido = QTimer(self)
        self._pasos_fundido.setInterval(50)
        self._pasos_fundido.timeout.connect(self._paso_fundido)
        # transiciones finas (a golpe, con las rejillas del análisis) y DJ en vivo: dj_vivo.py
        from .dj_vivo import DjFino
        self.dj = DjFino(self)
        self.dj.aviso.connect(self.aviso)

        if self.disponible:
            try:
                self._crear_audio()
            except Exception as e:  # noqa: BLE001
                self.disponible = False
                self.motivo_no_disponible = str(e)

        # descarga inteligente: tus me gusta y lo mas escuchado, sin molestar
        self.descarga_inteligente = None
        try:
            from .descarga_inteligente import DescargaInteligente
            self.descarga_inteligente = DescargaInteligente(ajustes, coleccion, self, padre=self)
            self.descarga_inteligente.iniciar()
        except Exception:  # noqa: BLE001 - nunca debe impedir que suene la musica
            self.descarga_inteligente = None

        # enviar a Chromecast / altavoces con Google Cast (ver cast.py)
        from .cast import ControlCast, anfitrion_de
        self.cast = ControlCast(anfitrion_de(self), padre=self)

    # ------------------------------------------------------------ motores

    def _crear_audio(self):
        for i in range(2):
            m = Motor(self.ajustes, None, f"audio{i}", self)
            self._conectar_motor(m)
            self.audio.append(m)
        self.aplicar_sonido()

    def _conectar_motor(self, m):
        m.posicion.connect(lambda v, m=m: self._al_posicion(m, v))
        m.duracion.connect(lambda v, m=m: self._al_duracion(m, v))
        m.pausa.connect(lambda p, m=m: self._al_pausa(m, p))
        m.esperando.connect(lambda e, m=m: self._al_esperar(m, e))
        m.termino.connect(lambda r, d, m=m: self._al_terminar(m, r, d))
        m.cargado.connect(lambda m=m: self._al_cargar(m))
        m.tecla.connect(self._al_tecla)

    def registrar_video(self, nombre, wid):
        """Las pantallas de video se presentan aqui con su ventana nativa."""
        if not self.disponible:
            return None
        if nombre in self.videos:
            return self.videos[nombre]
        m = Motor(self.ajustes, wid, f"video-{nombre}", self)
        self._conectar_motor(m)
        self.videos[nombre] = m
        self.aplicar_sonido()
        return m

    def soltar_video(self, nombre, al_terminar=None):
        """Una pantalla que se cierra (p. ej. la escena de escritorio) suelta su motor. Con `al_terminar` no
        se espera: se avisa (desde otro hilo) cuando mpv ya dejó la ventana."""
        m = self.videos.pop(nombre, None)
        if self.destino_video == nombre:
            self.destino_video = "principal"
        if m is not None:
            if self._traspaso and self._traspaso.get("saliente") is m:
                self._traspaso = None
            if al_terminar is None:
                m.cerrar()
            else:
                m.cerrar(al_terminar=al_terminar, esperar=False)
        elif al_terminar is not None:
            al_terminar()

    def motor_actual(self):
        if self.modo == "video":
            # sin pantalla todavia no hay motor: la vista lo crea y arranca el video
            return self.videos.get(self.destino_video)
        if self.audio:
            return self.audio[self.activo]
        return None

    def fuente_sonando(self):
        """(modo, copia de la fuente) de lo que suena ahora, o None mientras no hay nada cargado.
        La usa la sincronía de la letra para escuchar el MISMO audio que suena (en video, el videoclip,
        que puede ser otra versión que el audio)."""
        m = self.motor_actual()
        f = getattr(m, "fuente", None) if m is not None else None
        if not f or self._traspaso:
            return None
        return self.modo, dict(f)

    def _todos(self):
        return list(self.audio) + list(self.videos.values())

    # ------------------------------------------------------------ calidad real y nivel (visualizador)

    def _al_audio_real(self, m):
        """Lee en el hilo de la interfaz qué audio decodifica mpv (se llama al cargar la canción).
        Nada de esto corre en el hilo de eventos de mpv: leer o avisar desde ahí puede chocar con
        el motor y tumbar la app."""
        if getattr(m, "_cerrado", True):
            return
        if m is self.motor_actual() and not self._traspaso:
            datos = m.info_audio()
            if datos.get("codec") or datos.get("params"):
                self.audio_real_cambio.emit(datos)

    def activar_espectro(self, si):
        """Pone o quita el medidor de nivel en los motores de audio (el visualizador lo pide al abrirse)."""
        for m in self.audio:
            m.fijar_espectro(si)

    def nivel_audio(self):
        """(RMS, pico) en dB de lo que suena ahora, o None (sin medidor, en pausa o sin motor)."""
        m = self.motor_actual()
        return m.nivel_audio() if m is not None and m in self.audio else None

    # ------------------------------------------------------------ sonido

    def _premium(self):
        """¿Tiene beneficios de donador? (lo conecta la ventana; sin ella, no)."""
        f = getattr(self, "consultar_premium", None)
        try:
            return bool(f()) if f else False
        except Exception:  # noqa: BLE001
            return False

    def _cache_sonoridad(self):
        c = getattr(self, "_sonoridad", None)
        if c is None:
            c = self._sonoridad = sonoridad.CacheSonoridad(getattr(self, "coleccion", None))
        return c

    def medida_de(self, pista=None, fuente=None):
        """(LUFS, pico) ya medidos de esa canción, o None."""
        return self._cache_sonoridad().leer(sonoridad.clave_de(fuente, pista))

    def ganancia_actual(self, pista=None, fuente=None):
        """dB que «Volumen máximo» le da a esa canción (sin contar el ecualizador)."""
        nivel = sonoridad.nivel_efectivo(self.ajustes)
        medida = self.medida_de(pista, fuente) if nivel else None
        return sonoridad.ganancia_db(nivel, *(medida or (None, None)), extra_db=self._previa()[0])

    def _previa(self):
        """(dB antes del ecualizador, partes del ecualizador) del ecualizador que suena."""
        if eq_avanzado.activo(self.ajustes, self._premium()):
            bandas = self.ajustes["eq_av_bandas"]
            return (eq_avanzado.ganancia_previa(bandas, self.ajustes["eq_av_preamp"]),
                    eq_avanzado.partes_filtro(bandas))
        if not self.ajustes["ecualizador"]:
            return 0.0, []
        bandas = list(self.ajustes["eq_bandas"] or [])[:10]
        partes = [f"equalizer=f={f}:t=o:w=1:g={float(g):.1f}"
                  for f, g in zip(FRECUENCIAS_EQ, bandas) if g]
        # margen para que al subir bandas no sature
        previa = -max(bandas) * 0.6 if any(g > 0 for g in bandas) else 0.0
        return previa, partes

    def fijar_karaoke(self, voz="original", tono=0):
        """Voz de la canción y tono del karaoke (no se guarda: al salir del karaoke todo vuelve a sonar normal)."""
        nuevo = (voz, karaoke_audio.tono_valido(tono))
        nuevo = None if nuevo == ("original", 0) else nuevo
        if nuevo == getattr(self, "_karaoke", None):
            return
        self._karaoke = nuevo
        self.aplicar_sonido()

    # ---- Modo ensayo (ensayo_audio.py / ui/ensayo.py): un tramo de filtros propio, con etiqueta «@ensayo» para
    # cambiarlo al momento con af-command, y, si la canción ya está separada, su FLAC de partes en lugar de la
    # fuente normal. Solo para ESA pista: la siguiente de la cola suena como siempre.
    def fijar_ensayo(self, pista=None, af="", af_partes="", archivo=None, recargar=False, aplicar=True):
        """`af`: filtros con la fuente normal; `af_partes`: con `archivo` (las partes separadas, solo en modo
        audio). `pista=None` lo quita. `recargar`: vuelve a abrir la canción en el mismo segundo (al pasar de la
        fuente normal a las partes o al revés). `aplicar=False` solo lo recuerda (tras un af-command)."""
        antes = getattr(self, "_ensayo", None)
        self._ensayo = {"pista": pista, "af": af or "", "af_partes": af_partes or "",
                        "archivo": archivo} if pista is not None else None
        if recargar and self.actual is not None and self.estado != "parado":
            m = self.motor_actual()
            pausado = bool(m.en_pausa()) if m is not None else False
            pos = m.posicion_actual() if m is not None and m.posicion_actual() else self._posicion
            self._cargar(self.actual, inicio=max(0.0, float(pos)), pausado=pausado, mismo=True)
        elif aplicar and (antes or self._ensayo):
            self.aplicar_sonido()

    def _archivo_ensayo(self, pista):
        e = getattr(self, "_ensayo", None)
        if e and pista is not None and e["pista"] is pista and e["archivo"] and self.modo == "audio" \
                and os.path.exists(e["archivo"]):
            return e["archivo"]
        return None

    def _con_ensayo(self, pista, cadena):
        e = getattr(self, "_ensayo", None)
        if not e or pista is None or e["pista"] is not pista:
            return cadena
        tramo = e["af_partes"] if self._archivo_ensayo(pista) else e["af"]
        if not tramo:
            return cadena
        return f"{tramo},{cadena}" if cadena else tramo

    def cadena_filtros(self, pista=None, extra=(), fuente=None):
        """Los filtros de sonido de una canción: preamplificador/margen, ecualizador (el normal o el
        avanzado), `extra` (el de 3 bandas del Mezclador), modo noche, envolvente y, al final, el
        limitador de picos verdaderos que deja subir la ganancia de «Volumen máximo» sin recortar."""
        previa, partes = self._previa()
        partes = list(partes) + list(extra)
        k = getattr(self, "_karaoke", None)
        if k:
            partes = karaoke_audio.partes(*k) + partes
        nivel = sonoridad.nivel_efectivo(self.ajustes)
        # Igualar el volumen entre canciones SIN tocar el de dentro de cada una: una ganancia fija
        # por canción (lo medido con ebur128). Nada de loudnorm/dynaudnorm, que suben y bajan
        # dentro de la canción y se oye como si el volumen «respirara».
        ganancia = 0.0
        if nivel:
            medida = self.medida_de(pista, fuente)
            ganancia = sonoridad.ganancia_db(nivel, *(medida or (None, None)), extra_db=previa)
        total = round(previa + ganancia, 2)
        if abs(total) >= 0.05:
            partes.insert(0, f"volume={total:.2f}dB")
        if self.ajustes["modo_noche"]:
            # compresor suave: lo fuerte baja y lo bajo sube un poco, para escuchar de noche sin sustos
            partes.append("acompressor=threshold=0.089:ratio=4:attack=20:release=300:makeup=2.5")
        if self.ajustes["sonido_envolvente"]:
            # un poco de mezcla entre canales y retardo: el sonido se abre, sin tocar el tono
            partes.append("stereowiden=delay=20:feedback=0.25:crossfeed=0.25:drymix=0.85")
        if nivel or self.ajustes["modo_noche"] or self.ajustes["sonido_envolvente"] or total > 0:
            partes += sonoridad.partes_limitador()
        cadena = "lavfi=[" + ",".join(partes) + "]" if partes else ""
        # por la clase (no por self): hay quien toma prestado este método en un objeto sin el modo ensayo
        return Reproductor._con_ensayo(self, pista, cadena)

    def _medir_sonoridad(self, fuente, pista):
        """Mide la canción en segundo plano (una sola vez: queda guardado) para darle su ganancia."""
        if not fuente or sonoridad.nivel_efectivo(self.ajustes) is None:
            return
        clave = sonoridad.clave_de(fuente, pista)
        midiendo = self.__dict__.setdefault("_midiendo", set())
        if not clave or clave in midiendo or self.medida_de(pista, fuente) is not None:
            return
        midiendo.add(clave)

        def listo(medida):
            midiendo.discard(clave)
            if not medida:
                return
            self._cache_sonoridad().guardar(clave, medida)
            # si es lo que suena, su ganancia entra ya (una vez; las siguientes ya llegan medidas)
            if self.actual is None or sonoridad.clave_de(self._fuente, self.actual) != clave:
                return
            if self._fundido is None and self.modo == "audio":
                m = self.motor_actual()
                if m is not None:
                    self._poner_af(m, self._af_de_motor(m) or self.cadena_para(self.actual))
            elif self.modo == "video":
                self.aplicar_sonido()

        en_segundo_plano(sonoridad.medir, dict(fuente), ok=listo,
                         error=lambda _e: midiendo.discard(clave), dueno=self)

    def aplicar_sonido(self):
        actual = self.motor_actual()
        for m in self._todos():
            fino = self._af_de_motor(m)          # el DJ lleva este motor: su cadena con las ganancias puestas
            if fino:
                af = fino
            elif self._fundido is None and m is actual and self.actual is not None:
                af = self.cadena_para(self.actual) if self.modo == "audio" \
                    else self.cadena_filtros(self.actual)
            else:
                af = self.cadena_filtros(fuente=m.fuente)
            m.fijar_filtros(af)
            self._af[id(m)] = af
            m.fijar_velocidad(self._velocidad_de_motor(m))
        self._aplicar_volumen()

    def _af_de_motor(self, m):
        dj = getattr(self, "dj", None)
        return dj.af_de(m) if dj is not None else None

    def _velocidad_de_motor(self, m):
        """La del usuario, salvo el motor que el DJ lleva a otro tempo (mezcla o vuelta a su tempo)."""
        dj = getattr(self, "dj", None)
        v = dj.velocidad_de(m, self.velocidad) if dj is not None else None
        return self.velocidad if v is None else v

    def _vol(self):
        """Volumen que de verdad llega a mpv (el temporizador lo va bajando)."""
        return self.volumen * self._factor_suave

    def _aplicar_volumen(self):
        if self._fundido and self._fundido.get("fino"):
            # mezcla fina: los faders están en los filtros; las dos van al volumen del usuario
            for m in (self._fundido["saliente"], self._fundido["entrante"]):
                m.fijar_volumen(self._vol())
            return
        if self._fundido:
            return
        actual = self.motor_actual()
        for m in self._todos():
            m.fijar_volumen(self._vol() if m is actual else 0)

    def _poner_factor_suave(self, factor):
        factor = max(0.0, min(1.0, float(factor)))
        if abs(factor - self._factor_suave) < 0.004 and factor not in (0.0, 1.0):
            return
        if factor == self._factor_suave:
            return
        self._factor_suave = factor
        self._aplicar_volumen()

    def fijar_volumen(self, v):
        if self.cast.activo:
            return self.cast.fijar_volumen(max(0, min(100, int(v))) / 100)
        self.volumen = max(0, min(100, int(v)))
        self.ajustes["volumen"] = self.volumen
        self._aplicar_volumen()

    def fijar_velocidad(self, v, guardar=True):
        self.velocidad = max(0.25, min(3.0, float(v)))
        for m in self._todos():
            m.fijar_velocidad(self._velocidad_de_motor(m))
        if guardar:
            self.ajustes["velocidad"] = self.velocidad
            self.ajustes.guardar()
            self.aviso.emit(f"Velocidad {self.velocidad:g}×")

    # ------------------------------------------------------------ cola

    def reproducir_lista(self, pistas, inicio=0, contexto=None, aleatorio=None, modo=None,
                         plan=None, marcas=None, analisis=None):
        pistas = [p for p in pistas if p]
        if not pistas:
            return
        self.plan_mezcla = dict(plan or {})
        self.plan_marcas = dict(marcas or {})
        self.plan_analisis = dict(analisis or {})
        self._prueba = None
        if aleatorio is not None:
            self.aleatorio = bool(aleatorio)
            self.ajustes["aleatorio"] = self.aleatorio
        inicio = max(0, min(inicio, len(pistas) - 1))
        self.original = list(pistas)
        self.contexto = contexto
        if self.aleatorio:
            primera = pistas[inicio] if (aleatorio is None or inicio) else random.choice(pistas)
            resto = [p for p in pistas if p is not primera]
            random.shuffle(resto)
            self.secuencia = [primera] + resto
            self.pos = 0
        else:
            self.secuencia = list(pistas)
            self.pos = inicio
        if modo:
            self._poner_modo(modo)
        self._cargar(self.secuencia[self.pos])
        self.cola_cambio.emit()

    def reproducir_set(self, pistas, pasos, nombre="Mezcla", marcas=None, analisis=None):
        """Suena un set del Mezclador: en el orden dado y con los pasos a medida.
        `marcas` ({clave: entrada/salida/eq}) y `analisis` ({clave: BPM y compás})
        son opcionales: sin ellos suena como los sets de antes."""
        pistas = [p for p in pistas if p]
        if not pistas:
            return
        plan = mezcla_dj.plan_de_set(pistas, mezcla_dj.pasos_para(pistas, pasos))
        self.reproducir_lista(pistas, 0, {"tipo": "mezcla", "id": nombre, "titulo": nombre,
                                          "miniatura": pistas[0].get("miniatura") or ""},
                              aleatorio=False, modo="audio", plan=plan, marcas=marcas,
                              analisis=analisis)

    def probar_paso(self, a, b, paso, marcas=None, analisis=None):
        """Suena solo la unión de dos canciones: arranca poco antes de que empiece a
        entrar la segunda y se calla unos segundos después de que haya entrado."""
        if not a or not b:
            return
        paso = mezcla_dj.normalizar_paso(paso, a.get("duracion") or 0)
        clave = str(a.get("clave") or a.get("video_id") or "")
        self.plan_mezcla = {clave: paso} if clave else {}
        self.plan_marcas = dict(marcas or {})
        self.plan_analisis = dict(analisis or {})
        self._prueba = {"b": b, "paso": paso}
        self.aleatorio = False
        self.original = [a, b]
        self.secuencia = [a, b]
        self.pos = 0
        self.contexto = {"tipo": "mezcla", "id": "prueba", "titulo": "Prueba de mezcla"}
        self._poner_modo("audio")
        dur = float(a.get("duracion") or 0)
        marca = (self.plan_marcas.get(clave) or {}).get("salida")
        fin = float(marca) if marca else dur
        arranque = max(0.0, fin - paso["entra"] - 10.0)
        self._cargar(a, inicio=arranque)
        self.cola_cambio.emit()

    def probar_tramo(self, pista, inicio, segundos=12.0, contexto=None, aviso_fin="Fin de la prueba de la mezcla"):
        """Suena `segundos` de una canción desde `inicio` (para probar un punto de
        entrada o de salida, o la canción de presentación de un perfil) y se calla.
        `aviso_fin` vacío = se calla sin avisar."""
        if not pista:
            return
        self.plan_mezcla, self.plan_marcas, self.plan_analisis = {}, {}, {}
        prueba = {"tramo": True, "aviso": aviso_fin}
        self._prueba = prueba
        self.aleatorio = False
        self.original = [pista]
        self.secuencia = [pista]
        self.pos = 0
        self.contexto = contexto or {"tipo": "mezcla", "id": "prueba", "titulo": "Prueba de mezcla"}
        self._poner_modo("audio")
        self._cargar(pista, inicio=max(0.0, float(inicio or 0)))
        self.cola_cambio.emit()
        QTimer.singleShot(int(max(2.0, segundos) * 1000), lambda: self._fin_de_prueba(prueba))

    def _fin_de_prueba(self, prueba):
        if self._prueba is not prueba:
            return
        self._prueba = None
        self.plan_mezcla, self.plan_marcas, self.plan_analisis = {}, {}, {}
        if self.estado == "sonando":
            self.pausar()
            aviso = prueba.get("aviso", "Fin de la prueba de la mezcla") if isinstance(prueba, dict) else ""
            if aviso:
                self.aviso.emit(aviso)

    def soltar_tramo(self):
        """Olvida el tramo de prueba en curso (su reloj ya no pausará nada). True si había uno."""
        if isinstance(self._prueba, dict) and self._prueba.get("tramo"):
            self._prueba = None
            return True
        return False

    def recordar_cola(self):
        """Lo que había en la cola antes de un tramo de prueba (p. ej. la canción de presentación de un
        perfil), para devolverlo al terminar con `devolver_cola` y no pisar lo que la persona tenía."""
        return {"secuencia": list(self.secuencia), "original": list(self.original), "pos": self.pos,
                "proximas": list(self.proximas), "contexto": self.contexto, "aleatorio": self.aleatorio,
                "actual": self.actual, "posicion": self._posicion, "duracion": self._duracion,
                "modo": self.modo}

    def devolver_cola(self, foto):
        """Para el tramo y deja la cola como estaba (parada, en su punto, como al abrir la app)."""
        self._prueba = None
        if not foto or not foto.get("secuencia") or not foto.get("actual"):
            self.pausar()                 # no había nada: el fragmento se queda en pausa
            return
        self.detener()
        if foto.get("modo") in ("audio", "video"):
            self._poner_modo(foto["modo"])
        self.secuencia = list(foto.get("secuencia") or [])
        self.original = list(foto.get("original") or self.secuencia)
        self.proximas = list(foto.get("proximas") or [])
        self.contexto = foto.get("contexto")
        self.aleatorio = bool(foto.get("aleatorio"))
        self.pos = max(0, min(int(foto.get("pos") or 0), max(0, len(self.secuencia) - 1)))
        self.actual = foto["actual"]
        self._posicion = float(foto.get("posicion") or 0)
        self._duracion = float(foto.get("duracion") or 0)
        self.estado = "parado"
        self.pista_cambio.emit(self.actual)
        self.duracion_cambio.emit(self._duracion)
        self._emitir_posicion(forzar=True)
        self.estado_cambio.emit("parado")
        self.cola_cambio.emit()

    def reproducir_pista(self, pista, contexto=None, modo=None, con_radio=True):
        """Una cancion suelta: suena y detras viene su radio, como en YouTube Music."""
        if not pista:
            return
        self.plan_mezcla = {}
        self.plan_marcas = {}
        self.plan_analisis = {}
        self._prueba = None
        ctx = contexto or {"tipo": "radio", "id": pista.get("video_id") or pista.get("clave"),
                           "titulo": f"Radio de {pista.get('titulo', '')}"}
        self.original = [pista]
        self.secuencia = [pista]
        self.pos = 0
        self.contexto = ctx
        if modo:
            self._poner_modo(modo)
        self._cargar(pista)
        self.cola_cambio.emit()
        if con_radio and pista.get("video_id") and self.ajustes["autoplay"]:
            self._pedir_radio(pista, reemplazar_contexto=False)

    def iniciar_radio(self, pista):
        self.reproducir_pista(pista, {"tipo": "radio", "id": pista.get("video_id"),
                                      "titulo": f"Radio de {pista.get('titulo', '')}"})

    def reproducir_radio_id(self, playlist_id, titulo="Radio"):
        def listo(datos):
            pistas = datos.get("pistas") or []
            if pistas:
                self.reproducir_lista(pistas, 0, {"tipo": "radio", "id": playlist_id,
                                                  "titulo": titulo})
            else:
                self.error.emit("Esa radio no tiene canciones ahora mismo.")
        self.aviso.emit("Preparando la radio…")
        en_segundo_plano(catalogo.radio, None, playlist_id, ok=listo,
                         error=lambda e: self.error.emit(str(e)), dueno=self)

    def agregar_a_cola(self, pistas):
        if isinstance(pistas, dict):
            pistas = [pistas]
        pistas = [p for p in pistas if p]
        if not pistas:
            return
        if self.actual is None:
            self.reproducir_lista(pistas, 0, {"tipo": "cola", "id": "", "titulo": "Tu cola"})
            return
        self.proximas.extend(pistas)
        self.cola_cambio.emit()
        if not self._avisar_si_ya_sono(pistas):
            self.aviso.emit("Añadido a la cola" if len(pistas) == 1
                            else f"{len(pistas)} canciones añadidas a la cola")

    def reproducir_despues(self, pistas):
        if isinstance(pistas, dict):
            pistas = [pistas]
        pistas = [p for p in pistas if p]
        if not pistas:
            return
        if self.actual is None:
            self.reproducir_lista(pistas, 0)
            return
        self.proximas[0:0] = pistas
        self.cola_cambio.emit()
        if not self._avisar_si_ya_sono(pistas):
            self.aviso.emit("Sonará a continuación")

    def sonadas(self):
        """Lo que ya sonó en esta sesión de la cola (para la rotación y «¿Qué sigue?»)."""
        return list(self.secuencia[:max(0, self.pos) + 1]) if self.secuencia else []

    def _avisar_si_ya_sono(self, pistas):
        """Rotación: avisa (sin impedirlo) si una canción que añades ya sonó en esta sesión."""
        from . import set_dj
        if len(pistas) != 1:
            return False
        sonadas = self.sonadas()
        if self.actual is not None and self.actual not in sonadas:
            sonadas.append(self.actual)
        if set_dj.ya_sono(pistas[0], sonadas):
            self.aviso.emit(f"«{pistas[0].get('titulo') or 'Esa canción'}» ya sonó en esta sesión: "
                            "se añadió igualmente")
            return True
        return False

    def quitar_proxima(self, indice):
        if 0 <= indice < len(self.proximas):
            self.proximas.pop(indice)
            self.cola_cambio.emit()

    def quitar_de_secuencia(self, indice_absoluto):
        if self.pos < indice_absoluto < len(self.secuencia):
            p = self.secuencia.pop(indice_absoluto)
            if p in self.original:
                self.original.remove(p)
            self.cola_cambio.emit()

    def mover_proxima(self, origen, destino):
        if 0 <= origen < len(self.proximas) and 0 <= destino < len(self.proximas):
            p = self.proximas.pop(origen)
            self.proximas.insert(destino, p)
            self.cola_cambio.emit()

    def mover_en_secuencia(self, origen, destino):
        """Cambia de sitio una canción de las que faltan (posiciones absolutas en la secuencia)."""
        n = len(self.secuencia)
        if not (self.pos < origen < n and self.pos < destino < n) or origen == destino:
            return
        p = self.secuencia.pop(origen)
        self.secuencia.insert(destino, p)
        if not self.aleatorio:
            # sin aleatorio, el orden de la lista es el que se ve: que no se deshaga al conmutarlo
            lugar = {id(x): i for i, x in enumerate(self.secuencia)}
            sitios = [i for i, x in enumerate(self.original) if lugar.get(id(x), -1) > self.pos]
            faltan = sorted((self.original[i] for i in sitios), key=lambda x: lugar[id(x)])
            for i, x in zip(sitios, faltan):
                self.original[i] = x
        self.cola_cambio.emit()

    def elegir_mix(self, tipo):
        """Qué canciones siguen solas («todo», «populares», «descubrir»): cambia las automáticas que
        faltan; lo que pusiste tú no se toca."""
        from . import mix_continuo
        tipo = mix_continuo.valido(tipo)
        if tipo == self.tipo_mix and not self._mix_pendiente:
            return
        antes, self.tipo_mix = self.tipo_mix, tipo
        pista, contexto = self.actual, self.contexto
        if not pista or not pista.get("video_id"):
            return
        self._mix_pendiente = tipo
        self.mix_cambio.emit()

        def listo(datos):
            if self._mix_pendiente != tipo:
                return                       # entretanto se eligió otra ficha
            self._mix_pendiente = ""
            # si entretanto se puso otra cosa, la ficha queda elegida para cuando haga falta
            if self.contexto is contexto and not self._renovar_automaticas(datos.get("pistas") or [], tipo):
                self.tipo_mix = antes
            self.mix_cambio.emit()

        def fallo(_e):
            if self._mix_pendiente == tipo:
                self._mix_pendiente = ""
                self.tipo_mix = antes
                self.mix_cambio.emit()
                self.aviso.emit("No se pudieron traer esas canciones. Revisa tu internet.")

        en_segundo_plano(mix_continuo.candidatas, self.coleccion, pista, tipo, ok=listo, error=fallo,
                         dueno=self)

    def _es_automatica(self, p):
        """¿La puso la app sola? Las de la radio (la de una canción suelta o una radio de YouTube Music)
        también: nadie las eligió una a una, así que una ficha puede cambiarlas."""
        return bool(p.get("_auto")) or (self.contexto or {}).get("tipo") == "radio"

    def _renovar_automaticas(self, pistas, tipo="todo"):
        """Cambia las que faltan y puso la app sola por `pistas`. Lo que elegiste tú (tu cola, el álbum o
        la lista que suena) se queda delante. Avisa siempre de lo que pasó; False si no había nada nuevo.

        Antes las radios de YouTube Music no contaban como automáticas: las nuevas iban detrás de 50
        canciones y parecía que la ficha no hacía nada."""
        from . import mix_continuo
        quedan = self.secuencia[:self.pos + 1] + [p for p in self.secuencia[self.pos + 1:]
                                                  if not self._es_automatica(p)]
        from . import set_dj
        nuevas = [dict(p, _auto=True) for p in set_dj.espaciar_artistas(mix_continuo.sin_repetir(
            pistas, self.actual, quedan + list(self.proximas)))]
        nombre = dict(mix_continuo.TIPOS).get(tipo, "Todo")
        if not nuevas:
            self.aviso.emit(f"No hay canciones de «{nombre}» para esta canción: la cola sigue igual.")
            return False
        fuera = {id(p) for p in self.secuencia} - {id(p) for p in quedan}
        self.secuencia = quedan + nuevas
        self.original = [p for p in self.original if id(p) not in fuera] + nuevas
        delante = len(self.proximas) + len(quedan) - self.pos - 1
        que = {"populares": "canciones populares", "descubrir": "canciones por descubrir"}.get(
            tipo, "canciones parecidas")
        if delante > 0:
            self.aviso.emit(f"{len(nuevas)} {que} sonarán después de las {delante} que elegiste tú")
        else:
            self.aviso.emit(f"Ahora siguen {len(nuevas)} {que}")
        self.cola_cambio.emit()
        return True

    @property
    def mix_cargando(self):
        return bool(self._mix_pendiente)

    def vaciar_proximas(self):
        self.proximas.clear()
        self.cola_cambio.emit()

    def saltar_a_proxima(self, indice):
        if 0 <= indice < len(self.proximas):
            p = self.proximas.pop(indice)
            del self.proximas[:indice]
            self.secuencia.insert(self.pos + 1, p)
            self.pos += 1
            self._cargar(p)
            self.cola_cambio.emit()

    def saltar_a(self, indice_absoluto):
        if 0 <= indice_absoluto < len(self.secuencia):
            self.pos = indice_absoluto
            self._cargar(self.secuencia[self.pos])
            self.cola_cambio.emit()

    def siguientes_de_contexto(self, n=80):
        return self.secuencia[self.pos + 1:self.pos + 1 + n]

    def alternar_aleatorio(self):
        self.aleatorio = not self.aleatorio
        self.ajustes["aleatorio"] = self.aleatorio
        self.ajustes.guardar()
        if self.secuencia and self.pos >= 0:
            hechas = self.secuencia[:self.pos + 1]
            if self.aleatorio:
                resto = self.secuencia[self.pos + 1:]
                random.shuffle(resto)
                self.secuencia = hechas + resto
            else:
                actual = self.secuencia[self.pos]
                pendientes = self.secuencia[self.pos + 1:]
                ids_original = {id(p) for p in self.original}
                ids_hechas = {id(p) for p in hechas}
                # lo que anadiste a mano (no esta en el contexto) se queda delante
                manuales = [p for p in pendientes if id(p) not in ids_original]
                ids_pendientes = {id(p) for p in pendientes}
                try:
                    i = next(i for i, p in enumerate(self.original) if p is actual)
                    resto = [p for p in self.original[i + 1:] if id(p) in ids_pendientes]
                    # y lo que en el orden original iba antes pero aun no sono
                    resto += [p for p in self.original[:i + 1]
                              if id(p) in ids_pendientes and id(p) not in ids_hechas]
                except StopIteration:
                    resto = [p for p in self.original if id(p) in ids_pendientes]
                self.secuencia = hechas + manuales + resto
        self.cola_cambio.emit()
        return self.aleatorio

    def ciclar_repetir(self):
        orden = ["no", "todo", "una"]
        self.repetir = orden[(orden.index(self.repetir) + 1) % 3] if self.repetir in orden else "no"
        self.ajustes["repetir"] = self.repetir
        self.ajustes.guardar()
        return self.repetir

    # ------------------------------------------------------------ transporte

    def alternar(self):
        if self._traspaso:
            self._terminar_traspaso(True)
        m = self.motor_actual()
        if self.actual is None or m is None:
            return
        if self.estado == "parado":
            self._cargar(self.actual, inicio=self._posicion)
            return
        if self.cast.activo:
            return self.cast.alternar()
        si = not m.en_pausa()
        m.pausar(si)
        self.dj.pausa(si)

    def pausar(self):
        if self.cast.activo:
            return self.cast.pausar()
        m = self.motor_actual()
        if m:
            m.pausar(True)
            self.dj.pausa(True)          # en plena mezcla se pausan las dos

    def reanudar(self):
        if self.cast.activo and self.actual and self.estado != "parado":
            return self.cast.reanudar()
        m = self.motor_actual()
        if m and self.actual:
            if self.estado == "parado":
                self._cargar(self.actual, inicio=self._posicion)
            else:
                m.pausar(False)
                self.dj.pausa(False)

    def detener(self):
        if self.cast.activo:
            self.cast.parar()
        self._traspaso = None
        self._cortar_fundido()
        for m in self._todos():
            m.detener()
        self._fijar_estado("parado")

    def buscar(self, segundos):
        if self.cast.activo:
            return self.cast.ir_a(segundos)
        if self._traspaso:
            self._terminar_traspaso(True)
        self.dj.al_buscar()              # mover la barra deja la mezcla preparada (o en marcha)
        m = self.motor_actual()
        if m:
            m.buscar(segundos)
            self._posicion = float(segundos)
            self._emitir_posicion(forzar=True)

    def avanzar(self, delta):
        self.buscar(max(0.0, self._posicion + delta))

    def siguiente(self, automatico=False):
        if self.actual is None:
            return
        # saltar antes de que cuente como escuchada: el recomendador lo aprende
        if (not automatico and not self._escucha_registrada and self._posicion < 30
                and self.actual.get("video_id") and not self.actual.get("archivo")):
            try:
                from . import recomendador
                recomendador.anotar_salto(self.coleccion, self.actual)
                self._gusto = None
            except Exception:  # noqa: BLE001
                pass
        if automatico and self.repetir == "una":
            self._cargar(self.actual)
            return
        objetivo = self._avanzar()
        if objetivo is None:
            if self.ajustes["autoplay"] and (self.actual.get("video_id") or soundcloud.es(self.actual)):
                self._pedir_radio(self.actual, reemplazar_contexto=False, y_seguir=True)
            else:
                self.detener()
                self.buscar(0)
            return
        # al pasar sola, la siguiente entra donde empieza su musica
        self._cargar(objetivo, inicio=self._entrada_de(objetivo, False) if automatico else 0.0)
        self.cola_cambio.emit()

    def anterior(self):
        if self.actual is None:
            return
        if self._posicion > 4 or self.pos <= 0:
            self.buscar(0)
            return
        self.pos -= 1
        self._cargar(self.secuencia[self.pos])
        self.cola_cambio.emit()

    def _mirar_siguiente(self):
        """La siguiente pista sin moverse (para precargar y fundir)."""
        if self.repetir == "una" and self.actual:
            return self.actual
        if self.proximas:
            return self.proximas[0]
        if self.pos + 1 < len(self.secuencia):
            return self.secuencia[self.pos + 1]
        if self.repetir == "todo" and self.secuencia:
            return self.secuencia[0]
        return None

    def _avanzar(self):
        if self.proximas:
            p = self.proximas.pop(0)
            self.secuencia.insert(self.pos + 1, p)
            self.pos += 1
            return p
        if self.pos + 1 < len(self.secuencia):
            self.pos += 1
            return self.secuencia[self.pos]
        if self.repetir == "todo" and self.secuencia:
            if self.aleatorio:
                random.shuffle(self.secuencia)
            self.pos = 0
            return self.secuencia[0]
        return None

    def _pedir_radio(self, pista, reemplazar_contexto=False, y_seguir=False):
        if self._buscando_radio:
            return
        self._buscando_radio = True
        gen = self._gen

        def listo(datos):
            self._buscando_radio = False
            nuevas = []
            vistos = {p.get("video_id") or p.get("clave") for p in self.secuencia}
            candidatas = datos.get("pistas") or []
            if datos.get("gusto") is not None:
                self._gusto = datos["gusto"]
            try:
                # rotación: ni otra subida de una que ya está en la cola ni el mismo artista seguido
                from . import mix_continuo, set_dj
                candidatas = set_dj.espaciar_artistas(mix_continuo.sin_repetir(candidatas, None, self.secuencia)
                                                      if not soundcloud.es(pista) else candidatas)
            except Exception:  # noqa: BLE001
                pass
            for p in candidatas:
                quien = p.get("video_id") or (soundcloud.es(p) and p.get("clave"))
                if quien and quien not in vistos:
                    p["_auto"] = True
                    nuevas.append(p)
                    vistos.add(quien)
            if not nuevas:
                if y_seguir:
                    self.detener()
                return
            self.secuencia.extend(nuevas)
            self.original.extend(nuevas)
            self.cola_cambio.emit()
            if y_seguir and gen == self._gen:
                self.siguiente()

        def fallo(_e):
            self._buscando_radio = False
            if y_seguir:
                self.detener()

        tipo = self.tipo_mix

        def candidatas_de(video_id):
            # las «siguientes» de YouTube Music + artista, parecidos, historial y gustos (o la ficha elegida)
            from . import mix_continuo, recomendador
            if tipo != "todo":
                datos = mix_continuo.candidatas(self.coleccion, pista, tipo)
                if datos.get("pistas"):
                    return datos
            return recomendador.radio_inteligente(self.coleccion, pista)

        def pedir(video_id):
            if soundcloud.es(pista):
                return {"pistas": soundcloud.parecidas(pista.get("url"))}     # la radio de SoundCloud
            datos = dict(candidatas_de(video_id) or {})
            # sin lo que sueles saltar ni lo que ya sonó estos días (aquí, que repasar el historial cuesta)
            try:
                from . import recomendador
                datos["gusto"] = recomendador.gusto(self.coleccion)     # al día: lo saltado hoy cuenta
                datos["pistas"] = recomendador.limpiar_radio(datos.get("pistas") or [], datos["gusto"])
            except Exception:  # noqa: BLE001
                datos["gusto"] = None
            return datos

        en_segundo_plano(pedir, pista.get("video_id"), ok=listo, error=fallo, dueno=self)

    # ------------------------------------------------------------ modo

    def _poner_modo(self, modo):
        if modo not in ("audio", "video") or modo == self.modo:
            return False
        self.modo = modo
        if modo == "video":
            self._video_en_sesion = True      # desde ahora se deja listo el video de cada canción
        self.modo_cambio.emit(modo)
        return True

    def cambiar_modo(self, modo):
        """Pasar de cancion a video (o al reves) sin perder el punto.

        Al pasar a video la cancion sigue sonando hasta que el video tiene
        imagen en ese mismo punto: no hay silencio mientras carga."""
        if modo == self.modo:
            return
        posicion = self._posicion
        pausado = self.estado == "pausa"
        anterior = self.motor_actual()
        sonando = self.estado == "sonando" and anterior is not None
        self._terminar_traspaso(False)
        traspaso = bool(sonando and self.actual and anterior.es_video != (modo == "video"))
        if traspaso:
            # en los dos sentidos: lo de antes sigue sonando hasta que lo nuevo llega al mismo punto (sin silencio).
            # Antes de avisar del modo: la vista del video tiene que saber ya que aún no hay imagen
            self._traspaso = {"saliente": anterior, "objetivo": None}
        self._poner_modo(modo)
        if traspaso:
            self._vigilar_traspaso()
        elif anterior:
            anterior.detener()
        if self.actual:
            self._cargar(self.actual, inicio=posicion, pausado=pausado, mismo=True)

    def mover_video(self, destino):
        """Llevar el video a otra pantalla (grande <-> mini) sin cortar."""
        if destino not in self.videos or destino == self.destino_video:
            self.destino_video = destino if destino in self.videos else self.destino_video
            return
        if self.modo != "video" or not self.actual:
            self.destino_video = destino
            return
        posicion = self._posicion
        pausado = self.estado == "pausa"
        viejo = self.videos.get(self.destino_video)
        self._terminar_traspaso(True)
        self.destino_video = destino
        if viejo and self.estado == "sonando":
            # la pantalla vieja sigue hasta que la nueva la alcanza: sin corte
            self._traspaso = {"saliente": viejo, "objetivo": None}
            self._vigilar_traspaso()
        elif viejo:
            viejo.detener()
        self._cargar(self.actual, inicio=posicion, pausado=pausado, mismo=True)

    def cambiar_calidad_video(self, alto, guardar=True):
        if guardar:
            self.ajustes["calidad_video"] = str(alto)
            self.ajustes.guardar()
            self._calidad_forzada = None
        else:
            self._calidad_forzada = str(alto)
        if self.modo == "video" and self.actual:
            self._cargar(self.actual, inicio=self._posicion,
                         pausado=self.estado == "pausa", mismo=True, forzar_stream=True)

    # ------------------------------------------------------------ carga

    def _cargar(self, pista, inicio=0.0, pausado=False, mismo=False, forzar_stream=False):
        if not self.disponible:
            self.error.emit("No se puede reproducir: " + (self.motivo_no_disponible
                                                          or "falta libmpv"))
            return
        self._cortar_fundido()
        self._gen += 1
        gen = self._gen
        cambio = pista is not self.actual or not mismo
        self.actual = pista
        if cambio:
            self._reintentos = 0
            self._escucha_registrada = False
            self._segmentos = []
            self._duracion = float(pista.get("duracion") or 0)
            self._posicion = float(inicio or 0)
            self.pista_cambio.emit(pista)
            self.duracion_cambio.emit(self._duracion)
            self._emitir_posicion(forzar=True)
        if not self._traspaso:
            self._fijar_estado("cargando")
        self._apagar_si_toca_al_cambiar(cambio)

        querer_video = self.modo == "video"
        local = None
        if not forzar_stream:
            if pista.get("archivo") and os.path.exists(pista["archivo"]):
                if querer_video and pista.get("es_audio"):
                    local = None    # solo hay sonido en el disco: se pide el video
                else:
                    local = pista["archivo"]
            elif self.ajustes["preferir_descargado"] and pista.get("video_id"):
                copia = self.coleccion.copia_local(pista["video_id"], querer_video)
                if copia:
                    local = copia[0]
        local = self._archivo_ensayo(pista) or local      # Modo ensayo: sus partes separadas (ver fijar_ensayo)

        if local:
            fuente = {"archivo": local, "titulo": self._titulo_medio(pista),
                      "local": True}
            self._arrancar(gen, fuente, inicio, pausado)
            return

        original = pista.get("video_id") or pista.get("url") or ""
        # si YouTube dijo que ese video no se puede reproducir, suena otra subida de la misma cancion
        if not hasattr(self, "_video_alterno"):
            self._video_alterno = {}
        objetivo = self._video_alterno.get(original) or original
        if not objetivo:
            if pista.get("archivo"):
                self.error.emit("Ese archivo ya no está en el disco.")
            else:
                self.error.emit("No hay de dónde reproducir esta pista.")
            self._fijar_estado("parado")
            return

        modo = "video" if querer_video else "audio"
        if cambio:
            self._calidad_forzada = None
        calidad = self.calidad_video_efectiva() if querer_video else self.ajustes["calidad_audio"]
        codec = self.ajustes["codec_video"]

        def listo(datos):
            if gen != self._gen:
                return
            fuente = dict(datos)
            fuente["titulo"] = self._titulo_medio(pista)
            self._completar_pista(pista, datos.get("info") or {})
            self._arrancar(gen, fuente, inicio, pausado)

        def fallo(e):
            if gen != self._gen:
                return
            if self._traspaso:
                # el video no se pudo abrir: la cancion sigue como estaba
                self._terminar_traspaso(False, volver_a_audio=True)
                self.error.emit(f"No se pudo abrir el video: {e}")
                return
            # «video no disponible»: se busca otra subida de la misma cancion antes de rendirse
            # el aviso de catalogo ya viene traducido: cuenta su tipo (antes la restricción de
            # edad nunca buscaba otra versión y acababa pidiendo la cuenta de YouTube)
            if (original and original not in self._video_alterno
                    and (getattr(e, "tipo", "") in ("edad", "bot", "no_disponible")
                         or re.search(r"unplayable|unavailable|not available|no disponible|private|privado|restricted|sign in|confirm your age",
                                      str(e), re.I))):
                self._video_alterno[original] = ""      # solo se intenta una vez

                def hallado(otro):
                    if gen != self._gen:
                        return
                    if otro:
                        self._video_alterno[original] = otro
                        self._cargar(pista, inicio=inicio, pausado=pausado, mismo=mismo,
                                     forzar_stream=forzar_stream)
                    else:
                        fallo_final(e)

                en_segundo_plano(self._buscar_alterno, pista, original,
                                 ok=hallado, error=lambda _e: gen == self._gen and fallo_final(e), dueno=self)
                return
            fallo_final(e)

        def fallo_final(e):
            self._fijar_estado("parado")
            self.error.emit(str(e))
            # una pista rota no debe parar la musica
            if self.proximas or self.pos + 1 < len(self.secuencia):
                QTimer.singleShot(1500, lambda: gen == self._gen and self.siguiente())

        en_segundo_plano(catalogo.resolver, objetivo, modo, calidad, codec, self.ajustes,
                         ok=listo, error=fallo, dueno=self)

    @staticmethod
    def _buscar_alterno(pista, malo):
        """Otra subida de LA MISMA cancion (distinta del video que falla), o ''.

        Mismo titulo, artista, version y duracion parecida (elegir_letra.otra_subida): antes valia el
        primer resultado y sonaba otra cancion con la portada y el titulo de la elegida."""
        formas = elegir_letra.consultas(pista)
        if formas:
            texto = f"{formas[0][0]} {formas[0][1]}".strip()
        else:
            texto = f"{pista.get('titulo') or ''} {pista.get('artista') or ''}".strip()
        if not texto:
            return ""
        vistos = []
        # primero la version «cancion» de YouTube Music; si no la hay, otro video de esa cancion
        for filtro in ("canciones", "videos"):
            try:
                vistos.extend(catalogo.buscar(texto, filtro, 8) or [])
            except Exception:
                continue
            otro = elegir_letra.otra_subida(pista, vistos, malo)
            if otro:
                return otro
        return ""

    def _titulo_medio(self, pista):
        t = pista.get("titulo") or ""
        if pista.get("artista"):
            t = f"{t} — {pista['artista']}"
        return t

    def _completar_pista(self, pista, info):
        """Lo que el stream sabe y el catalogo no traia (duracion, autor...)."""
        if not pista.get("duracion") and info.get("duracion"):
            pista["duracion"] = info["duracion"]
        if not pista.get("artista") and info.get("autor"):
            pista["artista"] = info["autor"]
            pista["artistas"] = [{"nombre": info["autor"], "id": ""}]
        if (not pista.get("titulo") or pista.get("titulo") == pista.get("url")) and info.get("titulo"):
            pista["titulo"] = info["titulo"]
        if not pista.get("video_id") and info.get("video_id"):
            pista["video_id"] = info["video_id"]

    def _arrancar(self, gen, fuente, inicio, pausado):
        if gen != self._gen:
            return
        self._fuente = fuente
        if self.cast.activo:     # conectado a una tele: suena allí y no en la PC
            self._traspaso = None
            return self.cast.enviar(self.actual, fuente, inicio, pausado)
        motor = self.motor_actual()
        if motor is None:
            if self.modo == "video":
                # la pantalla de video aun no existe: se avisa y ella lo arranca
                self.video_listo.emit({"fuente": fuente, "inicio": inicio, "pausado": pausado})
                return
            self.error.emit("No hay motor de reproducción.")
            return
        saliente = (self._traspaso or {}).get("saliente")
        for m in self._todos():
            if m is not motor and m is not saliente:
                m.detener()
        motor.fijar_velocidad(self.velocidad)
        if self.modo == "audio":
            self._poner_af(motor, self.cadena_para(self.actual))
        self._medir_sonoridad(fuente, self.actual)
        if saliente is not None:
            # el nuevo carga EN PAUSA un poco por delante; cuando lo que suena
            # llega a ese punto, arranca el nuevo y se apaga el viejo a la vez
            objetivo = saliente.posicion_actual() + self._est_carga + 0.6
            self._traspaso.update(objetivo=objetivo, listo=False, desde=time.time(),
                                  fuente=fuente)
            motor.fijar_volumen(0)
            motor.cargar(fuente, inicio=objetivo, pausado=True)
        else:
            motor.fijar_volumen(self._vol())
            motor.cargar(fuente, inicio=inicio, pausado=pausado)
        info = dict((fuente.get("info") or {}))
        info["local"] = bool(fuente.get("local"))
        info["archivo"] = fuente.get("archivo", "")
        info["alturas"] = fuente.get("alturas") or []
        info["subtitulos"] = fuente.get("subtitulos") or {}
        self.calidad_cambio.emit(info)
        if self.modo == "video":
            self.video_listo.emit({"fuente": fuente, "inicio": inicio, "pausado": pausado})
        self._preparar_extras(gen)
        self._guardar_sesion_pronto()

    def arrancar_video_pendiente(self, datos):
        """La vista de video llama a esto cuando ya creo su motor."""
        if self.modo == "video" and datos:
            self._arrancar(self._gen, datos["fuente"], datos["inicio"], datos["pausado"])

    def _preparar_extras(self, gen):
        pista = self.actual
        if not pista:
            return
        vid = pista.get("video_id")
        if vid and self.ajustes["sponsorblock"]:
            categorias = list(CATEGORIAS_MUSICA)
            if self.modo == "video" and self.ajustes["sponsorblock_videos"]:
                categorias = CATEGORIAS_VIDEO

            def segmentos(lista):
                if gen == self._gen:
                    # no saltar si el tramo es casi toda la cancion
                    dur = self._duracion or 0
                    self._segmentos = [s for s in lista
                                       if not dur or (s[1] - s[0]) < dur * 0.6]
            en_segundo_plano(catalogo.segmentos_a_saltar, vid, categorias,
                             ok=segmentos, dueno=self)
        # transicion DJ: donde acaba de verdad la musica de esta (audio solamente)
        if self.modo == "audio" and self.ajustes["transicion_dj"]:
            QTimer.singleShot(2500, lambda: gen == self._gen and self._analizar_bordes(
                pista, self._fuente))
        # precargar la siguiente para que empiece al instante
        QTimer.singleShot(4000, lambda: gen == self._gen and self._precargar())
        # y dejar listo el video de esta, por si pulsas "Ver el video": solo si ya se usó el video
        # en esta sesión (resolverlo para cada canción gastaba red y procesador casi siempre en balde;
        # si no, se resuelve al pedirlo)
        if (self.modo == "audio" and vid and not pista.get("archivo")
                and getattr(self, "_video_en_sesion", False)):
            QTimer.singleShot(2500, lambda: gen == self._gen and self._preparar_video(vid))

    def adelantar_video(self):
        """El ratón está sobre «Ver el video»: se va resolviendo ya (medio segundo o más que no se espera)."""
        p = self.actual
        if (self.modo != "audio" or not p or p.get("archivo") or not p.get("video_id")
                or getattr(self, "_adelantado", None) == p.get("video_id")):
            return
        self._adelantado = p.get("video_id")
        self._preparar_video(p["video_id"])

    def _preparar_video(self, vid):
        en_segundo_plano(catalogo.resolver, vid, "video", self.calidad_video_efectiva(),
                         self.ajustes["codec_video"], self.ajustes,
                         ok=lambda _d: None, error=lambda _e: None, dueno=self)

    def calidad_video_efectiva(self):
        """'Maxima' es la mayor que tu pantalla puede mostrar: en un monitor
        1080p, un 4K solo gasta red y procesador sin verse mejor. `tope_video` (lo pone la
        escena de escritorio, donde el video es solo el fondo) limita la altura."""
        calidad = self._calidad_base()
        tope = getattr(self, "tope_video", None)
        if tope and str(calidad).isdigit() and int(calidad) > int(tope):
            return str(tope)
        return calidad

    def _calidad_base(self):
        calidad = self._calidad_forzada or self.ajustes["calidad_video"]
        if calidad != "maxima":
            return calidad
        try:
            from PySide6.QtGui import QGuiApplication
            alto = max(int(p.size().height() * p.devicePixelRatio())
                       for p in QGuiApplication.screens())
        except Exception:
            return calidad
        for escalon in (4320, 2160, 1440, 1080, 720):
            if alto >= escalon * 0.9:
                return str(escalon)
        return "720"

    def _vigilar_traspaso(self):
        """Seguro: un traspaso que se alarga mas de 5 s se completa igual."""
        t = self._traspaso
        if not t:
            return
        if time.time() - t.setdefault("inicio", time.time()) > 5.0:
            entrante = self.motor_actual()
            if entrante is not None and t.get("objetivo") is not None:
                entrante.buscar(max(t["saliente"].posicion_actual(), t["objetivo"]))
            self._terminar_traspaso(True)
            return
        QTimer.singleShot(250, self._vigilar_traspaso)

    def _terminar_traspaso(self, completar=True, volver_a_audio=False):
        t = self._traspaso
        if not t:
            return
        self._traspaso = None
        saliente = t["saliente"]
        if completar:
            entrante = self.motor_actual()
            if entrante is not None:
                entrante.fijar_volumen(self._vol())
                entrante.pausar(False)
            saliente.detener()
            if t.get("desde") and t.get("listo_en"):
                # se aprende cuanto tarda en cargar este equipo / esta conexion
                tardo = t["listo_en"] - t["desde"]
                self._est_carga = max(0.4, min(6.0, self._est_carga * 0.6 + tardo * 0.4))
            self._fijar_estado("sonando")
        elif volver_a_audio:
            self._poner_modo("audio")
            self._fijar_estado("sonando")

    def _precargar(self):
        sig = self._mirar_siguiente()
        if not sig or sig is self.actual:
            return
        dj = self.modo == "audio" and self.ajustes["transicion_dj"]
        if sig.get("archivo") and os.path.exists(sig["archivo"]):
            if dj:
                self._analizar_bordes(sig, {"archivo": sig["archivo"]})
            self._medir_sonoridad({"archivo": sig["archivo"]}, sig)
            return
        copia = self.coleccion.copia_local(sig.get("video_id"), self.modo == "video") \
            if self.ajustes["preferir_descargado"] else None
        if copia:
            if dj:
                self._analizar_bordes(sig, {"archivo": copia[0]})
            self._medir_sonoridad({"archivo": copia[0]}, sig)
            return
        objetivo = sig.get("video_id") or sig.get("url")
        if not objetivo:
            return
        modo = self.modo
        calidad = self.ajustes["calidad_video"] if modo == "video" else self.ajustes["calidad_audio"]

        def resuelta(datos):
            if dj:
                self._analizar_bordes(sig, datos)
            if modo == "audio":
                self._medir_sonoridad(datos, sig)
        en_segundo_plano(catalogo.resolver, objetivo, modo, calidad, self.ajustes["codec_video"],
                         self.ajustes, ok=resuelta, error=lambda _e: None, dueno=self)
        # si quedan pocas, pedir mas canciones parecidas por adelantado
        if (self.ajustes["autoplay"] and self.repetir == "no"
                and len(self.secuencia) - self.pos <= 3 and not self.proximas
                and self.actual and (self.actual.get("video_id") or soundcloud.es(self.actual))):
            self._pedir_radio(self.actual)

    # ------------------------------------------------------------ avisos de mpv

    def _es_actual(self, m):
        return m is self.motor_actual()

    def _al_posicion(self, m, valor):
        if valor is None:
            return
        t = self._traspaso
        if t:
            if m is t["saliente"]:
                # mientras el nuevo carga, la barra sigue a lo que suena
                self._posicion = float(valor)
                self._emitir_posicion()
                objetivo = t.get("objetivo")
                if objetivo is None:
                    return
                if t.get("listo") and float(valor) >= objetivo - 0.04:
                    self._terminar_traspaso(True)
                elif not t.get("listo") and float(valor) > objetivo + 0.3:
                    # tardo mas de lo previsto: se recoloca un poco mas adelante
                    entrante = self.motor_actual()
                    nuevo = float(valor) + self._est_carga + 1.0
                    t["objetivo"] = nuevo
                    if entrante is not None:
                        entrante.buscar(nuevo)
                return
            if m is self.motor_actual():
                return
        if self._fundido and m is self._fundido["entrante"]:
            pass
        elif not self._es_actual(m):
            return
        self._posicion = float(valor)
        self._emitir_posicion()
        # si ya suena bien un rato tras un reintento, el contador vuelve a cero
        if getattr(self, "_reintentos", 0) and self._posicion > getattr(self, "_reintento_desde", 0) + 20:
            self._reintentos = 0
        # saltar lo que no es musica
        dj = self.ajustes["transicion_dj"] and self.modo == "audio"
        for ini, fin, cat in ([] if self.dj.en_mezcla() else self._segmentos):   # en plena mezcla no se salta
            if dj and cat == "music_offtopic" and fin >= (self._duracion or 0) - 2.0 \
                    and ini > (self._duracion or 0) * 0.5:
                continue        # el final sin musica lo resuelve la transicion DJ
            if ini <= self._posicion < fin - 0.5:
                m.buscar(fin)
                self.aviso.emit("Saltado: " + NOMBRES_SALTO.get(cat, "segmento"))
                self._segmentos = [s for s in self._segmentos if s[0] != ini]
                break
        # contar la escucha (30 s, o la mitad si es corta)
        if not self._escucha_registrada and self.actual:
            umbral = min(30.0, (self._duracion or 60) / 2)
            if self._posicion >= umbral:
                self._escucha_registrada = True
                # se guarda aparte (con copias: la interfaz puede seguir tocando la pista): en el hilo
                # de la interfaz este guardado esperaba al disco hasta 3 s (trabones.txt)
                from .coleccion import guardar_aparte
                col = self.coleccion
                pista = dict(self.actual)
                contexto = dict(self.contexto) if isinstance(self.contexto, dict) else self.contexto

                def contar():
                    col.registrar_escucha(pista, contexto)
                    try:
                        from . import recomendador
                        recomendador.perdonar(col, pista)
                    except Exception:  # noqa: BLE001
                        pass
                guardar_aparte(contar)
        # temporizador "al terminar esta cancion": baja poco a poco al final
        if self._apagar_al_final and self.ajustes["apagado_suave"] and self._duracion > 0:
            quedan = (self._fin_musica() or self._duracion) - self._posicion
            self._poner_factor_suave(min(1.0, quedan / APAGADO_SUAVE_SEG))
        # fundido con la siguiente (con la transicion DJ, antes del silencio final). Si las dos tienen el
        # pulso medido, la unión la lleva el DJ fino (dj_vivo.py): a golpe y sin el fundido de siempre
        if not self._fundido and self.dj.vigilar(m):
            pass
        elif dj:
            self._vigilar_final_dj(m)
        elif (self.modo == "audio" and not self._fundido and not self._apagar_al_final
                and self._duracion > 20 and self.repetir != "una"
                and self.estado == "sonando"
                and self._debe_fundir_ya()):
            self._empezar_fundido()
        if time.time() - self._ultimo_guardado > 15:
            self._guardar_sesion_pronto()

    def _al_duracion(self, m, valor):
        if not self._es_actual(m) or not valor:
            return
        self._duracion = float(valor)
        if self.actual and not self.actual.get("duracion"):
            self.actual["duracion"] = int(self._duracion)
        self.duracion_cambio.emit(self._duracion)

    def _al_cargar(self, m):
        # el códec y la tasa reales, cuando mpv ya abrió el audio (una segunda mirada por si tarda)
        for espera in (400, 1500):
            QTimer.singleShot(espera, self, lambda m=m: self._al_audio_real(m))
        t = self._traspaso
        if t:
            if m is self.motor_actual():
                t["listo"] = True
                t["listo_en"] = time.time()
                if t["saliente"].posicion_actual() >= (t.get("objetivo") or 0) - 0.04:
                    # el viejo ya paso el punto: se recoloca un poco por delante
                    nuevo = t["saliente"].posicion_actual() + 0.8
                    t["objetivo"] = nuevo
                    m.buscar(nuevo)
            return
        if self._fundido and m is self._fundido.get("entrante"):
            self._fijar_estado("sonando")
            return
        if not self._es_actual(m):
            return
        self._fijar_estado("pausa" if m.en_pausa() else "sonando")

    def _al_pausa(self, m, pausado):
        if self._traspaso or not self._es_actual(m) or self.estado in ("parado", "cargando"):
            return
        self._fijar_estado("pausa" if pausado else "sonando")

    def _al_esperar(self, m, esperando):
        if self._traspaso or not self._es_actual(m):
            return
        if esperando:
            self._fijar_estado("cargando")
        else:
            self._fijar_estado("pausa" if m.en_pausa() else "sonando")

    def _corte_prematuro(self):
        """¿El «fin» llegó mucho antes de lo que dura la canción? Pasa cuando la red se corta y
        el servidor cierra sin error: se retoma donde iba en vez de saltar o quedarse en silencio."""
        try:
            pista = self.actual
            dur = float(self._duracion or 0)
            if not pista or (self._fuente or {}).get("local") or dur < 60:
                return False
            if getattr(self, "_reintentos", 0) >= 3 or self._apagar_al_final:
                return False
            return self._posicion < dur - 8 and self._posicion > 1
        except Exception:  # noqa: BLE001
            return False

    def _al_terminar(self, m, razon, detalle):
        t = self._traspaso
        if t:
            if m is t["saliente"] and razon == "eof":
                self._terminar_traspaso(True)
                return
            if m is self.motor_actual() and razon == "error":
                self._terminar_traspaso(False, volver_a_audio=True)
                self.error.emit("No se pudo abrir el video; sigue sonando la canción.")
                return
            if m is t["saliente"]:
                return
        if self._fundido and m is self._fundido.get("saliente"):
            return
        if not self._es_actual(m):
            return
        if razon == "eof" and self._corte_prematuro():
            razon = "error"
            detalle = "la conexión se cortó"
        if razon == "eof":
            if self._apagar_al_final:
                self._apagar_al_final = False
                self.temporizador_cambio.emit(None)
                self.detener()
                self._poner_factor_suave(1.0)
                self.aviso.emit("Temporizador: música detenida")
                return
            self.siguiente(automatico=True)
        elif razon == "error":
            # el enlace de YouTube caduca o la red parpadea: se pide otro y se sigue
            # donde iba, hasta 3 veces, antes de rendirse con la canción
            pista = self.actual
            if (pista and not (self._fuente or {}).get("local")
                    and getattr(self, "_reintentos", 0) < 3
                    and (pista.get("video_id") or pista.get("url"))):
                self._reintentos = getattr(self, "_reintentos", 0) + 1
                self._reintento_desde = self._posicion
                try:
                    catalogo.olvidar(pista.get("video_id") or pista.get("url"))
                except Exception:  # noqa: BLE001
                    pass
                gen = self._gen
                pausado = self.estado == "pausa"
                inicio = self._posicion
                self._fijar_estado("cargando")
                QTimer.singleShot(
                    700 * self._reintentos,
                    lambda: gen == self._gen and self._cargar(
                        pista, inicio=inicio, pausado=pausado, mismo=True, forzar_stream=True))
                return
            self.error.emit("No se pudo reproducir" + (f" ({detalle})" if detalle else "")
                            + ". Pasando a la siguiente.")
            self._fijar_estado("parado")
            if self.proximas or self.pos + 1 < len(self.secuencia):
                QTimer.singleShot(1200, self.siguiente)

    def _al_tecla(self, tecla):
        if tecla in ("PLAYPAUSE", "PLAY", "PAUSE", "MBTN_LEFT"):
            if tecla == "PLAY":
                self.reanudar()
            elif tecla == "PAUSE":
                self.pausar()
            else:
                self.alternar()
        elif tecla == "NEXT":
            self.siguiente()
        elif tecla == "PREV":
            self.anterior()
        elif tecla == "STOP":
            self.detener()
        elif tecla == "WHEEL_UP":
            self.fijar_volumen(self.volumen + 5)
        elif tecla == "WHEEL_DOWN":
            self.fijar_volumen(self.volumen - 5)
        elif tecla == "MBTN_LEFT_DBL":
            self.pidio_pantalla_completa()

    def pidio_pantalla_completa(self):
        """Lo redefine la ventana; aqui solo existe para que la tecla tenga destino."""

    def _emitir_posicion(self, forzar=False):
        """Avisa a la interfaz de la posicion con freno (~5/s): mpv la cambia decenas de veces por
        segundo y cada aviso repintaba barra, letra y vinilo. Los saltos (buscar, otra pista) y
        `forzar` pasan siempre. La logica fina (traspasos, saltos de SponsorBlock, fundidos)
        sigue usando cada valor de mpv: solo se frena el aviso."""
        pos = float(getattr(self, "_posicion", 0.0) or 0.0)
        ahora = time.monotonic()
        ultima_t, ultima_v = getattr(self, "_pos_emitida", (0.0, None))
        if not forzar and ultima_v is not None:
            pasado = ahora - ultima_t
            esperado = ultima_v + pasado * float(getattr(self, "velocidad", 1.0) or 1.0)
            if pasado < AVISO_POSICION_SEG and abs(pos - esperado) < SALTO_POSICION_SEG:
                return
        self._pos_emitida = (ahora, pos)
        self.posicion_cambio.emit(pos)

    def _fijar_estado(self, estado):
        if estado != self.estado:
            if estado != "sonando":
                self._emitir_posicion(forzar=True)    # al pausar, la posicion exacta
            self.estado = estado
            self.estado_cambio.emit(estado)
            if estado in ("pausa", "parado"):
                self._guardar_sesion_pronto()

    # ------------------------------------------------------------ transicion DJ

    @staticmethod
    def _clave_bordes(pista):
        if not pista:
            return ""
        return pista.get("video_id") or pista.get("archivo") or pista.get("url") or ""

    def _analizar_bordes(self, pista, fuente):
        """Calcula en segundo plano donde empieza y acaba la musica de la pista."""
        clave = self._clave_bordes(pista)
        if not clave or not fuente or clave in self._bordes:
            return
        duracion = float(pista.get("duracion") or (fuente.get("info") or {}).get("duracion") or 0)
        if pista is self.actual and self._duracion:
            duracion = self._duracion
        if duracion <= 20:
            return
        self._bordes[clave] = None              # en camino: no se pide dos veces
        if len(self._bordes) > 400:
            for k in list(self._bordes)[:200]:
                self._bordes.pop(k, None)

        def listo(res):
            self._bordes[clave] = tuple(res) if res else (0.0, duracion)

        def fallo(_e):
            self._bordes.pop(clave, None)
        en_segundo_plano(calcular_bordes, dict(fuente), duracion, pista.get("video_id") or "",
                         ok=listo, error=fallo, dueno=self)

    def _inicio_dj(self, pista):
        """Segundo en el que entra la musica (0 si no hay nada que recortar)."""
        if not self.ajustes["transicion_dj"] or self.modo != "audio":
            return 0.0
        b = self._bordes.get(self._clave_bordes(pista))
        return float(b[0]) if b else 0.0

    def _fin_musica(self):
        """Segundo en el que acaba de verdad la musica de lo que suena (o el punto de
        salida que se eligió en el Mezclador, si es antes)."""
        fin = self._fin_musica_base()
        salida = self._marcas_de(self.actual).get("salida")
        if salida and 5.0 < float(salida) < fin:
            return float(salida)
        return fin

    def _fin_musica_base(self):
        dur = self._duracion or 0.0
        if not self.ajustes["transicion_dj"] or dur <= 20:
            return dur
        fin = dur
        b = self._bordes.get(self._clave_bordes(self.actual))
        if b and b[1] and b[1] < dur:
            fin = float(b[1])
        for ini, fi, cat in self._segmentos:
            if cat == "music_offtopic" and fi >= dur - 2.0 and ini > dur * 0.5:
                fin = min(fin, float(ini))
        return fin

    def _vigilar_final_dj(self, m):
        """Fundido (o salto) a la siguiente antes de que llegue el silencio."""
        if self.modo != "audio" or self.estado != "sonando" or self._fundido:
            return
        if self.repetir == "una" or self._duracion <= 20 or self._salto_dj == self._gen:
            return
        fin = self._fin_musica()
        crossfade = self.config_fundido()[0]
        recorta = fin < self._duracion - RECORTE_MINIMO
        if self._apagar_al_final:
            # el temporizador "al terminar esta cancion" para donde acaba la musica
            if recorta and self._posicion >= fin:
                self._salto_dj = self._gen
                self._apagar_al_final = False
                self.temporizador_cambio.emit(None)
                self.detener()
                self._poner_factor_suave(1.0)
                self.aviso.emit("Temporizador: música detenida")
            return
        if crossfade > 0:
            if self._posicion >= self._t_disparo(fin, crossfade):
                # si la siguiente aun no esta lista se reintenta en el proximo aviso
                if not self._empezar_fundido() and recorta and self._posicion >= fin:
                    self._salto_dj = self._gen
                    self.siguiente(automatico=True)
            return
        if recorta and self._posicion >= fin:
            # sin fundido elegido: se salta el silencio con un fundido muy corto
            self._salto_dj = self._gen
            if not self._empezar_fundido(FUNDIDO_DJ_CORTO):
                self.siguiente(automatico=True)

    # ------------------------------------------------------------ fundido

    def paso_actual(self, pista=None):
        """El paso completo (tipo, curva, tempo…) de esta canción hacia la siguiente: el
        del Mezclador si lo hay, si no la «Mezcla DJ», si no el fundido de siempre.
        None si no hay ninguno."""
        pista = pista if pista is not None else self.actual
        clave = mezcla_dj._clave_de(pista or {})
        paso = self.plan_mezcla.get(clave) if clave else None
        p = mezcla_dj.configuracion_paso(
            paso, self.ajustes["mezcla_dj"], self.ajustes["mezcla_dj_seg"],
            self.ajustes["mezcla_dj_graves"], self.ajustes["crossfade"], self._duracion)
        if p is None and getattr(self, "dj", None) is not None and self.dj.en_vivo:
            # DJ en vivo sin el pulso de alguna de las dos (o sin tiempo de prepararla): fundido limpio
            p = mezcla_dj.normalizar_paso({"entra": 8, "dur": 8, "tipo": "fundido", "curva": "suave"},
                                          self._duracion)
        return p

    def config_fundido(self, pista=None):
        """(disparo, dur, graves) del fundido de esta canción hacia la siguiente."""
        p = self.paso_actual(pista)
        if p is None:
            return 0, 0, False
        return p["entra"], p["dur"], p["graves"]

    # ---- lo que se sabe de cada canción (análisis y marcas del Mezclador)

    def _analisis_de(self, pista):
        clave = mezcla_dj._clave_de(pista or {})
        if not clave:
            return None
        a = self.plan_analisis.get(clave)
        if a:
            return a
        if clave not in self._an_cache:
            if len(self._an_cache) > 400:
                self._an_cache.clear()
            try:
                from . import analisis_audio
                self._an_cache[clave] = analisis_audio.analisis_guardado(self.coleccion, pista)
            except Exception:  # noqa: BLE001
                self._an_cache[clave] = None
        return self._an_cache[clave]

    def olvidar_analisis(self):
        """Cuando el Mezclador analiza o corrige el tempo de una canción."""
        self._an_cache.clear()

    def _marcas_de(self, pista):
        clave = mezcla_dj._clave_de(pista or {})
        return (self.plan_marcas.get(clave) or {}) if clave else {}

    def cadena_para(self, pista):
        """Los filtros de sonido de siempre más el ecualizador de 3 bandas que se
        eligió para esta canción en el Mezclador (si lo hay)."""
        partes = mezcla_dj.filtros_eq(self._marcas_de(pista).get("eq"))
        # el del Mezclador va antes de la ganancia y del limitador: así tampoco satura
        cadena = self.cadena_filtros(pista, extra=partes)
        # si se va a mezclar a golpe, el bloque @dj (neutro: suena igual) va desde que se abre la canción
        dj = getattr(self, "dj", None)
        return dj.con_bloque(pista, cadena) if dj is not None else cadena

    def _poner_af(self, m, cadena):
        """Cambia los filtros de un motor solo si de verdad son otros (cada cambio
        reinicia su cadena de audio)."""
        if self._af.get(id(m)) == cadena:
            return
        m.fijar_filtros(cadena)
        self._af[id(m)] = cadena

    def _entrada_de(self, pista, alinear):
        """Segundo en el que entra la canción: el punto de entrada elegido o donde
        empieza su música; con `alinear` y su tempo conocido, en un inicio de compás."""
        base = self._inicio_dj(pista)
        marca = self._marcas_de(pista).get("entrada")
        minimo = float(marca) if marca is not None else float(base or 0.0)
        if alinear:
            an = self._analisis_de(pista)
            if an and an.get("bpm"):
                return mezcla_dj.entrada_alineada(minimo, an, float(pista.get("duracion") or 0))
        return minimo

    def _t_disparo(self, fin, disparo):
        """Segundo de la canción que suena en el que empieza la transición: `disparo`
        segundos antes del final y, si se iguala el tempo o es un corte, en un inicio
        de compás."""
        t = fin - disparo
        p = self.paso_actual()
        if p and (p["tempo"] or p["tipo"] == "corte"):
            an = self._analisis_de(self.actual)
            if an and an.get("bpm"):
                t = mezcla_dj.disparo_alineado(t, an)
        return t

    def _fuente_lista(self, sig):
        """La fuente de la siguiente si ya se puede abrir al instante (en disco o con su audio
        ya resuelto por la precarga), o None."""
        local = sig.get("archivo") if sig.get("archivo") and os.path.exists(sig["archivo"]) else None
        if not local and self.ajustes["preferir_descargado"]:
            copia = self.coleccion.copia_local(sig.get("video_id"))
            local = copia[0] if copia else None
        if local:
            return {"archivo": local, "titulo": self._titulo_medio(sig), "local": True}
        objetivo = sig.get("video_id")
        clave = (f"https://www.youtube.com/watch?v={objetivo}", "audio",
                 str(self.ajustes["calidad_audio"]), self.ajustes["codec_video"])
        guardado = catalogo._cache_streams.get(clave) if objetivo else None
        if guardado:
            fuente = dict(guardado[1])
            fuente["titulo"] = self._titulo_medio(sig)
            return fuente
        return None

    def _debe_fundir_ya(self):
        d = self.config_fundido()[0]
        return d > 0 and self._posicion >= self._t_disparo(self._fin_musica(), d)

    def _empezar_fundido(self, duracion=None):
        sig = self._mirar_siguiente()
        if sig is None or len(self.audio) < 2:
            return
        paso = self.paso_actual()
        _disparo, dur_cfg, _g = self.config_fundido()
        tipo = paso["tipo"] if paso else "fundido"
        if paso and paso.get("eco_largo") and tipo == "eco":
            tipo = "eco_largo"          # plantilla «Eco largo» (set_dj.PLANTILLAS)
        curva = paso["curva"] if paso else "suave"
        tempo = bool(paso and paso["tempo"])
        if duracion:            # saltar un silencio sin fundido elegido: corto y sencillo
            tipo, curva, tempo = "fundido", "suave", False
        # solo si la siguiente ya esta lista (en disco o precargada)
        fuente = self._fuente_lista(sig)
        if fuente is None:
            return

        saliente = self.audio[self.activo]
        entrante = self.audio[1 - self.activo]
        pista_sale = self.actual
        objetivo_pista = self._avanzar()
        if objetivo_pista is None:
            return
        # a tempo: la que entra se acerca (hasta ±8 %) al tempo de la que sale
        ratio = 1.0
        if tempo:
            a_s, a_e = self._analisis_de(pista_sale), self._analisis_de(objetivo_pista)
            r = mezcla_dj.razon_tempo(mezcla_dj._bpm(a_s), mezcla_dj._bpm(a_e))
            if r:
                ratio = r
        self._gen += 1
        self.activo = 1 - self.activo
        self._fundido = {"saliente": saliente, "entrante": entrante,
                         "inicio": time.time(),
                         "dur": float(duracion or (mezcla_dj.DURACION_CORTE if tipo == "corte"
                                                   else dur_cfg)
                                      or self.ajustes["crossfade"] or FUNDIDO_DJ_CORTO),
                         "tipo": tipo, "curva": "corte" if tipo == "corte" else curva,
                         "graves": tipo == "graves", "ratio": ratio, "estado_filtros": None,
                         "base_sal": self.cadena_para(pista_sale),
                         "base_ent": self.cadena_para(objetivo_pista)}
        # la que entra empieza donde empieza su musica (o en su punto de entrada), y
        # alineada con el compás si se mezcla a tempo
        entrada = self._entrada_de(objetivo_pista, tempo or tipo == "corte")
        entrante.fijar_volumen(0)
        entrante.fijar_velocidad(self.velocidad * ratio)
        self._poner_af(entrante, self._fundido["base_ent"])
        self._cambiar_filtros(0.0)          # p. ej. la que entra llega sin graves
        entrante.cargar(fuente, inicio=entrada)
        self._fuente = fuente
        self.actual = objetivo_pista
        self._escucha_registrada = False
        self._segmentos = []
        self._duracion = float(objetivo_pista.get("duracion") or 0)
        self._posicion = entrada
        self.pista_cambio.emit(objetivo_pista)
        self.duracion_cambio.emit(self._duracion)
        info = dict(fuente.get("info") or {})
        info["local"] = bool(fuente.get("local"))
        self.calidad_cambio.emit(info)
        self.cola_cambio.emit()
        self._pasos_fundido.start()
        self._preparar_extras(self._gen)
        return True

    def _paso_fundido(self):
        f = self._fundido
        if not f:
            self._pasos_fundido.stop()
            return
        avance = min(1.0, (time.time() - f["inicio"]) / max(0.05, f["dur"]))
        v_ent, v_sal = mezcla_dj.curva_volumenes(f.get("curva", "suave"), avance)
        f["entrante"].fijar_volumen(self._vol() * v_ent)
        f["saliente"].fijar_volumen(self._vol() * v_sal)
        self._cambiar_filtros(avance)
        if avance >= 1.0:
            self._cerrar_fundido(completo=True)
            if self._prueba:
                prueba = self._prueba
                QTimer.singleShot(7000, lambda: self._fin_de_prueba(prueba))

    def _cambiar_filtros(self, avance):
        """Filtros de la transición (cambio de graves, filtro, eco): cambian por
        escalones según el avance del fundido."""
        f = self._fundido
        if not f:
            return
        sal, ent = mezcla_dj.partes_transicion(f.get("tipo", "fundido"), avance)
        if (sal, ent) == f.get("estado_filtros"):
            return
        f["estado_filtros"] = (sal, ent)
        self._poner_af(f["saliente"], mezcla_dj.combinar_filtros(f["base_sal"], sal))
        self._poner_af(f["entrante"], mezcla_dj.combinar_filtros(f["base_ent"], ent))

    def _cerrar_fundido(self, completo):
        """Acaba el fundido: la que salía se detiene y los dos motores vuelven a su sonido
        (la que sigue con el ecualizador de su canción, si lo tiene)."""
        f = self._fundido
        if not f:
            return
        if f.get("fino"):
            self.dj.cancelar()           # la mezcla fina se deshace en su sitio (dj_vivo.py)
            return
        f["saliente"].detener()
        self._fundido = None
        self._pasos_fundido.stop()
        self._poner_af(f["saliente"], self.cadena_filtros())
        self._poner_af(f["entrante"], f["base_ent"] if completo else self.cadena_para(self.actual))
        self._aplicar_volumen()
        ratio = f.get("ratio", 1.0)
        if completo and abs(ratio - 1.0) > 0.001:
            self._devolver_tempo(f["entrante"], ratio)
        elif abs(ratio - 1.0) > 0.001:
            f["entrante"].fijar_velocidad(self.velocidad)

    def _devolver_tempo(self, m, ratio):
        """Tras mezclar a tempo, la canción vuelve poco a poco a su velocidad."""
        pasos = 6

        def paso(i):
            if self._fundido or self.motor_actual() is not m:
                return
            m.fijar_velocidad(self.velocidad * (ratio + (1.0 - ratio) * i / pasos))
        for i in range(1, pasos + 1):
            QTimer.singleShot(int(700 * i), lambda i=i: paso(i))

    def _cortar_fundido(self):
        dj = getattr(self, "dj", None)
        if dj is not None and dj.fase:
            dj.cancelar()                # también lo preparado (la siguiente abierta en pausa)
        if self._fundido:
            self._cerrar_fundido(completo=False)

    # ------------------------------------------------------------ temporizador

    def programar_apagado(self, minutos=None, al_terminar=False):
        self._apagar_al_final = bool(al_terminar)
        self._temporizador.setInterval(1000)
        self._poner_factor_suave(1.0)
        if minutos:
            self._apagar_en = time.time() + minutos * 60
            self._temporizador.start()
            self.temporizador_cambio.emit(minutos * 60)
            self.aviso.emit(f"La música se detendrá en {minutos} min")
        elif al_terminar:
            self._apagar_en = None
            self._temporizador.stop()
            self.temporizador_cambio.emit(-1)
            self.aviso.emit("La música se detendrá al terminar esta canción")
        else:
            self._apagar_en = None
            self._temporizador.stop()
            self.temporizador_cambio.emit(None)
            self.aviso.emit("Temporizador desactivado")

    def restante_apagado(self):
        if self._apagar_al_final:
            return -1
        if self._apagar_en:
            return max(0, int(self._apagar_en - time.time()))
        return None

    def _tic_temporizador(self):
        if not self._apagar_en:
            self._temporizador.stop()
            return
        quedan = self._apagar_en - time.time()
        if quedan <= 0:
            self._apagar_en = None
            self._temporizador.stop()
            self._temporizador.setInterval(1000)
            self.temporizador_cambio.emit(None)
            self.pausar()
            # en pausa ya no se oye: el volumen vuelve a su sitio para la proxima vez
            self._poner_factor_suave(1.0)
            self.aviso.emit("Temporizador: música en pausa. ¡Buenas noches!")
            return
        if self.ajustes["apagado_suave"] and quedan <= APAGADO_SUAVE_SEG:
            # los ultimos 30 s el volumen baja poco a poco (a pasos de 0,2 s)
            if self._temporizador.interval() != 200:
                self._temporizador.setInterval(200)
            self._poner_factor_suave(quedan / APAGADO_SUAVE_SEG)
        elif self._factor_suave != 1.0:
            self._poner_factor_suave(1.0)
        segundos = int(quedan + 0.999)
        if segundos != getattr(self, "_ultimo_aviso_tempo", None):
            self._ultimo_aviso_tempo = segundos
            self.temporizador_cambio.emit(int(quedan))

    def _apagar_si_toca_al_cambiar(self, cambio):
        pass

    # ------------------------------------------------------------ sesion

    def _guardar_sesion_pronto(self):
        """Guardado de rutina (cambio de canción, cada ~15 s mientras suena): se prepara aquí y se
        escribe en otro hilo con su propia conexión, para que la interfaz nunca espere a la base
        (antes se quedaba esperando si la sincronización la tenía ocupada). El hilo solo toca
        datos de Python (texto y `EstadoSesion`), nunca el reproductor."""
        self._ultimo_guardado = time.time()
        try:
            datos = self._datos_sesion()
            if datos is None:
                return
            archivo = getattr(self.coleccion, "archivo", None)
            if not archivo:
                self.guardar_sesion()
                return
            texto = json.dumps(datos, ensure_ascii=False)    # aquí: los datos no cambian a medias
            estado = self._estado_sesion()
            if texto == estado.texto:
                return
            gen = estado.nueva()
            threading.Thread(target=_escribir_sesion_aparte, args=(estado, str(archivo), texto, gen),
                             name="guardar-sesion", daemon=True).start()
        except Exception:
            pass

    def _estado_sesion(self):
        estado = getattr(self, "_sesion_estado", None)
        if estado is None:
            estado = self._sesion_estado = EstadoSesion()
        return estado

    def _datos_sesion(self):
        if not self.actual:
            return None
        limpiar = lambda p: {k: v for k, v in p.items() if not k.startswith("_") or k == "_auto"}
        inicio = max(0, self.pos - 30)
        return {
            "secuencia": [limpiar(p) for p in self.secuencia[inicio:self.pos + 120]],
            "pos": self.pos - inicio,
            "proximas": [limpiar(p) for p in self.proximas[:100]],
            "contexto": self.contexto,
            "posicion": self._posicion,
            "modo": self.modo,
        }

    def guardar_sesion(self):
        """Guardado al momento (al cerrar o reabrir): no vuelve hasta que está escrito."""
        datos = self._datos_sesion()
        if datos is None:
            return
        estado = self._estado_sesion()
        gen = estado.nueva()
        with estado.escritor:
            self.coleccion.guardar_estado("sesion", datos)
            with estado.cerrojo:
                estado.escrita = max(estado.escrita, gen)
                estado.texto = None

    def restaurar_sesion(self):
        datos = self.coleccion.estado("sesion")
        if not datos or not datos.get("secuencia"):
            return False
        self.secuencia = datos["secuencia"]
        self.original = list(self.secuencia)
        self.pos = max(0, min(int(datos.get("pos", 0)), len(self.secuencia) - 1))
        self.proximas = datos.get("proximas") or []
        self.contexto = datos.get("contexto")
        self.actual = self.secuencia[self.pos]
        self._posicion = float(datos.get("posicion") or 0)
        self._duracion = float(self.actual.get("duracion") or 0)
        self.estado = "parado"
        self.pista_cambio.emit(self.actual)
        self.duracion_cambio.emit(self._duracion)
        self._emitir_posicion(forzar=True)
        self.estado_cambio.emit("parado")
        self.cola_cambio.emit()
        return True

    def adelantar_actual(self):
        """Con la app recién abierta: deja lista la canción donde te quedaste, para que pulsar ▶ suene ya
        (la primera vez YouTube tarda más: hay que cargar el extractor)."""
        p = self.actual
        if not p or self.estado != "parado" or self.modo != "audio" or not self.disponible:
            return False
        if (p.get("archivo") and os.path.exists(p["archivo"])) or (
                self.ajustes["preferir_descargado"] and p.get("video_id")
                and self.coleccion.copia_local(p["video_id"], False)):
            return False
        objetivo = p.get("video_id") or p.get("url")
        if not objetivo:
            return False
        en_segundo_plano(catalogo.resolver, objetivo, "audio", self.ajustes["calidad_audio"],
                         self.ajustes["codec_video"], self.ajustes, ok=lambda _d: None, error=lambda _e: None,
                         dueno=self)
        return True

    def cerrar(self):
        try:
            self.guardar_sesion()
        except Exception:
            pass
        self.cast.cerrar()
        # todos a la vez: 1,5 s como mucho entre todos, no cada uno
        for m in self._todos():
            m.cerrar(esperar=False)
        fin = time.monotonic() + 1.5
        for m in self._todos():
            m._apagado.wait(max(0.0, fin - time.monotonic()))
