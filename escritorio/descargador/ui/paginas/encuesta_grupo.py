# -*- coding: utf-8 -*-
"""Encuestas musicales de los grupos (como en la app del teléfono): la tarjeta que se ve en la conversación
(opciones con carátula, fragmento para escuchar, barras de resultado animadas, ganadora, poner la ganadora
y hacer una lista con las opciones) y el diálogo para armar una."""

from PySide6.QtCore import QEasingCurve, QRectF, Qt, QTimer, QVariantAnimation
from PySide6.QtGui import QColor, QPainter
from PySide6.QtWidgets import (QButtonGroup, QCheckBox, QDialog, QFrame, QHBoxLayout, QLabel, QLineEdit,
                               QMessageBox, QPushButton, QRadioButton, QScrollArea, QVBoxLayout, QWidget)

from ... import grupos as G
from ...hilos import en_segundo_plano
from .. import iconos
from ..componentes import Portada, _borrar_layout
from ..estilos import C


def _html(t):
    return str(t or "").replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def _motivo(e):
    from ...nube import ErrorNube, SinConexion
    if isinstance(e, SinConexion):
        return "No hay conexión. Revisa tu internet."
    if isinstance(e, ErrorNube):
        return str(e)
    return "Algo falló. Vuelve a intentarlo."


def _etiqueta(texto, estilo="", envolver=True):
    et = QLabel(texto)
    et.setWordWrap(envolver)
    et.setStyleSheet(f"background:transparent;{estilo}")
    return et


def _boton(texto, principal=False, tip=""):
    b = QPushButton(texto)
    b.setObjectName("principal" if principal else "contorno")
    b.setCursor(Qt.PointingHandCursor)
    if tip:
        b.setToolTip(tip)
    return b


# ================================================================ una opción (con su barra animada)

class FilaOpcion(QPushButton):
    """Botón de una opción: detrás, la barra del resultado crece animada."""

    def __init__(self, opcion, padre=None):
        super().__init__(padre)
        self.opcion = opcion
        self._valor = 0.0
        self.ganadora = False
        self.setCursor(Qt.PointingHandCursor)
        self.setMinimumHeight(54)
        self.setFocusPolicy(Qt.StrongFocus)
        self._anim = QVariantAnimation(self)
        self._anim.setDuration(700)
        self._anim.setEasingCurve(QEasingCurve.OutCubic)
        self._anim.valueChanged.connect(self._al_valor)

    def _al_valor(self, v):
        self._valor = float(v)
        self.update()

    def poner_parte(self, parte, animar=True):
        parte = max(0.0, min(1.0, float(parte)))
        self._anim.stop()
        if not animar or abs(parte - self._valor) < 0.001:
            self._valor = parte
            self.update()
            return
        self._anim.setStartValue(self._valor)
        self._anim.setEndValue(parte)
        self._anim.start()

    @property
    def valor(self):
        return self._valor

    def paintEvent(self, e):
        super().paintEvent(e)
        if self._valor <= 0:
            return
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        c = QColor(C["acento"])
        c.setAlphaF(0.36 if self.ganadora else 0.22)
        p.setPen(Qt.NoPen)
        p.setBrush(c)
        r = QRectF(self.rect()).adjusted(1, 1, -1, -1)
        r.setWidth(max(0.0, r.width() * self._valor))
        p.drawRoundedRect(r, 10, 10)
        p.end()


# ================================================================ la tarjeta

class TarjetaEncuesta(QFrame):
    ANCHO = 420

    def __init__(self, ctx, api, e, al_cambiar=None, padre=None):
        super().__init__(padre)
        self.ctx, self.api = ctx, api
        self.e = e
        self.al_cambiar = al_cambiar
        self._turno = 0
        self._sonando = None          # número de la opción cuyo fragmento suena
        self.filas = {}
        self.setObjectName("tarjeta_encuesta")
        self.setMaximumWidth(self.ANCHO)
        self.setMinimumWidth(280)
        self.setStyleSheet(f"QFrame#tarjeta_encuesta{{background:qlineargradient(x1:0,y1:0,x2:1,y2:1,"
                           f"stop:0 {self._mezcla()},stop:1 {C['superficie2']});"
                           f"border:1px solid {self._acento(0.4)};border-radius:16px;}}")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(14, 12, 14, 10)
        self.v.setSpacing(6)
        self._reloj_cierre = QTimer(self)
        self._reloj_cierre.setSingleShot(True)
        self._reloj_cierre.timeout.connect(lambda: self.poner(self.e, animar=False))
        self._pintar(animar=False)

    @staticmethod
    def _acento(alfa):
        c = QColor(C["acento"])
        c.setAlphaF(alfa)
        return c.name(QColor.HexArgb)

    @staticmethod
    def _mezcla():
        a, b = QColor(C["superficie2"]), QColor(C["acento"])
        t = 0.14
        return QColor(int(a.red() + (b.red() - a.red()) * t), int(a.green() + (b.green() - a.green()) * t),
                      int(a.blue() + (b.blue() - a.blue()) * t)).name()

    # ------------------------------------------------------------ datos
    def poner(self, e, animar=True):
        """Llega una versión nueva (voto, sondeo o cierre): se redibuja y las barras van del valor viejo al nuevo."""
        antes = {n: f.valor for n, f in self.filas.items()}
        self.e = e
        self._pintar(animar=animar, antes=antes)
        if self.al_cambiar:
            self.al_cambiar(e)

    def _resultados(self):
        e = self.e
        return bool(e.get("he_votado")) or not G.abierta_ahora(e) or bool(e.get("mia"))

    # ------------------------------------------------------------ dibujo
    def _pintar(self, animar=True, antes=None):
        antes = antes or {}
        _borrar_layout(self.v)
        self.filas = {}
        e = self.e
        abierta = G.abierta_ahora(e)
        resultados = self._resultados()
        cab = QHBoxLayout()
        cab.setSpacing(6)
        cab.addWidget(_etiqueta("📊", "font-size:15px;", False))
        cab.addWidget(_etiqueta(f"Encuesta · {G.reglas(e)}",
                                f"color:{C['acento']};font-weight:800;font-size:12px;", False), 1)
        self.et_cierre = _etiqueta(G.texto_cierre(e),
                                   f"color:{C['texto2'] if not abierta else C['acento']};font-size:11px;font-weight:700;"
                                   f"background:{C['superficie3'] if not abierta else self._acento(0.14)};"
                                   "border-radius:9px;padding:2px 8px;", False)
        cab.addWidget(self.et_cierre)
        self.v.addLayout(cab)
        self.v.addWidget(_etiqueta(_html(e.get("pregunta")), "font-size:16px;font-weight:900;"))
        gan = [] if abierta else G.ganadoras(e)
        ayuda = (("Cerró sin votos." if not gan else "Terminó en empate." if len(gan) > 1 else "Ya hay ganadora.")
                 if not abierta else "Elige una o varias opciones." if e.get("varias") else "Elige una opción para votar.")
        self.v.addWidget(_etiqueta(ayuda, f"color:{C['texto3']};font-size:11px;"))
        for o in e.get("opciones") or []:
            fila = self._fila(o, abierta, resultados)
            self.filas[o["n"]] = fila
            self.v.addWidget(fila)
            fila._valor = antes.get(o["n"], 0.0)
            fila.poner_parte(G.parte(e, o) if resultados else 0.0, animar=animar)
        pie = QHBoxLayout()
        n = int(e.get("votantes") or 0)
        pie.addWidget(_etiqueta("Nadie votó todavía" if n == 0 else f"{n} {'persona votó' if n == 1 else 'personas votaron'}",
                                f"color:{C['texto3']};font-size:11px;", False), 1)
        if not e.get("anonima") and n > 0 and resultados:
            self.bt_votos = _boton("Ver votos", tip="Quién votó cada opción")
            self.bt_votos.clicked.connect(self._ver_votos)
            pie.addWidget(self.bt_votos)
        if e.get("puedo_cerrar") and abierta:
            self.bt_cerrar = _boton("Cerrar", tip="Cerrar la encuesta ahora")
            self.bt_cerrar.clicked.connect(self._cerrar)
            pie.addWidget(self.bt_cerrar)
        self.v.addLayout(pie)
        if not abierta and (G.cancion_ganadora(e) or G.canciones_por_votos(e)):
            fin = QHBoxLayout()
            fin.setSpacing(8)
            if G.cancion_ganadora(e):
                b = _boton("Poner la ganadora", principal=True)
                b.setIcon(iconos.icono("reproducir", 14, C["acento_texto"]))
                b.clicked.connect(self._poner_ganadora)
                fin.addWidget(b)
            if G.canciones_por_votos(e):
                b = _boton("Hacer lista con las opciones")
                b.clicked.connect(self._hacer_lista)
                fin.addWidget(b)
            fin.addStretch(1)
            self.v.addLayout(fin)
        # al llegar la hora de cierre se redibuja sola
        self._reloj_cierre.stop()
        c = e.get("cierra_ts")
        if abierta and c is not None:
            import time
            falta = c - time.time()
            if 0 < falta < 2 * 3600:
                self._reloj_cierre.start(int(falta * 1000) + 1000)

    def _fila(self, o, abierta, resultados):
        b = FilaOpcion(o)
        b.ganadora = bool(o.get("ganadora")) and not abierta
        borde = C["acento"] if b.ganadora else self._acento(0.6) if o.get("mio") else C["borde"]
        b.setStyleSheet(f"QPushButton{{background:{C['superficie']};border:{2 if b.ganadora else 1}px solid {borde};"
                        f"border-radius:11px;text-align:left;padding:0;}}"
                        f"QPushButton:hover{{border-color:{C['acento']};}}")
        b.setEnabled(True)
        b.setCursor(Qt.PointingHandCursor if abierta else Qt.ArrowCursor)
        h = QHBoxLayout(b)
        h.setContentsMargins(8, 6, 6, 6)
        h.setSpacing(8)
        varias = bool(self.e.get("varias"))
        marca = ("☑" if varias else "◉") if o.get("mio") else ("☐" if varias else "○")
        h.addWidget(_etiqueta(marca, f"color:{C['acento'] if o.get('mio') else C['texto3']};font-size:15px;", False))
        if o.get("pista"):
            por = Portada(40, radio=7)
            por.set_url(o["pista"].get("miniatura") or "")
            h.addWidget(por)
        else:
            h.addWidget(_etiqueta("Aa", f"background:{C['superficie3']};color:{C['texto2']};border-radius:7px;"
                                        "font-weight:900;padding:10px 8px;", False))
        col = QVBoxLayout()
        col.setSpacing(0)
        if b.ganadora:
            col.addWidget(_etiqueta("🏆 Ganadora", f"color:{C['acento']};font-size:11px;font-weight:900;", False))
        col.addWidget(_etiqueta(_html(o.get("titulo")), "font-weight:800;font-size:13px;"))
        if o.get("artista"):
            col.addWidget(_etiqueta(_html(o["artista"]), f"color:{C['texto2']};font-size:11px;", False))
        h.addLayout(col, 1)
        if o.get("pista"):
            esc = QPushButton("⏹" if self._sonando == o["n"] else "🎧")
            esc.setFixedSize(32, 32)
            esc.setCursor(Qt.PointingHandCursor)
            esc.setToolTip("Callar el fragmento" if self._sonando == o["n"] else "Escuchar un fragmento")
            esc.setStyleSheet(f"QPushButton{{background:{C['superficie3']};border:none;border-radius:16px;font-size:14px;}}"
                              f"QPushButton:hover{{background:{self._acento(0.3)};}}")
            esc.clicked.connect(lambda _=False, o=o: self._fragmento(o))
            h.addWidget(esc)
        if resultados:
            h.addWidget(_etiqueta(f"{G.porcentaje(self.e, o)} %",
                                  f"font-weight:900;font-size:13px;color:{C['acento'] if b.ganadora else C['texto']};"
                                  "min-width:40px;qproperty-alignment:AlignRight;", False))
        for w in b.findChildren(QLabel):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        if abierta and self.api is not None:
            b.clicked.connect(lambda _=False, o=o: self._votar(o))
        return b

    # ------------------------------------------------------------ acciones
    def _votar(self, o):
        if not G.abierta_ahora(self.e):
            return
        antes = self.e
        elegidas = G.al_tocar(antes, o["n"])
        self._turno += 1
        turno = self._turno
        self.poner(G.con_voto(antes, elegidas))   # al instante

        def ok(r):
            if turno == self._turno:
                self.poner(r)

        def fallo(err):
            if turno == self._turno:
                self.poner(antes)
                self.ctx.avisar(_motivo(err))

        en_segundo_plano(self.api.votar, antes["mensaje"], elegidas, ok=ok, error=fallo, dueno=self, urgente=True)

    def _cerrar(self):
        si = QMessageBox.question(self, "Cerrar la encuesta", "¿Cerrar la encuesta? Nadie más podrá votar y se verá cuál ganó.")
        if si != QMessageBox.Yes:
            return
        en_segundo_plano(self.api.cerrar_encuesta, self.e["mensaje"], ok=self.poner,
                         error=lambda err: self.ctx.avisar(_motivo(err)), dueno=self, urgente=True)

    def _fragmento(self, o):
        r = getattr(self.ctx, "reproductor", None)
        p = o["pista"]
        if self._sonando == o["n"]:
            self._callar()
            return
        self._callar()
        self._sonando = o["n"]
        if r is not None and hasattr(r, "probar_tramo"):
            r.probar_tramo(p, G.inicio_fragmento(p), segundos=G.SEGUNDOS_FRAGMENTO,
                           contexto={"tipo": "grupo", "id": "encuesta", "titulo": "Encuesta del grupo"}, aviso_fin="")
        else:
            self.ctx.reproducir_pista(p)
        # el reproductor se calla solo; aquí solo vuelve el botón a «escuchar»
        QTimer.singleShot((G.SEGUNDOS_FRAGMENTO + 6) * 1000, lambda n=o["n"]: self._fin_fragmento(n))
        self._pintar(animar=False, antes={n: f.valor for n, f in self.filas.items()})

    def _fin_fragmento(self, n):
        try:
            if self._sonando == n:
                self._sonando = None
                self._pintar(animar=False, antes={k: f.valor for k, f in self.filas.items()})
        except RuntimeError:
            pass

    def _callar(self):
        n = self._sonando
        self._sonando = None
        if n is None:
            return
        r = getattr(self.ctx, "reproductor", None)
        o = next((x for x in self.e.get("opciones") or [] if x["n"] == n), None)
        try:
            actual = getattr(r, "actual", None) or {}
            if o and o.get("pista") and actual.get("video_id") == o["pista"].get("video_id") \
                    and getattr(r, "estado", "") in ("sonando", "cargando"):
                r.pausar()
        except RuntimeError:
            pass
        self._pintar(animar=False, antes={k: f.valor for k, f in self.filas.items()})

    def _poner_ganadora(self):
        p = G.cancion_ganadora(self.e)
        if p:
            self._sonando = None
            self.ctx.reproducir_pista(p)

    def _hacer_lista(self):
        col = getattr(self.ctx, "coleccion", None)
        pistas = G.canciones_por_votos(self.e)
        if col is None or not pistas:
            return
        base = f"Encuesta: {self.e.get('pregunta') or ''}"
        if len(base) > 60:
            base = base[:59].rstrip() + "…"
        lid, nombre = None, base
        for i in range(1, 10):
            nombre = base if i == 1 else f"{base} ({i})"
            try:
                lid = col.crear_lista(nombre, "Las opciones de una encuesta de un grupo")
                break
            except ValueError:
                continue
        if lid is None:
            self.ctx.avisar("No se pudo crear la lista. Prueba otra vez.")
            return
        col.agregar_a_lista(lid, pistas)
        n = len(pistas)
        self.ctx.avisar(f"Lista «{nombre}» creada con {n} {'canción' if n == 1 else 'canciones'}")

    def _ver_votos(self):
        d = QDialog(self)
        d.setWindowTitle("Votos · Caudal")
        d.setMinimumWidth(420)
        v = QVBoxLayout(d)
        v.setContentsMargins(20, 16, 20, 14)
        v.addWidget(_etiqueta(_html(self.e.get("pregunta")), "font-size:17px;font-weight:900;"))
        n = int(self.e.get("votantes") or 0)
        v.addWidget(_etiqueta(f"{n} {'persona votó' if n == 1 else 'personas votaron'}", f"color:{C['texto2']};"))
        area = QScrollArea()
        area.setWidgetResizable(True)
        area.setFrameShape(QFrame.NoFrame)
        interior = QWidget()
        lv = QVBoxLayout(interior)
        lv.setContentsMargins(0, 0, 6, 0)
        for o in sorted(self.e.get("opciones") or [], key=lambda x: -int(x.get("votos") or 0)):
            lv.addWidget(_etiqueta(f"<b>{_html(o.get('titulo'))}</b> · {int(o.get('votos') or 0)}", "margin-top:8px;"))
            if not int(o.get("votos") or 0):
                lv.addWidget(_etiqueta("Nadie todavía", f"color:{C['texto3']};font-size:11px;"))
                continue
            nombres = [_html(x.get("nombre") or x.get("usuario") or "") for x in o.get("votantes") or []]
            sin = int(o.get("sin_nombre") or 0)
            if sin:
                nombres.append(f"y {sin} más" if nombres else f"{sin} {'voto' if sin == 1 else 'votos'} sin nombre")
            lv.addWidget(_etiqueta(", ".join(nombres), f"color:{C['texto2']};"))
        lv.addStretch(1)
        area.setWidget(interior)
        v.addWidget(area, 1)
        v.addWidget(_etiqueta("Algunos votos no muestran el nombre de quien votó.", f"color:{C['texto3']};font-size:11px;"))
        c = _boton("Listo", principal=True)
        c.clicked.connect(d.accept)
        v.addWidget(c, 0, Qt.AlignRight)
        self.dialogo_votos = d
        d.open()


# ================================================================ armar una encuesta

class DialogoCrearEncuesta(QDialog):
    def __init__(self, ctx, api, gid, padre=None, elegir=None):
        super().__init__(padre)
        self.ctx, self.api, self.gid = ctx, api, gid
        self.resultado = None          # (mensaje, encuesta) al publicar
        self.opciones = []             # [{"pista": ...} | {"texto": QLineEdit}]
        self._elegir = elegir          # cómo se elige una canción (se cambia en las pruebas)
        self.setWindowTitle("Hacer una encuesta · Caudal")
        self.setMinimumWidth(520)
        v = QVBoxLayout(self)
        v.setContentsMargins(22, 18, 22, 16)
        v.setSpacing(8)
        v.addWidget(_etiqueta("📊 Hacer una encuesta", "font-size:20px;font-weight:900;"))
        v.addWidget(_etiqueta("Pregunta al grupo y deja que voten entre canciones o lo que quieras.",
                              f"color:{C['texto2']};"))
        self.pregunta = QLineEdit()
        self.pregunta.setMaxLength(G.MAX_PREGUNTA)
        self.pregunta.setPlaceholderText("Ej.: ¿Cuál ponemos en la previa?")
        v.addWidget(self.pregunta)
        cab = QHBoxLayout()
        cab.addWidget(_etiqueta("Opciones", "font-weight:900;font-size:14px;", False), 1)
        self.et_cuantas = _etiqueta("", f"color:{C['texto3']};font-size:11px;", False)
        cab.addWidget(self.et_cuantas)
        v.addLayout(cab)
        self.lay_opciones = QVBoxLayout()
        self.lay_opciones.setSpacing(4)
        v.addLayout(self.lay_opciones)
        bts = QHBoxLayout()
        self.bt_cancion = _boton("+ Añadir canción", tip="Busca una canción en Caudal")
        self.bt_cancion.clicked.connect(self._anadir_cancion)
        self.bt_texto = _boton("+ Añadir texto")
        self.bt_texto.clicked.connect(lambda: self._anadir_texto())
        bts.addWidget(self.bt_cancion)
        bts.addWidget(self.bt_texto)
        bts.addStretch(1)
        v.addLayout(bts)
        self.varias = QCheckBox("Varias respuestas: cada persona puede elegir más de una opción")
        self.anonima = QCheckBox("Anónima: nadie ve quién votó qué, ni quien modera el grupo")
        v.addWidget(self.varias)
        v.addWidget(self.anonima)
        v.addWidget(_etiqueta("Cierra en", "font-weight:900;font-size:14px;margin-top:4px;", False))
        fila = QHBoxLayout()
        self.grupo_cierre = QButtonGroup(self)
        self.radios_cierre = {}
        for horas, nombre in G.CIERRES:
            rb = QRadioButton(nombre)
            rb.setChecked(horas == 24)
            self.grupo_cierre.addButton(rb)
            self.radios_cierre[horas] = rb
            fila.addWidget(rb)
        fila.addStretch(1)
        v.addLayout(fila)
        v.addWidget(_etiqueta("Quien hace la encuesta o quien modera el grupo puede cerrarla antes.",
                              f"color:{C['texto3']};font-size:11px;"))
        self.error = _etiqueta("", f"color:{C['error']};font-weight:700;")
        self.error.hide()
        v.addWidget(self.error)
        pie = QHBoxLayout()
        pie.addStretch(1)
        c = _boton("Cancelar")
        c.clicked.connect(self.reject)
        self.bt_publicar = _boton("Publicar encuesta", principal=True)
        self.bt_publicar.clicked.connect(self._publicar)
        pie.addWidget(c)
        pie.addWidget(self.bt_publicar)
        v.addLayout(pie)
        self._pintar_opciones()

    @property
    def horas(self):
        for h, rb in self.radios_cierre.items():
            if rb.isChecked():
                return h
        return 24

    def _fallo(self, t):
        self.error.setText(t)
        self.error.setVisible(bool(t))

    def _pintar_opciones(self):
        # los campos de texto se reutilizan (no se pierde lo escrito): se ponen a salvo antes de quitar las filas
        for o in self.opciones:
            if o.get("campo") is not None:
                o["campo"].setParent(self)
        while self.lay_opciones.count():
            it = self.lay_opciones.takeAt(0)
            w = it.widget()
            if w is not None:
                w.setParent(None)
        if not self.opciones:
            self.lay_opciones.addWidget(_etiqueta("Añade de 2 a 6 opciones: canciones de la búsqueda o textos cortos.",
                                                  f"color:{C['texto3']};font-size:11px;"))
        for i, o in enumerate(self.opciones):
            fila = QWidget()
            h = QHBoxLayout(fila)
            h.setContentsMargins(0, 0, 0, 0)
            h.addWidget(_etiqueta(f"{i + 1}", f"color:{C['acento']};font-weight:900;min-width:16px;", False))
            if o.get("pista"):
                p = o["pista"]
                por = Portada(36, radio=6)
                por.set_url(p.get("miniatura") or "")
                h.addWidget(por)
                h.addWidget(_etiqueta(f"<b>{_html(p.get('titulo'))}</b><br><span style='color:{C['texto2']}'>"
                                      f"{_html(p.get('artista'))}</span>"), 1)
            else:
                h.addWidget(o["campo"], 1)
            q = QPushButton("✕")
            q.setFixedSize(28, 28)
            q.setToolTip("Quitar esta opción")
            q.setCursor(Qt.PointingHandCursor)
            q.setStyleSheet("background:transparent;border:none;font-size:14px;")
            q.clicked.connect(lambda _=False, o=o: self._quitar(o))
            h.addWidget(q)
            self.lay_opciones.addWidget(fila)
        llena = len(self.opciones) >= G.MAX_OPCIONES
        self.bt_cancion.setEnabled(not llena)
        self.bt_texto.setEnabled(not llena)
        self.et_cuantas.setText(f"{len(self.opciones)} de {G.MAX_OPCIONES}")

    def _quitar(self, o):
        if o in self.opciones:
            self.opciones.remove(o)
        self._pintar_opciones()

    def _anadir_cancion(self):
        if len(self.opciones) >= G.MAX_OPCIONES:
            return
        if self._elegir is not None:
            p = self._elegir()
        else:
            from .perfil_editar import DialogoElegirCancion
            d = DialogoElegirCancion(self.ctx, self, titulo="Elige una canción para la encuesta", ventana="Encuesta")
            if d.exec() != QDialog.Accepted or not d.elegida:
                return
            p = dict(d.elegida, duracion=d.duracion)
        if not p or not p.get("video_id"):
            if p:
                self._fallo("Solo se pueden poner canciones de YouTube Music, no archivos de tu PC.")
            return
        if any(o.get("pista") and o["pista"].get("video_id") == p.get("video_id") for o in self.opciones):
            self._fallo("Esa canción ya está en la encuesta.")
            return
        self._fallo("")
        self.opciones.append({"pista": p})
        self._pintar_opciones()

    def _anadir_texto(self, texto=""):
        if len(self.opciones) >= G.MAX_OPCIONES:
            return None
        campo = QLineEdit(texto)
        campo.setMaxLength(G.MAX_TEXTO_OPCION)
        campo.setPlaceholderText("Escribe la opción")
        self.opciones.append({"campo": campo})
        self._pintar_opciones()
        campo.setFocus()
        return campo

    def opciones_nuevas(self):
        return [G.opcion_cancion(o["pista"]) if o.get("pista") else G.opcion_texto(o["campo"].text())
                for o in self.opciones]

    def _publicar(self):
        nuevas = self.opciones_nuevas()
        problema = G.problema_encuesta(self.pregunta.text(), nuevas)
        if problema:
            self._fallo(problema)
            return
        self._fallo("")
        self.bt_publicar.setEnabled(False)
        self.bt_publicar.setText("Publicando…")

        def ok(r):
            self.resultado = r
            self.accept()

        def fallo(e):
            self.bt_publicar.setEnabled(True)
            self.bt_publicar.setText("Publicar encuesta")
            self._fallo(_motivo(e))

        en_segundo_plano(self.api.crear_encuesta, self.gid, self.pregunta.text(), nuevas,
                         self.varias.isChecked(), self.anonima.isChecked(), self.horas,
                         ok=ok, error=fallo, dueno=self, urgente=True)
