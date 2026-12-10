# -*- coding: utf-8 -*-
"""Avisos sociales en Windows mientras Caudal está abierta o en la bandeja.

* Al instante: la misma vía que el teléfono (Realtime, descargador/notificaciones_vivo.py). Respaldo: una
  consulta cada 60 s mientras la conexión no esté unida (y cada 5 min aunque lo esté, por si acaso).
* Cómo se ven: QSystemTrayIcon.showMessage. En Windows 10/11 eso sale como notificación del sistema (se
  queda en el Centro de actividades, con el icono y el nombre de Caudal). No se usa el «toast» moderno de
  WinRT porque pide dependencias extra y un acceso directo registrado; el globo de Qt no las necesita.
  Windows enseña uno a la vez: si llegan varios juntos, el último dice «(+N avisos más)».
* Lo que ya ves no avisa: si tienes abierto ese chat o ese grupo con Caudal delante, no sale.
* Clic: Caudal al frente en el chat, el grupo, Amigos o tu perfil.
* Al cerrar la ventana puede quedarse en la bandeja (Ajustes › Notificaciones) y puede abrirse sola al
  encender la PC, ya en la bandeja (arranque_windows.py, con una tarjeta que lo ofrece)."""

import time

from PySide6.QtCore import QObject, QTimer, Signal
from PySide6.QtWidgets import QSystemTrayIcon

from .. import notificaciones as N

CADA_MS = 60_000
PRIMERA_MS = 15_000
SEGURO_S = 300          # con la conexión unida, una consulta de seguridad cada 5 min
TARJETA_MS = 12_000


class GestorNotificaciones(QObject):
    _ping = Signal()        # desde el hilo de la conexión al de la ventana

    def __init__(self, ctx, ventana, en_bandeja=False):
        super().__init__(ventana)
        self.ctx = ctx
        self.v = ventana
        ctx.notificaciones = self
        self._destino = None
        self._cuando = 0.0
        self._ultima = 0.0
        self._en_marcha = False
        self._otra_vez = False
        self.conexion = None
        self._aviso_bandeja = False
        self.tarjeta = None
        self._reloj = QTimer(self)
        self._reloj.setInterval(CADA_MS)
        self._reloj.timeout.connect(self._respaldo)
        self._pronto = QTimer(self)
        self._pronto.setSingleShot(True)
        self._pronto.setInterval(1500)       # varios pings seguidos: una sola consulta
        self._pronto.timeout.connect(self.revisar)
        self._ping.connect(self._pronto.start)
        bandeja = getattr(ventana, "bandeja", None)
        if bandeja is None:
            return  # sin área de notificación no hay dónde avisar
        bandeja.messageClicked.connect(self._al_clic)
        menu = getattr(ventana, "_menu_bandeja", None)
        if menu is not None:
            self.accion = menu.addAction("Avisos de mensajes y amigos")
            self.accion.setCheckable(True)
            self.accion.setChecked(N.activos())
            self.accion.toggled.connect(self.poner_activos)
            acciones = menu.actions()      # justo encima de «Salir»
            if len(acciones) >= 2:
                menu.removeAction(self.accion)
                menu.insertAction(acciones[-2], self.accion)
        QTimer.singleShot(3_000 if en_bandeja else PRIMERA_MS, self, self.revisar)
        self._reloj.start()
        if not en_bandeja:
            QTimer.singleShot(TARJETA_MS, self, self._quizas_tarjeta)

    # ------------------------------------------------------------ estado

    def _sesion(self):
        s = (getattr(self.ctx, "cuenta", None) or {}).get("sesion")
        return s if s is not None and getattr(s, "access", "") else None

    def poner_activos(self, si):
        N.poner_activos(si)
        if getattr(self, "accion", None) is not None and self.accion.isChecked() != bool(si):
            self.accion.blockSignals(True)
            self.accion.setChecked(bool(si))
            self.accion.blockSignals(False)
        if si:
            self.revisar()
        elif self.conexion is not None:
            self.conexion.detener()
            self.conexion = None

    # ------------------------------------------------------------ preguntar

    def _respaldo(self):
        unida = self.conexion is not None and self.conexion.unida
        if not unida or time.monotonic() - self._ultima > SEGURO_S:
            self.revisar()

    def revisar(self):
        sesion = self._sesion()
        if sesion is None or not N.activos():
            return
        if self._en_marcha:
            self._otra_vez = True
            return
        from ..hilos import en_segundo_plano
        self._en_marcha = True
        self._ultima = time.monotonic()

        def fin():
            self._en_marcha = False
            if self._otra_vez:
                self._otra_vez = False
                self._pronto.start()

        def listo(avisos):
            fin()
            self._conectar()
            self.mostrar(avisos or [])

        def fallo(_e):
            fin()  # sin red: se intenta en la siguiente vuelta

        en_segundo_plano(N.revisar, sesion, ok=listo, error=fallo, dueno=self.v)

    def _conectar(self):
        """Tras la primera consulta (el token ya está registrado): la conexión al instante."""
        if self.conexion is not None or not N.activos():
            return
        token = N.leer_estado().get("token")
        if not token:
            return
        from ..notificaciones_vivo import Conexion
        self.conexion = Conexion(token, self._ping.emit)
        self.conexion.iniciar()

    # ------------------------------------------------------------ enseñar

    def _pagina_actual(self):
        try:
            if self.v.indice >= 0 and self.v.historia:
                destino, w = self.v.historia[self.v.indice]
                return destino.get("pagina"), w
        except Exception:  # noqa: BLE001
            pass
        return None, None

    def _a_la_vista(self):
        return self.v.isVisible() and not self.v.isMinimized() and self.v.isActiveWindow()

    def ya_en_pantalla(self, aviso):
        """¿Lo está viendo ahora mismo? (ese chat o ese grupo abiertos, con Caudal delante)"""
        if not self._a_la_vista():
            return False
        pagina, w = self._pagina_actual()
        actual = getattr(w, "actual", None) or {}
        if aviso.get("tipo") == "mensajes" and pagina == "mensajes":
            return str(actual.get("id") or "") == str(aviso.get("chat") or "")
        if aviso.get("tipo") == "grupos" and pagina == "grupos":
            return str(actual.get("id") or "") == str(aviso.get("grupo") or "")
        return False

    def mostrar(self, avisos):
        # un mensaje nuevo: el globito de Mensajes se pone al día en el acto
        if any(a.get("tipo") in ("mensajes", "grupos") for a in avisos) and hasattr(self.v, "_mirar_mensajes"):
            try:
                self.v._mirar_mensajes()
            except Exception:  # noqa: BLE001
                pass
        bandeja = getattr(self.v, "bandeja", None)
        avisos = [a for a in avisos if not self.ya_en_pantalla(a)]
        if bandeja is None or not avisos:
            return
        ultimo = avisos[-1]
        texto = ultimo["texto"]
        if len(avisos) > 1:
            otros = len(avisos) - 1
            texto = f"{texto}\n(+{otros} aviso{'s' if otros > 1 else ''} más)"
        self._destino = ultimo.get("destino")
        self._cuando = time.monotonic()
        bandeja.showMessage(ultimo["titulo"][:120], texto[:240], QSystemTrayIcon.Information, 7000)

    def _al_clic(self):
        destino, self._destino = self._destino, None
        # el clic es de nuestro aviso solo si llega mientras se ve (otros globos usan la misma bandeja)
        if not destino or time.monotonic() - self._cuando > 15:
            return
        try:
            self.abrir(destino)
        except Exception:  # noqa: BLE001 - un clic en un aviso nunca debe romper la ventana
            pass

    def abrir(self, destino):
        """Caudal al frente en la página justa; el chat o el grupo, abiertos."""
        self.v.traer_al_frente()
        pagina = destino.get("pagina")
        self.v.navegar({"pagina": pagina})
        _p, w = self._pagina_actual()
        if pagina == "mensajes" and destino.get("chat") and hasattr(w, "_abrir"):
            nombre = destino.get("nombre") or destino.get("usuario") or ""
            c = {"id": destino["chat"], "usuario": destino.get("usuario") or "", "nombre": nombre,
                 "visible": nombre, "es_amigo": True}
            QTimer.singleShot(0, w, lambda: w._abrir(c))
        elif pagina == "grupos" and destino.get("grupo") and hasattr(w, "abrir"):
            g = {"id": destino["grupo"], "nombre": destino.get("nombre") or "Grupo"}
            QTimer.singleShot(0, w, lambda: w.abrir(g))

    # ------------------------------------------------------------ bandeja al cerrar

    def quedarse_en_bandeja(self):
        return getattr(self.v, "bandeja", None) is not None and self._sesion() is not None and N.bandeja_al_cerrar()

    def a_la_bandeja(self):
        self.v.hide()
        if not self._aviso_bandeja and getattr(self.v, "bandeja", None) is not None:
            self._aviso_bandeja = True
            self.v.bandeja.showMessage(
                "Caudal sigue en la bandeja",
                "Te avisará de tus mensajes y amigos. Clic derecho en el icono → Salir para cerrarla.",
                QSystemTrayIcon.Information, 4000)

    # ------------------------------------------------------------ tarjeta «abrir al encender la PC»

    def _quizas_tarjeta(self):
        from .. import arranque_windows as A
        if (not A.disponible() or self._sesion() is None or N.contar_apertura()
                or not N.toca_tarjeta_arranque(A.activo(), time.time()) or not self.v.isVisible()):
            return
        from .tarjeta_arranque import TarjetaArranque
        self.tarjeta = TarjetaArranque(self.v)
        self.tarjeta.activar.connect(self._activar_arranque)
        self.tarjeta.ahora_no.connect(lambda: N.arranque_ahora_no(time.time()))
        self.tarjeta.mostrar()

    def _activar_arranque(self):
        from .. import arranque_windows as A
        if A.poner(True):
            N.poner_bandeja_al_cerrar(True)

    def detener(self):
        self._reloj.stop()
        if self.conexion is not None:
            self.conexion.detener()
            self.conexion = None
