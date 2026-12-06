# -*- coding: utf-8 -*-
"""Reto de DJ en Windows (descargador/reto_dj.py y ui/paginas/reto_dj.py), sin red: un
reto falso en memoria con las reglas de supabase/retos_dj.sql que usa la app (las de
verdad se prueban con PGlite en supabase/pruebas/retos_dj.prueba.mjs). Qt offscreen."""

import os
import sys

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QEvent, QObject, Signal  # noqa: E402
from PySide6.QtWidgets import QApplication, QDialog, QLabel, QPushButton  # noqa: E402

from descargador import nube  # noqa: E402
from descargador import reto_dj as R  # noqa: E402

VIDS = ["AAAAAAAAAAA", "BBBBBBBBBBB", "CCCCCCCCCCC", "DDDDDDDDDDD", "EEEEEEEEEEE"]


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


class RetoFalso:
    def __init__(self):
        self.llamadas = {}
        self.abierto = True
        self.mis_votos = 0
        self.mi_set = None
        self.sets = [
            {"id": 1, "titulo": "Set de Beto", "votos": 3, "puesto": 1, "mio": False, "vote": False,
             "autor": {"usuario": "beto"}, "subida": {"id": "s-beto", "titulo": "Set de Beto", "ruta": "u1/set.mp3",
                                                      "estado": "publicada"}},
            {"id": 2, "titulo": "Set anónimo", "votos": 1, "puesto": 2, "mio": False, "vote": False,
             "autor": {"anonimo": True, "nombre": "Un DJ de la comunidad"}, "subida": None},
        ]

    def semana(self):
        return {"semana": "2026-11-30", "existe": True, "abierto": self.abierto, "cerrado": not self.abierto,
                "desde": 0, "hasta": 3 * 86400000 + 5000, "ahora": 5000, "votos_max": 3, "mis_votos": self.mis_votos,
                "participantes": len(self.sets) + (1 if self.mi_set else 0), "mi_set": self.mi_set,
                "canciones": [{"video_id": v, "titulo": f"Tema {v}", "artista": "Artista"} for v in VIDS] + [{"video_id": "malo"}],
                "sets": self.sets + ([self.mi_set] if self.mi_set else []),
                "insignias": [] if self.abierto else [{"puesto": 1, "votos": 3, "titulo": "Set de Beto",
                                                       "autor": {"usuario": "beto"}}]}

    def llamar(self, nombre, **p):
        self.llamadas[nombre] = p
        if nombre in ("reto_dj_actual", "reto_dj_semana"):
            return self.semana()
        if nombre == "reto_dj_semanas":
            return [{"semana": "2026-11-23", "abierto": False, "participantes": 4,
                     "ganador": {"autor": {"usuario": "ana"}, "votos": 9}}]
        if nombre == "reto_dj_mis_sets":
            return [{"id": "mi-subida", "titulo": "Mi set del domingo", "ruta": "yo/set.mp3", "estado": "publicada"}]
        if nombre == "reto_dj_participar":
            if not set(VIDS) <= set(p["p_temas"]):
                raise R.ErrorReto("Tu set tiene que usar las 5 canciones del reto.")
            self.mi_set = {"id": 9, "titulo": p["p_titulo"] or "Mi set", "votos": 0, "puesto": 3, "mio": True,
                           "vote": False, "autor": {"usuario": "yo"},
                           "subida": {"id": p["p_subida"], "ruta": "yo/set.mp3", "estado": "revision"}}
            return self.semana()
        if nombre == "reto_dj_retirar":
            self.mi_set = None
            return self.semana()
        if nombre == "reto_dj_votar":
            s = next(x for x in self.sets if x["id"] == p["p_set"])
            if p["p_voto"] and self.mis_votos >= 3:
                raise R.ErrorReto("Ya usaste tus 3 votos de esta semana.")
            s["vote"] = p["p_voto"]
            s["votos"] += 1 if p["p_voto"] else -1
            self.mis_votos += 1 if p["p_voto"] else -1
            return self.semana()
        if nombre == "reto_dj_insignias_de":
            return [{"semana": "2026-11-23", "puesto": 1}]
        raise AssertionError(nombre)


def en_el_acto(f, *a, ok=None, error=None):
    try:
        r = f(*a)
    except Exception as e:  # noqa: BLE001
        if error:
            error(e)
        return
    if ok:
        ok(r)


# ================================================================ sin Qt

def test_lee_la_semana():
    api = R.RetoDj(RetoFalso().llamar)
    s = api.actual()
    assert s["semana"] == "2026-11-30" and len(s["canciones"]) == 5      # la de video_id malo se descarta
    assert R.autor_visible(s["sets"][0]["autor"]) == "@beto"
    assert R.autor_visible(s["sets"][1]["autor"]) == "Un DJ de la comunidad"
    assert s["sets"][0]["subida"]["ruta"] == "u1/set.mp3"
    assert R.votos_libres(s) == 3 and R.texto_tiempo(s) == "Quedan 3 días"
    assert R.nombre_insignia(1) == "Oro" and R.nombre_insignia(3) == "Bronce" and R.nombre_insignia(4) == ""
    h = api.semanas()
    assert R.autor_visible(h[0]["ganador"]["autor"]) == "@ana"
    assert api.insignias_de("beto") == [("2026-11-23", 1)]
    assert R.fecha("2026-11-30") == "30 de noviembre" and R.fecha("x") == "x"
    p = R.pista_de_cancion(s["canciones"][0])
    assert p["video_id"] == "AAAAAAAAAAA" and p["clave"] == "yt:AAAAAAAAAAA"


def test_textos_de_tiempo():
    base = {"abierto": True, "ahora": 0}
    assert R.texto_tiempo(dict(base, fin=5 * 86400000)) == "Quedan 5 días"
    assert R.texto_tiempo(dict(base, fin=3600000 + 10)) == "Queda 1 hora"
    assert R.texto_tiempo(dict(base, fin=5 * 3600000)) == "Quedan 5 horas"
    assert R.texto_tiempo(dict(base, fin=100)) == "Queda menos de una hora"
    assert R.texto_tiempo({"abierto": False}) == "Terminó"


def test_participar_votar_y_retirar():
    base = RetoFalso()
    api = R.RetoDj(base.llamar)
    s = api.participar("mi-subida", VIDS, "  Mi set  ")
    assert base.llamadas["reto_dj_participar"] == {"p_subida": "mi-subida", "p_temas": VIDS, "p_titulo": "Mi set"}
    assert s["mi_set"]["mio"]
    with pytest.raises(R.ErrorReto):
        api.participar("mi-subida", VIDS[:4])
    v = api.votar("1", 1)
    assert base.llamadas["reto_dj_votar"] == {"p_set": 1, "p_voto": True}
    assert v["sets"][0]["vote"] and R.votos_libres(v) == 2
    assert api.retirar()["mi_set"] is None
    assert api.mis_sets()[0]["id"] == "mi-subida"


def test_mensajes_de_error():
    assert R.mensaje_de_error(400, '{"code":"P0001","message":"Ya usaste tus 3 votos de esta semana."}') == \
        "Ya usaste tus 3 votos de esta semana."
    assert "todavía no está activo" in R.mensaje_de_error(404, '{"code":"PGRST202","message":"Could not find the function"}')
    assert "Entra con tu cuenta" in R.mensaje_de_error(401, "")
    assert "internet" in R.mensaje_de_error(0, None)
    assert R.explicar(R.ErrorReto("hola")) == "hola"
    assert R.explicar(ValueError("x")) == "Algo falló. Vuelve a intentarlo."


def test_llamada_con_la_sesion(monkeypatch):
    vistos = []

    class Resp:
        def __init__(self, codigo, texto):
            self.status_code, self.text = codigo, texto

        def json(self):
            import json
            return json.loads(self.text)

    class Sesion:
        def token(self):
            return "tok"

    def peticion(metodo, ruta, token=None, **kw):
        vistos.append((metodo, ruta, token, kw.get("json")))
        if ruta.endswith("reto_dj_votar"):
            return Resp(400, '{"code":"P0001","message":"No puedes votar tu propio set."}')
        return Resp(200, '{"semana":"2026-11-30","existe":true}')
    monkeypatch.setattr(nube, "_peticion", peticion)
    api = R.RetoDj.de(Sesion())
    assert api.actual()["existe"] is True
    assert vistos[0] == ("POST", "/rest/v1/rpc/reto_dj_actual", "tok", {})
    with pytest.raises(R.ErrorReto, match="propio set"):
        api.votar(1, True)


# ================================================================ pantalla

class Ctx(QObject):
    aviso = Signal(str)

    def __init__(self):
        super().__init__()
        self.avisos = []
        self.aviso.connect(self.avisos.append)
        self.listas = []

    def reproducir_lista(self, pistas, inicio=0, contexto=None, aleatorio=None):
        self.listas.append([p["video_id"] for p in pistas])


def vivos(p, tipo):
    QApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    return p.findChildren(tipo)


def boton(p, texto):
    return next(b for b in vivos(p, QPushButton) if b.text() == texto)


def test_pantalla_ranking_votar_y_escuchar(app):
    from descargador.ui.paginas.reto_dj import PaginaRetoDj
    base = RetoFalso()
    ctx = Ctx()
    p = PaginaRetoDj(ctx, api=R.RetoDj(base.llamar), en_fondo=en_el_acto)
    assert "30 de noviembre" in p.et_titulo.text()
    assert "Quedan 3 días" in p.et_sub.text() and "te quedan 3 votos" in p.et_sub.text()
    textos = [w.text() for w in vivos(p, QLabel)]
    assert "1. Tema AAAAAAAAAAA · Artista" in textos and "@beto" in textos and "Un DJ de la comunidad" in textos
    assert any("Ganó @ana · 4 sets" in t for t in textos)
    boton(p, "Escuchar las 5").click()
    assert ctx.listas == [VIDS]
    votar = next(b for b in vivos(p, QPushButton) if b.toolTip() == "Votar")
    votar.click()
    assert base.llamadas["reto_dj_votar"] == {"p_set": 1, "p_voto": True}
    assert "te quedan 2 votos" in p.et_sub.text()
    assert any(b.toolTip() == "Quitar mi voto" for b in vivos(p, QPushButton))
    # el set sin audio avisa
    escuchar = [b for b in vivos(p, QPushButton) if b.text() == "Escuchar"]
    escuchar[1].click()
    assert ctx.avisos[-1] == "Este set todavía no tiene audio disponible."
    p.deleteLater()


def test_pantalla_participar_y_retirar(app, monkeypatch):
    from descargador.ui.paginas import reto_dj as UI
    base = RetoFalso()
    ctx = Ctx()
    p = UI.PaginaRetoDj(ctx, api=R.RetoDj(base.llamar), en_fondo=en_el_acto)

    def exec_marcando(self):
        assert self.bt_ok.isEnabled() is False                    # sin las 5 no deja
        assert self.titulo.text() == "Mi set del domingo"
        for ch in self.marcas:
            ch.setChecked(True)
        assert self.bt_ok.isEnabled() and self.et_falta.isHidden()
        self.titulo.setText("Mi gran set")
        return QDialog.Accepted
    monkeypatch.setattr(UI.DialogoParticipar, "exec", exec_marcando)
    boton(p, "Participar con mi set").click()
    assert base.llamadas["reto_dj_participar"] == {"p_subida": "mi-subida", "p_temas": VIDS, "p_titulo": "Mi gran set"}
    assert ctx.avisos[-1].startswith("¡Tu set está en el reto!")
    textos = [w.text() for w in vivos(p, QLabel)]
    assert "Tu set" in textos and any("en revisión" in t for t in textos)
    monkeypatch.setattr(UI.QMessageBox, "question", lambda *a, **k: UI.QMessageBox.Yes)
    boton(p, "Retirar").click()
    assert base.mi_set is None and ctx.avisos[-1] == "Tu set salió del reto."
    p.deleteLater()


def test_dialogo_sin_subidas_y_sin_cuenta(app):
    from descargador.ui.paginas import reto_dj as UI
    d = UI.DialogoParticipar(RetoFalso().semana() | {"canciones": []}, [])
    assert d.eleccion() is None
    d.deleteLater()
    p = UI.PaginaRetoDj(Ctx(), api=None, en_fondo=en_el_acto)
    assert any("entra con tu cuenta" in w.text() for w in vivos(p, QLabel))
    p.deleteLater()


def test_semana_terminada_muestra_insignias(app):
    from descargador.ui.paginas.reto_dj import PaginaRetoDj
    base = RetoFalso()
    base.abierto = False
    p = PaginaRetoDj(Ctx(), api=R.RetoDj(base.llamar), en_fondo=en_el_acto, lunes="2026-11-30")
    textos = [w.text() for w in vivos(p, QLabel)]
    assert "Insignias de la semana" in textos and "Resultado" in textos
    assert any(t.startswith("Oro · @beto") for t in textos)
    assert not any(b.text() == "Participar con mi set" for b in vivos(p, QPushButton))
    assert all(not b.isEnabled() for b in vivos(p, QPushButton) if b.toolTip() in ("Votar", "Quitar mi voto"))
    assert base.llamadas["reto_dj_semana"] == {"p_semana": "2026-11-30"}
    p.deleteLater()
