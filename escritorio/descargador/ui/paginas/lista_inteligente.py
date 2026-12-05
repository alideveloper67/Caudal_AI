# -*- coding: utf-8 -*-
"""Listas inteligentes: el editor de reglas (con la cuenta en vivo) y la página que la muestra como
una lista más (se reproduce, se mezcla con el DJ y se puede seleccionar)."""

import time

from PySide6.QtCore import QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QLinearGradient, QPainter, QPainterPath
from PySide6.QtWidgets import (QComboBox, QDialog, QDoubleSpinBox, QFrame, QHBoxLayout, QLabel, QLineEdit, QMenu,
                               QMessageBox, QPushButton, QSpinBox, QVBoxLayout, QWidget)

from ... import listas_inteligentes as LI
from ...hilos import en_segundo_plano
from .. import iconos
from ..componentes import (BarraAcciones, BotonIcono, Cabecera, ListaPistas, Pagina, SinResultados,
                           formato_duracion_larga)
from ..estilos import C, hoja


def _biblioteca_fondo(col):
    """[(pista, rasgos)] de toda tu música, leída con una conexión propia (en un hilo)."""
    from ...rasgos_biblioteca import biblioteca
    copiar = getattr(col, "copia_de_lectura", None)
    if copiar is None or str(getattr(col, "archivo", "")) == ":memory:":
        return biblioteca(col)
    with copiar() as c:
        return biblioteca(c)


# ================================================================ una regla

class FilaRegla(QWidget):
    """Campo + operador + valor, y la papelera."""

    def __init__(self, regla, al_cambiar, al_quitar, padre=None):
        super().__init__(padre)
        self.al_cambiar = al_cambiar
        h = QHBoxLayout(self)
        h.setContentsMargins(0, 0, 0, 0)
        h.setSpacing(8)
        self.campo = QComboBox()
        for c in LI.ORDEN_CAMPOS:
            self.campo.addItem(LI.CAMPOS[c][0], c)
        self.campo.setMinimumWidth(170)
        h.addWidget(self.campo)
        self.op = QComboBox()
        self.op.setMinimumWidth(150)
        h.addWidget(self.op)
        self.zona = QHBoxLayout()
        self.zona.setSpacing(6)
        h.addLayout(self.zona, 1)
        quitar = BotonIcono("papelera", 16, "Quitar esta regla", 30)
        quitar.clicked.connect(lambda: al_quitar(self))
        h.addWidget(quitar)
        self._valor = []
        i = self.campo.findData(regla.get("campo"))
        self.campo.setCurrentIndex(max(0, i))
        self._poner_ops(regla.get("op"))
        self._poner_valor(regla.get("valor"))
        self.campo.currentIndexChanged.connect(self._cambio_campo)
        self.op.currentIndexChanged.connect(self._cambio_op)

    def _tipo(self):
        return LI.CAMPOS[self.campo.currentData()][1]

    def _poner_ops(self, op=None):
        self.op.blockSignals(True)
        self.op.clear()
        for clave, texto in LI.OPERADORES[self._tipo()]:
            self.op.addItem(texto, clave)
        i = self.op.findData(op)
        self.op.setCurrentIndex(max(0, i))
        self.op.blockSignals(False)

    def _limpiar_valor(self):
        while self.zona.count():
            w = self.zona.takeAt(0).widget()
            if w is not None:
                w.deleteLater()
        self._valor = []

    def _numero(self, valor, campo):
        s = QDoubleSpinBox()
        s.setDecimals(1 if campo == "duracion" else 0)
        s.setRange(0, {"bpm": 250, "energia": 100, "duracion": 60}.get(campo, 100000))
        s.setSuffix({"bpm": " BPM", "energia": " %", "duracion": " min"}.get(campo, ""))
        try:
            s.setValue(float(valor))
        except (TypeError, ValueError):
            s.setValue({"bpm": 120, "energia": 50, "duracion": 3}.get(campo, 1))
        s.valueChanged.connect(lambda _v: self.al_cambiar())
        return s

    def _poner_valor(self, valor=None):
        self._limpiar_valor()
        campo, tipo, op = self.campo.currentData(), self._tipo(), self.op.currentData()
        if tipo == "bool":
            w = QComboBox()
            w.addItem("sí", True)
            w.addItem("no", False)
            w.setCurrentIndex(0 if valor in (None, True, 1) else 1)
            w.currentIndexChanged.connect(lambda _i: self.al_cambiar())
            self._valor = [w]
        elif tipo == "texto":
            w = QLineEdit(str(valor or ""))
            w.setPlaceholderText("8A" if campo == "tonalidad" else "Escribe…")
            w.textChanged.connect(lambda _t: self.al_cambiar())
            self._valor = [w]
        elif tipo == "opcion":
            w = QComboBox()
            for v, t in LI.opciones_de(campo):
                w.addItem(t, v)
            w.setCurrentIndex(max(0, w.findData(valor)))
            w.currentIndexChanged.connect(lambda _i: self.al_cambiar())
            self._valor = [w]
        elif tipo == "numero":
            if op == "entre":
                a, b = (valor if isinstance(valor, (list, tuple)) and len(valor) == 2
                        else ({"bpm": (120, 128), "energia": (30, 70), "duracion": (2, 5)}.get(campo, (1, 10))))
                self._valor = [self._numero(a, campo), self._numero(b, campo)]
                y = QLabel("y")
                y.setObjectName("secundario")
                self.zona.addWidget(self._valor[0])
                self.zona.addWidget(y)
                self.zona.addWidget(self._valor[1])
                self.zona.addStretch(1)
                return
            self._valor = [self._numero(valor if not isinstance(valor, (list, tuple)) else valor[0], campo)]
        elif tipo == "dias" and op != "nunca":
            w = QSpinBox()
            w.setRange(1, 3650)
            w.setSuffix(" días")
            try:
                w.setValue(int(float(valor)))
            except (TypeError, ValueError):
                w.setValue(30)
            w.valueChanged.connect(lambda _v: self.al_cambiar())
            self._valor = [w]
        for w in self._valor:
            self.zona.addWidget(w, 1 if isinstance(w, QLineEdit) else 0)
        self.zona.addStretch(1)

    def _cambio_campo(self, _i):
        self._poner_ops()
        self._poner_valor()
        self.al_cambiar()

    def _cambio_op(self, _i):
        actual = self.regla().get("valor")
        self._poner_valor(actual if not isinstance(actual, (list, tuple)) else None)
        self.al_cambiar()

    def regla(self):
        campo, tipo, op = self.campo.currentData(), self._tipo(), self.op.currentData()
        v = None
        if tipo in ("bool", "opcion"):
            v = self._valor[0].currentData() if self._valor else None
        elif tipo == "texto":
            v = self._valor[0].text().strip() if self._valor else ""
        elif tipo == "numero":
            nums = [w.value() for w in self._valor]
            v = nums if op == "entre" and len(nums) == 2 else (nums[0] if nums else None)
        elif tipo == "dias" and op != "nunca":
            v = self._valor[0].value() if self._valor else 30
        return {"campo": campo, "op": op, "valor": v}


# ================================================================ el editor

class DialogoListaInteligente(QDialog):
    def __init__(self, ctx, definicion=None, padre=None):
        super().__init__(padre or ctx.ventana)
        self.ctx = ctx
        self.definicion = dict(definicion or LI.nueva(self._nombre_libre()))
        self._pares = None
        self.setWindowTitle("Lista inteligente")
        self.setStyleSheet(hoja(iconos.flechas_qss()))
        self.setMinimumWidth(720)
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 22, 24, 18)
        v.setSpacing(12)
        t = QLabel("Lista inteligente" if definicion is None else "Editar la lista inteligente")
        t.setObjectName("titulo_seccion")
        v.addWidget(t)
        ayuda = QLabel("Elige reglas y la lista se arma sola con tu música: se actualiza cada vez que la abres.")
        ayuda.setObjectName("ayuda")
        ayuda.setWordWrap(True)
        v.addWidget(ayuda)
        self.nombre = QLineEdit(self.definicion.get("nombre") or "")
        self.nombre.setPlaceholderText("Nombre de la lista")
        v.addWidget(self.nombre)

        fila = QHBoxLayout()
        fila.setSpacing(8)
        fila.addWidget(QLabel("Canciones que cumplan"))
        self.modo = QComboBox()
        self.modo.addItem("todas las reglas", "todas")
        self.modo.addItem("alguna de las reglas", "alguna")
        self.modo.setCurrentIndex(1 if self.definicion.get("modo") == "alguna" else 0)
        self.modo.currentIndexChanged.connect(lambda _i: self._contar_pronto())
        fila.addWidget(self.modo)
        fila.addStretch(1)
        self.ejemplos = QPushButton("Empezar con un ejemplo")
        self.ejemplos.setObjectName("enlace")
        self.ejemplos.setCursor(Qt.PointingHandCursor)
        self.ejemplos.clicked.connect(self._menu_ejemplos)
        fila.addWidget(self.ejemplos)
        v.addLayout(fila)

        self.caja_reglas = QVBoxLayout()
        self.caja_reglas.setSpacing(8)
        v.addLayout(self.caja_reglas)
        self.filas = []
        for r in self.definicion.get("reglas") or []:
            self._anadir(r)
        mas = QPushButton("  Añadir regla")
        mas.setObjectName("contorno")
        mas.setIcon(iconos.icono("mas", 15, C["texto"]))
        mas.setCursor(Qt.PointingHandCursor)
        mas.clicked.connect(lambda: self._anadir({"campo": "bpm", "op": "entre", "valor": [120, 128]}, True))
        v.addWidget(mas, 0, Qt.AlignLeft)

        linea = QFrame()
        linea.setObjectName("separador")
        linea.setFixedHeight(1)
        v.addWidget(linea)
        fila = QHBoxLayout()
        fila.setSpacing(8)
        fila.addWidget(QLabel("Ordenar por"))
        self.orden = QComboBox()
        for c, texto in LI.ORDENES:
            self.orden.addItem(texto, c)
        orden = self.definicion.get("orden") or {}
        self.orden.setCurrentIndex(max(0, self.orden.findData(orden.get("campo") or "agregada")))
        fila.addWidget(self.orden)
        self.sentido = QComboBox()
        self.sentido.addItem("de mayor a menor", "desc")
        self.sentido.addItem("de menor a mayor", "asc")
        self.sentido.setCurrentIndex(1 if orden.get("sentido") == "asc" else 0)
        fila.addWidget(self.sentido)
        fila.addSpacing(16)
        fila.addWidget(QLabel("Como máximo"))
        self.limite = QSpinBox()
        self.limite.setRange(0, 5000)
        self.limite.setSpecialValueText("sin límite")
        self.limite.setSuffix(" canciones")
        self.limite.setValue(int(self.definicion.get("limite") or 0))
        fila.addWidget(self.limite)
        fila.addStretch(1)
        v.addLayout(fila)
        for w in (self.orden, self.sentido):
            w.currentIndexChanged.connect(lambda _i: self._contar_pronto())
        self.limite.valueChanged.connect(lambda _v: self._contar_pronto())

        self.cuenta = QLabel("Contando tus canciones…")
        self.cuenta.setStyleSheet(f"font-size:15px;font-weight:800;color:{C['acento']};")
        v.addWidget(self.cuenta)
        self.muestra = QLabel("")
        self.muestra.setObjectName("secundario")
        self.muestra.setWordWrap(True)
        v.addWidget(self.muestra)
        nota = QLabel("Se guarda en este equipo. Todavía no viaja a tus otros dispositivos.")
        nota.setObjectName("ayuda")
        v.addWidget(nota)

        botones = QHBoxLayout()
        botones.addStretch(1)
        cancelar = QPushButton("Cancelar")
        cancelar.clicked.connect(self.reject)
        botones.addWidget(cancelar)
        self.bt_guardar = QPushButton("Guardar")
        self.bt_guardar.setObjectName("principal")
        self.bt_guardar.clicked.connect(self._guardar)
        botones.addWidget(self.bt_guardar)
        v.addLayout(botones)

        self._t = QTimer(self)
        self._t.setSingleShot(True)
        self._t.setInterval(120)
        self._t.timeout.connect(self._contar)
        en_segundo_plano(_biblioteca_fondo, ctx.coleccion, ok=self._llego, error=lambda _e: self._llego([]),
                         dueno=self)

    def _nombre_libre(self):
        nombres = {d["nombre"] for d in LI.todas(self.ctx.coleccion)}
        n, base = 1, "Lista inteligente"
        while (base if n == 1 else f"{base} {n}") in nombres:
            n += 1
        return base if n == 1 else f"{base} {n}"

    def _anadir(self, regla, contar=False):
        f = FilaRegla(regla, self._contar_pronto, self._quitar)
        self.filas.append(f)
        self.caja_reglas.addWidget(f)
        if contar:
            self._contar_pronto()

    def _quitar(self, fila):
        if fila in self.filas:
            self.filas.remove(fila)
            fila.setParent(None)
            fila.deleteLater()
            self._contar_pronto()

    def _menu_ejemplos(self):
        menu = QMenu(self)
        for nombre, modo, reglas in LI.ejemplos():
            menu.addAction(nombre, lambda n=nombre, m=modo, r=reglas: self._ejemplo(n, m, r))
        menu.exec(self.ejemplos.mapToGlobal(self.ejemplos.rect().bottomLeft()))

    def _ejemplo(self, nombre, modo, reglas):
        for f in list(self.filas):
            self._quitar(f)
        if not self.nombre.text().strip() or self.nombre.text().startswith("Lista inteligente"):
            self.nombre.setText(nombre)
        self.modo.setCurrentIndex(1 if modo == "alguna" else 0)
        for r in reglas:
            self._anadir(r)
        self._contar_pronto()

    def actual(self):
        return dict(self.definicion, nombre=self.nombre.text(), modo=self.modo.currentData(),
                    reglas=[f.regla() for f in self.filas],
                    orden={"campo": self.orden.currentData(), "sentido": self.sentido.currentData()},
                    limite=self.limite.value())

    def _llego(self, pares):
        self._pares = pares or []
        self._contar()

    def _contar_pronto(self):
        self._t.start()

    def _contar(self):
        if self._pares is None:
            return
        d = self.actual()
        ahora = time.time()
        total = LI.contar(d, self._pares, ahora)
        entran = LI.evaluar(d, self._pares, ahora)
        n = len(entran)
        if not self._pares:
            self.cuenta.setText("Aún no tienes canciones guardadas: dale «me gusta» o descarga algunas.")
        elif n == 0:
            self.cuenta.setText("Ninguna canción cumple estas reglas")
        else:
            corte = f" (de {total}, por el máximo)" if total > n else ""
            self.cuenta.setText(f"Entran {n} {'canción' if n == 1 else 'canciones'}{corte}")
        self.muestra.setText(" · ".join(p.get("titulo") or "" for p, _r in entran[:5])
                             + (" …" if n > 5 else ""))
        sin_bpm = sum(1 for _p, r in self._pares if r.get("bpm") is None)
        usa_bpm = any(f.regla()["campo"] in ("bpm", "energia", "tonalidad") for f in self.filas)
        if usa_bpm and sin_bpm:
            self.muestra.setText(self.muestra.text() + (
                f"\n{sin_bpm} de tus canciones aún no tienen tempo medido (se miden al pasar por el DJ) "
                "y no entran por tempo, energía ni tonalidad."))

    def _guardar(self):
        try:
            self.definicion = LI.guardar(self.ctx.coleccion, self.actual())
        except ValueError as e:
            QMessageBox.warning(self, "Caudal", str(e))
            return
        self.accept()


def crear(ctx, padre=None, definicion=None):
    """Abre el editor; si se guarda, va a la lista nueva. Devuelve la definición o None."""
    d = DialogoListaInteligente(ctx, definicion, padre)
    if d.exec():
        ctx.listas_cambio.emit()
        ctx.navegar({"pagina": "lista_inteligente", "id": d.definicion["id"]})
        return d.definicion
    return None


# ================================================================ la página

def portada_inteligente(widget):
    """Portada de degradado con estrella (como Tus me gusta y lo descargado)."""
    def pintar(_e):
        p = QPainter(widget)
        p.setRenderHint(QPainter.Antialiasing, True)
        r = QRectF(0, 0, widget.width(), widget.height())
        ruta = QPainterPath()
        ruta.addRoundedRect(r, 6, 6)
        g = QLinearGradient(r.topLeft(), r.bottomRight())
        from ..estilos import C                    # sale del color elegido en Aspecto
        g.setColorAt(0, QColor(C["violeta"]))
        g.setColorAt(1, QColor(C["acento"]))
        p.fillPath(ruta, g)
        lado = int(widget.width() * 0.34)
        p.drawPixmap(int((widget.width() - lado) / 2), int((widget.height() - lado) / 2),
                     iconos.pixmap("estrella", lado, "#FFFFFF"))
    widget.paintEvent = pintar
    widget.update()


class PaginaListaInteligente(Pagina):
    def __init__(self, ctx, destino, padre=None):
        super().__init__(ctx, padre, margen=(24, 0, 24, 32))
        self.ident = destino.get("id")
        self.definicion = LI.una(ctx.coleccion, self.ident) if self.ident else None
        self.pistas = []
        self.lista = None
        self._pedido = 0
        self._pendiente = False
        if self.definicion is None:
            self.titulo = "Lista inteligente"
            self.error("Esta lista inteligente ya no existe.")
            return
        self.titulo = self.definicion["nombre"]
        self._pintar(None)
        self._t = QTimer(self)
        self._t.setSingleShot(True)
        self._t.setInterval(400)
        self._t.timeout.connect(self._recalcular)
        for s in (ctx.me_gusta_cambio, ctx.listas_cambio, ctx.descargas_cambio):
            s.connect(self._cambio)
        self._recalcular()
        if destino.get("editar"):
            QTimer.singleShot(150, self._editar)

    def contexto(self):
        return {"tipo": "lista_inteligente", "id": self.ident, "titulo": self.titulo}

    def _cambio(self, *_a):
        if not self.isVisible():
            self._pendiente = True
            return
        self._t.start()

    def showEvent(self, e):
        super().showEvent(e)
        if self._pendiente:
            self._pendiente = False
            QTimer.singleShot(0, self._recalcular)

    def _recalcular(self):
        d = LI.una(self.ctx.coleccion, self.ident)
        if d is None:
            return
        self.definicion = d
        self._pedido += 1
        n = self._pedido
        from ..contexto import _pistas_inteligentes
        en_segundo_plano(_pistas_inteligentes, self.ctx.coleccion, d,
                         ok=lambda ps, n=n: n == self._pedido and self._pintar(ps),
                         error=lambda e, n=n: n == self._pedido and self.error(f"No se pudo armar la lista.\n{e}"),
                         dueno=self)

    def _pintar(self, pistas):
        barra = self.verticalScrollBar().value()
        self.vaciar()
        self.lista = None
        d = self.definicion
        self.titulo = d["nombre"]
        self.titulo_cambio.emit(self.titulo)
        self.pistas = list(pistas or [])
        cab = Cabecera(self.ctx, "Lista inteligente", self.titulo, "", lado=212)
        cab.color_listo.connect(self.set_color)
        self.set_color("#3A2C8C")
        portada_inteligente(cab.portada)
        cab.set_descripcion(LI.describir(d))
        if pistas is None:
            cab.add_dato("Armando la lista…")
        else:
            n = len(self.pistas)
            dur = formato_duracion_larga(sum(p.get("duracion") or 0 for p in self.pistas))
            cab.add_dato(f"{n} {'canción' if n == 1 else 'canciones'}" + (f", {dur}" if dur else ""))
            cab.add_dato("Se actualiza sola")
        cab.terminar()
        self.cuerpo.addWidget(cab)

        acciones = BarraAcciones()
        acciones.bt_play.clicked.connect(lambda: self._reproducir(False))
        acciones.bt_play.setEnabled(bool(self.pistas))
        acciones.boton("aleatorio", "Reproducir en aleatorio", lambda: self._reproducir(True), 26, 40)
        acciones.boton("editar", "Editar las reglas", self._editar, 22, 40)
        sel = acciones.boton("listo", "Seleccionar canciones (o Ctrl+clic en una)", self._seleccionar, 22, 40)
        sel.setEnabled(bool(self.pistas))
        self.bt_mas = acciones.boton("puntos", "Más opciones", self._menu_mas, 24, 40)
        acciones.h.addStretch(1)
        self.cuerpo.addWidget(acciones)

        if pistas is None:
            from ..componentes import Esqueleto
            self.cuerpo.addWidget(Esqueleto("filas"))
        elif not self.pistas:
            self.cuerpo.addWidget(SinResultados("estrella", "Ninguna canción cumple estas reglas",
                                                "Edita las reglas o dale «me gusta» a más canciones."))
            b = QPushButton("  Editar las reglas")
            b.setObjectName("contorno")
            b.setIcon(iconos.icono("editar", 15, C["texto"]))
            b.setCursor(Qt.PointingHandCursor)
            b.clicked.connect(self._editar)
            self.cuerpo.addWidget(b, 0, Qt.AlignHCenter)
        else:
            self.lista = ListaPistas(self.ctx, mostrar_album=True)
            self.lista.set_pistas(self.pistas, self.contexto())
            self.lista.acciones_sel = lambda: []
            self.cuerpo.addWidget(self.lista)
        self.cuerpo.addStretch(1)
        QTimer.singleShot(0, lambda: self._volver(barra))

    def _volver(self, barra):
        try:
            self.verticalScrollBar().setValue(barra)
        except RuntimeError:
            pass

    def _reproducir(self, aleatorio):
        if self.pistas:
            self.ctx.reproducir_lista(self.pistas, 0, self.contexto(), aleatorio=aleatorio or None)

    def _seleccionar(self):
        if self.lista is not None:
            self.lista.alternar_seleccion()

    def _editar(self):
        d = DialogoListaInteligente(self.ctx, self.definicion, self)
        if d.exec():
            self.definicion = d.definicion
            self.ctx.listas_cambio.emit()
            self._recalcular()

    def _menu_mas(self):
        menu = QMenu(self)
        menu.addAction(iconos.icono("cola", 16, C["texto2"]), "Añadir todo a la cola",
                       lambda: self.ctx.reproductor.agregar_a_cola(list(self.pistas)))
        menu.addAction(iconos.icono("anadir_lista", 16, C["texto2"]), "Guardar como lista normal (una foto de hoy)",
                       self._como_lista)
        menu.addAction(iconos.icono("mas", 16, C["texto2"]), "Duplicar", self._duplicar)
        menu.addSeparator()
        menu.addAction(iconos.icono("papelera", 16, C["texto2"]), "Borrar la lista inteligente", self._borrar)
        menu.exec(self.bt_mas.mapToGlobal(self.bt_mas.rect().bottomLeft()))

    def _como_lista(self):
        if not self.pistas:
            return
        col = self.ctx.coleccion
        nombre = col.nombre_libre(self.titulo) if any(l["nombre"] == self.titulo for l in col.listas()) \
            else self.titulo
        lid = col.crear_lista(nombre, "Desde la lista inteligente: " + LI.describir(self.definicion))
        col.agregar_a_lista(lid, self.pistas)
        self.ctx.listas_cambio.emit()
        self.ctx.aviso.emit(f"Guardada como «{nombre}»")

    def _duplicar(self):
        copia = dict(self.definicion, id=LI.nueva()["id"], nombre=self.titulo + " (copia)", creada=time.time())
        LI.guardar(self.ctx.coleccion, copia)
        self.ctx.listas_cambio.emit()
        self.ctx.navegar({"pagina": "lista_inteligente", "id": copia["id"]})

    def _borrar(self):
        r = QMessageBox.question(self, "Borrar la lista inteligente",
                                 f"¿Borrar «{self.titulo}»? Tus canciones no se tocan.")
        if r == QMessageBox.Yes:
            LI.borrar(self.ctx.coleccion, self.ident)
            self.ctx.listas_cambio.emit()
            self.ctx.navegar({"pagina": "biblioteca"})
