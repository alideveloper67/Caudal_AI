"""YouTube no debe pedir «iniciar sesión» por errores que no son de cuenta (29/11/2026).

Antes bastaba con que el error dijera «age» (webpage, page, message...) para mandar a Ajustes;
y cuando YouTube frena la conexión («confirm you're not a bot», 429) no se reintentaba.
"""
import pytest

from descargador import catalogo
from descargador.catalogo import tipo_error, ErrorCatalogo
from descargador.motor import mensaje_amable


@pytest.mark.parametrize("texto,tipo", [
    ("ERROR: [youtube] x: Sign in to confirm you're not a bot. Use --cookies", "bot"),
    ("ERROR: [youtube] x: The page needs to be reloaded.", "bot"),
    ("Unable to download webpage: HTTP Error 429: Too Many Requests", "bot"),
    ("ERROR: [youtube] x: Sign in to confirm your age. This video may be inappropriate", "edad"),
    ("Unable to download webpage: <urlopen error timed out>", "red"),
    ("ERROR: [youtube] x: Video unavailable", "no_disponible"),
    ("Requested format is not available. Use --list-formats", "otro"),
    ("Unable to extract message from image page", "otro"),
])
def test_tipo_error(texto, tipo):
    assert tipo_error(texto) == tipo


def test_descarga_frenada_no_pide_cuenta():
    m = mensaje_amable("The page needs to be reloaded.", None).lower()
    assert "no hace falta iniciar sesion" in m
    assert "edad" not in mensaje_amable("Unable to download webpage: timed out", None).lower()


class _Falso:
    llamadas = []

    def __init__(self, opciones):
        self.o = opciones

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False

    def extract_info(self, url, download=False):
        clientes = (self.o.get("extractor_args") or {}).get("youtube", {}).get("player_client")
        _Falso.llamadas.append(clientes)
        if not clientes:
            raise Exception("ERROR: [youtube] x: Sign in to confirm you're not a bot")
        return {"id": "x", "url": "https://audio", "acodec": "opus", "vcodec": "none"}


def test_reintenta_con_otro_cliente(monkeypatch):
    import yt_dlp
    monkeypatch.setattr(yt_dlp, "YoutubeDL", _Falso)
    monkeypatch.setattr(catalogo.time, "sleep", lambda s: None)
    _Falso.llamadas = []
    info = catalogo._extraer_con_respaldo("https://www.youtube.com/watch?v=x", {"format": "bestaudio"})
    assert info["id"] == "x"
    assert _Falso.llamadas == [None, ["android_vr"]]


def test_edad_no_reintenta_y_explica(monkeypatch):
    import yt_dlp

    class Edad(_Falso):
        def extract_info(self, url, download=False):
            _Falso.llamadas.append(1)
            raise Exception("Sign in to confirm your age")

    monkeypatch.setattr(yt_dlp, "YoutubeDL", Edad)
    _Falso.llamadas = []
    with pytest.raises(ErrorCatalogo) as e:
        catalogo._extraer_con_respaldo("https://www.youtube.com/watch?v=x", {})
    assert len(_Falso.llamadas) == 1
    # el reproductor busca otra versión por el tipo; el texto nunca pide cuenta ni sesión
    assert e.value.tipo == "edad"
    assert "cuenta" not in str(e.value).lower()
    assert "sesi" not in str(e.value).lower()
