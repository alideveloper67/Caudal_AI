"""Las listas inteligentes viajan con la cuenta (tabla «guardados», tipo «lista_inteligente»)."""
import json

import pytest

from descargador import listas_inteligentes as LI


@pytest.fixture
def col(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    from descargador.coleccion import Coleccion
    c = Coleccion(tmp_path / "historial.db")
    yield c


class _Sinc:
    def pronto(self):
        pass


def _pendientes(c):
    return [(f["op"], json.loads(f["datos"])) for f in c.con.execute("SELECT op, datos FROM pendientes ORDER BY rowid")]


def test_guardar_la_anota_para_la_nube_y_borrar_tambien(col):
    col.sincronizador = _Sinc()
    d = LI.guardar(col, dict(LI.nueva("Para correr"), reglas=[{"campo": "bpm", "op": "entre", "valor": [120, 128]}]))
    assert [x["nombre"] for x in LI.todas(col)] == ["Para correr"]
    assert col.guardado(LI.TIPO_GUARDADO, d["id"])
    op, datos = _pendientes(col)[-1]
    assert op == "guardado_poner" and datos["tipo"] == "lista_inteligente" and datos["id"] == d["id"]
    assert datos["datos"]["reglas"][0]["campo"] == "bpm"
    LI.borrar(col, d["id"])
    assert LI.todas(col) == []
    assert _pendientes(col)[-1] == ("guardado_quitar", {"tipo": "lista_inteligente", "id": d["id"]})


def test_las_de_antes_solo_en_esta_pc_se_pasan_solas(col):
    vieja = dict(LI.nueva("De antes"), editada=1.0)
    col.guardar_estado(LI.CLAVE_ESTADO, [vieja])
    assert [x["nombre"] for x in LI.todas(col)] == ["De antes"]
    assert col.estado(LI.CLAVE_ESTADO, None) == []
    assert "tipo" not in LI.todas(col)[0]
    assert LI.una(col, vieja["id"])["nombre"] == "De antes"


def test_editar_no_duplica(col):
    d = LI.guardar(col, LI.nueva("Una"))
    LI.guardar(col, dict(d, nombre="Una (editada)"))
    assert [x["nombre"] for x in LI.todas(col)] == ["Una (editada)"]
