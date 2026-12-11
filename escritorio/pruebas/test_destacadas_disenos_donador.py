# -*- coding: utf-8 -*-
"""Diseños exclusivos de donadores (supabase/disenos_donador.sql) e historias destacadas
(supabase/historias_destacadas.sql) en el escritorio: se ven con sus colores y los círculos de las
destacadas abren el visor de siempre. Sin internet ni ventanas (Qt offscreen)."""

import os
import sys

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import historias as H  # noqa: E402
from descargador import historias_destacadas as HD  # noqa: E402
from descargador import perfil_social as PS  # noqa: E402


def _item(i, titulo="Canción", estilo="cosmos"):
    return {"id": i, "historia": 900 + i, "cancion": {"video_id": f"dQw4w9WgXc{i}", "titulo": titulo, "artista": "Alguien",
                                                       "miniatura": ""},
            "inicio": 30, "texto": "hola", "emoji": None, "estilo": estilo, "letra": [], "creado": None,
            "vence": None, "es_mia": False, "vista": True, "destacada": True, "etiquetas": []}


def _respuesta(activas=True, es_mio=False):
    return {"usuario": "dona", "nombre": "Dona", "foto_url": None, "user_id": "u1", "es_mio": es_mio,
            "activas": activas, "maximo": 10, "maximo_historias": 50,
            "colecciones": [
                {"id": 7, "nombre": "Verano", "portada": _item(2), "historias": [_item(1), _item(2, "Otra")]},
                {"id": 8, "nombre": "Vacía", "portada": None, "historias": []},
                {"id": 9, "nombre": "Conciertos", "portada": None, "historias": [_item(3, estilo="aurora")]},
            ]}


# ------------------------------------------------------------ los diseños
def test_las_listas_de_siempre_no_cambian():
    assert len(H.ESTILOS) == 17 and len(PS.ESTILOS_NOTA) == 10
    assert not set(H.ESTILOS_EXCLUSIVOS) & set(H.ESTILOS)
    assert not set(PS.ESTILOS_NOTA_EXCLUSIVOS) & set(PS.ESTILOS_NOTA)


def test_los_exclusivos_se_respetan_y_lo_desconocido_cae():
    for e in H.ESTILOS_EXCLUSIVOS:
        assert H.estilo_valido(e.upper()) == e
        assert H.RESPALDO_EXCLUSIVO[e] in H.ESTILOS
        assert set(H.COLORES_EXCLUSIVOS[e][2]) and H.nombre_estilo(e) == H.NOMBRES_EXCLUSIVOS[e]
    assert H.estilo_valido("galaxia") == "portada"
    for e in PS.ESTILOS_NOTA_EXCLUSIVOS:
        assert PS.estilo_nota_valido(e) == e and e in PS.NOMBRES_NOTA_EXCLUSIVOS
    assert PS.estilo_nota_valido("arcoiris") == "clasica"


def test_las_notas_exclusivas_tienen_aspecto():
    from descargador.ui.paginas import perfil_social_ui as PSU
    for e in PS.ESTILOS_NOTA_EXCLUSIVOS:
        fondo, texto, sub, borde, brillo = PSU.ASPECTO_NOTA[e]
        assert len(fondo) >= 2 and texto and sub


def test_colores_de_una_historia_exclusiva():
    from descargador.ui.paginas import historias_ui as HU
    assert HU.colores_de("disco_oro") == H.COLORES_EXCLUSIVOS["disco_oro"]


# ------------------------------------------------------------ las destacadas
def test_destacadas_limpias_y_grupos():
    d = HD.destacadas_limpias(_respuesta())
    assert d["persona"]["usuario"] == "dona" and not d["es_mio"] and d["activas"]
    assert [c["nombre"] for c in d["colecciones"]] == ["Verano", "Vacía", "Conciertos"]
    verano = d["colecciones"][0]
    assert verano["portada"]["id"] == 2 and verano["historias"][0]["estilo"] == "cosmos"
    # no caducan ni se anotan como vistas
    assert all(h["vence"] is None and h["vista"] and h["destacada"] for h in verano["historias"])
    assert d["colecciones"][2]["portada"]["id"] == 3          # sin portada elegida: la primera
    gs = HD.grupos(d)
    assert [g["titulo"] for g in gs] == ["Verano", "Conciertos"]   # la vacía no se abre
    assert all(not g["es_mio"] for g in gs) and gs[0]["clave"] == 7


def test_lo_que_no_sirve():
    assert HD.destacadas_limpias(None) is None
    assert HD.destacadas_limpias({"colecciones": []}) is None
    assert HD.coleccion_limpia({"id": 0}) is None
    assert HD.grupos(None) == []


def test_la_api_no_rompe_sin_servidor():
    from descargador.nube import ErrorNube

    class Sesion:
        def rpc(self, nombre, **p):
            assert nombre == "destacadas_de" and p == {"p_usuario": "dona"}
            raise ErrorNube("no existe la función")
    assert HD.DestacadasApi(Sesion()).de("dona") is None


@pytest.fixture(scope="module")
def app():
    from PySide6.QtWidgets import QApplication
    return QApplication.instance() or QApplication([])


def test_fila_de_destacadas_abre_el_visor(app, monkeypatch):
    from descargador.ui.paginas import historias_ui as HU
    abiertos = []
    monkeypatch.setattr(HU, "abrir_historias",
                        lambda ctx, grupos, api, grupo=0, **k: abiertos.append((grupos, api, grupo)))
    f = HU.FilaDestacadas(None, "dona", datos=HD.destacadas_limpias(_respuesta()), cargar=False)
    assert not f.isHidden() and len(f.botones) == 2
    f.botones[1].click()
    grupos, api, i = abiertos[0]
    assert grupos[i]["titulo"] == "Conciertos"
    assert api.ver(1) is None and not hasattr(api, "likes")   # ni vistas ni me gusta


def test_fila_vacia_no_ocupa(app):
    from descargador.ui.paginas import historias_ui as HU
    r = _respuesta()
    r["colecciones"] = []
    f = HU.FilaDestacadas(None, "dona", datos=HD.destacadas_limpias(r), cargar=False)
    assert f.isHidden()


def test_visor_con_una_destacada(app):
    from descargador.ui.paginas import historias_ui as HU
    gs = HD.grupos(HD.destacadas_limpias(_respuesta()))

    class Ctx:
        ajustes = {}
        reproductor = None
    v = HU.VisorHistorias(Ctx(), gs, HU._SoloVer(), 0, con_sonido=False)
    try:
        assert "Verano" in v.et_nombre.text()
        assert v.bt_borrar.isHidden() and v.pie_responder.isHidden()
    finally:
        v.close()
        v.deleteLater()
