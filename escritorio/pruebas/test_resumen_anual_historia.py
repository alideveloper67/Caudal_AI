# -*- coding: utf-8 -*-
"""«Tu año en Caudal» como historia: tipos de oyente, el año mes a mes, las estaciones (sur y norte), los
capítulos de todos y los de donadores, las tarjetas (1080×1920 y 1080×1080), el video de verdad con ffmpeg,
«El año de Caudal» (que se esconde si la nube no lo tiene) y la historia en pantalla."""

import json
import os
import subprocess
import sys
from datetime import datetime, timedelta

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", "C:/Windows/Fonts")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QPointF, Qt  # noqa: E402
from PySide6.QtGui import QImage  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

from descargador import premium as P  # noqa: E402
from descargador import resumen_anual as RA  # noqa: E402
from descargador import resumen_comunidad as RC  # noqa: E402
from test_premium import CtxFalso, SesionFalsa, esperar  # noqa: E402

BIN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin")


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def datos_aislados(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    from descargador import config
    monkeypatch.setitem(config.PERFIL, "carpeta", "")
    monkeypatch.setattr(RC, "_archivo", lambda: tmp_path / "resumen_comunidad.json")
    yield tmp_path


def _e(clave, titulo, artista, fecha, dur=200, miniatura=""):
    pista = {"clave": clave, "titulo": titulo, "artista": artista, "duracion": dur,
             "artistas": [{"nombre": artista, "id": artista}], "miniatura": miniatura}
    return {"pista": pista, "fecha": fecha, "contexto": None}


def _crudo(**kw):
    base = {"escuchas": 100, "canciones_distintas": 60, "artistas_distintos": 10, "escuchas_artista_top": 15,
            "escuchas_noche": 10, "escuchas_manana": 10, "artistas_nuevos": 1, "hubo_antes": True,
            "dias_con_musica": 20, "dias_span": 100, "clasificadas": 0, "animo_triste": 0, "animo_fiesta": 0,
            "animo_romantica": 0}
    base.update(kw)
    return base


def _anio_rico(n=420, semilla=0):
    """Un año variado y determinista: muchas canciones, artistas, horas y meses."""
    h = []
    arts = [f"Artista {k}" for k in range(18)]
    titulos = ["Lloro por ti", "Fiesta total", "Mi amor", "Camino", "Luz", "Río", "Sol", "Viento"]
    for i in range(n):
        a = arts[(i * 7 + semilla) % (6 if i % 3 else 18)]
        t = titulos[(i * 5) % len(titulos)]
        f = datetime(2026, 1, 2, 8) + timedelta(days=(i * 37) % 330, hours=(i * 5) % 15)
        h.append(_e(f"yt:{a[-2:]}{t[:3]}", t, a, f, 210, ""))
    h.append(_e("yt:viejo", "Vieja", "Artista 0", datetime(2025, 3, 3, 10)))
    return h


# ------------------------------------------------------------------ tipos de oyente

@pytest.mark.parametrize("clave,crudo", [
    ("explorador", _crudo(artistas_distintos=40, artistas_nuevos=30)),
    ("fiel", _crudo(escuchas_artista_top=45)),
    ("en_bucle", _crudo(canciones_distintas=12)),
    ("nocturno", _crudo(escuchas_noche=55)),
    ("madrugador", _crudo(escuchas_manana=48)),
    ("constante", _crudo(dias_con_musica=95, dias_span=100)),
    ("sentimental", _crudo(clasificadas=40, animo_triste=20, animo_romantica=12, animo_fiesta=8)),
    ("fiestero", _crudo(clasificadas=40, animo_fiesta=28, animo_triste=6, animo_romantica=6)),
    ("ecletico", _crudo()),
])
def test_cada_tipo_de_oyente_sale_con_sus_reglas(clave, crudo):
    t = RA.tipo_de_oyente(crudo, "Artista X")
    assert t["clave"] == clave
    assert t["nombre"] == RA.TIPOS_POR_CLAVE[clave][1] and t["descripcion"]
    assert 1 <= len(t["senales"]) <= 3


def test_hay_ocho_tipos_mas_el_de_siempre_y_el_orden_desempata():
    assert len(RA.TIPOS) == 8 and RA.TIPO_POR_DEFECTO[0] == "ecletico"
    # noche y mañana empatan en puntaje: gana el que está antes en la lista (nocturno)
    t = RA.tipo_de_oyente(_crudo(escuchas_noche=50, escuchas_manana=50))
    assert t["clave"] == "nocturno"


def test_sin_historial_previo_explorador_mira_la_variedad():
    # primer año en Caudal: no se sabe qué es nuevo, cuenta la variedad (artistas / escuchas)
    t = RA.tipo_de_oyente(_crudo(hubo_antes=False, artistas_distintos=40, escuchas=100))
    assert t["clave"] == "explorador" and "40 artistas distintos" in t["senales"]
    assert RA.senales_de(_crudo(hubo_antes=False))["descubrimiento"] is None


def test_animo_con_pocas_canciones_que_lo_digan_no_decide():
    t = RA.tipo_de_oyente(_crudo(clasificadas=6, animo_fiesta=6))
    assert t["clave"] == "ecletico"


def test_senales_legibles_y_redondeo_igual_que_en_el_telefono():
    t = RA.tipo_de_oyente(_crudo(escuchas_noche=55, escuchas=100))
    assert t["senales"][0] == "55 % de noche"
    assert RA._pct(0.125) == 13 and RA._pct(0.005) == 1 and RA._decimal(1.25) == "1,3"


def test_tipo_de_punta_a_punta_con_un_oyente_de_noche():
    h = [_e(f"yt:n{i}", f"Tema {i % 9}", f"Art {i % 7}", datetime(2026, 2, 1 + i % 25, 23, i % 50))
         for i in range(60)]
    r = RA.calcular(h, 2026, datetime(2026, 12, 2))
    assert r["tipo"]["clave"] == "nocturno" and r["tipo"]["senales"][0] == "100 % de noche"


# ------------------------------------------------------------------ mes a mes

def test_el_ano_mes_a_mes_en_minutos():
    h = ([_e("yt:a", "A", "X", datetime(2026, 1, 5, 10), 600)] * 3
         + [_e("yt:b", "B", "X", datetime(2026, 7, 9, 10), 300)]
         + [_e("yt:c", "C", "X", datetime(2026, 12, 31, 23, 59), 60)])
    r = RA.calcular(h, 2026)
    assert len(r["por_mes"]) == 12
    assert r["por_mes"][0] == 30 and r["por_mes"][6] == 5 and r["por_mes"][11] == 1
    assert sum(r["por_mes"][1:6]) == 0 and r["mes_top"]["nombre"] == "enero" and r["mes_top"]["minutos"] == 30


# ------------------------------------------------------------------ estaciones

@pytest.mark.parametrize("region,hemi", [("PE", "sur"), ("", "sur"), (None, "sur"), ("ar", "sur"), ("CL", "sur"),
                                         ("ES", "norte"), ("US", "norte"), ("MX", "norte"), ("GB", "norte")])
def test_hemisferio_por_pais(region, hemi):
    assert RA.hemisferio(region) == hemi


def test_estaciones_del_sur_y_del_norte():
    assert RA.estacion_del_mes(1, "PE") == ("verano", "Verano")
    assert RA.estacion_del_mes(7, "PE") == ("invierno", "Invierno")
    assert RA.estacion_del_mes(1, "ES") == ("invierno", "Invierno")
    assert RA.estacion_del_mes(7, "ES") == ("verano", "Verano")
    assert RA.estacion_del_mes(10, "AR") == ("primavera", "Primavera")
    h = ([_e("yt:ene", "Enero", "A", datetime(2026, 1, 10, 12))] * 4
         + [_e("yt:jul", "Julio", "B", datetime(2026, 7, 10, 12))] * 3
         + [_e("yt:dic", "Diciembre", "C", datetime(2026, 12, 10, 12))] * 2)
    sur = {e["clave"]: e for e in RA.calcular(h, 2026, region="PE")["estaciones"]}
    norte = {e["clave"]: e for e in RA.calcular(h, 2026, region="ES")["estaciones"]}
    assert sur["verano"]["cancion"]["titulo"] == "Enero" and sur["verano"]["escuchas"] == 6   # dic + ene
    assert sur["invierno"]["cancion"]["titulo"] == "Julio" and "otono" not in sur            # sin escuchas no sale
    assert norte["invierno"]["cancion"]["titulo"] == "Enero" and norte["verano"]["cancion"]["titulo"] == "Julio"
    assert [e["clave"] for e in RA.calcular(h, 2026)["estaciones"]] == ["verano", "invierno"]  # Perú por defecto


# ------------------------------------------------------------------ temporada (igual que en el teléfono)

def test_en_enero_todavia_se_resume_el_ano_que_termino():
    assert RA.anio_del_resumen(datetime(2027, 1, 5)) == 2026 and RA.anio_del_resumen(datetime(2027, 1, 16)) == 2027
    assert RA.es_temporada(datetime(2026, 12, 1)) and RA.es_temporada(datetime(2027, 1, 15))
    assert not RA.es_temporada(datetime(2027, 1, 16)) and not RA.es_temporada(datetime(2026, 7, 4))


# ------------------------------------------------------------------ capítulos

def test_capitulos_de_todos_y_de_donadores():
    r = RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2))
    assert r["hay_datos"]
    todos = RA.capitulos_de(r, donador=False)
    don = RA.capitulos_de(r, donador=True, comunidad=True)
    assert todos[0] == "portada" and todos[-1] == "cierre"
    for c in ("minutos", "meses", "canciones", "artistas", "estaciones", "racha", "tipo"):
        assert c in todos
    assert not set(todos) & set(RA.CAPITULOS_DONADOR)
    assert {"primera", "horas", "descubiertos", "animos", "mezcla"} <= set(don) and "comunidad" in don
    assert "comunidad" not in RA.capitulos_de(r, donador=True, comunidad=False)
    assert set(todos) < set(don) and [c for c in don if c in todos] == todos       # mismo orden
    assert RA.capitulos_de(RA.calcular([], 2026), True) == []
    assert RA.capitulos_video(don) == ["portada", "minutos", "meses", "canciones", "artistas", "tipo", "cierre"]


def test_datos_de_la_edicion_donador():
    h = _anio_rico()
    h += [_e("yt:rep", "Otra vez", "Artista 1", datetime(2026, 6, 14, 15, k)) for k in range(7)]
    r = RA.calcular(h, 2026, datetime(2026, 12, 2))
    assert r["repetida_dia"]["titulo"] == "Otra vez" and r["repetida_dia"]["veces"] == 7
    assert r["repetida_dia"]["texto"] == "14 de junio"
    assert r["primera"]["texto"] == "2 de enero" and r["primera"]["hora"] == "08:00"
    assert len(r["horas_semana"]) == 7 and all(len(f) == 24 for f in r["horas_semana"])
    assert sum(map(sum, r["horas_semana"])) == pytest.approx(r["minutos"], abs=60)
    assert not r["descubiertos"]["primer_anio"] and r["descubiertos"]["total"] == r["artistas_distintos"] - 1
    assert all(a["nombre"] != "Artista 0" for a in r["descubiertos"]["artistas"])   # ya sonaba en 2025
    assert len(r["top_pistas"]) == 25 and len(RA.pistas_para_mezcla(r)) == 25
    assert len(r["top_pistas_veces"]) == 25 and r["top_pistas_veces"] == sorted(r["top_pistas_veces"], reverse=True)
    assert r["animo_evolucion"] and sum(sum(m.values()) for m in r["animos_mes"]) > 8


# ------------------------------------------------------------------ tarjetas

def _no_es_plana(img, paso=40):
    colores = {img.pixelColor(x, y).name() for x in range(0, img.width(), paso) for y in range(0, img.height(), paso)}
    return len(colores) > 10


def test_cada_capitulo_sale_en_historia_y_cuadrada(app):
    from descargador.ui import anio_caudal_pintor as AP
    r = RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2))
    com = {"oyentes": 300, "artistas": [{"nombre": "Artista 1", "oyentes": 40}], "canciones": [],
           "puestos": [{"artista": "Artista 1", "top": 5, "oyentes": 40}]}
    for donador in (False, True):
        pin = AP.PintorAnio(r, donador, "ana", com)
        for cap in RA.capitulos_de(r, donador, True):
            img = AP.crear_tarjeta(pin, cap, "historia")
            assert (img.width(), img.height()) == (1080, 1920) and _no_es_plana(img), cap
            cua = AP.crear_tarjeta(pin, cap, "cuadrada")
            assert (cua.width(), cua.height()) == (1080, 1080) and _no_es_plana(cua), cap
    # a mitad de la entrada (t=0.3) tampoco se rompe nada
    from PySide6.QtGui import QPainter
    lienzo = QImage(360, 640, QImage.Format_RGB32)
    p = QPainter(lienzo)
    for cap in RA.capitulos_de(r, True, True):
        AP.PintorAnio(r, True, "", com).pintar(p, cap, 640, 0.3, 2.0)
    p.end()


def test_el_acabado_dorado_solo_en_donadores(app):
    from descargador.ui import anio_caudal_pintor as AP
    r = RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2))
    don = AP.crear_tarjeta(AP.PintorAnio(r, True), "minutos")
    todos = AP.crear_tarjeta(AP.PintorAnio(r, False), "minutos")
    # el filo dorado pasa por (8, 300) en lógico = (24, 900) a 1080
    c_don, c_todos = don.pixelColor(25, 900), todos.pixelColor(25, 900)
    assert c_don.red() > c_don.blue() + 20 and abs(c_todos.red() - c_todos.blue()) < 25


# ------------------------------------------------------------------ video

def test_plan_del_video():
    from descargador.ui import anio_caudal_pintor as AP
    plan = AP.plan_video(["portada", "minutos", "cierre"], segundos=2.6, fps=30)
    assert [c for c, *_ in plan] == ["portada", "minutos", "cierre"]
    assert all(a + b == 78 for _c, a, b, _f in plan) and plan[0][3] == 0 and plan[1][3] == 9
    total = sum(a + b for _c, a, b, _f in AP.plan_video(RA.CAPITULOS_VIDEO, 2.6, 30)) / 30
    assert 15 <= total <= 30                                   # el video completo dura entre 15 y 30 s


@pytest.mark.skipif(not os.path.exists(os.path.join(BIN, "ffprobe.exe")), reason="sin ffmpeg en bin")
def test_video_de_verdad_1080x1920(app, tmp_path):
    from descargador.ui import anio_caudal_pintor as AP
    r = RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2))
    ruta = str(tmp_path / "anio.mp4")
    pasos = []
    AP.exportar_video(AP.PintorAnio(r, True, "ana"), ["portada", "minutos"], ruta, segundos=0.6, fps=10,
                      avance=pasos.append)
    assert os.path.getsize(ruta) > 1000 and pasos and pasos[-1] == 1.0
    sal = subprocess.run([os.path.join(BIN, "ffprobe.exe"), "-v", "error", "-select_streams", "v:0",
                          "-show_entries", "stream=width,height,codec_name,pix_fmt,nb_frames", "-of", "json", ruta],
                         capture_output=True, text=True, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    s = json.loads(sal.stdout)["streams"][0]
    assert (s["width"], s["height"]) == (1080, 1920) and s["codec_name"] == "h264" and s["pix_fmt"] == "yuv420p"
    assert int(s["nb_frames"]) == 12


@pytest.mark.skipif(not os.path.exists(os.path.join(BIN, "ffmpeg.exe")), reason="sin ffmpeg en bin")
def test_video_cancelado_no_deja_archivo(app, tmp_path):
    from descargador.ui import anio_caudal_pintor as AP
    r = RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2))
    ruta = str(tmp_path / "anio.mp4")
    with pytest.raises(AP.VideoCancelado):
        AP.exportar_video(AP.PintorAnio(r, True), ["portada", "minutos"], ruta, segundos=1, fps=10,
                          cancelado=lambda: True)
    assert not os.path.exists(ruta)


# ------------------------------------------------------------------ «El año de Caudal»

class SesionNube:
    def __init__(self, top=None, puestos=None, falla=None):
        self.top, self.puestos, self.falla = top, puestos, falla
        self.llamadas = []

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        if self.falla and nombre in self.falla:
            raise RuntimeError("Could not find the function public." + nombre)
        return {"resumen_comunidad_top": self.top, "resumen_comunidad_aportar": {"ok": True},
                "resumen_comunidad_mis_puestos": self.puestos, "resumen_comunidad_borrar": True}.get(nombre)


TOP = {"suficiente": True, "oyentes": 250, "artistas": [{"nombre": "Artista 1", "oyentes": 80, "minutos": 9000}],
       "canciones": [{"titulo": "Sol", "artista": "Artista 1", "oyentes": 30, "escuchas": 400}]}


def test_lo_que_se_comparte_es_anonimo_y_sin_archivos_locales():
    h = _anio_rico() + [_e("local:C:/Users/ana/Música/secreto.mp3", "Secreto", "Yo", datetime(2026, 3, 3, 3))] * 40
    r = RA.calcular(h, 2026, datetime(2026, 12, 2))
    a = RC.aporte_de(r)
    assert set(a) == {"p_anio", "p_minutos", "p_artistas", "p_canciones"}
    assert a["p_anio"] == 2026 and a["p_minutos"] == r["minutos"]
    assert len(a["p_artistas"]) <= 50 and len(a["p_canciones"]) <= 25
    assert all(not c["clave"].startswith("local") for c in a["p_canciones"])
    texto = json.dumps(a, ensure_ascii=False)
    assert "Users" not in texto and "secreto" not in texto.lower() and "ana" not in texto
    assert all(c["escuchas"] >= 1 for c in a["p_canciones"])


def test_la_comunidad_se_esconde_sin_funciones_sin_sesion_o_con_poca_gente():
    r = RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2))
    assert RC.leer_comunidad(SesionNube(falla={"resumen_comunidad_top"}), r, True) is None
    assert RC.leer_comunidad(None, r, True) is None
    assert RC.leer_comunidad(SesionNube(top={"suficiente": False, "artistas": [], "canciones": []}), r, False) is None
    assert RC.leer_comunidad(SesionNube(top=TOP), RA.calcular([], 2026), False) is None


def test_sin_permiso_no_se_manda_nada_y_con_permiso_trae_tu_puesto():
    r = RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2))
    s = SesionNube(top=TOP, puestos=[{"artista": "Artista 1", "top": 5, "oyentes": 80}])
    d = RC.leer_comunidad(s, r, False)
    assert d["artistas"][0]["nombre"] == "Artista 1" and d["puestos"] == []
    assert [n for n, _p in s.llamadas] == ["resumen_comunidad_top"]
    d = RC.leer_comunidad(s, r, True)
    assert [n for n, _p in s.llamadas][1:] == ["resumen_comunidad_top", "resumen_comunidad_aportar",
                                               "resumen_comunidad_mis_puestos"]
    assert d["puestos"] == [{"artista": "Artista 1", "top": 5, "oyentes": 80}]
    assert RC.frase_puesto(d["puestos"][0]) == "Estás en el 5 % que más escuchó a Artista 1"
    # si sumar falla (nube vieja), igual se ve lo de todos
    d = RC.leer_comunidad(SesionNube(top=TOP, falla={"resumen_comunidad_aportar"}), r, True)
    assert d is not None and d["puestos"] == []


def test_la_eleccion_se_recuerda(datos_aislados):
    assert RC.eligio_compartir() is None
    RC.guardar_eleccion(True)
    assert RC.eligio_compartir() is True
    s = SesionNube()
    assert RC.dejar_de_compartir(s, 2026) is True and RC.eligio_compartir() is False
    assert s.llamadas == [("resumen_comunidad_borrar", {"p_anio": 2026})]


# ------------------------------------------------------------------ la historia en pantalla

def _dialogo(app, monkeypatch, tmp_path, premium=True, sesion=None, ajustes=None):
    from descargador.premium_datos import EstadoPremium
    from descargador.ui import anio_caudal as AC
    monkeypatch.setattr(RA, "leer", lambda col, anio=None, ahora=None, region="PE":
                        RA.calcular(_anio_rico(), 2026, datetime(2026, 12, 2), region))
    monkeypatch.setattr(AC, "carpeta_imagenes", lambda: str(tmp_path))
    monkeypatch.setattr(AC, "carpeta_videos", lambda: str(tmp_path))
    ctx = CtxFalso(sesion or SesionFalsa())
    ctx.coleccion = object()
    ctx.premium = P.GestorPremium(ctx)
    ctx.premium.estado = EstadoPremium(premium, "donador" if premium else None, None)
    ctx.mezclas = []
    ctx.mezclar_con_dj = lambda pistas, titulo="", perfil=None, solo_llevar=False: (
        ctx.mezclas.append((pistas, titulo, perfil, solo_llevar)) or True)
    for k, v in (ajustes or {}).items():
        ctx.ajustes[k] = v
    d = AC.DialogoAnio(ctx)
    d.show()
    esperar(app, lambda: d.pintor is not None, "resumen calculado")
    return d, ctx


def _clic(app, w, x, y, mantener_ms=0):
    from PySide6.QtCore import QEvent
    from PySide6.QtGui import QMouseEvent
    pos = QPointF(x, y)
    app.sendEvent(w, QMouseEvent(QEvent.MouseButtonPress, pos, w.mapToGlobal(pos), Qt.LeftButton, Qt.LeftButton,
                                 Qt.NoModifier))
    if mantener_ms:
        esperar(app, lambda: w.pausado, "pausa al mantener", maximo=3)
    app.sendEvent(w, QMouseEvent(QEvent.MouseButtonRelease, pos, w.mapToGlobal(pos), Qt.LeftButton, Qt.NoButton,
                                 Qt.NoModifier))


def test_la_historia_avanza_vuelve_y_se_pausa_al_mantener(app, monkeypatch, tmp_path):
    d, _ctx = _dialogo(app, monkeypatch, tmp_path)
    h = d.historia
    assert h.caps[0] == "portada" and h.i == 0 and h.timer.isActive()
    _clic(app, h, h.width() * 0.8, 300)
    assert h.i == 1 and "Capítulo 2" in d.et_capitulo.text()
    _clic(app, h, h.width() * 0.1, 300)
    assert h.i == 0
    _clic(app, h, h.width() * 0.8, 300, mantener_ms=400)
    assert h.i == 0 and not h.pausado                     # mantener y soltar: pausa y sigue, sin pasar
    h.keyPressEvent(type("E", (), {"key": lambda self: Qt.Key_Space})())
    assert h.pausado
    # avanza sola cuando se cumple el tiempo del capítulo
    h.pausar(False)
    h._inicio -= h.DURACION_MS + 10
    h._tic()
    assert h.i == 1
    d.close()


def test_sin_animaciones_no_avanza_sola_ni_anima(app, monkeypatch, tmp_path):
    from descargador.ui import anio_caudal as AC
    monkeypatch.setattr(AC, "_quieto", lambda ctx: True)
    d, _ctx = _dialogo(app, monkeypatch, tmp_path)
    h = d.historia
    assert h.quieto and h.progreso() == (1.0, 1.0) and not h.timer.isActive()
    h._inicio -= h.DURACION_MS * 3
    h._tic()
    assert h.i == 0
    _clic(app, h, h.width() * 0.8, 300)
    assert h.i == 1
    d.close()


def test_donador_ve_los_capitulos_extra_y_mezcla_su_ano(app, monkeypatch, tmp_path):
    d, ctx = _dialogo(app, monkeypatch, tmp_path, premium=True)
    assert "mezcla" in d.historia.caps and "horas" in d.historia.caps
    d.historia.ir(d.historia.caps.index("mezcla"))
    assert d.caja_mezcla.isVisible()
    d._mezclar()
    pistas, titulo, perfil, solo = ctx.mezclas[0]
    assert len(pistas) == 25 and titulo == "Tu año mezclado 2026" and perfil == "suave" and solo is False
    assert d.result() == 1                                  # se cierra para ir al Mezclador


def test_quien_no_dona_no_ve_extras_ni_video(app, monkeypatch, tmp_path):
    d, ctx = _dialogo(app, monkeypatch, tmp_path, premium=False)
    assert not set(d.historia.caps) & set(RA.CAPITULOS_DONADOR)
    assert not d.bt_video.isVisible() and d.et_donar.isVisible()
    d._mezclar()
    assert ctx.mezclas == []
    d.close()


def test_el_ano_de_caudal_aparece_si_la_nube_lo_tiene(app, monkeypatch, tmp_path):
    s = SesionNube(top=TOP, puestos=[{"artista": "Artista 1", "top": 2, "oyentes": 80}])
    s.user_id = "yo"
    d, _ctx = _dialogo(app, monkeypatch, tmp_path, sesion=s)
    esperar(app, lambda: "comunidad" in d.historia.caps, "capítulo de la comunidad")
    assert [n for n, _p in s.llamadas] == ["resumen_comunidad_top"]          # sin permiso no se suma nada
    d.historia.ir(d.historia.caps.index("comunidad"))
    assert d.caja_comunidad.isVisible() and d.bt_sumar.isVisible() and d.et_permiso.isVisible()
    assert "20 personas" in d.et_permiso.text()
    d._sumar_mi_anio()
    esperar(app, lambda: d.comunidad and d.comunidad["puestos"], "tu puesto")
    assert RC.eligio_compartir() is True and d.bt_dejar.isVisible() and not d.bt_sumar.isVisible()
    img = d.tarjeta("historia")
    assert img.width() == 1080
    d._dejar_de_compartir()
    esperar(app, lambda: ("resumen_comunidad_borrar", {"p_anio": 2026}) in s.llamadas, "borrar")
    assert RC.eligio_compartir() is False
    d.close()


def test_sin_las_funciones_en_la_nube_no_hay_capitulo_ni_error(app, monkeypatch, tmp_path):
    s = SesionNube(falla={"resumen_comunidad_top"})
    d, _ctx = _dialogo(app, monkeypatch, tmp_path, sesion=s)
    esperar(app, lambda: s.llamadas, "intento")
    for _ in range(20):
        app.processEvents()
    assert "comunidad" not in d.historia.caps and d.comunidad is None
    assert "No se pudo" not in d.msg.text()
    d.close()


def test_guardar_cuadrada_y_video_desde_el_cuadro(app, monkeypatch, tmp_path):
    from descargador.ui import anio_caudal_pintor as AP
    d, _ctx = _dialogo(app, monkeypatch, tmp_path)
    ruta = d._guardar("cuadrada")
    img = QImage(ruta)
    assert (img.width(), img.height()) == (1080, 1080) and "cuadrada" in os.path.basename(ruta)
    llamado = {}

    def video_falso(pintor, caps, ruta, avance=None, cancelado=None, **_k):
        llamado.update(caps=caps, donador=pintor.donador)
        avance(0.5)
        open(ruta, "wb").write(b"x")
        return ruta
    monkeypatch.setattr(AP, "exportar_video", video_falso)
    d._video()
    esperar(app, lambda: d.ultimo_video, "video")
    assert llamado["caps"] == RA.capitulos_video(d.historia.caps) and llamado["donador"]
    assert "Video guardado" in d.msg.text()
    d.close()


def test_tu_resumen_tiene_la_entrada_a_tu_ano(app, monkeypatch):
    from descargador import mixes
    from descargador.ui.paginas import resumen as PR
    monkeypatch.setattr(mixes, "leer_historial", lambda col, *a, **k: [])
    ctx = CtxFalso(SesionFalsa())
    ctx.coleccion = object()                         # sin copia_de_lectura: lee al momento
    abiertos = []
    monkeypatch.setattr("descargador.ui.anio_caudal.abrir_anio", lambda c, padre=None: abiertos.append(c))
    pg = PR.PaginaResumen(ctx)
    assert pg.bt_anio.text().strip().startswith("Tu año en Caudal")
    pg.bt_anio.click()
    assert abiertos == [ctx]
    pg.close()


def test_la_region_de_ajustes_elige_las_estaciones(app, monkeypatch, tmp_path):
    d, _ctx = _dialogo(app, monkeypatch, tmp_path, ajustes={"region": "ES"})
    assert d.res["hemisferio"] == "norte" and d.res["estaciones"][0]["clave"] == "invierno"
    d.close()
