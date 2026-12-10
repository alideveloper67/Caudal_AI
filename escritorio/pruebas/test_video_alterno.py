# -*- coding: utf-8 -*-
"""Si YouTube no deja reproducir un video, suena otra subida de LA MISMA cancion (nunca otra)."""

import json
import os
import sys
import tempfile
from pathlib import Path

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import catalogo, elegir_letra, reproduccion  # noqa: E402

Rep = reproduccion.Reproductor
PISTA = {"titulo": "Préndele Fuego", "artista": "Mon Laferte", "video_id": "MALO", "duracion": 200}
# las mismas respuestas guardadas que usa la prueba de Flutter (app/test/elegir_otra_subida_test.dart)
BASTION = json.loads((Path(__file__).resolve().parents[2] / "app" / "test" / "datos" / "bastion_de_lagrimas.json")
                     .read_text(encoding="utf-8"))


def _pista(vid, titulo, artista, duracion=200):
    return {"tipo": "pista", "video_id": vid, "titulo": titulo, "artista": artista,
            "artistas": [{"nombre": artista, "id": ""}], "duracion": duracion}


def test_elige_otra_subida_distinta_de_la_rota(monkeypatch):
    monkeypatch.setattr(catalogo, "buscar", lambda *a, **k: [
        _pista("MALO", "Préndele Fuego", "Mon Laferte"),
        {"tipo": "album", "video_id": "ALBUM", "titulo": "Préndele Fuego", "artista": "Mon Laferte"},
        _pista("BUENO", "Préndele Fuego", "Mon Laferte", 203),
    ])
    assert Rep._buscar_alterno(PISTA, "MALO") == "BUENO"


def test_sin_alternativas_devuelve_vacio(monkeypatch):
    monkeypatch.setattr(catalogo, "buscar", lambda *a, **k: [_pista("MALO", "Préndele Fuego", "Mon Laferte")])
    assert Rep._buscar_alterno(PISTA, "MALO") == ""
    assert Rep._buscar_alterno({"video_id": "X"}, "X") == ""


def test_otra_cancion_no_vale_aunque_salga_primera(monkeypatch):
    monkeypatch.setattr(catalogo, "buscar", lambda *a, **k: [
        _pista("OTRA", "Tu Falta de Querer", "Mon Laferte"),
        _pista("OTRO_ARTISTA", "Préndele Fuego", "Banda X"),
    ])
    assert Rep._buscar_alterno(PISTA, "MALO") == ""


def test_busca_por_titulo_y_artista_canciones_y_luego_videos(monkeypatch):
    vistos = []

    def falso(texto, filtro=None, limite=20):
        vistos.append((texto, filtro))
        return []

    monkeypatch.setattr(catalogo, "buscar", falso)
    Rep._buscar_alterno(PISTA, "MALO")
    assert vistos == [("Préndele Fuego Mon Laferte", "canciones"), ("Préndele Fuego Mon Laferte", "videos")]


# --- el caso real: «Bastión de lágrimas» de Solitario (CKsRImLiLIA, restringido por edad) ---

def test_bastion_consulta_sin_repetir_el_artista():
    f = elegir_letra.consultas(BASTION["elegida"])[0]
    assert f"{f[0]} {f[1]}" == BASTION["consulta"]


def test_bastion_ninguna_cancion_de_youtube_music_es_la_misma():
    """Ni «Don't Touch My Hair» ni las otras de Solitario: antes sonaba la primera."""
    for lista in ("canciones", "canciones_consulta_vieja"):
        assert elegir_letra.otra_subida(BASTION["elegida"], BASTION[lista], "CKsRImLiLIA") == ""


def test_bastion_suena_otra_subida_de_la_misma_cancion(monkeypatch):
    def falso(texto, filtro=None, limite=20):
        return BASTION["canciones"] if filtro == "canciones" else BASTION["videos"]

    monkeypatch.setattr(catalogo, "buscar", falso)
    otro = Rep._buscar_alterno(BASTION["elegida"], "CKsRImLiLIA")
    elegido = next(x for x in BASTION["videos"] if x["video_id"] == otro)
    assert otro == "7MpnxGT13-M"        # «Solitario - Bastión de lágrimas (Letra)», 170 s
    assert elegir_letra.misma_cancion(BASTION["elegida"], elegido)


def test_bastion_descarta_instrumental_y_otras_del_artista():
    vids = {x["video_id"]: x for k in ("videos", "videos_consulta_vieja") for x in BASTION[k]}
    e = BASTION["elegida"]
    assert not elegir_letra.misma_cancion(e, vids["JPvPwGnZcbQ"])     # instrumental
    assert not elegir_letra.misma_cancion(e, vids["m8MgU6ZHauU"])     # «Doble temporal»
    assert elegir_letra.misma_cancion(e, vids["9gIPiY-zwjA"])         # «... | Letra | AEO»
