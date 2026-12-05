# -*- coding: utf-8 -*-
"""La fila de notas de los amigos (como las notas de Instagram): la mía primero (o «+ Tu nota») y
después las de mis amigos, cada una como burbuja sobre su foto. Va arriba en Inicio y en Amigos.
En Inicio, además, el aviso de la semana: «Esta semana 3 personas vieron tu perfil…».

Igual que app/lib/ui/paginas/notas_fila.dart. Sin el SQL nuevo en la nube, no aparece nada.
"""

from PySide6.QtCore import Qt, Signal
from PySide6.QtWidgets import QFrame, QHBoxLayout, QLabel, QPushButton, QScrollArea, QVBoxLayout, QWidget

from ... import perfil_social as PS
from ...hilos import en_segundo_plano
from .. import iconos
from ..estilos import C
from . import perfil_comun as PC
from .perfil_social_ui import BurbujaNota, DialogoPublicarNota, DialogoVerNota, quieto


class _Persona(QWidget):
    """Una persona de la fila: su burbuja arriba, su foto y su nombre. Clic en la burbuja: ver la nota;
    clic en la foto: su perfil."""

    def __init__(self, nombre, foto, nota=None, invitar=False, marco=None, animar=True, iniciales=None, padre=None):
        super().__init__(padre)
        self.setFixedWidth(132)
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(0)
        v.addStretch(1)               # todas las fotos a la misma altura, las burbujas encima
        self.burbuja = BurbujaNota(nota, invitar=invitar, ancho=120, animar=animar)
        v.addWidget(self.burbuja, 0, Qt.AlignHCenter)
        self.foto = QPushButton()
        self.foto.setFixedSize(68, 68)
        self.foto.setCursor(Qt.PointingHandCursor)
        self.foto.setFocusPolicy(Qt.NoFocus)
        self.foto.setStyleSheet("QPushButton{background:transparent;border:none;}")
        av = PC.Avatar(64, iniciales or nombre, None, foto, anillo=C["acento"] if nota is not None else None, padre=self.foto,
                       marco=marco)
        av.move(2, 2)
        if nota is not None and nota.get("mi_reaccion"):
            r = QLabel(nota["mi_reaccion"], self.foto)
            r.setStyleSheet("background:transparent;font-size:17px;")
            r.move(46, 44)
        v.addWidget(self.foto, 0, Qt.AlignHCenter)
        n = PC.etiqueta(nombre, f"color:{C['texto2']};font-size:12px;font-weight:700;", False)
        n.setAlignment(Qt.AlignHCenter)
        n.setFixedWidth(126)
        from PySide6.QtGui import QFontMetrics
        n.setText(QFontMetrics(n.font()).elidedText(nombre, Qt.ElideRight, 122))
        v.addWidget(n, 0, Qt.AlignHCenter)


class FilaNotas(QWidget):
    """La fila de burbujas. Con `notas` ya cargadas (pruebas) no pide nada. Sin notas de amigos no se
    ve, salvo con `mostrar_vacia` (solo con mi «+ Tu nota»)."""

    def __init__(self, ctx, api, notas=None, mi_nombre="", mi_foto=None, mostrar_vacia=False, padre=None):
        super().__init__(padre)
        self.ctx, self.api = ctx, api
        self.mi_nombre, self.mi_foto, self.mostrar_vacia = mi_nombre, mi_foto, mostrar_vacia
        self.notas = None
        self.personas = []
        v = QVBoxLayout(self)
        v.setContentsMargins(0, 0, 0, 0)
        self.area = QScrollArea()
        self.area.setWidgetResizable(True)
        self.area.setFrameShape(QFrame.NoFrame)
        self.area.setVerticalScrollBarPolicy(Qt.ScrollBarAlwaysOff)
        self.area.setHorizontalScrollBarPolicy(Qt.ScrollBarAsNeeded)
        self.area.setStyleSheet("QScrollArea{background:transparent;border:none;}")
        self.area.viewport().setAutoFillBackground(False)
        v.addWidget(self.area)
        self.hide()
        if notas is not None:
            self.poner(notas)
        else:
            self.cargar()

    def cargar(self):
        if self.api is None:
            return
        en_segundo_plano(self.api.notas_amigos, ok=self.poner, error=lambda _e: None, dueno=self)

    def poner(self, notas):
        self.notas = list(notas or [])
        mia = next((n for n in self.notas if n["es_mia"]), None)
        ajenas = [n for n in self.notas if not n["es_mia"]]
        if not ajenas and not self.mostrar_vacia:
            self.hide()
            return
        interior = QWidget()
        interior.setStyleSheet("background:transparent;")
        h = QHBoxLayout(interior)
        h.setContentsMargins(0, 0, 0, 0)
        h.setSpacing(4)
        animar = not quieto(self.ctx)
        self.personas = []
        foto = ((mia or {}).get("autor") or {}).get("foto_url") or self.mi_foto
        yo = _Persona("Tu nota", foto, mia, invitar=mia is None, animar=animar, iniciales=self.mi_nombre or None)
        yo.burbuja.pulsado.connect(self.publicar if mia is None else (lambda n=mia: self.ver(n)))
        yo.foto.clicked.connect(lambda _=False, n=mia: self.publicar() if n is None else self.ver(n))
        yo.foto.setToolTip("Publicar una nota musical" if mia is None else "Ver tu nota")
        h.addWidget(yo)
        self.personas.append(yo)
        for n in ajenas:
            autor = n.get("autor") or {}
            p = _Persona(PS.visible(autor), autor.get("foto_url"), n, marco=autor.get("marco"), animar=animar)
            p.burbuja.pulsado.connect(lambda n=n: self.ver(n))
            p.foto.setToolTip(f"Ver el perfil de {PS.visible(autor)}")
            p.foto.clicked.connect(lambda _=False, u=autor.get("usuario"): self._abrir_perfil(u))
            h.addWidget(p)
            self.personas.append(p)
        h.addStretch(1)
        self.area.setWidget(interior)
        alto = max(x.sizeHint().height() for x in self.personas) + 14
        self.setFixedHeight(alto)
        self.show()

    def _abrir_perfil(self, usuario):
        if usuario:
            try:
                self.ctx.navegar({"pagina": "perfil", "usuario": usuario})
            except Exception:  # noqa: BLE001
                pass

    def publicar(self):
        if self.api is None:
            return
        d = DialogoPublicarNota(self.ctx, self.api, False, None, self)
        if d.exec() and d.nota is not None:
            PC.aviso(self.ctx, "Tu nota ya está arriba de tu foto durante 24 horas.")
            self.cargar()

    def ver(self, n):
        if self.api is None:
            return
        autor = n.get("autor") or {}
        d = DialogoVerNota(self.ctx, self.api, n, usuario=autor.get("usuario") or "", nombre=PS.visible(autor),
                           puede_reaccionar=not n["es_mia"], padre=self)
        d.cambio.connect(lambda _n: self.cargar())
        d.exec()


class AvisoSemanaPerfil(QFrame):
    """«Tu perfil esta semana · 3 personas vieron tu perfil y a 2 les gustó tu nota.»"""

    abrir = Signal()
    cerrar = Signal()

    def __init__(self, actividad, padre=None):
        super().__init__(padre)
        self.setObjectName("aviso_semana")
        self.setCursor(Qt.PointingHandCursor)
        self.setToolTip("Ver tu perfil")
        violeta = C.get("violeta", "#7C5CFF")
        self.setStyleSheet(f"QFrame#aviso_semana{{background:qlineargradient(x1:0,y1:0,x2:1,y2:0,"
                           f"stop:0 {PC.mezclar(C['panel'], C['acento'], 0.22)},"
                           f"stop:1 {PC.mezclar(C['panel'], violeta, 0.18)});"
                           f"border:1px solid {PC.mezclar(C['panel'], C['acento'], 0.4)};border-radius:18px;}}")
        h = QHBoxLayout(self)
        h.setContentsMargins(14, 12, 8, 12)
        h.setSpacing(12)
        ic = QLabel()
        ic.setFixedSize(40, 40)
        ic.setAlignment(Qt.AlignCenter)
        ic.setPixmap(iconos.pixmap("ojo", 20, C["acento"]))
        ic.setStyleSheet(f"background:{PC.rgba(C['acento'], 0.2)};border-radius:20px;")
        ic.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        h.addWidget(ic)
        col = QVBoxLayout()
        col.setSpacing(1)
        a = PC.etiqueta("Tu perfil esta semana", f"color:{C['texto2']};font-size:12px;font-weight:800;", False)
        b = PC.etiqueta(PS.frase_actividad(actividad), "font-size:14.5px;font-weight:800;")
        for w in (a, b):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
            col.addWidget(w)
        h.addLayout(col, 1)
        self.bt_cerrar = PC.boton_redondo("cerrar", "Cerrar", self.cerrar.emit, 30, fondo="transparent")
        h.addWidget(self.bt_cerrar, 0, Qt.AlignTop)

    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton:
            self.abrir.emit()
        super().mousePressEvent(e)


class PerfilSocialInicio(QWidget):
    """Lo social de Inicio: el aviso semanal (una vez por semana y solo si pasó algo) y la fila de
    notas (solo si mis amigos tienen alguna). Sin cuenta, o sin el SQL nuevo, no ocupa lugar."""

    def __init__(self, ctx, api=None, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.api = api if api is not None else PS.api_de(ctx)
        cuenta = getattr(ctx, "cuenta", None) or {}
        self.cuenta = str(getattr(getattr(self.api, "sesion", None), "user_id", "") or cuenta.get("usuario") or "")
        self.aviso = None
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(0, 0, 0, 0)
        self.v.setSpacing(10)
        if self.api is None:
            self.hide()
            return
        self.fila = FilaNotas(ctx, self.api, mi_nombre=cuenta.get("nombre") or cuenta.get("usuario") or "",
                              mi_foto=cuenta.get("foto_url"))
        self.v.addWidget(self.fila)
        en_segundo_plano(self.api.actividad, 7, ok=self.semana, error=lambda _e: None, dueno=self)

    def semana(self, a):
        if a is None or not PS.hay_algo(a):
            return
        if not PS.toca_resumen(getattr(self.ctx, "ajustes", None), self.cuenta):
            return
        self.aviso = AvisoSemanaPerfil(a)
        self.aviso.abrir.connect(self._abrir)
        self.aviso.cerrar.connect(self._cerrar)
        self.v.insertWidget(0, self.aviso)

    def _cerrar(self):
        if self.aviso is not None:
            self.aviso.hide()
            self.aviso.deleteLater()
            self.aviso = None

    def _abrir(self):
        self._cerrar()
        try:
            self.ctx.navegar({"pagina": "perfil"})
        except Exception:  # noqa: BLE001
            pass
