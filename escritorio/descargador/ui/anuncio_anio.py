"""Anuncio al abrir: «Tu año en Caudal ya está listo».

Es (junto con «Gracias, donador») el único aviso que sale al arrancar. Una vez por año y por equipo
(ajustes["anuncio_anio_visto"]), solo en temporada (diciembre y la primera quincena de enero) y solo si
hay música suficiente para armar el resumen (20 escuchas en 3 días). Sin datos no molesta.
"""
from datetime import datetime

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QDialog, QHBoxLayout, QLabel, QPushButton, QVBoxLayout

from .. import resumen_anual as RA
from ..hilos import en_segundo_plano

CLAVE = "anuncio_anio_visto"

ORO = "#E2B65A"


def toca(ajustes, ahora=None):
    """¿Corresponde mirar si hay resumen? (temporada y no visto este año)."""
    ahora = ahora or datetime.now()
    if not RA.es_temporada(ahora):
        return False
    try:
        visto = int(ajustes.get(CLAVE) or 0)
    except (TypeError, ValueError):
        visto = 0
    return visto != RA.anio_del_resumen(ahora)


class DialogoAnuncioAnio(QDialog):
    """Tarjeta sobria: el año, las cifras clave y dos botones."""

    def __init__(self, res, padre=None):
        super().__init__(padre)
        self.setWindowTitle("Tu año en Caudal")
        self.setModal(True)
        self.setMinimumWidth(420)
        self.setStyleSheet(
            "QDialog{background:#14161c;border:1px solid #2a2e38;}"
            "QLabel{color:#e9ebf0;background:transparent;}"
            "QPushButton{border-radius:18px;padding:9px 20px;font-weight:700;}"
            "QPushButton#ver{background:#f2f3f5;color:#111;border:none;}"
            "QPushButton#ver:hover{background:#ffffff;}"
            "QPushButton#luego{background:transparent;color:#aab0bd;border:1px solid #3a3f4b;}"
            "QPushButton#luego:hover{color:#e9ebf0;border-color:#5a606d;}")
        lay = QVBoxLayout(self)
        lay.setContentsMargins(30, 28, 30, 24)
        lay.setSpacing(10)
        anio = QLabel(str(res.get("anio") or ""))
        anio.setStyleSheet(f"color:{ORO};font-size:13px;font-weight:800;letter-spacing:3px;")
        titulo = QLabel("Tu año en Caudal ya está listo")
        titulo.setStyleSheet("font-size:22px;font-weight:800;")
        titulo.setWordWrap(True)
        partes = [f"{RA.texto_horas(res.get('minutos') or 0)} de música"]
        artista = res.get("artista_top")
        if isinstance(artista, dict) and artista.get("nombre"):
            partes.append(f"tu artista: {artista['nombre']}")
        elif isinstance(artista, str) and artista:
            partes.append(f"tu artista: {artista}")
        detalle = QLabel(" · ".join(partes))
        detalle.setStyleSheet("color:#aab0bd;font-size:13px;")
        detalle.setWordWrap(True)
        texto = QLabel("Tus canciones, tus meses, tu tipo de oyente y la canción de cada estación, "
                       "en una historia para ver y compartir.")
        texto.setStyleSheet("color:#c9cdd6;font-size:13px;")
        texto.setWordWrap(True)
        for w in (anio, titulo, detalle, texto):
            lay.addWidget(w)
        lay.addSpacing(10)
        fila = QHBoxLayout()
        fila.addStretch(1)
        luego = QPushButton("Después")
        luego.setObjectName("luego")
        luego.setCursor(Qt.PointingHandCursor)
        luego.clicked.connect(self.reject)
        ver = QPushButton("Verlo ahora")
        ver.setObjectName("ver")
        ver.setCursor(Qt.PointingHandCursor)
        ver.setDefault(True)
        ver.clicked.connect(self.accept)
        fila.addWidget(luego)
        fila.addWidget(ver)
        lay.addLayout(fila)


def revisar(ventana, despues=None, ahora=None):
    """Si toca, calcula el resumen en segundo plano y muestra el anuncio; al cerrarlo llama a `despues`.
    Si no toca (o no hay datos, o falla algo) llama a `despues` enseguida."""
    seguir = despues or (lambda: None)
    ajustes = ventana.ajustes
    ahora = ahora or datetime.now()
    if not toca(ajustes, ahora):
        seguir()
        return
    ctx = ventana.ctx
    col = ctx.coleccion
    anio = RA.anio_del_resumen(ahora)
    try:
        region = ajustes["region"] or RA.REGION_POR_DEFECTO
    except Exception:  # noqa: BLE001
        region = RA.REGION_POR_DEFECTO
    copiar = getattr(col, "copia_de_lectura", None)

    def leer():
        if copiar is not None:
            with copiar() as c:
                return RA.leer(c, anio, None, region)
        return RA.leer(col, anio, None, region)

    def listo(res):
        if getattr(ventana, "_saliendo", False) or not res or not res.get("hay_datos"):
            seguir()
            return
        ajustes[CLAVE] = anio          # antes de enseñarlo: si lo cierran, no vuelve a salir este año
        ajustes.guardar()
        d = DialogoAnuncioAnio(res, ventana)
        if d.exec() == QDialog.Accepted:
            from .anio_caudal import abrir_anio
            abrir_anio(ctx, ventana)
        seguir()

    en_segundo_plano(leer, ok=listo, error=lambda _e: seguir(), dueno=ventana)
