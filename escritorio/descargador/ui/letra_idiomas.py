# -*- coding: utf-8 -*-
"""Idiomas de la letra: qué se ve debajo de cada verso y el «modo aprender».

- Capas de la letra (se combinan como se quiera): Original · Pronunciación · Traducción. La pronunciación es
  la letra en letras latinas (romaji, romanización del coreano, pinyin, cirílico), de traductor.pronunciar.
- Modo aprender: un clic en una palabra de la letra abre una tarjetita con la palabra, cómo se pronuncia y
  qué significa, y «Guardar palabra» la lleva a «Mis palabras» (palabras_aprendidas.py), donde se repasan.

El botón «Traducir» de siempre sigue siendo un solo clic (encender o apagar la traducción); su flechita abre
el resto. Mismos ajustes y mismos textos que en el teléfono (app/lib/ui/reproductor/letra_idiomas.dart):
«traducir_letra», «letra_ver_original», «letra_pronunciacion», «letra_aprender».
"""

import weakref

from PySide6.QtCore import QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import (QDialog, QFrame, QHBoxLayout, QLabel, QMenu, QPushButton, QScrollArea, QToolButton,
                               QVBoxLayout, QWidget)

from .. import palabras_aprendidas, traductor
from ..hilos import en_segundo_plano
from .estilos import C

AJ_ORIGINAL = "letra_ver_original"
AJ_PRONUNCIACION = "letra_pronunciacion"
AJ_TRADUCCION = "traducir_letra"
AJ_APRENDER = "letra_aprender"
AJ_TRADUCIR_A = "letra_traducir_a"               # a qué idioma ('' = el de la PC)

# los idiomas que se pueden elegir para la traducción (el primero, '' = el de la PC); como en el teléfono
IDIOMAS_TRADUCCION = [
    ("", "El de tu PC"),
    ("es", "Español"), ("en", "Inglés"), ("pt", "Portugués"), ("fr", "Francés"), ("it", "Italiano"),
    ("de", "Alemán"), ("ja", "Japonés"), ("ko", "Coreano"), ("zh-CN", "Chino"), ("ru", "Ruso"),
]

_vivos = weakref.WeakSet()


# ------------------------------------------------------------------ ajustes

def _leer(ajustes, clave, defecto):
    try:
        v = ajustes.get(clave, defecto) if hasattr(ajustes, "get") else ajustes[clave]
    except (KeyError, TypeError):
        v = defecto
    return defecto if v is None else bool(v)


def capas(ajustes):
    """(original, pronunciación, traducción) que se quieren ver. Si se apagan las tres, el original."""
    o = _leer(ajustes, AJ_ORIGINAL, True)
    p = _leer(ajustes, AJ_PRONUNCIACION, False)
    t = _leer(ajustes, AJ_TRADUCCION, True)
    if not (o or p or t):
        o = True
    return o, p, t


def aprendiendo(ajustes):
    return _leer(ajustes, AJ_APRENDER, False)


def suscribir(vista):
    """La vista recibe `al_cambiar_idiomas()` cuando cambia alguna capa o el modo aprender."""
    _vivos.add(vista)


def poner(ctx, clave, valor):
    """Cambia un ajuste de idiomas, lo guarda y avisa a todas las letras abiertas."""
    ctx.ajustes[clave] = bool(valor)
    if clave in (AJ_ORIGINAL, AJ_PRONUNCIACION, AJ_TRADUCCION):
        o, p, t = capas(ctx.ajustes)
        if not (_leer(ctx.ajustes, AJ_ORIGINAL, True) or p or t):
            ctx.ajustes[AJ_ORIGINAL] = True             # nunca se queda la letra en blanco
    try:
        ctx.ajustes.guardar()
    except Exception:  # noqa: BLE001
        pass
    for v in list(_vivos):
        f = getattr(v, "al_cambiar_idiomas", None)
        if f is not None:
            try:
                f()
            except RuntimeError:                         # ya borrada
                pass


def destino(ajustes):
    """El idioma al que se traduce la letra ahora mismo («es», «en»…): el elegido o el de la PC."""
    return traductor.destino_de(ajustes)


def nombre_destino(ajustes):
    """«Español», «Inglés»… del idioma al que se traduce."""
    d = destino(ajustes)
    for c, n in IDIOMAS_TRADUCCION:
        if c and c == d:
            return n
    return palabras_aprendidas.nombre_idioma(d)


def poner_destino(ctx, codigo):
    """Cambia el idioma de la traducción, lo guarda y las letras abiertas se vuelven a traducir."""
    ctx.ajustes[AJ_TRADUCIR_A] = str(codigo or "")
    try:
        ctx.ajustes.guardar()
    except Exception:  # noqa: BLE001
        pass
    for v in list(_vivos):
        f = getattr(v, "al_cambiar_idiomas", None)
        if f is not None:
            try:
                f()
            except RuntimeError:
                pass


def filas_traduccion(seccion, ctx):
    """Ajustes › Letra de las canciones: «Traducir la letra» y «Traducir al», más las traducciones guardadas
    para verlas sin conexión. Devuelve (casilla, desplegable)."""
    from PySide6.QtWidgets import QCheckBox, QComboBox
    casilla = QCheckBox()
    casilla.setChecked(capas(ctx.ajustes)[2])
    casilla.setCursor(Qt.PointingHandCursor)
    casilla.toggled.connect(lambda si: poner(ctx, AJ_TRADUCCION, si))
    seccion.fila("Traducir la letra", "La traducción debajo de cada verso, en la letra, el karaoke y la Escena. "
                 "Lo que se traduce queda guardado y se ve sin conexión.", casilla)
    combo = QComboBox()
    elegido = str(ctx.ajustes.get(AJ_TRADUCIR_A, "") or "")
    for c, n in IDIOMAS_TRADUCCION:
        combo.addItem(f"{n} ({palabras_aprendidas.nombre_idioma(traductor.idioma_del_sistema())})" if not c else n, c)
    i = combo.findData(elegido)
    combo.setCurrentIndex(i if i >= 0 else 0)
    combo.currentIndexChanged.connect(lambda _i: poner_destino(ctx, combo.currentData()))
    n = traductor.cuantas_guardadas()
    seccion.fila("Traducir al", (f"{n} letras traducidas guardadas en esta PC." if n
                                 else "Por defecto, al idioma de tu PC."), combo)
    return casilla, combo


def elegir_capas(texto, pronunciacion, traduccion, ajustes):
    """Qué texto va grande y qué va debajo en un verso: (principal, [(«pron»|«trad», texto), …]).

    Con el original apagado, lo grande pasa a ser la pronunciación (o la traducción) si la línea la tiene;
    una línea que no la necesita (ya en letras latinas) se sigue viendo tal cual."""
    o, p, t = capas(ajustes)
    pron = (pronunciacion or "").strip() if p else ""
    trad = (traduccion or "").strip() if t else ""
    if o or not (pron or trad):
        debajo = [x for x in (("pron", pron), ("trad", trad)) if x[1]]
        return texto, debajo
    if pron:
        return pron, [("trad", trad)] if trad else []
    return trad, []


# ------------------------------------------------------------------ dónde está cada palabra

def palabra_en(fila, ancho_de, x):
    """La palabra de `fila` bajo la x `x` (medida con `ancho_de(texto)`): (índice, palabra, x0, x1) o None."""
    if x < 0:
        return None
    pos = 0.0
    espacio = ancho_de(" ")
    for i, w in enumerate(fila.split(" ")):
        if not w:
            pos += espacio
            continue
        aw = ancho_de(w)
        if pos - espacio * 0.4 <= x <= pos + aw + espacio * 0.4:
            limpia = traductor.limpiar_palabra(w)
            return (i, limpia, pos, pos + aw) if limpia else None
        pos += aw + espacio
    return None


# ------------------------------------------------------------------ el botón

ESTILO_BOTON = ("QToolButton{border:none;border-radius:14px;padding:6px 26px 6px 14px;font-size:13px;"
                "font-weight:800;color:#FFFFFF;background:rgba(255,255,255,0.16);}"
                "QToolButton:hover{background:rgba(255,255,255,0.26);}"
                "QToolButton:checked{background:#FFFFFF;color:#06070A;}"
                "QToolButton::menu-button{border:none;width:22px;background:transparent;}"
                "QToolButton::menu-arrow{image:none;width:0px;}")

MENU = (f"QMenu{{background:{C['superficie2']};color:{C['texto']};border:1px solid {C['borde_claro']};"
        "border-radius:10px;padding:6px;font-size:13px;}"
        "QMenu::item{padding:7px 18px 7px 28px;border-radius:6px;}"
        f"QMenu::item:selected{{background:{C['superficie3']};}}"
        f"QMenu::item:disabled{{color:{C['texto3']};}}"
        f"QMenu::separator{{height:1px;background:{C['borde']};margin:5px 8px;}}"
        f"QMenu::indicator{{width:14px;height:14px;left:8px;}}")


class BotonIdiomas(QToolButton):
    """«Traducir» con su flechita: el clic enciende o apaga la traducción; la flechita abre las capas
    (Original · Pronunciación · Traducción), el modo aprender y «Mis palabras»."""

    def __init__(self, ctx, al_cambiar=None, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self._al_cambiar = al_cambiar
        self.setText("Traducir")
        self.setCheckable(True)
        self.setChecked(capas(ctx.ajustes)[2])
        self.setToolTip("Mostrar la traducción bajo cada línea. La flechita: pronunciación, modo aprender "
                        "y tus palabras")
        self.setAccessibleName("Traducir la letra")
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.NoFocus)
        self.setPopupMode(QToolButton.MenuButtonPopup)
        self.setStyleSheet(ESTILO_BOTON)
        self.menu_idiomas = QMenu(self)
        self.menu_idiomas.setStyleSheet(MENU)
        self.menu_idiomas.aboutToShow.connect(self._llenar_menu)
        self.setMenu(self.menu_idiomas)
        self.toggled.connect(self._cambio)
        suscribir(self)

    def _cambio(self, on):
        if bool(self.ctx.ajustes.get(AJ_TRADUCCION, True)) != bool(on):
            poner(self.ctx, AJ_TRADUCCION, on)
        if self._al_cambiar is not None:
            self._al_cambiar()

    def al_cambiar_idiomas(self):
        t = capas(self.ctx.ajustes)[2]
        if self.isChecked() != t:
            self.blockSignals(True)
            self.setChecked(t)
            self.blockSignals(False)
            self.update()

    def _llenar_menu(self):
        m = self.menu_idiomas
        m.clear()
        o, p, t = capas(self.ctx.ajustes)
        tit = m.addAction("Qué se ve en la letra")
        tit.setEnabled(False)
        for clave, nombre, puesto, ayuda in (
                (AJ_ORIGINAL, "Original", o, "La letra tal como se canta"),
                (AJ_PRONUNCIACION, "Pronunciación", p, "En letras latinas: romaji, coreano, pinyin, cirílico"),
                (AJ_TRADUCCION, "Traducción", t, f"Al {nombre_destino(self.ctx.ajustes).lower()}, debajo de cada línea")):
            a = m.addAction(nombre)
            a.setCheckable(True)
            a.setChecked(puesto)
            a.setToolTip(ayuda)
            a.toggled.connect(lambda si, c=clave: self._poner_capa(c, si))
        sub = m.addMenu(f"Traducir al: {nombre_destino(self.ctx.ajustes)}")
        sub.setStyleSheet(MENU)
        elegido = str(self.ctx.ajustes.get(AJ_TRADUCIR_A, "") or "")
        for c, n in IDIOMAS_TRADUCCION:
            x = sub.addAction(n)
            x.setCheckable(True)
            x.setChecked(c == elegido)
            x.triggered.connect(lambda _=False, c=c: poner_destino(self.ctx, c))
        m.addSeparator()
        a = m.addAction("Modo aprender: toca una palabra")
        a.setCheckable(True)
        a.setChecked(aprendiendo(self.ctx.ajustes))
        a.toggled.connect(lambda si: poner(self.ctx, AJ_APRENDER, si))
        n = len(palabras_aprendidas.de_la_app().todas())
        m.addAction(f"Mis palabras ({n})" if n else "Mis palabras").triggered.connect(self._abrir_mis_palabras)

    def _poner_capa(self, clave, si):
        poner(self.ctx, clave, si)
        if self._al_cambiar is not None:
            self._al_cambiar()

    def _abrir_mis_palabras(self):
        abrir_mis_palabras(self.window())

    def paintEvent(self, e):
        super().paintEvent(e)
        # la flechita, dibujada (el estilo del sistema la pinta oscura sobre el botón oscuro)
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        color = QColor("#06070A") if self.isChecked() else QColor(255, 255, 255, 230)
        cx, cy = self.width() - 15.0, self.height() / 2.0 + 1.0
        ruta = QPainterPath()
        ruta.moveTo(cx - 4, cy - 2)
        ruta.lineTo(cx, cy + 2)
        ruta.lineTo(cx + 4, cy - 2)
        p.setPen(QPen(color, 1.8, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
        p.drawPath(ruta)
        p.setPen(QPen(QColor(6, 7, 10, 60) if self.isChecked() else QColor(255, 255, 255, 60), 1))
        p.drawLine(QPointF(self.width() - 25.5, 8), QPointF(self.width() - 25.5, self.height() - 8))
        p.end()


# ------------------------------------------------------------------ la tarjeta de una palabra

class TarjetaPalabra(QFrame):
    """La tarjetita del modo aprender: la palabra, cómo se pronuncia, qué significa y «Guardar palabra»."""

    def __init__(self, ctx, palabra, idioma="", pronunciacion="", cancion="", artista="", padre=None):
        super().__init__(padre, Qt.Popup | Qt.FramelessWindowHint | Qt.NoDropShadowWindowHint)
        self.ctx = ctx
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.setAttribute(Qt.WA_DeleteOnClose)
        self.datos = {"palabra": palabra, "idioma": idioma, "pronunciacion": pronunciacion, "significado": ""}
        self.cancion, self.artista = cancion, artista
        self.estado = "buscando"                         # buscando | listo | sin_red
        caja = QFrame(self)
        caja.setObjectName("tarjeta")
        caja.setStyleSheet(
            f"QFrame#tarjeta{{background:{C['superficie2']};border:1px solid {C['borde_claro']};border-radius:14px;}}"
            f"QLabel{{background:transparent;color:{C['texto']};}}")
        fuera = QVBoxLayout(self)
        fuera.setContentsMargins(6, 6, 6, 6)
        fuera.addWidget(caja)
        v = QVBoxLayout(caja)
        v.setContentsMargins(18, 14, 18, 14)
        v.setSpacing(4)
        self.et_idioma = QLabel()
        self.et_idioma.setStyleSheet(f"color:{C['texto3']};font-size:11px;font-weight:800;letter-spacing:1px;")
        self.et_palabra = QLabel(palabra)
        self.et_palabra.setStyleSheet("font-size:26px;font-weight:800;")
        self.et_palabra.setTextInteractionFlags(Qt.TextSelectableByMouse)
        self.et_pron = QLabel()
        self.et_pron.setStyleSheet(f"color:{C['acento_alto']};font-size:14px;font-style:italic;font-weight:600;")
        self.et_sig = QLabel("Buscando su significado…")
        self.et_sig.setWordWrap(True)
        self.et_sig.setStyleSheet(f"color:{C['texto2']};font-size:15px;font-weight:600;")
        for w in (self.et_idioma, self.et_palabra, self.et_pron, self.et_sig):
            v.addWidget(w)
        v.addSpacing(8)
        fila = QHBoxLayout()
        fila.setSpacing(8)
        self.bt_guardar = QPushButton("Guardar palabra")
        self.bt_guardar.setCursor(Qt.PointingHandCursor)
        self.bt_guardar.clicked.connect(self._guardar)
        self.bt_mis = QPushButton("Mis palabras")
        self.bt_mis.setCursor(Qt.PointingHandCursor)
        self.bt_mis.clicked.connect(self._mis_palabras)
        for b, principal in ((self.bt_guardar, True), (self.bt_mis, False)):
            b.setStyleSheet(_estilo_pildora(principal))
            fila.addWidget(b)
        fila.addStretch(1)
        v.addLayout(fila)
        self.setFixedWidth(320)
        self._pintar()

    def _pintar(self):
        d = self.datos
        self.et_idioma.setText(palabras_aprendidas.nombre_idioma(d.get("idioma")).upper() if d.get("idioma")
                               else "PALABRA")
        self.et_pron.setText(d.get("pronunciacion") or "")
        self.et_pron.setVisible(bool(d.get("pronunciacion")))
        if self.estado == "buscando":
            self.et_sig.setText("Buscando su significado…")
        elif self.estado == "sin_red":
            self.et_sig.setText("No se pudo buscar el significado. Revisa tu conexión y vuelve a tocar la palabra.")
        else:
            self.et_sig.setText(d.get("significado") or "Esta palabra no tiene traducción (es un nombre o una "
                                                        "expresión).")
        guardada = palabras_aprendidas.de_la_app().esta(d["palabra"], d.get("idioma"))
        self.bt_guardar.setText("Guardada ✓" if guardada else "Guardar palabra")
        self.bt_guardar.setToolTip("Quitar de Mis palabras" if guardada else "Llevarla a Mis palabras para repasarla")
        self.bt_guardar.setEnabled(self.estado != "buscando")
        self.adjustSize()

    def buscar(self):
        """Pide el significado en segundo plano (la tarjeta ya está a la vista)."""
        d = self.datos
        en_segundo_plano(traductor.traducir_palabra, d["palabra"], "es", d.get("idioma") or "",
                         ok=self._llego, error=lambda _e: self._llego(None), dueno=self)

    def _llego(self, r):
        if r is None:
            self.estado = "sin_red"
        else:
            self.estado = "listo"
            self.datos.update({k: v for k, v in r.items() if v or k == "significado"})
        self._pintar()

    def _guardar(self):
        d = self.datos
        almacen = palabras_aprendidas.de_la_app()
        if almacen.esta(d["palabra"], d.get("idioma")):
            almacen.quitar(d["palabra"], d.get("idioma"))
            avisar = "Quitada de Mis palabras"
        else:
            almacen.guardar(d["palabra"], d.get("idioma"), d.get("pronunciacion"), d.get("significado"),
                            self.cancion, self.artista)
            avisar = f"«{d['palabra']}» guardada en Mis palabras"
        self._pintar()
        f = getattr(self.ctx, "avisar", None)
        if f is not None:
            f(avisar)

    def _mis_palabras(self):
        padre = self.parentWidget()
        self.close()
        abrir_mis_palabras(padre.window() if padre is not None else None)


def _estilo_pildora(principal):
    if principal:
        return (f"QPushButton{{border:none;border-radius:13px;padding:6px 14px;font-size:13px;font-weight:800;"
                f"color:{C['acento_texto']};background:{C['acento']};}}"
                f"QPushButton:hover{{background:{C['acento_alto']};}}"
                f"QPushButton:disabled{{background:{C['superficie3']};color:{C['texto3']};}}")
    return (f"QPushButton{{border:none;border-radius:13px;padding:6px 14px;font-size:13px;font-weight:800;"
            f"color:{C['texto']};background:{C['superficie3']};}}"
            f"QPushButton:hover{{background:{C['borde_claro']};}}")


def mostrar_tarjeta(ctx, vista, palabra, punto_global, idioma="", pronunciacion=""):
    """Abre la tarjeta de `palabra` junto a `punto_global` (sin salirse de la pantalla) y busca su significado."""
    pista = getattr(ctx.reproductor, "actual", None) or {}
    artista = pista.get("artista") or ", ".join(a.get("nombre", "") for a in pista.get("artistas") or [])
    t = TarjetaPalabra(ctx, palabra, idioma, pronunciacion, pista.get("titulo") or "", artista, vista)
    t.adjustSize()
    pantalla = vista.screen().availableGeometry() if vista.screen() is not None else None
    x, y = int(punto_global.x() - t.width() / 2), int(punto_global.y() + 18)
    if pantalla is not None:
        x = max(pantalla.left() + 8, min(x, pantalla.right() - t.width() - 8))
        if y + t.height() > pantalla.bottom() - 8:
            y = int(punto_global.y() - t.height() - 18)
    t.move(x, y)
    t.show()
    t.buscar()
    return t


# ------------------------------------------------------------------ Mis palabras

class DialogoMisPalabras(QDialog):
    """Las palabras guardadas, por idioma. «Repasar» esconde los significados: se descubren con un clic y se
    marca si se sabía."""

    def __init__(self, padre=None, almacen=None):
        super().__init__(padre)
        self.almacen = almacen or palabras_aprendidas.de_la_app()
        self.setWindowTitle("Mis palabras")
        self.setMinimumSize(460, 520)
        self.setStyleSheet(f"QDialog{{background:{C['panel']};}} QLabel{{color:{C['texto']};background:transparent;}}")
        self.idioma = ""
        self.repasando = False
        self.vistas = set()                              # palabras descubiertas en el repaso
        v = QVBoxLayout(self)
        v.setContentsMargins(22, 20, 22, 18)
        v.setSpacing(10)
        tit = QLabel("Mis palabras")
        tit.setStyleSheet("font-size:22px;font-weight:800;")
        v.addWidget(tit)
        self.et_ayuda = QLabel()
        self.et_ayuda.setWordWrap(True)
        self.et_ayuda.setStyleSheet(f"color:{C['texto2']};font-size:13px;")
        v.addWidget(self.et_ayuda)
        self.fila_idiomas = QHBoxLayout()
        self.fila_idiomas.setSpacing(6)
        v.addLayout(self.fila_idiomas)
        self.lista = QWidget()
        self.lista.setStyleSheet("background:transparent;")
        self.v_lista = QVBoxLayout(self.lista)
        self.v_lista.setContentsMargins(0, 0, 4, 0)
        self.v_lista.setSpacing(8)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.NoFrame)
        scroll.setStyleSheet("QScrollArea{background:transparent;}")
        scroll.setWidget(self.lista)
        v.addWidget(scroll, 1)
        abajo = QHBoxLayout()
        self.bt_repasar = QPushButton("Repasar")
        self.bt_repasar.setCheckable(True)
        self.bt_repasar.setToolTip("Esconde los significados: intenta recordarlos y descúbrelos con un clic")
        self.bt_repasar.toggled.connect(self._repasar)
        self.bt_cerrar = QPushButton("Cerrar")
        self.bt_cerrar.clicked.connect(self.close)
        for b, principal in ((self.bt_repasar, True), (self.bt_cerrar, False)):
            b.setCursor(Qt.PointingHandCursor)
            b.setStyleSheet(_estilo_pildora(principal) + "QPushButton:checked{background:#FFFFFF;color:#06070A;}")
        abajo.addWidget(self.bt_repasar)
        abajo.addStretch(1)
        abajo.addWidget(self.bt_cerrar)
        v.addLayout(abajo)
        self.almacen.suscribir(self._refrescar_luego)
        self._t = QTimer(self)
        self._t.setSingleShot(True)
        self._t.setInterval(0)
        self._t.timeout.connect(self.refrescar)
        self.refrescar()

    def _refrescar_luego(self):
        try:
            self._t.start()
        except RuntimeError:
            pass

    def _repasar(self, si):
        self.repasando = bool(si)
        self.vistas = set()
        self.refrescar()

    def poner_idioma(self, codigo):
        self.idioma = codigo
        self.vistas = set()
        self.refrescar()

    def refrescar(self):
        idiomas = self.almacen.idiomas()
        if idiomas and self.idioma not in {c for c, _n in idiomas}:
            self.idioma = idiomas[0][0]
        _vaciar(self.fila_idiomas)
        for codigo, n in idiomas:
            b = QPushButton(f"{palabras_aprendidas.nombre_idioma(codigo)} · {n}")
            b.setCheckable(True)
            b.setChecked(codigo == self.idioma)
            b.setCursor(Qt.PointingHandCursor)
            b.setStyleSheet(_estilo_pildora(False) + "QPushButton:checked{background:#FFFFFF;color:#06070A;}")
            b.clicked.connect(lambda _c=False, c=codigo: self.poner_idioma(c))
            self.fila_idiomas.addWidget(b)
        self.fila_idiomas.addStretch(1)
        _vaciar(self.v_lista)
        palabras = self.almacen.todas(self.idioma) if idiomas else []
        self.bt_repasar.setEnabled(bool(palabras))
        if not palabras:
            self.et_ayuda.setText("Aún no has guardado palabras. En la letra, abre la flechita de «Traducir», "
                                  "enciende «Modo aprender» y toca una palabra.")
            vacio = QLabel("Las palabras que guardes aparecerán aquí, por idioma.")
            vacio.setStyleSheet(f"color:{C['texto3']};font-size:14px;padding:30px 0;")
            vacio.setAlignment(Qt.AlignCenter)
            self.v_lista.addWidget(vacio)
        else:
            self.et_ayuda.setText("Haz clic en una palabra para ver qué significa." if self.repasando else
                                  "Las palabras que guardaste en el modo aprender.")
            for d in palabras:
                self.v_lista.addWidget(self._tarjeta(d))
        self.v_lista.addStretch(1)

    def _tarjeta(self, d):
        f = QFrame()
        f.setObjectName("palabra")
        f.setStyleSheet(f"QFrame#palabra{{background:{C['superficie2']};border-radius:12px;}}")
        h = QHBoxLayout(f)
        h.setContentsMargins(14, 10, 10, 10)
        izq = QVBoxLayout()
        izq.setSpacing(1)
        p = QLabel(d["palabra"])
        p.setStyleSheet("font-size:18px;font-weight:800;")
        izq.addWidget(p)
        if d.get("pronunciacion"):
            pr = QLabel(d["pronunciacion"])
            pr.setStyleSheet(f"color:{C['acento_alto']};font-size:13px;font-style:italic;")
            izq.addWidget(pr)
        clave = (d.get("idioma"), d["palabra"])
        oculto = self.repasando and clave not in self.vistas
        s = QLabel("· · ·  clic para descubrir" if oculto else (d.get("significado") or "(sin traducción)"))
        s.setWordWrap(True)
        s.setStyleSheet(f"color:{C['texto3'] if oculto else C['texto2']};font-size:14px;")
        izq.addWidget(s)
        if d.get("cancion") and not oculto:
            c = QLabel(f"De «{d['cancion']}»" + (f" · {d['artista']}" if d.get("artista") else ""))
            c.setStyleSheet(f"color:{C['texto3']};font-size:11px;")
            izq.addWidget(c)
        h.addLayout(izq, 1)
        if self.repasando and not oculto:
            for texto, sabida in (("La sabía", True), ("Otra vez", False)):
                b = QPushButton(texto)
                b.setCursor(Qt.PointingHandCursor)
                b.setStyleSheet(_estilo_pildora(sabida))
                b.clicked.connect(lambda _c=False, dd=d, sb=sabida: self._repasada(dd, sb))
                h.addWidget(b, 0, Qt.AlignVCenter)
        elif not self.repasando:
            q = QPushButton("Quitar")
            q.setCursor(Qt.PointingHandCursor)
            q.setToolTip("Quitar de Mis palabras")
            q.setStyleSheet(_estilo_pildora(False))
            q.clicked.connect(lambda _c=False, dd=d: self.almacen.quitar(dd["palabra"], dd.get("idioma")))
            h.addWidget(q, 0, Qt.AlignVCenter)
        if oculto:
            f.setCursor(Qt.PointingHandCursor)
            f.mousePressEvent = lambda _e, c=clave: self._descubrir(c)
        return f

    def _descubrir(self, clave):
        self.vistas.add(clave)
        self.refrescar()

    def _repasada(self, d, sabida):
        self.almacen.repasada(d["palabra"], d.get("idioma"), sabida)
        self.vistas.discard((d.get("idioma"), d["palabra"]))


def _vaciar(layout):
    while layout.count():
        it = layout.takeAt(0)
        w = it.widget()
        if w is not None:
            w.hide()                                     # fuera ya de la vista (se borra en el próximo ciclo)
            w.deleteLater()
        elif it.layout() is not None:
            _vaciar(it.layout())


_dialogo = None


def abrir_mis_palabras(padre=None):
    """Abre (o trae al frente) «Mis palabras»."""
    global _dialogo
    try:
        if _dialogo is not None and _dialogo.isVisible():
            _dialogo.raise_()
            _dialogo.activateWindow()
            return _dialogo
    except RuntimeError:
        _dialogo = None
    _dialogo = DialogoMisPalabras(padre)
    _dialogo.setAttribute(Qt.WA_DeleteOnClose)
    _dialogo.show()
    return _dialogo


def rect_subrayado(x0, x1, y, alto):
    """La rayita bajo la palabra que se puede tocar en el modo aprender."""
    return QRectF(x0, y + alto * 0.02, max(4.0, x1 - x0), max(2.0, alto * 0.06))
