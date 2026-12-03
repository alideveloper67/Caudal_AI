# -*- coding: utf-8 -*-
"""Logros entre equipos (02/12/2026): lo que se escucha en la PC y en el teléfono se SUMA (antes la nube
se quedaba con el mayor y lo del otro equipo se perdía), «Dos mundos» se puede conseguir (la PC nunca
creaba el vigía de los logros, así que la nube nunca supo de «windows») y la PC sigue subiendo aunque la
nube aún tenga la versión sin aportes."""

import json
import os
import sys
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from descargador import logros as L  # noqa: E402


def _t(texto):
    return datetime.strptime(texto, "%Y-%m-%d %H:%M").timestamp()


class Reloj:
    def __init__(self, t):
        self.t = t

    def __call__(self):
        return self.t


def nuevo(tmp_path, t="2026-12-01 12:00", plataforma="windows"):
    return L.Logros(str(tmp_path / "logros.json"), plataforma=plataforma, reloj=Reloj(_t(t)))


class SesionNube:
    """La nube de mentira: suma los aportes por equipo como supabase/logros.sql."""

    def __init__(self, con_aportes=True):
        self.con_aportes = con_aportes
        self.contadores, self.plataformas, self.equipos, self.dias = {}, set(), {}, set()
        self.access = "token"
        self.llamadas = []

    def rpc(self, nombre, **p):
        self.llamadas.append(dict(p))
        if ("p_equipo" in p) and not self.con_aportes:
            raise RuntimeError("Could not find the function public.logros_guardar(p_aporte, ...)")
        for k, v in (p.get("p_contadores") or {}).items():
            self.contadores[k] = max(self.contadores.get(k, 0), int(v))
        self.plataformas |= set(p.get("p_plataformas") or [])
        self.dias |= set(p.get("p_dias") or [])
        if p.get("p_equipo"):
            previo = self.equipos.setdefault(p["p_equipo"], {})
            for k, v in (p["p_aporte"].get("c") or {}).items():
                previo[k] = max(previo.get(k, 0), int(v))
        tot = dict(self.contadores)
        if self.con_aportes:
            for k in L.ADITIVOS:
                tot[k] = max(tot.get(k, 0), sum(e.get(k, 0) for e in self.equipos.values()))
        return {"contadores": tot, "dias": sorted(self.dias), "plataformas": sorted(self.plataformas),
                "desbloqueados": {}, "vitrina": [], "aportes": self.con_aportes}


def test_cada_equipo_tiene_su_identificador_y_se_guarda(tmp_path):
    a = nuevo(tmp_path)
    assert 8 <= len(a.equipo) <= 64
    a.anotar_segundos(90)
    a.guardar()
    b = nuevo(tmp_path)
    assert b.equipo == a.equipo
    assert b.propios["segundos"] == 90 and b.propios_dias == {"2026-12-01": 90}


def test_la_plataforma_nueva_pide_subir_ya(tmp_path):
    """«Dos mundos» no puede esperar a que se escuche algo: la nube debe saber que aquí también se usa."""
    a = nuevo(tmp_path)
    assert a.pendiente_nube
    a.pendiente_nube = False
    a.guardar()
    assert not nuevo(tmp_path).pendiente_nube     # ya estaba: no hace falta molestar a la nube


def test_lo_de_la_pc_y_el_telefono_se_suma(tmp_path):
    nube = SesionNube()
    pc = nuevo(tmp_path / "pc" if (tmp_path / "pc").mkdir() is None else tmp_path, plataforma="windows")
    (tmp_path / "tel").mkdir()
    tel = L.Logros(str(tmp_path / "tel" / "logros.json"), plataforma="android", reloj=Reloj(_t("2026-12-01 13:00")))
    pc.anotar_segundos(3 * 3600)
    tel.anotar_segundos(2 * 3600)
    assert L.sincronizar(pc, nube) and L.sincronizar(tel, nube) and L.sincronizar(pc, nube)
    # antes: las dos se quedaban en 3 h (el mayor); ahora la cuenta tiene 5 h
    assert pc.valor("horas") == 5 and tel.valor("horas") == 5
    assert pc.valor("dispositivos") == 2 and tel.valor("dispositivos") == 2
    nuevos = {l.id for l in pc.revisar()}
    assert "dos_mundos" in nuevos and "horas_1" in nuevos


def test_lo_escuchado_mientras_se_sincroniza_no_se_pierde(tmp_path):
    nube = SesionNube()
    a = nuevo(tmp_path)
    a.anotar_segundos(600)
    datos = a.para_nube()
    a.anotar_segundos(120)                      # sigue sonando mientras la red responde
    r = L.subir(datos, nube)
    a.mezclar(r, datos["p_aporte"]["c"])
    assert a.contadores["segundos"] == 720


def test_no_se_cuenta_dos_veces_lo_propio(tmp_path):
    nube = SesionNube()
    a = nuevo(tmp_path)
    a.anotar_segundos(1000)
    for _ in range(3):
        assert L.sincronizar(a, nube)
    assert a.contadores["segundos"] == 1000


def test_con_la_nube_vieja_sigue_subiendo(tmp_path):
    """Si la base aún no tiene los aportes (función sin p_equipo), se manda como antes y no se rompe nada."""
    nube = SesionNube(con_aportes=False)
    a = nuevo(tmp_path)
    a.anotar_segundos(400)
    assert L.sincronizar(a, nube)
    assert "p_equipo" not in nube.llamadas[-1] and "windows" in nube.plataformas
    assert a.contadores["segundos"] == 400 and not a.pendiente_nube


def test_web_en_el_telefono_cuenta_como_telefono(tmp_path):
    a = nuevo(tmp_path)
    a.mezclar({"plataformas": ["windows", "web_movil"]})
    assert a.valor("dispositivos") == 2
    b = nuevo(tmp_path / "x" if (tmp_path / "x").mkdir() is None else tmp_path, plataforma="windows")
    b.mezclar({"plataformas": ["web_pc"]})
    assert b.valor("dispositivos") == 1         # dos computadoras no son dos mundos


def test_horario_y_salas_tambien_son_aportes(tmp_path):
    a = nuevo(tmp_path, t="2026-12-01 03:00")
    a.anotar_cancion("c1", ["x"])
    a.anotar_sala("ABC|1", True, soy_anfitrion=True)
    assert a.propios == {"segundos": 0, "noche": 1, "manana": 0, "juntos": 1, "anfitrion": 1}
    d = a.para_nube()
    assert d["p_aporte"]["c"]["noche"] == 1 and d["p_equipo"] == a.equipo
    json.dumps(d)       # lo que viaja es JSON de verdad


def test_la_ventana_crea_el_vigia_de_logros():
    """La causa de «Dos mundos»: en la PC nadie creaba VigiaLogros. Que la ventana lo cree."""
    texto = open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                              "descargador", "ui", "ventana.py"), encoding="utf-8").read()
    assert "VigiaLogros(self.ctx)" in texto
