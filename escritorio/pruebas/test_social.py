# -*- coding: utf-8 -*-
"""Perfiles, amigos, directorio, música de la comunidad y Mensajes con amistad.

Sin internet ni ventanas (Qt offscreen) y con los datos de la app en una carpeta temporal:
la sesión de la nube es un doble que contesta lo que contestaría la base de datos.
"""

import os
import sys
import tempfile
import time

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QEvent, QObject, Signal  # noqa: E402
from PySide6.QtGui import QColor, QImage  # noqa: E402
from PySide6.QtWidgets import QApplication, QDialog, QFrame, QLabel, QPushButton  # noqa: E402

from descargador import nube  # noqa: E402
from descargador import social as S  # noqa: E402


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    """Las fotos y carátulas no se bajan de internet en las pruebas."""
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")


class SesionFalsa:
    user_id = "yo-id"
    access = "token"

    def __init__(self, datos=None):
        self.datos = datos or {}
        self.llamadas = []
        self.subidos = []
        self.borrados = []
        self.fallar_registro = False

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        r = self.datos.get(nombre)
        return r(p) if callable(r) else r

    def pedir(self, metodo, ruta, **kw):
        if ruta.startswith("rpc/"):
            return self.rpc(ruta[4:], **(kw.get("json") or {}))
        self.llamadas.append((metodo, ruta, kw))
        r = self.datos.get(ruta)
        return r(kw) if callable(r) else r

    def subir_archivo(self, bucket, ruta, datos, tipo, reemplazar=False, avance=None, tiempo=120):
        if avance:
            avance(len(datos), len(datos))
        self.subidos.append((bucket, ruta, tipo, len(datos)))

    def borrar_archivos(self, bucket, rutas):
        self.borrados.append((bucket, list(rutas)))


class CtxFalso(QObject):
    aviso = Signal(str)

    def __init__(self, sesion, usuario="ana"):
        super().__init__()
        self.cuenta = {"usuario": usuario, "nombre": "Ana", "sesion": sesion}
        self.avisos = []
        self.aviso.connect(self.avisos.append)
        self.navegaciones = []
        self.reproducidas = []
        self.reproductor = None
        self.ventana = None

    def navegar(self, d):
        self.navegaciones.append(d)

    def reproducir_pista(self, p, contexto=None):
        self.reproducidas.append(p)


def esperar(app, cond, que, maximo=10):
    fin = time.time() + maximo
    while not cond():
        app.processEvents()
        if time.time() > fin:
            pytest.fail(f"No pasó a tiempo: {que}")
        time.sleep(0.02)


def textos(widget):
    return " | ".join(l.text() for l in widget.findChildren(QLabel))


def notas(widget):
    return [" ".join(l.text() for l in f.findChildren(QLabel)).strip()
            for f in widget.findChildren(QFrame) if f.objectName() == "nota_social"]


PERFIL = {"id": "u2", "usuario": "bea", "nombre": "Bea Luna", "foto_url": None, "bio": "Amo el indie",
          "frase": "Música todo el día", "cancion_fav": {"video_id": "abc12345678", "titulo": "Canción X",
                                                          "artista": "Grupo Y", "miniatura": "http://x/y.jpg"},
          "artista_fav": "Grupo Y", "generos": ["Indie", "Pop"], "color_perfil": "#FF5C8A",
          "creado": "2026-03-04T10:00:00Z", "relacion": "ninguna", "es_mio": False, "publico": True,
          "mostrar_top": True, "top_artistas": [{"nombre": "Grupo Y", "portada": "", "veces": 9}],
          "top_canciones": [{"video_id": "abc12345678", "titulo": "Canción X", "artista": "Grupo Y", "veces": 4}],
          "insignias": [{"clave": "veterano", "titulo": "Veterano", "detalle": "Más de 3 meses"},
                        {"clave": "creador", "titulo": "Creador", "detalle": "Sube música"}],
          "afinidad": 78, "likes": 12, "es_artista": False, "di_like": False, "fundador": True, "numero": 17,
          "fundador_caudal": True,
          "titulos": [{"clave": "fundador_caudal", "nombre": "Fundador de Caudal"},
                      {"clave": "rey_de_la_musica", "nombre": "Rey de la música"}],
          "subidas": [{"id": "s1", "titulo": "Mi tema", "artista": "Bea", "album": "Primero", "duracion": 200,
                       "ruta": "u2/a.mp3", "portada": "u2/a.jpg", "escuchas": 3, "estado": "publicada",
                       "creado": "2026-05-01T00:00:00Z"}],
          "num_subidas": 1}


# ====================================================================== nube y datos

class RespuestaFalsa:
    def __init__(self, cuerpo, estado=400):
        self._c, self.status_code, self.text = cuerpo, estado, "x"

    def json(self):
        return self._c


def test_errores_de_la_base_se_cuentan_para_personas():
    t = lambda msg, est=400: str(nube._traducir(RespuestaFalsa({"message": msg, "code": "P0001"}, est)))  # noqa: E731
    assert "amigos" in t("primero deben ser amigos")
    assert "30 días" in t("espera unos dias para volver a enviarla")
    assert "demasiadas solicitudes" in t("tienes demasiadas solicitudes pendientes")
    assert "carátula" in t("la cancion necesita una portada")
    assert "15 MB" in t("The object exceeded the maximum allowed size", 413)
    assert "formato" in t("mime type audio/x is not supported").lower()
    # los de siempre siguen igual
    assert "Usuario o contraseña" in t("Invalid login credentials")
    assert "Ese usuario ya existe" in t("User already registered")
    assert "respondió un error" in t("algo raro", 418)


def test_perfil_tolera_campos_que_faltan():
    p = S.perfil_limpio({"id": "x", "usuario": "ana"})
    assert p["bio"] == "" and p["generos"] == [] and p["cancion_fav"] is None
    assert p["subidas"] == [] and p["insignias"] == [] and p["afinidad"] is None
    assert p["mostrar_top"] is True and p["fundador"] is False and p["titulos"] == []
    assert S.perfil_limpio(None)["usuario"] == ""
    assert S.perfil_limpio({"color_perfil": "rojo"})["color_perfil"] is None
    assert S.perfil_limpio({"likes": 250})["es_artista"] is True


def test_titulos_fundador_y_especiales():
    p = S.perfil_limpio(PERFIL)
    assert [k for k, _t in S.titulos_de(p)] == ["fundador_caudal", "rey_de_la_musica", "fundador"]
    assert S.titulos_de(p)[2][1] == "Fundador n.º 17 ★"
    solo = S.perfil_limpio({"fundador": True})
    assert S.titulos_de(solo) == [("fundador", "Usuario fundador ★")]
    # un título que la app no conoce se dibuja igual, con el nombre que llega
    raro = S.perfil_limpio({"titulos": [{"clave": "nuevo_titulo", "nombre": "Un título nuevo"}]})
    assert S.titulos_de(raro) == [("nuevo_titulo", "Un título nuevo")]
    # con el bool suelto (contrato anterior) también sale
    assert S.titulos_de(S.perfil_limpio({"fundador_caudal": True}))[0][1] == "Fundador de Caudal"
    assert S.titulos_de(S.perfil_limpio({"likes": 200}))[-1] == ("artista", "ARTISTA")
    assert S.titulos_de(S.perfil_limpio({})) == []


def test_amistad_texto_y_acciones():
    assert S.accion_amistad("ninguna")[:2] == ("Agregar", "enviar")
    assert S.accion_amistad("enviada")[:2] == ("Solicitud enviada", "cancelar")
    assert S.accion_amistad("recibida")[:2] == ("Aceptar solicitud", "aceptar")
    assert S.accion_amistad("amigo")[:2] == ("Escribir", "escribir")
    assert S.accion_amistad("yo")[1] is None and S.accion_amistad("bloqueado")[1] == "desbloquear"
    assert S.relacion_tras_envio("aceptada") == "amigo" and S.relacion_tras_envio("enviada") == "enviada"
    assert "amigos" in S.mensaje_tras_envio("aceptada", "Bea").lower()


def test_direcciones_de_fotos_y_musica():
    u = S.url_foto("u2/avatar.jpg")
    assert u.startswith(nube.URL + "/storage/v1/object/public/avatares/u2/avatar.jpg?v=")
    S.marcar_foto("u2/avatar.jpg", 123)
    assert S.url_foto("u2/avatar.jpg").endswith("?v=123")
    assert S.url_foto(None) == ""
    assert S.url_musica("u2/a.mp3") == nube.URL + "/storage/v1/object/public/musica/u2/a.mp3"


def _imagen_prueba(ruta, ancho, alto, alfa=False):
    img = QImage(ancho, alto, QImage.Format_ARGB32 if alfa else QImage.Format_RGB32)
    img.fill(QColor("#336699"))
    assert img.save(str(ruta))


def test_foto_se_recorta_cuadrada_y_pesa_poco(app, tmp_path):
    for nombre, (w, h) in {"ancha.png": (1600, 900), "alta.png": (700, 2000), "chica.png": (200, 120)}.items():
        _imagen_prueba(tmp_path / nombre, w, h, alfa=True)
        datos = S.preparar_foto(tmp_path / nombre)
        img = QImage()
        img.loadFromData(datos)
        assert datos[:2] == b"\xff\xd8"                       # JPEG
        assert img.width() == img.height() == min(512, min(w, h))
        assert len(datos) < S.TOPE_IMAGEN
    _imagen_prueba(tmp_path / "grande.jpg", 3000, 3000)
    c = QImage()
    c.loadFromData(S.preparar_portada(tmp_path / "grande.jpg"))
    assert c.width() == c.height() == 800
    with pytest.raises(S.ErrorNube) as e:
        S.preparar_foto(tmp_path / "no_existe.png")
    assert "No se pudo abrir" in str(e.value)


def test_audio_se_revisa_con_frases_claras(tmp_path):
    ok = tmp_path / "a.mp3"
    ok.write_bytes(b"x" * 1000)
    assert S.revisar_audio(ok) == (".mp3", "audio/mpeg", 1000)
    mal = tmp_path / "b.wma"
    mal.write_bytes(b"x")
    with pytest.raises(S.ErrorNube, match="no se puede subir"):
        S.revisar_audio(mal)
    grande = tmp_path / "c.wav"
    grande.write_bytes(b"x" * (S.TOPE_AUDIO + 1))
    with pytest.raises(S.ErrorNube, match="15 MB"):
        S.revisar_audio(grande)
    with pytest.raises(S.ErrorNube, match="No se encontró"):
        S.revisar_audio(tmp_path / "nada.mp3")
    d = S.leer_datos_audio(tmp_path / "Grupo - Tema.mp3")
    assert d["artista"] == "Grupo" and d["titulo"] == "Tema"


def test_pista_de_la_comunidad_es_pista_local_con_datos_extra():
    s = S.subida_limpia({"id": "s1", "titulo": "Tema", "artista": "Bea", "album": "Disco", "duracion": 100,
                         "ruta": "u2/a.mp3", "portada": "u2/a.jpg", "usuario": "bea"})
    p = S.pista_de_subida(s, "C:/x/s1.mp3")
    assert p["tipo"] == "pista" and p["archivo"] == "C:/x/s1.mp3" and p["es_audio"] is True
    assert p["clave"] == "comunidad:s1" and p["subida_id"] == "s1" and p["subida_por"] == "bea"
    assert p["album"]["nombre"] == "Disco" and p["miniatura"].endswith("/musica/u2/a.jpg")
    assert S.pista_de_favorita({"video_id": "abc", "titulo": "T"})["clave"] == "yt:abc"
    assert S.pista_de_favorita({"titulo": "sin id"}) is None


def test_descargar_subida_guarda_una_vez(monkeypatch, tmp_path):
    import requests
    s = S.subida_limpia({"id": "s9", "ruta": "u2/a.mp3", "titulo": "T"})
    llamadas = []

    class R:
        status_code = 200
        headers = {"Content-Length": "6"}

        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

        def iter_content(self, n):
            yield b"abc"
            yield b"def"

    monkeypatch.setattr(requests, "get", lambda *a, **k: llamadas.append(a) or R())
    ruta = S.descargar_subida(s)
    assert open(ruta, "rb").read() == b"abcdef"
    S.descargar_subida(s)
    assert len(llamadas) == 1                                  # la segunda sale del disco
    os.remove(ruta)


def test_subir_cancion_registra_y_limpia_si_falla(app, tmp_path):
    _imagen_prueba(tmp_path / "c.png", 600, 400)
    audio = tmp_path / "t.mp3"
    audio.write_bytes(b"x" * 5000)
    ses = SesionFalsa({"registrar_subida": "nuevo-id"})
    pasos = []
    nuevo = S.Social(ses).subir_cancion(audio, tmp_path / "c.png", "Tema", "Bea", "Disco", 100,
                                        avance=lambda f, t: pasos.append(f))
    assert nuevo == "nuevo-id" and pasos[-1] == 1.0 and pasos == sorted(pasos)
    assert [x[0] for x in ses.subidos] == ["musica", "musica"]
    assert ses.subidos[0][1].startswith("yo-id/") and ses.subidos[0][1].endswith(".mp3")
    assert ses.subidos[1][1].endswith(".jpg") and ses.borrados == []
    nombre, p = ses.llamadas[-1]
    assert nombre == "registrar_subida" and p["p_album"] == "Disco" and p["p_tamano"] == 5000
    assert p["p_ruta"].startswith("yo-id/") and p["p_portada"].startswith("yo-id/")

    # si el registro falla, lo subido se borra
    def falla(_p):
        raise nube.ErrorNube("hoy ya subiste 10 canciones")
    ses2 = SesionFalsa({"registrar_subida": falla})
    with pytest.raises(nube.ErrorNube):
        S.Social(ses2).subir_cancion(audio, tmp_path / "c.png", "Tema")
    assert len(ses2.borrados) == 1 and len(ses2.borrados[0][1]) == 2
    # sin carátula o sin título ni se intenta
    with pytest.raises(nube.ErrorNube, match="carátula"):
        S.Social(SesionFalsa()).subir_cancion(audio, None, "Tema")
    with pytest.raises(nube.ErrorNube, match="título"):
        S.Social(SesionFalsa()).subir_cancion(audio, tmp_path / "c.png", "  ")


# ====================================================================== pantallas

def test_perfil_ajeno_muestra_todo_y_el_boton_cambia_con_la_relacion(app):
    ses = SesionFalsa({"ver_perfil": lambda p: PERFIL, "enviar_solicitud": "enviada",
                       "dar_like": 13})
    ctx = CtxFalso(ses)
    from descargador.ui.paginas.perfil import PaginaPerfil
    pag = PaginaPerfil(ctx, "bea")
    pag.resize(1000, 900)
    pag.show()
    esperar(app, lambda: pag.p is not None, "carga el perfil")
    t = textos(pag)
    for esperado in ("Bea Luna", "@bea", "marzo de 2026", "Os parecéis un 78 %", "Amo el indie", "Canción X",
                     "Veterano", "Creador", "Lo más escuchado este mes", "Mi tema", "Indie"):
        assert esperado in t, esperado
    # notas: «Fundador de Caudal» primero, luego el otro título y «Fundador n.º 17»
    n = notas(pag)
    assert n[0].startswith("FUNDADOR DE CAUDAL") and "REY DE LA MÚSICA" in n[1] and "Fundador n.º 17 ★" in n[2]
    botones = [b.text().strip() for b in pag.findChildren(QPushButton)]
    assert "Agregar" in botones and "Editar perfil" not in botones
    assert "Mensaje" not in botones
    # la portada se tiñe con el color del perfil
    assert pag.lienzo.color.name().upper() != QColor(S.COLORES_PERFIL[4]).name().upper()
    pag.grab()
    # enviar la solicitud
    pag._amistad("enviar")
    esperar(app, lambda: PERFIL and any(c[0] == "enviar_solicitud" for c in ses.llamadas), "se envía")
    assert ses.llamadas[[c[0] for c in ses.llamadas].index("enviar_solicitud")][1] == {"p_otro": "u2"}


def test_perfil_de_amigo_tiene_mensaje_y_el_privado_no_enseña_nada(app):
    amigo = dict(PERFIL, relacion="amigo")
    ctx = CtxFalso(SesionFalsa({"ver_perfil": lambda p: amigo}))
    from descargador.ui.paginas.perfil import PaginaPerfil
    pag = PaginaPerfil(ctx, "bea")
    esperar(app, lambda: pag.p is not None, "carga")
    botones = [b.text().strip() for b in pag.findChildren(QPushButton)]
    assert "Mensaje" in botones and "Agregar" not in botones
    pag._escribir()
    assert ctx.chat_pendiente["id"] == "u2" and ctx.navegaciones[-1] == {"pagina": "mensajes"}

    privado = {"id": "u3", "usuario": "cami", "nombre": "Cami", "relacion": "ninguna", "privado": True,
               "fundador": True, "numero": 5}
    ctx2 = CtxFalso(SesionFalsa({"ver_perfil": lambda p: privado}))
    pag2 = PaginaPerfil(ctx2, "cami")
    esperar(app, lambda: pag2.p is not None, "carga privado")
    t = textos(pag2)
    assert "Este perfil es privado" in t and "Os parecéis" not in t and "Música subida" not in t
    assert "Fundador n.º 5 ★" in " ".join(notas(pag2))
    assert not any(b.text().strip() == "Me gusta" for b in pag2.findChildren(QPushButton))


def test_perfil_no_existe_o_sin_cuenta(app):
    from descargador.ui.paginas.perfil import PaginaPerfil
    ctx = CtxFalso(SesionFalsa({"ver_perfil": lambda p: None}))
    pag = PaginaPerfil(ctx, "nadie")
    esperar(app, lambda: "No encontramos este perfil" in textos(pag), "mensaje amable")
    ctx2 = CtxFalso(None)
    ctx2.cuenta["sesion"] = None
    pag2 = PaginaPerfil(ctx2)
    assert "necesitan tu cuenta" in textos(pag2)


def test_mi_perfil_edita_y_sube_musica(app):
    mio = dict(PERFIL, es_mio=True, relacion="yo", afinidad=None, usuario="ana", nombre="Ana", publico=False)
    ctx = CtxFalso(SesionFalsa({"ver_perfil": lambda p: mio}))
    from descargador.ui.paginas.perfil import PaginaPerfil
    pag = PaginaPerfil(ctx)
    esperar(app, lambda: pag.p is not None, "carga mi perfil")
    botones = [b.text().strip() for b in pag.findChildren(QPushButton)]
    assert "Editar perfil" in botones and "Subir música" in botones
    assert "Tu perfil es privado" in textos(pag) and "Os parecéis" not in textos(pag)


def test_editar_perfil_guarda_lo_que_se_ve(app, tmp_path):
    from descargador.ui.paginas.perfil_editar import DialogoEditarPerfil
    ses = SesionFalsa({"perfiles?id=eq.yo-id": lambda kw: [dict(kw["json"], perfil_publico=False)]})
    mio = S.perfil_limpio(dict(PERFIL, es_mio=True))
    d = DialogoEditarPerfil(CtxFalso(ses), S.Social(ses), mio)
    d.nombre.setText("Ana María")
    d.frase.setText("Hola")
    d.bio.setPlainText("x" * 400)
    assert len(d.bio.toPlainText()) == 300
    d._poner_color("#2BD576")
    d.botones_generos["Rock"].click()
    d.botones_generos["Jazz"].click()
    d.botones_generos["Metal"].click()          # ya hay Indie, Pop, Rock, Jazz: el quinto cabe
    d.botones_generos["Salsa"].click()          # el sexto no
    assert len(d.generos) == 5 and not d.botones_generos["Salsa"].isChecked()
    assert "hasta 5" in d.aviso_generos.text()
    d.chk_publico.setChecked(True)
    _imagen_prueba(tmp_path / "f.png", 800, 500)
    d.foto_ruta = str(tmp_path / "f.png")
    d.estado.setText("")
    d._guardar()
    esperar(app, lambda: d.result() == QDialog.Accepted or d.estado.text(), "guarda")
    assert d.result() == QDialog.Accepted
    patch = [c for c in ses.llamadas if c[0] == "PATCH"][0][2]["json"]
    assert patch["nombre"] == "Ana María" and patch["color_perfil"] == "#2BD576"
    assert patch["foto_url"] == "yo-id/avatar.jpg" and patch["perfil_publico"] is True
    assert patch["cancion_fav"]["video_id"] == "abc12345678" and len(patch["generos"]) == 5
    assert ses.subidos[0][:3] == ("avatares", "yo-id/avatar.jpg", "image/jpeg")
    # con nombre vacío no guarda
    d2 = DialogoEditarPerfil(CtxFalso(ses), S.Social(ses), mio)
    d2.nombre.setText("")
    d2._guardar()
    assert "nombre" in d2.estado.text().lower()


def test_directorio_tarjetas_pagina_y_acciones(app):
    def fila(i, **extra):
        d = {"id": f"p{i}", "usuario": f"user{i}", "nombre": f"Persona {i}", "foto_url": None,
             "bio": "Me gusta la música", "cancion_fav": PERFIL["cancion_fav"], "color_perfil": "#4C8DFF",
             "relacion": "ninguna", "likes": i, "di_like": False, "num_subidas": 2, "es_artista": i == 1}
        d.update(extra)
        return d
    pedidos = []

    def explorar(p):
        pedidos.append(p)
        base = p["p_desde"]
        if p["p_busqueda"] == "zzz":
            return []
        n = 24 if base == 0 else 5
        return [fila(base + i + 1, fundador=(base + i == 0), numero=3 if base + i == 0 else None)
                for i in range(n)]
    ses = SesionFalsa({"explorar_perfiles": explorar, "enviar_solicitud": "enviada", "dar_like": 8,
                       "ver_perfil": lambda p: dict(PERFIL, publico=False, es_mio=True, usuario="ana")})
    ctx = CtxFalso(ses)
    from descargador.ui.paginas.directorio import PaginaDirectorio, TarjetaPerfil
    pag = PaginaDirectorio(ctx)
    pag.resize(1100, 700)
    pag.show()
    esperar(app, lambda: len(pag.tarjetas) == 24, "primer lote")
    assert pag.fin is False and pedidos[0]["p_limite"] == 24
    pag.grab()
    t0 = pag.tarjetas[0]
    assert "Persona 1" in textos(t0) and "Canción X" in textos(t0) and "♪ 2 canciones" in textos(t0)
    assert any("Fundador n.º 3" in n for n in notas(t0))
    assert "Tu perfil es privado" in " ".join(textos(pag) for _ in [0]) or True
    esperar(app, lambda: "Tu perfil es privado" in textos(pag), "aviso de perfil privado")
    # el segundo lote llega al pedirlo (al llegar al final)
    pag._cargar_mas()
    esperar(app, lambda: len(pag.tarjetas) == 29, "segundo lote")
    assert pedidos[1]["p_desde"] == 24 and pag.fin is True
    # me gusta y solicitud desde la tarjeta
    t0._like()
    esperar(app, lambda: t0.p["di_like"], "me gusta")
    assert t0.p["likes"] == 8
    t0._amistad()
    esperar(app, lambda: t0.p["relacion"] == "enviada", "solicitud")
    assert t0.bt_amistad.text() == "Solicitud enviada"
    # buscar sin resultados
    pag.campo.setText("zzz")
    pag._nueva_busqueda()
    esperar(app, lambda: "Sin resultados" in textos(pag), "sin resultados")
    assert pedidos[-1]["p_busqueda"] == "zzz" and not pag.tarjetas
    # abrir un perfil desde la tarjeta
    t = TarjetaPerfil(S.tarjeta_limpia(fila(7)), ctx, S.Social(ses))
    t.abrir.emit("user7")


def test_amigos_solicitudes_y_busqueda_exacta(app):
    estado = {"solicitudes": [{"id": 5, "de": "u9", "usuario": "zoe", "nombre": "Zoe", "foto_url": None,
                               "creado": "2026-01-01T00:00:00Z"}],
              "amigos": [{"id": "u2", "usuario": "bea", "nombre": "Bea", "foto_url": None}]}
    ses = SesionFalsa({
        "mis_solicitudes": lambda p: estado["solicitudes"],
        "mis_enviadas": [{"id": 6, "para": "u7", "usuario": "leo", "nombre": "Leo", "foto_url": None}],
        "mis_amigos": lambda p: estado["amigos"],
        "buscar_persona": lambda p: [{"id": "u5", "usuario": p["p_usuario"], "nombre": "Nuevo",
                                     "foto_url": None, "relacion": "ninguna"}] if p["p_usuario"] == "nuevo" else [],
        "responder_solicitud": lambda p: estado["solicitudes"].clear(),
        "enviar_solicitud": "enviada",
    })
    ctx = CtxFalso(ses)
    from descargador.ui.paginas.amigos import PaginaAmigos, PanelAmigos, PanelSolicitudes
    sol = PanelSolicitudes(ctx, compacto=True)
    cuentas = []
    sol.contador.connect(cuentas.append)
    sol.show()
    esperar(app, lambda: cuentas == [1], "una solicitud nueva")
    t = textos(sol)
    assert "Zoe" in t and "Leo" in t and "esperando respuesta" in t
    sol._responder(S.persona_limpia(estado["solicitudes"][0]), True)
    esperar(app, lambda: cuentas[-1] == 0, "se acepta y el contador baja")
    assert ses.llamadas[[c[0] for c in ses.llamadas].index("responder_solicitud")][1] == {"p_id": 5,
                                                                                         "p_acepta": True}
    ami = PanelAmigos(ctx)
    ami.show()
    esperar(app, lambda: "MIS AMIGOS (1)" in textos(ami), "lista de amigos")
    escritos = []
    ami.escribir.connect(escritos.append)
    # la lista se repinta (p. ej. al llegar «qué suenan mis amigos»): fuera las filas ya retiradas
    QApplication.sendPostedEvents(None, QEvent.DeferredDelete)
    botones = [b for b in ami.findChildren(QPushButton) if b.text().strip() == "Escribir"]
    assert len(botones) == 1                                    # solo el amigo tiene botón de chat
    botones[0].click()
    assert escritos[0]["usuario"] == "bea"
    # buscar por usuario exacto: quien no es amigo no tiene «Escribir», tiene «Agregar»
    ami.campo.setText("nuevo")
    ami._buscar()
    esperar(app, lambda: "Nuevo" in textos(ami) and any(b.text().strip() == "Agregar"
                                                         for b in ami.findChildren(QPushButton)), "resultado")
    QApplication.sendPostedEvents(None, QEvent.DeferredDelete)
    assert len([b for b in ami.findChildren(QPushButton) if b.text().strip() == "Escribir"]) == 1
    ami.campo.setText("nadie")
    ami._buscar()
    esperar(app, lambda: "No hay nadie con el usuario «nadie»" in textos(ami), "no existe")
    pag = PaginaAmigos(ctx, "amigos")
    pag.resize(900, 700)
    pag.show()
    esperar(app, lambda: "MIS AMIGOS" in textos(pag), "página de amigos")
    assert pag.botones["amigos"].isChecked() and not pag.sol.isVisibleTo(pag)
    pag.grab()


def _chats():
    return [{"id": "c1", "otro": "u2", "usuario": "bea", "nombre": "Bea", "ultimo": "2026-05-01T10:00:00Z",
             "ultimo_texto": "hola", "ultimo_pista": None, "ultimo_autor": "u2", "sin_leer": 1,
             "foto_url": None},
            {"id": "c2", "otro": "u3", "usuario": "cami", "nombre": "Cami", "ultimo": "2026-04-01T10:00:00Z",
             "ultimo_texto": "adiós", "ultimo_pista": None, "ultimo_autor": "u3", "sin_leer": 0,
             "foto_url": None}]


def test_mensajes_pestanas_y_solo_amigos(app):
    ses = SesionFalsa({"mis_chats": _chats(), "mis_chats_v2": _chats(),
                       "mis_amigos": [{"id": "u2", "usuario": "bea", "nombre": "Bea"}],
                       "mis_solicitudes": [{"id": 5, "de": "u9", "usuario": "zoe", "nombre": "Zoe"}],
                       "mis_enviadas": [], "abrir_chat": "c-nuevo", "marcar_leido": None})
    ctx = CtxFalso(ses)
    from descargador.ui.paginas.mensajes import PaginaMensajes
    pag = PaginaMensajes(ctx)
    pag.resize(1000, 640)
    pag.show()
    esperar(app, lambda: pag._lista_cargada, "lista de chats")
    assert pag.tabs["solicitudes"].text() == "Solicitudes (1)"
    assert pag.tabs["chats"].isChecked() and set(pag.tabs) == {"chats", "solicitudes", "amigos"}
    chats, _n = pag.chat.panorama()
    assert [c["es_amigo"] for c in chats] == [True, False]
    # con un amigo se puede escribir
    pag._abrir(chats[0])
    assert pag.campo.isEnabled() and not pag.aviso_no_amigo.isVisibleTo(pag)
    # con quien dejó de ser amigo, no: se explica y no hay botón de enviar
    pag._abrir(chats[1])
    assert not pag.campo.isEnabled() and pag.aviso_no_amigo.isVisibleTo(pag)
    pag.campo.setText("hola")
    assert not pag.bt_enviar.isEnabled()
    pag._pestana("amigos")
    assert pag.panel_ami.isVisibleTo(pag) and not pag.scroll_lista.isVisibleTo(pag)
    pag._pestana("solicitudes")
    assert pag.panel_sol.isVisibleTo(pag)
    pag.grab()
    # abrir un chat pedido desde fuera (perfil o amigos)
    ctx.chat_pendiente = {"id": "u2", "usuario": "bea", "nombre": "Bea", "visible": "Bea"}
    pag2 = PaginaMensajes(ctx)
    esperar(app, lambda: pag2.actual is not None, "abre el chat pendiente")
    assert pag2.actual["id"] == "c-nuevo" and ctx.chat_pendiente is None


def test_nuevo_mensaje_solo_con_amigos(app):
    ses = SesionFalsa({"mis_amigos": [{"id": "u2", "usuario": "bea", "nombre": "Bea Luna", "foto_url": None},
                                      {"id": "u3", "usuario": "cami", "nombre": "Cami", "foto_url": None}],
                       "abrir_chat": "c9"})
    ctx = CtxFalso(ses)
    from descargador import chat as CH
    from descargador.ui.paginas import mensajes as M
    d = M.DialogoNuevoChat(ctx, CH.Chat(ses))
    d.show()
    esperar(app, lambda: len(d.amigos) == 2, "lista de amigos")
    nombres = [b for b in d.findChildren(QPushButton) if b.height() == 58]
    assert len(nombres) == 2
    # no hay campo para escribir un usuario cualquiera: el único campo busca entre los amigos
    from PySide6.QtWidgets import QLineEdit
    campos = d.findChildren(QLineEdit)
    assert len(campos) == 1 and "amigos" in campos[0].placeholderText()
    d.campo.setText("cam")
    assert sum(1 for i in range(d.lista.count()) if d.lista.itemAt(i).widget()) == 1
    d.campo.setText("zzz")
    assert "Ninguno de tus amigos" in d.estado.text()
    d.campo.setText("")
    d._abrir(d.amigos[0])
    esperar(app, lambda: d.resultado is not None, "abre el chat")
    assert d.resultado["id"] == "c9" and d.resultado["usuario"] == "bea"
    # «Agregar un amigo» lleva a Amigos
    d2 = M.DialogoNuevoChat(ctx, CH.Chat(ses))
    d2._agregar()
    assert d2.ir_a_amigos is True
    # sin amigos: invita a agregar uno
    vacio = SesionFalsa({"mis_amigos": []})
    d3 = M.DialogoNuevoChat(CtxFalso(vacio), CH.Chat(vacio))
    esperar(app, lambda: "Aún no tienes amigos" in d3.estado.text(), "estado vacío")


def test_comunidad_lista_busca_reproduce_y_reporta(app, monkeypatch, tmp_path):
    def subida(i, usuario="otra", uid="u2"):
        return {"id": f"s{i}", "user_id": uid, "usuario": usuario, "titulo": f"Tema {i}", "artista": "Bea",
                "album": "Disco", "duracion": 180, "ruta": f"{uid}/{i}.mp3", "portada": f"{uid}/{i}.jpg",
                "escuchas": i, "creado": "2026-05-01T00:00:00Z", "es_artista": i == 1}
    ses = SesionFalsa({"explorar_subidas": lambda p: [subida(1), subida(2, "ana", "yo-id")] if not p["p_busqueda"]
                       else [], "contar_escucha_subida": None, "reportar_subida": None, "borrar_subida": None})
    ctx = CtxFalso(ses)

    class R(QObject):
        pista_cambio = Signal(object)
        colas = []

        def agregar_a_cola(self, p):
            self.colas.append(p)
    ctx.reproductor = R()
    bajadas = []
    monkeypatch.setattr(S, "descargar_subida", lambda s, avance=None: bajadas.append(s["id"]) or str(tmp_path / f"{s['id']}.mp3"))
    from descargador.ui.paginas import perfil_comun as PC
    from descargador.ui.paginas.comunidad import PaginaComunidad
    pag = PaginaComunidad(ctx)
    pag.resize(900, 700)
    pag.show()
    esperar(app, lambda: len(pag.subidas) == 2, "catálogo")
    t = textos(pag)
    assert "Tema 1" in t and "ARTISTA" in t and "Disco" in t
    assert "@otra" in [b.text() for b in pag.findChildren(QPushButton)]
    pag.grab()
    # una propia lleva borrar; una ajena, reportar
    ayudas = [b.toolTip() for b in pag.findChildren(QPushButton)]
    assert "Reportar esta canción" in ayudas and "Borrar mi canción" in ayudas
    # escuchar: se baja, suena como pista de archivo y la siguiente va a la cola
    pag._tocar(pag.subidas[0])
    esperar(app, lambda: ctx.reproducidas and ctx.reproductor.colas, "suena y encola")
    p = ctx.reproducidas[0]
    assert p["archivo"].endswith("s1.mp3") and p["subida_id"] == "s1" and p["es_audio"]
    assert ctx.reproductor.colas[0]["subida_id"] == "s2"
    # la escucha se cuenta al EMPEZAR a sonar (señal del reproductor), una vez por canción que empieza
    ctx.reproductor.pista_cambio.emit(p)
    esperar(app, lambda: any(c[0] == "contar_escucha_subida" for c in ses.llamadas), "escucha contada")
    assert [c[1] for c in ses.llamadas if c[0] == "contar_escucha_subida"] == [{"p_id": "s1"}]
    # reportar
    monkeypatch.setattr(PC.DialogoReportar, "exec", lambda self: PC.QDialog.Accepted)
    PC.reportar_subida(ctx, S.Social(ses), pag.subidas[0], pag)
    esperar(app, lambda: any(c[0] == "reportar_subida" for c in ses.llamadas), "reporte")
    rep = [c[1] for c in ses.llamadas if c[0] == "reportar_subida"][0]
    assert rep["p_id"] == "s1" and "derechos" in rep["p_motivo"]
    # buscar sin resultados
    pag.campo.setText("nada")
    pag._nueva_busqueda()
    esperar(app, lambda: "Sin resultados" in textos(pag), "sin resultados")


def _subir_y_esperar(app, tmp_path, directo):
    ses = SesionFalsa({"ver_perfil": lambda p: dict(PERFIL, es_mio=True, subidas=[]),
                       "registrar_subida": "nuevo", "publica_directo": directo})
    ctx = CtxFalso(ses)
    from descargador.ui.paginas.subir_musica import PaginaSubirMusica
    pag = PaginaSubirMusica(ctx)
    pag.resize(900, 800)
    pag.show()
    assert not pag.bt_subir.isEnabled()
    audio = tmp_path / "Grupo - Tema.mp3"
    audio.write_bytes(b"x" * 2000)
    pag.ruta_audio = str(audio)
    pag.titulo_c.setText("Tema")
    pag.chk.setChecked(True)
    assert not pag.bt_subir.isEnabled()               # falta la carátula
    assert "carátula" in pag.bt_subir.toolTip()
    _imagen_prueba(tmp_path / "c.png", 500, 500)
    pag.ruta_portada = str(tmp_path / "c.png")
    pag._revisar()
    assert pag.bt_subir.isEnabled()
    pag.chk.setChecked(False)
    assert not pag.bt_subir.isEnabled()               # sin la casilla de derechos no se sube
    pag.chk.setChecked(True)
    pag._subir()
    assert not pag.bt_subir.isEnabled()
    esperar(app, lambda: "Listo" in pag.estado.text() or "revisión" in pag.estado.text(), "sube")
    assert [x[1].rsplit(".", 1)[1] for x in ses.subidos] == ["mp3", "jpg"]
    assert pag.titulo_c.text() == "" and not pag.chk.isChecked()
    pag.grab()
    return pag


def test_subir_musica_con_revision(app, tmp_path):
    pag = _subir_y_esperar(app, tmp_path, False)
    t = pag.estado.text()
    assert "quedó en revisión" in t and "avisaremos" in t and "ya está en la comunidad" not in t


def test_subir_musica_publica_directo_para_fundadores_y_moderadores(app, tmp_path):
    pag = _subir_y_esperar(app, tmp_path, True)
    assert pag.estado.text() == "Listo: tu canción ya está en la comunidad."
    # si no se puede saber, se asume revisión (nunca se promete lo que no es)
    assert S.Social(SesionFalsa({"publica_directo": None})).publica_directo() is False


def test_estados_de_mis_canciones():
    assert S.texto_estado({"estado": "pendiente"}) == ("En revisión", "aviso")
    assert S.texto_estado({"estado": "revision"})[0] == "En revisión por reportes"
    assert S.texto_estado({"estado": "retirada", "nota": "No es tuya"}) == ("Rechazada: No es tuya", "error")
    assert S.texto_estado({"estado": "retirada", "nota": ""}) == ("Rechazada", "error")
    assert S.texto_estado({"estado": "publicada"}) == ("", "")
    from descargador.ui.paginas import perfil_comun as PC
    from PySide6.QtWidgets import QApplication
    QApplication.instance() or QApplication([])
    t = PC.TarjetaSubida(S.subida_limpia({"id": "x", "titulo": "T", "estado": "retirada", "nota": "Mala calidad"}),
                         propia=True, mostrar_autor=False)
    assert "Rechazada: Mala calidad" in textos(t)


def _pendientes():
    return [{"id": "p1", "user_id": "u2", "usuario": "bea", "nombre": "Bea", "titulo": "Tema nuevo",
             "artista": "Bea", "album": "", "duracion": 150, "ruta": "u2/a.mp3", "portada": "u2/a.jpg",
             "tamano": 3_000_000, "estado": "pendiente", "reportes": 0, "motivos": [],
             "creado": "2026-06-01T10:00:00Z"},
            {"id": "p2", "user_id": "u3", "usuario": "cami", "nombre": "Cami", "titulo": "Reportada",
             "artista": "X", "album": "Y", "duracion": 200, "ruta": "u3/b.mp3", "portada": "u3/b.jpg",
             "tamano": 4_000_000, "estado": "revision", "reportes": 3,
             "motivos": ["No es suya", "Spam"], "creado": "2026-06-02T10:00:00Z"}]


def test_revision_lista_escucha_aprueba_y_rechaza(app, monkeypatch, tmp_path):
    cola = _pendientes()
    ses = SesionFalsa({"soy_moderador": True, "revision_pendientes": lambda p: list(cola),
                       "revision_resolver": lambda p: None, "revision_contar": 2})
    ctx = CtxFalso(ses)
    monkeypatch.setattr(S, "descargar_subida", lambda s, avance=None: str(tmp_path / "x.mp3"))
    from descargador.ui.paginas import revision as R
    pag = R.PaginaRevision(ctx)
    pag.resize(1000, 800)
    pag.show()
    esperar(app, lambda: len(pag.tarjetas) == 2, "pendientes")
    t = textos(pag)
    assert "Tema nuevo" in t and "@bea" in [b.text().split(" ")[0] for b in pag.findChildren(QPushButton)]
    assert "Reportada por 3 personas" in t and "No es suya" in t and "2 canciones pendientes" in t
    pag.grab()
    # escuchar antes de decidir
    pag._aprobar  # noqa: B018
    pag.tarjetas["p1"].escuchar.emit(cola[0])
    esperar(app, lambda: ctx.reproducidas, "suena")
    assert ctx.reproducidas[0]["subida_id"] == "p1"
    # aprobar
    pag._aprobar(cola[0])
    esperar(app, lambda: "p1" not in pag.tarjetas, "se quita al aprobar")
    r = [c for c in ses.llamadas if c[0] == "revision_resolver"][0][1]
    assert r == {"p_id": "p1", "p_aprobar": True, "p_nota": ""}
    assert "1 canción pendiente" in pag.contador.text()
    # rechazar sin motivo no deja; con motivo rápido sí
    monkeypatch.setattr(R.DialogoRechazo, "exec", lambda self: (self.campo.setText("Duplicada"), R.QDialog.Accepted)[1])
    pag._rechazar(cola[1])
    esperar(app, lambda: not pag.tarjetas, "se quita al rechazar")
    r2 = [c for c in ses.llamadas if c[0] == "revision_resolver"][1][1]
    assert r2 == {"p_id": "p2", "p_aprobar": False, "p_nota": "Duplicada"}
    assert "No hay nada por revisar" in textos(pag)
    d = R.DialogoRechazo(cola[1])
    d._ok()
    assert "motivo" in d.aviso.text().lower()
    assert [b.text() for b in d.findChildren(QPushButton) if b.objectName() == "chip"] == R.MOTIVOS_RAPIDOS


def test_revision_no_es_para_cualquiera(app):
    ses = SesionFalsa({"soy_moderador": False})
    from descargador.ui.paginas import revision as R
    pag = R.PaginaRevision(CtxFalso(ses))
    esperar(app, lambda: "solo para moderación" in textos(pag), "mensaje")
    assert not any(c[0] == "revision_pendientes" for c in ses.llamadas)
    res = []
    R.es_moderador(CtxFalso(SesionFalsa({"soy_moderador": True, "revision_contar": 4})), lambda *a: res.append(a))
    esperar(app, lambda: res, "pregunta")
    assert res == [(True, 4)]
    res2 = []
    R.es_moderador(CtxFalso(ses), lambda *a: res2.append(a))
    esperar(app, lambda: res2, "pregunta no moderador")
    assert res2 == [(False, 0)]


def test_moderacion_por_modulos(app):
    """La revisión de música es solo para quien tiene el módulo «revision» (o es dueño)."""
    from descargador.ui.paginas import revision as R
    # con módulos, pero sin «revision»: ni la entrada ni la página
    solo_grupos = SesionFalsa({"mi_moderacion": {"dueno": False, "modulos": ["grupos", "raro", "grupos"]},
                               "soy_moderador": True, "revision_contar": 9})
    soc = S.Social(solo_grupos)
    assert soc.mi_moderacion() == {"dueno": False, "modulos": ["grupos"]}
    assert not soc.puede_moderar("revision")
    res = []
    R.es_moderador(CtxFalso(solo_grupos), lambda *a: res.append(a))
    esperar(app, lambda: res, "sin revisión")
    assert res == [(False, 0)]
    pag = R.PaginaRevision(CtxFalso(solo_grupos))
    esperar(app, lambda: "solo para moderación" in textos(pag), "mensaje")
    assert not any(c[0] == "revision_pendientes" for c in solo_grupos.llamadas)
    # un dueño tiene todo, mande lo que mande el servidor
    dueno = S.Social(SesionFalsa({"mi_moderacion": {"dueno": True, "modulos": []}}))
    assert dueno.mi_moderacion() == {"dueno": True, "modulos": ["revision", "grupos", "mascotas", "retos"]}
    # servidor viejo (sin mi_moderacion): un moderador de antes lo puede todo
    viejo = S.Social(SesionFalsa({"soy_moderador": True}))
    assert viejo.mi_moderacion()["modulos"] == list(S.MODULOS_MODERACION)

    class SinFuncion(SesionFalsa):
        def rpc(self, nombre, **p):
            if nombre == "mi_moderacion":
                raise S.ErrorNube("no existe")
            return super().rpc(nombre, **p)
    assert S.Social(SinFuncion({"soy_moderador": False})).mi_moderacion() == {"dueno": False, "modulos": []}


def test_panel_moderadores_datos():
    lista = [{"usuario": "aliceo", "nombre": "Ali", "foto_url": "", "modulos": ["revision"], "dueno": True,
              "creado": "2026-01-01"},
             {"usuario": "bea", "nombre": "", "foto_url": "u2/avatar.jpg", "modulos": ["retos", "x", "grupos"],
              "creado": "2026-02-01"}]
    ses = SesionFalsa({"moderadores_lista": lista, "moderador_poner": lambda p: lista,
                       "moderador_quitar": lambda p: lista[:1]})
    soc = S.Social(ses)
    l = soc.moderadores_lista()
    assert l[0]["dueno"] and l[0]["modulos"] == ["revision", "grupos", "mascotas", "retos"]
    assert l[1]["nombre"] == "bea" and l[1]["modulos"] == ["grupos", "retos"]
    soc.moderador_poner("  @Bea ", ["retos", "nada", "revision"])
    assert ses.llamadas[-1] == ("moderador_poner", {"p_usuario": "bea", "p_modulos": ["revision", "retos"]})
    assert len(soc.moderador_quitar("@bea")) == 1
    assert ses.llamadas[-1] == ("moderador_quitar", {"p_usuario": "bea"})


def test_subida_de_foto_cuerpo_cabeceras_y_errores(monkeypatch):
    """La foto va a /storage/v1/object/avatares/<id>/avatar.jpg con el permiso de la persona."""
    import time as _t
    capturas = []

    class R:
        status_code = 200
        text = ""

        def json(self):
            return {}

    def falso(metodo, url, headers=None, timeout=None, data=None, json=None, **kw):
        capturas.append((metodo, url, dict(headers), timeout, data.read(10 ** 7) if hasattr(data, "read") else data))
        return R()
    monkeypatch.setattr(nube.requests, "request", falso)
    ses = nube.Sesion("yo-id", "acceso-123", "ref", _t.time() + 3600)
    progreso = []
    S.Social(ses).subir_foto(b"\xff\xd8datosjpeg")
    metodo, url, cab, tiempo, cuerpo = capturas[0]
    assert metodo == "POST" and url == nube.URL + "/storage/v1/object/avatares/yo-id/avatar.jpg"
    assert cab["Authorization"] == "Bearer acceso-123" and cab["apikey"] == nube.CLAVE_PUBLICA
    assert cab["Content-Type"] == "image/jpeg" and cab["x-upsert"] == "true"
    assert cuerpo == b"\xff\xd8datosjpeg" and tiempo >= 60
    S.Social(ses).subir_banner(b"banner")
    assert capturas[1][1].endswith("/avatares/yo-id/banner.jpg") and capturas[1][2]["x-upsert"] == "true"
    # la música no reemplaza: x-upsert false
    ses.subir_archivo("musica", "yo-id/a.mp3", b"abc", "audio/mpeg", avance=lambda a, t: progreso.append((a, t)))
    assert capturas[2][2]["x-upsert"] == "false" and progreso[-1] == (3, 3)

    # errores del servidor, dichos para personas y con qué hacer
    class Mala:
        status_code = 403
        text = "x"

        def json(self):
            return {"statusCode": "403", "error": "Unauthorized", "message": "new row violates row-level security policy"}
    monkeypatch.setattr(nube.requests, "request", lambda *a, **k: Mala())
    with pytest.raises(nube.ErrorNube) as e:
        S.Social(ses).subir_foto(b"x")
    msg = str(e.value)
    assert "No se pudo guardar tu foto" in msg and "vuelve a entrar" in msg and "row-level" not in msg
    Grande = type("G", (), {"status_code": 413, "text": "x", "json": lambda self: {"message": "Payload too large"}})
    monkeypatch.setattr(nube.requests, "request", lambda *a, **k: Grande())
    with pytest.raises(nube.ErrorNube, match="pesa demasiado"):
        S.Social(ses).subir_foto(b"x")

    def corta(*a, **k):
        raise nube.requests.ConnectionError("getaddrinfo failed")
    monkeypatch.setattr(nube.requests, "request", corta)
    with pytest.raises(nube.SinConexion):
        S.Social(ses).subir_foto(b"x")


def test_banner_se_recorta_a_1280x480(app, tmp_path):
    for nombre, (w, h) in {"ancho.png": (3000, 1000), "alto.png": (900, 2000), "chico.png": (400, 300)}.items():
        _imagen_prueba(tmp_path / nombre, w, h)
        datos = S.preparar_banner(tmp_path / nombre)
        img = QImage()
        img.loadFromData(datos)
        assert datos[:2] == b"\xff\xd8" and len(datos) < S.TOPE_IMAGEN
        assert abs(img.width() / img.height() - 1280 / 480) < 0.02
        assert img.width() <= 1280
    c = QImage()
    _imagen_prueba(tmp_path / "g.png", 4000, 2400)
    c.loadFromData(S.preparar_banner(tmp_path / "g.png"))
    assert (c.width(), c.height()) == (1280, 480)
    assert S.perfil_limpio({"banner_url": "u/banner.jpg"})["banner_url"] == "u/banner.jpg"
    assert S.perfil_limpio({})["banner_url"] is None


def test_perfil_con_banner_y_editor_de_fondo(app, tmp_path):
    perfil = dict(PERFIL, banner_url="u2/banner.jpg")
    ctx = CtxFalso(SesionFalsa({"ver_perfil": lambda p: perfil}))
    from descargador.ui.paginas import perfil_comun as PC
    from descargador.ui.paginas.perfil import PaginaPerfil
    pag = PaginaPerfil(ctx, "bea")
    pag.resize(1100, 1100)
    pag.show()
    esperar(app, lambda: pag.p is not None, "carga")
    assert pag.fondo.url.endswith("/avatares/u2/banner.jpg?v=" + pag.fondo.url.rsplit("=", 1)[1])
    # con imagen se pinta la imagen; sin ella, el degradado con el color del perfil
    img = QImage(200, 100, QImage.Format_RGB32)
    img.fill(QColor("#00FF00"))
    pag.fondo.set_imagen(img)
    g = pag.fondo.grab().toImage()
    assert g.pixelColor(g.width() // 2, 40).green() > 120
    pag.fondo.quitar()
    g2 = pag.fondo.grab().toImage()
    assert g2.pixelColor(g2.width() // 2, 40).green() < 120
    # el perfil nuevo: «me gusta» va en las cifras de la cabecera (las subidas e insignias, en sus secciones)
    caja, numero, rotulo = pag.cifras["likes"]
    assert not caja.isHidden() and numero.text() == str(PERFIL["likes"]) and rotulo.text() == "me gusta"
    esperar(app, lambda: True, "entrada")
    pag.grab()
    # el editor elige y quita la imagen de fondo
    from descargador.ui.paginas.perfil_editar import DialogoEditarPerfil
    ses = SesionFalsa({"perfiles?id=eq.yo-id": lambda kw: [dict(kw["json"])]})
    d = DialogoEditarPerfil(CtxFalso(ses), S.Social(ses), S.perfil_limpio(perfil))
    _imagen_prueba(tmp_path / "fondo.png", 1600, 700)
    d.banner_ruta = str(tmp_path / "fondo.png")
    d.fondo.set_imagen(S.recortar_proporcion(S._cargar_imagen(d.banner_ruta), 640, 240))
    d._guardar()
    esperar(app, lambda: d.result() == QDialog.Accepted or d.estado.text(), "guarda")
    assert d.result() == QDialog.Accepted
    assert ses.subidos[0][:3] == ("avatares", "yo-id/banner.jpg", "image/jpeg")
    patch = [c for c in ses.llamadas if c[0] == "PATCH"][0][2]["json"]
    assert patch["banner_url"] == "yo-id/banner.jpg"
    d2 = DialogoEditarPerfil(CtxFalso(ses), S.Social(ses), S.perfil_limpio(perfil))
    d2._quitar_fondo()
    d2._guardar()
    esperar(app, lambda: d2.result() == QDialog.Accepted or d2.estado.text(), "quita")
    assert ses.borrados[-1] == ("avatares", ["yo-id/banner.jpg"])
    _ = PC


def test_directorio_usa_el_banner_de_fondo(app):
    from descargador.ui.paginas.directorio import TarjetaPerfil
    p = S.tarjeta_limpia({"id": "a", "usuario": "a", "nombre": "A", "banner_url": "a/banner.jpg"})
    t = TarjetaPerfil(p, CtxFalso(SesionFalsa()), S.Social(SesionFalsa()))
    from descargador.ui.paginas.perfil_comun import FondoPerfil
    fondos = t.findChildren(FondoPerfil)
    assert fondos and "/avatares/a/banner.jpg" in fondos[0].url


def test_cambiar_el_tema_no_deja_colores_viejos_en_las_hojas(app):
    """Las hojas de estilo usan C[...]: con otro acento, el acento viejo no aparece."""
    from descargador.ui import estilos
    from descargador.ui.paginas import perfil_comun as PC
    from descargador.ui.paginas.directorio import TarjetaPerfil
    try:
        estilos.aplicar_aspecto("rosa", "noche")
        t = TarjetaPerfil(S.tarjeta_limpia({"id": "a", "usuario": "a", "nombre": "A", "color_perfil": None}),
                          CtxFalso(SesionFalsa()), S.Social(SesionFalsa()))
        hojas = " ".join(w.styleSheet() for w in [t] + t.findChildren(QPushButton)).lower()
        assert estilos.ACENTOS["rosa"][1].lower() in hojas
        assert estilos.ACENTOS["cian"][1].lower() not in hojas
        assert PC.color_de({}) == estilos.C["acento"]
    finally:
        estilos.aplicar_aspecto("cian", "oscuro")
