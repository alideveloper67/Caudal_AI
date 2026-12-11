# -*- coding: utf-8 -*-
"""Historias destacadas reportadas en «Revisión de música» del escritorio (supabase/historias_destacadas.sql):
se listan con quién y cuántos reportaron, y se mantienen o se quitan con confirmación. Sin internet."""

from test_social import CtxFalso, SesionFalsa, app, esperar, textos  # noqa: F401 - app es un fixture

from descargador import moderacion_reportes as MR


def _item(i, retirada=True):
    return {"id": i, "historia": 40 + i, "estilo": "cosmos", "inicio": 10, "texto": "Mi verano", "emoji": None,
            "letra": [[0, "la la"]], "creado": "2026-12-01T10:00:00Z", "vence": None, "destacada": True,
            "cancion": {"video_id": f"dQw4w9WgXc{i}", "titulo": f"Canción {i}", "artista": "A", "miniatura": ""},
            "usuario": "dona", "retirada": retirada, "reportes": 3 if retirada else 1,
            "motivos": ["feo", "", "Feo", "spam"] if retirada else []}


def test_limpieza():
    d = MR.destacada_reportada(_item(5))
    assert d["id"] == 5 and d["usuario"] == "dona" and d["retirada"] and d["reportes"] == 3
    assert d["motivos"] == ["feo", "spam"]
    assert d["historia"]["estilo"] == "cosmos" and d["historia"]["vence"] is None
    assert MR.destacada_reportada({"id": 0}) is None and MR.destacada_reportada("x") is None


def test_revision_con_destacadas(app, monkeypatch):  # noqa: F811
    from descargador.ui.paginas import perfil_comun as PC
    from descargador.ui.paginas import revision as R
    respuestas = []
    monkeypatch.setattr(PC, "confirmar", lambda *a, **k: respuestas.pop(0))
    ses = SesionFalsa({"mi_moderacion": {"dueno": False, "modulos": ["revision"]},
                       "revision_pendientes": [], "revision_contar": 0,
                       "destacadas_reportadas": [_item(5), _item(6, retirada=False)],
                       "destacadas_moderar": True})
    pag = R.PaginaRevision(CtxFalso(ses))
    pag.resize(1000, 900)
    pag.show()
    esperar(app, lambda: len(pag.destacadas) == 2, "destacadas")
    t = textos(pag)
    assert "Historias destacadas reportadas" in t
    assert "Reportada por 3 personas · oculta hasta que decidas" in t and "• feo" in t
    assert "No escribieron un motivo." in t
    pag.grab()
    # cancelar no llama a nada
    respuestas.append(False)
    pag._decidir_destacada(pag.destacadas[5].d, False)
    assert not any(c[0] == "destacadas_moderar" for c in ses.llamadas)
    # quitar
    respuestas.append(True)
    pag._decidir_destacada(pag.destacadas[5].d, False)
    esperar(app, lambda: 5 not in pag.destacadas, "se quita")
    assert [c for c in ses.llamadas if c[0] == "destacadas_moderar"][-1][1] == {"p_item": 5, "p_retirar": True}
    # mantener la otra: la sección se esconde
    respuestas.append(True)
    pag._decidir_destacada(pag.destacadas[6].d, True)
    esperar(app, lambda: not pag.destacadas, "se mantiene")
    assert [c for c in ses.llamadas if c[0] == "destacadas_moderar"][-1][1] == {"p_item": 6, "p_retirar": False}
    assert not pag.titulo_destacadas.isVisible()


def test_sin_modulo_no_pregunta(app):  # noqa: F811
    from descargador.ui.paginas import revision as R
    ses = SesionFalsa({"mi_moderacion": {"dueno": False, "modulos": ["grupos"]}})
    pag = R.PaginaRevision(CtxFalso(ses))
    esperar(app, lambda: "solo para moderación" in textos(pag), "mensaje")
    app.processEvents()
    assert not any(c[0] == "destacadas_reportadas" for c in ses.llamadas)
    assert not pag.titulo_destacadas.isVisible()
