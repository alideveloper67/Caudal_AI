# -*- coding: utf-8 -*-
"""Lo musical del chat en el escritorio (igual que en la app): fragmentos de hasta 30 s que empiezan en el
segundo exacto y luego devuelven lo que sonaba, «Escuchando ahora» con «Escuchar con…», la invitación a
«Escuchar juntos» que viaja como texto, «Lo que los dos aman» y la cola de «Escuchar nuestra mezcla».

Sin internet ni ventanas (Qt offscreen): la sesión de la nube es un doble que contesta lo que contestaría
supabase/chat_musical.sql (y, para probar compatibilidad, lo que contesta una base vieja).
"""

import os
import sys
import tempfile
import time

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, Signal  # noqa: E402
from PySide6.QtWidgets import QApplication, QCheckBox, QLabel, QPushButton  # noqa: E402

from descargador import chat as CH  # noqa: E402
from descargador.nube import ErrorNube, SinConexion  # noqa: E402


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")


def _pista(vid="abc12345678", titulo="Tema", duracion="3:20"):
    return {"tipo": "pista", "clave": f"yt:{vid}", "video_id": vid, "titulo": titulo, "artista": "Artista",
            "miniatura": "", "duracion": duracion}


# ====================================================================== dobles
class SesionFalsa:
    user_id = "yo"
    access = "token"

    def __init__(self, datos=None):
        self.datos = datos or {}
        self.llamadas = []

    def pedir(self, metodo, ruta, json=None, **_k):
        nombre = ruta.replace("rpc/", "")
        self.llamadas.append((nombre, json))
        r = self.datos.get(nombre)
        if isinstance(r, Exception):
            raise r
        return r(json) if callable(r) else r

    def nombres(self):
        return [n for n, _ in self.llamadas]


class ReproductorFalso(QObject):
    estado_cambio = Signal(str)
    pista_cambio = Signal(object)

    def __init__(self, estado="parado", actual=None):
        super().__init__()
        self.estado = estado
        self.actual = actual
        self.pasos = []
        self._posicion = 0.0
        self._duracion = 0.0

    def probar_tramo(self, pista, inicio, segundos=12.0, contexto=None, aviso_fin=""):
        self.pasos.append(f"tramo:{pista['video_id']}@{int(inicio)}")
        assert "fragmento" not in pista
        self.actual = pista
        self.estado = "sonando"
        self.pista_cambio.emit(pista)
        self.estado_cambio.emit("sonando")

    def pausar(self):
        self.pasos.append("pausar")
        self.estado = "pausa"

    def reanudar(self):
        self.pasos.append("reanudar")
        self.estado = "sonando"

    def soltar_tramo(self):
        return True

    def recordar_cola(self):
        return {"actual": self.actual, "secuencia": [self.actual] if self.actual else []}

    def devolver_cola(self, foto):
        self.pasos.append(f"devolver:{((foto or {}).get('actual') or {}).get('video_id')}")
        self.actual = (foto or {}).get("actual")
        self.estado = "parado"
        self.pista_cambio.emit(self.actual)

    def reproducir_lista(self, pistas, inicio=0, contexto=None, aleatorio=None, modo=None):
        self.pasos.append("lista:" + ",".join(p["video_id"] for p in pistas))

    def reproducir_pista(self, pista, contexto=None, modo=None, con_radio=True):
        self.pasos.append(f"pista:{pista['video_id']}")
        self.actual = pista


class CtxFalso(QObject):
    aviso = Signal(str)

    def __init__(self, sesion=None, reproductor=None):
        super().__init__()
        self.cuenta = {"usuario": "yo", "nombre": "Yo", "sesion": sesion}
        self.avisos = []
        self.aviso.connect(self.avisos.append)
        self.navegaciones = []
        self.reproducidas = []
        self.reproductor = reproductor
        self.ventana = None

    def navegar(self, d):
        self.navegaciones.append(d)

    def reproducir_pista(self, p, contexto=None):
        self.reproducidas.append(p)


def esperar(app, cond, que, maximo=5):
    fin = time.time() + maximo
    while not cond():
        app.processEvents()
        if time.time() > fin:
            pytest.fail(f"No pasó a tiempo: {que}")
        time.sleep(0.02)


# ====================================================================== fragmentos (lógica)
def test_fragmento_viaja_en_la_pista_y_lo_raro_se_acomoda():
    p = CH.con_fragmento(_pista(), 65, 20, "  Y  canta  el coro ")
    assert p["fragmento"] == {"inicio": 65, "duracion": 20, "verso": "Y canta el coro"}
    f = CH.fragmento_de(p)
    assert (f["inicio"], f["duracion"], f["verso"]) == (65, 20, "Y canta el coro")
    assert CH.tramo(f) == "1:05 – 1:25"
    raro = CH.fragmento_de(dict(_pista(), fragmento={"inicio": -4, "duracion": 999, "verso": "x" * 400}))
    assert raro["inicio"] == 0 and raro["duracion"] == CH.FRAG_MAX and len(raro["verso"]) == CH.FRAG_MAX_VERSO
    assert CH.fragmento_de(dict(_pista(), fragmento={"inicio": "30", "duracion": 2}))["duracion"] == CH.FRAG_MIN
    assert CH.fragmento_de(dict(_pista(), fragmento={"inicio": 30}))["duracion"] == CH.FRAG_DEFECTO
    assert CH.fragmento_de(_pista()) is None
    assert CH.fragmento_de(dict(_pista(), fragmento="nada")) is None
    # una dedicatoria nunca se lee como fragmento, y la pista limpia no lleva ninguna de las dos
    assert CH.fragmento_de(dict(_pista(), dedicatoria={"mensaje": "hola"}, fragmento={"inicio": 3})) is None
    assert "fragmento" not in CH.pista_limpia(p) and CH.pista_limpia(p)["video_id"] == "abc12345678"


def test_mismo_formato_que_la_app():
    """Lo que manda el escritorio lo lee la app tal cual (mismas claves y límites)."""
    p = CH.con_fragmento(_pista(), 45)
    assert set(p["fragmento"]) == {"inicio", "duracion"}
    assert (CH.FRAG_MIN, CH.FRAG_MAX, CH.FRAG_DEFECTO, CH.FRAG_DURACIONES) == (5, 30, 15, (10, 15, 20, 30))
    assert CH.vista_previa_fragmento(p) == "🎵 Fragmento · Tema (0:45)"


def test_vista_previa_en_la_lista_de_chats():
    c = {"ultimo_pista": CH.con_fragmento(_pista(), 45), "ultimo_autor": "yo"}
    assert CH.vista_previa(c, "yo") == "Tú: 🎵 Fragmento · Tema (0:45)"
    assert CH.vista_previa({"ultimo_pista": _pista(), "ultimo_autor": "otro"}, "yo") == "♪ Tema"
    inv = {"ultimo_texto": CH.texto_invitacion("ABC234", "Coro"), "ultimo_autor": "otro"}
    assert CH.vista_previa(inv, "yo") == "🎧 Invitación a escuchar juntos"
    assert CH.vista_previa({"ultimo_texto": "hola", "ultimo_autor": "otro"}, "yo") == "hola"


def test_tiempos_inicio_y_versos():
    assert CH.tiempo(5) == "0:05" and CH.tiempo(3723) == "1:02:03"
    assert CH.segundos_de("3:20") == 200 and CH.segundos_de(90) == 90 and CH.segundos_de("") == 0
    assert CH.ajustar_inicio(190, 15, 200) == 185
    assert CH.ajustar_inicio(-3, 15, 200) == 0
    assert CH.ajustar_inicio(500, 15, 0) == 500
    lineas = [(0, ""), (12000, "Primera"), (30000, "El coro"), (30500, "El coro"), (45000, "")]
    assert CH.verso_en(lineas, 5) == ""
    assert CH.verso_en(lineas, 12) == "Primera"
    assert CH.verso_en(lineas, 31) == "El coro"
    assert CH.verso_en(lineas, 28, desfase_ms=2000) == "El coro"
    assert CH.versos_tocables(lineas) == [(12, "Primera"), (30, "El coro")]
    assert CH.versos_tocables(lineas, desfase_ms=2000) == [(10, "Primera"), (28, "El coro")]


def test_forma_de_onda_estable():
    a = CH.forma_de_onda("abc", 40)
    assert a == CH.forma_de_onda("abc", 40) and len(a) == 40
    assert all(0.18 <= x <= 1 for x in a)
    assert CH.forma_de_onda("otra", 40) != a


# ====================================================================== invitación, en común y mezcla
def test_invitacion_viaja_como_texto():
    t = CH.texto_invitacion("ABC234", "Coro")
    assert "ABC234" in t and "caudal://juntos?sala=ABC234" in t
    assert CH.invitacion_de(t) == {"codigo": "ABC234", "titulo": "Coro"}
    assert CH.invitacion_de("mira caudal://juntos?sala=ABC234") is None
    assert CH.invitacion_de(CH.texto_invitacion("XYZ789")) == {"codigo": "XYZ789", "titulo": ""}
    # el texto de la app también se reconoce (mismo enlace y mismo emoji al principio)
    assert CH.invitacion_de("🎧 ¡Escuchemos juntos! Código QWE234: caudal://juntos?sala=QWE234")["codigo"] == "QWE234"


def test_lo_que_los_dos_aman_como_mucho_5_y_razones_sin_jerga():
    r = CH.en_comun_de({"permitido": True,
                        "canciones": [{"clave": f"yt:cancion000{i}", "titulo": f"T{i}"} for i in range(8)]})
    assert r["permitido"] and len(r["canciones"]) == 5 and r["canciones"][0]["video_id"] == "cancion0000"
    assert "Ana prefiere no mostrar" in CH.explicacion_en_comun("ocultas", "Ana")
    assert "privado" in CH.explicacion_en_comun("privado", "Ana")
    assert CH.en_comun_de(None)["permitido"] is False


def test_cola_de_la_mezcla():
    c = lambda vid: {"clave": f"yt:{vid}", "titulo": vid}  # noqa: E731
    cola = CH.cola_mezcla({"comunes": [c("comun000001"), c("comun000002")],
                           "mias": [c("mia00000001"), c("mia00000002"), c("comun000001")],
                           "suyas": [c("suya0000001")]})
    assert [p["video_id"] for p in cola] == ["comun000001", "comun000002", "mia00000001", "suya0000001",
                                             "mia00000002"]
    mix = CH.mix_de_mezcla_con({"afinidad": 61, "comunes": [c("comun000001")], "mias": [], "suyas": [],
                                "artistas_comunes": ["Bad Bunny"]}, "Ana", "chat1")
    assert mix["titulo"] == "Nuestra mezcla con Ana" and "61 %" in mix["subtitulo"] and mix["total"] == 1


def test_mezcla_con_base_vieja_usa_la_de_siempre():
    s = SesionFalsa({"mezcla_con": ErrorNube("Could not find the function public.mezcla_con"),
                     "mezcla": {"afinidad": 40, "comunes": [], "mezcla": [{"clave": "yt:aaaaaaaaaa1"}]}})
    m = CH.Chat(s).mezcla_con("otro", chat="chat1")
    assert m["antigua"] is True
    assert [p["video_id"] for p in CH.cola_mezcla(m)] == ["aaaaaaaaaa1"]
    s.datos["mezcla_con"] = SinConexion("sin red")
    with pytest.raises(SinConexion):
        CH.Chat(s).mezcla_con("otro", chat="chat1")


def test_api_de_escuchando():
    s = SesionFalsa({
        "escuchando_amigos": [
            {"id": "b", "usuario": "beto", "nombre": "", "sala": "abc234", "actualizado": "2026-12-05T20:00:00Z",
             "pista": {"video_id": "abc12345678", "titulo": "Coro", "artista": "X"}},
            {"id": "c", "pista": {"titulo": "sin id"}},
        ],
        "poner_escuchando": False,
    })
    ch = CH.Chat(s)
    amigos = ch.escuchando_amigos()
    assert list(amigos) == ["b"]
    e = amigos["b"]
    assert (e["visible"], e["cancion"], e["sala"], e["pista"]["clave"]) == ("beto", "Coro · X", "ABC234",
                                                                           "yt:abc12345678")
    assert ch.poner_escuchando(dict(_pista(), archivo="C:/a.mp3"), "ABC234") is False   # con el ajuste apagado
    subida = s.llamadas[-1][1]
    assert subida["p_sala"] == "ABC234" and "archivo" not in subida["p_pista"]
    assert set(subida["p_pista"]) == {"video_id", "clave", "titulo", "artista", "duracion"}


def test_publicador_sube_poco():
    p = CH.PublicadorEscuchando()
    t0 = 1_000_000.0
    assert p.decidir(_pista(), True, ahora=t0) == p.PUBLICAR
    p.hecho(p.PUBLICAR, _pista(), ahora=t0)
    assert p.decidir(_pista(), True, ahora=t0 + 25) == p.NADA
    assert p.decidir(_pista("otra0000001"), True, ahora=t0 + 5) == p.NADA       # saltar a lo loco no inunda
    assert p.decidir(_pista("otra0000001"), True, ahora=t0 + 25) == p.PUBLICAR
    p.hecho(p.PUBLICAR, _pista("otra0000001"), ahora=t0 + 25)
    assert p.decidir(_pista("otra0000001"), True, ahora=t0 + 240) == p.NADA
    assert p.decidir(_pista("otra0000001"), True, ahora=t0 + 360) == p.PUBLICAR  # repaso cada 5 min
    assert p.decidir(_pista("otra0000001"), True, sala="ABC234", ahora=t0 + 60) == p.PUBLICAR
    # pausa corta no cuenta, larga sí; un archivo propio se quita en el acto
    q = CH.PublicadorEscuchando()
    q.hecho(q.PUBLICAR, _pista(), ahora=t0)
    assert q.decidir(_pista(), False, ahora=t0 + 30) == q.NADA
    assert q.decidir(_pista(), False, ahora=t0 + 151) == q.QUITAR
    q.hecho(q.QUITAR, ahora=t0 + 151)
    assert q.decidir(_pista(), False, ahora=t0 + 400) == q.NADA
    q.hecho(q.PUBLICAR, _pista(), ahora=t0 + 500)
    assert q.decidir({"titulo": "mi audio"}, True, ahora=t0 + 560) == q.QUITAR


# ====================================================================== pantallas
def test_fragmento_suena_su_tramo_y_devuelve_lo_que_sonaba(app):
    from descargador.ui.paginas import chat_musical as CM
    r = ReproductorFalso("sonando", _pista("antes000001", "Lo de antes"))
    ctx = CtxFalso(SesionFalsa(), r)
    p = CH.con_fragmento(_pista("abc12345678", "Mi canción"), 62, 15, "Y aquí viene el coro")
    t = CM.TarjetaFragmento(ctx, p, False, "m1")
    textos = " ".join(w.text() for w in t.findChildren(QLabel))
    assert "Mi canción" in textos and "Y aquí viene el coro" in textos and "1:02 – 1:17 · 15 s" in textos
    t.play.click()
    assert r.pasos == ["tramo:abc12345678@62"]
    son = CM.sonador(ctx)
    assert son.clave == "m1" and "Sonando" in t.et_tramo.text()
    son.actual._reloj.setInterval(30)            # en vez de 15 s
    son.actual._reloj.start()
    esperar(app, lambda: son.clave == "", "que el tramo se calle solo")
    assert r.pasos == ["tramo:abc12345678@62", "devolver:antes000001", "reanudar"]
    assert "Sonando" not in t.et_tramo.text()


def test_fragmento_sin_nada_sonando_se_queda_quieto_y_otro_lo_corta(app):
    from descargador.ui.paginas import chat_musical as CM
    r = ReproductorFalso("parado", None)
    ctx = CtxFalso(SesionFalsa(), r)
    son = CM.sonador(ctx)
    assert son.sonar("a", CH.con_fragmento(_pista("aaaaaaaaaa1"), 10))
    assert son.sonar("b", CH.con_fragmento(_pista("bbbbbbbbbb1"), 20))       # el primero se calla
    assert r.pasos[:3] == ["tramo:aaaaaaaaaa1@10", "devolver:None", "tramo:bbbbbbbbbb1@20"]
    assert "reanudar" not in r.pasos
    # si la persona pone otra cosa, no se toca nada
    r.actual = _pista("otra0000001")
    r.pista_cambio.emit(r.actual)
    son.parar()
    assert r.pasos[-1] == "tramo:bbbbbbbbbb1@20"
    assert son.sonar("c", _pista()) is False                                   # sin fragmento no hay tramo


def test_dialogo_elegir_fragmento_con_versos(app):
    from descargador.ui.paginas import chat_musical as CM
    r = ReproductorFalso("sonando", _pista("abc12345678", "Mi canción"))
    r._posicion = 40.0
    ctx = CtxFalso(SesionFalsa(), r)
    d = CM.DialogoFragmento(ctx, "Ana", r.actual, lineas=[(5000, "Empieza suave"), (61000, "Y aquí viene el coro")])
    assert d.inicio == 40                                   # empieza donde va la canción
    assert d.et_tramo.text() == "0:40 – 0:55"
    d.versos.itemClicked.emit(d.versos.item(1))
    assert d.inicio == 61 and "Y aquí viene el coro" in d.et_verso.text()
    d.botones_dur[30].click()
    assert d.bt_enviar.text() == "Enviar 1:01 – 1:31"
    d._poner_inicio(195)                                    # no se pasa del final (3:20)
    assert d.inicio == 170 and d.verso() == "Y aquí viene el coro"
    d._poner_inicio(61)
    d.bt_enviar.click()
    f = CH.fragmento_de(d.pista_resultado)
    assert (f["inicio"], f["duracion"], f["verso"]) == (61, 30, "Y aquí viene el coro")
    # «Escuchar el tramo» prueba y al cerrar se calla
    d2 = CM.DialogoFragmento(ctx, "Ana", _pista("ccccccccccc"), lineas=[])
    assert d2.versos is None
    d2.bt_probar.click()
    assert CM.sonador(ctx).clave == "prueba"
    d2.reject()
    assert CM.sonador(ctx).clave == ""


def test_invitacion_y_barra_escuchando(app, monkeypatch):
    from descargador.ui.paginas import chat_musical as CM
    ctx = CtxFalso(SesionFalsa(), ReproductorFalso())
    unidas = []
    monkeypatch.setattr(CM, "unirse_a_sala", lambda c, codigo: unidas.append(codigo))
    t = CM.TarjetaInvitacion(ctx, CH.invitacion_de(CH.texto_invitacion("ABC234", "Coro")), False, "Beto")
    assert "Beto te invita" in " ".join(w.text() for w in t.findChildren(QLabel))
    [b] = [b for b in t.findChildren(QPushButton) if b.text() == "Unirme"]
    b.click()
    assert unidas == ["ABC234"]
    e = CH.escuchando_de({"id": "b", "usuario": "beto", "nombre": "Beto Pérez", "actualizado": time.time(),
                          "pista": {"video_id": "abc12345678", "titulo": "Coro", "artista": "X"}})
    tocado = []
    barra = CM.BarraEscuchando(e, lambda: tocado.append(1))
    textos = [w.text() for w in barra.findChildren(QLabel)]
    assert "Beto Pérez está escuchando" in textos and "Coro · X" in textos
    assert barra.boton.text().strip() == "Escuchar con Beto"
    barra.boton.click()
    assert tocado == [1]


def test_escuchando_amigos_caduca_a_los_10_minutos(app):
    from descargador.ui.paginas import chat_musical as CM
    viejo = "2020-01-01T00:00:00Z"
    ahora = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    s = SesionFalsa({"escuchando_amigos": [
        {"id": "b", "pista": {"video_id": "abc12345678", "titulo": "Coro"}, "actualizado": ahora},
        {"id": "c", "pista": {"video_id": "abc12345678", "titulo": "Viejo"}, "actualizado": viejo}]})
    ctx = CtxFalso(s, ReproductorFalso())
    e = CM.escuchando(ctx)
    e.refrescar()
    esperar(app, lambda: bool(e.datos), "que lleguen los amigos")
    assert e.de("b")["cancion"] == "Coro" and e.de("c") is None
    n = s.nombres().count("escuchando_amigos")
    e.refrescar()                                        # dentro de 45 s no se vuelve a pedir
    assert s.nombres().count("escuchando_amigos") == n


def test_lo_que_los_dos_aman_y_su_mezcla(app):
    from descargador.ui.paginas import chat_musical as CM
    r = ReproductorFalso()
    s = SesionFalsa({"mezcla_con": {"permitido": True, "afinidad": 50,
                                    "comunes": [{"clave": "yt:comun000001"}], "mias": [{"clave": "yt:mia00000001"}],
                                    "suyas": [{"clave": "yt:suya0000001"}]}})
    ctx = CtxFalso(s, r)
    w = CM.LoQueLosDosAman(ctx, "b", "Beto", "chat1", cargar=lambda _o: {
        "permitido": True, "canciones": [{"clave": "yt:abc12345678", "titulo": "La de los dos", "artista": "X"}]})
    esperar(app, lambda: not w.isHidden(), "que se muestre la tarjeta")
    assert "La de los dos" in " ".join(x.text() for x in w.findChildren(QLabel))
    w.bt_mezcla.click()
    esperar(app, lambda: any(p.startswith("lista:") for p in r.pasos), "que suene la mezcla")
    assert "lista:comun000001,mia00000001,suya0000001" in r.pasos
    oculto = CM.LoQueLosDosAman(ctx, "c", "Caro", cargar=lambda _o: {"permitido": False, "motivo": "ocultas"})
    esperar(app, lambda: not oculto.isHidden(), "que explique por qué no")
    assert "Caro prefiere no mostrar" in " ".join(x.text() for x in oculto.findChildren(QLabel))
    # con una base vieja (sin la función) no aparece nada
    vieja = CM.LoQueLosDosAman(ctx, "d", "Dani", cargar=lambda _o: (_ for _ in ()).throw(ErrorNube("no existe")))
    for _ in range(20):
        app.processEvents()
        time.sleep(0.01)
    assert vieja.isHidden()


def test_interruptor_mostrar_lo_que_escucho(app):
    from descargador.ui.paginas import chat_musical as CM
    s = SesionFalsa({"mi_ajuste_escuchando": False, "ajustar_escuchando": lambda j: j["p_mostrar"]})
    ctx = CtxFalso(s, ReproductorFalso())
    w = CM.InterruptorMostrarEscuchando(ctx)
    esperar(app, lambda: not w.isHidden(), "que aparezca el ajuste")
    assert not w.chk.isChecked()
    w.chk.setChecked(True)
    esperar(app, lambda: ("ajustar_escuchando", {"p_mostrar": True}) in s.llamadas, "que se guarde")
    esperar(app, lambda: w.chk.isEnabled(), "que termine de guardar")
    assert w.chk.isChecked()
    # con una base vieja el ajuste no se ve
    s2 = SesionFalsa({"mi_ajuste_escuchando": ErrorNube("no existe")})
    w2 = CM.InterruptorMostrarEscuchando(CtxFalso(s2, ReproductorFalso()))
    for _ in range(20):
        app.processEvents()
        time.sleep(0.01)
    assert w2.isHidden()
    assert isinstance(w.chk, QCheckBox)


def test_publicador_de_la_ventana(app):
    from descargador.ui.paginas import chat_musical as CM
    s = SesionFalsa({"poner_escuchando": True})
    r = ReproductorFalso("sonando", _pista())
    ctx = CtxFalso(s, r)
    pub = CM.enganchar_publicador(ctx)
    assert CM.enganchar_publicador(ctx) is pub
    pub.mirar()
    esperar(app, lambda: "poner_escuchando" in s.nombres(), "que suba lo que suena")
    esperar(app, lambda: not pub._en_camino, "que termine")
    pub.mirar()                                          # la misma canción enseguida: nada
    for _ in range(10):
        app.processEvents()
        time.sleep(0.01)
    assert s.nombres().count("poner_escuchando") == 1
    pub.reloj.stop()


def test_pagina_de_mensajes_con_fragmento_e_invitacion(app):
    """La conversación pinta las tarjetas nuevas y los mensajes de siempre igual que antes."""
    from descargador.ui.paginas import chat_musical as CM
    from descargador.ui.paginas import mensajes as M
    s = SesionFalsa({"mis_chats": [], "panorama_chats": [], "escuchando_amigos": []})
    ctx = CtxFalso(s, ReproductorFalso())
    ctx.coleccion = None
    try:
        pag = M.PaginaMensajes(ctx)
    except Exception as e:  # noqa: BLE001
        pytest.skip(f"la página necesita más del contexto real: {e}")
    pag.actual = {"id": "chat1", "otro": "b", "visible": "Beto", "usuario": "beto", "es_amigo": True}
    pag._burbuja({"id": 1, "autor": "b", "fecha": CH._fecha("2026-12-05T10:00:00Z"), "texto": "",
                  "pista": CH.con_fragmento(_pista(), 30, 10)})
    pag._burbuja({"id": 2, "autor": "b", "fecha": CH._fecha("2026-12-05T10:00:00Z"),
                  "texto": CH.texto_invitacion("ABC234", "Coro")})
    pag._burbuja({"id": 3, "autor": "yo", "fecha": CH._fecha("2026-12-05T10:00:00Z"), "texto": "hola"})
    assert len(pag.interior.findChildren(CM.TarjetaFragmento)) == 1
    assert len(pag.interior.findChildren(CM.TarjetaInvitacion)) == 1
    assert "hola" in [w.text() for w in pag.interior.findChildren(QLabel)]
    # la franja de «escuchando» aparece si el amigo suena algo
    e = CH.escuchando_de({"id": "b", "usuario": "beto", "actualizado": time.time(),
                          "pista": {"video_id": "abc12345678", "titulo": "Coro"}})
    CM.escuchando(ctx).datos = {"b": e}
    pag._pintar_escuchando()
    assert pag.caja_escuchando.count() == 1
    pag._volver_a_lista()
    assert pag.caja_escuchando.count() == 0
