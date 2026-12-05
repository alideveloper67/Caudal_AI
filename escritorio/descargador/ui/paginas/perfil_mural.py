# -*- coding: utf-8 -*-
"""El mural del perfil: canciones dedicadas que dejan los amigos (canción + mensaje corto).

Igual que app/lib/ui/paginas/perfil_mural.dart. El dueño borra la que quiera y puede cerrarlo;
cualquiera que lo ve puede reportar. Las reglas (solo amigos, bloqueos, menores, topes) las pone el
servidor: supabase/perfil_social.sql. Si el servidor aún no tiene esas funciones, la sección no sale.
"""

from PySide6.QtCore import QPointF, QRectF, Qt, Signal
from PySide6.QtGui import QColor, QCursor, QPainter
from PySide6.QtWidgets import (QDialog, QFrame, QGridLayout, QHBoxLayout, QLabel, QLineEdit, QMenu,
                               QPushButton, QSizePolicy, QVBoxLayout, QWidget)

from ... import perfil_social as PS
from ... import social as S
from ...hilos import en_segundo_plano
from .. import iconos
from ..componentes import Portada
from ..estilos import C
from . import perfil_comun as PC
from .perfil_social_ui import ROSA_CUMPLE, _FilaCancion, _dialogo_base, elegir_cancion, secundario, titulo_dialogo


# ============================================================ dejar una canción
class DialogoDedicar(QDialog):
    """Dejar una canción (y un mensaje corto) en el mural de alguien. `exec()` acepta si se dejó."""

    def __init__(self, ctx, api, usuario, nombre, cumple=False, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Dedicar una canción", 500)
        self.ctx, self.api, self.usuario, self.nombre, self.cumple = ctx, api, usuario, nombre, cumple
        self.cancion = None
        self._ocupado = False
        tono = ROSA_CUMPLE if cumple else C["acento"]
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(10)
        v.addWidget(titulo_dialogo("Una canción por su cumple 🎂" if cumple else "Dedícale una canción"))
        v.addWidget(secundario(f"Quedará en el mural de {nombre}. Lo ven quienes pueden ver su perfil; "
                               f"{nombre} puede borrarla cuando quiera."))
        v.addSpacing(4)
        self.fila = _FilaCancion()
        self.fila.setStyleSheet(self.fila.styleSheet().replace(f"border:1px solid {C['borde']}",
                                                               f"border:1px solid {PC.rgba(tono, 0.45)}"))
        self.fila.clicked.connect(self._elegir)
        v.addWidget(self.fila)
        v.addWidget(PC.etiqueta("Un mensaje (si quieres)", f"color:{C['texto2']};font-size:12px;font-weight:700;"))
        self.mensaje = QLineEdit("¡Feliz cumple! 🎂" if cumple else "")
        self.mensaje.setMaxLength(PS.MAX_MENSAJE_MURAL)
        self.mensaje.setPlaceholderText("Un mensaje (si quieres)")
        v.addWidget(self.mensaje)
        self.error = PC.etiqueta("", f"color:{C['error']};font-weight:600;")
        self.error.hide()
        v.addWidget(self.error)
        pie = QHBoxLayout()
        pie.addStretch(1)
        pie.addWidget(PC.boton("Cancelar", "contorno", al_pulsar=self.reject))
        self.bt = PC.boton("Dejar en su mural", "principal", "corazon_lleno", al_pulsar=self.dejar)
        if cumple:
            self.bt.setStyleSheet(f"QPushButton{{background:{tono};color:#FFFFFF;border:none;border-radius:16px;"
                                  "padding:7px 18px;font-weight:900;}QPushButton:disabled{"
                                  f"background:{PC.rgba(tono, 0.4)};}}")
        self.bt.setEnabled(False)
        pie.addWidget(self.bt)
        v.addLayout(pie)

    def _elegir(self):
        r = elegir_cancion(self.ctx, self, f"Una canción para {self.nombre}")
        if r is not None:
            self.poner_cancion(r[0])

    def poner_cancion(self, c):
        self.cancion = PS.cancion_limpia(c)
        self.fila.poner(self.cancion)
        self.error.hide()
        self.bt.setEnabled(self.cancion is not None and not self._ocupado)

    def dejar(self):
        if self.cancion is None or self._ocupado:
            return
        self._ocupado = True
        self.bt.setEnabled(False)

        def fallo(e):
            self._ocupado = False
            self.bt.setEnabled(True)
            self.error.setText(S.explicar(e, "dejar la canción"))
            self.error.show()
        en_segundo_plano(self.api.dejar_en_mural, self.usuario, self.cancion, self.mensaje.text(),
                         ok=lambda _r: self.accept(), error=fallo, dueno=self, urgente=True)


def dedicar(ctx, api, usuario, nombre, cumple=False, padre=None):
    """Abre la ventana para dedicar. Devuelve True si se dejó la canción (y ya avisó)."""
    if api is None:
        return False
    d = DialogoDedicar(ctx, api, usuario, nombre, cumple, padre)
    if d.exec() != QDialog.Accepted:
        return False
    PC.aviso(ctx, f"Tu canción de cumpleaños quedó en el mural de {nombre}. 🎉" if cumple
             else f"Tu canción quedó en el mural de {nombre}.")
    return True


class DialogoMotivo(QDialog):
    """«¿Qué tiene de malo? (opcional)» para reportar una canción del mural."""

    def __init__(self, padre=None):
        super().__init__(padre)
        _dialogo_base(self, "Reportar", 420)
        v = QVBoxLayout(self)
        v.setContentsMargins(24, 20, 24, 18)
        v.setSpacing(10)
        v.addWidget(titulo_dialogo("¿Qué tiene de malo? (opcional)", 18))
        self.campo = QLineEdit()
        self.campo.setMaxLength(300)
        self.campo.setPlaceholderText("Cuéntanos qué pasa (si quieres)")
        v.addWidget(self.campo)
        pie = QHBoxLayout()
        pie.addStretch(1)
        pie.addWidget(PC.boton("Cancelar", "contorno", al_pulsar=self.reject))
        pie.addWidget(PC.boton("Enviar reporte", "principal", al_pulsar=self.accept))
        v.addLayout(pie)

    def texto(self):
        return self.campo.text().strip()


# ============================================================ una canción del mural
class _Chinche(QWidget):
    def __init__(self, color, padre=None):
        super().__init__(padre)
        self.color = color
        self.setFixedSize(18, 18)
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        p.setPen(Qt.NoPen)
        brillo = QColor(self.color)
        brillo.setAlphaF(0.35)
        p.setBrush(brillo)
        p.drawEllipse(QPointF(9, 9), 8, 8)
        p.setBrush(QColor(self.color))
        p.drawEllipse(QPointF(9, 9), 5, 5)
        p.setBrush(QColor(255, 255, 255, 150))
        p.drawEllipse(QRectF(6.5, 6, 3, 3))


class TarjetaMural(QFrame):
    """Una canción del mural: como un papelito pegado con su chinche, la carátula, el mensaje y quién
    la dejó. Las de cumpleaños llevan su globito y van en rosa."""

    reproducir = Signal()
    abrir_autor = Signal()
    borrar = Signal()
    reportar = Signal()

    def __init__(self, entrada, color, puede_borrar=False, puede_reportar=False, indice=0, padre=None):
        super().__init__(padre)
        e = entrada
        self.e = e
        tono = ROSA_CUMPLE if e["de_cumple"] else color
        self.setObjectName("papel_mural")
        self.setStyleSheet(f"QFrame#papel_mural{{background:qlineargradient(x1:0,y1:0,x2:1,y2:1,"
                           f"stop:0 {PC.mezclar(C['superficie'], tono, 0.2)},stop:1 {C['superficie']});"
                           f"border:1px solid {PC.mezclar(C['superficie'], tono, 0.35)};border-radius:18px;}}")
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Fixed)
        v = QVBoxLayout(self)
        v.setContentsMargins(14, 20, 8, 14)
        v.setSpacing(8)
        arriba = QHBoxLayout()
        arriba.setSpacing(12)
        self.bt_tocar = QPushButton()
        self.bt_tocar.setFixedSize(58, 58)
        self.bt_tocar.setCursor(Qt.PointingHandCursor)
        self.bt_tocar.setFocusPolicy(Qt.NoFocus)
        self.bt_tocar.setToolTip(f"Escuchar {e['cancion']['titulo']}")
        self.bt_tocar.setStyleSheet("QPushButton{background:transparent;border:none;}")
        por = Portada(58, radio=12, padre=self.bt_tocar)
        por.set_url(e["cancion"]["miniatura"])
        por.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        play = QLabel(self.bt_tocar)
        play.setFixedSize(28, 28)
        play.move(15, 15)
        play.setAlignment(Qt.AlignCenter)
        play.setPixmap(iconos.pixmap("reproducir", 16, "#FFFFFF"))
        play.setStyleSheet("background:rgba(0,0,0,0.5);border-radius:14px;")
        play.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.bt_tocar.clicked.connect(lambda _=False: self.reproducir.emit())
        arriba.addWidget(self.bt_tocar)
        col = QVBoxLayout()
        col.setSpacing(0)
        t = PC.etiqueta(e["cancion"]["titulo"], "font-weight:800;font-size:14.5px;", False)
        t.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        col.addWidget(t)
        a = PC.etiqueta(e["cancion"]["artista"], f"color:{C['texto2']};font-size:12.5px;", False)
        a.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        a.setVisible(bool(e["cancion"]["artista"]))
        col.addWidget(a)
        arriba.addLayout(col, 1)
        if e["de_cumple"]:
            arriba.addWidget(PC.etiqueta("🎈", "font-size:22px;", False), 0, Qt.AlignTop)
        self.puede_borrar, self.puede_reportar = puede_borrar, puede_reportar
        if puede_borrar or puede_reportar:
            self.bt_mas = PC.boton_redondo("puntos", "Más opciones", self._menu, 30, fondo="transparent")
            arriba.addWidget(self.bt_mas, 0, Qt.AlignTop)
        v.addLayout(arriba)
        if e["mensaje"]:
            m = PC.etiqueta(f"“{e['mensaje']}”", "font-size:14.5px;font-style:italic;")
            v.addWidget(m)
        autor = QPushButton()
        autor.setCursor(Qt.PointingHandCursor)
        autor.setFocusPolicy(Qt.NoFocus)
        autor.setToolTip("Ver su perfil")
        autor.setStyleSheet(f"QPushButton{{background:transparent;border:none;border-radius:12px;text-align:left;}}"
                            f"QPushButton:hover{{background:{PC.rgba('#FFFFFF', 0.05)};}}")
        h = QHBoxLayout(autor)
        h.setContentsMargins(0, 2, 8, 2)
        h.setSpacing(6)
        pe = e["autor"]
        h.addWidget(PC.Avatar(22, PS.visible(pe), tono, pe.get("foto_url"), marco=pe.get("marco")))
        cuando = PS.hace_cuanto(e.get("creado"))
        meta = ("Tú" if e["es_mia"] else PS.visible(pe)) + (" · por su cumple" if e["de_cumple"] else "") + \
               (f" · {cuando}" if cuando else "")
        et = PC.etiqueta(meta, f"color:{C['texto3']};font-size:11.5px;", False)
        et.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        h.addWidget(et)
        h.addStretch(1)
        autor.clicked.connect(lambda _=False: self.abrir_autor.emit())
        v.addWidget(autor)
        self.chinche = _Chinche(tono, self)

    def resizeEvent(self, ev):
        super().resizeEvent(ev)
        self.chinche.move((self.width() - self.chinche.width()) // 2, 2)

    def _menu(self):
        m = QMenu(self)
        if self.puede_borrar:
            m.addAction(iconos.icono("papelera", 16, C["texto2"]), "Quitar del mural", self.borrar.emit)
        if self.puede_reportar:
            m.addAction(iconos.icono("aviso", 16, C["texto2"]), "Reportar", self.reportar.emit)
        m.exec(QCursor.pos())


# ============================================================ la sección del perfil
class SeccionMural(QFrame):
    """«Mi mural» / «Su mural». Carga sola; si el servidor no lo tiene (o no hay nada que enseñar a
    quien no puede escribir), se queda escondida. `al_cambiar_abierto(bool)` lo guarda la página."""

    def __init__(self, ctx, api, usuario, nombre, propio, color, al_cambiar_abierto=None, mural=None,
                 padre=None):
        super().__init__(padre)
        self.ctx, self.api, self.usuario, self.nombre = ctx, api, usuario, nombre
        self.propio, self.color, self.al_cambiar_abierto = propio, color, al_cambiar_abierto
        self.mural = None
        self.setObjectName("tarjeta_social")
        self.setStyleSheet(f"QFrame#tarjeta_social{{background:{C['panel']};border:1px solid {C['borde']};"
                           "border-radius:16px;}")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(20, 16, 20, 18)
        self.v.setSpacing(10)
        self.hide()
        if mural is not None:
            self.poner(mural)
        else:
            self.cargar()

    def cargar(self):
        if self.api is None:
            return
        en_segundo_plano(self.api.mural, self.usuario, ok=self.poner, error=lambda _e: None, dueno=self)

    def poner(self, m):
        self.mural = m
        PC.limpiar(self.v)
        if m is None or (not self.propio and not m["puedo_escribir"] and not m["entradas"]):
            self.hide()
            return
        cab = QHBoxLayout()
        cab.setSpacing(8)
        tit = QLabel(("Mi mural" if self.propio else "Su mural"))
        tit.setObjectName("titulo_seccion")
        tit.setStyleSheet("background:transparent;")
        cab.addWidget(tit)
        if m["entradas"]:
            cab.addWidget(PC.etiqueta(str(len(m["entradas"])), f"color:{C['texto3']};font-weight:800;", False))
        cab.addStretch(1)
        if self.propio and self.al_cambiar_abierto is not None:
            self.bt_abrir = PC.boton("Cerrar mi mural" if m["abierto"] else "Abrir mi mural", "contorno",
                                     "candado" if m["abierto"] else "abrir",
                                     al_pulsar=lambda: self._cambiar_abierto(not m["abierto"]))
            cab.addWidget(self.bt_abrir)
        self.v.addLayout(cab)
        self.v.addWidget(secundario(
            ("Tus amigos te dejan aquí canciones dedicadas. Puedes quitar la que quieras." if m["abierto"] else
             "Tu mural está cerrado: nadie puede dejarte canciones y los demás no lo ven.")
            if self.propio else "Canciones que le dedicaron sus amigos."))
        if m["puedo_escribir"] and not self.propio:
            tono = ROSA_CUMPLE if m["cumple_hoy"] else self.color
            self.bt_dedicar = PC.boton("Sé la primera persona en dedicarle una canción" if not m["entradas"]
                                       else "Dedicarle una canción", "contorno", "mas",
                                       PC.mezclar(tono, "#FFFFFF", 0.35), al_pulsar=self.dedicar)
            self.bt_dedicar.setStyleSheet(f"QPushButton{{border:1px solid {PC.rgba(tono, 0.55)};border-radius:19px;"
                                          f"padding:0 18px;color:{PC.mezclar(tono, '#FFFFFF', 0.35)};"
                                          f"font-weight:800;background:transparent;}}"
                                          f"QPushButton:hover{{background:{PC.rgba(tono, 0.12)};}}")
            self.bt_dedicar.setFixedHeight(38)
            fila = QHBoxLayout()
            fila.addWidget(self.bt_dedicar)
            fila.addStretch(1)
            self.v.addLayout(fila)
        self.tarjetas = []
        if m["entradas"]:
            rej = QGridLayout()
            rej.setHorizontalSpacing(14)
            rej.setVerticalSpacing(14)
            for i, e in enumerate(m["entradas"][:30]):
                t = TarjetaMural(e, self.color, puede_borrar=e["puedo_borrar"],
                                 puede_reportar=not e["es_mia"] and not self.propio, indice=i)
                t.reproducir.connect(lambda e=e: self._tocar(e))
                t.abrir_autor.connect(lambda e=e: self._abrir_autor(e))
                t.borrar.connect(lambda e=e: self.borrar(e))
                t.reportar.connect(lambda e=e: self.reportar(e))
                rej.addWidget(t, i // 2, i % 2, Qt.AlignTop)
                self.tarjetas.append(t)
            rej.setColumnStretch(0, 1)
            rej.setColumnStretch(1, 1)
            self.v.addLayout(rej)
        self.show()

    def _tocar(self, e):
        pista = PS.pista_de_cancion(e["cancion"])
        if pista and hasattr(self.ctx, "reproducir_pista"):
            self.ctx.reproducir_pista(pista)

    def _abrir_autor(self, e):
        try:
            self.ctx.navegar({"pagina": "perfil", "usuario": e["autor"]["usuario"]})
        except Exception:  # noqa: BLE001
            pass

    def _cambiar_abierto(self, abrir):
        if self.al_cambiar_abierto is not None:
            self.al_cambiar_abierto(abrir, self.cargar)

    def dedicar(self):
        m = self.mural or {}
        if dedicar(self.ctx, self.api, self.usuario, self.nombre, bool(m.get("cumple_hoy")), self):
            self.cargar()

    def borrar(self, e, confirmado=False):
        if self.api is None:
            return
        if not confirmado and not PC.confirmar(
                self, "Quitar del mural", "¿Quitar esta canción del mural? " +
                ("Se borrará la canción que dejaste." if e["es_mia"]
                 else f"Se borrará la canción que te dejó {PS.visible(e['autor'])}."), "Quitar"):
            return
        if self.mural is not None:
            m = dict(self.mural)
            m["entradas"] = [x for x in m["entradas"] if x["id"] != e["id"]]
            self.poner(m)

        def fallo(err):
            PC.aviso(self.ctx, S.explicar(err, "quitar la canción"))
            self.cargar()
        en_segundo_plano(self.api.borrar_de_mural, e["id"], ok=lambda _r: None, error=fallo, dueno=self,
                         urgente=True)

    def reportar(self, e, motivo=None):
        if self.api is None:
            return
        if motivo is None:
            d = DialogoMotivo(self)
            if d.exec() != QDialog.Accepted:
                return
            motivo = d.texto()
        en_segundo_plano(self.api.reportar_mural, e["id"], motivo,
                         ok=lambda _r: PC.aviso(self.ctx, "Gracias. Lo revisaremos; con varios reportes se oculta solo."),
                         error=lambda err: PC.aviso(self.ctx, S.explicar(err, "enviar el reporte")),
                         dueno=self, urgente=True)
