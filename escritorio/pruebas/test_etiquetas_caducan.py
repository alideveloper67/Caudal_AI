"""Las copias de los originales de «Arreglar etiquetas» se borran solas a los 30 días."""
import time

from descargador import etiquetas_musicbrainz as EM


class _Col:
    def __init__(self):
        self.d = {}

    def estado(self, k, defecto=None):
        return self.d.get(k, defecto)

    def guardar_estado(self, k, v):
        self.d[k] = v


def test_las_copias_viejas_se_borran_y_las_nuevas_quedan(tmp_path):
    col = _Col()
    ahora = time.time()
    vieja, nueva = tmp_path / "vieja.mp3", tmp_path / "nueva.mp3"
    vieja.write_bytes(b"x" * 10)
    nueva.write_bytes(b"y" * 10)
    EM.anotar_respaldo(col, "a.mp3", str(vieja), 1, {})
    EM.anotar_respaldo(col, "b.mp3", str(nueva), 2, {})
    col.d[EM.CLAVE_RESPALDOS][0]["fecha"] = ahora - 31 * 86400
    col.d[EM.CLAVE_RESPALDOS][1]["fecha"] = ahora - 29 * 86400
    assert EM.caducar_respaldos(col, ahora) == 1
    assert not vieja.exists() and nueva.exists()
    assert [r["respaldo"] for r in col.d[EM.CLAVE_RESPALDOS]] == [str(nueva)]
    assert EM.caducar_respaldos(col, ahora) == 0          # nada más que borrar


def test_una_copia_que_ya_no_existe_tambien_se_olvida(tmp_path):
    col = _Col()
    EM.anotar_respaldo(col, "a.mp3", str(tmp_path / "no_esta.mp3"), 1, {})
    col.d[EM.CLAVE_RESPALDOS][0]["fecha"] = 0
    assert EM.caducar_respaldos(col) == 1
    assert col.d[EM.CLAVE_RESPALDOS] == []
