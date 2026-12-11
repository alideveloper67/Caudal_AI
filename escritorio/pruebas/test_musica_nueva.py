# -*- coding: utf-8 -*-
"""Lo que abre el aviso «Beto subió …» en el escritorio (supabase/musica_nueva_avisos.sql): la página
Comunidad con lo recomendado arriba. Sin internet ni ventanas visibles (Qt offscreen)."""

import os
import sys
import tempfile

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from descargador import social as S  # noqa: E402
from test_social import CtxFalso, SesionFalsa, app, esperar, textos  # noqa: E402,F401


def _subida(i, usuario="beto", uid="u2"):
    return {"id": f"s{i}", "user_id": uid, "usuario": usuario, "titulo": f"Tema {i}", "artista": "Beto",
            "album": "", "duracion": 180, "ruta": f"{uid}/{i}.mp3", "portada": "", "escuchas": 0,
            "creado": "2026-12-01T00:00:00Z"}


def test_api_musica_nueva_ver_y_servidor_sin_el_archivo():
    ses = SesionFalsa({"musica_nueva_ver": lambda p: [_subida(1)]})
    r = S.Social(ses).musica_nueva_ver("@beto", "s1")
    assert [x["id"] for x in r] == ["s1"]
    assert ses.llamadas[-1] == ("musica_nueva_ver", {"p_usuario": "beto", "p_id": "s1"})

    class SinFuncion(SesionFalsa):
        def rpc(self, nombre, **p):
            raise S.ErrorNube("no existe")
    assert S.Social(SinFuncion()).musica_nueva_ver("beto") == []


def test_comunidad_desde_el_aviso_pone_lo_recomendado_arriba(app):  # noqa: F811
    from descargador.ui.paginas.comunidad import PaginaComunidad
    ses = SesionFalsa({"explorar_subidas": lambda p: [_subida(7, "ana", "u3")],
                       "musica_nueva_ver": lambda p: [_subida(1)] if p["p_id"] == "s1" else [_subida(1), _subida(2)]})
    # una canción
    pag = PaginaComunidad(CtxFalso(ses), destacar="s1", de="beto")
    pag.resize(900, 700)
    esperar(app, lambda: pag.recomendadas and pag.subidas, "recomendada y catálogo")
    t = textos(pag)
    assert "Te la recomendamos" in t and "Tema 1" in t and "Toda la música" in t and "Tema 7" in t
    # varias de una persona
    pag2 = PaginaComunidad(CtxFalso(ses), de="@beto")
    esperar(app, lambda: len(pag2.recomendadas) == 2, "lo nuevo de beto")
    assert "Lo nuevo de @beto" in textos(pag2)
    # al buscar, lo recomendado se aparta
    pag2.campo.setText("algo")
    pag2._nueva_busqueda()
    assert pag2.caja_destacadas.count() == 0
    # sin aviso: no se pregunta nada de más
    llamadas = len(ses.llamadas)
    pag3 = PaginaComunidad(CtxFalso(ses))
    esperar(app, lambda: pag3.subidas, "catálogo")
    assert not any(c[0] == "musica_nueva_ver" for c in ses.llamadas[llamadas:])
    assert pag3.caja_destacadas.count() == 0
