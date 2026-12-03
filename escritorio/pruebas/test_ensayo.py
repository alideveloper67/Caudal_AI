# -*- coding: utf-8 -*-
"""Modo ensayo: cuentas (tempo, tono, partes, bucle A–B, pulso), los ganchos del reproductor, el control y la
pantalla (Qt offscreen, sin ventanas ni sonido)."""

import os
import sys
import tempfile
import time
import wave

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", r"C:\Windows\Fonts")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import Qt  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
from PySide6.QtWidgets import QApplication, QPushButton  # noqa: E402

from descargador import ensayo_audio as EA  # noqa: E402
from descargador import separacion  # noqa: E402

CAPTURAS = os.environ.get("CAUDAL_CAPTURAS", "")


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


# ======================================================================== cuentas

def test_tempo_mapeo():
    assert EA.velocidad_de(100) == 1.0
    assert EA.velocidad_de(50) == 0.5
    assert EA.velocidad_de(150) == 1.5
    assert EA.velocidad_de(10) == 0.5 and EA.velocidad_de(400) == 1.5        # dentro del rango
    assert EA.tempo_de(0.75) == 75
    assert EA.tempo_de(0.333) == 50
    assert EA.tempo_de("x") == 100
    assert EA.tempo_valido(87.4) == 87


def test_tono_mapeo():
    assert EA.factor_tono(0) == 1.0
    assert EA.factor_tono(12) == pytest.approx(2.0)
    assert EA.factor_tono(-12) == pytest.approx(0.5)
    assert EA.factor_tono(7) == pytest.approx(1.498307, abs=1e-6)          # quinta justa
    assert EA.factor_tono(30) == pytest.approx(2.0)                         # se acota a ±12
    assert EA.filtro_tono(1) == "rubberband@tono=pitch=1.059463"
    assert EA.texto_tono(0) == "Tono original"
    assert EA.texto_tono(-1) == "-1 semitono"
    assert EA.texto_tono(3) == "+3 semitonos"


def test_mezcla_silencio_y_solo():
    m = EA.Mezcla()
    assert m.es_normal()
    m.alternar_silencio("voz")
    assert m.ganancias() == {"voz": 0.0, "bateria": 1.0, "bajo": 1.0, "resto": 1.0}
    m.alternar_solo("bajo")
    assert m.ganancias() == {"voz": 0.0, "bateria": 0.0, "bajo": 1.0, "resto": 0.0}
    m.alternar_solo("voz")                     # solo de una parte callada: deja de estar callada
    assert m.ganancias()["voz"] == 1.0 and not m.silencio["voz"]
    m.poner_volumen("bajo", 0.4)
    assert m.ganancias()["bajo"] == 0.4
    m.poner_volumen("bajo", 7)
    assert m.volumen["bajo"] == 1.0
    m.quitar("bateria")
    assert m.ganancias() == {"voz": 1.0, "bateria": 0.0, "bajo": 1.0, "resto": 1.0}
    m.reiniciar()
    assert m.es_normal()


def test_filtro_al_momento():
    g = {"voz": 0.0, "bateria": 1.0, "bajo": 0.5, "resto": 1.0}
    f = EA.filtro_al_momento(g)
    assert f.startswith("@ensayo:lavfi=[aformat=channel_layouts=stereo")
    assert "volume@voz=volume=0.0000" in f and "volume@bajo=volume=0.5000" in f
    assert "volume@lados=volume=1.0000" in f and "volume@aire=volume=1.0000" in f
    assert "rubberband" not in f
    assert f.count("[") == f.count("]")
    assert EA.filtro_al_momento(g, -2).endswith(",rubberband@tono=pitch=0.890899]")


def test_filtro_separado():
    f = EA.filtro_separado({"voz": 0.0, "bateria": 1, "bajo": 1, "resto": 1}, 3)
    assert "pan=stereo|c0=c0|c1=c1,volume@voz=volume=0.0000" in f
    assert f.endswith("rubberband@tono=pitch=1.189207]")
    assert EA.filtro({}, 0, separado=True) == EA.filtro_separado({}, 0)


def test_ordenes_cambio():
    normal = {p: 1.0 for p in EA.PARTES}
    sin_voz = dict(normal, voz=0.0)
    assert EA.ordenes_cambio((normal, 0), (sin_voz, 0), True) == [("volume", "0.0000", "volume@voz")]
    assert EA.ordenes_cambio((normal, 0), (sin_voz, 0), False) == [("volume", "0.0000", "volume@voz")]
    sin_resto = dict(normal, resto=0.0)
    assert sorted(EA.ordenes_cambio((normal, 0), (sin_resto, 0), False)) == [
        ("volume", "0.0000", "volume@aire"), ("volume", "0.0000", "volume@lados")]
    assert EA.ordenes_cambio((normal, 2), (normal, 3), True) == [("pitch", "1.189207", "rubberband@tono")]
    assert EA.ordenes_cambio((normal, 0), (normal, 3), True) is None       # entra rubberband: hay que rehacer
    assert EA.ordenes_cambio((normal, 3), (normal, 0), False) is None
    assert EA.ordenes_cambio((normal, 0), (dict(normal, bateria=0.0), 0), False) == []   # sin control al momento


def test_bucle_puntos():
    b = EA.Bucle(200)
    assert not b.listo and b.texto() == "Sin bucle"
    b.poner_a(10)
    b.poner_b(15.5)
    assert b.listo and (b.a, b.b) == (10, 15.5)
    b.poner_b(4)                       # B antes de A: se cambian
    assert (b.a, b.b) == (4, 10)
    b.poner_b(4.1)                     # demasiado corto: sin B
    assert b.b is None and not b.listo
    assert b.poner_tramo(30, 20) and (b.a, b.b) == (20, 30)
    assert not b.poner_tramo(5, 5.1)
    b.empujar("a", -0.05)
    assert b.a == pytest.approx(19.95)
    b.empujar("a", 100)                # no cruza B
    assert b.a == pytest.approx(30 - EA.BUCLE_MIN_S)
    b.empujar("b", 500)
    assert b.b == 200                  # no pasa del final
    b.poner_tramo(-5, 300)
    assert (b.a, b.b) == (0, 200)
    b.limpiar()
    assert b.a is None and b.b is None


def test_bucle_cuenta_vueltas():
    b = EA.Bucle(120)
    b.poner_tramo(10, 20)
    b.vueltas = 3
    assert b.al_avanzar(None, 11) is None
    assert b.al_avanzar(15, 15.1) is None
    assert b.al_avanzar(19.9, 10.05) == "vuelta"     # mpv saltó de B a A
    assert b.al_avanzar(19.8, 10.1) == "vuelta"
    assert b.al_avanzar(40, 10) is None              # un salto que no viene de B no cuenta
    assert b.al_avanzar(19.9, 10.0) == "fin"
    assert b.hechas == 3
    b.vueltas = 0
    for _ in range(20):
        assert b.al_avanzar(19.9, 10.0) == "vuelta"  # sin fin


def test_pulso_y_tiempos():
    assert EA.pulso_de(None) is None
    assert EA.pulso_de({"bpm": 0}) is None
    assert EA.pulso_de({"bpm": 300}) is None
    assert EA.pulso_de({"bpm": 120, "fase": 0.25}) == (120.0, 0.25)
    assert EA.intervalo_s(120) == 0.5
    assert EA.intervalo_s(120, 0.5) == 1.0                         # a mitad de tempo, el doble de espera
    assert EA.siguiente_tiempo(1.0, 120, 0.25) == pytest.approx(1.25)
    assert EA.siguiente_tiempo(1.25, 120, 0.25) == pytest.approx(1.25)
    assert EA.tiempos_entre(0, 2, 120, 0.25) == [0.25, 0.75, 1.25, 1.75]
    assert EA.es_primero_del_compas(2.25, 120, 0.25)
    assert not EA.es_primero_del_compas(2.75, 120, 0.25)
    assert EA.cuenta_previa(120, 1.0, 4) == [0.0, 0.5, 1.0, 1.5]
    assert EA.cuenta_previa(120, 0.5, 4) == [0.0, 1.0, 2.0, 3.0]
    assert EA.cuenta_previa(0) == []
    assert EA.tiempo_anterior(1.0, 120, 0.25) == pytest.approx(0.75)
    assert EA.tiempo_anterior(1.25, 120, 0.25) == pytest.approx(1.25)


def test_clic_y_picos(tmp_path):
    ruta = EA.escribir_clic(tmp_path / "c.wav", agudo=True)
    with wave.open(ruta) as w:
        assert w.getnchannels() == 1 and w.getframerate() == 22050 and 0.03 < w.getnframes() / 22050 < 0.06
    p = EA.picos([0, 100, -32768, 50, 0, 0, 16384, 0], 4)
    assert p == [0.0031, 1.0, 0.0, 0.5]
    assert EA.picos([], 5) == []
    assert EA.tiempo(83.45) == "1:23,4" or EA.tiempo(83.45) == "1:23,5"


# ======================================================================== ganchos del reproductor

class MotorFalso:
    es_video = False

    def __init__(self):
        self.filtros = []
        self.cargas = []
        self.ordenes = []
        self.pausado = False
        self.pos = 0.0
        self.fuente = None
        self.velocidad = 1.0

    def fijar_volumen(self, v):
        pass

    def fijar_velocidad(self, v):
        self.velocidad = v

    def fijar_filtros(self, af):
        self.filtros.append(af)

    def cargar(self, fuente, inicio=0.0, pausado=False):
        self.fuente = fuente
        self.cargas.append((fuente, inicio, pausado))

    def detener(self):
        pass

    def pausar(self, si=True):
        self.pausado = bool(si)

    def en_pausa(self):
        return self.pausado

    def posicion_actual(self):
        return self.pos

    def buscar(self, s):
        self.pos = s

    def orden(self, funcion, clave=None):
        registro = Grabadora()
        funcion(registro)
        self.ordenes.append((clave, registro.hecho))


class Grabadora:
    """Se hace pasar por mpv y apunta lo que se le pidió."""

    def __init__(self):
        self.hecho = []

    def command(self, *args):
        self.hecho.append(("command",) + args)

    def __setitem__(self, k, v):
        self.hecho.append(("set", k, v))


def _pista(n, archivo="", dur=200):
    p = {"tipo": "pista", "clave": f"yt:vid{n:08d}", "video_id": f"vid{n:08d}", "titulo": f"Canción {n}",
         "artista": "Artista", "duracion": dur, "miniatura": ""}
    if archivo:
        p["archivo"] = archivo
    return p


@pytest.fixture
def repro(app, monkeypatch, tmp_path):
    from descargador import mpv_carga
    monkeypatch.setattr(mpv_carga, "modulo", lambda: None)
    from descargador.coleccion import Coleccion
    from descargador.config import Ajustes
    from descargador.reproduccion import Reproductor
    a = Ajustes()
    a["sponsorblock"] = False
    a["autoplay"] = False
    r = Reproductor(a, Coleccion())
    r.disponible = True
    r.audio = [MotorFalso(), MotorFalso()]
    r.activo = 0
    a1, a2 = tmp_path / "a.opus", tmp_path / "b.opus"
    a1.write_bytes(b"x")
    a2.write_bytes(b"x")
    pistas = [_pista(1, str(a1)), _pista(2, str(a2))]
    r.secuencia, r.original = list(pistas), list(pistas)
    r.pos, r.actual = 0, pistas[0]
    r._duracion = 200.0
    r.estado = "sonando"
    r.audio[0].fuente = {"archivo": str(a1)}
    return r, pistas, tmp_path


def test_cadena_con_tramo_de_ensayo_solo_para_esa_pista(repro):
    r, pistas, _ = repro
    base = r.cadena_filtros(pistas[0])
    r.fijar_ensayo(pistas[0], af="@ensayo:lavfi=[volume@voz=volume=0]", af_partes="@ensayo:lavfi=[asplit]")
    con = r.cadena_filtros(pistas[0])
    assert con.startswith("@ensayo:lavfi=[volume@voz=volume=0]")
    assert con == ("@ensayo:lavfi=[volume@voz=volume=0]" + ("," + base if base else ""))
    assert r.cadena_filtros(pistas[1]) == base                 # la siguiente suena como siempre
    assert r.cadena_filtros(None) == base
    assert r.audio[0].filtros[-1].startswith("@ensayo")        # se aplicó al motor que suena
    r.fijar_ensayo(None)
    assert r.cadena_filtros(pistas[0]) == base


def test_ensayo_con_partes_carga_el_archivo_de_partes(repro):
    r, pistas, tmp = repro
    partes = tmp / "partes.flac"
    partes.write_bytes(b"x")
    m = r.audio[0]
    m.pos = 42.0
    r.fijar_ensayo(pistas[0], af="@ensayo:lavfi=[vivo]", af_partes="@ensayo:lavfi=[partes]",
                   archivo=str(partes), recargar=True)
    fuente, inicio, pausado = m.cargas[-1]
    assert fuente["archivo"] == str(partes) and inicio == pytest.approx(42.0) and pausado is False
    assert r.cadena_filtros(pistas[0]).startswith("@ensayo:lavfi=[partes]")
    # en video no hay partes: el tramo al momento
    r.modo = "video"
    assert r.cadena_filtros(pistas[0]).startswith("@ensayo:lavfi=[vivo]")
    r.modo = "audio"
    # al salir vuelve la fuente de siempre en el mismo segundo
    m.pos = 50.0
    r.fijar_ensayo(None, recargar=True)
    fuente, inicio, _ = m.cargas[-1]
    assert fuente["archivo"] == pistas[0]["archivo"] and inicio == pytest.approx(50.0)


def test_partes_borradas_no_rompen(repro):
    r, pistas, tmp = repro
    r.fijar_ensayo(pistas[0], af="a", af_partes="b", archivo=str(tmp / "no_existe.flac"))
    assert r.cadena_filtros(pistas[0]).startswith("a")
    assert r._archivo_ensayo(pistas[0]) is None


# ======================================================================== control

class _Ctx:
    def __init__(self, r):
        self.reproductor = r
        self.ajustes = r.ajustes


def _control(r, monkeypatch):
    from descargador.ui.ensayo import ControlEnsayo
    monkeypatch.setattr(separacion, "buscar_en_cache", lambda *_a, **_k: None)
    c = ControlEnsayo(_Ctx(r))
    c.pedir_onda = lambda: None
    c.sonidos = []
    c.sonar = lambda agudo=False: c.sonidos.append(agudo)
    return c


def _comandos(m):
    return [h for _clave, hechos in m.ordenes for h in hechos if h[0] == "command"]


def test_control_cambios_al_momento_con_af_command(repro, monkeypatch):
    r, pistas, _ = repro
    m = r.audio[0]
    c = _control(r, monkeypatch)
    c.entrar()
    assert m.filtros[-1].startswith("@ensayo:lavfi=[aformat=channel_layouts=stereo")
    puestas = len(m.filtros)
    c.alternar_silencio("voz")
    assert ("command", "af-command", "ensayo", "volume", "0.0000", "volume@voz") in _comandos(m)
    assert len(m.filtros) == puestas                        # sin rehacer la cadena (sin cortes)
    assert "volume@voz=volume=0.0000" in r._ensayo["af"]    # pero queda recordado
    c.poner_tono(2)                                          # entra rubberband: se rehace
    assert len(m.filtros) == puestas + 1 and "rubberband@tono=pitch=1.122462" in m.filtros[-1]
    c.poner_tono(3)                                          # ya estaba: al momento
    assert ("command", "af-command", "ensayo", "pitch", "1.189207", "rubberband@tono") in _comandos(m)
    assert c.parte_disponible("voz") and not c.parte_disponible("bateria")
    c.salir()
    assert r._ensayo is None


def test_control_tempo_y_se_restaura(repro, monkeypatch):
    r, _p, _ = repro
    r.velocidad = 1.0
    c = _control(r, monkeypatch)
    c.entrar()
    c.poner_tempo(75)
    assert r.velocidad == 0.75 and r.audio[0].velocidad == 0.75
    c.poner_tempo(10)
    assert c.tempo == 50 and r.velocidad == 0.5
    assert r.ajustes["velocidad"] in (1.0, None, 1)         # no se guarda como ajuste
    c.salir()
    assert r.velocidad == 1.0


def test_control_bucle_en_mpv(repro, monkeypatch):
    r, _p, _ = repro
    m = r.audio[0]
    c = _control(r, monkeypatch)
    c.entrar()
    m.pos = 12.0
    c.poner_a()
    m.pos = 18.5
    c.poner_b()
    assert c.bucle_activo
    ultimos = [h for clave, hh in m.ordenes if clave == "ensayo-ab" for h in hh][-2:]
    assert ultimos == [("set", "ab-loop-a", 12.0), ("set", "ab-loop-b", 18.5)]
    c.poner_vueltas(2)
    c._al_posicion(18.4)
    c._al_posicion(12.02)
    assert c.bucle.hechas == 1 and c.bucle_activo
    c._al_posicion(18.45)
    c._al_posicion(12.0)
    assert not c.bucle_activo                               # dio las 2 vueltas: se quita el bucle de mpv
    assert [h for clave, hh in m.ordenes if clave == "ensayo-ab" for h in hh][-2:] == [
        ("set", "ab-loop-a", "no"), ("set", "ab-loop-b", "no")]
    c.salir()


def test_control_cuenta_previa(repro, monkeypatch, app):
    r, pistas, _ = repro
    m = r.audio[0]
    m.pausado = True
    r.estado = "pausa"
    r._analisis_de = lambda p: {"bpm": 240.0, "fase": 0.0, "uno": 0.0}
    c = _control(r, monkeypatch)
    c.entrar()
    c.poner_tramo(30.0, 34.0)
    c.alternar_cuenta_previa()
    c.reproducir_pausar()
    assert c.contando and m.pos == 30.0                     # fue a A
    fin = time.time() + 3
    while c.contando and time.time() < fin:
        app.processEvents()
        time.sleep(0.01)
    assert c.sonidos == [True, False, False, False]          # cuatro clics, el primero acentuado
    assert m.pausado is False                                # y entró la música
    c.salir()


def test_control_metronomo(repro, monkeypatch):
    r, _p, _ = repro
    m = r.audio[0]
    r._analisis_de = lambda p: {"bpm": 120.0, "fase": 0.0, "uno": 0.0}
    c = _control(r, monkeypatch)
    c.entrar()
    c.alternar_metronomo()
    for t in (0.40, 0.45, 0.48, 0.50, 0.52, 0.80, 0.95, 0.99, 1.01, 1.2):
        m.pos = t - 0.03
        c._tic_metronomo()
    assert c.sonidos == [False, False]                       # 0,5 s y 1,0 s (el ?uno? es 0 y 2 s)
    for t in (1.98, 2.01):
        m.pos = t - 0.03
        c._tic_metronomo()
    assert c.sonidos == [False, False, True]                 # el uno del comp?s, acentuado
    c.salir()


def test_control_cambio_de_cancion(repro, monkeypatch):
    r, pistas, _ = repro
    c = _control(r, monkeypatch)
    c.entrar()
    c.poner_tramo(10, 20)
    c.alternar_silencio("voz")
    r.actual = pistas[1]
    r.pista_cambio.emit(pistas[1])
    assert c.pista is pistas[1] and not c.bucle.listo        # el tramo era de la otra
    assert c.mezcla.silencio["voz"]                          # lo de practicar sigue
    assert r._ensayo["pista"] is pistas[1]
    c.salir()


def test_control_separar_y_usar_partes(repro, monkeypatch, app):
    r, pistas, tmp = repro
    c = _control(r, monkeypatch)
    hecha = tmp / "sep"
    hecha.mkdir()
    (hecha / "partes.flac").write_bytes(b"x")
    sep = separacion.Separacion(hecha, {"calidad": "normal", "duracion": 200})
    lanzadas = []

    class TareaFalsa:
        def __init__(self, objetivo, al_progreso=None, al_terminar=None, **op):
            self.objetivo, self.al_progreso, self.al_terminar, self.op = objetivo, al_progreso, al_terminar, op
            self.activa = False
            lanzadas.append(self)

        def empezar(self):
            self.activa = True
            self.al_progreso(0.5, "Separando las partes…")
            return self

        def cancelar(self):
            self.activa = False
    monkeypatch.setattr(separacion, "Tarea", TareaFalsa)
    c.entrar()
    c.separar()
    t = lanzadas[0]
    assert t.op["clave"] == "clave:yt:vid00000001" and t.objetivo == {"archivo": pistas[0]["archivo"]}
    app.processEvents()
    assert c.separando() and c.progreso_sep[0] == 0.5
    t.activa = False
    t.al_terminar(sep, None)
    app.processEvents()
    assert c.separacion is sep and c.parte_disponible("bateria")
    m = r.audio[0]
    assert m.cargas[-1][0]["archivo"] == sep.archivo           # suena el archivo de partes
    c.quitar("bateria")
    assert ("command", "af-command", "ensayo", "volume", "0.0000", "volume@bateria") in _comandos(m)
    c.salir()
    assert m.cargas[-1][0]["archivo"] == pistas[0]["archivo"]   # y al salir, lo de siempre


# ======================================================================== pantalla

class _Prem:
    premium = True


def _pagina(app, repro, monkeypatch, ancho=1280, alto=800):
    r, pistas, _ = repro
    from descargador.ui.ensayo import PaginaEnsayo
    monkeypatch.setattr(separacion, "buscar_en_cache", lambda *_a, **_k: None)
    r._analisis_de = lambda p: {"bpm": 96.0, "fase": 0.4, "uno": 0.4}
    ctx = _Ctx(r)
    ctx.premium = _Prem()
    pag = PaginaEnsayo(ctx)
    pag.control.pedir_onda = lambda: None
    pag.control.sonar = lambda agudo=False: None
    pag.resize(ancho, alto)
    pag.show()
    import math
    pag._al_onda(([abs(math.sin(i / 9.0)) * (0.4 + 0.6 * ((i // 60) % 2)) for i in range(1600)], 200.0))
    app.processEvents()
    return pag


def _capturar(pag, nombre):
    if CAPTURAS:
        os.makedirs(CAPTURAS, exist_ok=True)
        pag.grab().save(os.path.join(CAPTURAS, nombre))


@pytest.mark.parametrize("ancho,alto", [(1280, 800), (1000, 680)])
def test_pantalla_se_ve_y_no_se_corta(app, repro, monkeypatch, ancho, alto):
    pag = _pagina(app, repro, monkeypatch, ancho, alto)
    r = repro[0]
    r.audio[0].pos = 61.0
    pag.control.poner_tramo(48.0, 64.5)
    pag.control.alternar_silencio("voz")
    pag.control.poner_tono(-2)
    pag.control.poner_tempo(80)
    app.processEvents()
    pag._tic()
    assert pag.et_tempo.text() == "80 %"
    assert pag.et_tono.text() == "-2"
    assert pag.bt_bucle.isChecked()
    assert "96 BPM" in pag.et_bpm.text()
    assert not pag.tiras["bateria"].isEnabled()               # sin separar no hay batería
    # nada se sale de la pantalla y ningún botón queda más chico que su texto
    for b in pag.findChildren(QPushButton):
        if b.isVisible():
            g = b.geometry().translated(b.parentWidget().mapTo(pag, b.geometry().topLeft()) - b.geometry().topLeft())
            assert g.right() <= pag.width() and g.bottom() <= pag.height(), b.text()
            assert b.width() >= min(b.sizeHint().width(), b.minimumSizeHint().width()) - 1, b.text()
    _capturar(pag, f"ensayo_{ancho}x{alto}.png")
    pag.hide()
    assert r._ensayo is None and r.velocidad == 1.0


def test_pantalla_atajos(app, repro, monkeypatch):
    pag = _pagina(app, repro, monkeypatch)
    r = repro[0]
    m = r.audio[0]
    c = pag.control
    m.pos = 20.0
    QTest.keyClick(pag, Qt.Key_BracketLeft)
    m.pos = 26.0
    QTest.keyClick(pag, Qt.Key_BracketRight)
    assert (c.bucle.a, c.bucle.b) == (20.0, 26.0) and c.bucle_activo
    QTest.keyClick(pag, Qt.Key_L)
    assert not c.bucle_activo
    QTest.keyClick(pag, Qt.Key_Minus)
    assert c.tempo == 95
    QTest.keyClick(pag, Qt.Key_Minus, Qt.ShiftModifier)
    assert c.tempo == 94
    QTest.keyClick(pag, Qt.Key_Plus)
    assert c.tempo == 99
    QTest.keyClick(pag, Qt.Key_PageUp)
    QTest.keyClick(pag, Qt.Key_PageUp)
    assert c.tono == 2
    QTest.keyClick(pag, Qt.Key_1)
    assert c.mezcla.silencio["voz"]
    QTest.keyClick(pag, Qt.Key_3, Qt.ShiftModifier)
    assert c.mezcla.solo["bajo"]
    QTest.keyClick(pag, Qt.Key_2)                              # batería: sin separar no hace nada
    assert not c.mezcla.silencio["bateria"]
    m.pos = 100.0
    QTest.keyClick(pag, Qt.Key_Home)
    assert m.pos == 20.0
    QTest.keyClick(pag, Qt.Key_Right)
    assert m.pos == pytest.approx(25.0)
    pag.hide()


def test_pantalla_arrastre_en_la_onda(app, repro, monkeypatch):
    pag = _pagina(app, repro, monkeypatch)
    onda = pag.onda
    x = lambda t: int(onda._x(t))  # noqa: E731
    QTest.mousePress(onda, Qt.LeftButton, Qt.NoModifier, onda.rect().center().__class__(x(50), 60))
    QTest.mouseMove(onda, onda.rect().center().__class__(x(70), 60))
    QTest.mouseRelease(onda, Qt.LeftButton, Qt.NoModifier, onda.rect().center().__class__(x(70), 60))
    b = pag.control.bucle
    assert b.listo and b.a == pytest.approx(50, abs=0.6) and b.b == pytest.approx(70, abs=0.6)
    # un clic suelto va a ese segundo
    QTest.mouseClick(onda, Qt.LeftButton, Qt.NoModifier, onda.rect().center().__class__(x(120), 60))
    assert repro[0].audio[0].pos == pytest.approx(120, abs=0.6)
    pag.hide()
