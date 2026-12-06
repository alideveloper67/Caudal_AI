# -*- coding: utf-8 -*-
"""La página de Platos dentro de la ventana de verdad (Qt offscreen, sin motor de audio):

- se llega desde «Más de Caudal» y desde el Mezclador, la barra de abajo se oculta;
- al entrar pausa la música de Caudal y al salir la reanuda;
- cargar canciones (WAV preparado, onda por bandas y análisis de ritmo de verdad);
- atajos de teclado, ayuda, MIDI con «asignar controles» (mensajes sintéticos);
- capturas a 1280×800 y 1600×900 (en la carpeta temporal `caudal_platos_capturas`).
"""

import os
import sys
import tempfile
import time
import wave

import numpy as np
import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", "C:/Windows/Fonts")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PySide6.QtCore import QEvent, Qt  # noqa: E402
from PySide6.QtGui import QKeyEvent  # noqa: E402
from PySide6.QtWidgets import QApplication, QMessageBox  # noqa: E402

CAPTURAS = os.environ.get("CAUDAL_CAPTURAS") or os.path.join(tempfile.gettempdir(), "caudal_platos_capturas")
SR = 22050


@pytest.fixture(scope="module")
def app():
    a = QApplication.instance() or QApplication([])
    from descargador.ui import estilos
    a.setStyleSheet(estilos.hoja())
    return a


@pytest.fixture(autouse=True)
def aislado(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    from descargador import config
    monkeypatch.setitem(config.PERFIL, "carpeta", "")
    # sin motor de audio: el plato lleva su reloj y no manda órdenes a nadie
    from descargador import platos_motor as PM
    monkeypatch.setattr(PM.Plato, "_abrir_mpv", lambda self: None)
    yield tmp_path


def pausa(app, s=0.3):
    fin = time.time() + s
    while time.time() < fin:
        app.processEvents()
        time.sleep(0.01)


def esperar(app, cond, que, maximo=60):
    fin = time.time() + maximo
    while not cond():
        app.processEvents()
        if time.time() > fin:
            pytest.fail(f"No pasó a tiempo: {que}")
        time.sleep(0.03)


def cancion_wav(ruta, bpm, tonica, desfase):
    import sintesis_dj as S
    x, _ini = S.cancion(bpm=bpm, sr=SR, intro=8, cuerpo=16, pausa=8, subida=16, salida=8, tonica=tonica,
                        desfase=desfase)
    x = np.clip(x / max(1e-9, np.abs(x).max()) * 0.8, -1, 1)
    with wave.open(str(ruta), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())
    return str(ruta)


class ReproductorFalso:
    def __init__(self, r):
        self.r = r
        self.llamadas = []

    def pausar(self):
        self.llamadas.append("pausar")
        self.r.estado = "pausa"

    def reanudar(self):
        self.llamadas.append("reanudar")
        self.r.estado = "sonando"


@pytest.fixture
def ventana(app, monkeypatch):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import test_fondo_app as T
    from descargador import fondo as F
    from descargador.ui.ventana import Ventana
    monkeypatch.setattr(QMessageBox, "warning", lambda *a, **k: 0)
    monkeypatch.setattr(QMessageBox, "information", lambda *a, **k: 0)
    monkeypatch.setattr(Ventana, "buscar_version", lambda self, *a, **k: None)
    monkeypatch.setattr(Ventana, "_avisar_novedades", lambda self, *a, **k: None)
    monkeypatch.setattr(F.GestorFondo, "sincronizar", lambda self: None)
    ctx = T._ctx(app, None, "aligeri")
    falso = ReproductorFalso(ctx.reproductor)
    monkeypatch.setattr(ctx.reproductor, "pausar", falso.pausar)
    monkeypatch.setattr(ctx.reproductor, "reanudar", falso.reanudar)
    v = Ventana(ctx)
    v.resize(1280, 800)
    v.show()
    pausa(app, 0.3)
    yield v, ctx, falso
    v.close()
    v.deleteLater()


def _pagina(app, v):
    v.navegar({"pagina": "platos"})
    pausa(app, 0.4)
    from descargador.ui.paginas.platos import PaginaPlatos
    pag = v.pila.currentWidget()
    assert isinstance(pag, PaginaPlatos)
    return pag


def test_se_llega_desde_mas_y_desde_el_mezclador(app, ventana):
    v, ctx, _f = ventana
    from descargador.ui.panel_lateral import PanelLateral
    assert ("platos", "Platos de DJ", "disco") in PanelLateral.NAV_MAS
    v.navegar({"pagina": "mezclador"})
    pausa(app, 0.4)
    mez = v.pila.currentWidget()
    mez.bt_platos.click()
    pausa(app, 0.4)
    from descargador.ui.paginas.platos import PaginaPlatos
    assert isinstance(v.pila.currentWidget(), PaginaPlatos)
    assert not v.barra.isVisible()                    # dos reproductores propios: sin la barra de abajo
    v.atras()
    pausa(app, 0.3)
    assert v.barra.isVisible()


def test_pausa_la_musica_al_entrar_y_la_reanuda_al_salir(app, ventana):
    v, ctx, falso = ventana
    ctx.reproductor.estado = "sonando"
    pag = _pagina(app, v)
    assert falso.llamadas == ["pausar"]
    v.navegar({"pagina": "descargas"})
    pausa(app, 0.3)
    assert falso.llamadas == ["pausar", "reanudar"]
    # si no sonaba, al salir no se pone a sonar
    ctx.reproductor.estado = "pausa"
    v.navegar({"pagina": "platos"})
    pausa(app, 0.3)
    v.navegar({"pagina": "descargas"})
    pausa(app, 0.3)
    assert falso.llamadas == ["pausar", "reanudar"]
    assert pag.mesa.platos["A"].sonando is False


def _cargar_dos(app, pag, tmp_path):
    a = cancion_wav(tmp_path / "Noche Cian.wav", 124.0, 9, 0.25)
    b = cancion_wav(tmp_path / "Violeta Drop.wav", 126.0, 2, 0.4)
    pag.cargar("A", {"titulo": "Noche Cian", "artista": "Aligeri", "archivo": a, "clave": "prueba-a"})
    pag.cargar("B", {"titulo": "Violeta Drop", "artista": "Estudio Caudal", "archivo": b, "clave": "prueba-b"})
    esperar(app, lambda: pag.mesa.platos["A"].cargado and pag.mesa.platos["B"].cargado, "las dos cargas", 180)
    return pag.mesa.platos["A"], pag.mesa.platos["B"]


def test_cargar_canciones_mide_su_ritmo_y_dibuja_la_onda(app, ventana, tmp_path):
    v, ctx, _f = ventana
    pag = _pagina(app, v)
    A, B = _cargar_dos(app, pag, tmp_path)
    assert A.rejilla.bpm == pytest.approx(124.0, abs=0.6)
    assert B.rejilla.bpm == pytest.approx(126.0, abs=0.6)
    assert A.rejilla.camelot and B.rejilla.camelot
    assert pag.ondas["A"].tiras and pag.resumenes["B"].onda is not None
    assert pag.paneles["A"].et_bpm.text() == f"{A.bpm_efectivo():.1f}"
    # el análisis queda guardado (la próxima vez no se repite)
    from descargador import analisis_audio as aa
    assert aa.analisis_guardado(ctx.coleccion, {"clave": "prueba-a"})["bpm"] == pytest.approx(124, abs=0.6)
    # SYNC desde el botón: B a 124
    pag.paneles["B"].bt_sync.click()
    assert B.sync and B.tasa_base == pytest.approx(124.0 / B.rejilla.bpm, abs=1e-6)
    # hot cue con Mayús borra, sin Mayús marca
    pag.hot("A", 2)
    assert 2 in A.hot
    A.hot_cue(2, borrar=True)
    assert 2 not in A.hot


def _tecla(app, w, tecla, soltar=True, mods=Qt.NoModifier):
    QApplication.sendEvent(w, QKeyEvent(QEvent.KeyPress, tecla, mods))
    if soltar:
        QApplication.sendEvent(w, QKeyEvent(QEvent.KeyRelease, tecla, mods))
    app.processEvents()


def test_atajos_de_teclado_y_ayuda(app, ventana, tmp_path):
    v, ctx, _f = ventana
    pag = _pagina(app, v)
    A, B = _cargar_dos(app, pag, tmp_path)
    pag.setFocus()
    _tecla(app, pag, Qt.Key_X)
    assert A.sonando
    _tecla(app, pag, Qt.Key_A)                      # bucle a ritmo
    assert A.bucle and A.bucle[1] - A.bucle[0] == pytest.approx(4 * 60 / A.rejilla.bpm, rel=0.02)
    _tecla(app, pag, Qt.Key_E)                      # a la mitad
    assert A.bucle[1] - A.bucle[0] == pytest.approx(2 * 60 / A.rejilla.bpm, rel=0.02)
    _tecla(app, pag, Qt.Key_A)
    assert A.bucle is None
    _tecla(app, pag, Qt.Key_D, soltar=False)        # eco mientras se mantiene
    assert A.estado.eco
    _tecla(app, pag, Qt.Key_D, soltar=False)
    QApplication.sendEvent(pag, QKeyEvent(QEvent.KeyRelease, Qt.Key_D, Qt.NoModifier))
    assert not A.estado.eco
    _tecla(app, pag, Qt.Key_H)
    assert pag.mesa.cruce == pytest.approx(0.6)
    _tecla(app, pag, Qt.Key_X)
    assert not A.sonando
    # Espacio graba el set (y no lo toma el atajo general de reproducir/pausa de Caudal)
    from PySide6.QtCore import QCoreApplication
    from PySide6.QtGui import QKeyEvent as K
    ov = K(QEvent.ShortcutOverride, Qt.Key_Space, Qt.NoModifier)
    ov.ignore()
    QCoreApplication.sendEvent(pag, ov)
    assert ov.isAccepted()
    _tecla(app, pag, Qt.Key_Space)
    assert pag.mesa.grabadora.activa
    _tecla(app, pag, Qt.Key_Space)
    assert not pag.mesa.grabadora.activa and pag.bt_guardar.isEnabled() is False   # menos de 1 s: nada que guardar
    _tecla(app, pag, Qt.Key_F1)
    assert pag.ayuda.isVisible()
    _tecla(app, pag, Qt.Key_Escape)
    assert not pag.ayuda.isVisible()
    # las perillas: rueda y nombre accesible
    k = pag.panel_mesa.perillas[("A", "bajo")]
    assert k.accessibleName() == "Graves del plato A"
    from PySide6.QtCore import QPoint, QPointF
    from PySide6.QtGui import QWheelEvent
    ev = QWheelEvent(QPointF(10, 10), QPointF(10, 10), QPoint(0, 0), QPoint(0, -120 * 4), Qt.NoButton,
                     Qt.NoModifier, Qt.NoScrollPhase, False)
    QApplication.sendEvent(k, ev)
    assert A.estado.eq["bajo"] == pytest.approx(0.4)


def test_midi_asignar_y_tocar(app, ventana, tmp_path):
    from descargador import platos_midi as M
    v, ctx, _f = ventana
    pag = _pagina(app, v)
    A, B = _cargar_dos(app, pag, tmp_path)
    pag.mapa = M.Mapa(pag.tipos_midi())
    pag.modo_aprender(True)
    # clic en PLAY de A en modo asignar: se elige, no se pulsa
    from PySide6.QtCore import QPointF
    from PySide6.QtGui import QMouseEvent
    bt = pag.paneles["A"].bt_play
    QApplication.sendEvent(bt, QMouseEvent(QEvent.MouseButtonPress, QPointF(5, 5), QPointF(5, 5), Qt.LeftButton,
                                           Qt.LeftButton, Qt.NoModifier))
    assert pag.mapa.aprendiendo == "A.play" and not A.sonando
    an = M.Analizador()
    for m in an.alimentar(0x90, 36, 127):           # nota 36 en el canal 1
        pag.recibir_midi(m)
    assert pag.mapa.clave_de("A.play") == ("nota", 0, 36)
    # fader de B por una perilla (CC 7) aprendida igual
    pag.aprender_de(pag.panel_mesa.faders["B"])
    for m in an.alimentar(0xB0, 7, 64):
        pag.recibir_midi(m)
    pag.modo_aprender(False)
    for m in an.alimentar(0x90, 36, 127) + an.alimentar(0x80, 36, 0):
        pag.recibir_midi(m)
    assert A.sonando
    for m in an.alimentar(0xB0, 7, 0):
        pag.recibir_midi(m)
    assert B.fader == 0.0 and pag.panel_mesa.faders["B"].valor() == 0.0
    # el mapa se guarda por controlador
    M.GuardaMapas(ctx.coleccion).guardar("Mesa de prueba", pag.mapa)
    otra = M.GuardaMapas(ctx.coleccion).cargar("Mesa de prueba", pag.tipos_midi())
    assert otra.clave_de("A.play") == ("nota", 0, 36) and otra.clave_de("B.fader") == ("cc", 0, 7)


def test_lo_nuevo_con_raton_teclado_y_controlador(app, ventana, tmp_path, monkeypatch):
    """Eco de salida, giro, sampler, voz/música, «Separar», cabina, «¿Qué sigue?» y un controlador simulado (pads,
    sampler, eco de salida, voz, perilla sin fin, rueda con toque para el scratch) sobre la página de verdad."""
    from descargador import platos_midi as M
    from descargador import platos_mezclador as MZ
    from descargador import platos_separar as PSEP
    from descargador.ui import que_sigue as QS
    monkeypatch.setattr(MZ.Mezclador, "_encender", lambda self: None)       # sin tarjeta: se lee a mano
    v, ctx, _f = ventana
    pag = _pagina(app, v)
    A, B = _cargar_dos(app, pag, tmp_path)
    mz = pag.mesa.mezclador
    panel = pag.paneles["A"]
    assert panel.bt_voz.isEnabled() and panel.bt_separar.text() == "Separar"
    # sampler: oculto hasta pulsar «Sampler»; F5 y el clic lo disparan
    assert not pag.panel_sampler.isVisible()
    pag.bt_sampler.click()
    pausa(app, 0.1)
    assert pag.panel_sampler.isVisible() and len(pag.panel_sampler.pads) == 8
    pag.setFocus()
    _tecla(app, pag, Qt.Key_F5)
    assert mz.sonando and mz.fuentes[-1].etiqueta == "sampler0"
    pag.panel_sampler.pads[3].click()
    assert mz.fuentes[-1].etiqueta == "sampler3"
    mz.callar()
    # VOZ y MÚSICA por botón
    panel.bt_voz.click()
    assert A.estado.voz is False
    panel.bt_voz.click()
    assert A.estado.voz is True
    # eco de salida (F) y giro (V) por teclado
    A.ir_a(A.rejilla.tiempo(32))
    A.reproducir(True)
    _tecla(app, pag, Qt.Key_F)
    assert A.eco_saliendo
    pausa(app, 0.2)
    panel.refrescar()
    assert panel.bt_ecosalida.isChecked()
    A.reproducir(False)
    assert not A.eco_saliendo
    A.reproducir(True)
    _tecla(app, pag, Qt.Key_V)
    assert A.girando
    esperar(app, lambda: not A.girando, "el giro hacia atrás", 10)
    assert not A.sonando
    # scratch arrastrando la onda
    A.reproducir(True)
    o = pag.ondas["A"]
    o.rasgar_inicio.emit()
    assert A.rasgando
    o.rasgar_mover.emit(-0.5)
    mz.generar(MZ.BLOQUE * 40)
    o.rasgar_fin.emit()
    assert not A.rasgando and A.sonando
    A.reproducir(False)
    # controlador simulado: aprende pads, sampler, eco de salida, voz, una perilla sin fin y la rueda con toque
    pag.mapa = M.Mapa(pag.tipos_midi())
    an = M.Analizador()

    def aprender(id_, *bytes_):
        pag.mapa.aprender(id_)
        for m in an.alimentar(*bytes_):
            pag.recibir_midi(m)
        assert pag.mapa.clave_de(id_) is not None, id_
    aprender("A.hot2", 0x90, 40, 127)
    aprender("sampler2", 0x90, 41, 127)
    aprender("A.ecosalida", 0x90, 42, 127)
    aprender("A.voz", 0x90, 43, 127)
    aprender("A.jog_toque", 0x90, 44, 127)
    aprender("A.jog", 0xB0, 20, 1)
    pag.mapa.aprender("B.filtro")                                 # perilla sin fin: manda 1, 1, 1 al girarla
    for m in an.alimentar(0xB0, 21, 1) + an.alimentar(0xB0, 21, 1) + an.alimentar(0xB0, 21, 1):
        pag.recibir_midi(m)
    assert pag.mapa.es_relativa("B.filtro")
    time.sleep(0.7)                                               # termina la ventana de observación
    nota = lambda n: an.alimentar(0x90, n, 127) + an.alimentar(0x80, n, 0)     # noqa: E731
    for m in nota(40):
        pag.recibir_midi(m)
    assert 1 in A.hot                                             # el pad 2 marcó su punto
    for m in nota(41):
        pag.recibir_midi(m)
    assert mz.fuentes and mz.fuentes[-1].etiqueta == "sampler1"
    mz.callar()
    for m in nota(43):
        pag.recibir_midi(m)
    assert A.estado.voz is False
    antes = B.estado.filtro
    for _ in range(5):
        for m in an.alimentar(0xB0, 21, 1):
            pag.recibir_midi(m)
    assert B.estado.filtro > antes                                # sube a pasitos, sin saltar
    A.reproducir(True)
    for m in an.alimentar(0x90, 44, 127):                         # tocar la rueda: scratch
        pag.recibir_midi(m)
    assert A.rasgando
    for m in an.alimentar(0xB0, 20, 127) * 3:                     # girarla hacia atrás
        pag.recibir_midi(m)
    for m in an.alimentar(0x80, 44, 0):                           # soltarla: sigue sonando
        pag.recibir_midi(m)
    assert not A.rasgando and A.sonando
    for m in nota(42):
        pag.recibir_midi(m)
    assert A.eco_saliendo
    A.reproducir(False)
    # perfiles: se guarda y se vuelve a usar
    M.Perfiles(ctx.coleccion).guardar_perfil("Mi mesa", pag.mapa)
    pag.usar_perfil_midi("Mi mesa")
    assert pag.mapa.clave_de("A.jog_toque") == ("nota", 0, 44) and pag.mapa.es_relativa("B.filtro")
    # «Separar»: en segundo plano, con el separador simulado (el de verdad se prueba en test_platos_voces.py)
    monkeypatch.setattr(PSEP, "listo", lambda: True)
    monkeypatch.setattr(PSEP, "preparar", lambda progreso=None, cancelar=None: None)

    def separar_falso(wav, destino, progreso=None, cancelar=None, hilos=None):
        x = PSEP.leer_estereo(wav)
        for k in range(4):
            progreso((k + 1) / 4)
        PSEP.escribir_stems(destino, x * 0.5, x * 0.5)
        return {"segundos": x.shape[1] / 44100, "tardo": 1.0}
    monkeypatch.setattr(PSEP, "separar", separar_falso)
    pag.separar("A")
    assert "A" in pag.separando
    esperar(app, lambda: "A" not in pag.separando, "la separación", 60)
    assert A.separada and panel.bt_separar.text().startswith("Separada") and not panel.bt_separar.isEnabled()
    assert PSEP.en_cache("prueba-a")
    # cabina con T (y se cierra con T otra vez)
    _tecla(app, pag, Qt.Key_T)
    assert pag.cabina is not None and pag.cabina.isVisible() and pag.bt_cabina.isChecked()
    pausa(app, 0.2)
    pag.abrir_cabina(False)
    assert not pag.cabina.isVisible() and not pag.bt_cabina.isChecked()
    # «¿Qué sigue?»: la elegida va al otro plato
    elegida = {"titulo": "Noche Cian otra vez", "artista": "Aligeri", "archivo": A.pista["archivo"],
               "clave": "prueba-c"}

    def exec_falso(hoja):
        assert hoja.actual["clave"] in ("prueba-a", "prueba-b") and hoja.texto_boton.startswith("Al plato")
        hoja.elegida = elegida
        return 1
    monkeypatch.setattr(QS.HojaQueSigue, "exec", exec_falso)
    A.reproducir(True)
    pag.bt_que_sigue.click()
    esperar(app, lambda: B.cargado and B.pista.get("clave") == "prueba-c", "la canción elegida en B", 120)
    assert pag.elegida_que_sigue["clave"] == "prueba-c"
    A.reproducir(False)
    os.makedirs(CAPTURAS, exist_ok=True)
    pausa(app, 0.3)
    assert v.grab().save(os.path.join(CAPTURAS, "platos_lo_nuevo.png"))


def test_grabar_guardar_y_compartir_el_set(app, ventana, tmp_path, monkeypatch):
    from PySide6.QtWidgets import QDialog, QFileDialog
    from descargador import platos_grabar as G
    from descargador import social as S
    from descargador.ui.paginas import platos as P
    v, ctx, _f = ventana
    pag = _pagina(app, v)
    A, B = _cargar_dos(app, pag, tmp_path)
    A.ir_a(A.rejilla.tiempo(32))
    pag.bt_grabar.click()
    assert pag.mesa.grabadora.activa
    A.reproducir(True)
    pausa(app, 1.5)
    A.efecto("eco", True, 0.5)
    pausa(app, 1.0)
    pag.bt_grabar.click()
    assert not pag.mesa.grabadora.activa and pag.bt_guardar.isEnabled() and pag.bt_compartir.isEnabled()
    destino = str(tmp_path / "Mi set.mp3")
    monkeypatch.setattr(QFileDialog, "getSaveFileName", lambda *a, **k: (destino, ""))
    pag.guardar_set()
    esperar(app, lambda: os.path.exists(destino) and not pag._ocupado, "el MP3 del set", 120)
    caps = G.capitulos_de_mp3(destino)
    assert caps and caps[0][1] == "Aligeri – Noche Cian"
    assert os.path.exists(str(tmp_path / "Mi set.cue")) and os.path.exists(str(tmp_path / "Mi set - lista.txt"))

    # compartir: la subida de siempre, con «Set de <usuario>», la lista resumida y una carátula
    class SocialFalso:
        subidas = []

        def subir_cancion(self, ruta, portada, titulo, artista="", album="", duracion=0, avance=None):
            assert os.path.getsize(ruta) < S.TOPE_AUDIO and os.path.exists(portada)
            self.subidas.append((os.path.splitext(ruta)[1], titulo, artista, album, duracion))
            return "nuevo"

        def publica_directo(self):
            return False
    falso = SocialFalso()
    monkeypatch.setattr(S, "social_de", lambda ctx: falso)

    def aceptar(d):
        d.chk.setChecked(True)
        assert d.si.isEnabled()
        return QDialog.Accepted
    monkeypatch.setattr(P.DialogoCompartir, "exec", aceptar)
    pag.compartir_set()
    esperar(app, lambda: falso.subidas and not pag._ocupado, "la subida", 120)
    ext, titulo, artista, album, dur = falso.subidas[0]
    assert (ext, titulo, artista) == (".mp3", "Set de aligeri", "aligeri")
    assert album == "Aligeri – Noche Cian" and dur == int(pag._grabacion[1])


def test_resumen_de_la_lista_cabe_en_120():
    from descargador.ui.paginas.platos import resumen_lista
    marcas = [(i * 60.0, f"Canción número {i}", "Artista") for i in range(12)]
    r = resumen_lista(marcas)
    assert len(r) <= 120 and r.endswith("más") and r.startswith("Artista – Canción número 0")
    assert resumen_lista([(0.0, "Uno", "")]) == "Uno"


def test_capturas(app, ventana, tmp_path):
    v, ctx, _f = ventana
    os.makedirs(CAPTURAS, exist_ok=True)
    pag = _pagina(app, v)
    A, B = _cargar_dos(app, pag, tmp_path)
    # un momento de mezcla: A sonando en pleno cuerpo con un bucle, B en sync entrando con el eco y graves cortados
    A.ir_a(A.rejilla.tiempo(70))
    A.hot_cue(0)
    A.ir_a(A.rejilla.tiempo(96))
    A.hot_cue(1)
    A.ir_a(A.rejilla.tiempo(128))
    A.reproducir(True)
    B.ir_a(B.rejilla.tiempo(30))
    B.hot_cue(0)
    B.hot_cue(4)
    pag.sync("B", True)
    B.reproducir(True)
    B.alternar_corte("bajo", True)
    B.fijar_filtro(0.35)
    B.efecto("eco", True, 0.5)
    pag.mesa.fijar_cruce(0.42)
    pag.panel_mesa.cruce.poner(0.42)
    pag.mesa.fijar_fader("B", 0.8)
    pag.panel_mesa.faders["B"].poner(0.8)
    A.nivel_post = (-4.0, -11.0)
    B.nivel_post = (-9.0, -16.0)
    pausa(app, 0.6)
    A.bucle_activar(4)
    pausa(app, 0.4)
    for w, h in ((1280, 800), (1600, 900)):
        v.resize(w, h)
        pausa(app, 0.6)
        A.nivel_post = (-4.0, -11.0)
        B.nivel_post = (-9.0, -16.0)
        pausa(app, 0.2)
        assert v.grab().save(os.path.join(CAPTURAS, f"platos_{w}x{h}.png"))
    pag.mostrar_ayuda()
    pausa(app, 0.3)
    assert v.grab().save(os.path.join(CAPTURAS, "platos_ayuda.png"))
    pag.ayuda.hide()
    from descargador.ui.paginas.platos import ElegirCancion, portada_set
    d = ElegirCancion(ctx, "A", v)
    d.show()
    pausa(app, 0.3)
    assert d.grab().save(os.path.join(CAPTURAS, "platos_elegir.png"))
    d.close()
    assert portada_set("Set de aligeri", "aligeri", pag.colores).save(os.path.join(CAPTURAS, "portada.png"))
