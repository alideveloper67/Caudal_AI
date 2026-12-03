# -*- coding: utf-8 -*-
"""Barra flotante del modo selección: con varias canciones marcadas en cualquier lista
se pueden reproducir, descargar, guardar en una lista, llevar al DJ, quitar o borrar de una vez.

La lista (`ListaPistas`) guarda qué está marcado; esta barra solo muestra cuántas hay y
ejecuta la acción elegida sobre `lista.elegidas()`."""

from PySide6.QtCore import QEvent, Qt, QTimer
from PySide6.QtGui import QKeySequence, QShortcut
from PySide6.QtWidgets import QFrame, QHBoxLayout, QLabel, QMenu, QPushButton

from . import iconos
from .estilos import C

# margen que la barra deja a cada lado de la ventana; si con texto no cabe, los botones se quedan solo con el icono
MARGEN_LADOS = 20
# la barra va por encima del aviso («Deshacer», «Añadido a…») que se posa justo sobre el reproductor
SEPARACION_ABAJO = 176


class BarraSeleccion(QFrame):
    def __init__(self, ctx):
        super().__init__(ctx.ventana)
        self.ctx = ctx
        self.lista = None
        self.setObjectName("barra_seleccion")
        self._botones = []                       # (boton, texto) para encoger a solo icono
        self._extras = []
        h = QHBoxLayout(self)
        h.setContentsMargins(16, 8, 10, 8)
        h.setSpacing(6)
        self.et_cuenta = QLabel("")
        self.et_cuenta.setObjectName("sel_cuenta")
        h.addWidget(self.et_cuenta)
        self.bt_todas = self._boton("Todas", "Seleccionar todas las canciones de la lista", self._todas,
                                    icono=None, estilo="enlace_sel")
        h.addWidget(self.bt_todas)
        h.addSpacing(6)
        self.zona = QHBoxLayout()
        self.zona.setSpacing(4)
        h.addLayout(self.zona)
        self.bt_reproducir = self._anadir("reproducir", "Reproducir", "Reproducir lo seleccionado",
                                          self._reproducir)
        self.bt_bajar = self._anadir("descargar", "Descargar", "Descargar lo seleccionado", self._menu_bajar)
        self.bt_lista = self._anadir("anadir_lista", "A una lista", "Guardar lo seleccionado en una lista",
                                     self._menu_lista)
        self.bt_dj = self._anadir("ecualizador", "DJ", "Mezclar lo seleccionado con el DJ de Caudal",
                                  self._menu_dj)
        self.bt_cola = self._anadir("cola", "A la cola", "Añadir lo seleccionado a la cola", self._a_la_cola)
        self.bt_gusta = self._anadir("corazon", "Me gusta", "Guardar lo seleccionado en Tus me gusta",
                                     self._me_gusta)
        self.bt_ordenar = self._anadir("lista", "Ordenar",
                                       "Ordenar lo seleccionado (título, artista, BPM, energía...)", self._menu_ordenar)
        self.zona_extra = QHBoxLayout()
        self.zona_extra.setSpacing(4)
        h.addLayout(self.zona_extra)
        h.addSpacing(4)
        cerrar = self._boton("", "Terminar la selección (Esc)", self.ocultar_y_salir, icono="cerrar",
                             estilo="cerrar_sel")
        h.addWidget(cerrar)
        self.hide()
        ctx.ventana.installEventFilter(self)
        self._reloj = QTimer(self)
        self._reloj.setInterval(400)
        self._reloj.timeout.connect(self._vigilar)
        self._esc = QShortcut(QKeySequence("Escape"), ctx.ventana)
        self._esc.setContext(Qt.WindowShortcut)
        self._esc.setEnabled(False)
        self._esc.activated.connect(self.ocultar_y_salir)

    # ------------------------------------------------------------ piezas

    def _estilo(self):
        self.setStyleSheet(
            f"QFrame#barra_seleccion{{background:{C['superficie3']};border:1px solid {C['borde_claro']};"
            "border-radius:14px;}}"
            f"QLabel#sel_cuenta{{color:{C['texto']};font-size:14px;font-weight:800;background:transparent;}}"
            f"QPushButton{{background:transparent;color:{C['texto']};border:none;border-radius:9px;"
            "padding:7px 11px;font-size:13px;font-weight:700;}}"
            f"QPushButton:hover{{background:{C['hover']};}}"
            f"QPushButton:disabled{{color:{C['texto3']};}}"
            f"QPushButton#enlace_sel{{color:{C['acento']};padding:7px 8px;}}"
            f"QPushButton#peligro_sel{{color:{C['error']};}}"
            f"QPushButton#cerrar_sel{{padding:7px 8px;}}")

    def _boton(self, texto, ayuda, al_pulsar, icono=None, estilo=None):
        b = QPushButton(texto)
        b.setCursor(Qt.PointingHandCursor)
        b.setToolTip(ayuda)
        b.setAccessibleName(ayuda)
        b.setFocusPolicy(Qt.NoFocus)
        if estilo:
            b.setObjectName(estilo)
        if icono:
            b.setIcon(iconos.icono(icono, 16, C["texto"]))
        b.clicked.connect(lambda _=False: al_pulsar())
        return b

    def _anadir(self, icono, texto, ayuda, al_pulsar, estilo=None, zona=None):
        b = self._boton(texto, ayuda, al_pulsar, icono=icono, estilo=estilo)
        (zona or self.zona).addWidget(b)
        self._botones.append((b, texto))
        return b

    def _poner_textos(self, con_texto):
        for b, texto in self._botones:
            b.setText(texto if con_texto else "")
        self.layout().invalidate()
        self.layout().activate()

    def _poner_extras(self):
        while self.zona_extra.count():
            it = self.zona_extra.takeAt(0)
            w = it.widget()
            if w is not None:
                self._botones = [(b, t) for b, t in self._botones if b is not w]
                w.deleteLater()
        extras = []
        if self.lista is not None and self.lista.acciones_sel:
            try:
                extras = list(self.lista.acciones_sel() or [])
            except Exception:  # noqa: BLE001
                extras = []
        for extra in extras:
            # (icono, texto, funcion) y, opcional, un cuarto valor: False si la acción no es de quitar/borrar
            icono, texto, funcion = extra[:3]
            peligro = extra[3] if len(extra) > 3 else True
            b = self._anadir(icono, texto, texto + " (lo seleccionado)", lambda f=funcion: self._extra(f),
                             estilo="peligro_sel" if peligro else None, zona=self.zona_extra)
            b.setIcon(iconos.icono(icono, 16, C["error"] if peligro else C["texto"]))

    # ------------------------------------------------------------ ciclo

    def mostrar(self, lista):
        """Pasa a ser la barra de esta lista (si otra estaba en selección, esa termina)."""
        if self.lista is not None and self.lista is not lista:
            self._soltar(termina=True)
        if self.lista is lista and self.isVisible():
            self._actualizar(lista.n_elegidas())
            return
        self.lista = lista
        lista.seleccion_cambio.connect(self._actualizar)
        self._estilo()
        self._poner_extras()
        self._actualizar(lista.n_elegidas())
        self._esc.setEnabled(True)
        self._reloj.start()
        self.show()
        self.raise_()

    def _soltar(self, termina=False):
        lista, self.lista = self.lista, None
        self._reloj.stop()
        self._esc.setEnabled(False)
        if lista is not None:
            try:
                lista.seleccion_cambio.disconnect(self._actualizar)
            except (RuntimeError, TypeError):
                pass
            if termina:
                try:
                    lista.salir_seleccion(avisar_barra=False)
                except RuntimeError:             # la lista ya se cerró
                    pass

    def ocultar(self):
        """La lista terminó su selección: la barra se va."""
        self._soltar()
        self.hide()

    def ocultar_y_salir(self):
        self._soltar(termina=True)
        self.hide()

    def _vigilar(self):
        """Si la lista ya no se ve (otra página encima, se cerró o se rehízo), la selección termina."""
        lista = self.lista
        try:
            visible = lista is not None and lista.isVisible()
        except RuntimeError:
            visible = False
        if not visible:
            self.ocultar_y_salir()

    def eventFilter(self, obj, e):
        if e.type() in (QEvent.Resize, QEvent.Show) and self.isVisible():
            self._colocar()
        return False

    def _colocar(self):
        padre = self.parentWidget()
        libre = max(320, padre.width() - 2 * MARGEN_LADOS)
        self._poner_textos(True)
        if self.sizeHint().width() > libre:
            self._poner_textos(False)          # no cabe con texto: solo iconos (cada uno con su ayuda)
        ancho = min(self.sizeHint().width(), libre)
        self.resize(ancho, self.sizeHint().height())
        self.move((padre.width() - self.width()) // 2, padre.height() - self.height() - SEPARACION_ABAJO)

    def showEvent(self, e):
        super().showEvent(e)
        self._colocar()

    def _actualizar(self, n):
        total = len(self.lista.pistas) if self.lista is not None else 0
        self.et_cuenta.setText(f"{n} {'seleccionada' if n == 1 else 'seleccionadas'}")
        for b in (self.bt_reproducir, self.bt_bajar, self.bt_lista, self.bt_cola, self.bt_gusta):
            b.setEnabled(n > 0)
        self.bt_ordenar.setEnabled(n > 1 and hasattr(self.lista, "ordenar_seleccion"))
        self.bt_dj.setEnabled(n > 0)
        for i in range(self.zona_extra.count()):
            w = self.zona_extra.itemAt(i).widget()
            if w is not None:
                w.setEnabled(n > 0)
        todas = total > 0 and n >= total
        self.bt_todas.setText("Ninguna" if todas else "Todas")
        self._colocar()

    # ------------------------------------------------------------ acciones

    def _pistas(self):
        return self.lista.elegidas() if self.lista is not None else []

    def _titulo(self):
        c = (self.lista.contexto or {}) if self.lista is not None else {}
        return c.get("titulo") or "Mi selección"

    def _terminar(self):
        self.ocultar_y_salir()

    def _todas(self):
        if self.lista is None:
            return
        if self.lista.n_elegidas() >= len(self.lista.pistas):
            self.lista.seleccionar_todo(False)
        else:
            self.lista.seleccionar_todo(True)

    def _reproducir(self):
        pistas = self._pistas()
        if pistas:
            self.ctx.reproducir_lista(pistas, 0, None)
            self._terminar()

    def _menu_bajar(self):
        pistas = [p for p in self._pistas() if p.get("video_id") or p.get("url")]
        if not pistas:
            self.ctx.aviso.emit("Nada de lo elegido se puede descargar")
            return
        menu = QMenu(self)

        def traer(al_tener):
            # solo cuando de verdad se elige un formato la selección termina (cancelar no la pierde)
            al_tener(pistas)
            self._terminar()
        sub = self.ctx.menu_descargar(menu, traer)
        sub.setTitle(f"Descargar {len(pistas)} {'canción' if len(pistas) == 1 else 'canciones'}")
        sub.exec(self.bt_bajar.mapToGlobal(self.bt_bajar.rect().topLeft()))

    def _menu_lista(self):
        pistas = self._pistas()
        if not pistas:
            return
        menu = QMenu(self)
        sub = self.ctx._submenu_listas(menu, pistas)
        sub.setTitle(f"Añadir {len(pistas)} a una lista")
        sub.exec(self.bt_lista.mapToGlobal(self.bt_lista.rect().topLeft()))

    def _menu_dj(self):
        from .. import mezcla_dj as md
        pistas = self._pistas()
        if not pistas:
            return
        menu = QMenu(self)
        menu.addSection("Remix con el DJ de Caudal")
        for clave, (etiqueta, compases, tipo, _curva, iguala) in md.PERFILES.items():
            texto = {"suave": "Suave: fundidos largos a tempo",
                     "club": "Club: cambio de graves",
                     "rapida": "Rápida: cortes directos"}.get(clave, etiqueta)
            menu.addAction(iconos.icono("ecualizador", 16, C["texto2"]), "Mezclar · " + texto,
                           lambda c=clave: self._mezclar(c))
        menu.addSeparator()
        menu.addAction(iconos.icono("anadir_lista", 16, C["texto2"]), "Llevar al mezclador sin mezclar",
                       lambda: self._mezclar(None, solo_llevar=True))
        menu.exec(self.bt_dj.mapToGlobal(self.bt_dj.rect().topLeft()))

    def _mezclar(self, perfil, solo_llevar=False):
        pistas = self._pistas()
        if self.ctx.mezclar_con_dj(pistas, self._titulo(), perfil, solo_llevar):
            self._terminar()

    def _a_la_cola(self):
        pistas = self._pistas()
        if pistas:
            self.ctx.reproductor.agregar_a_cola(pistas)
            n = len(pistas)
            self.ctx.aviso.emit(f"{n} {'canción añadida' if n == 1 else 'canciones añadidas'} a la cola")

    def _me_gusta(self):
        pistas = self._pistas()
        if pistas:
            self.ctx.guardar_varios_me_gusta(pistas)

    def _menu_ordenar(self):
        from .. import orden_pistas
        if self.lista is None or self.lista.n_elegidas() < 2:
            return
        menu = QMenu(self)
        menu.addSection("Ordenar lo seleccionado por")
        for campo, texto, _sentido in orden_pistas.CRITERIOS:
            menu.addAction(texto, lambda c=campo: self._ordenar(c))
        menu.exec(self.bt_ordenar.mapToGlobal(self.bt_ordenar.rect().topLeft()))

    def _ordenar(self, campo):
        """Se queda en selección: así se puede probar otro orden o seguir con otra acción."""
        if self.lista is not None:
            self.lista.ordenar_seleccion(campo)

    def _extra(self, funcion):
        pistas = self._pistas()
        if not pistas:
            return
        if funcion(pistas) is not False:        # False: se canceló (p. ej. un menú cerrado sin elegir)
            self._terminar()
