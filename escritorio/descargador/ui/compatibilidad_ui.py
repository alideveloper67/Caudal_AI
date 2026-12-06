# -*- coding: utf-8 -*-
"""Lo social del perfil de un amigo en la PC: la compatibilidad musical (porcentaje, por qué y «Ver nuestra
lista mezclada») y «Escuchando ahora» con el botón para escuchar juntos. Lo mismo que la app
(app/lib/ui/compatibilidad_ui.dart).

No hay temporizadores nuevos: «Escuchando ahora» usa la lista de chat_musical.escuchando(ctx) (la misma del
chat, que se pide como mucho cada 45 s) y se refresca al abrir el perfil.
"""

from html import escape as _h

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QFrame, QHBoxLayout, QProgressBar, QVBoxLayout, QWidget

from .. import compatibilidad as CO
from ..hilos import en_segundo_plano
from .componentes import Portada
from .estilos import C
from .paginas import perfil_comun as PC


def _sesion(ctx):
    s = (getattr(ctx, "cuenta", None) or {}).get("sesion")
    return s if s is not None and getattr(s, "access", "") else None


def escuchar_con_amigo(ctx, e, padre=None):
    """«Escuchar con…» desde fuera del chat (perfil, lista de amigos): la invitación va por su chat."""
    from .paginas.chat_musical import _chat_de, escuchar_con

    def mandar(texto):
        chat = _chat_de(ctx)
        if chat is None:
            return

        def enviar():
            chat.enviar(chat.abrir(e["id"]), texto=texto)
        en_segundo_plano(enviar, ok=lambda _r=None: None,
                         error=lambda _e: PC.aviso(ctx, "No se pudo mandar la invitación. Revisa tu conexión."),
                         urgente=True)
    escuchar_con(ctx, e, mandar, padre)


# ================================================================ compatibilidad
class TarjetaCompatibilidad(QFrame):
    """La compatibilidad musical con un amigo. Mientras llega no ocupa lugar; si la nube aún no la tiene (o no
    son amigos), enseña `respaldo` (la afinidad de siempre); si no se puede comparar, lo explica sin jerga."""

    def __init__(self, ctx, otro, nombre, color=None, respaldo=None, chat_id=None, con_lista=True, cargar=None,
                 padre=None):
        super().__init__(padre)
        self.ctx, self.otro, self.nombre = ctx, otro, nombre or "tu amigo"
        self.color = color or C["acento"]
        self.respaldo, self.chat_id, self.con_lista = respaldo, chat_id, con_lista
        self.setObjectName("tarjeta_compat")
        self.setStyleSheet("QFrame#tarjeta_compat{background:transparent;border:none;}")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(0, 0, 0, 0)
        self.v.setSpacing(0)
        self.datos = None
        self.hide()
        if cargar is not None:          # pruebas: sin red
            self._poner(cargar())
            return
        sesion = _sesion(ctx)
        if sesion is None:
            self._sin_nube()
            return

        def pedir():
            CO.actualizar_huella(sesion, getattr(ctx, "coleccion", None))   # como mucho cada 12 horas
            return CO.ApiCompatibilidad(sesion).con(otro)
        en_segundo_plano(pedir, ok=self._poner, error=lambda _e: self._sin_nube(), dueno=self, urgente=False)

    def _sin_nube(self):
        if self.respaldo is not None:
            self.v.addWidget(self.respaldo)
            self.show()

    def _poner(self, c):
        self.datos = c
        if not c["permitido"]:
            if c["motivo"] != "ocultas":
                self._sin_nube()
                return
            self.v.addWidget(PC.etiqueta("🔒 " + _h(CO.explicacion_motivo(c["motivo"], self.nombre)),
                                         f"color:{C['texto3']};font-size:12px;"))
            self.show()
            return
        f, v = PC.tarjeta(PC.mezclar(C["borde"], self.color, 0.5))
        f.setStyleSheet(f"QFrame#tarjeta_social{{background:qlineargradient(x1:0,y1:0,x2:1,y2:1,"
                        f"stop:0 {PC.tinte(self.color, 0.22)},stop:0.7 {C['panel']});border:1px solid "
                        f"{PC.mezclar(C['borde'], self.color, 0.5)};border-radius:16px;}}")
        arriba = QHBoxLayout()
        arriba.setSpacing(14)
        pct = c["porcentaje"]
        self.cifra = PC.etiqueta("—" if pct is None else f"{pct}%",
                                 f"font-size:30px;font-weight:900;color:{self.color};", ajustar=False)
        self.cifra.setAccessibleName("Compatibilidad aún sin calcular" if pct is None
                                     else f"Compatibilidad del {pct} por ciento")
        arriba.addWidget(self.cifra, 0, Qt.AlignVCenter)
        col = QVBoxLayout()
        col.setSpacing(2)
        col.addWidget(PC.etiqueta("Compatibilidad musical", "font-size:17px;font-weight:800;"))
        self.frase = PC.etiqueta(_h(CO.frase(c, self.nombre)), f"color:{C['texto2']};")
        col.addWidget(self.frase)
        arriba.addLayout(col, 1)
        v.addLayout(arriba)
        for clave, valor in c["partes"]:
            v.addWidget(self._barra(CO.NOMBRES_PARTE.get(clave, clave), valor))
        self.razones = [r for r in CO.razones(c, self.nombre) if r]
        for r in self.razones:
            v.addWidget(PC.etiqueta("♪ " + _h(r), f"color:{C['texto2']};font-size:12.5px;"))
        if pct is None:
            v.addWidget(PC.etiqueta("Cuando los dos escuchen un poco más de música en Caudal, aquí verán cuánto "
                                    "se parecen.", f"color:{C['texto3']};font-size:11.5px;"))
        if self.con_lista:
            fila = QHBoxLayout()
            fila.addWidget(PC.boton("Ver nuestra lista mezclada", icono="lista", al_pulsar=self._ver_lista,
                                    ayuda="Lo que aman los dos primero y luego por turnos"))
            fila.addStretch(1)
            v.addLayout(fila)
        self.v.addWidget(f)
        self.show()

    def _barra(self, nombre, valor):
        w = QWidget()
        h = QHBoxLayout(w)
        h.setContentsMargins(0, 0, 0, 0)
        h.setSpacing(8)
        et = PC.etiqueta(nombre, f"color:{C['texto2']};font-size:12px;", ajustar=False)
        et.setFixedWidth(82)
        h.addWidget(et)
        b = QProgressBar()
        b.setRange(0, 100)
        b.setValue(int(valor))
        b.setTextVisible(False)
        b.setFixedHeight(6)
        b.setAccessibleName(f"{nombre}: {valor} por ciento")
        b.setStyleSheet(f"QProgressBar{{background:{C['superficie3']};border:none;border-radius:3px;}}"
                        f"QProgressBar::chunk{{background:{self.color};border-radius:3px;}}")
        h.addWidget(b, 1)
        n = PC.etiqueta(f"{valor}%", f"color:{C['texto3']};font-size:11.5px;", ajustar=False)
        n.setFixedWidth(38)
        n.setAlignment(Qt.AlignRight | Qt.AlignVCenter)
        h.addWidget(n)
        return w

    def _ver_lista(self):
        from .paginas.chat_musical import escuchar_mezcla
        escuchar_mezcla(self.ctx, self.otro, self.nombre, self.chat_id, ver=True)


# ================================================================ escuchando ahora
class EscuchandoEnPerfil(QFrame):
    """«Escuchando ahora» en el perfil de un amigo, con «Escuchar juntos». Sin nada sonando, no ocupa lugar."""

    def __init__(self, ctx, otro, nombre, color=None, fuente=None, padre=None):
        super().__init__(padre)
        from .paginas.chat_musical import escuchando
        self.ctx, self.otro, self.nombre = ctx, str(otro or ""), nombre
        self.color = color or C["acento"]
        self.fuente = fuente if fuente is not None else escuchando(ctx)
        self.setObjectName("escuchando_perfil")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(0, 0, 0, 0)
        self.contenido = None
        self.boton = None
        self.fuente.cambio.connect(self._pintar)      # Qt la desconecta sola al cerrarse el perfil
        self._pintar()
        if fuente is None:
            self.fuente.refrescar()       # como mucho cada 45 s (la misma lista que el chat)

    def _pintar(self):
        try:
            e = self.fuente.de(self.otro)
        except RuntimeError:
            return
        if self.contenido is not None:
            self.contenido.setParent(None)
            self.contenido.deleteLater()
            self.contenido = self.boton = None
        if e is None:
            self.hide()
            return
        from .paginas.chat_musical import BarrasSonando
        f = QFrame()
        f.setObjectName("franja_escuchando")
        f.setStyleSheet(f"QFrame#franja_escuchando{{background:{PC.rgba(self.color, 0.12)};"
                        f"border:1px solid {PC.rgba(self.color, 0.38)};border-radius:16px;}}")
        h = QHBoxLayout(f)
        h.setContentsMargins(12, 10, 12, 10)
        h.setSpacing(12)
        port = Portada(56, radio=10)
        port.set_url(e["pista"].get("miniatura") or "")
        h.addWidget(port)
        col = QVBoxLayout()
        col.setSpacing(1)
        fila = QHBoxLayout()
        fila.setSpacing(6)
        fila.addWidget(BarrasSonando(self.color, 11))
        fila.addWidget(PC.etiqueta("Escuchando ahora" + (" en una sala" if e.get("sala") else ""),
                                   f"color:{self.color};font-size:11.5px;font-weight:800;"), 1)
        col.addLayout(fila)
        col.addWidget(PC.etiqueta(_h(e["pista"].get("titulo") or ""), "font-size:15px;font-weight:800;"))
        artista = e["pista"].get("artista") or ""
        if artista:
            col.addWidget(PC.etiqueta(_h(artista), f"color:{C['texto2']};"))
        h.addLayout(col, 1)
        self.boton = PC.boton("Unirme" if e.get("sala") else "Escuchar juntos", nombre="principal",
                              al_pulsar=lambda: escuchar_con_amigo(self.ctx, e, self.window()),
                              ayuda="Oír lo mismo a la vez en una sala de «Escuchar juntos»")
        h.addWidget(self.boton)
        self.contenido = f
        self.v.addWidget(f)
        self.show()
