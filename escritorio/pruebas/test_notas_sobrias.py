# -*- coding: utf-8 -*-
"""Los seis diseños de nota sobrios de donadores (supabase/disenos_donador_notas.sql) en el escritorio:
claves, nombres, colores y su pariente de siempre (igual que la app y el servidor). Sin ventanas."""

import os
import sys

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import perfil_social as PS  # noqa: E402

NUEVAS = ["duotono", "papel", "atardecer", "marmol", "seda", "tinta"]


def test_claves_en_el_orden_del_servidor():
    assert PS.ESTILOS_NOTA_EXCLUSIVOS == ["aurora_boreal", "cosmos", "oro", "prisma"] + NUEVAS
    assert len(PS.ESTILOS_NOTA) == 10
    assert PS.NOMBRES_NOTA_EXCLUSIVOS["marmol"] == "Mármol"
    for e in NUEVAS:
        assert PS.estilo_nota_valido(e.upper()) == e


def test_respaldo_como_el_servidor():
    # las mismas parejas que nota_diseno_respaldo y DisenosNota.respaldo
    assert PS.RESPALDO_NOTA_EXCLUSIVO == {
        "aurora_boreal": "noche", "cosmos": "noche", "tinta": "noche", "oro": "vinilo", "seda": "vinilo",
        "prisma": "holograma", "duotono": "degradado", "atardecer": "degradado", "papel": "minimal", "marmol": "minimal"}
    assert set(PS.RESPALDO_NOTA_EXCLUSIVO) == set(PS.ESTILOS_NOTA_EXCLUSIVOS)
    assert all(v in PS.ESTILOS_NOTA for v in PS.RESPALDO_NOTA_EXCLUSIVO.values())


def test_aspecto_y_caida():
    from descargador.ui.paginas import perfil_social_ui as PSU
    for e in NUEVAS:
        fondo, texto, sub, borde, brillo = PSU.ASPECTO_NOTA[e]
        assert len(fondo) >= 2 and texto and sub
        assert brillo is None, "los sobrios no brillan"
        assert PSU.aspecto_nota(e.upper()) == PSU.ASPECTO_NOTA[e]
    assert PSU.aspecto_nota("clasica") is None
    assert PSU.aspecto_nota("inventado") is None
    assert PSU.aspecto_nota(None) is None
    # un exclusivo sin aspecto propio se dibuja como su pariente
    viejo = PSU.ASPECTO_NOTA.pop("seda")
    try:
        assert PSU.aspecto_nota("seda") == PSU.ASPECTO_NOTA["vinilo"]
    finally:
        PSU.ASPECTO_NOTA["seda"] = viejo
