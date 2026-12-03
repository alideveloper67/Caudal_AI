# -*- coding: utf-8 -*-
"""Arreglar etiquetas con MusicBrainz: leer respuestas grabadas (sin red), qué se pregunta y
escribir etiquetas de verdad con ffmpeg en archivos pequeños generados aquí (el audio no cambia y
el original se puede recuperar)."""

import json
import os
import subprocess
import sys

import pytest

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, RAIZ)

from descargador import etiquetas_musicbrainz as M  # noqa: E402

DATOS = os.path.join(RAIZ, "pruebas", "datos", "musicbrainz")
FFMPEG = os.path.join(RAIZ, "bin", "ffmpeg.exe")
hay_ffmpeg = pytest.mark.skipif(not os.path.exists(FFMPEG), reason="falta bin/ffmpeg.exe")


def _fixture(nombre):
    with open(os.path.join(DATOS, nombre + ".json"), encoding="utf-8") as f:
        return json.load(f)


# ---------------------------------------------------------------- qué se pregunta

def test_limpiar_titulos_de_youtube():
    assert M.limpiar("Queen - Bohemian Rhapsody (Official Video Remastered)", "Queen Official") == \
        ("Bohemian Rhapsody", "Queen")
    assert M.limpiar("Despacito ft. Daddy Yankee", "Luis Fonsi - Topic") == ("Despacito", "Luis Fonsi")
    assert M.limpiar("Tusa (Official Video)", "KAROLGVEVO") == ("Tusa", "KAROLG")
    assert M.limpiar("Bad Bunny - Monaco", "") == ("Monaco", "Bad Bunny")
    assert M.limpiar("Song [feat. Someone]", "Art") == ("Song", "Art")


def test_consulta_solo_lleva_titulo_artista_y_duracion():
    q = M.consulta("Despacito (Official Video)", "Luis Fonsi", 229)
    assert q == 'recording:"Despacito" AND artist:"Luis Fonsi" AND dur:[225000 TO 233000]'
    url = M.url_busqueda("AC/DC: Back", "AC/DC", 0)
    assert url.startswith("https://musicbrainz.org/ws/2/recording?query=")
    assert "fmt=json" in url and "dur" not in url
    assert M.consulta('Hola "x"', "") == 'recording:"Hola \\"x\\""'


def test_user_agent_dice_quienes_somos():
    assert M.USER_AGENT == "Caudal/1.0 ( https://github.com/alideveloper67/Caudal_AI )"


def test_una_peticion_por_segundo(monkeypatch):
    # Se miden los turnos que reserva el limitador (`_ultima`), no la hora al volver: con la PC
    # cargada el hilo puede tardar en retomar y la marca de fuera saldría desplazada.
    marcas = []
    monkeypatch.setattr(M, "_ultima", [0.0])
    for _ in range(3):
        M._esperar_turno(0.2)
        marcas.append(M._ultima[0])
    assert marcas[1] - marcas[0] >= 0.19 and marcas[2] - marcas[1] >= 0.19


# ---------------------------------------------------------------- respuestas grabadas

def test_bohemian_rhapsody_elige_el_album_original():
    p = M.interpretar(_fixture("bohemian_rhapsody"), 355,
                      "Queen - Bohemian Rhapsody (Official Video Remastered)", "Queen Official")
    assert p, "sin propuestas"
    mejor = p[0]
    assert mejor["titulo"] == "Bohemian Rhapsody" and mejor["artista"] == "Queen"
    assert mejor["album"] == "A Night at the Opera" and mejor["anio"] == 1975
    assert mejor["pista"] == 11 and mejor["pistas"] == 12
    assert mejor["confianza"] >= 0.95 and M.es_fiable(mejor)
    assert mejor["portada"] == f"https://coverartarchive.org/release/{mejor['lanzamiento']}/front-1200"
    assert mejor["portada_grupo"].startswith("https://coverartarchive.org/release-group/")
    # los karaokes y recopilatorios quedan detrás
    assert all("Karaoke" not in x["album"] for x in p[:2])


def test_despacito():
    p = M.interpretar(_fixture("despacito"), 229, "Despacito", "Luis Fonsi")
    assert p[0]["titulo"] == "Despacito" and "Luis Fonsi" in p[0]["artista"]
    assert p[0]["album"] == "VIDA" and p[0]["anio"] == 2019
    # la «Versión Pop» es otra grabación: menos confianza
    pop = [x for x in p if "Pop" in x["titulo"]]
    assert pop and pop[0]["confianza"] < 0.75


def test_sin_resultados_y_basura():
    assert M.interpretar(_fixture("sin_resultados"), 200, "x", "y") == []
    assert M.interpretar({}, 0) == []
    assert M.interpretar(None, 0) == []


def test_duracion_muy_distinta_se_descarta():
    datos = {"recordings": [{"id": "r1", "score": 100, "title": "A", "length": 100000,
                             "artist-credit": [{"name": "X"}], "releases": []},
                            {"id": "r2", "score": 90, "title": "A", "length": 201000,
                             "artist-credit": [{"name": "X", "joinphrase": " & "}, {"name": "Y"}],
                             "releases": [{"id": "rel", "title": "Disco", "status": "Official", "date": "1999-02-01",
                                           "release-group": {"id": "g", "primary-type": "Album"},
                                           "media": [{"track-count": 10, "track": [{"number": "B2"}],
                                                      "track-offset": 6}]}]}]}
    p = M.interpretar(datos, 200, "A", "X")
    assert [x["mbid"] for x in p] == ["r2"]
    assert p[0]["artista"] == "X & Y" and p[0]["anio"] == 1999 and p[0]["pista"] == 7


def test_cambios_propuestos_solo_lo_distinto():
    antes = {"titulo": "Bohemian Rhapsody (Official Video)", "artista": "Queen Official", "album": "",
             "anio": None, "pista": None}
    prop = {"titulo": "Bohemian Rhapsody", "artista": "Queen", "album": "A Night at the Opera", "anio": 1975,
            "pista": 11}
    c = M.cambios_propuestos(antes, prop)
    assert c["titulo"] == ("Bohemian Rhapsody (Official Video)", "Bohemian Rhapsody")
    assert set(c) == {"titulo", "artista", "album", "anio", "pista"}
    assert M.cambios_propuestos(prop, prop) == {}


def test_buscar_usa_la_sesion_y_reintenta_si_esta_ocupado(monkeypatch):
    monkeypatch.setattr(M, "_esperar_turno", lambda *a: None)
    monkeypatch.setattr(M.time, "sleep", lambda *a: None)
    pedidas = []

    class R:
        def __init__(self, codigo, datos=None):
            self.status_code, self._d = codigo, datos

        def json(self):
            return self._d

        def raise_for_status(self):
            if self.status_code >= 400:
                raise RuntimeError(self.status_code)

    class Sesion:
        respuestas = [R(503), R(200, _fixture("despacito"))]

        def get(self, url, timeout=0):
            pedidas.append(url)
            return self.respuestas.pop(0)
    p = M.buscar("Despacito", "Luis Fonsi", 229, sesion=Sesion())
    assert len(pedidas) == 2 and p[0]["album"] == "VIDA"
    # privacidad: en la URL solo hay título, artista y duración
    assert "Despacito" in pedidas[0] and "Fonsi" in pedidas[0] and "225000" in pedidas[0]


# ---------------------------------------------------------------- escribir de verdad

def _generar(tmp_path, ext, extra=()):
    ruta = str(tmp_path / f"prueba{ext}")
    codec = {".mp3": ["-c:a", "libmp3lame", "-b:a", "96k"], ".m4a": ["-c:a", "aac", "-b:a", "96k"],
             ".flac": ["-c:a", "flac"], ".ogg": ["-c:a", "libvorbis"], ".opus": ["-c:a", "libopus"]}[ext]
    subprocess.run([FFMPEG, "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=3",
                    *codec, "-metadata", "title=Viejo (Official Video)", "-metadata", "artist=Canal VEVO", *extra,
                    ruta], check=True, capture_output=True)
    return ruta


def _portada(tmp_path):
    ruta = str(tmp_path / "tapa.jpg")
    subprocess.run([FFMPEG, "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=c=red:s=64x64", "-frames:v", "1",
                    ruta], check=True, capture_output=True)
    with open(ruta, "rb") as f:
        return f.read()


CAMBIOS = {"titulo": "Bohemian Rhapsody", "artista": "Queen", "album": "A Night at the Opera",
           "artista_album": "Queen", "anio": 1975, "pista": 11, "pistas": 12}


@hay_ffmpeg
@pytest.mark.parametrize("ext", [".mp3", ".m4a", ".flac"])
def test_ida_y_vuelta_con_portada(tmp_path, ext):
    archivo = _generar(tmp_path, ext)
    antes = M.huella_audio(archivo, FFMPEG)
    respaldo = M.aplicar(archivo, CAMBIOS, FFMPEG, _portada(tmp_path), str(tmp_path / "respaldos"))
    # el audio es el mismo, byte a byte
    assert M.huella_audio(archivo, FFMPEG) == antes
    e = M.etiquetas_actuales(archivo, FFMPEG)
    assert (e["titulo"], e["artista"], e["album"], e["anio"], e["pista"]) == \
        ("Bohemian Rhapsody", "Queen", "A Night at the Opera", 1975, 11)
    assert e["portada"] is True
    # el original quedó guardado y se puede volver a él
    assert os.path.isfile(respaldo)
    assert M.etiquetas_actuales(respaldo, FFMPEG)["titulo"] == "Viejo (Official Video)"
    M.deshacer(archivo, respaldo)
    assert M.etiquetas_actuales(archivo, FFMPEG)["titulo"] == "Viejo (Official Video)"
    assert not os.path.exists(respaldo)
    # no quedan archivos a medias
    assert sorted(os.listdir(tmp_path)) == sorted(["respaldos", "tapa.jpg", f"prueba{ext}"])


@hay_ffmpeg
@pytest.mark.parametrize("ext", [".ogg", ".opus"])
def test_ogg_y_opus_sin_portada(tmp_path, ext):
    archivo = _generar(tmp_path, ext)
    antes = M.huella_audio(archivo, FFMPEG)
    M.aplicar(archivo, CAMBIOS, FFMPEG, _portada(tmp_path), str(tmp_path / "respaldos"))
    assert M.huella_audio(archivo, FFMPEG) == antes
    e = M.etiquetas_actuales(archivo, FFMPEG)
    assert e["titulo"] == "Bohemian Rhapsody" and e["artista"] == "Queen"


@hay_ffmpeg
def test_sin_portada_nueva_conserva_la_que_habia(tmp_path):
    archivo = _generar(tmp_path, ".mp3")
    M.aplicar(archivo, {"titulo": "Uno"}, FFMPEG, _portada(tmp_path), str(tmp_path / "r"))
    M.aplicar(archivo, {"titulo": "Dos"}, FFMPEG, None, str(tmp_path / "r"))
    e = M.etiquetas_actuales(archivo, FFMPEG)
    assert e["titulo"] == "Dos" and e["portada"] is True


@hay_ffmpeg
def test_si_falla_el_original_no_se_toca(tmp_path, monkeypatch):
    archivo = _generar(tmp_path, ".mp3")
    with open(archivo, "rb") as f:
        bytes_antes = f.read()
    # el archivo nuevo «sale» con otro audio: no se reemplaza nada
    reales = M.huella_audio
    llamadas = []

    def huella_falsa(ruta, exe):
        llamadas.append(ruta)
        return reales(ruta, exe) + ("x" if "caudal-nuevo" in ruta else "")
    monkeypatch.setattr(M, "huella_audio", huella_falsa)
    with pytest.raises(M.ErrorEtiquetas):
        M.aplicar(archivo, CAMBIOS, FFMPEG, None, str(tmp_path / "r"))
    with open(archivo, "rb") as f:
        assert f.read() == bytes_antes
    assert not [n for n in os.listdir(tmp_path) if "caudal-nuevo" in n]
    assert not os.path.isdir(tmp_path / "r") or not os.listdir(tmp_path / "r")


def test_aac_suelto_no_guarda_etiquetas(tmp_path):
    ruta = tmp_path / "x.aac"
    ruta.write_bytes(b"\xff\xf1" + b"\0" * 100)
    with pytest.raises(M.ErrorEtiquetas):
        M.aplicar(str(ruta), CAMBIOS, FFMPEG)


def test_comando_copia_el_audio_sin_recomprimir():
    cmd = M.comando("ffmpeg", "a.mp3", "b.mp3", CAMBIOS, "t.jpg")
    assert cmd[cmd.index("-c") + 1] == "copy"
    assert "attached_pic" in cmd and "-id3v2_version" in cmd
    assert "title=Bohemian Rhapsody" in cmd and "track=11/12" in cmd and "date=1975" in cmd
    cmd = M.comando("ffmpeg", "a.ogg", "b.ogg", CAMBIOS, "t.jpg")
    assert "attached_pic" not in cmd and "-metadata:s:a:0" in cmd


def test_respaldos_en_la_coleccion(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    from descargador.coleccion import Coleccion
    col = Coleccion(tmp_path / "h.db")
    r = tmp_path / "copia.mp3"
    r.write_bytes(b"123")
    M.anotar_respaldo(col, str(tmp_path / "a.mp3"), str(r), 4, {"titulo": "viejo"})
    assert len(M.respaldos(col)) == 1
    assert M.vaciar_respaldos(col) == 3
    assert M.respaldos(col) == [] and not r.exists()
    cur = col.con.execute("INSERT INTO descargas (url, titulo, autor, estado) VALUES ('u', 'a', 'b', 'completada')")
    col.con.commit()
    M.poner_en_coleccion(col, cur.lastrowid, "Nuevo", "Artista")
    f = col.con.execute("SELECT titulo, autor FROM descargas WHERE id = ?", (cur.lastrowid,)).fetchone()
    assert (f["titulo"], f["autor"]) == ("Nuevo", "Artista")
