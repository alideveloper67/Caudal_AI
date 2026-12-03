"""Pruebas del soporte de controladores MIDI de los Platos (sin hardware)."""

import json
import os
import sys

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import pytest  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

from descargador import platos_midi as pm  # noqa: E402
from descargador.platos_midi import (  # noqa: E402
    Analizador,
    EntradaMidi,
    GuardaMapas,
    Mapa,
    Mensaje,
    desempaquetar,
    dispositivos,
)

TIPOS = {
    "A.play": "boton",
    "A.cue": "boton",
    "A.eq_bajo": "continuo",
    "A.pitch": "continuo",
    "A.jog": "relativo",
    "xfader": "continuo",
    "master": "continuo",
}


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def nota_on(nota, vel=100, canal=0):
    return Mensaje("nota", canal, nota, vel / 127, vel, True, False)


def nota_off(nota, canal=0):
    return Mensaje("nota", canal, nota, 0.0, 0, False, False)


def cc(numero, valor, canal=0):
    return Mensaje("cc", canal, numero, valor / 127, valor, True, False)


# -- desempaquetar y Analizador ------------------------------------------------


def test_desempaquetar():
    assert desempaquetar(0x007F3C90) == (0x90, 0x3C, 0x7F)
    assert desempaquetar(0x000000F8) == (0xF8, 0, 0)
    assert desempaquetar(0xFF402107B0) == (0xB0, 0x07, 0x21)


def test_nota_on_off_y_velocidad_cero():
    a = Analizador()
    [m] = a.alimentar(0x99, 36, 127, t=0)
    assert (m.tipo, m.canal, m.numero, m.pulsado, m.crudo) == ("nota", 9, 36, True, 127)
    assert m.valor == pytest.approx(1.0)
    assert m.clave == ("nota", 9, 36)
    [m] = a.alimentar(0x89, 36, 64, t=0)
    assert m.pulsado is False and m.valor == 0.0
    [m] = a.alimentar(0x99, 36, 0, t=0)
    assert m.tipo == "nota" and m.pulsado is False


def test_cc_7_bits():
    a = Analizador()
    [m] = a.alimentar(0xB0, 7, 64, t=0)
    assert (m.tipo, m.numero, m.crudo, m.alta_resolucion) == ("cc", 7, 64, False)
    assert m.valor == pytest.approx(64 / 127)
    [m] = a.alimentar(0xB2, 80, 127, t=0)
    assert m.canal == 2 and m.valor == pytest.approx(1.0)


def test_rueda_de_tono_14_bits():
    a = Analizador()
    [m] = a.alimentar(0xE0, 0, 0, t=0)
    assert m.tipo == "tono" and m.numero == 0 and m.crudo == 0 and m.valor == 0.0
    assert m.alta_resolucion
    [m] = a.alimentar(0xE0, 0x00, 0x40, t=0)  # 8192
    assert m.crudo == 8192 and m.valor == pytest.approx(0.5, abs=1e-3)
    [m] = a.alimentar(0xE0, 0x7F, 0x7F, t=0)
    assert m.crudo == 16383 and m.valor == 1.0


def test_cc_14_bits_pareja():
    a = Analizador()
    [m] = a.alimentar(0xB0, 1, 0x40, t=10.0)
    assert not m.alta_resolucion and m.crudo == 0x40  # responde al instante
    [m] = a.alimentar(0xB0, 33, 0x20, t=10.002)
    assert m.numero == 1 and m.alta_resolucion
    assert m.crudo == (0x40 << 7) | 0x20
    assert m.valor == pytest.approx(m.crudo / 16383)
    assert a.es_14_bits(0, 1)
    # Luego solo llega la parte alta: se combina con la última parte baja.
    [m] = a.alimentar(0xB0, 1, 0x41, t=11.0)
    assert m.alta_resolucion and m.crudo == (0x41 << 7) | 0x20
    # Una parte baja suelta (parte alta sin cambios) también afina.
    [m] = a.alimentar(0xB0, 33, 0x7F, t=12.0)
    assert m.numero == 1 and m.crudo == (0x41 << 7) | 0x7F
    # Otra perilla normal no se ve afectada.
    [m] = a.alimentar(0xB0, 7, 100, t=12.0)
    assert m.numero == 7 and not m.alta_resolucion and m.crudo == 100
    [m] = a.alimentar(0xB0, 2, 5, t=13.0)
    assert m.numero == 2 and not m.alta_resolucion


def test_parte_baja_nunca_sale_sola():
    a = Analizador()
    a.alimentar(0xB0, 3, 10, t=0.0)
    # Llega tarde (fuera de la ventana) y la perilla no es de 14 bits: nada.
    assert a.alimentar(0xB0, 35, 10, t=1.0) == []
    assert not a.es_14_bits(0, 3)
    # Dentro de la ventana: se emite como la CC 3, nunca como la 35.
    a.alimentar(0xB0, 3, 11, t=2.0)
    salida = a.alimentar(0xB0, 35, 10, t=2.01)
    assert [m.numero for m in salida] == [3]
    # En otro canal la pareja no cuenta.
    assert a.alimentar(0xB1, 3, 11, t=3.0)[0].canal == 1
    salida = a.alimentar(0xB2, 35, 1, t=3.001)
    assert all(m.numero != 3 or m.canal != 0 for m in salida)


def test_ignora_tiempo_real_sysex_y_otros():
    a = Analizador()
    for status in (0xF0, 0xF7, 0xF8, 0xFA, 0xFC, 0xFE, 0xFF, 0xA0, 0xC0, 0xD0, 0x40):
        assert a.alimentar(status, 1, 2, t=0) == []
    assert a.alimentar(0x90, 60, 100)  # sin t usa el reloj del sistema


# -- Mapa ----------------------------------------------------------------------


def test_aprender_boton_desde_nota():
    mapa = Mapa(TIPOS)
    mapa.aprender("A.play")
    assert mapa.aprendiendo == "A.play"
    assert mapa.recibir(nota_off(36)) == []  # soltar no se aprende
    assert mapa.aprendiendo == "A.play"
    assert mapa.recibir(nota_on(36)) == [("aprendido", "A.play")]
    assert mapa.aprendiendo is None
    assert mapa.asignaciones == {("nota", 0, 36): "A.play"}
    assert mapa.recibir(nota_off(36)) == [("pulsar", "A.play", False)]
    assert mapa.recibir(nota_on(36)) == [("pulsar", "A.play", True)]


def test_aprender_cancelar():
    mapa = Mapa(TIPOS)
    mapa.aprender("A.play")
    mapa.aprender(None)
    assert mapa.aprendiendo is None
    assert mapa.recibir(nota_on(36)) == []


def test_aprender_otro_control_reemplaza():
    mapa = Mapa(TIPOS)
    mapa.aprender("A.play")
    mapa.recibir(nota_on(36))
    mapa.aprender("A.play")
    mapa.recibir(nota_on(40))
    assert mapa.asignaciones == {("nota", 0, 40): "A.play"}
    assert mapa.recibir(nota_on(36)) == []


def test_aprender_mismo_control_lo_roba():
    mapa = Mapa(TIPOS)
    mapa.aprender("A.play")
    mapa.recibir(nota_on(36))
    mapa.aprender("A.cue")
    mapa.recibir(nota_on(36))
    assert mapa.asignaciones == {("nota", 0, 36): "A.cue"}
    assert mapa.texto_de("A.play") == ""
    assert mapa.recibir(nota_on(36)) == [("pulsar", "A.cue", True)]


def test_boton_desde_cc_solo_cambios():
    mapa = Mapa(TIPOS)
    mapa.aprender("A.cue")
    assert mapa.recibir(cc(20, 127)) == [("aprendido", "A.cue")]
    assert mapa.recibir(cc(20, 0)) == []  # ya estaba suelto
    assert mapa.recibir(cc(20, 127)) == [("pulsar", "A.cue", True)]
    assert mapa.recibir(cc(20, 127)) == []
    assert mapa.recibir(cc(20, 100)) == []
    assert mapa.recibir(cc(20, 0)) == [("pulsar", "A.cue", False)]
    assert mapa.recibir(cc(20, 0)) == []


def test_continuo_desde_cc_tono_y_nota():
    mapa = Mapa(TIPOS)
    mapa.asignar(("cc", 0, 7), "master")
    mapa.asignar(("tono", 0, 0), "A.pitch")
    mapa.asignar(("nota", 0, 50), "A.eq_bajo")
    [(accion, id_, v)] = mapa.recibir(cc(7, 127))
    assert (accion, id_) == ("valor", "master") and v == pytest.approx(1.0)
    a = Analizador()
    [m] = a.alimentar(0xE0, 0, 0x40, t=0)
    [(accion, id_, v)] = mapa.recibir(m)
    assert (accion, id_) == ("valor", "A.pitch") and v == pytest.approx(0.5, abs=1e-3)
    assert mapa.recibir(nota_on(50, 20)) == [("valor", "A.eq_bajo", 1.0)]
    assert mapa.recibir(nota_off(50)) == [("valor", "A.eq_bajo", 0.0)]


def test_continuo_desde_cc_14_bits():
    mapa = Mapa(TIPOS)
    mapa.asignar(("cc", 0, 1), "xfader")
    a = Analizador()
    acciones = []
    for status, d1, d2, t in ((0xB0, 1, 0x7F, 0.0), (0xB0, 33, 0x7F, 0.001)):
        for m in a.alimentar(status, d1, d2, t=t):
            acciones += mapa.recibir(m)
    assert [x[1] for x in acciones] == ["xfader", "xfader"]
    assert acciones[-1][2] == pytest.approx(1.0)


def test_relativo():
    mapa = Mapa(TIPOS)
    mapa.asignar(("cc", 0, 25), "A.jog")
    assert mapa.recibir(cc(25, 1)) == [("relativo", "A.jog", 1)]
    assert mapa.recibir(cc(25, 127)) == [("relativo", "A.jog", -1)]
    assert mapa.recibir(cc(25, 65)) == [("relativo", "A.jog", -63)]
    assert mapa.recibir(cc(25, 63)) == [("relativo", "A.jog", 63)]
    assert mapa.recibir(cc(25, 64)) == []
    assert mapa.recibir(cc(25, 0)) == []
    mapa.asignar(("nota", 0, 10), "A.jog")
    assert mapa.recibir(nota_on(10)) == []


def test_sin_asignar_no_hace_nada():
    mapa = Mapa(TIPOS)
    assert mapa.recibir(cc(9, 100)) == []
    assert mapa.recibir(nota_on(1)) == []


def test_quitar_y_vaciar():
    mapa = Mapa(TIPOS)
    mapa.asignar(("cc", 0, 7), "master")
    mapa.asignar(("cc", 0, 8), "xfader")
    mapa.quitar("master")
    assert mapa.asignaciones == {("cc", 0, 8): "xfader"}
    mapa.aprender("A.play")
    mapa.vaciar()
    assert mapa.asignaciones == {} and mapa.aprendiendo is None


def test_texto_de():
    mapa = Mapa(TIPOS)
    mapa.asignar(("cc", 0, 7), "master")
    mapa.asignar(("nota", 9, 36), "A.play")
    mapa.asignar(("tono", 0, 0), "A.pitch")
    assert mapa.texto_de("master") == "Perilla 7 (canal 1)"
    assert mapa.texto_de("A.play") == "Nota 36 (canal 10)"
    assert mapa.texto_de("A.pitch") == "Rueda de tono (canal 1)"
    assert mapa.texto_de("xfader") == ""


def test_a_dict_y_desde_dict():
    mapa = Mapa(TIPOS)
    mapa.asignar(("cc", 0, 7), "master")
    mapa.asignar(("nota", 9, 36), "A.play")
    mapa.asignar(("tono", 2, 0), "A.pitch")
    d = json.loads(json.dumps(mapa.a_dict()))
    assert d["asignaciones"]["cc:0:7"] == "master"
    otro = Mapa.desde_dict(d, TIPOS)
    assert otro.asignaciones == mapa.asignaciones
    # Ids que la página ya no tiene y claves rotas se descartan.
    d["asignaciones"]["cc:0:9"] = "B.inexistente"
    d["asignaciones"]["basura"] = "xfader"
    d["asignaciones"]["cc:99:1"] = "xfader"
    pocos = {"master": "continuo"}
    cargado = Mapa.desde_dict(d, pocos)
    assert cargado.asignaciones == {("cc", 0, 7): "master"}
    assert Mapa.desde_dict(None, TIPOS).asignaciones == {}
    assert Mapa.desde_dict({"asignaciones": "x"}, TIPOS).asignaciones == {}


# -- GuardaMapas -------------------------------------------------------------


class AlmacenFalso:
    def __init__(self):
        self.datos = {}

    def estado(self, clave, defecto):
        return json.loads(json.dumps(self.datos.get(clave, defecto)))

    def guardar_estado(self, clave, valor):
        self.datos[clave] = json.loads(json.dumps(valor))


def test_guarda_mapas_por_dispositivo():
    almacen = AlmacenFalso()
    guarda = GuardaMapas(almacen)
    m1 = Mapa(TIPOS)
    m1.asignar(("cc", 0, 7), "master")
    m2 = Mapa(TIPOS)
    m2.asignar(("nota", 0, 36), "A.play")
    guarda.guardar("DJControl", m1)
    guarda.guardar("Teclado", m2)
    assert "platos_midi" in almacen.datos
    assert guarda.cargar("DJControl", TIPOS).asignaciones == {("cc", 0, 7): "master"}
    assert guarda.cargar("Teclado", TIPOS).asignaciones == {("nota", 0, 36): "A.play"}
    assert guarda.cargar("Otro", TIPOS).asignaciones == {}
    guarda.olvidar("Teclado")
    assert guarda.nombres() == ["DJControl"]


def test_guarda_mapas_maximo_20():
    almacen = AlmacenFalso()
    guarda = GuardaMapas(almacen)
    for i in range(25):
        guarda.guardar(f"Dispositivo {i}", Mapa(TIPOS))
    nombres = guarda.nombres()
    assert len(nombres) == 20
    assert "Dispositivo 0" not in nombres and "Dispositivo 24" in nombres
    # Volver a guardar uno viejo lo hace reciente.
    guarda.guardar("Dispositivo 5", Mapa(TIPOS))
    guarda.guardar("Nuevo", Mapa(TIPOS))
    nombres = guarda.nombres()
    assert "Dispositivo 5" in nombres and "Dispositivo 6" not in nombres


def test_guarda_mapas_almacen_raro():
    almacen = AlmacenFalso()
    almacen.datos["platos_midi"] = "dañado"
    guarda = GuardaMapas(almacen)
    assert guarda.cargar("X", TIPOS).asignaciones == {}
    guarda.guardar("X", Mapa(TIPOS))
    assert guarda.nombres() == ["X"]


# -- Windows / EntradaMidi ---------------------------------------------------


def test_dispositivos_devuelve_lista():
    nombres = dispositivos()
    assert isinstance(nombres, list)
    assert all(isinstance(n, str) for n in nombres)


def test_entrada_midi_sin_hardware(app):
    entrada = EntradaMidi()
    assert not entrada.abierta and entrada.nombre == ""
    errores = []
    entrada.error.connect(errores.append)
    if not dispositivos():
        assert entrada.abrir(0) is False
        assert errores and "controlador" in errores[0]
    entrada.cerrar()
    entrada.cerrar()
    assert not entrada.abierta


def test_entrada_midi_procesa_cola(app):
    entrada = EntradaMidi()
    recibidos = []
    entrada.mensaje.connect(recibidos.append)
    entrada._cola.put((0x007F2491, 1.0))  # nota 36 en canal 2
    entrada._cola.put((0x000000F8, 1.0))  # reloj: se ignora
    entrada._cola.put((0x004007B0, 1.0))  # perilla 7 = 64
    entrada.procesar_pendientes()
    assert recibidos == [
        Mensaje("nota", 1, 36, 1.0, 127, True, False),
        Mensaje("cc", 0, 7, 64 / 127, 64, True, False),
    ]


def test_entrada_midi_aviso_de_windows(app):
    entrada = EntradaMidi()
    recibidos = []
    entrada.mensaje.connect(recibidos.append)
    entrada._aviso_winmm(None, pm.MIM_DATA, 0, 0x00000000F8, 0)  # reloj: ni entra
    entrada._aviso_winmm(None, pm.MIM_DATA, 0, 0x00402090, 0)
    entrada.procesar_pendientes()
    assert [m.numero for m in recibidos] == [0x20]


def test_entrada_midi_desconexion(app):
    entrada = EntradaMidi()
    errores = []
    entrada.error.connect(errores.append)
    entrada._abierta = True  # simula un controlador abierto
    entrada._aviso_winmm(None, pm.MIM_CLOSE, 0, 0, 0)
    entrada.procesar_pendientes()
    assert errores == ["Se desconectó el controlador MIDI."]
    assert not entrada.abierta
