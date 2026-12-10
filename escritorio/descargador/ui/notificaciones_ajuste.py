# -*- coding: utf-8 -*-
"""Ajustes › «Notificaciones» del escritorio: qué avisa Caudal (los mismos tipos que en el teléfono), si
sigue en la bandeja al cerrar la ventana y si se abre sola al encender la PC (en la bandeja)."""

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QCheckBox, QLabel

from .. import arranque_windows as A
from .. import notificaciones as N
from .paginas.ajustes import Seccion


def _interruptor(valor):
    c = QCheckBox()
    c.setChecked(bool(valor))
    c.setCursor(Qt.PointingHandCursor)
    return c


DETALLES = {
    "mensajes": "Cuando un amigo te escribe.",
    "amigos": "Cuando alguien quiere ser tu amigo.",
    "likes": "«A Ana le gustó tu perfil».",
    "reacciones": "Cuando le dan me gusta a tu nota o a tus historias.",
    "mural": "Cuando un amigo te dedica una canción.",
    "grupos": "Mensajes nuevos y cuando te mencionan (@tuusuario).",
    "resumen": "Los domingos: quién vio y escuchó tu perfil.",
}


def seccion_notificaciones(ctx):
    s = Seccion("Notificaciones")
    nota = QLabel("Caudal te avisa con una notificación de Windows al momento, mientras está abierta o "
                  "esperando junto al reloj. Al hacer clic, se abre donde toca.")
    nota.setWordWrap(True)
    nota.setObjectName("secundario")
    s.v.addWidget(nota)

    todo = _interruptor(N.activos())
    gestor = getattr(ctx, "notificaciones", None)
    todo.toggled.connect(gestor.poner_activos if gestor is not None else N.poner_activos)
    s.fila("Avisos de mensajes y amigos", "Apágalo y Caudal no avisará de nada social.", todo)
    s.interruptores = {"activos": todo}

    for clave, titulo in N.TIPOS.items():
        c = _interruptor(N.tipo_activo(clave))
        c.toggled.connect(lambda si, k=clave: N.poner_tipo(k, si))
        s.fila(titulo, DETALLES.get(clave, ""), c)
        s.interruptores[clave] = c

    bandeja = _interruptor(N.bandeja_al_cerrar())
    bandeja.toggled.connect(N.poner_bandeja_al_cerrar)
    s.fila("Al cerrar la ventana, seguir en la bandeja", "Para que los avisos lleguen aunque cierres Caudal. "
           "Para salir del todo: clic derecho en el icono junto al reloj › Salir.", bandeja)
    s.interruptores["bandeja"] = bandeja

    if A.disponible():
        arranque = _interruptor(A.activo())

        def poner_arranque(si):
            quedo = A.poner(si)
            if quedo:
                N.poner_bandeja_al_cerrar(True)
                bandeja.setChecked(True)
            if quedo != si:
                arranque.blockSignals(True)
                arranque.setChecked(quedo)
                arranque.blockSignals(False)
        arranque.toggled.connect(poner_arranque)
        s.fila("Abrir Caudal al encender la PC, en la bandeja", "Se abre escondida junto al reloj, sin "
               "ventana y sin sonar nada.", arranque)
        s.interruptores["arranque"] = arranque
    return s
