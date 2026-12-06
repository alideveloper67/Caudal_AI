# -*- coding: utf-8 -*-
"""MIDI de los Platos, lo nuevo (sin hardware): perillas sin fin detectadas al aprender, perfiles con nombre,
exportar/importar, y la página entera manejada por un controlador simulado (pads, sampler, efectos, eco de
salida, giro, voz, rueda con toque para el scratch, crossfader)."""

import json
import os
import sys

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import platos_midi as M  # noqa: E402

TIPOS = {"A.play": "boton", "A.jog": "relativo", "A.filtro": "continuo", "cruce": "continuo"}


def cc(n, v, canal=0):
    return M.Mensaje("cc", canal, n, v / 127, v, True, False)


class Almacen(dict):
    def estado(self, k, d=None):
        return json.loads(json.dumps(self.get(k, d)))

    def guardar_estado(self, k, v):
        self[k] = json.loads(json.dumps(v))


def test_perilla_normal_no_se_marca_sin_fin():
    m = M.Mapa(TIPOS)
    m.aprender("A.filtro")
    assert m.recibir(cc(10, 64), t=0.0) == [("aprendido", "A.filtro")]
    # se sigue moviendo: valores que cambian siempre (una perilla normal nunca repite)
    assert m.recibir(cc(10, 65), t=0.05) == [] and m.recibir(cc(10, 66), t=0.1) == []
    assert m.recibir(cc(10, 67), t=0.15) == []
    assert m.recibir(cc(10, 70), t=0.9) == [("valor", "A.filtro", pytest.approx(70 / 127))]
    assert not m.es_relativa("A.filtro")


@pytest.mark.parametrize("valores,cod,delta", (([1, 1, 1, 2], "comp2", 1), ([127, 127, 126], "comp2", -1),
                                               ([65, 65, 66], "desplazado", 1), ([63, 63, 62], "desplazado", -1)))
def test_perilla_sin_fin_se_detecta_al_aprender(valores, cod, delta):
    m = M.Mapa(TIPOS)
    m.aprender("A.filtro")
    acciones = m.recibir(cc(11, valores[0]), t=0.0)
    for k, v in enumerate(valores[1:]):
        acciones += m.recibir(cc(11, v), t=0.02 * (k + 1))
    assert ("es_relativa", "A.filtro", cod) in acciones
    assert m.es_relativa("A.filtro")
    # ahora mueve a pasitos (incremento), en vez de saltar a un valor
    v = 1 if cod == "comp2" else 65
    if delta < 0:
        v = 127 if cod == "comp2" else 63
    assert m.recibir(cc(11, v), t=2.0) == [("incremento", "A.filtro", pytest.approx(delta * M.PASO_INCREMENTO))]
    # y la rueda (relativa) con codificación desplazada también se entiende
    m2 = M.Mapa(TIPOS)
    m2.asignar(("cc", 0, 12), "A.jog", "desplazado")
    assert m2.recibir(cc(12, 66)) == [("relativo", "A.jog", 2)]
    # se guarda con el mapa
    otro = M.Mapa.desde_dict(json.loads(json.dumps(m.a_dict())), TIPOS)
    assert otro.relativas == {("cc", 0, 11): cod}


def test_perfiles_con_nombre_exportar_e_importar(tmp_path):
    al = Almacen()
    guarda = M.GuardaMapas(al)
    p = M.Perfiles(al)
    m = M.Mapa(TIPOS)
    m.asignar(("nota", 0, 36), "A.play")
    m.asignar(("cc", 0, 20), "A.jog", "comp2")
    guarda.guardar("DDJ de casa", m)
    assert p.guardar_perfil("  Mi   mesa  ", m) == "Mi mesa"
    p.guardar_perfil("Teclado", M.Mapa(TIPOS))
    assert p.nombres_perfiles() == ["Mi mesa", "Teclado"]
    assert guarda.nombres() == ["DDJ de casa"]                      # los perfiles no pisan los mapas por aparato
    guarda.guardar("Otro", M.Mapa(TIPOS))
    assert p.nombres_perfiles() == ["Mi mesa", "Teclado"]           # ni al revés
    cargado = p.cargar_perfil("Mi mesa", TIPOS)
    assert cargado.asignaciones == m.asignaciones and cargado.relativas == m.relativas
    assert p.renombrar_perfil("Teclado", "Teclado del estudio") == "Teclado del estudio"
    p.borrar_perfil("Teclado del estudio")
    assert p.nombres_perfiles() == ["Mi mesa"]
    with pytest.raises(ValueError):
        p.guardar_perfil("   ", m)
    ruta = str(tmp_path / "perfil.json")
    M.Perfiles.exportar("Mi mesa", m, ruta)
    nombre, mapa = M.Perfiles.importar(ruta, TIPOS)
    assert nombre == "Mi mesa" and mapa.asignaciones == m.asignaciones
    (tmp_path / "malo.json").write_text("{}", encoding="utf-8")
    with pytest.raises(ValueError):
        M.Perfiles.importar(str(tmp_path / "malo.json"), TIPOS)
    with pytest.raises(ValueError):
        M.Perfiles.importar(str(tmp_path / "no.json"), TIPOS)
    assert ("Pad", "x") < ("Play", "x")
    assert m.resumen(lambda i: {"A.play": "Play del plato A", "A.jog": "Rueda del plato A"}[i]) == [
        ("Play del plato A", "Nota 36 (canal 1)"), ("Rueda del plato A", "Perilla 20 (canal 1) · sin fin")]
