# -*- coding: utf-8 -*-
"""«Su música esta semana» en el perfil del escritorio (supabase/estadisticas_perfil.sql), igual que en la
app pero más sencilla: la frase grande («Lleva 3 días seguidos escuchando a Bad Bunny»), los minutos con
sus 7 barritas, la canción de la semana y unas pastillas (hora favorita, racha, géneros). Tocar la frase o
la canción la pone a sonar. En el mío, quién la ve y el botón para cambiarlo.

Si no se puede ver o no hay nada que contar, la tarjeta no aparece (se carga sola, en segundo plano).
"""

from PySide6.QtCore import QRectF, Qt
from PySide6.QtGui import QColor, QPainter
from PySide6.QtWidgets import QFrame, QHBoxLayout, QLabel, QMenu, QPushButton, QVBoxLayout, QWidget

from ... import estadisticas_perfil as E
from ... import social as S
from ...hilos import en_segundo_plano
from ..componentes import Portada
from ..estilos import C
from . import perfil_comun as PC


def _h(t):
    return str(t).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


class BarrasDias(QWidget):
    """Siete barritas con los minutos de cada día (la de hoy en el color del perfil)."""

    def __init__(self, dias, color, padre=None):
        super().__init__(padre)
        self.dias, self.color = list(dias), QColor(color)
        self.setFixedHeight(64)
        self.setMinimumWidth(180)
        self.setToolTip(", ".join(f"{E.DIAS[d.weekday()]}: {E.texto_minutos(m)}" for d, m in self.dias))

    def paintEvent(self, _e):
        if not self.dias:
            return
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        n = len(self.dias)
        ancho = self.width() / n
        alto = self.height() - 18
        maximo = max([m for _d, m in self.dias] + [1])
        for i, (d, m) in enumerate(self.dias):
            hoy = i == n - 1
            h = 3 if m <= 0 else 6 + (alto - 6) * m / maximo
            x = i * ancho + ancho / 2 - 5
            c = QColor(C["superficie3"]) if m <= 0 else QColor(self.color)
            if m > 0 and not hoy:
                c.setAlphaF(0.45)
            p.setPen(Qt.NoPen)
            p.setBrush(c)
            p.drawRoundedRect(QRectF(x, alto - h, 10, h), 5, 5)
            p.setPen(QColor(C["texto"] if hoy else C["texto3"]))
            f = p.font()
            f.setPixelSize(11)
            f.setBold(hoy)
            p.setFont(f)
            p.drawText(QRectF(i * ancho, alto + 4, ancho, 14), Qt.AlignCenter, E.INICIALES[d.weekday()])
        p.end()


class SeccionEstadisticas(QFrame):
    """La tarjeta. `datos` sirve para pruebas (no pide nada)."""

    def __init__(self, ctx, usuario, propio, color, social=None, api=None, datos=None, padre=None):
        super().__init__(padre)
        self.ctx, self.usuario, self.propio, self.color, self.social = ctx, usuario, propio, color, social
        self.api = api if api is not None else E.api_de(ctx)
        self.e = None
        self.setObjectName("tarjeta_social")
        self.setStyleSheet(f"QFrame#tarjeta_social{{background:{C['panel']};border:1px solid {C['borde']};"
                           "border-radius:16px;}")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(20, 16, 20, 16)
        self.v.setSpacing(10)
        self.hide()
        if datos is not None:
            self.poner(datos)
        elif self.api is not None:
            en_segundo_plano(self.api.de, usuario, ok=self.poner, error=lambda _e: None, dueno=self, urgente=False)

    # ------------------------------------------------------------ pintar
    def poner(self, e):
        while self.v.count():
            it = self.v.takeAt(0)
            if it.widget() is not None:
                it.widget().deleteLater()
        self.e = e
        if e is None or (e["escuchas"] <= 0 and not self.propio):
            self.hide()
            return
        self.v.addWidget(PC.etiqueta("Tu música esta semana" if self.propio else "Su música esta semana",
                                     "font-size:16px;font-weight:800;"))
        if e["escuchas"] <= 0:
            self.v.addWidget(PC.etiqueta("Esta semana aún no hay música que contar. Lo que escuches de YouTube "
                                         "o de la Comunidad aparecerá aquí (tus archivos nunca).",
                                         f"color:{C['texto2']};"))
        else:
            frase = E.frase_destacada(e, propio=self.propio)
            destacada = E.cancion_destacada(e)
            if frase:
                self.v.addWidget(self._fila_cancion(destacada, frase, grande=True))
            fila = QHBoxLayout()
            col = QVBoxLayout()
            col.setSpacing(0)
            col.addWidget(PC.etiqueta(E.texto_minutos(e["minutos"]), "font-size:22px;font-weight:900;", False))
            col.addWidget(PC.etiqueta(E.texto_cambio(e), f"color:{C['texto2']};font-size:12px;", False))
            fila.addLayout(col, 1)
            fila.addWidget(BarrasDias(e["dias"], self.color), 1)
            self.v.addLayout(fila)
            c = e.get("cancion")
            if c and (c.get("clave") != (destacada or {}).get("clave")):
                veces = f" · {e['veces_cancion']} veces" if e["veces_cancion"] > 1 else ""
                self.v.addWidget(self._fila_cancion(c, f"Canción de la semana: «{c.get('titulo')}»{veces}"))
            textos = E.pastillas(e)
            if textos:
                self.v.addWidget(PC.etiqueta("   ·   ".join(textos), f"color:{C['texto2']};font-size:12px;"))
        if self.propio and e.get("nivel"):
            self.v.addLayout(self._fila_nivel(e))
        self.show()

    def _fila_cancion(self, c, texto, grande=False):
        b = QPushButton()
        b.setObjectName("fila_estadistica")
        b.setCursor(Qt.PointingHandCursor if c else Qt.ArrowCursor)
        b.setFixedHeight(70 if grande else 52)
        b.setToolTip("Escuchar" if c else "")
        b.setAccessibleName(texto)
        b.setStyleSheet("QPushButton{background:transparent;border:none;border-radius:12px;text-align:left;}"
                        f"QPushButton:hover{{background:{C['superficie']};}}")
        h = QHBoxLayout(b)
        h.setContentsMargins(4, 4, 10, 4)
        h.setSpacing(12)
        por = Portada(60 if grande else 40, radio=10 if grande else 6)
        if c:
            por.set_url(S.url_musica(c.get("portada")) if E.es_comunidad(c) else E.pista_de(c)["miniatura"])
        h.addWidget(por)
        nombre = (self.e or {}).get("racha_artista") or (self.e or {}).get("artista") or {}
        html = _h(texto)
        if grande and nombre.get("nombre") and _h(nombre["nombre"]) in html:
            i = html.rfind(_h(nombre["nombre"]))
            html = (html[:i] + f"<span style='color:{self.color}'>" + html[i:i + len(_h(nombre['nombre']))]
                    + "</span>" + html[i + len(_h(nombre["nombre"])):])
        et = QLabel(html)
        et.setWordWrap(True)
        et.setStyleSheet(f"background:transparent;font-size:{'16px;font-weight:800' if grande else '13px;font-weight:600'};")
        h.addWidget(et, 1)
        for w in b.findChildren(QLabel):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        if c:
            b.clicked.connect(lambda _=False, c=c: self._sonar(c))
        return b

    def _fila_nivel(self, e):
        fila = QHBoxLayout()
        nivel = e["nivel"]
        if nivel == "nadie":
            texto = "Solo tú ves esta parte."
        elif e["menor"] and nivel in ("seguidores", "todos"):
            texto = "La ven: tus amigos."
        else:
            texto = f"La ven: {E.NIVELES[nivel][0].lower()}."
        fila.addWidget(PC.etiqueta(texto, f"color:{C['texto3']};font-size:12px;", False), 1)
        self.bt_nivel = PC.boton("Cambiar", al_pulsar=self._elegir_nivel)
        fila.addWidget(self.bt_nivel)
        return fila

    # ------------------------------------------------------------ acciones
    def _sonar(self, c):
        if E.es_comunidad(c):
            if self.social is not None:
                PC.reproducir_subidas(self.ctx, self.social, [E.subida_de(c)], 0, self)
            return
        reproducir = getattr(self.ctx, "reproducir_pista", None)
        if reproducir is not None:
            reproducir(E.pista_de(c))

    def _elegir_nivel(self):
        if self.api is None or self.e is None:
            return
        menu = QMenu(self)
        for clave, (nombre, _d) in E.NIVELES.items():
            a = menu.addAction(nombre)
            a.setCheckable(True)
            a.setChecked(clave == self.e["nivel"])
            a.setToolTip(E.explicacion_nivel(clave, self.e["menor"]))
            a.triggered.connect(lambda _=False, k=clave: self._guardar_nivel(k))
        menu.exec(self.bt_nivel.mapToGlobal(self.bt_nivel.rect().bottomLeft()))

    def _guardar_nivel(self, nivel):
        def listo(_r):
            self.e = dict(self.e, nivel=nivel)
            self.poner(self.e)
            PC.aviso(self.ctx, "Listo: tu música de la semana ya solo la ves tú." if nivel == "nadie"
                     else f"Listo: tu música de la semana la ven {E.NIVELES[nivel][0].lower()}.")
        en_segundo_plano(self.api.ajustar, nivel, ok=listo,
                         error=lambda _e: PC.aviso(self.ctx, "No se pudo guardar ese ajuste. Revisa tu conexión."),
                         dueno=self, urgente=True)
