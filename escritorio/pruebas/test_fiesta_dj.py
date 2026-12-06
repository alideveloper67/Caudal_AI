# -*- coding: utf-8 -*-
"""Fiesta con DJ en Windows: orden de DJ (descargador/fiesta_dj.py), aprobar pedidos,
caducidad y unirse a la fiesta de un amigo (descargador/fiesta.py y
ui/paginas/fiesta*.py), sin red. Las reglas de verdad se prueban con PGlite en
supabase/pruebas/fiesta_dj.prueba.mjs. Qt offscreen: no se abre ninguna ventana."""

import os
import sys

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from PySide6.QtCore import QEvent  # noqa: E402
from PySide6.QtWidgets import QApplication, QCheckBox, QLabel, QPushButton  # noqa: E402

from descargador import fiesta as F  # noqa: E402
from descargador import fiesta_dj as D  # noqa: E402
from test_fiesta import BaseFalsa, Ctx, cancion, en_el_acto  # noqa: E402

R = D.ritmo


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


def vivos(p, tipo):
    """Los widgets de la pantalla, sin los que se pintaron antes y ya se van a borrar."""
    QApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    return p.findChildren(tipo)


# ================================================================ orden de DJ (mismo caso que app/test/fiesta_dj_test.dart)

COLA = [(1, 0, R(128, 0.8, "8A", 0.9)), (2, 0, R(90, 0.3, "3B", 0.8)), (3, 1, R(126, 0.7, "9A", 0.9)),
        (4, 0, None), (5, 3, R(100, 0.5, "8A", 0.2)), (6, 0, R(124, 0.75, "8A", 0.9))]


def test_ritmo_valido():
    assert R(None, 0.5) is None and R(30) is None and R(300) is None
    assert R(120)["energia"] == 0.5


def test_costo_de_cada_paso():
    assert D.costo_paso(None, R(128, 0.8, "8A", 0.9)) == pytest.approx(5.4, abs=1e-4)
    assert D.costo_paso(R(125, 0.7, "8A", 0.9), R(126, 0.7, "9A", 0.9)) == pytest.approx(0.49, abs=1e-4)
    assert D.costo_paso(R(125, 0.8, "8A", 0.9), R(124, 0.3, "8A", 0.9)) == pytest.approx(5.0406, abs=1e-4)
    assert D.costo_paso(R(125, 0.8, "8A", 0.9), None) == 6.0


def test_orden_igual_que_en_el_movil():
    assert D.orden(COLA) == [5, 4, 2, 3, 1, 6]
    assert D.orden(COLA, R(125, 0.7, "8A", 0.9)) == [3, 1, 6, 4, 5, 2]
    assert D.orden([(1, 0, None), (2, 0, None), (3, 0, None)]) == [1, 2, 3]
    assert D.orden([(1, 0, R(120, 0.5, "1A", 0.9)), (2, 5, R(120, 0.5, "1A", 0.9))]) == [2, 1]
    assert D.orden([]) == []
    o = D.orden(COLA, R(125, 0.7, "8A", 0.9))
    assert sorted(o) == [1, 2, 3, 4, 5, 6]


def test_texto_ritmo():
    assert D.texto_ritmo(R(123.6, 0.8, "8A", 0.9)) == "124 BPM · 8A · energía alta"
    assert D.texto_ritmo(R(90, 0.2, "3B", 0.1)) == "90 BPM · energía baja"
    assert D.texto_ritmo(None) == ""


# ================================================================ lectura de los campos nuevos

def test_leer_fiesta_con_dj():
    f = F.leer_fiesta({
        "codigo": "ABC234", "abierta": True, "version": 2, "aprobar": True, "orden_dj": True,
        "caduca": 90 * 60000, "ahora": 30 * 60000, "esperando": 1, "mias": 2, "rechazos": 1,
        "cola": [cancion(1, 5), cancion(2, 0, puesto=1, bpm=124, energia=0.8, camelot="8A", tono_conf=0.9),
                 cancion(3, 1, puesto=2)],
        "pendientes": [cancion(4, estado="pendiente"), cancion(5)],
        "mis_pedidos": [cancion(6, estado="rechazada", motivo="caducada")],
    })
    assert [c["id"] for c in f["cola"]] == [2, 3, 1]
    assert f["aprobar"] and f["orden_dj"]
    assert F.minutos_restantes(f) == 60
    assert [c["id"] for c in f["pendientes"]] == [4]
    assert D.texto_ritmo(F.ritmo_de_cancion(f["cola"][0])) == "124 BPM · 8A · energía alta"
    assert F.texto_pedido(f["mis_pedidos"][0]) == "Nadie la aprobó a tiempo"
    assert F.texto_pedido({"estado": "rechazada", "motivo": "rechazada"}) == "El anfitrión no la aprobó"
    assert "Esperando" in F.texto_pedido({"estado": "pendiente"})
    viejo = F.leer_fiesta({"codigo": "X", "cola": [cancion(1, 0, puesto=1), cancion(2, 2)]})
    assert viejo["pendientes"] is None and [c["id"] for c in viejo["cola"]] == [2, 1]


def test_invitado_codigo_token_y_pedido():
    assert F.codigo_de_texto("abc 234") == "ABC234"
    assert F.codigo_de_texto("https://caudal-musica.netlify.app/fiesta/ABC234?x=1") == "ABC234"
    assert F.codigo_de_texto("ABC-23O") == ""
    t = F.nuevo_token()
    assert F.token_valido(t) and len(t) == 32 and not F.token_valido("corto")
    p = F.pista_para_pedir({"video_id": "AAAAAAAAAAA", "titulo": "T", "duracion": 200.4},
                           {"bpm": 124.567, "energia": 0.81234, "camelot": "8A", "tono_conf": 0.9})
    assert p["bpm"] == 124.57 and p["energia"] == 0.812 and p["camelot"] == "8A" and p["duracion"] == 200
    assert "camelot" not in F.pista_para_pedir({"video_id": "AAAAAAAAAAA"}, {"bpm": 124, "camelot": "8A", "tono_conf": 0.1})
    assert "bpm" not in F.pista_para_pedir({"video_id": "AAAAAAAAAAA"}, None)


def test_cuantas_quedan_y_si_ya_esta():
    f = F.leer_fiesta({"codigo": "X", "limite": 3, "mias": 2, "cola": [cancion(1)],
                       "mis_pedidos": [cancion(2, estado="pendiente")]})
    assert F.quedan_por_pedir(f) == 1 and F.texto_quedan(f) == "Te queda 1 canción por pedir."
    assert F.ya_pedida(f, "vid00000001") and F.ya_pedida(f, "vid00000002") and not F.ya_pedida(f, "vid00000009")
    assert "solo puedes votar" in F.texto_quedan(F.leer_fiesta({"codigo": "X", "limite": 3, "rechazos": 3}))
    assert F.quedan_por_pedir(F.leer_fiesta({"codigo": "X", "limite": 0})) is None


def test_llamadas_del_invitado_y_del_anfitrion(monkeypatch):
    hechas = []
    monkeypatch.setattr(F, "llamar", lambda n, **p: hechas.append((n, p)) or {"codigo": "ABC234", "version": 1})
    F.entrar("ABC234", "t" * 32, " Lu ")
    F.pedir("ABC234", "t" * 32, {"video_id": "AAAAAAAAAAA"}, "Lu", {"bpm": 120, "energia": 0.6})
    F.votar("ABC234", "t" * 32, "7", 1)
    F.ver_anfitrion("ABC234", "c")
    F.ajustes("ABC234", "c", aprobar=True)
    F.decidir("ABC234", "c", "3", 0)
    F.aprobar_todos("ABC234", "c")
    F.poner_orden("ABC234", "c", ["3", 1])
    F.alargar("ABC234", "c")
    nombres = [n for n, _ in hechas]
    assert nombres == ["fiesta_entrar", "fiesta_anadir", "fiesta_votar", "fiesta_ver_anfitrion", "fiesta_ajustes",
                       "fiesta_decidir", "fiesta_aprobar_todos", "fiesta_orden", "fiesta_alargar"]
    assert hechas[0][1]["p_nombre"] == "Lu"
    assert hechas[1][1]["p_pista"]["bpm"] == 120
    assert hechas[2][1] == {"p_codigo": "ABC234", "p_invitado": "t" * 32, "p_cancion": 7, "p_voto": True}
    assert hechas[4][1]["p_aprobar"] is True and hechas[4][1]["p_orden_dj"] is None
    assert hechas[5][1]["p_aprobar"] is False and hechas[7][1]["p_ids"] == [3, 1]


# ================================================================ anfitrión con DJ

class BaseDj(BaseFalsa):
    """BaseFalsa + las funciones de fiesta_dj.sql."""

    def __init__(self):
        super().__init__()
        self.pendientes = []
        self.rechazadas = []

    def _ver(self):
        f = dict(self.f, cola=[dict(c) for c in self.cola], sonadas=[dict(c) for c in self.sonadas],
                 pendientes=[dict(c) for c in self.pendientes])
        return F.leer_fiesta(f)

    def crear(self, nombre, limite):
        r = super().crear(nombre, limite)
        self.f.update(aprobar=False, orden_dj=False, caduca=10 ** 12, ahora=10 ** 12 - 3600000)
        return r

    def ver_anfitrion(self, codigo, clave):
        self._clave(clave)
        self.llamadas.append(("ver_anfitrion",))
        return self._ver()

    def ajustes(self, codigo, clave, aprobar=None, orden_dj=None):
        self._clave(clave)
        self.llamadas.append(("ajustes", aprobar, orden_dj))
        if aprobar is not None:
            self.f["aprobar"] = aprobar
            if not aprobar:
                self.cola += [dict(c, estado="cola") for c in self.pendientes]
                self.pendientes = []
        if orden_dj is not None:
            self.f["orden_dj"] = orden_dj
        self._tocar()
        return self._ver()

    def decidir(self, codigo, clave, cid, aprobar):
        self._clave(clave)
        self.llamadas.append(("decidir", cid, aprobar))
        c = next(c for c in self.pendientes if c["id"] == cid)
        self.pendientes.remove(c)
        (self.cola if aprobar else self.rechazadas).append(dict(c, estado="cola" if aprobar else "rechazada"))
        self._tocar()
        return self._ver()

    def aprobar_todos(self, codigo, clave):
        self._clave(clave)
        self.cola += [dict(c, estado="cola") for c in self.pendientes]
        self.pendientes = []
        self._tocar()
        return self._ver()

    def tomar(self, codigo, clave):
        self._clave(clave)
        if not self.f["abierta"] or not self.cola:
            return None
        c = F.ordenar_cola([F.leer_cancion(x) for x in self.cola], self.f.get("orden_dj", False))[0]
        self.cola = [x for x in self.cola if x["id"] != c["id"]]
        self._tocar()
        return c

    def poner_orden(self, codigo, clave, ids):
        self._clave(clave)
        self.llamadas.append(("orden", list(ids)))
        for c in self.cola:
            c["puesto"] = ids.index(c["id"]) + 1 if c["id"] in ids else None
        self.f["orden_dj"] = True
        self._tocar()
        return self._ver()

    def alargar(self, codigo, clave):
        self._clave(clave)
        self.f["caduca"] += 12 * 3600000
        self._tocar()
        return self._ver()

    def api(self):
        d = super().api()
        d.update(ver_anfitrion=self.ver_anfitrion, ajustes=self.ajustes, decidir=self.decidir,
                 aprobar_todos=self.aprobar_todos, orden=self.poner_orden, alargar=self.alargar)
        return d


@pytest.fixture
def montaje_dj(app, monkeypatch):
    monkeypatch.setattr(F.ControlFiesta, "_abrir_canal", lambda self: None)
    ctx = Ctx()
    base = BaseDj()
    medidos = {"yt:vid00000001": {"bpm": 128, "energia": 0.8, "camelot": "8A", "tono_conf": 0.9, "version": 9},
               "yt:MIAMIAMIA01": {"bpm": 125, "energia": 0.7, "camelot": "8A", "tono_conf": 0.9, "version": 9}}
    c = F.ControlFiesta(ctx, api=base.api(), en_fondo=en_el_acto, ritmos=lambda: medidos)
    return ctx, base, c


def test_aprobar_rechazar_y_aprobar_todos(montaje_dj):
    ctx, base, c = montaje_dj
    c.poner_auto(False)
    c.crear("Cumple", 3, aprobar=True)
    assert not c.sin_funciones_dj and base.f["aprobar"] is True
    base.pendientes = [cancion(1, estado="pendiente"), cancion(2, estado="pendiente"), cancion(3, estado="pendiente")]
    c.refrescar()
    assert ("ver_anfitrion",) in base.llamadas
    assert len(c.fiesta["pendientes"]) == 3
    c.decidir(1, True)
    c.decidir(2, False)
    assert [x["id"] for x in c.fiesta["cola"]] == [1] and base.rechazadas[0]["id"] == 2
    c.aprobar_todos()
    assert c.fiesta["pendientes"] == [] and len(c.fiesta["cola"]) == 2
    antes = base.f["caduca"]
    c.alargar()
    assert base.f["caduca"] == antes + 12 * 3600000


def test_orden_de_dj_con_los_ritmos_de_esta_pc(montaje_dj):
    ctx, base, c = montaje_dj
    c.poner_auto(False)
    c.crear("", 0)
    ctx.reproductor.actual = {"video_id": "MIAMIAMIA01", "clave": "yt:MIAMIAMIA01", "titulo": "Mía", "duracion": 200}
    ctx.reproductor.estado = "sonando"
    base.cola = [cancion(1), cancion(2, 1, bpm=90, energia=0.3, camelot="3B", tono_conf=0.8),
                 cancion(3, 0, bpm=126, energia=0.7, camelot="9A", tono_conf=0.9)]
    c.refrescar()
    c.ajustar(orden_dj=True)
    assert c._orden_pendiente.isActive()
    c._mandar_orden_calculado()
    esperado = D.orden([(1, 0, R(128, 0.8, "8A", 0.9)), (2, 1, R(90, 0.3, "3B", 0.8)), (3, 0, R(126, 0.7, "9A", 0.9))],
                       R(125, 0.7, "8A", 0.9))
    assert [x for x in base.llamadas if x[0] == "orden"][-1][1] == esperado
    assert [x["id"] for x in c.fiesta["cola"]] == esperado == [1, 3, 2]   # la lenta, al final aunque tenga un voto
    # ya está en orden: no se vuelve a mandar
    c._orden_pendiente.stop()
    c.refrescar()
    assert not c._orden_pendiente.isActive()
    # «tomar» respeta el orden de DJ
    assert base.tomar(c.codigo, c.clave)["id"] == esperado[0]


def test_servidor_sin_fiesta_dj_sigue_como_antes(app, monkeypatch):
    monkeypatch.setattr(F.ControlFiesta, "_abrir_canal", lambda self: None)
    base = BaseFalsa()
    api = base.api()

    def sin(*_a):
        raise F.ErrorFiesta("La fiesta todavía no está activa en el servidor de Caudal.")
    api.update(ver_anfitrion=sin, ajustes=sin)
    c = F.ControlFiesta(Ctx(), api=api, en_fondo=en_el_acto)
    errores = []
    c.error.connect(errores.append)
    c.crear("", 0)
    assert c.sin_funciones_dj and c.fiesta["codigo"] == "ABC234"
    base.cola = [cancion(1)]
    c.poner_auto(False)
    c.refrescar()
    assert c.fiesta["cola"][0]["id"] == 1
    c.ajustar(aprobar=True)
    assert "todavía no está activo" in errores[-1]


def test_pantalla_del_anfitrion_con_pedidos(montaje_dj, app):
    from descargador.ui.paginas.fiesta import PaginaFiesta
    ctx, base, c = montaje_dj
    p = PaginaFiesta(ctx, control=c)
    assert p.cr_orden.isChecked() and not p.cr_aprobar.isChecked()
    p.cr_aprobar.setChecked(True)
    p.campo_nombre.setText("Cumple")
    c.poner_auto(False)
    p.bt_crear.click()
    assert base.f["aprobar"] is True and base.f["orden_dj"] is True
    assert p.ch_aprobar.isChecked() and p.ch_orden.isChecked() and not p.ch_orden.isHidden()
    base.pendientes = [cancion(1, estado="pendiente", bpm=124, energia=0.8, camelot="8A", tono_conf=0.9),
                       cancion(2, estado="pendiente")]
    c.refrescar()
    textos = [w.text() for w in vivos(p, QLabel)]
    assert "Pedidos por aprobar (2)" in textos
    assert "128 BPM · 8A · energía alta" in textos      # lo que midió esta PC manda sobre lo que mandó el invitado
    assert "Aprobar todos" in [b.text() for b in vivos(p, QPushButton)]
    [b for b in vivos(p, QPushButton) if b.text() == "Aprobar"][0].click()
    assert [x["id"] for x in base.cola] == [1]
    [b for b in vivos(p, QPushButton) if b.text() == "Rechazar"][0].click()
    assert base.rechazadas[0]["id"] == 2
    assert "orden de DJ" in p.et_siguientes.text()
    # apagar «aprobar» desde la pantalla
    p.ch_aprobar.setChecked(False)
    assert base.f["aprobar"] is False
    # le queda menos de 2 horas: aviso con «Alargar 12 h»
    assert not p.aviso_caduca.isHidden()
    antes = base.f["caduca"]
    p.bt_alargar.click()
    assert base.f["caduca"] == antes + 12 * 3600000
    assert p.aviso_caduca.isHidden()
    p.deleteLater()


# ================================================================ invitado en la PC

class AmigoFalso:
    def __init__(self):
        self.version = 1
        self.cola = [cancion(50, 1, nombre="Beto")]
        self.mios = []
        self.llamadas = []

    def _f(self):
        self.version += 1
        return F.leer_fiesta({"codigo": "ABC234", "nombre": "Cumple de Lu", "abierta": True, "limite": 2,
                              "version": self.version, "invitados": 3, "aprobar": True, "orden_dj": True,
                              "cola": self.cola, "mis_pedidos": self.mios, "mias": len(self.mios)})

    def entrar(self, codigo, token, nombre):
        self.llamadas.append(("entrar", codigo, nombre))
        if codigo != "ABC234":
            raise F.ErrorFiesta("Esa fiesta no existe. Revisa el código.")
        return self._f()

    def ver(self, codigo, token):
        return self._f()

    def pedir(self, codigo, token, pista, nombre, an):
        self.llamadas.append(("pedir", pista["video_id"], an))
        self.mios.append(cancion(len(self.mios) + 60, video_id=pista["video_id"], estado="pendiente"))
        return self._f()

    def votar(self, codigo, token, cid, voto):
        c = next(c for c in self.cola if c["id"] == cid)
        c["vote"] = voto
        c["votos"] += 1 if voto else -1
        return self._f()

    def api(self):
        return {"entrar": self.entrar, "ver": self.ver, "pedir": self.pedir, "votar": self.votar}


def test_pantalla_del_invitado(app):
    from descargador.ui.paginas.fiesta_invitado import PaginaFiestaInvitado
    amigo = AmigoFalso()
    ctx = Ctx()
    p = PaginaFiestaInvitado(ctx, api=amigo.api(), en_fondo=en_el_acto, token="t" * 32, tiempo_real=False,
                             buscar=lambda q: [{"video_id": "AAAAAAAAAAA", "titulo": f"Resultado {q}", "artista": "X"},
                                               {"video_id": "vid00000050", "titulo": "La de Beto"}],
                             mi_musica=lambda: [{"video_id": "MMMMMMMMMMM", "titulo": "Mi favorita"}])
    p.campo_codigo.setText("AB")
    p.entrar()
    assert "6 letras" in p.et_error.text()
    p.campo_codigo.setText("XYZ789")
    p.entrar()
    assert p.et_error.text() == "Esa fiesta no existe. Revisa el código."
    p.campo_codigo.setText("abc 234")
    p.campo_nombre.setText("Lu")
    p.entrar()
    assert p.pilas.currentIndex() == 1 and amigo.llamadas[-1] == ("entrar", "ABC234", "Lu")
    assert p.et_quedan.text() == "Te quedan 2 canciones por pedir." and not p.et_aprobar.isHidden()
    p.buscar("hola")
    botones = {b.text(): b for b in vivos(p, QPushButton)}
    assert "Ya está" in botones                         # la de Beto ya está en la cola
    botones["Pedir"].click()
    assert amigo.llamadas[-1][0] == "pedir" and amigo.llamadas[-1][1] == "AAAAAAAAAAA"
    assert p.et_quedan.text() == "Te queda 1 canción por pedir."
    textos = [w.text() for w in vivos(p, QLabel)]
    assert "Esperando que el anfitrión la apruebe" in textos and "Siguientes (ordenadas por el DJ)" in textos
    [b for b in vivos(p, QPushButton) if b.toolTip() == "Votar"][0].click()
    assert amigo.cola[0]["votos"] == 2
    assert any(b.toolTip() == "Quitar mi voto" for b in vivos(p, QPushButton))
    p.cargar_mi_musica()
    assert "Mi favorita" in [w.text() for w in vivos(p, QLabel)]
    p.salir()
    assert p.pilas.currentIndex() == 0
    p.deleteLater()


def test_desde_crear_se_abre_unirse(montaje_dj, app, monkeypatch):
    from descargador.ui.paginas import fiesta_invitado as FI
    from descargador.ui.paginas.fiesta import PaginaFiesta
    ctx, _base, c = montaje_dj
    abiertas = []
    monkeypatch.setattr(FI, "abrir_ventana", lambda ctx, padre=None: abiertas.append(ctx))
    p = PaginaFiesta(ctx, control=c)
    p.bt_unirme.click()
    assert abiertas == [ctx]
    assert isinstance(p.cr_aprobar, QCheckBox)
    p.deleteLater()
