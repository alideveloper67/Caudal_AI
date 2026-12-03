# -*- coding: utf-8 -*-
"""Platos de DJ: dos platos (A y B) para mezclar a mano.

Cada plato: onda por bandas que corre, pulsos y frases, tempo y tonalidad, CUE de los de mesa, 8 hot cues,
bucles a ritmo (con roll), tono ±8/16 % con tono fijo, SYNC, empuje, efectos (eco a ritmo, reverberación,
compuerta, barrido de filtro y flanger) en modo mantener o fijo, con su perilla de mezcla. La mesa: ecualizador
de 3 bandas con corte, filtro de una perilla, faders con vúmetro, crossfader con 3 curvas y máster.
También: grabar el set (y guardarlo en MP3 con capítulos, o compartirlo en la Comunidad) y controlador MIDI.

El sonido lo hace `platos_motor` (un libmpv por plato). Mientras esta página está abierta, el reproductor
principal se pausa y al salir sigue donde estaba.
"""

import datetime
import json
import os
import tempfile

from PySide6.QtCore import QEvent, QObject, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QFont, QImage, QLinearGradient, QPainter, QPen
from PySide6.QtWidgets import (QApplication, QButtonGroup, QCheckBox, QComboBox, QDialog, QFileDialog, QFrame,
                               QGridLayout, QHBoxLayout, QLabel, QLineEdit, QListWidget, QListWidgetItem, QMenu,
                               QMessageBox, QPlainTextEdit, QPushButton, QSizePolicy, QVBoxLayout,
                               QWidget)

from ... import platos_dsp as D
from .. import iconos
from ..componentes import MIME_PISTAS, formato_tiempo, fuente
from ..estilos import C
from .platos_controles import COLORES_HOT, Deslizador, OndaGrande, Perilla, Resumen, Vumetro

EFECTOS = (("eco", "Eco"), ("reverb", "Reverb"), ("compuerta", "Compuerta"), ("barrido", "Barrido"),
           ("flanger", "Flanger"))
BANDAS = (("agudo", "Agudos"), ("medio", "Medios"), ("bajo", "Graves"))
TAM_VISIBLES = (1, 2, 4, 8, 16)

# atajos de teclado: tecla -> (plato o None, acción). Las de «mantener» actúan al pulsar y al soltar.
ATAJOS = {
    Qt.Key_Z: ("A", "cue"), Qt.Key_X: ("A", "play"), Qt.Key_C: ("A", "sync"),
    Qt.Key_1: ("A", "hot0"), Qt.Key_2: ("A", "hot1"), Qt.Key_3: ("A", "hot2"), Qt.Key_4: ("A", "hot3"),
    Qt.Key_Q: ("A", "menos"), Qt.Key_W: ("A", "mas"), Qt.Key_A: ("A", "bucle"), Qt.Key_S: ("A", "roll"),
    Qt.Key_D: ("A", "eco"), Qt.Key_E: ("A", "mitad"), Qt.Key_R: ("A", "doble"),
    Qt.Key_Comma: ("B", "cue"), Qt.Key_M: ("B", "play"), Qt.Key_N: ("B", "sync"),
    Qt.Key_7: ("B", "hot0"), Qt.Key_8: ("B", "hot1"), Qt.Key_9: ("B", "hot2"), Qt.Key_0: ("B", "hot3"),
    Qt.Key_O: ("B", "menos"), Qt.Key_P: ("B", "mas"), Qt.Key_L: ("B", "bucle"), Qt.Key_K: ("B", "roll"),
    Qt.Key_J: ("B", "eco"), Qt.Key_I: ("B", "mitad"), Qt.Key_U: ("B", "doble"),
    Qt.Key_G: (None, "cruce_a"), Qt.Key_H: (None, "cruce_b"), Qt.Key_Space: (None, "grabar"),
    Qt.Key_F1: (None, "ayuda"), Qt.Key_Question: (None, "ayuda"),
}
TEXTO_ATAJOS = (
    ("Plato A", (("Z", "CUE (mantener = escuchar)"), ("X", "Reproducir / pausa"), ("C", "SYNC"),
                 ("1 2 3 4", "Hot cues (Mayús = borrar)"), ("Q / W", "Empujar más lento / más rápido"),
                 ("A", "Bucle"), ("S", "Roll (mantener)"), ("D", "Eco"), ("E / R", "Bucle a la mitad / doble"))),
    ("Plato B", ((",", "CUE (mantener = escuchar)"), ("M", "Reproducir / pausa"), ("N", "SYNC"),
                 ("7 8 9 0", "Hot cues (Mayús = borrar)"), ("O / P", "Empujar más lento / más rápido"),
                 ("L", "Bucle"), ("K", "Roll (mantener)"), ("J", "Eco"), ("I / U", "Bucle a la mitad / doble"))),
    ("Mesa", (("G / H", "Crossfader hacia A / hacia B"), ("Espacio", "Grabar el set / parar"),
              ("F1 o ?", "Esta ayuda"), ("Rueda", "Sobre perillas y faders: mover (Mayús = fino)"),
              ("Doble clic", "Perilla o fader a su valor inicial"),
              ("Rueda en la onda", "Empujar la canción (jog) · Ctrl + rueda: zoom"))),
)


def _boton(texto, ayuda="", conmutable=False, nombre="pad", alto=30, ancho=None, id_midi=""):
    b = QPushButton(texto)
    b.setObjectName(nombre)
    b.setCheckable(conmutable)
    b.setCursor(Qt.PointingHandCursor)
    b.setFocusPolicy(Qt.TabFocus)
    b.setFixedHeight(alto)
    if ancho:
        b.setFixedWidth(ancho)
    if ayuda:
        b.setToolTip(ayuda)
    b.setAccessibleName(ayuda.split("\n")[0] if ayuda else texto)
    b.id_midi = id_midi
    return b


def _hoja(color_a, color_b):
    """Estilo propio de la página (botones de mesa: oscuros, con su color al encenderse)."""
    return f"""
    QFrame#tarjetaPlatos {{ background:{C['panel']}; border:1px solid {C['borde']}; border-radius:12px; }}
    QPushButton#pad {{ background:{C['superficie2']}; color:{C['texto2']}; border:1px solid {C['borde']};
        border-radius:6px; font-size:11px; font-weight:700; padding:0 6px; }}
    QPushButton#pad:hover {{ background:{C['superficie3']}; color:{C['texto']}; }}
    QPushButton#pad:checked {{ background:{C['acento']}; color:{C['acento_texto']}; border-color:{C['acento']}; }}
    QPushButton#pad:disabled {{ color:{C['texto3']}; background:{C['superficie']}; }}
    QPushButton#padB:checked {{ background:{color_b}; color:#FFFFFF; border-color:{color_b}; }}
    QPushButton#padB {{ background:{C['superficie2']}; color:{C['texto2']}; border:1px solid {C['borde']};
        border-radius:6px; font-size:11px; font-weight:700; padding:0 6px; }}
    QPushButton#padB:hover {{ background:{C['superficie3']}; color:{C['texto']}; }}
    QPushButton#grande {{ background:{C['superficie2']}; color:{C['texto']}; border:1px solid {C['borde_claro']};
        border-radius:8px; font-size:12px; font-weight:800; }}
    QPushButton#grande:hover {{ background:{C['superficie3']}; }}
    QPushButton#grande:checked {{ background:{C['exito']}; color:#04130A; border-color:{C['exito']}; }}
    QPushButton#cue {{ background:{C['superficie2']}; color:{C['aviso']}; border:1px solid {C['aviso']};
        border-radius:8px; font-size:12px; font-weight:800; }}
    QPushButton#cue:pressed {{ background:{C['aviso']}; color:#1B1000; }}
    QPushButton#corte {{ background:transparent; color:{C['texto3']}; border:1px solid {C['borde']};
        border-radius:4px; font-size:9px; font-weight:800; padding:0; }}
    QPushButton#corte:checked {{ background:{C['error']}; color:#FFFFFF; border-color:{C['error']}; }}
    QPushButton#hot {{ border-radius:6px; font-size:12px; font-weight:800; }}
    QLabel#bpm {{ color:{C['texto']}; font-size:21px; font-weight:800; }}
    QLabel#chip {{ background:{C['superficie2']}; color:{C['texto2']}; border-radius:6px; padding:2px 7px;
        font-size:11px; font-weight:700; }}
    QLabel#pequeno {{ color:{C['texto3']}; font-size:10px; font-weight:700; }}
    """


# ================================================================ elegir canción

class ElegirCancion(QDialog):
    """Elegir qué canción va a un plato: de la cola, tus me gusta, descargadas o una de tus listas."""

    def __init__(self, ctx, plato, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.col = ctx.coleccion
        self.elegida = None
        self.setWindowTitle(f"Cargar en el plato {plato}")
        self.setMinimumSize(560, 520)
        self.setStyleSheet(f"""
            QDialog {{ background:{C['panel']}; }}
            QListWidget {{ background:{C['superficie']}; color:{C['texto']}; border:1px solid {C['borde']};
                border-radius:8px; outline:0; font-size:13px; }}
            QListWidget::item {{ padding:7px 8px; border-bottom:1px solid {C['fondo']}; }}
            QListWidget::item:hover {{ background:{C['superficie2']}; }}
            QListWidget::item:selected {{ background:{C['superficie3']}; color:{C['texto']}; }}
        """)
        v = QVBoxLayout(self)
        v.setContentsMargins(18, 16, 18, 16)
        v.setSpacing(10)
        t = QLabel(f"¿Qué suena en el plato {plato}?")
        t.setFont(fuente(17, QFont.Bold, titulo=True))
        t.setStyleSheet(f"color:{C['texto']};font-size:17px;font-weight:800;")
        v.addWidget(t)
        fila = QHBoxLayout()
        self.origen = QComboBox()
        self.origen.setAccessibleName("De dónde")
        self.fuentes = [("cola", "Lo que suena y la cola"), ("megusta", "Tus me gusta"),
                        ("descargadas", "Descargadas")]
        try:
            for l in self.col.listas()[:40]:
                self.fuentes.append((("lista", l["id"]), f"Lista: {l['nombre']}"))
        except Exception:  # noqa: BLE001
            pass
        for _c, texto in self.fuentes:
            self.origen.addItem(texto)
        self.origen.currentIndexChanged.connect(self._llenar)
        fila.addWidget(self.origen, 1)
        self.filtro = QLineEdit()
        self.filtro.setPlaceholderText("Filtrar por título o artista")
        self.filtro.setAccessibleName("Filtrar canciones")
        self.filtro.setClearButtonEnabled(True)
        self.filtro.textChanged.connect(self._filtrar)
        fila.addWidget(self.filtro, 1)
        v.addLayout(fila)
        self.lista = QListWidget()
        self.lista.setAccessibleName("Canciones")
        self.lista.itemDoubleClicked.connect(lambda _i: self._aceptar())
        v.addWidget(self.lista, 1)
        self.nota = QLabel("Las que no están descargadas se preparan desde internet (tarda unos segundos).")
        self.nota.setStyleSheet(f"color:{C['texto3']};font-size:11px;")
        self.nota.setWordWrap(True)
        v.addWidget(self.nota)
        botones = QHBoxLayout()
        botones.addStretch(1)
        cancelar = QPushButton("Cancelar")
        cancelar.setObjectName("contorno")
        cancelar.clicked.connect(self.reject)
        self.bt_ok = QPushButton(f"Cargar en {plato}")
        self.bt_ok.setObjectName("primario")
        self.bt_ok.setDefault(True)
        self.bt_ok.clicked.connect(self._aceptar)
        botones.addWidget(cancelar)
        botones.addWidget(self.bt_ok)
        v.addLayout(botones)
        self._llenar()

    def _pistas(self):
        clave = self.fuentes[self.origen.currentIndex()][0]
        try:
            if clave == "cola":
                r = self.ctx.reproductor
                salida, vistos = [], set()
                for p in ([r.actual] if r.actual else []) + list(r.proximas) + list(r.siguientes_de_contexto(60)):
                    if p and p.get("clave") and p["clave"] not in vistos:
                        vistos.add(p["clave"])
                        salida.append(p)
                return salida
            if clave == "megusta":
                return list(self.col.lista_me_gusta())
            if clave == "descargadas":
                return list(self.col.descargadas(solo_audio=True))
            return list(self.col.pistas_de_lista(clave[1]))
        except Exception:  # noqa: BLE001
            return []

    def _llenar(self, *_):
        self.lista.clear()
        for p in self._pistas()[:500]:
            texto = p.get("titulo") or "Sin título"
            if p.get("artista"):
                texto += f"  —  {p['artista']}"
            it = QListWidgetItem(texto)
            it.setData(Qt.UserRole, p)
            self.lista.addItem(it)
        if self.lista.count():
            self.lista.setCurrentRow(0)
        else:
            it = QListWidgetItem("Aquí no hay canciones")
            it.setFlags(Qt.NoItemFlags)
            self.lista.addItem(it)
        self._filtrar(self.filtro.text())

    def _filtrar(self, texto):
        t = (texto or "").lower().strip()
        for i in range(self.lista.count()):
            it = self.lista.item(i)
            it.setHidden(bool(t) and t not in it.text().lower())

    def _aceptar(self):
        it = self.lista.currentItem()
        if it is None or not it.data(Qt.UserRole) or it.isHidden():
            return
        self.elegida = dict(it.data(Qt.UserRole))
        self.accept()


# ================================================================ un plato (su panel)

class PanelPlato(QFrame):
    """Los mandos de un plato. `espejo`: el tono va al lado de fuera (a la derecha en el plato B)."""

    def __init__(self, pagina, plato, color, espejo=False):
        super().__init__()
        self.pagina = pagina
        self.plato = plato
        self.color = color
        n = plato.nombre
        self.setObjectName("tarjetaPlatos")
        self.setAcceptDrops(True)
        self.setAccessibleName(f"Plato {n}")
        pad = "pad" if n == "A" else "padB"
        raiz = QHBoxLayout(self)
        raiz.setContentsMargins(12, 10, 12, 10)
        raiz.setSpacing(12)
        cuerpo = QVBoxLayout()
        cuerpo.setSpacing(7)

        # cabecera: letra, título, cargar
        cab = QHBoxLayout()
        cab.setSpacing(8)
        letra = QLabel(n)
        letra.setFixedSize(26, 26)
        letra.setAlignment(Qt.AlignCenter)
        texto_letra = C["acento_texto"] if color == C["acento"] else "#FFFFFF"
        letra.setStyleSheet(f"background:{color};color:{texto_letra};border-radius:6px;font-size:14px;"
                            "font-weight:900;")
        cab.addWidget(letra)
        tit = QVBoxLayout()
        tit.setSpacing(0)
        self.et_titulo = QLabel("Sin canción")
        self.et_titulo.setFont(fuente(13, QFont.Bold))
        self.et_titulo.setMinimumWidth(60)
        self.et_titulo.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        self.et_artista = QLabel("Arrastra una canción aquí")
        self.et_artista.setStyleSheet(f"color:{C['texto3']};font-size:11px;")
        self.et_artista.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        tit.addWidget(self.et_titulo)
        tit.addWidget(self.et_artista)
        cab.addLayout(tit, 1)
        self.bt_cargar = _boton("Cargar", f"Elegir la canción del plato {n}", nombre=pad, alto=28)
        self.bt_cargar.setIcon(iconos.icono("abrir", 14, C["texto2"]))
        self.bt_cargar.clicked.connect(lambda: pagina.elegir_para(n))
        cab.addWidget(self.bt_cargar)
        cuerpo.addLayout(cab)

        # tempo, tonalidad y tiempo
        info = QHBoxLayout()
        info.setSpacing(8)
        self.et_bpm = QLabel("—")
        self.et_bpm.setObjectName("bpm")
        self.et_bpm.setAccessibleName(f"Tempo del plato {n}")
        info.addWidget(self.et_bpm)
        bpm_txt = QLabel("BPM")
        bpm_txt.setObjectName("pequeno")
        info.addWidget(bpm_txt, 0, Qt.AlignBottom)
        self.et_tono = QLabel("—")
        self.et_tono.setObjectName("chip")
        self.et_tono.setToolTip("Tonalidad en la rueda Camelot: mezclan bien el mismo número, ±1, o A↔B")
        info.addWidget(self.et_tono, 0, Qt.AlignVCenter)
        info.addStretch(1)
        self.et_tiempo = QLabel("0:00")
        self.et_tiempo.setStyleSheet(f"color:{C['texto']};font-size:15px;font-weight:700;")
        self.et_tiempo.setAccessibleName(f"Tiempo restante del plato {n}")
        info.addWidget(self.et_tiempo)
        cuerpo.addLayout(info)

        # transporte
        tr = QHBoxLayout()
        tr.setSpacing(6)
        self.bt_cue = _boton("CUE", "CUE: parado, marca el punto; mantenido, lo escucha y al soltar vuelve",
                             nombre="cue", alto=38, id_midi=f"{n}.cue")
        self.bt_cue.pressed.connect(plato.cue_pulsar)
        self.bt_cue.released.connect(plato.cue_soltar)
        self.bt_play = _boton("▶  PLAY", f"Reproducir o pausar el plato {n}", conmutable=True, nombre="grande",
                              alto=38, id_midi=f"{n}.play")
        self.bt_play.clicked.connect(lambda: plato.reproducir())
        self.bt_sync = _boton("SYNC", "Igualar tempo y fase con el otro plato", conmutable=True, nombre=pad,
                              alto=38, id_midi=f"{n}.sync")
        self.bt_sync.clicked.connect(lambda si: pagina.sync(n, si))
        for b, est in ((self.bt_cue, 1), (self.bt_play, 2), (self.bt_sync, 1)):
            tr.addWidget(b, est)
        cuerpo.addLayout(tr)

        # hot cues
        hc = QGridLayout()
        hc.setSpacing(5)
        self.bt_hot = []
        for i in range(8):
            b = _boton(str(i + 1), f"Hot cue {i + 1}: pulsa para marcar o saltar; Mayús o clic derecho para "
                       "borrar", nombre="hot", alto=26, id_midi=f"{n}.hot{i + 1}")
            b.clicked.connect(lambda _=False, i=i: pagina.hot(n, i))
            b.setContextMenuPolicy(Qt.CustomContextMenu)
            b.customContextMenuRequested.connect(lambda _p, i=i: plato.hot_cue(i, borrar=True))
            hc.addWidget(b, i // 4, i % 4)
            self.bt_hot.append(b)
        cuerpo.addLayout(hc)

        # bucles: tamaño (en pulsos) y, debajo, bucle / roll
        cuerpo.addWidget(self._titulo("BUCLE A RITMO"))
        bl = QHBoxLayout()
        bl.setSpacing(4)
        self.bt_mitad = _boton("½", "Bucle a la mitad", nombre=pad, alto=26)
        self.bt_mitad.clicked.connect(plato.bucle_mitad)
        bl.addWidget(self.bt_mitad, 1)
        self.grupo_tam = QButtonGroup(self)
        self.bt_tam = {}
        for t in TAM_VISIBLES:
            b = _boton(str(t), f"Bucle de {t} {'pulso' if t == 1 else 'pulsos'}", conmutable=True, nombre=pad,
                       alto=26)
            b.clicked.connect(lambda _=False, t=t: pagina.bucle_tam(n, t))
            self.grupo_tam.addButton(b)
            self.bt_tam[t] = b
            bl.addWidget(b, 1)
        self.bt_doble = _boton("×2", "Bucle al doble", nombre=pad, alto=26)
        self.bt_doble.clicked.connect(plato.bucle_doble)
        bl.addWidget(self.bt_doble, 1)
        cuerpo.addLayout(bl)
        bl2 = QHBoxLayout()
        bl2.setSpacing(4)
        self.bt_bucle = _boton("Bucle", "Activar o salir del bucle", conmutable=True, nombre=pad, alto=26,
                               id_midi=f"{n}.bucle")
        self.bt_bucle.clicked.connect(lambda: plato.bucle_activar())
        bl2.addWidget(self.bt_bucle, 1)
        self.bt_roll = _boton("Roll", "Roll: bucle mientras lo mantienes; al soltar, la canción sigue donde "
                              "habría ido", nombre=pad, alto=26, id_midi=f"{n}.roll")
        self.bt_roll.pressed.connect(lambda: plato.roll(True))
        self.bt_roll.released.connect(lambda: plato.roll(False))
        bl2.addWidget(self.bt_roll, 1)
        self.bt_atras4 = _boton("◀ 4", "Saltar 4 pulsos atrás (sin perder el compás)", nombre=pad, alto=26)
        self.bt_atras4.clicked.connect(lambda: plato.saltar_pulsos(-4))
        self.bt_adelante4 = _boton("4 ▶", "Saltar 4 pulsos adelante (sin perder el compás)", nombre=pad, alto=26)
        self.bt_adelante4.clicked.connect(lambda: plato.saltar_pulsos(4))
        bl2.addWidget(self.bt_atras4, 1)
        bl2.addWidget(self.bt_adelante4, 1)
        cuerpo.addLayout(bl2)

        # efectos
        fx_cab = QHBoxLayout()
        fx_cab.setSpacing(4)
        fx_cab.addWidget(self._titulo("EFECTOS"))
        fx_cab.addStretch(1)
        self.grupo_div = QButtonGroup(self)
        self.bt_div = {}
        for d, texto in ((0.25, "¼"), (0.5, "½"), (1.0, "1")):
            b = _boton(texto, f"Eco y compuerta cada {texto} de pulso", conmutable=True, nombre=pad, alto=22,
                       ancho=26)
            b.clicked.connect(lambda _=False, d=d: pagina.division(n, d))
            self.grupo_div.addButton(b)
            self.bt_div[d] = b
            fx_cab.addWidget(b)
        self.bt_modo = _boton("Mantener", "Mantener: el efecto suena mientras pulsas.\nFijo: un toque lo "
                              "enciende y otro lo apaga.", conmutable=True, nombre=pad, alto=22)
        self.bt_modo.setFixedWidth(72)
        self.bt_modo.toggled.connect(lambda si: self.bt_modo.setText("Fijo" if si else "Mantener"))
        fx_cab.addWidget(self.bt_modo)
        cuerpo.addLayout(fx_cab)
        fx = QGridLayout()
        fx.setSpacing(4)
        self.bt_fx = {}
        ayudas = {"eco": "Eco a ritmo (cada ¼, ½ o 1 pulso)", "reverb": "Reverberación (sala)",
                  "compuerta": "Compuerta: corta el sonido a ritmo", "barrido": "Barrido de filtro que sube "
                  "mientras se mantiene", "flanger": "Flanger a ritmo (una vuelta cada 16 pulsos)"}
        for j, (clave, texto) in enumerate(EFECTOS):
            b = _boton(texto, f"{ayudas[clave]} — plato {n}", conmutable=True, nombre=pad, alto=28,
                       id_midi=f"{n}.{clave}")
            b.pressed.connect(lambda c=clave: pagina.fx(n, c, True))
            b.released.connect(lambda c=clave: pagina.fx(n, c, False))
            fx.addWidget(b, j // 3, j % 3)
            self.bt_fx[clave] = b
        self.k_mezcla = Perilla(f"Mezcla de efectos del plato {n}", "", defecto=0.6, diametro=26,
                                color=color, id_midi=f"{n}.mezcla")
        self.k_mezcla.setFixedSize(30, 30)
        self.k_mezcla.cambiado.connect(plato.fijar_mezcla_fx)
        mez = QHBoxLayout()
        mez.setSpacing(2)
        et_m = QLabel("MEZCLA")
        et_m.setObjectName("pequeno")
        mez.addWidget(et_m, 0, Qt.AlignVCenter)
        mez.addWidget(self.k_mezcla)
        fx.addLayout(mez, 1, 2)
        cuerpo.addLayout(fx)
        cuerpo.addStretch(1)

        # tono (al lado de fuera)
        tono = QVBoxLayout()
        tono.setSpacing(4)
        self.bt_rango = _boton("±8", "Recorrido del tono: ±8 % o ±16 %", nombre=pad, alto=22, ancho=40)
        self.bt_rango.clicked.connect(lambda: pagina.rango(n))
        tono.addWidget(self.bt_rango, 0, Qt.AlignHCenter)
        self.bt_keylock = _boton("Tono fijo", "Tono fijo: al cambiar el tempo la canción no se vuelve más "
                                 "aguda ni más grave", conmutable=True, nombre=pad, alto=22, ancho=40)
        self.bt_keylock.setText("🔒")
        self.bt_keylock.setChecked(True)
        self.bt_keylock.toggled.connect(plato.fijar_keylock)
        self.f_pitch = Deslizador(f"Tempo del plato {n}", vertical=True, defecto=0.0, bipolar=True, color=color,
                                  id_midi=f"{n}.pitch", marcas=8,
                                  formato=lambda v, p=plato: f"{v * p.rango * 100:+.1f} %")
        self.f_pitch.cambiado.connect(plato.fijar_pitch)
        tono.addWidget(self.f_pitch, 1, Qt.AlignHCenter)
        self.et_pitch = QLabel("0,0 %")
        self.et_pitch.setAlignment(Qt.AlignCenter)
        self.et_pitch.setStyleSheet(f"color:{C['texto2']};font-size:10px;font-weight:700;")
        self.et_pitch.setAccessibleName(f"Tempo del plato {n} respecto al original")
        tono.addWidget(self.et_pitch)
        emp = QHBoxLayout()
        emp.setSpacing(2)
        self.bt_menos = _boton("‹", "Empujar más lento (mantener)", nombre=pad, alto=24, ancho=19)
        self.bt_mas = _boton("›", "Empujar más rápido (mantener)", nombre=pad, alto=24, ancho=19)
        self.bt_menos.pressed.connect(lambda: plato.empujar(-1))
        self.bt_menos.released.connect(lambda: plato.empujar(0))
        self.bt_mas.pressed.connect(lambda: plato.empujar(1))
        self.bt_mas.released.connect(lambda: plato.empujar(0))
        emp.addWidget(self.bt_menos)
        emp.addWidget(self.bt_mas)
        tono.addLayout(emp)
        tono.addWidget(self.bt_keylock, 0, Qt.AlignHCenter)
        if espejo:
            raiz.addLayout(cuerpo, 1)
            raiz.addLayout(tono)
        else:
            raiz.addLayout(tono)
            raiz.addLayout(cuerpo, 1)
        plato.cambio.connect(self.refrescar)
        self.refrescar()

    @staticmethod
    def _titulo(texto):
        et = QLabel(texto)
        et.setObjectName("pequeno")
        return et

    # arrastrar y soltar canciones
    def dragEnterEvent(self, e):
        if e.mimeData().hasFormat(MIME_PISTAS) or e.mimeData().hasUrls():
            e.acceptProposedAction()

    def dropEvent(self, e):
        self.pagina.soltar(self.plato.nombre, e.mimeData())
        e.acceptProposedAction()

    def refrescar(self):
        p = self.plato
        cargado = p.cargado
        if cargado:
            self.et_titulo.setText(p.pista.get("titulo") or "Sin título")
            self.et_artista.setText(p.pista.get("artista") or "")
        bpm = p.bpm_efectivo()
        self.et_bpm.setText(f"{bpm:.1f}" if bpm > 0 else "—")
        self.et_tono.setText(p.rejilla.camelot or "—")
        self.et_tono.setAccessibleName(f"Tonalidad {p.rejilla.camelot or 'sin medir'}")
        self.et_pitch.setText(f"{(p.tasa_base - 1) * 100:+.1f} %".replace(".", ","))
        self.bt_play.setChecked(p.sonando)
        self.bt_play.setText("❚❚  PAUSA" if p.sonando else "▶  PLAY")
        self.bt_sync.setChecked(p.sync)
        self.bt_rango.setText(f"±{round(p.rango * 100)}")
        self.f_pitch.poner(p.pitch)
        self.bt_keylock.blockSignals(True)
        self.bt_keylock.setChecked(p.keylock)
        self.bt_keylock.blockSignals(False)
        for i, b in enumerate(self.bt_hot):
            if i in p.hot:
                col = COLORES_HOT[i]
                b.setStyleSheet(f"QPushButton#hot{{background:{col};color:#0B0D12;border:1px solid {col};}}")
            else:
                b.setStyleSheet(f"QPushButton#hot{{background:{C['superficie2']};color:{C['texto3']};"
                                f"border:1px solid {C['borde']};}} QPushButton#hot:hover{{color:{C['texto']};}}")
        self.bt_bucle.setChecked(bool(p.bucle) and p.desliz is None)
        self.bt_roll.setDown(p.desliz is not None)
        for t, b in self.bt_tam.items():
            b.setChecked(abs(p.tam_bucle - t) < 1e-6)
        if p.tam_bucle not in self.bt_tam:
            self.grupo_tam.setExclusive(False)
            for b in self.bt_tam.values():
                b.setChecked(False)
            self.grupo_tam.setExclusive(True)
        st = p.estado
        div = st.division_eco
        for d, b in self.bt_div.items():
            b.setChecked(abs(d - div) < 1e-6)
        for clave, b in self.bt_fx.items():
            if not b.isDown():
                b.setChecked(p.efecto_activo(clave))
        self.k_mezcla.poner(st.mezcla_fx)
        for w in (self.bt_cue, self.bt_play, self.bt_sync, self.bt_bucle, self.bt_roll, self.bt_mitad,
                  self.bt_doble, self.bt_atras4, self.bt_adelante4, *self.bt_hot, *self.bt_fx.values()):
            w.setEnabled(cargado)

    def tiempo(self):
        p = self.plato
        if p.cargado and p.duracion > 0:
            resta = max(0.0, p.duracion - p.posicion())
            self.et_tiempo.setText("−" + formato_tiempo(resta))


# ================================================================ la mesa

class PanelMesa(QFrame):
    def __init__(self, pagina, mesa, colores):
        super().__init__()
        self.pagina = pagina
        self.mesa = mesa
        self.setObjectName("tarjetaPlatos")
        self.setAccessibleName("Mesa de mezclas")
        self.setMinimumWidth(268)
        v = QVBoxLayout(self)
        v.setContentsMargins(10, 10, 10, 10)
        v.setSpacing(6)
        canales = QHBoxLayout()
        canales.setSpacing(4)
        self.perillas = {}
        self.cortes = {}
        self.filtros = {}
        self.faders = {}
        self.vus = {}
        for n in ("A", "B"):
            pl = mesa.platos[n]
            col = colores[n]
            tira = QVBoxLayout()
            tira.setSpacing(1)
            for banda, texto in BANDAS:
                fila = QHBoxLayout()
                fila.setSpacing(2)
                k = Perilla(f"{texto} del plato {n}", texto.upper(), defecto=0.5, color=col, diametro=34,
                            id_midi=f"{n}.{banda}", formato=lambda v: f"{D.db(D.ganancia_eq(v)):+.1f} dB"
                            if v > 0.001 else "cortado")
                k.cambiado.connect(lambda v, pl=pl, b=banda: pl.fijar_eq(b, v))
                c = _boton("✕", f"Cortar {texto.lower()} del plato {n}", conmutable=True, nombre="corte",
                           alto=16, ancho=16, id_midi=f"{n}.corte_{banda}")
                c.toggled.connect(lambda si, pl=pl, b=banda: pl.alternar_corte(b, si))
                self.perillas[(n, banda)] = k
                self.cortes[(n, banda)] = c
                if n == "A":
                    fila.addWidget(c, 0, Qt.AlignTop)
                    fila.addWidget(k)
                else:
                    fila.addWidget(k)
                    fila.addWidget(c, 0, Qt.AlignTop)
                tira.addLayout(fila)
            kf = Perilla(f"Filtro del plato {n}", "FILTRO", defecto=0.0, bipolar=True, color=C["violeta"],
                         diametro=34, id_midi=f"{n}.filtro",
                         formato=lambda v: "sin filtro" if abs(v) < 0.02 else
                         (f"quita agudos (paso bajo {D.frecuencias_filtro(v)[1]:.0f} Hz)" if v < 0 else
                          f"quita graves (paso alto {D.frecuencias_filtro(v)[0]:.0f} Hz)"))
            kf.cambiado.connect(pl.fijar_filtro)
            self.filtros[n] = kf
            fila = QHBoxLayout()
            if n == "A":
                fila.addSpacing(18)
            fila.addWidget(kf)
            if n == "B":
                fila.addSpacing(18)
            tira.addLayout(fila)
            tira.addStretch(1)
            f = Deslizador(f"Volumen del canal {n}", vertical=True, defecto=1.0, color=col, id_midi=f"{n}.fader",
                           formato=lambda v: f"{D.db(D.ganancia_fader(v)):+.1f} dB" if v > 0 else "en silencio")
            f.cambiado.connect(lambda v, n=n: mesa.fijar_fader(n, v))
            vu = Vumetro(f"Nivel del canal {n}")
            self.faders[n] = f
            self.vus[n] = vu
            col_f = QVBoxLayout()
            col_f.setSpacing(2)
            et = QLabel(n)
            et.setAlignment(Qt.AlignCenter)
            et.setStyleSheet(f"color:{col};font-size:12px;font-weight:900;")
            col_f.addWidget(et)
            hf = QHBoxLayout()
            hf.setSpacing(3)
            if n == "A":
                hf.addWidget(f)
                hf.addWidget(vu)
            else:
                hf.addWidget(vu)
                hf.addWidget(f)
            col_f.addLayout(hf, 1)
            if n == "A":
                canales.addLayout(tira)
                canales.addLayout(col_f)
            else:
                canales.addLayout(col_f)
                canales.addLayout(tira)
        v.addLayout(canales, 1)
        # crossfader, curva y máster
        abajo = QHBoxLayout()
        abajo.setSpacing(6)
        ea = QLabel("A")
        ea.setStyleSheet(f"color:{colores['A']};font-weight:900;")
        eb = QLabel("B")
        eb.setStyleSheet(f"color:{colores['B']};font-weight:900;")
        self.cruce = Deslizador("Crossfader", vertical=False, defecto=0.5, color=C["texto2"], id_midi="cruce",
                                marcas=10, largo=150,
                                formato=lambda v: "centro" if abs(v - 0.5) < 0.01 else
                                ("hacia A" if v < 0.5 else "hacia B") + f" {abs(v - 0.5) * 200:.0f} %")
        self.cruce.sin_relleno = True
        self.cruce.cambiado.connect(mesa.fijar_cruce)
        abajo.addWidget(ea)
        abajo.addWidget(self.cruce, 1)
        abajo.addWidget(eb)
        v.addLayout(abajo)
        pie = QHBoxLayout()
        pie.setSpacing(4)
        self.grupo_curva = QButtonGroup(self)
        self.bt_curva = {}
        for curva, texto in (("suave", "Suave"), ("corte", "Corte"), ("potencia", "Potencia")):
            b = _boton(texto, f"Curva del crossfader: {D.NOMBRES_CURVA[curva]}", conmutable=True, alto=22)
            b.clicked.connect(lambda _=False, c=curva: mesa.fijar_curva(c))
            self.grupo_curva.addButton(b)
            self.bt_curva[curva] = b
            pie.addWidget(b, 1)
        self.bt_curva[mesa.curva].setChecked(True)
        self.k_master = Perilla("Volumen máster", "MÁSTER", defecto=0.85, color=C["texto2"], diametro=30,
                                id_midi="master", formato=lambda v: f"{D.db(v):+.1f} dB" if v > 0 else "en silencio")
        self.k_master.poner(mesa.master)
        self.k_master.cambiado.connect(mesa.fijar_master)
        pie.addWidget(self.k_master)
        v.addLayout(pie)
        for n in ("A", "B"):
            mesa.platos[n].cambio.connect(lambda n=n: self.refrescar(n))

    def refrescar(self, n):
        pl = self.mesa.platos[n]
        for banda, _t in BANDAS:
            k = self.perillas[(n, banda)]
            k.poner(pl.estado.eq[banda])
            k.apagada = pl.estado.corte[banda]
            k.update()
            c = self.cortes[(n, banda)]
            c.blockSignals(True)
            c.setChecked(pl.estado.corte[banda])
            c.blockSignals(False)
        self.filtros[n].poner(pl.estado.filtro)

    def medir(self):
        for n, vu in self.vus.items():
            pl = self.mesa.platos[n]
            if pl.sonando:
                vu.poner(*pl.nivel_post)
            else:
                vu.poner(-120.0, -120.0)


# ================================================================ ayuda

class Ayuda(QWidget):
    """Capa con los atajos de teclado (se cierra con un clic o Esc)."""

    def __init__(self, padre):
        super().__init__(padre)
        self.setAccessibleName("Atajos de teclado de los Platos")
        self.setFocusPolicy(Qt.StrongFocus)
        self.hide()

    def mostrar(self):
        self.setGeometry(self.parentWidget().rect())
        self.raise_()
        self.show()
        self.setFocus()

    def mousePressEvent(self, _e):
        self.hide()

    def keyPressEvent(self, e):
        self.hide()
        e.accept()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.fillRect(self.rect(), QColor(6, 7, 10, 215))
        w = min(self.width() - 40, 900)
        h = min(self.height() - 40, 390)
        caja = QRectF((self.width() - w) / 2, (self.height() - h) / 2, w, h)
        p.setPen(QPen(QColor(C["borde_claro"]), 1))
        p.setBrush(QColor(C["panel"]))
        p.drawRoundedRect(caja, 14, 14)
        p.setPen(QColor(C["texto"]))
        p.setFont(fuente(18, QFont.Bold, titulo=True))
        p.drawText(caja.adjusted(24, 18, -24, 0), Qt.AlignLeft | Qt.AlignTop, "Atajos de teclado")
        p.setFont(fuente(11))
        p.setPen(QColor(C["texto3"]))
        p.drawText(caja.adjusted(24, 18, -24, 0), Qt.AlignRight | Qt.AlignTop, "Clic o cualquier tecla para cerrar")
        col_w = (w - 48) / 3
        for j, (titulo, filas) in enumerate(TEXTO_ATAJOS):
            x = caja.x() + 24 + j * col_w
            y = caja.y() + 62
            p.setPen(QColor(C["acento"]))
            p.setFont(fuente(13, QFont.Bold))
            p.drawText(QRectF(x, y, col_w, 20), Qt.AlignLeft, titulo)
            y += 28
            for tecla, que in filas:
                p.setFont(fuente(11, QFont.Bold))
                ancho_t = max(26, p.fontMetrics().horizontalAdvance(tecla) + 12)
                p.setPen(Qt.NoPen)
                p.setBrush(QColor(C["superficie3"]))
                p.drawRoundedRect(QRectF(x, y, ancho_t, 20), 4, 4)
                p.setPen(QColor(C["texto"]))
                p.drawText(QRectF(x, y, ancho_t, 20), Qt.AlignCenter, tecla)
                p.setFont(fuente(11))
                p.setPen(QColor(C["texto2"]))
                p.drawText(QRectF(x + ancho_t + 8, y - 2, col_w - ancho_t - 16, 24),
                           Qt.AlignLeft | Qt.AlignVCenter | Qt.TextWordWrap, que)
                y += 30
        p.end()


# ================================================================ avisos de hilos

class _Puente(QObject):
    progreso = Signal(str, float, str)       # plato, fracción, texto
    render = Signal(float, str)


# ================================================================ la página

class PaginaPlatos(QWidget):
    volver = Signal()
    titulo = "Platos"

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        from ... import platos_motor as PM
        self.ctx = ctx
        self.col = ctx.coleccion
        self.setObjectName("lienzo")
        self.setFocusPolicy(Qt.StrongFocus)
        self.colores = {"A": C["acento"], "B": C["violeta"]}
        self.setStyleSheet(_hoja(*self.colores.values()))
        self.mesa = PM.Mesa(self.col)
        self.puente = _Puente(self)
        self.puente.progreso.connect(self._progreso_carga)
        self.puente.render.connect(self._progreso_render)
        self._cargas = {}
        self._sonaba = False
        self._grabacion = None           # (eventos, fin) de la última grabación parada
        self._render = None              # (id de la grabación, wav, marcas, pico)
        self._ocupado = False
        self.midi = None
        self.mapa = None
        self._aprendiendo = False
        self._construir()
        self.t_cuadro = QTimer(self)
        self.t_cuadro.setInterval(16)
        self.t_cuadro.setTimerType(Qt.PreciseTimer)
        self.t_cuadro.timeout.connect(self._cuadro)
        app = QApplication.instance()
        if app is not None:
            app.aboutToQuit.connect(self._cerrar_todo)
        for n, pl in self.mesa.platos.items():
            pl.aviso.connect(lambda texto: self._avisar(texto))

    # ------------------------------------------------------------ construcción
    def _construir(self):
        raiz = QVBoxLayout(self)
        raiz.setContentsMargins(18, 12, 18, 14)
        raiz.setSpacing(10)
        cab = QHBoxLayout()
        cab.setSpacing(8)
        tit = QVBoxLayout()
        tit.setSpacing(0)
        t = QLabel("Platos")
        t.setFont(fuente(22, QFont.Bold, titulo=True))
        t.setStyleSheet(f"color:{C['texto']};font-size:22px;font-weight:800;")
        s = QLabel("Dos platos para mezclar a mano")
        s.setStyleSheet(f"color:{C['texto3']};font-size:12px;")
        tit.addWidget(t)
        tit.addWidget(s)
        cab.addLayout(tit)
        cab.addStretch(1)
        self.et_estado = QLabel("")
        self.et_estado.setStyleSheet(f"color:{C['texto2']};font-size:12px;")
        cab.addWidget(self.et_estado)
        self.bt_grabar = _boton("●  Grabar set", "Grabar lo que suena por la mesa (Espacio)", conmutable=True,
                                nombre="pad", alto=34)
        self.bt_grabar.setStyleSheet(f"QPushButton#pad{{color:{C['error']};padding:0 12px;}}"
                                     f"QPushButton#pad:checked{{background:{C['error']};color:#FFFFFF;"
                                     f"border-color:{C['error']};}}")
        self.bt_grabar.clicked.connect(self.alternar_grabacion)
        cab.addWidget(self.bt_grabar)
        self.bt_guardar = _boton("Guardar set…", "Guardar la grabación en MP3 con capítulos, hoja .cue y lista "
                                 "de canciones", nombre="pad", alto=34)
        self.bt_guardar.setStyleSheet("QPushButton#pad{padding:0 12px;}")
        self.bt_guardar.clicked.connect(self.guardar_set)
        cab.addWidget(self.bt_guardar)
        self.bt_compartir = _boton("Compartir", "Compartir el set en la Comunidad de Caudal", nombre="pad", alto=34)
        self.bt_compartir.setIcon(iconos.icono("compartir", 14, C["texto2"]))
        self.bt_compartir.setStyleSheet("QPushButton#pad{padding:0 12px;}")
        self.bt_compartir.clicked.connect(self.compartir_set)
        cab.addWidget(self.bt_compartir)
        self.bt_midi = _boton("MIDI", "Controlador MIDI: elegirlo y asignar sus botones", nombre="pad", alto=34)
        self.bt_midi.setIcon(iconos.icono("mando", 14, C["texto2"]))
        self.bt_midi.setStyleSheet("QPushButton#pad{padding:0 12px;}")
        self.bt_midi.clicked.connect(self._menu_midi)
        cab.addWidget(self.bt_midi)
        ayuda = _boton("?", "Atajos de teclado (F1)", nombre="pad", alto=34, ancho=34)
        ayuda.clicked.connect(self.mostrar_ayuda)
        cab.addWidget(ayuda)
        raiz.addLayout(cab)
        self.aviso_midi = QLabel("")
        self.aviso_midi.setStyleSheet(f"background:{C['superficie2']};color:{C['aviso']};border-radius:8px;"
                                      "padding:6px 10px;font-size:12px;font-weight:600;")
        self.aviso_midi.hide()
        raiz.addWidget(self.aviso_midi)

        # las ondas
        ondas = QFrame()
        ondas.setObjectName("tarjetaPlatos")
        vo = QVBoxLayout(ondas)
        vo.setContentsMargins(8, 8, 8, 8)
        vo.setSpacing(3)
        self.ondas = {}
        self.resumenes = {}
        for n in ("A", "B"):
            o = OndaGrande(n, self.colores[n])
            o.plato = self.mesa.platos[n]
            o.soltar.connect(lambda md, n=n: self.soltar(n, md))
            o.rueda.connect(lambda pasos, n=n: self.mesa.platos[n].jog(pasos))
            r = Resumen(n, self.colores[n])
            r.plato = self.mesa.platos[n]
            r.ir.connect(lambda s, n=n: self.mesa.platos[n].ir_a(s))
            self.ondas[n] = o
            self.resumenes[n] = r
        vo.addWidget(self.resumenes["A"])
        vo.addWidget(self.ondas["A"], 1)
        vo.addWidget(self.ondas["B"], 1)
        vo.addWidget(self.resumenes["B"])
        raiz.addWidget(ondas, 1)

        cuerpo = QHBoxLayout()
        cuerpo.setSpacing(10)
        self.paneles = {"A": PanelPlato(self, self.mesa.platos["A"], self.colores["A"]),
                        "B": PanelPlato(self, self.mesa.platos["B"], self.colores["B"], espejo=True)}
        self.panel_mesa = PanelMesa(self, self.mesa, self.colores)
        cuerpo.addWidget(self.paneles["A"], 1)
        cuerpo.addWidget(self.panel_mesa)
        cuerpo.addWidget(self.paneles["B"], 1)
        raiz.addLayout(cuerpo, 0)
        self.ayuda = Ayuda(self)
        self._refrescar_cabecera()

    # ------------------------------------------------------------ entrar y salir
    def showEvent(self, e):
        super().showEvent(e)
        if e.spontaneous():
            return
        r = getattr(self.ctx, "reproductor", None)
        if r is not None and getattr(r, "estado", "") == "sonando":
            try:
                r.pausar()
                self._sonaba = True
                self._avisar("Pausé la música de Caudal mientras usas los platos; al salir sigue sola")
            except Exception:  # noqa: BLE001
                self._sonaba = False
        # el panel de la derecha (sonando/cola/letra) se aparta: los platos necesitan el ancho
        pd = getattr(getattr(self.ctx, "ventana", None), "panel_der", None)
        self._panel_der = bool(pd is not None and pd.isVisible())
        if self._panel_der:
            pd.hide()
        self.mesa._t_sync.start()
        self.t_cuadro.start()
        QApplication.instance().installEventFilter(self)
        self.setFocus()

    def hideEvent(self, e):
        super().hideEvent(e)
        if e.spontaneous():
            return
        QApplication.instance().removeEventFilter(self)
        self.t_cuadro.stop()
        if self.mesa.grabadora.activa:
            self.alternar_grabacion(False)
        for pl in self.mesa.platos.values():
            pl.reproducir(False)
        pd = getattr(getattr(self.ctx, "ventana", None), "panel_der", None)
        if getattr(self, "_panel_der", False) and pd is not None:
            self._panel_der = False
            pd.show()
        if self._sonaba:
            self._sonaba = False
            try:
                self.ctx.reproductor.reanudar()
            except Exception:  # noqa: BLE001
                pass

    def _cerrar_todo(self):
        try:
            if self.midi is not None:
                self.midi.cerrar()
            self.mesa.cerrar()
        except Exception:  # noqa: BLE001
            pass

    def closeEvent(self, e):
        self._cerrar_todo()
        super().closeEvent(e)

    # ------------------------------------------------------------ cuadro a cuadro
    def _cuadro(self):
        for n in ("A", "B"):
            self.ondas[n].update()
            self.resumenes[n].update()
            self.paneles[n].tiempo()
        self.panel_mesa.medir()
        if self.mesa.grabadora.activa:
            self.bt_grabar.setText(f"■  Parar  {formato_tiempo(self.mesa.grabadora.segundos)}")

    def _avisar(self, texto):
        try:
            self.ctx.aviso.emit(texto)
        except Exception:  # noqa: BLE001
            self.et_estado.setText(texto)

    # ------------------------------------------------------------ cargar canciones
    def elegir_para(self, n):
        d = ElegirCancion(self.ctx, n, self.window())
        if d.exec() == QDialog.Accepted and d.elegida:
            self.cargar(n, d.elegida)

    def soltar(self, n, md):
        pistas = []
        if md.hasFormat(MIME_PISTAS):
            try:
                pistas = json.loads(bytes(md.data(MIME_PISTAS)).decode("utf-8"))
            except (ValueError, UnicodeDecodeError):
                pistas = []
        elif md.hasUrls():
            for u in md.urls():
                ruta = u.toLocalFile()
                if ruta and os.path.isfile(ruta):
                    pistas.append({"titulo": os.path.splitext(os.path.basename(ruta))[0], "archivo": ruta,
                                   "clave": "archivo:" + os.path.normcase(os.path.abspath(ruta))})
        if pistas:
            self.cargar(n, dict(pistas[0]))

    def cargar(self, n, pista):
        from ... import analisis_audio as aa
        from ... import platos_preparar as PP
        from ...hilos import en_segundo_plano
        from ...reproduccion import _ffmpeg_exe
        pl = self.mesa.platos[n]
        if pl.sonando and self._se_oye(n):
            r = QMessageBox.question(self, "Plato sonando",
                                     f"El plato {n} está sonando y se oye. ¿Cambiar de canción igualmente?")
            if r != QMessageBox.Yes:
                return
        pista = dict(pista)
        if not pista.get("clave"):
            pista["clave"] = pista.get("video_id") or ("archivo:" + str(pista.get("archivo") or ""))
        fuente_ = aa.fuente_local(self.col, pista)
        analisis = aa.analisis_guardado(self.col, pista)
        fijo = aa.bpm_manual(analisis) if hasattr(aa, "bpm_manual") else None
        ajustes = self.ctx.ajustes
        exe = _ffmpeg_exe()
        ficha = object()
        self._cargas[n] = ficha
        onda = self.ondas[n]
        onda.mensaje = f"Preparando «{pista.get('titulo') or 'la canción'}»…"
        onda.progreso = 0.0
        onda.update()
        puente = self.puente
        necesita = analisis is None or (hasattr(aa, "necesita_analisis") and aa.necesita_analisis(analisis))

        def trabajo():
            f = fuente_
            if f is None:
                if not pista.get("video_id"):
                    raise RuntimeError("No se encontró el archivo de esta canción.")
                puente.progreso.emit(n, 0.02, "Buscando el audio…")
                from ... import catalogo
                f = dict(catalogo.resolver(pista["video_id"], "audio", ajustes["calidad_audio"],
                                           ajustes["codec_video"], ajustes))
            f = dict(f)
            f.setdefault("duracion", pista.get("duracion") or 0)
            wav = PP.preparar_wav(f, pista["clave"], exe,
                                  progreso=lambda x: puente.progreso.emit(n, 0.05 + 0.6 * x, "Preparando…"))
            dur = PP.duracion_wav(wav)
            puente.progreso.emit(n, 0.7, "Dibujando la onda…")
            datos_onda = PP.forma_de_onda(wav)
            nuevo = None
            if necesita:
                puente.progreso.emit(n, 0.8, "Midiendo el ritmo y la tonalidad…")
                nuevo = aa.analizar_en_hilo({"archivo": wav}, pista, None, exe, fijo)
            return wav, dur, datos_onda, nuevo

        def listo(res):
            if self._cargas.get(n) is not ficha:
                return
            wav, dur, datos_onda, nuevo = res
            an = analisis
            if nuevo:
                aa.guardar_analisis(self.col, pista, nuevo)
                an = aa.analisis_guardado(self.col, pista) or nuevo
            onda.mensaje = ""
            onda.progreso = None
            onda.poner_onda(datos_onda, PP.COLUMNAS_SEG)
            self.resumenes[n].poner_onda(datos_onda)
            try:
                pl.cargar(pista, wav, an, dur)
            except Exception as e:  # noqa: BLE001
                self._fallo_carga(n, e)
                return
            if not pl.rejilla.bpm:
                self._avisar(f"No se pudo medir el ritmo de «{pista.get('titulo') or ''}»: sin SYNC ni bucles a ritmo")

        en_segundo_plano(trabajo, ok=listo, error=lambda e: self._fallo_carga(n, e, ficha), dueno=self, lento=True)

    def _fallo_carga(self, n, e, ficha=None):
        if ficha is not None and self._cargas.get(n) is not ficha:
            return
        onda = self.ondas[n]
        onda.progreso = None
        texto = str(e) if isinstance(e, RuntimeError) and str(e) else "No se pudo preparar esta canción."
        onda.mensaje = texto
        onda.update()
        self._avisar(texto)

    def _progreso_carga(self, n, x, texto):
        onda = self.ondas[n]
        if onda.progreso is not None:
            onda.progreso = x
            onda.mensaje = f"{texto}  {int(x * 100)} %"
            onda.update()

    def _se_oye(self, n):
        ga, gb = self.mesa.ganancias()
        return (ga if n == "A" else gb) > 0.05

    # ------------------------------------------------------------ acciones de los platos
    def sync(self, n, si):
        pl = self.mesa.platos[n]
        if not self.mesa.activar_sync(pl, si):
            self.paneles[n].bt_sync.setChecked(False)

    def hot(self, n, i):
        borrar = bool(QApplication.keyboardModifiers() & Qt.ShiftModifier)
        self.mesa.platos[n].hot_cue(i, borrar=borrar)

    def bucle_tam(self, n, t):
        pl = self.mesa.platos[n]
        if pl.bucle and pl.desliz is None:
            pl.bucle_quitar()
        pl.bucle_activar(t)

    def division(self, n, d):
        pl = self.mesa.platos[n]
        pl.estado.division_compuerta = d
        if pl.estado.eco:
            pl.efecto("eco", True, d)
        else:
            pl.estado.division_eco = d
            pl._aplicar()
        if pl.estado.compuerta:
            pl.efecto("compuerta", True, d)
        pl.cambio.emit()

    def rango(self, n):
        pl = self.mesa.platos[n]
        i = D.RANGOS_PITCH.index(pl.rango) if pl.rango in D.RANGOS_PITCH else 0
        pl.fijar_rango(D.RANGOS_PITCH[(i + 1) % len(D.RANGOS_PITCH)])

    def fx(self, n, clave, pulsado):
        """Pads de efectos: en «Mantener» suena mientras se pulsa; en «Fijo» cada toque enciende o apaga."""
        pl = self.mesa.platos[n]
        panel = self.paneles[n]
        fijo = panel.bt_modo.isChecked()
        div = pl.estado.division_eco if clave in ("eco", "compuerta") else None
        if fijo:
            if pulsado:
                pl.efecto(clave, not pl.efecto_activo(clave), div)
        else:
            pl.efecto(clave, pulsado, div)
        QTimer.singleShot(0, panel.refrescar)

    # ------------------------------------------------------------ teclado
    def eventFilter(self, obj, ev):
        t = ev.type()
        # modo «asignar controles»: un clic sobre un control lo elige (no lo mueve)
        if self._aprendiendo and t == QEvent.MouseButtonPress and isinstance(obj, QWidget) \
                and self.isAncestorOf(obj):
            return self.aprender_de(obj)
        if t not in (QEvent.KeyPress, QEvent.KeyRelease, QEvent.ShortcutOverride) or not self.isVisible():
            return False
        foco = QApplication.focusWidget()
        if isinstance(foco, (QLineEdit, QPlainTextEdit, QComboBox)) or (foco is not None and foco.window() is not self.window()):
            return False
        if t == QEvent.ShortcutOverride:
            # las teclas de los platos (y Esc con la ayuda abierta) son de esta página: que no las tome un atajo
            # general de Caudal (p. ej. Espacio = reproducir/pausa de la música)
            if ev.key() in ATAJOS or self.ayuda.isVisible():
                ev.accept()
                return True
            return False
        if self.ayuda.isVisible():
            if t == QEvent.KeyPress:
                self.ayuda.hide()
            return True
        if ev.isAutoRepeat():
            return ev.key() in ATAJOS
        if isinstance(foco, (Perilla, Deslizador)) and ev.key() in (Qt.Key_Up, Qt.Key_Down, Qt.Key_Left,
                                                                    Qt.Key_Right, Qt.Key_Home):
            return False
        accion = ATAJOS.get(ev.key())
        if accion is None:
            return False
        self._atajo(accion, t == QEvent.KeyPress, bool(ev.modifiers() & Qt.ShiftModifier))
        return True

    def _atajo(self, accion, pulsado, mayus=False):
        n, que = accion
        if n is None:
            if not pulsado:
                return
            if que == "ayuda":
                self.mostrar_ayuda()
            elif que == "grabar":
                self.bt_grabar.setChecked(not self.bt_grabar.isChecked())
                self.alternar_grabacion(self.bt_grabar.isChecked())
            elif que in ("cruce_a", "cruce_b"):
                v = self.mesa.cruce + (-0.1 if que == "cruce_a" else 0.1)
                self.mesa.fijar_cruce(v)
                self.panel_mesa.cruce.poner(self.mesa.cruce)
            return
        pl = self.mesa.platos[n]
        if que == "cue":
            pl.cue_pulsar() if pulsado else pl.cue_soltar()
        elif que == "roll":
            pl.roll(pulsado)
        elif que in ("menos", "mas"):
            pl.empujar((-1 if que == "menos" else 1) if pulsado else 0)
        elif que == "eco":
            self.fx(n, "eco", pulsado)
        elif not pulsado:
            return
        elif que == "play":
            pl.reproducir()
        elif que == "sync":
            self.sync(n, not pl.sync)
        elif que.startswith("hot"):
            pl.hot_cue(int(que[3:]), borrar=mayus)
        elif que == "bucle":
            pl.bucle_activar()
        elif que == "mitad":
            pl.bucle_mitad()
        elif que == "doble":
            pl.bucle_doble()

    def mostrar_ayuda(self):
        self.ayuda.mostrar()

    def resizeEvent(self, e):
        super().resizeEvent(e)
        if self.ayuda.isVisible():
            self.ayuda.setGeometry(self.rect())

    # ------------------------------------------------------------ grabar
    def _refrescar_cabecera(self):
        hay = self._grabacion is not None and (self._grabacion[1] or 0) > 1.0
        grabando = self.mesa.grabadora.activa
        self.bt_guardar.setEnabled(hay and not grabando and not self._ocupado)
        self.bt_compartir.setEnabled(hay and not grabando and not self._ocupado)
        if not grabando:
            self.bt_grabar.setText("●  Grabar set")
            self.bt_grabar.setChecked(False)

    def alternar_grabacion(self, si=None):
        si = self.bt_grabar.isChecked() if si is None or not isinstance(si, bool) else si
        if si and not self.mesa.grabadora.activa:
            self.mesa.empezar_grabacion()
            self.bt_grabar.setChecked(True)
            self._avisar("Grabando el set: todo lo que suena por la mesa")
        elif not si and self.mesa.grabadora.activa:
            fin = self.mesa.parar_grabacion()
            self._grabacion = (list(self.mesa.grabadora.eventos), fin)
            self._render = None
            self.et_estado.setText(f"Set grabado: {formato_tiempo(fin)}")
            self._avisar(f"Set grabado ({formato_tiempo(fin)}). Guárdalo o compártelo")
        self._refrescar_cabecera()

    def _usuario(self):
        cuenta = getattr(self.ctx, "cuenta", None) or {}
        return cuenta.get("usuario") or cuenta.get("nombre") or "DJ"

    def _renderizar(self, despues, kbps=192, base=None, titulo="", interprete=""):
        """Calcula la mezcla grabada (o reutiliza la última) y la exporta. Todo en un hilo."""
        from ... import platos_grabar as PG
        from ...hilos import en_segundo_plano
        eventos, fin = self._grabacion
        clave = id(self._grabacion)
        previo = self._render if self._render and self._render[0] == clave else None
        puente = self.puente
        carpeta = tempfile.mkdtemp(prefix="caudal_set_")

        def trabajo():
            if previo is not None:
                _c, wav, marcas, pico = previo
            else:
                wav = os.path.join(carpeta, "set.wav")
                pico, marcas = PG.renderizar(eventos, fin, wav,
                                             progreso=lambda x, t="": puente.render.emit(0.9 * x, t or "Calculando…"))
            puente.render.emit(0.92, "Codificando…")
            destino = base or os.path.join(carpeta, "set")
            res = PG.exportar(wav, destino, titulo, interprete, marcas, kbps)
            return clave, wav, marcas, pico, res

        def listo(r):
            clave_, wav, marcas, pico, res = r
            self._render = (clave_, wav, marcas, pico)
            self._ocupado = False
            self._progreso_render(None, "")
            self._refrescar_cabecera()
            despues(res, marcas)

        def fallo(e):
            self._ocupado = False
            self._progreso_render(None, "")
            self._refrescar_cabecera()
            QMessageBox.warning(self, "Set", str(e) or "No se pudo preparar el set.")

        self._ocupado = True
        self._refrescar_cabecera()
        self._progreso_render(0.0, "Calculando la mezcla…")
        en_segundo_plano(trabajo, ok=listo, error=fallo, dueno=self, lento=True)

    def _progreso_render(self, x, texto):
        self.et_estado.setText("" if x is None else f"{texto} {int(x * 100)} %")

    def guardar_set(self):
        if not self._grabacion:
            return
        musica = os.path.join(os.path.expanduser("~"), "Music")
        if not os.path.isdir(musica):
            musica = os.path.expanduser("~")
        fecha = datetime.date.today().strftime("%Y-%m-%d")
        titulo = f"Set de {self._usuario()}"
        ruta, _f = QFileDialog.getSaveFileName(self, "Guardar el set", os.path.join(musica, f"{titulo} {fecha}.mp3"),
                                               "Audio (*.mp3 *.m4a)")
        if not ruta:
            return
        base = os.path.splitext(ruta)[0]

        def hecho(res, marcas):
            texto = (f"Guardado en {res['audio']}\n\nCon {len(marcas)} "
                     f"{'capítulo' if len(marcas) == 1 else 'capítulos'}, la hoja {os.path.basename(res['cue'])} "
                     f"y la lista {os.path.basename(res['lista'])}.")
            if res.get("aviso"):
                texto += "\n\n" + res["aviso"]
            QMessageBox.information(self, "Set guardado", texto)

        self._renderizar(hecho, 192, base, titulo, self._usuario())

    def compartir_set(self):
        from ... import platos_grabar as PG
        from ... import social as S
        if not self._grabacion:
            return
        social = S.social_de(self.ctx)
        if social is None:
            QMessageBox.information(self, "Compartir", "Para compartir tu set en la Comunidad, inicia sesión en "
                                    "Caudal (arriba a la izquierda, en tu perfil).")
            return
        fin = self._grabacion[1]
        kbps = PG.kbps_para_compartir(fin, S.TOPE_AUDIO)
        if kbps is None:
            maximo = int(S.TOPE_AUDIO * 8 / (64 * 1000) / 60)
            QMessageBox.information(self, "Compartir", f"Este set dura {formato_tiempo(fin)} y la Comunidad acepta "
                                    f"archivos de hasta 15 MB (unos {maximo} minutos). Guárdalo en tu equipo con "
                                    "«Guardar set…».")
            return
        d = DialogoCompartir(self, f"Set de {self._usuario()}", self._lista_previa(), kbps)
        if d.exec() != QDialog.Accepted:
            return
        titulo = d.titulo.text().strip() or f"Set de {self._usuario()}"
        usuario = self._usuario()
        puente = self.puente

        def subir(res, marcas):
            from ...hilos import en_segundo_plano
            portada = os.path.join(os.path.dirname(res["audio"]), "portada.jpg")
            portada_set(titulo, usuario, self.colores).save(portada, "JPG", 92)
            resumen = resumen_lista(marcas)

            def trabajo():
                nuevo = social.subir_cancion(res["audio"], portada, titulo, usuario, resumen, int(fin),
                                             avance=lambda f, t: puente.render.emit(f, t))
                return nuevo, social.publica_directo()

            def listo(r):
                self._ocupado = False
                self._progreso_render(None, "")
                self._refrescar_cabecera()
                if r[1]:
                    QMessageBox.information(self, "Compartido", "Listo: tu set ya está en la Comunidad.")
                else:
                    QMessageBox.information(self, "En revisión", "Tu set quedó en revisión: el equipo de Caudal lo "
                                            "revisará y te avisaremos cuando se publique.")

            def fallo(e):
                self._ocupado = False
                self._progreso_render(None, "")
                self._refrescar_cabecera()
                QMessageBox.warning(self, "Compartir", str(e) or "No se pudo subir el set.")
            self._ocupado = True
            self._refrescar_cabecera()
            en_segundo_plano(trabajo, ok=listo, error=fallo, dueno=self, urgente=True)

        self._renderizar(subir, kbps, None, titulo, usuario)

    def _lista_previa(self):
        from ... import platos_grabar as PG
        eventos, fin = self._grabacion
        return PG.lista_texto(f"Set de {self._usuario()}", PG.marcas(eventos, fin))

    # ------------------------------------------------------------ MIDI
    def tipos_midi(self):
        tipos = {"cruce": "continuo", "master": "continuo"}
        for n in ("A", "B"):
            for b in ("play", "cue", "sync", "bucle", "roll", *(c for c, _t in EFECTOS),
                      *(f"hot{i + 1}" for i in range(8)), *(f"corte_{b_}" for b_, _t in BANDAS)):
                tipos[f"{n}.{b}"] = "boton"
            for c in ("pitch", "agudo", "medio", "bajo", "filtro", "fader", "mezcla"):
                tipos[f"{n}.{c}"] = "continuo"
            tipos[f"{n}.jog"] = "relativo"
        return tipos

    def _menu_midi(self):
        from ... import platos_midi as PMIDI
        menu = QMenu(self)
        nombres = PMIDI.dispositivos()
        if not nombres:
            a = menu.addAction("No hay ningún controlador MIDI conectado")
            a.setEnabled(False)
        for i, nombre in enumerate(nombres):
            a = menu.addAction(nombre)
            a.setCheckable(True)
            a.setChecked(self.midi is not None and self.midi.abierta and self.midi.nombre == nombre)
            a.triggered.connect(lambda _=False, i=i: self.abrir_midi(i))
        menu.addSeparator()
        ap = menu.addAction("Asignar controles…" if not self._aprendiendo else "Terminar de asignar")
        ap.setEnabled(self.midi is not None and self.midi.abierta)
        ap.triggered.connect(lambda: self.modo_aprender(not self._aprendiendo))
        ol = menu.addAction("Olvidar las asignaciones de este controlador")
        ol.setEnabled(self.mapa is not None and bool(self.mapa.asignaciones))
        ol.triggered.connect(self._olvidar_midi)
        menu.exec(self.bt_midi.mapToGlobal(self.bt_midi.rect().bottomLeft()))

    def abrir_midi(self, indice):
        from ... import platos_midi as PMIDI
        if self.midi is None:
            self.midi = PMIDI.EntradaMidi(self)
            self.midi.mensaje.connect(self.recibir_midi)
            self.midi.error.connect(self._avisar)
        if self.midi.abrir(indice):
            self.mapa = PMIDI.GuardaMapas(self.col).cargar(self.midi.nombre, self.tipos_midi())
            n = len(self.mapa.asignaciones)
            self._avisar(f"Controlador «{self.midi.nombre}» listo" +
                         (f" con {n} controles asignados" if n else ": pulsa MIDI → Asignar controles"))
            self.bt_midi.setText(f"MIDI · {self.midi.nombre[:14]}")

    def _olvidar_midi(self):
        from ... import platos_midi as PMIDI
        if self.midi is not None and self.mapa is not None:
            self.mapa.vaciar()
            PMIDI.GuardaMapas(self.col).olvidar(self.midi.nombre)

    def modo_aprender(self, si):
        self._aprendiendo = bool(si) and self.mapa is not None
        if self._aprendiendo:
            self.aviso_midi.setText("Asignar controles: pincha un botón, perilla o fader de la pantalla y luego "
                                    "mueve el del controlador. Pulsa MIDI → Terminar cuando acabes.")
            self.aviso_midi.show()
        else:
            if self.mapa is not None:
                self.mapa.aprender(None)
            self.aviso_midi.hide()

    def control_de(self, w):
        """El id MIDI del control bajo el ratón (subiendo por sus padres), o ''."""
        while w is not None and w is not self:
            id_ = getattr(w, "id_midi", "")
            if id_:
                return id_
            w = w.parentWidget()
        return ""

    def aprender_de(self, w):
        id_ = self.control_de(w)
        if id_ and self.mapa is not None:
            self.mapa.aprender(id_)
            self.aviso_midi.setText(f"Mueve ahora el control del aparato para «{self._nombre_control(id_)}»…")
            return True
        return False

    def _nombre_control(self, id_):
        nombres = {"cruce": "Crossfader", "master": "Máster", "play": "Play", "cue": "CUE", "sync": "SYNC",
                   "bucle": "Bucle", "roll": "Roll", "pitch": "Tempo", "agudo": "Agudos", "medio": "Medios",
                   "bajo": "Graves", "filtro": "Filtro", "fader": "Volumen", "mezcla": "Mezcla de efectos",
                   "jog": "Rueda", **dict(EFECTOS)}
        if "." not in id_:
            return nombres.get(id_, id_)
        n, c = id_.split(".", 1)
        if c.startswith("hot"):
            return f"Hot cue {c[3:]} del plato {n}"
        if c.startswith("corte_"):
            return f"Cortar {dict(BANDAS)[c[6:]].lower()} del plato {n}"
        return f"{nombres.get(c, c)} del plato {n}"

    def recibir_midi(self, m):
        if self.mapa is None:
            return
        for accion in self.mapa.recibir(m):
            self.accion_midi(accion)

    def accion_midi(self, accion):
        from ... import platos_midi as PMIDI
        tipo, id_ = accion[0], accion[1]
        if tipo == "aprendido":
            PMIDI.GuardaMapas(self.col).guardar(self.midi.nombre if self.midi else "controlador", self.mapa)
            self.aviso_midi.setText(f"«{self._nombre_control(id_)}» ← {self.mapa.texto_de(id_)}. "
                                    "Pincha otro control o pulsa MIDI → Terminar.")
            return
        if id_ == "cruce" and tipo == "valor":
            self.mesa.fijar_cruce(accion[2])
            self.panel_mesa.cruce.poner(self.mesa.cruce)
            return
        if id_ == "master" and tipo == "valor":
            self.mesa.fijar_master(accion[2])
            self.panel_mesa.k_master.poner(self.mesa.master)
            return
        if "." not in id_:
            return
        n, c = id_.split(".", 1)
        pl = self.mesa.platos[n]
        if tipo == "pulsar":
            pulsado = accion[2]
            if c == "cue":
                pl.cue_pulsar() if pulsado else pl.cue_soltar()
            elif c == "roll":
                pl.roll(pulsado)
            elif c in dict(EFECTOS):
                self.fx(n, c, pulsado)
            elif not pulsado:
                return
            elif c == "play":
                pl.reproducir()
            elif c == "sync":
                self.sync(n, not pl.sync)
            elif c == "bucle":
                pl.bucle_activar()
            elif c.startswith("hot"):
                pl.hot_cue(int(c[3:]) - 1)
            elif c.startswith("corte_"):
                pl.alternar_corte(c[6:])
        elif tipo == "valor":
            v = float(accion[2])
            if c == "pitch":
                pl.fijar_pitch(v * 2 - 1)
            elif c in ("agudo", "medio", "bajo"):
                pl.fijar_eq(c, v)
            elif c == "filtro":
                pl.fijar_filtro(v * 2 - 1)
            elif c == "fader":
                self.mesa.fijar_fader(n, v)
                self.panel_mesa.faders[n].poner(v)
            elif c == "mezcla":
                pl.fijar_mezcla_fx(v)
        elif tipo == "relativo" and c == "jog":
            pl.jog(int(accion[2]))


# ================================================================ compartir

class DialogoCompartir(QDialog):
    def __init__(self, padre, titulo, lista, kbps):
        super().__init__(padre)
        from .subir_musica import TEXTO_DERECHOS
        self.setWindowTitle("Compartir en la Comunidad")
        self.setMinimumWidth(520)
        self.setStyleSheet(f"QDialog{{background:{C['panel']};}} QPlainTextEdit{{background:{C['superficie']};"
                           f"color:{C['texto2']};border:1px solid {C['borde']};border-radius:8px;}}")
        v = QVBoxLayout(self)
        v.setContentsMargins(18, 16, 18, 16)
        v.setSpacing(10)
        t = QLabel("Compartir tu set")
        t.setFont(fuente(17, QFont.Bold, titulo=True))
        t.setStyleSheet(f"color:{C['texto']};font-size:17px;font-weight:800;")
        v.addWidget(t)
        v.addWidget(QLabel("Título"))
        self.titulo = QLineEdit(titulo)
        self.titulo.setMaxLength(120)
        self.titulo.setAccessibleName("Título del set")
        v.addWidget(self.titulo)
        v.addWidget(QLabel("Lista de canciones (va como descripción, resumida si es larga)"))
        caja = QPlainTextEdit(lista)
        caja.setReadOnly(True)
        caja.setFixedHeight(150)
        caja.setAccessibleName("Lista de canciones del set")
        v.addWidget(caja)
        nota = QLabel(f"Se sube en MP3 a {kbps} kb/s para que quepa en los 15 MB de la Comunidad, con una "
                      "carátula hecha para el set. Si tu cuenta aún no publica directo, el equipo lo revisa antes.")
        nota.setWordWrap(True)
        nota.setStyleSheet(f"color:{C['texto3']};font-size:11px;")
        v.addWidget(nota)
        self.chk = QCheckBox(TEXTO_DERECHOS)
        v.addWidget(self.chk)
        b = QHBoxLayout()
        b.addStretch(1)
        no = QPushButton("Cancelar")
        no.setObjectName("contorno")
        no.clicked.connect(self.reject)
        self.si = QPushButton("Compartir")
        self.si.setObjectName("primario")
        self.si.setEnabled(False)
        self.si.clicked.connect(self.accept)
        self.chk.toggled.connect(lambda: self.si.setEnabled(self.chk.isChecked() and bool(self.titulo.text().strip())))
        self.titulo.textChanged.connect(lambda: self.si.setEnabled(self.chk.isChecked() and bool(self.titulo.text().strip())))
        b.addWidget(no)
        b.addWidget(self.si)
        v.addLayout(b)


def resumen_lista(marcas, tope=120):
    """La lista en una línea que quepa en la descripción de la Comunidad (120 letras)."""
    partes = [(f"{a} – {t}" if a else t) for _i, t, a in marcas]
    texto = " · ".join(partes)
    if len(texto) <= tope:
        return texto
    salida = ""
    for i, p in enumerate(partes):
        resto = len(partes) - i
        cola = f" · y {resto} más"
        if len(salida) + len(p) + 3 + len(cola) > tope:
            return (salida + cola)[:tope] if salida else p[:tope - 1] + "…"
        salida = p if not salida else salida + " · " + p
    return salida[:tope]


def portada_set(titulo, usuario, colores):
    """Carátula cuadrada hecha para el set (la Comunidad exige una)."""
    img = QImage(800, 800, QImage.Format_RGB32)
    p = QPainter(img)
    p.setRenderHint(QPainter.Antialiasing)
    g = QLinearGradient(0, 0, 800, 800)
    g.setColorAt(0, QColor("#0B0D14"))
    g.setColorAt(1, QColor("#161A28"))
    p.fillRect(img.rect(), g)
    import math as _m
    for i in range(120):
        x = 40 + i * 6
        h = 40 + 160 * abs(_m.sin(i * 0.37) * _m.cos(i * 0.11)) + 40 * abs(_m.sin(i * 1.7))
        col = QColor(colores["A"] if i < 60 else colores["B"])
        col.setAlpha(200)
        p.fillRect(QRectF(x, 520 - h / 2, 4, h), col)
    p.setPen(QColor("#F3F5F9"))
    p.setFont(fuente(64, QFont.Black, titulo=True))
    p.drawText(QRectF(40, 120, 720, 200), Qt.AlignLeft | Qt.AlignTop | Qt.TextWordWrap, titulo)
    p.setFont(fuente(30, QFont.DemiBold))
    p.setPen(QColor("#A9B1C0"))
    p.drawText(QRectF(40, 680, 720, 60), Qt.AlignLeft, f"Mezclado en vivo por {usuario} · Caudal")
    p.end()
    return img
