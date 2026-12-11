# -*- coding: utf-8 -*-
"""El perfil social nuevo en el escritorio (notas, presentación, racha, vitrina, mural, visitas, ánimo,
progreso, cumpleaños y tarjeta para historias), igual que en la app.

Sin internet ni ventanas (Qt offscreen): la sesión de la nube es un doble que contesta lo que
contestaría supabase/perfil_social.sql. También se prueba que, si la nube aún no tiene esas
funciones, el perfil se ve como siempre y nada se rompe.
"""

import os
import sys
import tempfile
import time
from datetime import date, datetime, timedelta, timezone

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ["APPDATA"] = tempfile.mkdtemp(prefix="caudal_pruebas_")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, Signal  # noqa: E402
from PySide6.QtWidgets import QApplication, QCheckBox, QLabel, QPushButton  # noqa: E402

from descargador import nube  # noqa: E402
from descargador import perfil_social as PS  # noqa: E402


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture(autouse=True)
def sin_internet_para_imagenes(monkeypatch):
    from descargador.ui import imagenes
    monkeypatch.setattr(imagenes, "_leer", lambda url: b"")


# ====================================================================== dobles
class SesionFalsa:
    user_id = "yo-id"
    access = "token"

    def __init__(self, datos=None):
        self.datos = datos or {}
        self.llamadas = []

    def rpc(self, nombre, **p):
        self.llamadas.append((nombre, p))
        r = self.datos.get(nombre)
        if isinstance(r, Exception):
            raise r
        return r(p) if callable(r) else r

    def nombres(self):
        return [n for n, _p in self.llamadas]

    def params(self, nombre):
        return [p for n, p in self.llamadas if n == nombre]


class AjustesFalsos(dict):
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.guardados = 0

    def __getitem__(self, k):
        return self.get(k)

    def guardar(self):
        self.guardados += 1


class ReproductorFalso(QObject):
    estado_cambio = Signal(str)
    pista_cambio = Signal(object)

    def __init__(self, estado="parado", actual=None):
        super().__init__()
        self.estado = estado
        self.actual = actual
        self.tramos = []
        self.pausas = 0
        self.devueltas = []
        self.cola = ["lo-mio"]

    def probar_tramo(self, pista, inicio, segundos=12.0, contexto=None, aviso_fin=""):
        self.tramos.append((pista["video_id"], inicio, segundos, contexto, aviso_fin))
        self.actual = pista
        self.estado = "sonando"
        self.pista_cambio.emit(pista)
        self.estado_cambio.emit("sonando")

    def pausar(self):
        self.pausas += 1
        self.estado = "pausa"

    def soltar_tramo(self):
        return True

    def recordar_cola(self):
        return {"cola": list(self.cola), "actual": self.actual}

    def devolver_cola(self, foto):
        self.devueltas.append(foto)
        self.actual = (foto or {}).get("actual")
        self.estado = "parado"
        self.pista_cambio.emit(self.actual)


class CtxFalso(QObject):
    aviso = Signal(str)

    def __init__(self, sesion, usuario="ana", reproductor=None, ajustes=None):
        super().__init__()
        self.cuenta = {"usuario": usuario, "nombre": "Ana", "sesion": sesion}
        self.avisos = []
        self.aviso.connect(self.avisos.append)
        self.navegaciones = []
        self.reproducidas = []
        self.reproductor = reproductor
        self.ajustes = ajustes if ajustes is not None else AjustesFalsos()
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


def dejar_correr(app, segundos=0.3):
    fin = time.time() + segundos
    while time.time() < fin:
        app.processEvents()
        time.sleep(0.02)


def textos(widget):
    return " | ".join(l.text() for l in widget.findChildren(QLabel))


def botones(widget):
    return [b.text().strip() for b in widget.findChildren(QPushButton)]


# ====================================================================== datos de ejemplo
def _iso(d):
    return d.astimezone(timezone.utc).isoformat()


AHORA = datetime.now(timezone.utc)
CANCION = {"video_id": "abc12345678", "titulo": "Canción X", "artista": "Grupo Y", "miniatura": "http://x/y.jpg"}
OTRA = {"video_id": "zzz98765432", "titulo": "Otra", "artista": "Banda Z", "miniatura": ""}

NOTA_BEA = {"id": 7, "cancion": CANCION, "texto": "Para bailar", "creado": _iso(AHORA - timedelta(hours=3)),
            "vence": _iso(AHORA + timedelta(hours=21)), "es_mia": False, "mi_reaccion": None,
            "total_reacciones": 2, "reacciones": []}

SOCIAL_BEA = {
    "es_mio": False, "nota": NOTA_BEA,
    "presentacion": dict(CANCION, inicio=60, de_portada=False),
    "racha": {"actual": 12, "record": 30}, "animo": {"emoji": "🔥", "color": "#FF7A45"},
    "vitrina": [{"tipo": "cancion", **OTRA}, {"tipo": "lista", "id": "l-1", "nombre": "Verano", "total": 9,
                                              "miniatura": "", "publica": True}],
    "mural_abierto": True, "puedo_escribir_mural": True, "cumple_hoy": True, "completo": False, "aro": True,
    "pasos": None, "ocultar_visitas": False, "usar_aro_completo": True,
    # Bea es donadora: la nube (perfil_v2.sql) avisa que su presentación puede sonar sola
    "suena_sola": True, "dueno_premium": True, "amigos": 4,
}

PERFIL_BEA = {"id": "u2", "usuario": "bea", "nombre": "Bea Luna", "foto_url": None, "bio": "Amo el indie",
              "frase": "", "cancion_fav": None, "artista_fav": "", "generos": [], "color_perfil": "#FF5C8A",
              "creado": "2026-03-04T10:00:00Z", "relacion": "amigo", "es_mio": False, "publico": True,
              "mostrar_top": True, "top_artistas": [], "top_canciones": [], "insignias": [],
              "afinidad": None, "likes": 3, "es_artista": False, "di_like": False, "subidas": [],
              "privado": False, "marco": "ninguno"}

MURAL_BEA = {"abierto": True, "puedo_escribir": True, "cumple_hoy": True, "entradas": [
    {"id": 31, "cancion": OTRA, "autor": {"usuario": "cami", "nombre": "Cami"}, "mensaje": "¡Feliz cumple!",
     "de_cumple": True, "creado": _iso(AHORA - timedelta(hours=2)), "es_mia": False, "puedo_borrar": False},
    {"id": 32, "cancion": CANCION, "autor": {"usuario": "ana", "nombre": "Ana"}, "mensaje": "",
     "de_cumple": False, "creado": _iso(AHORA - timedelta(days=2)), "es_mia": True, "puedo_borrar": True},
]}

ACTIVIDAD = {"dias": 7, "visitas": 3, "escuchas": 1, "reacciones": 2, "personas": [
    {"usuario": "bea", "nombre": "Bea Luna", "tipos": ["visita", "reaccion_nota"],
     "ultimo": _iso(AHORA - timedelta(hours=5))}]}


def _perfil_de(p):
    """`ver_perfil` del doble: lo que pida."""
    return PERFIL_BEA


def _social_completo(extra=None):
    datos = {"ver_perfil": lambda p: PERFIL_BEA, "perfil_social": lambda p: SOCIAL_BEA,
             "mural_de": lambda p: MURAL_BEA, "registrar_visita_perfil": True, "registrar_escucha_perfil": True}
    datos.update(extra or {})
    return datos


# ====================================================================== capa de datos
def test_limpieza_de_lo_que_llega():
    ps = PS.perfil_social_limpio(SOCIAL_BEA)
    assert ps["nota"]["texto"] == "Para bailar" and ps["nota"]["cancion"]["video_id"] == "abc12345678"
    assert ps["presentacion"]["inicio"] == 60 and ps["racha"] == {"actual": 12, "record": 30}
    assert ps["animo"] == {"emoji": "🔥", "color": "#FF7A45"}
    assert [x["tipo"] for x in ps["vitrina"]] == ["cancion", "lista"]
    assert PS.perfil_social_limpio(None) is None and PS.perfil_social_limpio("raro") is None
    # basura: emoji que no es de la lista, color que no es color, canción sin id
    raro = PS.perfil_social_limpio({"animo": {"emoji": "💩", "color": "rojo"}, "nota": {"id": 1, "cancion": {}},
                                    "vitrina": [{"tipo": "lista"}, {"tipo": "cancion", "video_id": "!!"}] * 3})
    assert raro["animo"] is None and raro["nota"] is None and raro["vitrina"] == []
    # textos cortados al tope
    largo = PS.nota_limpia(dict(NOTA_BEA, texto="x" * 200))
    assert len(largo["texto"]) == PS.MAX_TEXTO_NOTA
    assert PS.texto_horas(PS.horas_restantes(PS.nota_limpia(NOTA_BEA))) in ("Quedan 21 horas", "Quedan 20 horas")
    assert PS.texto_racha({"actual": 1}) == "1 día seguido"
    a = PS.actividad_limpia(ACTIVIDAD)
    assert PS.hay_algo(a) and PS.frase_actividad(a).startswith("Esta semana 3 personas vieron tu perfil")
    assert PS.resumen_visita(a["personas"][0]) == "vio tu perfil y reaccionó a tu nota"
    assert not PS.hay_algo(PS.actividad_limpia({"visitas": 0}))
    # el ánimo tiñe el color del perfil, sin ánimo queda igual
    assert PS.color_con_animo("#FF5C8A", None) == "#FF5C8A"
    assert PS.color_con_animo("#000000", {"color": "#FFFFFF"}).upper() != "#000000"


def test_aviso_semanal_una_vez_por_semana_y_presentaciones_apagables():
    aj = AjustesFalsos()
    lunes = date(2026, 11, 30)
    assert PS.toca_resumen(aj, "yo", lunes) is True
    assert PS.toca_resumen(aj, "yo", lunes + timedelta(days=3)) is False      # misma semana
    assert PS.toca_resumen(aj, "otra", lunes) is True                         # otra cuenta, la suya
    assert PS.toca_resumen(aj, "yo", lunes + timedelta(days=7)) is True       # semana siguiente
    assert PS.toca_resumen(None, "yo") is False
    assert PS.presentaciones_suenan(aj) is True
    PS.poner_presentaciones_suenan(aj, False)
    assert PS.presentaciones_suenan(aj) is False and aj.guardados >= 4


def test_api_degrada_sin_el_sql_y_sin_red():
    sin_funcion = nube.ErrorNube("Could not find the function public.perfil_social")
    api = PS.PerfilSocialApi(SesionFalsa({n: sin_funcion for n in (
        "perfil_social", "notas_amigos", "actividad_mi_perfil", "mural_de", "revisar_perfil_completo",
        "registrar_visita_perfil", "registrar_escucha_perfil")}))
    assert api.de("bea") is None and api.notas_amigos() == [] and api.actividad() is None
    assert api.mural("bea") is None and api.revisar_completo() is None
    assert api.registrar_visita("bea") is False and api.registrar_escucha("bea", "nota") is False
    # escribir sí avisa (el usuario pulsó algo y hay que decirle que no se pudo)
    with pytest.raises(nube.ErrorNube):
        PS.PerfilSocialApi(SesionFalsa({"publicar_nota": sin_funcion})).publicar_nota(CANCION, "hola")
    # sin internet, leer también avisa (para que se vea «sin conexión» y no un perfil a medias)
    with pytest.raises(nube.SinConexion):
        PS.PerfilSocialApi(SesionFalsa({"perfil_social": nube.SinConexion("sin red")})).de("bea")
    # la visita y la escucha nunca lanzan, ni sin red
    api2 = PS.PerfilSocialApi(SesionFalsa({"registrar_visita_perfil": nube.SinConexion("x")}))
    assert api2.registrar_visita("bea") is False


def test_api_manda_lo_que_pide_el_sql():
    ses = SesionFalsa({"publicar_nota": lambda p: dict(NOTA_BEA, es_mia=True, texto=p["p_texto"]),
                       "reaccionar_nota": lambda p: dict(NOTA_BEA, mi_reaccion=p["p_emoji"] or None),
                       "guardar_perfil_social": lambda p: SOCIAL_BEA, "dejar_en_mural": 99,
                       "borrar_de_mural": True, "registrar_visita_perfil": True})
    api = PS.PerfilSocialApi(ses)
    n = api.publicar_nota(dict(CANCION, sobra="x"), "  hola   mundo  ")
    p = ses.params("publicar_nota")[0]
    assert p["p_cancion"] == {k: CANCION[k] for k in ("video_id", "titulo", "artista", "miniatura")}
    assert n["es_mia"] and p["p_texto"].strip() == p["p_texto"]
    assert api.reaccionar(7, "🔥")["mi_reaccion"] == "🔥"
    assert api.reaccionar(7, None)["mi_reaccion"] is None and ses.params("reaccionar_nota")[-1]["p_emoji"] == ""
    api.guardar_animo({"emoji": "😊", "color": "#7CFFB2"})
    api.guardar_presentacion({"cancion": PS.cancion_limpia(CANCION), "inicio": 9999})
    api.guardar_vitrina([PS.pieza_vitrina({"tipo": "lista", "id": "l-1"})] * 5)
    cambios = [x["p_cambios"] for x in ses.params("guardar_perfil_social")]
    assert cambios[0] == {"animo_emoji": "😊", "animo_color": "#7CFFB2"}
    assert cambios[1]["presentacion"]["inicio"] == PS.MAX_INICIO
    assert cambios[2]["vitrina"] == [{"tipo": "lista", "id": "l-1"}] * PS.MAX_VITRINA
    api.dejar_en_mural("@Bea", CANCION, "m" * 500)
    d = ses.params("dejar_en_mural")[0]
    assert d["p_usuario"] == "bea" and len(d["p_mensaje"]) == PS.MAX_MENSAJE_MURAL
    assert api.borrar_de_mural(31) is True and api.registrar_visita("Bea") is True


# ====================================================================== página del perfil
def _abrir(app, ses, usuario="bea", **kw):
    from descargador.ui.paginas.perfil import PaginaPerfil
    ctx = CtxFalso(ses, **kw)
    pag = PaginaPerfil(ctx, usuario)
    pag.resize(1100, 1000)
    pag.show()
    esperar(app, lambda: pag.p is not None, "carga el perfil")
    app.processEvents()
    return ctx, pag


def test_perfil_ajeno_con_todo_lo_social(app):
    ses = SesionFalsa(_social_completo())
    ctx, pag = _abrir(app, ses)
    from descargador.ui.paginas import perfil_social_ui as PSU
    assert pag.ps is not None and pag.burbuja is not None and pag.burbuja.isVisible()
    assert pag.aro is not None                                        # Aro Caudal sin marco de donador
    assert pag.chip_animo is not None and pag.chip_animo.text() == "🔥  Con todo"
    assert pag.llama is not None and pag.llama.racha["actual"] == 12
    t = textos(pag)
    assert "¡Hoy cumple Bea Luna!" in t and "Dedícale una canción en su mural" in t
    assert "Su vitrina" in t and "Otra" in t and "Verano" in t
    assert "SU PRESENTACIÓN" in t or "SONANDO SU PRESENTACIÓN" in t
    esperar(app, lambda: pag.mural is not None and pag.mural.mural is not None, "carga el mural")
    t = textos(pag)
    assert "Su mural" in t and "“¡Feliz cumple!”" in t and "Cami · por su cumple" in " ".join(t.split(" | "))
    assert "Dedicarle una canción" in botones(pag)
    # la visita se anota una sola vez, aunque se vuelva a pintar
    esperar(app, lambda: "registrar_visita_perfil" in ses.nombres(), "anota la visita")
    pag._pintar(pag.p)
    dejar_correr(app, 0.2)
    assert ses.nombres().count("registrar_visita_perfil") == 1
    assert ses.params("registrar_visita_perfil")[0] == {"p_usuario": "bea"}
    # «Mi perfil» no sale en el ajeno
    assert not pag.findChildren(PSU.ProgresoPerfil) and not pag.findChildren(PSU.TarjetaVisitas)
    pag.grab()


def test_perfil_sin_el_sql_se_ve_como_siempre(app):
    falta = nube.ErrorNube("Could not find the function")
    ses = SesionFalsa({"ver_perfil": lambda p: PERFIL_BEA, "perfil_social": falta, "mural_de": falta,
                       "registrar_visita_perfil": falta})
    ctx, pag = _abrir(app, ses)
    from descargador.ui.paginas import perfil_social_ui as PSU
    dejar_correr(app, 0.3)
    assert pag.ps is None and pag.burbuja is None and pag.franja is None and pag.mural is None
    assert not pag.findChildren(PSU.VitrinaMusical) and not pag.findChildren(PSU.FranjaPresentacion)
    t = textos(pag)
    assert "Bea Luna" in t and "Amo el indie" in t and "Su mural" not in t
    assert ctx.avisos == []                         # ni un error a la vista


def test_perfil_privado_no_enseña_lo_social(app):
    privado = dict(PERFIL_BEA, privado=True, relacion="ninguna")
    ses = SesionFalsa(_social_completo({"ver_perfil": lambda p: privado}))
    ctx, pag = _abrir(app, ses)
    assert pag.burbuja is None and pag.franja is None
    assert "Este perfil es privado" in textos(pag) and "Su vitrina" not in textos(pag)


def test_mi_perfil_progreso_visitas_e_invitaciones(app):
    mio = dict(PERFIL_BEA, es_mio=True, relacion="yo", usuario="ana", nombre="Ana", publico=False)
    social = dict(SOCIAL_BEA, es_mio=True, nota=None, presentacion=None, animo=None, vitrina=[], cumple_hoy=False,
                  aro=False, racha={"actual": 0, "record": 4},
                  pasos={"foto": True, "descripcion": True, "nota": False, "vitrina": False,
                         "presentacion": False, "animo": True})
    ses = SesionFalsa({"ver_perfil": lambda p: mio, "perfil_social": lambda p: social,
                       "actividad_mi_perfil": lambda p: ACTIVIDAD, "revisar_perfil_completo": {"completo": False},
                       "mural_de": lambda p: dict(MURAL_BEA, puedo_escribir=False),
                       "guardar_perfil_social": lambda p: dict(social, animo={"emoji": "😊", "color": "#7CFFB2"})})
    ctx, pag = _abrir(app, ses, usuario="ana")
    from descargador.ui.paginas import perfil_social_ui as PSU
    assert ses.nombres().index("revisar_perfil_completo") < ses.nombres().index("perfil_social")
    assert "registrar_visita_perfil" not in ses.nombres()           # el mío no cuenta visitas
    t = textos(pag)
    assert "Tu perfil al 50 %" in t and "Complétalo y gana el Aro Caudal para tu foto." in t
    assert "Tu semana en Caudal" in t and "les gustó tu nota" in t
    assert "Canción de presentación" in t and "Presume tu música" in t and "Mi vitrina" in t
    assert pag.burbuja is not None and pag.burbuja.invitar and pag.burbuja.nota is None
    assert "Tu ánimo" in pag.chip_animo.text()
    assert pag.llama is not None and not pag.llama.viva                 # racha a 0: llama gris, solo en el mío
    esperar(app, lambda: pag.mural is not None and pag.mural.mural is not None, "mi mural")
    assert "Cerrar mi mural" in botones(pag) and "Mi mural" in textos(pag)
    # un paso pendiente lleva a donde se hace
    llamado = []
    pag._elegir_animo = lambda: llamado.append("animo")
    pag._paso("animo")
    assert llamado == ["animo"]
    # guardar el ánimo repinta con el color nuevo
    color_antes = pag.lienzo.color.name()
    pag._guardar_social(pag.api.guardar_animo, {"emoji": "😊", "color": "#7CFFB2"})
    esperar(app, lambda: (pag.ps or {}).get("animo") is not None, "guarda el ánimo")
    assert pag.lienzo.color.name() != color_antes
    pag.grab()


def test_mi_perfil_completo_con_aro_y_su_interruptor(app):
    mio = dict(PERFIL_BEA, es_mio=True, relacion="yo", usuario="ana", nombre="Ana")
    social = dict(SOCIAL_BEA, es_mio=True, completo=True, aro=True, cumple_hoy=False,
                  pasos={k: True for k in PS.PASOS})
    ses = SesionFalsa({"ver_perfil": lambda p: mio, "perfil_social": lambda p: social,
                       "guardar_perfil_social": lambda p: dict(social, aro=False, usar_aro_completo=False)})
    ctx, pag = _abrir(app, ses, usuario="ana")
    assert "Perfil completo" in textos(pag) and pag.aro is not None
    pag.progreso.chk_aro.setChecked(False)
    esperar(app, lambda: ses.params("guardar_perfil_social"), "guarda el aro")
    assert ses.params("guardar_perfil_social")[0]["p_cambios"] == {"usar_aro_completo": False}
    esperar(app, lambda: pag.aro is None, "quita el aro")


# ====================================================================== presentación
def test_presentacion_suena_15_s_y_devuelve_lo_que_habia(app):
    r = ReproductorFalso("pausa", {"video_id": "mio00000001"})
    ses = SesionFalsa(_social_completo())
    ctx, pag = _abrir(app, ses, reproductor=r)
    esperar(app, lambda: r.tramos, "suena la presentación")
    vid, inicio, segundos, contexto, aviso = r.tramos[0]
    assert vid == "abc12345678" and inicio == 60 and aviso == "" and segundos > 15
    assert pag.franja.sonando and "SONANDO SU PRESENTACIÓN" in textos(pag)
    esperar(app, lambda: ("registrar_escucha_perfil", {"p_usuario": "bea", "p_que": "presentacion"}) in ses.llamadas,
            "anota la escucha")
    # al cumplir el tiempo se calla y devuelve la cola de antes
    s = pag.franja.sonador
    s._reloj.setInterval(10)
    s._reloj.start()
    esperar(app, lambda: r.devueltas, "se calla sola")
    assert r.devueltas[0]["actual"] == {"video_id": "mio00000001"} and not pag.franja.sonando
    # volver a pintar el perfil no la hace sonar otra vez
    pag._pintar(pag.p)
    dejar_correr(app, 0.6)
    assert len(r.tramos) == 1


def test_presentacion_no_pisa_lo_que_suena(app):
    r = ReproductorFalso("sonando", {"video_id": "mio00000001"})
    ctx, pag = _abrir(app, SesionFalsa(_social_completo()), reproductor=r)
    dejar_correr(app, 0.6)
    assert r.tramos == [] and not pag.franja.sonando and "SU PRESENTACIÓN" in textos(pag)


def test_presentacion_sin_beneficios_no_suena_sola_pero_se_puede_escuchar(app):
    """perfil_v2.sql: solo suena sola si la dueña del perfil es donadora (suena_sola). Si no lo es, o la
    nube aún no manda la clave, nada suena al entrar: queda la franja para escucharla tocando."""
    for social in (dict(SOCIAL_BEA, suena_sola=False, dueno_premium=False),
                   {k: v for k, v in SOCIAL_BEA.items() if k not in ("suena_sola", "dueno_premium")}):
        r = ReproductorFalso("parado")
        datos = _social_completo()
        datos["perfil_social"] = lambda p, s=social: s
        ctx, pag = _abrir(app, SesionFalsa(datos), reproductor=r)
        dejar_correr(app, 0.6)
        assert r.tramos == [] and not pag.franja.sonando
        assert "SU PRESENTACIÓN" in textos(pag), "la franja sigue ahí para escucharla a mano"


def test_presentacion_apagada_en_este_equipo_no_suena(app):
    r = ReproductorFalso("parado")
    aj = AjustesFalsos({PS.CLAVE_SUENAN: False})
    ctx, pag = _abrir(app, SesionFalsa(_social_completo()), reproductor=r, ajustes=aj)
    dejar_correr(app, 0.6)
    assert r.tramos == []


def test_silenciar_ofrece_no_volver_a_sonar_y_salir_la_calla(app):
    r = ReproductorFalso("parado")
    aj = AjustesFalsos()
    ctx, pag = _abrir(app, SesionFalsa(_social_completo()), reproductor=r, ajustes=aj)
    esperar(app, lambda: r.tramos, "suena")
    pag.franja.callar()
    assert r.devueltas and not pag.franja.sonando
    assert "¿Prefieres que no suenen solas al abrir perfiles?" in textos(pag)
    pag.franja.no_volver_a_sonar()
    assert aj[PS.CLAVE_SUENAN] is False and "Listo: las presentaciones ya no sonarán solas." in ctx.avisos
    # otra vez, y esta vez se deja el perfil: se calla
    r2 = ReproductorFalso("parado")
    ctx2, pag2 = _abrir(app, SesionFalsa(_social_completo()), reproductor=r2)
    esperar(app, lambda: r2.tramos, "suena")
    pag2.hide()
    assert r2.devueltas
    # si la persona pone otra cosa, no se toca lo suyo
    r3 = ReproductorFalso("parado")
    ctx3, pag3 = _abrir(app, SesionFalsa(_social_completo()), reproductor=r3)
    esperar(app, lambda: r3.tramos, "suena")
    r3.actual = {"video_id": "otra0000001"}
    r3.pista_cambio.emit(r3.actual)
    assert not pag3.franja.sonador or not pag3.franja.sonador.activo
    pag3.hide()
    assert r3.devueltas == [] and r3.pausas == 0


def test_escuchar_completa_la_pone_en_el_reproductor(app):
    r = ReproductorFalso("parado")
    ses = SesionFalsa(_social_completo())
    ctx, pag = _abrir(app, ses, reproductor=r)
    esperar(app, lambda: r.tramos, "suena")
    pag.franja.escuchar_completa()
    assert ctx.reproducidas[-1]["video_id"] == "abc12345678" and r.devueltas == []


def test_reproductor_real_recuerda_y_devuelve_la_cola():
    """recordar_cola / devolver_cola del Reproductor de verdad, sin motores (solo su estado)."""
    from descargador import reproduccion as R
    yo = R.Reproductor.__new__(R.Reproductor)
    QObject.__init__(yo)
    yo.secuencia, yo.original, yo.pos, yo.proximas = [{"video_id": "a"}, {"video_id": "b"}], [], 1, []
    yo.contexto, yo.aleatorio, yo.actual, yo._posicion, yo._duracion = {"tipo": "lista"}, True, {"video_id": "b"}, 42.0, 200.0
    yo.modo, yo._prueba = "audio", None
    foto = yo.recordar_cola()
    yo.secuencia, yo.actual, yo.pos, yo._posicion = [{"video_id": "z"}], {"video_id": "z"}, 0, 5.0
    paradas, emitidas = [], []
    yo.detener = lambda: paradas.append(1)
    yo._emitir_posicion = lambda forzar=False: None
    yo.pista_cambio.connect(emitidas.append)
    yo.devolver_cola(foto)
    assert paradas and yo.actual == {"video_id": "b"} and yo.pos == 1 and yo._posicion == 42.0
    assert yo.estado == "parado" and yo.aleatorio is True and emitidas[-1] == {"video_id": "b"}
    # sin nada antes: el fragmento solo se pausa
    pausas = []
    yo.pausar = lambda: pausas.append(1)
    yo.devolver_cola({"secuencia": [], "actual": None})
    assert pausas == [1]


# ====================================================================== notas
def test_ver_nota_me_gusta_responde_y_la_mia_se_borra(app):
    from descargador.ui.paginas import perfil_social_ui as PSU
    ses = SesionFalsa({"me_gusta_nota": lambda p: dict(NOTA_BEA, mi_reaccion="💖" if p["p_si"] else None,
                                                       total_reacciones=3),
                       "responder_nota": {"chat": "c1", "mensaje": 2},
                       "borrar_nota": None, "registrar_escucha_perfil": True})
    ctx = CtxFalso(ses)
    api = PS.PerfilSocialApi(ses)
    d = PSU.DialogoVerNota(ctx, api, PS.nota_limpia(dict(NOTA_BEA, mi_reaccion=None)), "bea", "Bea Luna",
                           puede_reaccionar=True)
    assert "Nota de Bea Luna" in textos(d) and "“Para bailar”" in textos(d)
    assert not any(b.text() in PS.EMOJIS_NOTA for b in d.findChildren(QPushButton))   # sin emojis
    cambios = []
    d.cambio.connect(cambios.append)
    d.dar_me_gusta()
    assert PS.me_gusta(d.n) and d.bt_me_gusta.toolTip() == "Quitar me gusta"        # al momento
    esperar(app, lambda: cambios, "da me gusta")
    assert ses.params("me_gusta_nota")[0] == {"p_nota": 7, "p_si": True} and d.n["total_reacciones"] == 3
    # responder: llega por el chat
    d.campo.setText("  Qué buena  ")
    d.responder()
    esperar(app, lambda: ses.params("responder_nota"), "responde")
    assert ses.params("responder_nota")[0] == {"p_nota": 7, "p_texto": "Qué buena"}
    esperar(app, lambda: any("le llega por el chat" in a for a in ctx.avisos), "avisa")
    assert d.campo.text() == ""
    d.escuchar()
    assert ctx.reproducidas[-1]["video_id"] == "abc12345678"
    esperar(app, lambda: ("registrar_escucha_perfil", {"p_usuario": "bea", "p_que": "nota"}) in ses.llamadas, "escucha")
    # la mía: ve quién reaccionó, borrar y cambiar
    mia = PS.nota_limpia(dict(NOTA_BEA, es_mia=True, reacciones=[
        {"usuario": "cami", "nombre": "Cami", "emoji": "💖"}]))
    d2 = PSU.DialogoVerNota(ctx, api, mia)
    assert "Tu nota" in textos(d2) and "Le gustó a 1 persona" in textos(d2) and "Cami" in textos(d2)
    assert {"Borrar", "Cambiar"} <= set(botones(d2))
    quedo = []
    d2.cambio.connect(quedo.append)
    d2.borrar(confirmado=True)
    esperar(app, lambda: quedo, "borra")
    assert quedo == [None] and "borrar_nota" in ses.nombres()


def test_publicar_nota_con_texto_y_cancion(app):
    from descargador.ui.paginas import perfil_social_ui as PSU
    ses = SesionFalsa({"publicar_nota": lambda p: dict(NOTA_BEA, es_mia=True, texto=p["p_texto"])})
    api = PS.PerfilSocialApi(ses)
    d = PSU.DialogoPublicarNota(CtxFalso(ses), api, publico=True)
    assert "cualquiera que abra tu perfil, porque es público" in textos(d)
    assert not d.bt.isEnabled()                               # sin canción no se publica
    d.poner_cancion(CANCION)
    d.texto.setText("x" * 100)
    assert len(d.texto.text()) == PS.MAX_TEXTO_NOTA and d.bt.isEnabled()
    d.publicar()
    esperar(app, lambda: d.nota is not None, "publica")
    assert ses.params("publicar_nota")[0]["p_cancion"]["video_id"] == "abc12345678"


def test_fila_de_notas(app):
    from descargador.ui.paginas.notas_fila import FilaNotas
    ctx = CtxFalso(SesionFalsa())
    mia = PS.nota_limpia(dict(NOTA_BEA, id=1, es_mia=True, usuario="ana", nombre="Ana"))
    de_bea = PS.nota_limpia(dict(NOTA_BEA, usuario="bea", nombre="Bea Luna", mi_reaccion="💖"))
    # sin notas de amigos no ocupa lugar (Inicio), salvo que se pida (Amigos)
    f = FilaNotas(ctx, None, notas=[mia])
    assert not f.isVisibleTo(f.parentWidget() or f) and f.isHidden()
    f2 = FilaNotas(ctx, None, notas=[], mostrar_vacia=True)
    assert not f2.isHidden() and f2.personas[0].burbuja.invitar
    f3 = FilaNotas(ctx, None, notas=[de_bea, mia])
    assert not f3.isHidden() and len(f3.personas) == 2
    assert f3.personas[0].burbuja.nota["es_mia"]                  # la mía primero
    assert "Bea Luna" in textos(f3) and "Tu nota" in textos(f3)
    f3.personas[1].foto.click()
    assert ctx.navegaciones[-1] == {"pagina": "perfil", "usuario": "bea"}
    # con la API: sin el SQL no aparece nada
    ses = SesionFalsa({"notas_amigos": nube.ErrorNube("no existe")})
    f4 = FilaNotas(ctx, PS.PerfilSocialApi(ses))
    esperar(app, lambda: "notas_amigos" in ses.nombres(), "pide notas")
    dejar_correr(app, 0.2)
    assert f4.isHidden()
    f3.resize(700, 200)
    f3.grab()


def test_inicio_aviso_semanal_una_vez(app):
    from descargador.ui.paginas.notas_fila import PerfilSocialInicio
    aj = AjustesFalsos()
    ses = SesionFalsa({"actividad_mi_perfil": lambda p: ACTIVIDAD, "notas_amigos": []})
    ctx = CtxFalso(ses, ajustes=aj)
    w = PerfilSocialInicio(ctx)
    esperar(app, lambda: w.aviso is not None, "sale el aviso")
    assert "Tu perfil esta semana" in textos(w) and "3 personas vieron tu perfil" in textos(w)
    assert w.fila.isHidden()                                     # sin notas de amigos, no hay fila
    w.aviso.abrir.emit()
    assert ctx.navegaciones[-1] == {"pagina": "perfil"} and w.aviso is None
    # la misma semana ya no vuelve a salir
    w2 = PerfilSocialInicio(ctx)
    esperar(app, lambda: ses.nombres().count("actividad_mi_perfil") == 2, "pide otra vez")
    dejar_correr(app, 0.2)
    assert w2.aviso is None
    # sin nada que contar, tampoco
    ses3 = SesionFalsa({"actividad_mi_perfil": lambda p: {"visitas": 0}})
    w3 = PerfilSocialInicio(CtxFalso(ses3, ajustes=AjustesFalsos()))
    esperar(app, lambda: "actividad_mi_perfil" in ses3.nombres(), "pide")
    dejar_correr(app, 0.2)
    assert w3.aviso is None
    # sin cuenta no hay nada
    sin = CtxFalso(None)
    sin.cuenta["sesion"] = None
    assert PerfilSocialInicio(sin).isHidden()


# ====================================================================== mural
def test_mural_borrar_reportar_y_dedicar(app):
    from descargador.ui.paginas.perfil_mural import DialogoDedicar, SeccionMural
    ses = SesionFalsa({"borrar_de_mural": True, "reportar_mural": None, "dejar_en_mural": 5,
                       "mural_de": lambda p: MURAL_BEA})
    ctx = CtxFalso(ses)
    api = PS.PerfilSocialApi(ses)
    m = SeccionMural(ctx, api, "bea", "Bea Luna", False, "#FF5C8A", mural=PS.mural_limpio(MURAL_BEA))
    assert not m.isHidden() and len(m.tarjetas) == 2
    assert "Canciones que le dedicaron sus amigos." in textos(m)
    # la mía se puede quitar; la de otra persona, reportar
    assert m.tarjetas[1].puede_borrar and not m.tarjetas[1].puede_reportar
    assert m.tarjetas[0].puede_reportar and not m.tarjetas[0].puede_borrar
    m.borrar(m.mural["entradas"][1], confirmado=True)
    assert len(m.mural["entradas"]) == 1                     # se quita al momento
    esperar(app, lambda: "borrar_de_mural" in ses.nombres(), "borra")
    assert ses.params("borrar_de_mural")[0] == {"p_id": 32}
    m.reportar(m.mural["entradas"][0], "spam")
    esperar(app, lambda: ctx.avisos, "reporta")
    assert ses.params("reportar_mural")[0] == {"p_id": 31, "p_motivo": "spam"}
    assert "Gracias. Lo revisaremos; con varios reportes se oculta solo." in ctx.avisos
    m.tarjetas[0].reproducir.emit()
    assert ctx.reproducidas[-1]["video_id"] == OTRA["video_id"]
    # quien no es amigo y no hay nada: no se ve
    vacio = SeccionMural(ctx, api, "bea", "Bea", False, "#FF5C8A",
                         mural={"abierto": True, "puedo_escribir": False, "cumple_hoy": False, "entradas": []})
    assert vacio.isHidden()
    # dedicar por su cumple: el mensaje ya viene escrito
    d = DialogoDedicar(ctx, api, "bea", "Bea Luna", cumple=True)
    assert "Una canción por su cumple 🎂" in textos(d) and d.mensaje.text() == "¡Feliz cumple! 🎂"
    assert not d.bt.isEnabled()
    d.poner_cancion(OTRA)
    d.dejar()
    esperar(app, lambda: "dejar_en_mural" in ses.nombres(), "deja la canción")
    assert ses.params("dejar_en_mural")[0]["p_mensaje"] == "¡Feliz cumple! 🎂"
    m.resize(820, 600)
    m.grab()


def test_mi_mural_cerrado(app):
    from descargador.ui.paginas.perfil_mural import SeccionMural
    llamadas = []
    m = SeccionMural(CtxFalso(SesionFalsa()), None, "ana", "Ana", True, "#22D3EE",
                     al_cambiar_abierto=lambda abrir, recargar: llamadas.append(abrir),
                     mural={"abierto": False, "puedo_escribir": False, "cumple_hoy": False, "entradas": []})
    assert "Tu mural está cerrado" in textos(m) and "Abrir mi mural" in botones(m)
    m.bt_abrir.click()
    assert llamadas == [True]


# ====================================================================== ventanas de edición
def test_dialogos_de_animo_presentacion_y_vitrina(app):
    from descargador.ui.paginas import perfil_social_ui as PSU
    d = PSU.DialogoAnimo()
    assert d.color == PS.COLORES_ANIMO[6][1]                   # Lila por defecto
    d.elegir_emoji("😴")
    d.elegir_color("#FF5C8A")
    d._listo()
    assert d.resultado == {"emoji": "😴", "color": "#FF5C8A"}
    q = PSU.DialogoAnimo({"emoji": "😊", "color": "#7CFFB2"})
    q._quitar()
    assert q.quitar and q.resultado is None
    # presentación: empieza en un tercio si la canción dura más de un minuto
    pr = PSU.DialogoPresentacion(CtxFalso(SesionFalsa()))
    assert not pr.bt_guardar.isEnabled()
    pr.poner_cancion(CANCION, 240)
    assert pr.inicio == 80 and pr.et_inicio.text() == "1:20"
    pr.poner_cancion(CANCION, 50)
    assert pr.inicio == 0
    pr.deslizador.setValue(pr.deslizador.maximum())
    pr._guardar()
    assert pr.resultado["inicio"] == PS.MAX_INICIO and pr.resultado["cancion"]["video_id"] == "abc12345678"
    # vitrina: hasta 3, ordenable, las privadas marcadas
    listas = [{"id": "l-1", "nombre": "Verano", "total": 9, "publica": True, "canciones": []},
              {"id": "l-2", "nombre": "Secreta", "total": 2, "publica": False, "canciones": []}]
    v = PSU.DialogoVitrina(CtxFalso(SesionFalsa()), [], listas)
    v.casillas["l-1"].setChecked(True)
    v.casillas["l-2"].setChecked(True)
    assert v.agregar_cancion(CANCION) is True
    assert v.contador.text() == "3/3" and "Ya tienes 3" in v.aviso.text()
    assert v.agregar_cancion(OTRA) is False and not v.bt_cancion.isEnabled()
    assert "solo tú la ves" in v.lista.item(1).text()
    v.lista.setCurrentRow(2)
    v.mover(-2)
    assert [PS.clave_pieza(x) for x in v.v_piezas] == ["c:abc12345678", "l:l-1", "l:l-2"]
    v.lista.setCurrentRow(0)
    v.quitar_elegida()
    v._guardar()
    assert [PS.clave_pieza(x) for x in v.resultado] == ["l:l-1", "l:l-2"]


def test_ajustes_de_privacidad_en_editar_perfil(app):
    from descargador.ui.paginas.perfil_social_ui import AjustesPerfilSocial
    social = dict(SOCIAL_BEA, es_mio=True, ocultar_visitas=False, mural_abierto=True)
    ses = SesionFalsa({"perfil_social": lambda p: social,
                       "guardar_perfil_social": lambda p: dict(social, **p["p_cambios"])})
    aj = AjustesFalsos()
    ctx = CtxFalso(ses, ajustes=aj)
    w = AjustesPerfilSocial(ctx, PS.PerfilSocialApi(ses), "ana")
    w.show()
    esperar(app, lambda: w.ps is not None, "lee mis ajustes")
    assert w.chk_visitas.isVisible() and w.chk_mural.isChecked() and not w.chk_visitas.isChecked()
    w.chk_visitas.setChecked(True)
    esperar(app, lambda: ses.params("guardar_perfil_social"), "guarda")
    assert ses.params("guardar_perfil_social")[0]["p_cambios"] == {"ocultar_visitas": True}
    w.chk_suenan.setChecked(False)
    assert aj[PS.CLAVE_SUENAN] is False
    # sin el SQL: solo queda lo que es de este equipo
    ses2 = SesionFalsa({"perfil_social": nube.ErrorNube("no existe")})
    w2 = AjustesPerfilSocial(CtxFalso(ses2), PS.PerfilSocialApi(ses2), "ana")
    w2.show()
    esperar(app, lambda: "perfil_social" in ses2.nombres(), "intenta leer")
    dejar_correr(app, 0.2)
    assert not w2.chk_visitas.isVisible() and not w2.chk_mural.isVisible() and w2.chk_suenan.isVisible()
    textos_cajas = [c.text() for c in w.findChildren(QCheckBox)]
    # (+ «Mostrar lo que escucho», de chat_musical.py, y «Confirmaciones de lectura», del «Visto»:
    # solo se ven si la nube los tiene)
    assert textos_cajas[:4] == ["Que no se vea que visité perfiles", "Mural abierto", "Presentaciones que suenan solas",
                                "Mostrar lo que escucho"]
    assert textos_cajas[4:] == ["Confirmaciones de lectura"]


# ====================================================================== tarjeta para historias
def test_tarjeta_con_nota_animo_racha_y_aro():
    from descargador import tarjeta_perfil as T
    perfil = {"usuario": "bea", "nombre": "Bea Luna", "color_perfil": "#FF5C8A", "marco": "ninguno",
              "bio": "Amo el indie", "likes": 3, "insignias": [], "generos": []}
    social = PS.perfil_social_limpio(SOCIAL_BEA)
    img, info = T.generar_con_info(perfil, "color", {}, social)
    nombres = [n for n, _y, _h in info["bloques"]]
    assert nombres.index("nota") < nombres.index("avatar") < nombres.index("animo_racha")
    cajas = " | ".join(c[4] for c in info["cajas"])
    # (offscreen las letras miden más que en Windows: la nota puede partirse en dos líneas)
    assert "Para" in cajas and "bailar" in cajas and "♪ Canción X" in cajas
    assert "🔥  12 días seguidos" in cajas and "🔥  Con todo" in cajas
    assert img.width() == 1080 and img.height() == 1920
    # sin lo social, la tarjeta es la de siempre
    _img, info2 = T.generar_con_info(perfil, "color", {})
    assert "nota" not in [n for n, _y, _h in info2["bloques"]]
    assert "animo_racha" not in [n for n, _y, _h in info2["bloques"]]
    # la carátula de la nota se baja con las demás imágenes
    assert T.urls_de(dict(perfil, _social=social))["nota"] == "http://x/y.jpg"
    # el ánimo tiñe el color de la tarjeta
    pix_con = img.pixel(540, 1000)
    pix_sin = _img.pixel(540, 1000)
    assert pix_con != pix_sin
    out = os.path.join(tempfile.gettempdir(), "caudal_tarjeta_social_prueba.png")
    assert img.save(out)


# ====================================================================== me gusta y respuestas (likes_respuestas.sql)
def test_me_gusta_nota_con_y_sin_el_sql_nuevo():
    falta = nube.ErrorNube("Esta función todavía no está activa en el servidor de Caudal.")
    ses = SesionFalsa({"me_gusta_nota": lambda p: dict(NOTA_BEA, mi_reaccion="💖" if p["p_si"] else None)})
    api = PS.PerfilSocialApi(ses)
    assert PS.me_gusta(api.me_gusta_nota(7, True))
    assert ses.params("me_gusta_nota") == [{"p_nota": 7, "p_si": True}]
    # sin el SQL nuevo: la reacción de siempre con 💖 (y quitar = vacío)
    ses2 = SesionFalsa({"me_gusta_nota": falta,
                        "reaccionar_nota": lambda p: dict(NOTA_BEA, mi_reaccion=p["p_emoji"] or None)})
    api2 = PS.PerfilSocialApi(ses2)
    assert PS.me_gusta(api2.me_gusta_nota(7, True)) and ses2.params("reaccionar_nota") == [{"p_nota": 7, "p_emoji": "💖"}]
    api2.me_gusta_nota(7, False)
    assert ses2.params("reaccionar_nota")[-1] == {"p_nota": 7, "p_emoji": ""}
    # otro error no cae a la reacción vieja
    ses3 = SesionFalsa({"me_gusta_nota": nube.ErrorNube("Esa nota ya no está.")})
    with pytest.raises(nube.ErrorNube):
        PS.PerfilSocialApi(ses3).me_gusta_nota(7, True)
    assert ses3.nombres() == ["me_gusta_nota"]
    assert PS.falta_en_servidor(falta) and not PS.falta_en_servidor(nube.SinConexion("x"))


def test_me_gusta_modelo_y_respuesta():
    vieja = PS.nota_limpia(dict(NOTA_BEA, mi_reaccion="🔥", total_reacciones=3))
    assert PS.me_gusta(vieja) and PS.con_me_gusta(vieja, True) is vieja     # una reacción vieja cuenta
    sin = PS.con_me_gusta(vieja, False)
    assert not PS.me_gusta(sin) and sin["total_reacciones"] == 2
    assert PS.con_me_gusta(sin, True)["mi_reaccion"] == "💖"
    assert PS.limpiar_respuesta_nota("  hola\r\n\n\n\nqué tal ") == "hola\n\nqué tal"
    assert len(PS.limpiar_respuesta_nota("x" * 400)) == 300
    ses = SesionFalsa({"responder_nota": {"chat": "c9"}})
    assert PS.PerfilSocialApi(ses).responder_nota(7, " hola ") == "c9"
    assert ses.params("responder_nota") == [{"p_nota": 7, "p_texto": "hola"}]


def test_disenos_de_la_nota():
    """El diseño de la nota: se lee tolerante y solo se manda si no es la clásica."""
    assert PS.ESTILOS_NOTA[0] == "clasica" and len(PS.ESTILOS_NOTA) == 10
    assert set(PS.NOMBRES_ESTILO_NOTA) == set(PS.ESTILOS_NOTA)
    assert PS.nota_limpia(dict(NOTA_BEA, estilo="NEON"))["estilo"] == "neon"
    assert PS.nota_limpia(dict(NOTA_BEA, estilo="arcoiris"))["estilo"] == "clasica"
    assert PS.nota_limpia({k: v for k, v in NOTA_BEA.items() if k != "estilo"})["estilo"] == "clasica"
    ses = SesionFalsa({"publicar_nota": lambda p: dict(NOTA_BEA, es_mia=True, estilo=p.get("p_estilo", "clasica"))})
    api = PS.PerfilSocialApi(ses)
    assert api.publicar_nota(CANCION, "hola")["estilo"] == "clasica"
    assert "p_estilo" not in ses.params("publicar_nota")[-1]
    assert api.publicar_nota(CANCION, "hola", "fuego")["estilo"] == "fuego"
    assert ses.params("publicar_nota")[-1]["p_estilo"] == "fuego"


def test_burbuja_pinta_cada_diseno(app):
    from descargador.ui.paginas.perfil_social_ui import BurbujaNota
    for e in PS.ESTILOS_NOTA + ["desconocido"]:
        nota = PS.nota_limpia(dict(NOTA_BEA, estilo=e))
        for ancho in (120, 200):
            b = BurbujaNota(nota, ancho=ancho, animar=False)
            assert not b.grab().isNull(), e
