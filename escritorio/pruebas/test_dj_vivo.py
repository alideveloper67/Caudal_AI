# -*- coding: utf-8 -*-
"""El DJ del reproductor (dj_vivo.py) con motores falsos: sin mpv, sin red, sin ventanas.

Recorre una unión entera (planear → preparar en pausa → arrancar enganchada → mezclar → volver a su
tempo) y lo que puede hacer el usuario a mitad: saltar, mover la barra, pausar, cambiar la cola. Y
que, si algo no está a tiempo, se cae al fundido de siempre."""

import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from test_transicion_dj import cancion  # noqa: E402


@pytest.fixture(autouse=True)
def datos_aislados(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    yield tmp_path


@pytest.fixture(scope="module")
def app():
    from PySide6.QtWidgets import QApplication
    return QApplication.instance() or QApplication([])


class MotorFalso:
    es_video = False

    def __init__(self, nombre):
        self.nombre = nombre
        self.volumen = None
        self.cargas = []
        self.filtros = []
        self.comandos = []
        self._vel = 1.0
        self.velocidades = []
        self.pausado = False
        self.parado = False
        self.pos = 0.0
        self.fuente = None

    def __repr__(self):
        return f"<motor {self.nombre}>"

    def fijar_volumen(self, v):
        self.volumen = v

    def fijar_velocidad(self, v):
        self._vel = float(v)
        self.velocidades.append(float(v))

    @property
    def velocidad(self):
        return self._vel

    def fijar_filtros(self, af):
        self.filtros.append(af)

    def comando_filtro(self, etiqueta, comando, valor, objetivo):
        self.comandos.append((etiqueta, comando, str(valor), objetivo))

    def cargar(self, fuente, inicio=0.0, pausado=False):
        self.cargas.append((fuente, inicio, pausado))
        self.fuente = fuente
        self.pausado = bool(pausado)
        self.parado = False
        self.pos = float(inicio)

    def detener(self):
        self.parado = True

    def pausar(self, si=True):
        self.pausado = bool(si)

    def en_pausa(self):
        return self.pausado

    def posicion_actual(self, tope=0.5):
        return self.pos

    def buscar(self, s):
        self.pos = float(s)


def _pista(n, tmp_path):
    f = tmp_path / f"{n}.opus"
    f.write_bytes(b"x")
    return {"tipo": "pista", "clave": f"yt:vid{n:08d}", "video_id": f"vid{n:08d}", "titulo": f"Canción {n}",
            "artista": "Artista", "duracion": 200, "miniatura": "", "archivo": str(f)}


def _reproductor(app, monkeypatch, tmp_path, analisis, en_vivo=True):
    """Reproductor con dos motores falsos y una canción por análisis (None = sin analizar)."""
    from descargador import mpv_carga
    monkeypatch.setattr(mpv_carga, "modulo", lambda: None)
    from descargador import mezcla_dj
    from descargador.coleccion import Coleccion
    from descargador.config import Ajustes
    from descargador.reproduccion import Reproductor
    a = Ajustes()
    a["sponsorblock"] = False
    a["autoplay"] = False
    a["crossfade"] = 0
    a["dj_en_vivo"] = en_vivo
    r = Reproductor(a, Coleccion())
    r.disponible = True
    r.audio = [MotorFalso("0"), MotorFalso("1")]
    r.activo = 0
    r.volumen = 80
    pistas = [_pista(i + 1, tmp_path) for i in range(len(analisis))]
    tabla = {mezcla_dj._clave_de(p): an for p, an in zip(pistas, analisis) if an}
    monkeypatch.setattr(r, "_analisis_de", lambda p: tabla.get(mezcla_dj._clave_de(p or {})))
    r.secuencia, r.original = list(pistas), list(pistas)
    r.pos, r.actual = 0, pistas[0]
    r._duracion = float(analisis[0]["duracion"]) if analisis[0] else 200.0
    r.estado = "sonando"
    return r, pistas


def _hasta(r, m, desde, hasta, paso=0.1):
    """Avanza la posición de `m` y se la cuenta al reproductor, como haría mpv."""
    n = max(1, int(round((hasta - desde) / paso)))
    for i in range(n + 1):
        t = desde + (hasta - desde) * i / n
        m.pos = t
        r._al_posicion(m, t)


def _tres(app, monkeypatch, tmp_path, **kw):
    ans = [cancion(124.0, uno=0.37, compases=64, intro=8, outro=16),
           cancion(127.0, uno=0.55, compases=64, intro=8, outro=16),
           cancion(126.0, uno=0.6, compases=64, intro=8, outro=16)]
    return (*_reproductor(app, monkeypatch, tmp_path, ans, **kw), ans)


# ================================================================ la unión entera

def test_union_entera_preparar_arrancar_mezclar_y_volver(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path)
    A, B = r.audio
    dj = r.dj
    # el bloque DJ va en la cadena de lo que suena desde que se abre (neutro)
    assert "@dj:" in r.cadena_para(pistas[0])
    r._poner_af(A, r.cadena_para(pistas[0]))
    _hasta(r, A, 60.0, 60.0)
    p = dj.plan
    assert p is not None and p.tipo == "graves" and p.estira
    assert p.f == pytest.approx(124.0 / 127.0, abs=1e-6)
    # unos segundos antes: B se abre EN PAUSA en su punto, con su bloque y el estirador
    _hasta(r, A, 60.0, p.tA_preparar + 0.05)
    assert dj.fase == "preparando" and dj.pista_b is pistas[1]
    fuente, inicio, pausado = B.cargas[-1]
    assert pausado and inicio == pytest.approx(p.tB_lead, abs=1e-6)
    assert "@dj:" in B.filtros[-1] and "rubberband" in B.filtros[-1]
    assert B.velocidad == pytest.approx(p.velocidad_b(p.tA_lead, 1.0))
    # A recibe sus ganancias por af-command (valen 1 hasta la mezcla)
    assert any(c[3] == "volume@v" for c in A.comandos) and r._fundido is None
    # llega el compás de antes: B arranca, la que suena ya es B
    _hasta(r, A, p.tA_preparar + 0.1, p.tA_lead + 0.01)
    assert dj.fase == "mezclando" and not B.pausado
    assert r.actual is pistas[1] and r.activo == 1 and r._fundido["fino"]
    # el enganche: B donde debe → sin saltos; B 60 ms adelantada mientras no se oye → salta
    A.pos = p.tA_lead + 0.3
    B.pos = p.destino_b(A.pos)
    dj._paso()
    assert dj.enganche.saltos == 0
    dj.enganche.quieto_hasta = 0.0
    B.pos = p.destino_b(A.pos) + 0.09
    dj._paso()
    dj._paso()
    assert dj.enganche.saltos == 1 and B.pos == pytest.approx(p.destino_b(A.pos + 0.06), abs=0.01)
    # en plena mezcla: pausar lleva a las dos
    r.pausar()
    assert A.pausado and B.pausado
    r.reanudar()
    assert not A.pausado and not B.pausado
    # se acaba: A se para, B queda neutra y empieza a volver a su tempo
    A.pos = p.fin_sale + 0.01
    B.pos = p.destino_b(p.fin_sale)
    dj._paso()
    assert A.parado and r._fundido is None and dj.fase == "volviendo"
    neutras = [c for c in B.comandos if c[1] == "volume"][-3:]
    assert {(c[3], c[2]) for c in neutras} == {("volume@v", "1"), ("volume@lo", "1"), ("volume@envio", "0")}
    v = dj._vuelta
    medio = (v["desde"][0] + v["hasta"]) / 2
    B.pos = medio
    dj._paso()
    assert p.f < B.velocidad < 1.0
    B.pos = v["hasta"] + 0.01
    dj._paso()
    assert B.velocidad == pytest.approx(r.velocidad) and dj.fase is None


def test_la_vuelta_se_acorta_si_la_siguiente_mezcla_llega_antes(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path)
    A, B = r.audio
    dj = r.dj
    _hasta(r, A, 60.0, 60.0)
    p = dj.plan
    _hasta(r, A, 60.0, p.tA_lead + 0.01)
    A.pos, B.pos = p.fin_sale + 0.01, p.destino_b(p.fin_sale)
    dj._paso()
    assert dj.fase == "volviendo"
    hasta = dj._vuelta["hasta"]
    # la siguiente mezcla (B → C) se planea mientras vuelve: si llega antes, la vuelta acaba antes
    dj._acortar_vuelta(B.pos + 2.0, B.pos + 4.0)
    assert dj._vuelta["hasta"] == pytest.approx(B.pos + 4.0) and dj._vuelta["hasta"] < hasta
    dj._acortar_vuelta(B.pos, B.pos + 0.5)            # ya no da tiempo: se acaba ahora
    assert dj.fase is None and B.velocidad == pytest.approx(r.velocidad)


# ================================================================ lo que hace el usuario

def test_cambiar_la_cola_mientras_se_prepara_rehace_el_plan(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path)
    A, B = r.audio
    dj = r.dj
    _hasta(r, A, 60.0, 60.0)
    _hasta(r, A, 60.0, dj.plan.tA_preparar + 0.05)
    assert dj.fase == "preparando" and dj.pista_b is pistas[1]
    r.mover_en_secuencia(2, 1)                        # la tercera pasa delante
    assert dj.fase is None and B.parado               # lo preparado se suelta al momento
    _hasta(r, A, A.pos + 0.1, A.pos + 2.0)            # (se prepara como pronto 1,5 s después de planear)
    assert dj.fase == "preparando" and dj.pista_b is pistas[2]
    assert dj.plan.f == pytest.approx(124.0 / 126.0, abs=1e-6)


def test_saltar_o_mover_la_barra_deshace_la_mezcla(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path)
    A, B = r.audio
    dj = r.dj
    _hasta(r, A, 60.0, 60.0)
    p = dj.plan
    _hasta(r, A, 60.0, p.tA_lead + 0.01)
    assert dj.fase == "mezclando"
    r.buscar(30.0)                                    # mover la barra en plena mezcla
    assert dj.fase is None and r._fundido is None and A.parado
    assert B.velocidad == pytest.approx(r.velocidad)


def test_sin_analisis_a_tiempo_se_cae_al_fundido_de_siempre(app, monkeypatch, tmp_path):
    ans = [cancion(124.0, uno=0.37, compases=64), None]
    r, pistas = _reproductor(app, monkeypatch, tmp_path, ans)
    A, B = r.audio
    r._duracion = float(ans[0]["duracion"])
    _hasta(r, A, r._duracion - 20.0, r._duracion - 1.0, paso=0.25)
    assert r.dj.fase is None
    f = r._fundido
    assert f is not None and not f.get("fino")         # el fundido de siempre (8 s, del DJ en vivo)


def test_sin_dj_en_vivo_ni_mezcla_no_hace_nada(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path, en_vivo=False)
    A, _B = r.audio
    assert "@dj:" not in (r.cadena_para(pistas[0]) or "")
    _hasta(r, A, 60.0, 61.0)
    assert r.dj.plan is None and r.dj.fase is None


def test_encender_el_dj_en_vivo_se_guarda_y_avisa(app, monkeypatch, tmp_path):
    r, pistas, ans = _tres(app, monkeypatch, tmp_path, en_vivo=False)
    avisos = []
    r.dj.aviso.connect(avisos.append)
    r.modo = "audio"
    r.dj.fijar_en_vivo(True)
    assert r.ajustes["dj_en_vivo"] is True and avisos and "DJ en vivo" in avisos[-1]
    r.dj.fijar_en_vivo(False)
    assert r.ajustes["dj_en_vivo"] is False


def test_ordenar_la_cola_como_dj_respeta_lo_fijado(app, monkeypatch, tmp_path):
    ans = [cancion(124.0), cancion(140.0, camelot="3B"), cancion(126.0), cancion(125.0), cancion(124.5)]
    r, pistas = _reproductor(app, monkeypatch, tmp_path, ans)
    fijada = pistas[4]
    r.secuencia = r.secuencia[:4]                      # la fijada va en «próximas», no en la secuencia
    r.proximas = [fijada]                              # «reproducir después»: la elige el usuario
    r.dj.ordenar_cola()
    assert r.proximas == [fijada]                      # lo fijado no se toca
    resto = r.secuencia[r.pos + 1:]
    # tras la fijada (124,5) va lo que mejor encaja: 125, luego 126; la de 140 y otro tono, al final
    assert [p["titulo"] for p in resto] == [pistas[3]["titulo"], pistas[2]["titulo"], pistas[1]["titulo"]]
