# -*- coding: utf-8 -*-
"""Unirse desde la PC a la fiesta de un amigo (igual que app/lib/ui/paginas/fiesta_invitado_pagina.dart).

Con su código (o su enlace) se piden canciones —de la búsqueda o de tus me gusta,
con el ritmo que ya midió esta PC para que el DJ del anfitrión las ordene—, se vota
y se ve qué suena. Usa las mismas funciones que la web /fiesta: el invitado es un
token al azar que se guarda en esta PC (en la base solo queda su md5).
"""

from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (QFrame, QHBoxLayout, QLabel, QLineEdit, QPushButton, QScrollArea,
                               QStackedWidget, QVBoxLayout, QWidget)

from ... import fiesta as F
from .. import iconos
from ..componentes import _borrar_layout
from ..estilos import C, hoja


def _etiqueta(texto, nombre=None, envolver=True):
    e = QLabel(texto)
    if nombre:
        e.setObjectName(nombre)
    e.setWordWrap(envolver)
    return e


def _boton(texto, nombre="contorno"):
    b = QPushButton(texto)
    b.setObjectName(nombre)
    b.setCursor(Qt.PointingHandCursor)
    return b


class PaginaFiestaInvitado(QWidget):
    """`api`, `en_fondo`, `buscar`, `mi_musica` y `token` se cambian en las pruebas."""

    def __init__(self, ctx, padre=None, api=None, en_fondo=None, buscar=None, mi_musica=None, token=None,
                 tiempo_real=True):
        super().__init__(padre)
        self.ctx = ctx
        self.api = api or {"entrar": F.entrar, "ver": F.ver_invitado, "pedir": F.pedir, "votar": F.votar}
        if en_fondo is None:
            from ...hilos import en_segundo_plano
            en_fondo = lambda f, *a, ok=None, error=None: en_segundo_plano(  # noqa: E731
                f, *a, ok=ok, error=error, dueno=self, urgente=True)
        self._en_fondo = en_fondo
        self._buscar = buscar or self._buscar_catalogo
        self._mi_musica = mi_musica or self._me_gusta
        self.token = token or self._token_guardado()
        self.tiempo_real = tiempo_real
        self.codigo = ""
        self.nombre = ""
        self.fiesta = None
        self.resultados = []
        self.pidiendo = set()
        self._canal = None
        self._turno = 0
        self.setObjectName("lienzo")
        self.setAttribute(Qt.WA_StyledBackground, True)
        raiz = QVBoxLayout(self)
        raiz.setContentsMargins(28, 24, 28, 22)
        raiz.setSpacing(10)
        self.et_titulo = _etiqueta("Fiesta de un amigo", "titulo_pagina")
        raiz.addWidget(self.et_titulo)
        self.pilas = QStackedWidget()
        raiz.addWidget(self.pilas, 1)
        self.pilas.addWidget(self._hacer_entrada())
        self.pilas.addWidget(self._hacer_fiesta())
        self.et_error = _etiqueta("")
        self.et_error.setStyleSheet(f"color:{C['error']};")
        self.et_error.hide()
        raiz.addWidget(self.et_error)
        self._consulta = QTimer(self)
        self._consulta.setInterval(F.CONSULTA_MS)
        self._consulta.timeout.connect(self.refrescar)
        self._espera = QTimer(self)
        self._espera.setSingleShot(True)
        self._espera.setInterval(450)
        self._espera.timeout.connect(lambda: self.buscar(self.campo_buscar.text()))

    # ------------------------------------------------------------ ayudas
    def _token_guardado(self):
        col = getattr(self.ctx, "coleccion", None)
        t = None
        try:
            t = col.estado("fiesta_token", None) if col is not None else None
        except Exception:  # noqa: BLE001
            t = None
        if not F.token_valido(t):
            t = F.nuevo_token()
            try:
                if col is not None:
                    col.guardar_estado("fiesta_token", t)
            except Exception:  # noqa: BLE001 - sin guardar vale para esta vez
                pass
        return t

    @staticmethod
    def _buscar_catalogo(texto):
        from ... import catalogo
        return catalogo.buscar(texto, "canciones", 15)

    def _me_gusta(self):
        col = getattr(self.ctx, "coleccion", None)
        return col.lista_me_gusta(limite=200) if col is not None else []

    def _ritmo_de(self, pista):
        col = getattr(self.ctx, "coleccion", None)
        if col is None:
            return None
        try:
            from ... import analisis_audio
            return analisis_audio.analisis_guardado(col, pista)
        except Exception:  # noqa: BLE001
            return None

    def _error(self, e):
        self.et_error.setText(str(e) if isinstance(e, F.ErrorFiesta) else
                              "No pudimos hablar con Caudal. Revisa tu internet y vuelve a probar.")
        self.et_error.show()

    # ------------------------------------------------------------ entrada
    def _hacer_entrada(self):
        w = QWidget()
        v = QVBoxLayout(w)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(10)
        v.addWidget(_etiqueta("Escribe el código que se ve en la pantalla de quien hace la fiesta (o pega su "
                              "enlace). Podrás pedir canciones y votar cuál suena después.", "secundario"))
        v.addWidget(_etiqueta("Código de la fiesta", "ayuda"))
        self.campo_codigo = QLineEdit()
        self.campo_codigo.setPlaceholderText("ABC 234")
        self.campo_codigo.returnPressed.connect(self.entrar)
        v.addWidget(self.campo_codigo)
        v.addWidget(_etiqueta("Tu nombre (lo ven los demás)", "ayuda"))
        self.campo_nombre = QLineEdit()
        self.campo_nombre.setMaxLength(30)
        self.campo_nombre.setText(str((getattr(self.ctx, "cuenta", None) or {}).get("nombre") or ""))
        v.addWidget(self.campo_nombre)
        self.bt_entrar = _boton("Entrar a la fiesta", "principal")
        self.bt_entrar.clicked.connect(self.entrar)
        v.addWidget(self.bt_entrar, 0, Qt.AlignLeft)
        v.addStretch(1)
        return w

    def entrar(self):
        codigo = F.codigo_de_texto(self.campo_codigo.text())
        if not codigo:
            self._error(F.ErrorFiesta("El código son 6 letras o números (sin 0, O, 1 ni I)."))
            return
        self.et_error.hide()
        self.codigo = codigo
        self.nombre = self.campo_nombre.text().strip()
        self.bt_entrar.setEnabled(False)
        self.bt_entrar.setText("Entrando…")

        def listo(f):
            self.bt_entrar.setEnabled(True)
            self.bt_entrar.setText("Entrar a la fiesta")
            if f is None:
                self._error(F.ErrorFiesta("Esa fiesta no existe. Revisa el código."))
                return
            self.fiesta = f
            self.pilas.setCurrentIndex(1)
            self._consulta.start()
            self._abrir_canal()
            self._pintar()

        def fallo(e):
            self.bt_entrar.setEnabled(True)
            self.bt_entrar.setText("Entrar a la fiesta")
            self._error(e)
        self._en_fondo(self.api["entrar"], codigo, self.token, self.nombre, ok=listo, error=fallo)

    def _abrir_canal(self):
        if not self.tiempo_real:
            return
        try:
            from ...juntos import CanalRealtime
            self._puente = F._Puente(self)
            self._canal = CanalRealtime(f"realtime:fiesta-{self.codigo}", F.nuevo_id(),
                                        al_mensaje=self._al_mensaje, despachar=self._puente.llega.emit)
            self._canal.abrir()
        except Exception:  # noqa: BLE001 - sigue la consulta cada 20 s
            self._canal = None

    def _al_mensaje(self, evento, datos):
        if evento == "cambio" and F._n((datos or {}).get("version")) > ((self.fiesta or {}).get("version") or 0):
            self.refrescar()

    def salir(self):
        self._consulta.stop()
        if self._canal is not None:
            try:
                self._canal.cerrar()
            except Exception:  # noqa: BLE001
                pass
            self._canal = None
        self.fiesta = None
        self.pilas.setCurrentIndex(0)

    # ------------------------------------------------------------ fiesta
    def _hacer_fiesta(self):
        w = QWidget()
        v = QVBoxLayout(w)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(8)
        self.et_nombre = _etiqueta("", "titulo_seccion")
        v.addWidget(self.et_nombre)
        self.et_info = _etiqueta("", "secundario")
        v.addWidget(self.et_info)
        self.et_suena = _etiqueta("")
        self.et_suena.setStyleSheet("font-weight:800;")
        v.addWidget(self.et_suena)
        self.et_quedan = _etiqueta("")
        self.et_quedan.setStyleSheet("font-weight:700;")
        v.addWidget(self.et_quedan)
        self.et_aprobar = _etiqueta("El anfitrión aprueba cada pedido antes de que entre a la cola.", "ayuda")
        v.addWidget(self.et_aprobar)
        fila = QHBoxLayout()
        self.campo_buscar = QLineEdit()
        self.campo_buscar.setPlaceholderText("Busca una canción para pedirla")
        self.campo_buscar.textEdited.connect(lambda _t: self._espera.start())
        self.campo_buscar.returnPressed.connect(lambda: self.buscar(self.campo_buscar.text()))
        fila.addWidget(self.campo_buscar, 1)
        self.bt_mios = _boton("Mis me gusta")
        self.bt_mios.clicked.connect(self.cargar_mi_musica)
        fila.addWidget(self.bt_mios)
        v.addLayout(fila)
        zona = QScrollArea()
        zona.setWidgetResizable(True)
        zona.setFrameShape(QFrame.NoFrame)
        interior = QWidget()
        self.lista = QVBoxLayout(interior)
        self.lista.setContentsMargins(0, 0, 6, 0)
        self.lista.setSpacing(6)
        zona.setWidget(interior)
        v.addWidget(zona, 1)
        salir = _boton("Salir de la fiesta")
        salir.clicked.connect(self.salir)
        v.addWidget(salir, 0, Qt.AlignLeft)
        return w

    def _aplicar(self, f):
        if f is None:
            return
        if self.fiesta and f["version"] < self.fiesta["version"]:
            return
        self.fiesta = f
        if not f["abierta"]:
            self._consulta.stop()
        self._pintar()

    def refrescar(self):
        if self.codigo and self.fiesta is not None:
            self._en_fondo(self.api["ver"], self.codigo, self.token, ok=self._aplicar, error=lambda _e: None)

    def buscar(self, texto):
        q = (texto or "").strip()
        self._turno += 1
        turno = self._turno
        if len(q) < 2:
            self.resultados = []
            self._pintar()
            return

        def listo(r):
            if turno == self._turno:
                self.resultados = [p for p in (r or []) if len(str(p.get("video_id") or "")) == 11]
                self._pintar()
        self._en_fondo(self._buscar, q, ok=listo, error=lambda _e: None)

    def cargar_mi_musica(self):
        self._turno += 1
        turno = self._turno

        def listo(r):
            if turno == self._turno:
                self.resultados = [p for p in (r or []) if len(str(p.get("video_id") or "")) == 11]
                self._pintar()
        self._en_fondo(self._mi_musica, ok=listo, error=lambda _e: None)

    def pedir(self, pista):
        vid = str(pista.get("video_id") or "")
        if vid in self.pidiendo:
            return
        self.pidiendo.add(vid)
        self._pintar()
        an = self._ritmo_de(pista)

        def listo(f):
            self.pidiendo.discard(vid)
            self.et_error.hide()
            self._aplicar(f)
            aviso = getattr(self.ctx, "aviso", None)
            if aviso is not None:
                aviso.emit("Pedida: espera que el anfitrión la apruebe." if (f or {}).get("aprobar")
                           else "¡Pedida! Vótala para que suene antes.")

        def fallo(e):
            self.pidiendo.discard(vid)
            self._error(e)
            self._pintar()
            self.refrescar()
        self._en_fondo(self.api["pedir"], self.codigo, self.token, pista, self.nombre, an, ok=listo, error=fallo)

    def votar(self, cancion_id, voto):
        def fallo(e):
            self._error(e)
            self.refrescar()
        self._en_fondo(self.api["votar"], self.codigo, self.token, cancion_id, voto, ok=self._aplicar, error=fallo)

    # ------------------------------------------------------------ pintar
    def _fila(self, titulo, sub, boton=None):
        caja = QFrame()
        caja.setObjectName("caja")
        h = QHBoxLayout(caja)
        h.setContentsMargins(10, 6, 10, 6)
        col = QVBoxLayout()
        col.setSpacing(0)
        t = QLabel(titulo)
        t.setStyleSheet("font-weight:700;background:transparent;")
        col.addWidget(t)
        if sub:
            s = QLabel(sub)
            s.setStyleSheet(f"color:{C['texto3']};background:transparent;")
            col.addWidget(s)
        h.addLayout(col, 1)
        if boton is not None:
            h.addWidget(boton)
        return caja

    def _pintar(self):
        f = self.fiesta
        if f is None:
            return
        _borrar_layout(self.lista)
        if not f["abierta"]:
            self.et_nombre.setText(f["nombre"])
            self.et_info.setText("La fiesta terminó. ¡Gracias por la música!" if not f.get("caducada")
                                 else "Pasaron sus 12 horas: la fiesta terminó. ¡Gracias por la música!")
            for w in (self.et_suena, self.et_quedan, self.et_aprobar, self.campo_buscar, self.bt_mios):
                w.hide()
            self.lista.addStretch(1)
            return
        for w in (self.et_suena, self.et_quedan, self.campo_buscar, self.bt_mios):
            w.show()
        self.et_nombre.setText(f["nombre"])
        n = f["invitados"]
        self.et_info.setText(f"Código {f['codigo'][:3]} {f['codigo'][3:]} · " + ("1 persona" if n == 1 else f"{n} personas"))
        s = f["sonando"]
        self.et_suena.setText("Ahora suena: " + ((s["titulo"] or "Sin título") + (f" · {s['artista']}" if s["artista"] else ""))
                              if s else "Todavía no suena nada")
        self.et_quedan.setText(F.texto_quedan(f))
        self.et_aprobar.setVisible(bool(f.get("aprobar")))
        puede = (F.quedan_por_pedir(f) is None or F.quedan_por_pedir(f) > 0) and f.get("rechazos", 0) < 3
        for p in self.resultados[:30]:
            vid = str(p["video_id"])
            esta = F.ya_pedida(f, vid)
            bt = _boton("Ya está" if esta else ("Pidiendo…" if vid in self.pidiendo else "Pedir"), "principal")
            bt.setEnabled(not esta and vid not in self.pidiendo and puede)
            bt.clicked.connect(lambda _=False, p=p: self.pedir(p))
            self.lista.addWidget(self._fila(str(p.get("titulo") or ""), str(p.get("artista") or ""), bt))
        if f["mis_pedidos"]:
            self.lista.addWidget(_etiqueta("Tus pedidos", "titulo_seccion"))
            for c in f["mis_pedidos"]:
                self.lista.addWidget(self._fila(c["titulo"], F.texto_pedido(c)))
        self.lista.addWidget(_etiqueta("Siguientes (ordenadas por el DJ)" if f.get("orden_dj") else "Siguientes",
                                       "titulo_seccion"))
        if not f["cola"]:
            self.lista.addWidget(_etiqueta("La cola está vacía. ¡Pide la primera!", "ayuda"))
        for i, c in enumerate(f["cola"]):
            bt = _boton(("♥ " if c["vote"] else "♡ ") + str(c["votos"]))
            bt.setToolTip("Quitar mi voto" if c["vote"] else "Votar")
            bt.clicked.connect(lambda _=False, c=c: self.votar(c["id"], not c["vote"]))
            quien = "tuya" if c["mia"] else (f"pedida por {c['nombre']}" if c["nombre"] else "")
            self.lista.addWidget(self._fila(f"{i + 1}. {c['titulo']}", " · ".join(x for x in (c["artista"], quien) if x), bt))
        self.lista.addStretch(1)


class VentanaFiestaInvitado(QWidget):
    def __init__(self, ctx, padre=None, **kw):
        super().__init__(padre, Qt.Window)
        self.setWindowTitle("Fiesta de un amigo · Caudal")
        self.setWindowIcon(QIcon(iconos.icono_app(256)))
        self.setObjectName("raiz")
        self.setAttribute(Qt.WA_StyledBackground, True)
        self.setStyleSheet(hoja(iconos.flechas_qss()))
        self.resize(760, 700)
        self.setMinimumSize(600, 540)
        lay = QVBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0)
        self.pagina = PaginaFiestaInvitado(ctx, self, **kw)
        lay.addWidget(self.pagina)

    def closeEvent(self, e):
        self.pagina.salir()
        super().closeEvent(e)


def abrir_ventana(ctx, padre=None):
    v = getattr(ctx, "_ventana_fiesta_invitado", None)
    if v is None:
        v = VentanaFiestaInvitado(ctx, padre or getattr(ctx, "ventana", None))
        ctx._ventana_fiesta_invitado = v
    v.show()
    v.raise_()
    v.activateWindow()
    return v
