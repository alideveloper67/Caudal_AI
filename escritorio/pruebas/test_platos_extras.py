# -*- coding: utf-8 -*-
"""Lo nuevo de los Platos de la PC, sin tarjeta de sonido ni mpv (el plato lleva su reloj, el mezclador se lee a mano):

- Mezclador propio: el disco se lee también hacia atrás; el scratch sigue a la mano (y se para si la mano se
  para); el giro hacia atrás va de −3× a parado; lo que suena se anota en la grabación y `platos_grabar` lo suma.
- Eco de salida a ritmo: espera al pulso, recoge un pulso, la canción se calla, las 8 repeticiones suenan y el
  plato se para con la mesa como estaba.
- Giro hacia atrás: en el pulso, mpv se para, el mezclador gira y el plato queda donde terminó el giro.
- Scratch con la mano: se puede ir hacia atrás; al soltar, si sonaba, sigue desde ahí.
- Sampler: los 8 sonidos de fábrica salen por síntesis (sin silencios, sin saturar, distintos entre sí); los huecos
  se guardan; un archivo propio se convierte con ffmpeg.
- Pads «puntos_dj»: formato común, viajan como «guardados» (para la sincronización) y lo que llega de la nube manda.
"""

import json
import math
import os
import sys
import wave

import numpy as np
import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtWidgets import QApplication  # noqa: E402

from descargador import platos_dsp as D  # noqa: E402
from descargador import platos_grabar as G  # noqa: E402
from descargador import platos_mezclador as MZ  # noqa: E402
from descargador import platos_sampler as PS  # noqa: E402
from descargador import puntos_dj as PDJ  # noqa: E402

SR = 44100


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def rampa_wav(ruta, segundos=20):
    """Canal izquierdo = el segundo de la canción / 100 (así se lee la posición en lo que sale)."""
    t = np.arange(int(segundos * SR)) / SR
    x = np.stack([t / 100.0, t / 100.0], 1)
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())
    return str(ruta)


# ================================================================ mezclador propio

def test_disco_lee_en_cualquier_posicion_y_hacia_atras(tmp_path):
    d = MZ.Disco(rampa_wav(tmp_path / "r.wav"))
    assert d.duracion == pytest.approx(20.0, abs=1e-3)
    pos = np.array([5.0, 4.5, 4.0, 3.0]) * SR                       # hacia atrás
    x = d.leer(pos)
    assert x[:, 0] * 100 == pytest.approx([5.0, 4.5, 4.0, 3.0], abs=0.01)
    assert np.all(d.leer(np.array([-10.0, 30 * SR])) == 0)          # fuera de la canción: silencio
    d.cerrar()


def test_scratch_sigue_a_la_mano_y_se_para_con_ella(tmp_path):
    d = MZ.Disco(rampa_wav(tmp_path / "r.wav"))
    r = MZ.Rasgado(d, 10.0)
    r.mover(-1.0)                                                   # la mano tira 1 s hacia atrás
    salida = np.concatenate([r.generar(MZ.BLOQUE) for _ in range(40)])  # ~0,46 s
    posiciones = salida[:, 0] * 100
    assert posiciones[0] > posiciones[-1]                           # sonó hacia atrás
    assert posiciones[-1] == pytest.approx(9.0, abs=0.02)           # y llegó a donde está la mano
    assert r.segundos == pytest.approx(9.0, abs=0.01)
    # con la mano quieta el disco está quieto: lo que sale es constante (sin sonido que avance)
    quieto = r.generar(MZ.BLOQUE)[:, 0]
    assert np.ptp(quieto) < 1e-4
    # soltar: vuelve a girar a la tasa y se apaga solo
    r.soltar(1.0, 0.05)
    trozos = [r.generar(MZ.BLOQUE) for _ in range(10)]
    assert r.terminada and trozos[0][:, 0][-1] * 100 > 9.0
    d.cerrar()


def test_giro_hacia_atras_frena_hasta_parar():
    pos, env, final = MZ.trayectoria_giro(30.0, 1.0, velocidad=3.0)
    v = np.diff(pos) * SR / SR                                      # muestras por muestra = velocidad
    assert v[0] == pytest.approx(-3.0, abs=0.01)                    # arranca a −3×
    assert abs(v[-1]) < 0.01                                        # y acaba parado
    assert np.all(np.diff(v) >= -1e-9)                              # frena siempre, sin tirones
    assert final == pytest.approx(30.0 - 3.0 * 1.0 / 3, abs=1e-3)   # recorre v0·T/3 = 1 s
    assert env[0] == 0 and env[-1] == pytest.approx(0, abs=1e-6) and env.max() == 1


def test_mezclador_suma_sin_saturar_y_anota_en_la_grabacion():
    class Grab:
        activa = True
        eventos = []

        def anotar(self, plato, tipo, datos):
            self.eventos.append((len(self.eventos) * MZ.BLOQUE / SR, plato, tipo, datos))
    g = Grab()
    m = MZ.Mezclador(g, salida=False)
    uno = np.full((MZ.BLOQUE * 3, 2), 0.7, np.float32)
    m.tocar(uno)
    m.tocar(uno, volumen=1.0, ganancia=lambda: 0.5)
    x = m.generar(MZ.BLOQUE)
    assert x.max() <= 0.98 and x.max() > 0.9                        # 1,05 de suma, con techo suave
    for _ in range(3):
        m.generar(MZ.BLOQUE)
    assert not m.sonando                                            # las muestras terminaron solas
    assert [e[2] for e in g.eventos] == ["audio"] * 3               # el silencio no se anota
    # platos_grabar las suma tal cual en su instante y no las confunde con un plato
    salida = np.zeros((SR, 2), np.float32)
    G.sumar_audio_propio(salida, g.eventos)
    assert salida[:MZ.BLOQUE].max() == pytest.approx(x.max(), abs=1e-6)
    assert G._por_plato(g.eventos) == {}


# ================================================================ el plato (sin mpv)

@pytest.fixture
def mesa(app, monkeypatch, tmp_path):
    from descargador import platos_motor as PM
    monkeypatch.setattr(PM.Plato, "_abrir_mpv", lambda self: None)
    m = PM.Mesa(None, salida_mezclador=False)
    ruta = rampa_wav(tmp_path / "r.wav", 60)
    for pl in m.platos.values():
        pl.cargar({"titulo": "Rampa", "clave": "r"}, ruta, None, 60.0)
        pl.rejilla = D.Rejilla.fija(120.0, 0.0, 60.0)               # un pulso cada 0,5 s
        pl.estado.periodo = 0.5
    yield m
    m.cerrar()


def esperar(app, cond, maximo=6.0):
    import time
    fin = time.time() + maximo
    while not cond() and time.time() < fin:
        app.processEvents()
        time.sleep(0.005)
    return cond()


def test_eco_de_salida_a_ritmo(app, mesa):
    import time
    A = mesa.platos["A"]
    A.ir_a(10.2)
    A.reproducir(True)
    assert A.segundos_al_pulso() == pytest.approx(0.3, abs=0.03)
    A.eco_salida()
    assert A.eco_saliendo and not A.estado.eco                       # aún no: espera al pulso
    t0 = time.monotonic()
    assert esperar(app, lambda: A.estado.eco)
    assert time.monotonic() - t0 == pytest.approx(0.3, abs=0.06)     # en el pulso
    assert A.estado.division_eco == 1.0 and A.estado.entrada == 1.0
    assert esperar(app, lambda: A.estado.entrada == 0.0)             # un pulso después la canción se calla
    assert time.monotonic() - t0 == pytest.approx(0.8, abs=0.08)
    assert A.sonando                                                 # pero las repeticiones siguen sonando
    assert esperar(app, lambda: not A.eco_saliendo, 8)               # 8 repeticiones de 1 pulso = 4 s
    assert time.monotonic() - t0 == pytest.approx(0.8 + 4.0 + 0.15, abs=0.2)
    assert not A.sonando and A.estado.entrada == 1.0 and not A.estado.eco   # parado y la mesa como estaba
    assert A.estado.division_eco == 0.5


def test_eco_de_salida_se_cancela_con_play(app, mesa):
    A = mesa.platos["A"]
    A.ir_a(4.0)
    A.reproducir(True)
    A.eco_salida()
    assert esperar(app, lambda: A.estado.entrada == 0.0, 3)
    A.reproducir(False)                                              # pausa a mano: se corta y se restaura
    assert not A.eco_saliendo and A.estado.entrada == 1.0 and not A.estado.eco


def test_giro_hacia_atras(app, mesa):
    A = mesa.platos["A"]
    A.ir_a(20.1)
    A.reproducir(True)
    A.giro_atras()
    assert A.girando and A.sonando                                   # espera al pulso
    assert esperar(app, lambda: not A.sonando, 2)                    # en el pulso mpv se para...
    assert mesa.mezclador.sonando                                    # ...y el mezclador gira
    x = mesa.mezclador.generar(MZ.BLOQUE * 20)[:, 0] * 100
    assert x[len(x) // 4] > x[-1] > 0                                # hacia atrás (tras la entrada suave)
    assert esperar(app, lambda: not A.girando, 3)
    # dura 2 pulsos (1 s) y recorre v0·T/3 = 1 s de canción hacia atrás desde el pulso (20,5)
    assert A.posicion() == pytest.approx(19.5, abs=0.06)
    assert not A.sonando


def test_scratch_con_la_mano(app, mesa):
    A = mesa.platos["A"]
    A.ir_a(30.0)
    A.reproducir(True)
    assert A.rasgar_empezar()
    assert A.rasgando and not A.sonando
    for _ in range(10):
        A.rasgar_mover(-0.05)                                        # medio segundo hacia atrás
    mesa.mezclador.generar(MZ.BLOQUE * 30)
    assert A.posicion() == pytest.approx(29.5, abs=0.05)             # la onda enseña dónde está la mano
    A.rasgar_soltar()
    assert A.sonando and not A.rasgando                              # sonaba: sigue desde ahí
    assert A.posicion() == pytest.approx(29.5 + mesa.retardo, abs=0.08)
    # con la rueda del controlador (toque + giro)
    A.jog_toque(True)
    assert A.rasgando
    A.jog_mover(-64)                                                 # media vuelta atrás = 0,9 s
    mesa.mezclador.generar(MZ.BLOQUE * 30)
    assert A.posicion() == pytest.approx(29.5 + mesa.retardo - 0.9, abs=0.1)
    A.jog_toque(False)
    assert not A.rasgando


def test_voz_y_musica_rapido_y_separada(app, mesa, tmp_path):
    A = mesa.platos["A"]
    A.voz_musica(voz=False)
    assert D.ganancias_voz(A.estado) == {"vo": 0.0, "in": 1.0, "vz": 0.0}
    # al llegar la canción separada con el plato sonando, espera a que pare
    t = np.arange(SR * 5) / SR
    cuatro = np.stack([t / 100, t / 100, t / 200, t / 200], 1)
    ruta = str(tmp_path / "s.stems.wav")
    with wave.open(ruta, "wb") as w:
        w.setnchannels(4)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((cuatro * 32767).astype("<i2").tobytes())
    A.reproducir(True)
    assert A.usar_stems(ruta) is False and A.stems_pendiente
    A.reproducir(False)
    assert A.separada and A.ruta == ruta and not A.stems_pendiente
    assert A.estado.voz is False                                     # se conserva lo que estaba apagado
    assert D.ganancias_voz(A.estado) == {"vz": 0.0, "in": 1.0}
    # el scratch también respeta la voz apagada (lee la parte de la música del WAV de 4 canales)
    d = A._abrir_disco()
    assert d.leer(np.array([2.0 * SR]))[0, 0] == pytest.approx(0.01, abs=1e-3)


# ================================================================ sampler

def test_sonidos_de_fabrica_por_sintesis():
    firmas = []
    for nombre in PS.SONIDOS:
        x = PS.sintetizar(nombre)
        assert x.ndim == 2 and x.shape[1] == 2 and x.dtype == np.float32, nombre
        assert 0.2 * SR < len(x) < 5 * SR, nombre
        assert np.isfinite(x).all() and np.abs(x).max() <= 0.86, nombre
        assert np.sqrt(np.mean(x ** 2)) > 0.02, nombre                   # se oye
        E = np.abs(np.fft.rfft(x[:, 0], 8192))
        firmas.append(E / np.linalg.norm(E))
    # todos distintos entre sí
    for i in range(len(firmas)):
        for j in range(i + 1, len(firmas)):
            assert float(firmas[i] @ firmas[j]) < 0.97


def test_huecos_se_guardan_y_aceptan_archivos(tmp_path):
    class Almacen(dict):
        def estado(self, k, d=None):
            return json.loads(json.dumps(self.get(k, d)))

        def guardar_estado(self, k, v):
            self[k] = json.loads(json.dumps(v))
    al = Almacen()
    h = PS.Huecos(al)
    assert [h.nombre(i) for i in range(8)] == [PS.SONIDOS[n] for n in PS.DE_FABRICA]
    h.poner_fabrica(2, "campana")
    from descargador.reproduccion import _ffmpeg_exe
    origen = rampa_wav(tmp_path / "mio.wav", 1)
    ruta = PS.importar_archivo(origen, 5, _ffmpeg_exe(), str(tmp_path))
    h.poner_archivo(5, ruta, "Mi grito")
    otra = PS.Huecos(al)
    assert otra.nombre(2) == "Campana" and otra.nombre(5) == "Mi grito"
    assert len(otra.audio(5)) == pytest.approx(SR, abs=10)
    os.remove(ruta)                                                   # si el archivo desaparece, vuelve el de fábrica
    otra._audio.clear()
    assert len(otra.audio(5)) > 0 and otra.nombre(5) == PS.SONIDOS[PS.DE_FABRICA[5]]
    with pytest.raises(RuntimeError):
        PS.importar_archivo(str(tmp_path / "no_existe.mp3"), 0, _ffmpeg_exe(), str(tmp_path))


# ================================================================ pads «puntos_dj»

class ColFalsa:
    """Lo justo de la colección: estado + guardados con las órdenes para la nube."""

    def __init__(self):
        self.est = {}
        self.g = {}
        self.ordenes = []

    def estado(self, k, d=None):
        return json.loads(json.dumps(self.est.get(k, d)))

    def guardar_estado(self, k, v):
        self.est[k] = json.loads(json.dumps(v))

    def guardar(self, e):
        self.g[(e["tipo"], e["id"])] = dict(e)
        self.ordenes.append(("guardado_poner", e["tipo"], e["id"]))

    def olvidar(self, tipo, ident):
        self.g.pop((tipo, ident), None)
        self.ordenes.append(("guardado_quitar", tipo, ident))

    def guardados(self, tipo=None):
        return [dict(v) for (t, _i), v in self.g.items() if tipo is None or t == tipo]


def test_puntos_dj_formato_y_sincronizacion():
    col = ColFalsa()
    assert PDJ.leer(col, "yt:a") == [None] * 8
    PDJ.guardar(col, "yt:a", [1.23456, None, "x", 70, float("nan"), -3, None, 200.5, 99])
    esperado = [1.2346, None, None, 70.0, None, None, None, 200.5]
    assert col.est["puntos_dj"] == {"yt:a": esperado}                # el mapa del formato común
    assert col.g[("puntos_dj", "yt:a")]["puntos"] == esperado        # y el guardado que viaja a la nube
    assert col.ordenes[-1] == ("guardado_poner", "puntos_dj", "yt:a")
    # llega de la nube (el teléfono cambió un punto): manda y se copia al mapa local
    col.g[("puntos_dj", "yt:a")]["puntos"] = [5.0] + [None] * 7
    col.g[("puntos_dj", "yt:a")]["colores"] = [0xFFFF0000] + [None] * 7     # el teléfono pinta sus pads
    assert PDJ.leer(col, "yt:a") == [5.0] + [None] * 7
    assert col.est["puntos_dj"]["yt:a"] == [5.0] + [None] * 7
    PDJ.guardar(col, "yt:a", [5.0, 6.0])                                    # la PC los cambia: conserva los colores
    assert col.g[("puntos_dj", "yt:a")]["colores"][0] == 0xFFFF0000
    PDJ.guardar(col, "yt:a", [5.0])
    # la nube aún no lo tiene (p. ej. falta el SQL): se queda lo local y se vuelve a mandar
    col.g.clear()
    n = len(col.ordenes)
    assert PDJ.leer(col, "yt:a") == [5.0] + [None] * 7 and len(col.ordenes) == n + 1
    # vaciar los 8 borra también el guardado
    PDJ.guardar(col, "yt:a", [None] * 8)
    assert col.ordenes[-1] == ("guardado_quitar", "puntos_dj", "yt:a") and "yt:a" not in col.est["puntos_dj"]
    # los hot cues de antes («platos_cues») se leen mientras no haya puntos nuevos
    col.est["platos_cues"] = {"yt:b": {"cue": 1.0, "hot": {"0": 3.5, "7": 9.0}}}
    assert PDJ.leer(col, "yt:b") == [3.5] + [None] * 6 + [9.0]
    assert PDJ.todos(col) == {}
    PDJ.guardar(col, "yt:c", [None, 2.0])
    assert PDJ.todos(col) == {"yt:c": [None, 2.0] + [None] * 6}


def test_el_plato_guarda_y_lee_sus_pads(app, monkeypatch, tmp_path):
    from descargador import platos_motor as PM
    monkeypatch.setattr(PM.Plato, "_abrir_mpv", lambda self: None)
    col = ColFalsa()
    m = PM.Mesa(col, salida_mezclador=False)
    ruta = rampa_wav(tmp_path / "r.wav", 30)
    A = m.platos["A"]
    A.cargar({"titulo": "x", "clave": "yt:z"}, ruta, None, 30.0)
    A.cuantizar = False
    A.ir_a(12.5)
    A.hot_cue(3)
    assert col.est["puntos_dj"]["yt:z"][3] == 12.5
    assert col.est["platos_cues"]["yt:z"] == {"cue": A.cue.punto}    # el CUE principal sigue aparte
    col.g[("puntos_dj", "yt:z")]["puntos"] = [None, 4.0] + [None] * 6   # el teléfono los cambió
    B = m.platos["B"]
    B.cargar({"titulo": "x", "clave": "yt:z"}, ruta, None, 30.0)
    assert B.hot == {1: 4.0}
    m.cerrar()


def test_compases_hasta_la_frase():
    from descargador.ui.paginas.platos_controles import compases_a_frase
    r = D.Rejilla.fija(120.0, 0.0, 120.0)
    r.frases = [0.0, 16.0, 32.0]                                     # una frase cada 8 compases
    assert compases_a_frase(r, 0.5) == 8
    assert compases_a_frase(r, 14.1) == 1
    assert compases_a_frase(r, 40.0) == 0
    assert math.isclose(r.periodo(), 0.5)


# ================================================================ pantalla de cabina

def test_cabina_baila_con_lo_que_suena(app, mesa, tmp_path):
    from descargador.ui.paginas import platos_cabina as CB
    # el espectro pone un tono de 1 kHz en su banda (y casi nada en las demás)
    t = np.arange(CB.VENTANA) / SR
    x = np.stack([np.sin(2 * np.pi * 1000 * t)] * 2, 1) * 0.5
    b = CB.bandas_espectro(x)
    bordes = np.geomspace(40, 16000, CB.BARRAS + 1)
    i = int(np.searchsorted(bordes, 1000) - 1)
    assert b[i] > 0.8 and b[0] < 0.3 and b[-1] < 0.3

    class Pagina:
        def __init__(self):
            self.mesa, self.col, self.elegida_que_sigue = mesa, None, {"titulo": "La próxima"}
            self.cerrada = 0
            self.colores = {"A": "#22d3ee", "B": "#c084fc"}

        def window(self):
            return None

        def _usuario(self):
            return "aligeri"

        def cabina_cerrada(self):
            self.cerrada += 1
    pag = Pagina()
    cab = CB.Cabina(pag)
    cab.resize(960, 540)
    A, B = mesa.platos["A"], mesa.platos["B"]
    tono = str(tmp_path / "tono.wav")                    # A suena un tono de 1 kHz (la rampa no tiene agudos)
    tt = np.arange(SR * 30) / SR
    with wave.open(tono, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.repeat(np.sin(2 * np.pi * 1000 * tt)[:, None], 2, 1) * 0.5 * 32767).astype("<i2").tobytes())
    A.cargar({"titulo": "Tono A", "artista": "Prueba", "clave": "tono"}, tono, None, 30.0)
    A.ir_a(10.0)
    A.reproducir(True)
    mesa.fijar_cruce(0.0)                                 # solo se oye A
    assert cab.dominante()[0] is A
    assert cab.siguiente(A) is B.pista                    # B está cargado: es «la que sigue»
    B.pista = A.pista
    assert cab.siguiente(A) == {"titulo": "La próxima"}   # si no, la que eligió «¿Qué sigue?»
    for _ in range(3):
        cab._cuadro()
    assert cab.niveles.max() > 0                          # lee el audio del plato que suena
    assert cab.nombre_dj() == "aligeri"
    img = cab.grab().toImage()                            # se dibuja sin errores
    assert img.width() == 960 and img.height() == 540
    from PySide6.QtGui import QKeyEvent
    from PySide6.QtCore import QEvent, Qt
    cab.keyPressEvent(QKeyEvent(QEvent.KeyPress, Qt.Key_Escape, Qt.NoModifier))
    assert pag.cerrada == 1 and not cab.isVisible()
    cab.deleteLater()
