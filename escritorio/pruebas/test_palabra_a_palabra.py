# -*- coding: utf-8 -*-
"""Letra palabra a palabra con el reconocedor local (sincronia_tareas + ui/sincronia_auto) y «Mis palabras».

Lo oído se simula (no se baja el modelo ni suena nada)."""

import os

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from descargador import ayudante, palabras_letra, sincronia_tareas as st  # noqa: E402
from descargador.palabras_aprendidas import PalabrasAprendidas, nombre_idioma  # noqa: E402

LETRA = [
    (12000, "Sí sabes que ya llevo un rato mirándote"),
    (16000, "Tengo que bailar contigo hoy"),
    (20000, "Vi que tu mirada ya estaba llamándome"),
    (24000, "Muéstrame el camino que yo voy"),
    (28000, "Tú eres el imán y yo soy el metal"),
]


def oidas(letra, corrimiento=0.0, paso=0.35):
    """(desde_s, hasta_s, palabra) de cada palabra cantada."""
    salida = []
    for ms, texto in letra:
        for j, w in enumerate(texto.split()):
            a = ms / 1000 + corrimiento + j * paso
            salida.append((a, a + paso * 0.8, w))
    return salida


# ------------------------------------------------------------------ tareas puras

def test_palabras_de_oidas_da_un_tiempo_por_palabra():
    r = st.palabras_de_oidas(LETRA, oidas(LETRA))
    assert [ms for ms, _t in r["lineas"]] == [ms for ms, _t in LETRA]
    for (ms, texto), pal in zip(LETRA, r["palabras"]):
        assert len(pal) == len(texto.split())
        assert pal[0][0] < 60                                  # la primera, al empezar el verso
        assert all(a < b for a, b in pal)
    assert abs(r["palabras"][1][2][0] - 700) < 60              # «bailar»: 2 × 0,35 s después


def test_palabras_de_oidas_corrige_la_letra_corrida():
    r = st.palabras_de_oidas(LETRA, oidas(LETRA, corrimiento=1.5))
    assert abs(r["corrimiento_ms"] - 1500) < 120
    assert abs(r["lineas"][0][0] - 13500) < 120


def test_palabras_de_oidas_otra_cancion_no_da_nada():
    otra = [(1.0 + i * 0.4, 1.3 + i * 0.4, w) for i, w in enumerate("hello darkness my old friend i come".split())]
    assert st.palabras_de_oidas(LETRA, otra) == {}
    assert st.palabras_de_oidas(LETRA, []) == {}


def test_texto_sin_tiempos_recibe_versos_y_palabras():
    larga = LETRA + [(32000, "Me voy acercando y voy armando el plan"),
                     (36000, "Solo con pensarlo se acelera el pulso")]
    versos = [t for _ms, t in larga]
    r = st.tiempos_y_palabras(versos, oidas(larga), 60)
    assert len(r["lineas"]) == len(versos)
    assert abs(r["lineas"][2][0] - 20000) < 400
    assert len(r["palabras"]) == len(versos) and all(p for p in r["palabras"])


def test_transcripcion_con_palabras():
    segs = []
    for k in range(12):
        t0 = 10 + k * 4
        ws = [(t0 + j * 0.4, t0 + j * 0.4 + 0.3, w) for j, w in enumerate(f"verso numero {k} que se canta aqui".split())]
        segs.append({"desde": t0, "texto": " ".join(w for *_x, w in ws), "palabras": ws,
                     "logprob": -0.2, "sin_voz": 0.1, "compresion": 1.3})
    r = st.lineas_de_segmentos({"segmentos": segs, "idioma_prob": 0.9})
    assert len(r["lineas"]) == 12 and len(r["palabras"]) == 12
    assert r["palabras"][0][1] == [400, 700]                   # relativas al verso, en ms


def test_tarea_palabras_por_el_ayudante(monkeypatch):
    monkeypatch.setattr(st.sincronia_letra, "escuchar_palabras", lambda *a, **k: oidas(LETRA))
    r = st.tarea("palabras", {"lineas": [list(x) for x in LETRA], "fuente": {"archivo": "x"}, "duracion": 60})
    assert len(r["palabras"]) == len(LETRA)


def test_cancelar_solo_la_tarea_que_toca(monkeypatch):
    class Proc:
        muerto = False

        def kill(self):
            self.muerto = True
    p = Proc()
    monkeypatch.setattr(ayudante, "_proc", p)
    monkeypatch.setattr(ayudante, "_tarea", "verificar")
    monkeypatch.setattr(ayudante, "_cancelada", False)
    assert not ayudante.cancelar("palabras") and not p.muerto
    monkeypatch.setattr(ayudante, "_tarea", "palabras")
    assert ayudante.cancelar("palabras") and p.muerto


# ------------------------------------------------------------------ el coordinador (sin escuchar de verdad)

class _Ajustes(dict):
    def __getitem__(self, k):
        return self.get(k, {"letra_sincronia_auto": True, "letra_auto": {}, "letra_desfases": {},
                            "letra_palabra_a_palabra": True}.get(k))

    def guardar(self):
        pass


class _Reproductor:
    modo = "audio"
    _duracion = 60.0

    def __init__(self, p):
        self.actual = p

    def fuente_sonando(self):
        return self.modo, {"archivo": "c:/x.m4a"}


class _Ctx:
    def __init__(self, p):
        self.ajustes = _Ajustes()
        self.reproductor = _Reproductor(p)

    def avisar(self, _t):
        pass


def _esperar(cond, ms=4000):
    import time
    from PySide6.QtCore import QCoreApplication
    fin = time.monotonic() + ms / 1000
    while time.monotonic() < fin and not cond():
        QCoreApplication.processEvents()
        time.sleep(0.01)
    return cond()


def _coordinador(monkeypatch, p, oido):
    from PySide6.QtWidgets import QApplication
    QApplication.instance() or QApplication([])
    from descargador.ui import sincronia_auto as sa
    llamadas = []

    def escuchar(*a, **k):
        llamadas.append(a)
        return oido
    monkeypatch.setattr(sa.sincronia_letra, "disponible", lambda: True)
    monkeypatch.setattr(st.sincronia_letra, "escuchar_palabras", escuchar)
    monkeypatch.setattr(sa.ayudante, "disponible", lambda: False)
    guardadas = []
    monkeypatch.setattr(sa.letras_cache, "guardar", lambda pista, d: guardadas.append(d))
    s = sa.SincroniaAuto(_Ctx(p))
    llegados = []
    s.listo.connect(lambda c, r: llegados.append(r))
    return s, llamadas, llegados, guardadas


def test_coordinador_pone_palabras_una_vez_y_las_guarda(monkeypatch):
    p = {"video_id": "pal1", "titulo": "Despacito"}
    s, llamadas, llegados, guardadas = _coordinador(monkeypatch, p, oidas(LETRA))
    datos = {"sincronizada": True, "lineas": LETRA, "fuente": "LRCLIB"}
    assert s.pedir_palabras(p, datos)
    assert s.trabajo(p) == "Sincronizando palabra a palabra…"
    s.pedir_palabras(p, datos)                                  # dos vistas: una sola escucha
    assert _esperar(lambda: llegados)
    assert len(llamadas) == 1 and s.trabajo(p) == ""
    r = llegados[0]
    assert r["accion"] == "letra" and r["datos"]["escuchada"]
    assert palabras_letra.tiene_palabras(r["datos"])
    assert guardadas and palabras_letra.tiene_palabras(guardadas[0])
    # lo que ya tiene palabras no se vuelve a escuchar
    assert not s.pedir_palabras(p, r["datos"])


def test_coordinador_si_no_cuadra_no_insiste(monkeypatch):
    p = {"video_id": "pal2"}
    ruido = [(1.0 + i, 1.5 + i, "la") for i in range(20)]
    s, _ll, llegados, guardadas = _coordinador(monkeypatch, p, ruido)
    assert s.pedir_palabras(p, {"sincronizada": True, "lineas": LETRA})
    assert _esperar(lambda: llegados)
    assert llegados[0]["accion"] == "palabras_nada"
    assert guardadas[0]["palabras_nada"]
    assert not s.pedir_palabras(p, guardadas[0])


def test_coordinador_apagado_o_sin_tiempos(monkeypatch):
    p = {"video_id": "pal3"}
    s, llamadas, _l, _g = _coordinador(monkeypatch, p, oidas(LETRA))
    assert not s.pedir_palabras(p, {"sincronizada": False, "texto": "hola"})
    s.ctx.ajustes["letra_palabra_a_palabra"] = False
    assert not s.pedir_palabras(p, {"sincronizada": True, "lineas": LETRA})
    assert not llamadas


# ------------------------------------------------------------------ Mis palabras

def test_mis_palabras_guarda_por_idioma_sin_repetir(tmp_path):
    ruta = tmp_path / "palabras.json"
    a = PalabrasAprendidas(ruta)
    avisos = []
    a.suscribir(lambda: avisos.append(1))
    a.guardar("사랑", "ko", "sarang", "amor", "Canción", "Artista")
    a.guardar("君", "ja", "kimi", "tú")
    a.guardar("사랑", "ko", "sarang", "el amor")                 # la misma: se actualiza
    assert [x["palabra"] for x in a.todas("ko")] == ["사랑"]
    assert a.todas("ko")[0]["significado"] == "el amor"
    assert sorted(a.idiomas()) == [("ja", 1), ("ko", 1)]
    assert a.esta("사랑", "ko") and not a.esta("사랑", "ja")
    a.repasada("사랑", "ko", True)
    # en disco y legible por otra instancia (lo mismo que el teléfono)
    b = PalabrasAprendidas(ruta)
    x = b.todas("ko")[0]
    assert x["repasos"] == 1 and x["sabida"] is True
    assert b.quitar("君", "ja") and not b.quitar("君", "ja")
    assert len(avisos) == 4
    assert nombre_idioma("ko") == "Coreano" and nombre_idioma("zh-CN") == "Chino" and nombre_idioma("") == "Otro idioma"


def test_mis_palabras_archivo_roto(tmp_path):
    ruta = tmp_path / "p.json"
    ruta.write_text("{roto", encoding="utf-8")
    a = PalabrasAprendidas(ruta)
    assert a.todas() == []
    a.guardar("love", "en", "", "amor")
    assert PalabrasAprendidas(ruta).todas()[0]["palabra"] == "love"
