# -*- coding: utf-8 -*-
"""El tema sigue al color elegido (degradados, segundo color, logo y «Caudal»), los adornos de temporada
en las fotos de perfil y tu foto en el botón de la cuenta. Igual que app/lib/ui/tema.dart,
adorno_temporada.dart y nucleo/mi_foto.dart. Qt offscreen, sin red.

Las capturas quedan en la carpeta de CAPTURAS_TEMA (o pruebas/capturas_tema) para mirarlas."""

import colorsys
import os
import sys
import tempfile
from datetime import datetime, timezone

import pytest

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QPA_FONTDIR", r"C:\Windows\Fonts")
os.environ.setdefault("APPDATA", tempfile.mkdtemp(prefix="caudal_pruebas_"))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from PySide6.QtCore import QObject, QPoint, QPointF, Qt, Signal  # noqa: E402
from PySide6.QtGui import QColor, QImage, QPainter, QPixmap, QRegion  # noqa: E402
from PySide6.QtWidgets import QApplication, QHBoxLayout, QLabel, QVBoxLayout, QWidget  # noqa: E402

from descargador import temporadas as T  # noqa: E402
from descargador.ui import adorno_temporada as AT  # noqa: E402
from descargador.ui import estilos as E  # noqa: E402
from descargador.ui import logo_tema as L  # noqa: E402

CAPTURAS = os.environ.get("CAPTURAS_TEMA") or os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                          "capturas_tema")
ROSA = "#FF5C8A"


@pytest.fixture(scope="module")
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture
def adornos():
    """Adornos encendidos (conftest los apaga para el resto de pruebas)."""
    AT.poner_activos(True)
    yield
    AT.poner_activos(False)


@pytest.fixture
def con_rosa():
    antes = (E.ACTUAL["acento"], E.ACTUAL["fondo"])
    E.aplicar_aspecto("rosa", "oscuro")
    yield
    E.aplicar_aspecto(*antes)


def _tono(hexa):
    return E._hsv(hexa)[0]


def _guardar(img, nombre):
    os.makedirs(CAPTURAS, exist_ok=True)
    img.save(os.path.join(CAPTURAS, nombre))


# ------------------------------------------------------------------ colores que salen del acento

def test_tono_vecino_como_en_el_telefono():
    assert E.tono_vecino(188.6) == pytest.approx(228.6)           # cian: 40° hacia el violeta
    assert E.tono_vecino(250) == pytest.approx(220)               # ya está cerca: 30° para el otro lado
    assert E.tono_vecino(343.4) == pytest.approx(303.4)           # rosa: hacia el morado
    assert E.tono_vecino(120) == pytest.approx(160)               # verde: hacia el turquesa


def test_rosa_da_degradado_y_violeta_rosados():
    hondo, acento = E.degradado_acento(ROSA)
    assert acento == ROSA
    for c in (hondo, E.violeta(ROSA)):
        t = _tono(c)
        assert t >= 280 or t <= 20, (c, t)
    # el hondo es más oscuro que el acento; el violeta al menos 0.85 de brillo
    assert E._hsv(hondo)[2] < E._hsv(ROSA)[2]
    assert E._hsv(E.violeta(ROSA))[2] >= 0.85 - 1e-6
    h, s, v = E._hsv(E.acento_hondo(ROSA))
    assert v == pytest.approx(E._hsv(ROSA)[2] * 0.42, abs=0.01)


def test_aplicar_aspecto_deriva_el_segundo_color(con_rosa):
    assert E.C["acento"] == ROSA
    assert E.C["violeta"] == E.violeta(ROSA)
    t = _tono(E.C["violeta"])
    assert t >= 280 or t <= 20
    assert E.colores_especial("me_gusta") == E.degradado_acento(ROSA)
    assert E.colores_especial("musica") == (E.acento_hondo(ROSA), ROSA)
    assert E.colores_especial("videos") == ("#7C2D12", "#F97316")       # lo decorativo no cambia
    # «Caudal»: el acento claro con un 15 % del texto
    m = E._rgb(E.texto_marca())
    alto, texto = E._rgb(E.C["acento_alto"]), E._rgb(E.C["texto"])
    assert all(abs(m[i] - (alto[i] + (texto[i] - alto[i]) * 0.15)) <= 1 for i in range(3))


def test_temas_premium_y_personajes_tambien_derivan():
    antes = (E.ACTUAL["acento"], E.ACTUAL["fondo"])
    try:
        E.aplicar_aspecto("premium_sakura", "premium_sakura")
        assert E.C["violeta"] == E.violeta(E.C["acento"]) and E.C["acento"] == "#F472B6"
        E.aplicar_aspecto(E.acento_de_tema("kuromi"), "kuromi")
        assert E.C["violeta"] == E.violeta("#FF77B7")
    finally:
        E.aplicar_aspecto(*antes)


# ------------------------------------------------------------------ el logo

def _pixeles(img):
    img = img.convertToFormat(QImage.Format_RGBA8888)
    b = img.constBits().tobytes()
    linea = img.bytesPerLine()
    for y in range(img.height()):
        for x in range(img.width()):
            i = y * linea + x * 4
            yield b[i], b[i + 1], b[i + 2], b[i + 3]


def test_logo_rosa_sin_azul_y_con_la_nota_blanca(app):
    original = L.logo_original()
    rosa = L.recolorear(original, ROSA)
    assert rosa.size() == original.size()
    azules = blancos = rosados = 0
    for r, g, b, a in _pixeles(rosa):
        if a < 200:
            continue
        h, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
        h *= 360
        if s > 0.35 and 170 <= h <= 260:
            azules += 1
        if s < 0.12 and v > 0.85:
            blancos += 1
        if s > 0.35 and (h >= 300 or h <= 20):
            rosados += 1
    assert azules == 0, f"quedaron {azules} píxeles azules"
    assert blancos > 50, "la nota blanca debe seguir"
    assert rosados > 500
    _guardar(rosa.scaled(128, 128, Qt.KeepAspectRatio, Qt.SmoothTransformation), "logo_rosa.png")


def test_logo_cian_es_el_original_y_se_guarda(app):
    a = L.logo(28, "#22D3EE")
    assert L.logo(28, "#22d3ee") is a                      # una vez por color y tamaño
    b = L.logo(28, ROSA)
    assert b is L.logo(28, ROSA) and b.toImage() != a.toImage()


# ------------------------------------------------------------------ adornos de temporada

def _utc(anio, mes, dia, hora=17):
    return datetime(anio, mes, dia, hora, tzinfo=timezone.utc)


def test_cada_temporada_tiene_adorno():
    for t in T.CALENDARIO:
        assert t["id"] in AT.CONOCIDOS and t["id"] in AT._PINTORES and t["id"] in AT.EXTENSION


def test_que_adorno_toca_cada_dia(adornos):
    assert AT.adorno_de_hoy(_utc(2026, 12, 10)) == "navidad"
    assert AT.adorno_de_hoy(_utc(2026, 5, 10)) is None
    assert AT.adorno_de_hoy(_utc(2026, 10, 31)) == "cancion_criolla"      # gana a Halloween ese día
    assert AT.adorno_de_hoy(_utc(2026, 10, 25)) == "halloween"
    assert AT.adorno_de_hoy(_utc(2027, 1, 1)) == "anio_nuevo"
    assert AT.adorno_de_hoy(_utc(2027, 2, 10)) == "san_valentin"
    assert AT.adorno_de_hoy(_utc(2027, 2, 20)) == "verano"
    assert AT.adorno_de_hoy(_utc(2026, 7, 28)) == "fiestas_patrias"
    # 1 de diciembre a las 2 a. m. en UTC todavía es 30 de noviembre en Lima
    assert AT.adorno_de_hoy(_utc(2026, 12, 1, 2)) is None
    assert AT.adorno_para(11, _utc(2026, 12, 10)) is None                # foto muy chica: nada
    AT.poner_activos(False)
    assert AT.adorno_de_hoy(_utc(2026, 12, 10)) is None


@pytest.mark.parametrize("adorno", AT.CONOCIDOS)
def test_cada_adorno_se_pinta_y_cabe_en_su_cuadro(app, adorno):
    lado, borde = 120, 20
    img = QImage(lado + 2 * borde, lado + 2 * borde, QImage.Format_ARGB32)
    img.fill(0)
    p = QPainter(img)
    p.translate(borde, borde)
    dx, dy, s = AT.encuadre(adorno, lado)
    assert 0.5 < s <= 1.0
    p.translate(dx, dy)
    p.scale(s, s)
    AT.pintar(p, adorno, QPointF(lado / 2, lado / 2), lado / 2)
    p.end()
    dentro = fuera = 0
    for y in range(img.height()):
        for x in range(img.width()):
            if img.pixelColor(x, y).alpha() > 24:
                if borde - 1 <= x <= borde + lado and borde - 1 <= y <= borde + lado:
                    dentro += 1
                else:
                    fuera += 1
    assert dentro > 200, "el adorno no se dibujó"
    assert fuera == 0, f"{adorno}: {fuera} píxeles se salen del cuadro del avatar"
    # la foto achicada también queda dentro
    r = AT.rect_foto(adorno, lado)
    assert r.left() >= -0.5 and r.top() >= -0.5 and r.right() <= lado + 0.5 and r.bottom() <= lado + 0.5


def test_avatar_con_adorno_gorro_manda_y_fotos_chicas_sin_nada(app, adornos, monkeypatch):
    from descargador import cumpleanos as CU
    from descargador.ui.paginas import perfil_comun as PC
    monkeypatch.setattr(T.ESTADO, "reloj", lambda: _utc(2026, 12, 10))
    av = PC.Avatar(96, "Ana", "#7C5CFF", None)
    assert av.adorno() == "navidad" and av.rect_foto().width() < 96
    assert PC.Avatar(20, "Ana", None, None).adorno() is None
    monkeypatch.setattr(CU.ESTADO, "es_de", lambda _id: True)
    cumple = PC.Avatar(96, "Ana", None, None, persona_id="yo")
    assert cumple.adorno() is None and cumple.rect_foto().width() == 96
    monkeypatch.setattr(T.ESTADO, "reloj", lambda: _utc(2026, 5, 10))
    assert av.adorno() is None and av.rect_foto().width() == 96


def test_captura_de_todos_los_adornos(app, adornos, monkeypatch):
    """Una hoja con cada adorno sobre una foto (inicial) grande y una chica, para mirarla."""
    from descargador.ui.paginas import perfil_comun as PC
    hoja = QWidget()
    hoja.setStyleSheet(f"background:{E.C['fondo']};color:{E.C['texto']};")
    v = QVBoxLayout(hoja)
    fila_g = QHBoxLayout()
    for adorno in AT.CONOCIDOS:
        t = next(t for t in T.CALENDARIO if t["id"] == adorno)
        m, d = t["desde"]
        anio = 2027 if m < 6 else 2026
        dia = d + (2 if adorno != "cancion_criolla" else 3)
        monkeypatch.setattr(T.ESTADO, "reloj", lambda m=m, dia=dia, anio=anio: _utc(anio, m, dia))
        col = QVBoxLayout()
        grande = PC.Avatar(148, t["nombre"], "#7C5CFF", None, anillo="#101217")
        chica = PC.Avatar(40, t["nombre"], "#22D3EE", None)
        assert grande.adorno() == adorno, (adorno, grande.adorno())
        img_g = QPixmap(grande.size())
        img_g.fill(Qt.transparent)
        grande.render(img_g, QPoint(), QRegion(), QWidget.DrawChildren)
        img_c = QPixmap(chica.size())
        img_c.fill(Qt.transparent)
        chica.render(img_c, QPoint(), QRegion(), QWidget.DrawChildren)
        lg, lc = QLabel(), QLabel()
        lg.setPixmap(img_g)
        lc.setPixmap(img_c)
        col.addWidget(lg)
        col.addWidget(lc, 0, Qt.AlignHCenter)
        et = QLabel(t["nombre"])
        et.setAlignment(Qt.AlignHCenter)
        col.addWidget(et)
        fila_g.addLayout(col)
    v.addLayout(fila_g)
    hoja.resize(1200, 260)
    hoja.show()
    app.processEvents()
    _guardar(hoja.grab().toImage(), "adornos_temporada.png")
    hoja.close()


# ------------------------------------------------------------------ panel lateral con acento rosa

class _R(QObject):
    estado_cambio = Signal(str)
    pista_cambio = Signal(object)
    contexto, estado, actual = None, "parado", None


class _Ajustes(dict):
    def guardar(self):
        pass


class _Ctx(QObject):
    listas_cambio = Signal()
    guardados_cambio = Signal()
    descargas_cambio = Signal()
    me_gusta_cambio = Signal(str, bool)

    def __init__(self, carpeta, cuenta=None):
        super().__init__()
        from descargador.coleccion import Coleccion
        self.ajustes, self.reproductor = _Ajustes(), _R()
        self.coleccion, self.cuenta = Coleccion(os.path.join(carpeta, "h.db")), cuenta or {}


def test_panel_lateral_con_acento_rosa(app, con_rosa, tmp_path):
    from descargador.ui.panel_lateral import ItemBiblioteca, PanelLateral
    ctx = _Ctx(str(tmp_path))
    p = PanelLateral(ctx)
    assert p.nombre_marca.text() == "Caudal" and E.texto_marca() in p.nombre_marca.styleSheet()
    assert p.logo.pixmap().toImage() == L.logo(28, ROSA).toImage()
    raiz = QWidget()
    raiz.setObjectName("raiz")
    raiz.setStyleSheet(E.hoja())
    v = QVBoxLayout(raiz)
    v.addWidget(p)
    for el in ({"tipo": "me_gusta", "especial": "me_gusta", "titulo": "Tus me gusta",
                "subtitulo": "Lista · 42 canciones"},
               {"tipo": "musica", "especial": "musica", "titulo": "Música descargada",
                "subtitulo": "En tu disco"}):
        it = ItemBiblioteca(ctx, el)
        v.addWidget(it)
    raiz.resize(320, 760)
    raiz.show()
    app.processEvents()
    img = raiz.grab().toImage()
    _guardar(img, "panel_lateral_rosa.png")
    # el cuadrito de «Tus me gusta» es rosado (ya no azul-violeta)
    it_mg = v.itemAt(1).widget()
    cuadro = it_mg.grab().toImage()
    c = cuadro.pixelColor(int(14 * cuadro.devicePixelRatio()), int(14 * cuadro.devicePixelRatio()))
    h = c.hsvHueF() * 360
    assert h >= 280 or h <= 20, (c.name(), h)
    # y con el color de siempre, el logo es el original
    E.aplicar_aspecto("cian", "oscuro")
    p.repintar_marca()
    assert p.logo.pixmap().toImage() == L.logo(28, "#22D3EE").toImage()
    raiz.close()


# ------------------------------------------------------------------ tu foto en el botón de la cuenta

class _Sesion:
    user_id = "yo-123"
    access = ""          # sin internet: social_de() es None y no se pregunta a la nube


def test_boton_cuenta_muestra_tu_foto_y_cambia_al_guardar(app, tmp_path, monkeypatch, adornos):
    from descargador import mi_foto
    from descargador.ui import imagenes
    from descargador.ui.boton_cuenta import BotonCuenta
    pedidas = []

    def pedir(url, w, h, forma, radio, listo):
        pedidas.append(url)
        pm = QPixmap(w, h)                     # como la de verdad: redonda
        pm.fill(Qt.transparent)
        p = QPainter(pm)
        p.setRenderHint(QPainter.Antialiasing, True)
        p.setPen(Qt.NoPen)
        p.setBrush(QColor("#33AA55"))
        p.drawEllipse(0, 0, w, h)
        p.end()
        return pm
    monkeypatch.setattr(imagenes, "pedir", pedir)
    monkeypatch.setattr(T.ESTADO, "reloj", lambda: _utc(2026, 12, 10))
    ctx = _Ctx(str(tmp_path), {"nombre": "Aligeri", "usuario": "aligeri", "sesion": _Sesion()})
    ctx.coleccion.guardar_estado("mi_foto.yo-123", "yo-123/avatar.jpg")       # lo guardado en el equipo
    monkeypatch.setattr(mi_foto, "MI_FOTO", mi_foto.MiFoto())
    import descargador.ui.boton_cuenta as BC
    monkeypatch.setattr(BC, "MI_FOTO", mi_foto.MI_FOTO)
    b = BotonCuenta(ctx, 40)
    assert b.avatar._foto_url == "yo-123/avatar.jpg" and b.avatar.pm is not None
    assert b.avatar.adorno() == "navidad"                       # lleva el gorro de la temporada
    b.show()
    app.processEvents()
    foto = QPixmap(b.size())
    foto.fill(QColor(E.C["panel"]))
    b.render(foto, QPoint(), QRegion(), QWidget.DrawChildren)
    _guardar(foto.toImage().scaled(120, 120, Qt.KeepAspectRatio, Qt.SmoothTransformation),
             "boton_cuenta_navidad.png")
    # «Editar perfil» guarda una foto nueva: se ve al momento y queda guardada
    antes = len(pedidas)
    mi_foto.MI_FOTO.poner("yo-123/avatar.gif")
    assert b.avatar._foto_url == "yo-123/avatar.gif" and len(pedidas) > antes
    assert ctx.coleccion.estado("mi_foto.yo-123") == "yo-123/avatar.gif"
    # sin foto: la inicial sobre el color del tema, como antes
    mi_foto.MI_FOTO.poner("")
    assert b.avatar._foto_url is None and b.avatar.pm is None and b.avatar.nombre == "Aligeri"
    b.close()
