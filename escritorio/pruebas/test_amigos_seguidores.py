# -*- coding: utf-8 -*-
"""Amigos al estilo Instagram en el escritorio: pestañas Amigos, Solicitudes, Seguidores, Seguidos y
Bloqueados (con sus números), las listas de seguidores con «Seguir»/«Siguiendo», y las notas de los
amigos arriba de los chats en Mensajes. Sin internet ni ventanas visibles (Qt offscreen)."""

import os
import sys
import tempfile

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PySide6.QtCore import QEvent  # noqa: E402
from PySide6.QtWidgets import QApplication, QPushButton  # noqa: E402

from descargador import seguidores as SG  # noqa: E402
from test_social import CtxFalso, SesionFalsa, app, esperar, textos  # noqa: E402,F401


def _fila(u, lo_sigo=False, me_sigue=False, es_yo=False):
    return {"id": "id-" + u, "usuario": u, "nombre": u.title(), "foto_url": None,
            "desde": "2026-12-01T00:00:00Z", "lo_sigo": lo_sigo, "me_sigue": me_sigue, "es_yo": es_yo}


def _botones(w, texto):
    QApplication.sendPostedEvents(None, QEvent.DeferredDelete)
    return [b for b in w.findChildren(QPushButton) if b.text().strip() == texto]


def test_api_listas_de_seguidores():
    ses = SesionFalsa({"seguidores_de": [_fila("bea", me_sigue=True), {"usuario": ""}, "basura"],
                       "seguidos_de": None})
    api = SG.Seguidores(ses)
    r = api.seguidores("@Ana", busqueda=" be ", desde=30)
    assert [x["usuario"] for x in r] == ["bea"] and r[0]["me_sigue"] and not r[0]["lo_sigo"]
    assert ses.llamadas[-1] == ("seguidores_de", {"p_usuario": "ana", "p_limite": SG.POR_PAGINA, "p_desde": 30,
                                                  "p_busqueda": "be"})
    assert api.seguidos("ana") == []


def test_panel_seguidores_seguir_de_vuelta_y_buscar(app):  # noqa: F811
    estado = {"sigo": set()}

    def seguidores(p):
        filas = [_fila("bea", "bea" in estado["sigo"], True), _fila("cami", "cami" in estado["sigo"], True)]
        return [f for f in filas if p["p_busqueda"] in f["usuario"]]

    ses = SesionFalsa({"seguidores_de": seguidores,
                       "seguir": lambda p: estado["sigo"].add(p["p_usuario"]) or {"estado": "siguiendo", "seguidores": 1},
                       "dejar_de_seguir": lambda p: estado["sigo"].discard(p["p_usuario"]) or {"estado": "no_sigues"}})
    from descargador.ui.paginas.amigos import PanelSeguidores
    panel = PanelSeguidores(CtxFalso(ses, usuario="ana"))
    cambios = []
    panel.cambio.connect(lambda: cambios.append(1))
    panel.resize(700, 500)
    panel.show()
    esperar(app, lambda: "Bea" in textos(panel) and "Cami" in textos(panel), "lista de seguidores")
    assert len(_botones(panel, "Seguir de vuelta")) == 2
    _botones(panel, "Seguir de vuelta")[0].click()
    esperar(app, lambda: _botones(panel, "Siguiendo"), "ya lo sigo")
    assert ("seguir", {"p_usuario": "bea"}) in ses.llamadas and cambios == [1]
    _botones(panel, "Siguiendo")[0].click()
    esperar(app, lambda: len(_botones(panel, "Seguir de vuelta")) == 2, "dejé de seguir")
    # el buscador filtra en el servidor
    panel.campo.setText("cam")
    esperar(app, lambda: "Bea" not in textos(panel) and "Cami" in textos(panel), "busca")
    panel.campo.setText("zzz")
    esperar(app, lambda: "Nadie coincide con «zzz»" in textos(panel), "sin coincidencias")


def test_panel_seguidos_vacio_y_sin_cuenta(app):  # noqa: F811
    from descargador.ui.paginas.amigos import PanelSeguidores
    p = PanelSeguidores(CtxFalso(SesionFalsa({"seguidos_de": []}), usuario="ana"), seguidos=True)
    p.show()
    esperar(app, lambda: "Todavía no sigues a nadie" in textos(p), "vacío explicado")
    assert p.campo.placeholderText() == "Buscar entre quienes sigues"

    class SinSesion:
        cuenta = {}
    p2 = PanelSeguidores(SinSesion())
    assert "necesitan una cuenta" in textos(p2)


def test_pagina_amigos_con_cinco_pestanas_y_numeros(app):  # noqa: F811
    ses = SesionFalsa({"mis_amigos": [{"id": "u2", "usuario": "bea", "nombre": "Bea"}],
                       "mis_solicitudes": [{"id": 5, "de": "u9", "usuario": "zoe", "nombre": "Zoe"}],
                       "mis_enviadas": [{"id": "u7", "usuario": "leo", "nombre": "Leo"}],
                       "perfil_seguimiento": {"seguidores": 12800, "seguidos": 8, "lo_sigo": False,
                                              "me_sigue": False, "puedo_seguir": False},
                       "seguidores_de": [_fila("bea", me_sigue=True)], "seguidos_de": [_fila("dani", True)],
                       "notas_amigos": []})
    from descargador.ui.paginas.amigos import PaginaAmigos
    pag = PaginaAmigos(CtxFalso(ses, usuario="ana"), "seguidores")
    pag.resize(900, 700)
    pag.show()
    assert list(pag.botones) == ["amigos", "solicitudes", "seguidores", "seguidos", "bloqueados"]
    esperar(app, lambda: pag.botones["seguidores"].text() == "Seguidores (12,8 mil)", "números")
    assert pag.botones["seguidos"].text() == "Seguidos (8)"
    esperar(app, lambda: "Bea" in textos(pag.segs), "seguidores")
    pag.mostrar("seguidos")
    esperar(app, lambda: "Dani" in textos(pag.sigo), "seguidos")
    assert pag.sigo.isVisibleTo(pag) and not pag.segs.isVisibleTo(pag)
    pag.mostrar("solicitudes")
    esperar(app, lambda: "Zoe" in textos(pag.sol) and "Leo" in textos(pag.sol), "recibidas y enviadas")
    assert pag.botones["solicitudes"].text() == "Solicitudes (1)"
    assert _botones(pag.sol, "Cancelar")
    pag.grab()


def test_mensajes_notas_arriba_de_los_chats(app):  # noqa: F811
    ses = SesionFalsa({"mis_chats": [], "mis_chats_v2": [], "mis_amigos": [], "mis_solicitudes": [],
                       "mis_enviadas": [], "notas_amigos": []})
    from descargador.ui.paginas.mensajes import PaginaMensajes
    pag = PaginaMensajes(CtxFalso(ses))
    pag.resize(1000, 640)
    pag.show()
    esperar(app, lambda: pag._lista_cargada, "lista de chats")
    esperar(app, lambda: pag.notas is not None and pag.notas.personas, "mi «Tu nota»")
    assert pag.caja_notas.isVisibleTo(pag) and "Tu nota" in textos(pag.notas)
    assert any(n == "notas_amigos" for n, _p in ses.llamadas)
    pag._pestana("amigos")
    assert not pag.caja_notas.isVisibleTo(pag)
    pag._pestana("chats")
    assert pag.caja_notas.isVisibleTo(pag)
    pag.grab()
