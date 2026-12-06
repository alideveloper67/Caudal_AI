# -*- coding: utf-8 -*-
"""«Reto de DJ» de la semana (igual que app/lib/ui/paginas/reto_dj_pagina.dart).

Las 5 canciones obligatorias, tu set (elegir una canción que subiste esta semana a
la Comunidad y marcar las 5 que usa), el ranking con votos y las semanas pasadas
con sus insignias.
"""

from PySide6.QtCore import Qt
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (QCheckBox, QComboBox, QDialog, QFrame, QHBoxLayout, QLabel, QLineEdit,
                               QMessageBox, QPushButton, QScrollArea, QVBoxLayout, QWidget)

from ... import reto_dj as R
from .. import iconos
from ..componentes import _borrar_layout
from ..estilos import C, hoja

_COLOR_PUESTO = {1: "#E8B931", 2: "#B8C2CC", 3: "#CD7F4A"}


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


class DialogoParticipar(QDialog):
    """Elegir cuál de tus canciones subidas esta semana es el set y marcar las 5 que usa."""

    def __init__(self, semana, mias, padre=None):
        super().__init__(padre)
        self.setWindowTitle("Participar en el reto")
        self.setMinimumWidth(520)
        v = QVBoxLayout(self)
        v.setSpacing(10)
        self.semana = semana
        self.mias = mias
        if not mias:
            v.addWidget(_etiqueta("Primero sube tu set a la Comunidad: grábalo en los Platos y, al terminar, "
                                  "pulsa «Compartir en la Comunidad». Solo valen las canciones subidas esta semana."))
            bt = _boton("Entendido", "principal")
            bt.clicked.connect(self.reject)
            v.addWidget(bt, 0, Qt.AlignRight)
            self.combo = None
            return
        v.addWidget(_etiqueta("¿Cuál es tu set?", "ayuda"))
        self.combo = QComboBox()
        for s in mias:
            estado = "" if s.get("estado") == "publicada" else " (en revisión)"
            self.combo.addItem((s.get("titulo") or "Sin título") + estado, s["id"])
        self.combo.currentIndexChanged.connect(self._cambio_subida)
        v.addWidget(self.combo)
        v.addWidget(_etiqueta("Nombre del set en el reto", "ayuda"))
        self.titulo = QLineEdit()
        self.titulo.setMaxLength(80)
        v.addWidget(self.titulo)
        v.addWidget(_etiqueta("Marca las 5 canciones que suenan en tu set", "ayuda"))
        self.marcas = []
        for c in semana["canciones"]:
            ch = QCheckBox(f"{c['titulo']}" + (f" · {c['artista']}" if c["artista"] else ""))
            ch.setProperty("video_id", c["video_id"])
            ch.toggled.connect(self._revisar)
            self.marcas.append(ch)
            v.addWidget(ch)
        self.et_falta = _etiqueta("Tu set tiene que usar las 5 para entrar al reto.", "ayuda")
        v.addWidget(self.et_falta)
        fila = QHBoxLayout()
        fila.addStretch(1)
        cancelar = _boton("Cancelar")
        cancelar.clicked.connect(self.reject)
        fila.addWidget(cancelar)
        self.bt_ok = _boton("Inscribir mi set", "principal")
        self.bt_ok.clicked.connect(self.accept)
        fila.addWidget(self.bt_ok)
        v.addLayout(fila)
        self._cambio_subida(0)
        self._revisar()

    def _cambio_subida(self, i):
        if self.combo is not None and 0 <= i < len(self.mias):
            self.titulo.setText(self.mias[i].get("titulo") or "")

    def _revisar(self, *_):
        todas = bool(self.marcas) and all(ch.isChecked() for ch in self.marcas)
        self.bt_ok.setEnabled(todas)
        self.et_falta.setVisible(not todas)

    def eleccion(self):
        """(id de la subida, video_ids marcados, título) o None."""
        if self.combo is None:
            return None
        return (self.combo.currentData(), [ch.property("video_id") for ch in self.marcas if ch.isChecked()],
                self.titulo.text().strip())


class PaginaRetoDj(QWidget):
    def __init__(self, ctx, padre=None, api=None, en_fondo=None, lunes=None):
        super().__init__(padre)
        self.ctx = ctx
        self.lunes = lunes
        if api is None:
            sesion = (getattr(ctx, "cuenta", None) or {}).get("sesion")
            api = R.RetoDj.de(sesion) if sesion is not None and getattr(sesion, "access", "") else None
        self.api = api
        if en_fondo is None:
            from ...hilos import en_segundo_plano
            en_fondo = lambda f, *a, ok=None, error=None: en_segundo_plano(  # noqa: E731
                f, *a, ok=ok, error=error, dueno=self, urgente=True)
        self._en_fondo = en_fondo
        self.semana = None
        self.historia = []
        self._ventanas = []
        self.setObjectName("lienzo")
        self.setAttribute(Qt.WA_StyledBackground, True)
        raiz = QVBoxLayout(self)
        raiz.setContentsMargins(28, 24, 28, 22)
        raiz.setSpacing(10)
        self.et_titulo = _etiqueta("Reto de DJ", "titulo_pagina")
        raiz.addWidget(self.et_titulo)
        self.et_sub = _etiqueta("", "secundario")
        raiz.addWidget(self.et_sub)
        self.et_error = _etiqueta("")
        self.et_error.setStyleSheet(f"color:{C['error']};")
        self.et_error.hide()
        raiz.addWidget(self.et_error)
        zona = QScrollArea()
        zona.setWidgetResizable(True)
        zona.setFrameShape(QFrame.NoFrame)
        interior = QWidget()
        self.lista = QVBoxLayout(interior)
        self.lista.setContentsMargins(0, 0, 6, 0)
        self.lista.setSpacing(8)
        zona.setWidget(interior)
        raiz.addWidget(zona, 1)
        self.cargar()

    # ------------------------------------------------------------ datos
    def _aviso(self, texto):
        aviso = getattr(self.ctx, "aviso", None)
        if aviso is not None:
            aviso.emit(texto)

    def _mostrar_error(self, e):
        self.et_error.setText(R.explicar(e))
        self.et_error.show()

    def cargar(self):
        if self.api is None:
            self._pintar()
            return
        self.et_sub.setText("Cargando…")

        def traer():
            s = self.api.semana(self.lunes) if self.lunes else self.api.actual()
            h = []
            if not self.lunes:
                try:
                    h = self.api.semanas(8)
                except Exception:  # noqa: BLE001 - el historial es lo de menos
                    h = []
            return s, h

        def listo(res):
            self.semana, h = res
            self.historia = [x for x in h if not self.semana or x["semana"] != self.semana["semana"]]
            self.et_error.hide()
            self._pintar()

        def fallo(e):
            self.et_sub.setText("")
            self._mostrar_error(e)
        self._en_fondo(traer, ok=listo, error=fallo)

    def _hacer(self, f, *a, bien=None):
        def listo(s):
            if s is not None:
                self.semana = s
            self.et_error.hide()
            self._pintar()
            if bien:
                self._aviso(bien)
        self._en_fondo(f, *a, ok=listo, error=self._mostrar_error)

    def votar(self, set_id, voto):
        self._hacer(self.api.votar, set_id, voto)

    def participar(self):
        def con_mias(mias):
            d = DialogoParticipar(self.semana, mias, self)
            if d.exec() == QDialog.Accepted and d.eleccion():
                sid, temas, titulo = d.eleccion()
                self._hacer(self.api.participar, sid, temas, titulo,
                            bien="¡Tu set está en el reto! Comparte la semana para que lo voten.")
        self._en_fondo(self.api.mis_sets, ok=con_mias, error=self._mostrar_error)

    def retirar(self):
        r = QMessageBox.question(self, "Retirar mi set",
                                 "Tu set sale del reto de esta semana y pierde sus votos. La canción sigue en la Comunidad.",
                                 QMessageBox.Yes | QMessageBox.No, QMessageBox.No)
        if r == QMessageBox.Yes:
            self._hacer(self.api.retirar, bien="Tu set salió del reto.")

    def escuchar_set(self, s):
        sub = s.get("subida")
        if not sub or not sub.get("ruta"):
            self._aviso("Este set todavía no tiene audio disponible.")
            return
        from .perfil_comun import reproducir_subidas, social_de_ctx
        social = social_de_ctx(self.ctx)
        if social is None:
            self._aviso("Entra con tu cuenta para escuchar los sets.")
            return
        reproducir_subidas(self.ctx, social, [sub], 0, dueno=self)

    def escuchar_las_5(self):
        s = self.semana
        if not s or not s["canciones"]:
            return
        f = getattr(self.ctx, "reproducir_lista", None)
        if f is not None:
            f([R.pista_de_cancion(c) for c in s["canciones"]], 0, {"tipo": "cola", "id": "", "titulo": "Reto de DJ"})

    def abrir_semana(self, lunes):
        v = VentanaRetoDj(self.ctx, self.window(), api=self.api, en_fondo=self._en_fondo, lunes=lunes)
        self._ventanas.append(v)
        v.show()

    # ------------------------------------------------------------ pintar
    def _seccion(self, texto):
        self.lista.addWidget(_etiqueta(texto, "titulo_seccion"))

    def _fila_set(self, s, abierto, libres):
        caja = QFrame()
        caja.setObjectName("caja")
        h = QHBoxLayout(caja)
        h.setContentsMargins(10, 8, 10, 8)
        h.setSpacing(10)
        p = s.get("puesto") or 0
        n = QLabel(f"{p}º" if p else "")
        n.setFixedWidth(28)
        n.setAlignment(Qt.AlignCenter)
        n.setStyleSheet(f"color:{_COLOR_PUESTO.get(p, C['texto3'])};font-weight:800;background:transparent;")
        n.setToolTip(R.nombre_insignia(p) or (f"Puesto {p}" if p else ""))
        h.addWidget(n)
        col = QVBoxLayout()
        col.setSpacing(0)
        t = QLabel(s["titulo"])
        t.setStyleSheet("font-weight:700;background:transparent;")
        col.addWidget(t)
        sub = QLabel("Tu set" if s["mio"] else R.autor_visible(s["autor"]))
        sub.setStyleSheet(f"color:{C['texto3']};background:transparent;")
        col.addWidget(sub)
        h.addLayout(col, 1)
        oir = _boton("Escuchar")
        oir.clicked.connect(lambda _=False, s=s: self.escuchar_set(s))
        h.addWidget(oir)
        voto = _boton(("♥ " if s["vote"] else "♡ ") + str(s["votos"]))
        voto.setToolTip("Quitar mi voto" if s["vote"] else "Votar")
        voto.setEnabled(abierto and not s["mio"] and (s["vote"] or libres > 0))
        voto.clicked.connect(lambda _=False, s=s: self.votar(s["id"], not s["vote"]))
        h.addWidget(voto)
        return caja

    def _pintar(self):
        _borrar_layout(self.lista)
        if self.api is None:
            self.et_sub.setText("")
            self.lista.addWidget(_etiqueta("El reto de DJ es parte de la Comunidad: entra con tu cuenta para "
                                           "participar y votar.", "secundario"))
            self.lista.addStretch(1)
            return
        s = self.semana
        if not s or not s["existe"]:
            self.et_sub.setText("")
            self.lista.addWidget(_etiqueta("El reto de esta semana aún no está listo. Se arma solo con las canciones "
                                           "que más gustan en la Comunidad. Vuelve en un rato.", "secundario"))
            otra = _boton("Volver a mirar")
            otra.clicked.connect(self.cargar)
            self.lista.addWidget(otra, 0, Qt.AlignLeft)
            self.lista.addStretch(1)
            return
        libres = R.votos_libres(s)
        self.et_titulo.setText(f"Reto de DJ · semana del {R.fecha(s['semana'])}" + ("" if s["abierto"] else " · terminó"))
        partes = [R.texto_tiempo(s), "1 set" if s["participantes"] == 1 else f"{s['participantes']} sets"]
        if s["abierto"]:
            partes.append("te queda 1 voto" if libres == 1 else f"te quedan {libres} votos")
        self.et_sub.setText(" · ".join(partes))
        if s["abierto"]:
            self.lista.addWidget(_etiqueta("Graba un set en los Platos que use estas 5 canciones, súbelo a la Comunidad "
                                           "e inscríbelo. Gana el que más votos junte.", "ayuda"))
        fila = QHBoxLayout()
        fila.addWidget(_etiqueta("Las 5 canciones", "titulo_seccion"), 1)
        oir = _boton("Escuchar las 5")
        oir.clicked.connect(self.escuchar_las_5)
        fila.addWidget(oir)
        cab = QWidget()
        cab.setLayout(fila)
        self.lista.addWidget(cab)
        for i, c in enumerate(s["canciones"]):
            self.lista.addWidget(_etiqueta(f"{i + 1}. {c['titulo']}" + (f" · {c['artista']}" if c["artista"] else "")))
        if s["insignias"]:
            self._seccion("Insignias de la semana")
            for i in s["insignias"]:
                self.lista.addWidget(_etiqueta(
                    f"{R.nombre_insignia(i['puesto'])} · {R.autor_visible(i['autor'])} · {i['titulo']} · "
                    + ("1 voto" if i["votos"] == 1 else f"{i['votos']} votos")))
        if s["abierto"]:
            self._seccion("Tu set")
            if s["mi_set"] is None:
                self.lista.addWidget(_etiqueta("Todavía no participas esta semana.", "ayuda"))
                bt = _boton("Participar con mi set", "principal")
                bt.clicked.connect(self.participar)
                self.lista.addWidget(bt, 0, Qt.AlignLeft)
            else:
                self.lista.addWidget(self._fila_set(s["mi_set"], True, libres))
                if (s["mi_set"].get("subida") or {}).get("estado") not in (None, "publicada"):
                    self.lista.addWidget(_etiqueta("Tu canción aún está en revisión: los demás la verán cuando se "
                                                   "publique.", "ayuda"))
                botones = QHBoxLayout()
                cambiar = _boton("Cambiar de set")
                cambiar.clicked.connect(self.participar)
                botones.addWidget(cambiar)
                quitar = _boton("Retirar")
                quitar.clicked.connect(self.retirar)
                botones.addWidget(quitar)
                botones.addStretch(1)
                marco = QWidget()
                marco.setLayout(botones)
                self.lista.addWidget(marco)
        self._seccion("Ranking" if s["abierto"] else "Resultado")
        if not s["sets"]:
            self.lista.addWidget(_etiqueta("Nadie se inscribió todavía. ¡Sé el primero!", "ayuda"))
        for x in s["sets"]:
            self.lista.addWidget(self._fila_set(x, s["abierto"], libres))
        if self.historia:
            self._seccion("Semanas anteriores")
            for h in self.historia:
                g = h["ganador"]
                texto = (f"Ganó {R.autor_visible(g['autor'])} · {h['participantes']} sets" if g else
                         ("Nadie participó" if h["participantes"] == 0 else f"{h['participantes']} sets · sin ganador"))
                fila = QHBoxLayout()
                fila.addWidget(_etiqueta(f"Semana del {R.fecha(h['semana'])} · {texto}"), 1)
                ver = _boton("Ver")
                ver.clicked.connect(lambda _=False, lunes=h["semana"]: self.abrir_semana(lunes))
                fila.addWidget(ver)
                marco = QWidget()
                marco.setLayout(fila)
                self.lista.addWidget(marco)
        self.lista.addStretch(1)


class VentanaRetoDj(QWidget):
    def __init__(self, ctx, padre=None, api=None, en_fondo=None, lunes=None):
        super().__init__(padre, Qt.Window)
        self.setWindowTitle("Reto de DJ · Caudal")
        self.setWindowIcon(QIcon(iconos.icono_app(256)))
        self.setObjectName("raiz")
        self.setAttribute(Qt.WA_StyledBackground, True)
        self.setStyleSheet(hoja(iconos.flechas_qss()))
        self.resize(820, 720)
        self.setMinimumSize(640, 560)
        lay = QVBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0)
        self.pagina = PaginaRetoDj(ctx, self, api=api, en_fondo=en_fondo, lunes=lunes)
        lay.addWidget(self.pagina)


def abrir_ventana(ctx, padre=None):
    v = getattr(ctx, "_ventana_reto_dj", None)
    if v is None:
        v = VentanaRetoDj(ctx, padre or getattr(ctx, "ventana", None))
        ctx._ventana_reto_dj = v
    else:
        v.pagina.cargar()
    v.show()
    v.raise_()
    v.activateWindow()
    return v
