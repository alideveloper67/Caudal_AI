# -*- coding: utf-8 -*-
"""Las redes sociales del perfil en el escritorio (supabase/redes_perfil.sql): aquí solo se muestran.

Sin internet ni ventanas visibles (Qt offscreen). Usa los mismos casos que el servidor y la app
(supabase/pruebas/redes_perfil_casos.json): todo enlace que el servidor guarda se puede enseñar, y
nada raro (javascript:, dominios ajenos) llega a convertirse en botón.
"""

import json
import os
import sys
import tempfile

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtWidgets import QApplication  # noqa: E402

from descargador import nube  # noqa: E402
from descargador import perfil_social as PS  # noqa: E402

_APP = QApplication.instance() or QApplication([])
_CASOS = json.load(open(os.path.join(os.path.dirname(__file__), "..", "..", "supabase", "pruebas",
                                     "redes_perfil_casos.json"), encoding="utf-8"))["casos"]


def test_todo_enlace_que_guarda_el_servidor_se_puede_mostrar():
    for red, _entrada, esperado in _CASOS:
        if esperado and esperado != "ERROR":
            assert PS.red_url_valida(red, esperado), (red, esperado)


def test_lo_raro_no_se_muestra():
    malos = [("web", "javascript:alert(1)"), ("web", "https://usuario:clave@tumusica.com"),
             ("web", "https://localhost:3000"), ("instagram", "https://evil.com/dj"),
             ("instagram", "http://www.instagram.com/dj"), ("x", "https://x.com/"), ("web", "https://tumusica.com/<b>"),
             ("myspace", "https://myspace.com/dj"), ("tiktok", None)]
    for red, url in malos:
        assert not PS.red_url_valida(red, url), (red, url)
    lista = PS.redes_limpias([{"red": r, "url": u} for r, u in malos] + ["basura", {"red": "web"}])
    assert lista == []


def test_orden_unicas_y_lo_que_se_lee():
    lista = PS.redes_limpias([
        {"red": "web", "url": "https://www.tumusica.com/agenda"},
        {"red": "instagram", "url": "https://www.instagram.com/dj.alex"},
        {"red": "instagram", "url": "https://www.instagram.com/otro"},
        {"red": "tiktok", "url": "https://www.tiktok.com/@dj"},
        {"red": "spotify", "url": "https://open.spotify.com/artist/4Z8W4fKeB5YxbusRsdQVPb"},
        {"red": "facebook", "url": "https://www.facebook.com/profile.php?id=100012345678901"},
    ])
    assert [r["red"] for r in lista] == ["instagram", "tiktok", "facebook", "spotify", "web"]
    assert [r["visible"] for r in lista] == ["@dj.alex", "@dj", "Facebook", "Spotify", "tumusica.com/agenda"]


class _Sesion:
    def __init__(self, respuesta=None, error=None):
        self.respuesta, self.error, self.llamadas = respuesta, error, []

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        if self.error:
            raise self.error
        return self.respuesta


def test_api_lee_y_tolera_un_servidor_sin_el_archivo():
    s = _Sesion([{"red": "x", "url": "https://x.com/dj"}])
    assert PS.PerfilSocialApi(s).redes("@DJ")[0]["url"] == "https://x.com/dj"
    assert s.llamadas == [("redes_perfil", {"p_usuario": "dj"})]
    assert PS.PerfilSocialApi(_Sesion(None)).redes("dj") == []
    assert PS.PerfilSocialApi(_Sesion(error=nube.ErrorNube("La función todavía no está activa"))).redes("dj") == []


def test_fila_de_botones():
    from descargador.ui.paginas.perfil_social_ui import FilaRedes
    lista = PS.redes_limpias([{"red": "instagram", "url": "https://www.instagram.com/dj"},
                              {"red": "web", "url": "https://tumusica.com"}])
    fila = FilaRedes(lista)
    assert [b.text() for b in fila.botones] == ["@dj", "tumusica.com"]
    assert fila.botones[0].toolTip() == "Abrir Instagram: @dj"
    assert not fila.botones[0].icon().isNull()


def test_editor_de_redes_trae_valida_en_el_servidor_y_guarda(app=None):
    from descargador.ui.paginas.redes_perfil_ui import EditorRedes
    guardadas = []

    class Ses(_Sesion):
        def rpc(self, nombre, **p):
            self.llamadas.append((nombre, p))
            if nombre == "redes_perfil":
                return [{"red": "instagram", "url": "https://www.instagram.com/dj"}]
            if p["p_redes"]["tiktok"] == "twitter.com/dj":
                raise nube.ErrorNube("Ese enlace no es de TikTok.")
            guardadas.append(p["p_redes"])
            return [{"red": "instagram", "url": "https://www.instagram.com/dj"},
                    {"red": "tiktok", "url": "https://www.tiktok.com/@dj"}]
    api = PS.PerfilSocialApi(Ses())
    ed = EditorRedes(None, api, "ana")
    ed.poner(api.mis_redes("ana"))
    assert ed.disponible and not ed.isHidden()
    assert ed.campos["instagram"].text() == "https://www.instagram.com/dj"
    assert ed.para_guardar() is None                       # nada cambió
    ed.campos["tiktok"].setText("twitter.com/dj")
    try:
        ed.para_guardar()()
        raise AssertionError("debía avisar")
    except nube.ErrorNube as e:
        assert "TikTok" in str(e)
    ed.campos["tiktok"].setText("@dj")
    r = ed.para_guardar()()
    assert [x["red"] for x in r] == ["instagram", "tiktok"]
    assert guardadas[-1]["tiktok"] == "@dj" and guardadas[-1]["web"] == "" and len(guardadas[-1]) == 8
    # sin el archivo aplicado: el editor no se enseña
    sin = PS.PerfilSocialApi(_Sesion(error=nube.ErrorNube("no existe")))
    ed2 = EditorRedes(None, sin, "ana")
    ed2.poner(sin.mis_redes("ana"))
    assert ed2.isHidden() and not ed2.disponible and ed2.para_guardar() is None
