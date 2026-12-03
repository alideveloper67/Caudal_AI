"""Controladores MIDI para la página de Platos (dos platos de DJ).

Este módulo junta todo lo necesario para manejar los Platos con un controlador
MIDI de verdad (una mesa de DJ, un teclado con perillas, etc.):

- ``desempaquetar`` y ``Analizador``: convierten los bytes que manda el
  controlador en ``Mensaje`` fáciles de usar (nota, perilla o rueda de tono),
  incluidas las perillas de alta resolución (14 bits).
- ``Mapa``: recuerda qué control físico mueve qué control de la página
  ("A.play", "xfader", ...) y traduce cada mensaje en acciones.
- ``GuardaMapas``: guarda un mapa por cada controlador, para que al volver a
  enchufarlo todo siga en su sitio.
- ``dispositivos`` y ``EntradaMidi``: leen el controlador en Windows a través
  de winmm.dll (viene con Windows, no hace falta instalar nada). Sin Windows o
  sin controladores conectados simplemente no hay dispositivos.

No hay dependencias nuevas: la entrada MIDI usa ctypes.
"""

from __future__ import annotations

import ctypes
import queue
import sys
import time
from dataclasses import dataclass

from PySide6.QtCore import QObject, Qt, QTimer, Signal

# ---------------------------------------------------------------------------
# Mensajes MIDI
# ---------------------------------------------------------------------------

TIPOS_CONTROL = ("boton", "continuo", "relativo")

# Ventana para reconocer una pareja MSB + LSB (perilla de 14 bits).
VENTANA_14_BITS = 0.050


def desempaquetar(dw: int) -> tuple[int, int, int]:
    """Separa el mensaje corto de winmm (dwParam1 de MIM_DATA) en sus 3 bytes.

    Devuelve (estado, dato1, dato2): el byte bajo es el estado, el siguiente
    el primer dato y el siguiente el segundo dato.
    """
    dw = int(dw)
    return dw & 0xFF, (dw >> 8) & 0xFF, (dw >> 16) & 0xFF


@dataclass(frozen=True)
class Mensaje:
    """Un gesto del controlador ya interpretado.

    - ``tipo``: "nota" (tecla o pad), "cc" (perilla, deslizador o botón que
      manda control change) o "tono" (rueda de tono / pitch bend).
    - ``canal``: 0 a 15 (en pantalla se muestra como 1 a 16).
    - ``numero``: número de nota o de perilla; 0 para la rueda de tono.
    - ``valor``: posición normalizada de 0.0 a 1.0.
    - ``crudo``: valor tal cual llegó: 0-127 (7 bits) o 0-16383 (14 bits).
    - ``pulsado``: en notas, True al pulsar y False al soltar; en perillas y
      rueda de tono siempre True.
    - ``alta_resolucion``: True si el valor es de 14 bits.
    """

    tipo: str
    canal: int
    numero: int
    valor: float
    crudo: int
    pulsado: bool = True
    alta_resolucion: bool = False

    @property
    def clave(self) -> tuple[str, int, int]:
        """Identifica el control físico: (tipo, canal, numero)."""
        return (self.tipo, self.canal, self.numero)


class Analizador:
    """Convierte bytes MIDI en ``Mensaje``.

    Entiende notas (0x8n / 0x9n), control change (0xBn) y rueda de tono
    (0xEn). Todo lo demás (reloj, active sensing, sysex, aftertouch, cambio de
    programa...) se ignora sin fallar.

    Perillas de 14 bits: el estándar MIDI usa las CC 0-31 como parte alta
    (MSB) y las CC 32-63 como su parte baja (LSB, la CC n+32 completa a la
    CC n). Para que una perilla normal de 7 bits responda al instante, la parte
    alta se emite enseguida como valor de 7 bits. Si justo después (dentro de
    ``VENTANA_14_BITS`` segundos, mismo canal) llega la parte baja, se emite un
    mensaje refinado de 14 bits para la CC n y se recuerda que esa perilla es de
    14 bits: a partir de ahí cada parte alta se combina con la última parte
    baja conocida y cada parte baja suelta actualiza el valor fino.

    La parte baja nunca se emite como un control propio. Única excepción
    (documentada): si en ese canal jamás llegó la parte alta correspondiente,
    la CC 32-63 no puede ser parte de una pareja y se trata como una perilla
    normal de 7 bits, porque hay controladores que usan esos números para
    botones o ruedas comunes.
    """

    def __init__(self) -> None:
        # (canal, n) -> (msb, momento en que llegó)
        self._ultimo_msb: dict[tuple[int, int], tuple[int, float]] = {}
        # (canal, n) -> última parte baja, solo para perillas de 14 bits
        self._lsb: dict[tuple[int, int], int] = {}

    def es_14_bits(self, canal: int, numero: int) -> bool:
        """True si ya se vio que esa perilla manda parte alta y parte baja."""
        return (canal, numero) in self._lsb

    def reiniciar(self) -> None:
        """Olvida lo aprendido sobre perillas de 14 bits."""
        self._ultimo_msb.clear()
        self._lsb.clear()

    def alimentar(self, status: int, d1: int, d2: int, t: float | None = None) -> list[Mensaje]:
        """Procesa un mensaje corto y devuelve los ``Mensaje`` resultantes."""
        if t is None:
            t = time.monotonic()
        status &= 0xFF
        d1 &= 0x7F
        d2 &= 0x7F
        if status < 0x80 or status >= 0xF0:
            return []  # datos sueltos, sysex o tiempo real: no son controles
        orden = status & 0xF0
        canal = status & 0x0F

        if orden == 0x90 and d2 > 0:
            return [Mensaje("nota", canal, d1, d2 / 127.0, d2, True, False)]
        if orden == 0x80 or orden == 0x90:
            return [Mensaje("nota", canal, d1, 0.0, 0, False, False)]
        if orden == 0xE0:
            crudo = (d2 << 7) | d1
            return [Mensaje("tono", canal, 0, crudo / 16383.0, crudo, True, True)]
        if orden == 0xB0:
            return self._control(canal, d1, d2, t)
        return []  # aftertouch, cambio de programa...

    def _control(self, canal: int, cc: int, valor: int, t: float) -> list[Mensaje]:
        if cc < 32:
            clave = (canal, cc)
            self._ultimo_msb[clave] = (valor, t)
            if clave in self._lsb:
                return [self._fino(canal, cc, valor, self._lsb[clave])]
            return [Mensaje("cc", canal, cc, valor / 127.0, valor, True, False)]

        if cc < 64:
            n = cc - 32
            clave = (canal, n)
            previo = self._ultimo_msb.get(clave)
            if previo is None:
                # Nunca llegó su parte alta: es una perilla normal de 7 bits.
                return [Mensaje("cc", canal, cc, valor / 127.0, valor, True, False)]
            msb, t_msb = previo
            if clave in self._lsb or 0 <= t - t_msb <= VENTANA_14_BITS:
                self._lsb[clave] = valor
                return [self._fino(canal, n, msb, valor)]
            return []  # parte baja tardía de una perilla que no es de 14 bits

        return [Mensaje("cc", canal, cc, valor / 127.0, valor, True, False)]

    @staticmethod
    def _fino(canal: int, n: int, msb: int, lsb: int) -> Mensaje:
        crudo = (msb << 7) | lsb
        return Mensaje("cc", canal, n, crudo / 16383.0, crudo, True, True)


# ---------------------------------------------------------------------------
# Mapa: control físico -> control de la página
# ---------------------------------------------------------------------------


def clave_a_texto(clave: tuple[str, int, int]) -> str:
    """("cc", 0, 7) -> "cc:0:7" (para guardar en JSON)."""
    tipo, canal, numero = clave
    return f"{tipo}:{int(canal)}:{int(numero)}"


def texto_a_clave(texto: str) -> tuple[str, int, int] | None:
    """"cc:0:7" -> ("cc", 0, 7). Devuelve None si el texto no es válido."""
    try:
        tipo, canal, numero = str(texto).split(":")
        canal, numero = int(canal), int(numero)
    except (ValueError, TypeError):
        return None
    if tipo not in ("nota", "cc", "tono") or not 0 <= canal <= 15 or not 0 <= numero <= 127:
        return None
    return (tipo, canal, numero)


def _delta_relativo(crudo7: int) -> int:
    """Valor de una rueda sin fin: 1..63 suma, 65..127 resta, 0 y 64 nada."""
    if 1 <= crudo7 <= 63:
        return crudo7
    if 65 <= crudo7 <= 127:
        return -(128 - crudo7)
    return 0


class Mapa:
    """Qué control físico mueve qué control de la página.

    ``tipos`` es {id: tipo} con tipo "boton", "continuo" o "relativo".
    ``asignaciones`` es {clave física: id}.
    """

    def __init__(self, tipos: dict) -> None:
        self.tipos: dict[str, str] = dict(tipos or {})
        self.asignaciones: dict[tuple[str, int, int], str] = {}
        self._aprendiendo: str | None = None
        self._boton_pulsado: dict[str, bool] = {}

    # -- modo aprender -----------------------------------------------------

    @property
    def aprendiendo(self) -> str | None:
        """El id que espera ser asignado, o None si no se está aprendiendo."""
        return self._aprendiendo

    def aprender(self, id_control: str | None) -> None:
        """Espera el próximo gesto del controlador para ``id_control``.

        Con None se cancela la espera.
        """
        self._aprendiendo = id_control if id_control in self.tipos else None

    # -- asignaciones ------------------------------------------------------

    def asignar(self, clave: tuple[str, int, int], id_control: str) -> None:
        """Une un control físico con un id (quitando uniones anteriores)."""
        self.quitar(id_control)
        self.asignaciones.pop(tuple(clave), None)
        self.asignaciones[tuple(clave)] = id_control
        self._boton_pulsado.pop(id_control, None)

    def quitar(self, id_control: str) -> None:
        """Deja ``id_control`` sin control físico."""
        for clave in [c for c, i in self.asignaciones.items() if i == id_control]:
            del self.asignaciones[clave]
        self._boton_pulsado.pop(id_control, None)

    def vaciar(self) -> None:
        """Quita todas las asignaciones."""
        self.asignaciones.clear()
        self._boton_pulsado.clear()
        self._aprendiendo = None

    def clave_de(self, id_control: str) -> tuple[str, int, int] | None:
        for clave, i in self.asignaciones.items():
            if i == id_control:
                return clave
        return None

    # -- traducción --------------------------------------------------------

    def recibir(self, m: Mensaje) -> list[tuple]:
        """Traduce un ``Mensaje`` en acciones para la página.

        Acciones posibles:
        ("aprendido", id), ("pulsar", id, bool), ("valor", id, float),
        ("relativo", id, int).
        """
        if self._aprendiendo is not None:
            if m.tipo == "nota" and not m.pulsado:
                return []  # soltar una tecla no cuenta como gesto para aprender
            id_control = self._aprendiendo
            self.asignar(m.clave, id_control)
            self._aprendiendo = None
            return [("aprendido", id_control)]

        id_control = self.asignaciones.get(m.clave)
        if id_control is None:
            return []
        tipo = self.tipos.get(id_control)

        if tipo == "boton":
            if m.tipo == "nota":
                self._boton_pulsado[id_control] = m.pulsado
                return [("pulsar", id_control, m.pulsado)]
            pulsado = m.valor >= 0.5
            if self._boton_pulsado.get(id_control, False) == pulsado:
                return []
            self._boton_pulsado[id_control] = pulsado
            return [("pulsar", id_control, pulsado)]

        if tipo == "continuo":
            if m.tipo == "nota":
                return [("valor", id_control, 1.0 if m.pulsado else 0.0)]
            return [("valor", id_control, float(m.valor))]

        if tipo == "relativo":
            if m.tipo != "cc":
                return []
            crudo7 = m.crudo >> 7 if m.alta_resolucion else m.crudo
            delta = _delta_relativo(crudo7)
            return [("relativo", id_control, delta)] if delta else []

        return []

    # -- textos ------------------------------------------------------------

    def texto_de(self, id_control: str) -> str:
        """Describe en palabras qué control físico tiene ``id_control``."""
        clave = self.clave_de(id_control)
        if clave is None:
            return ""
        tipo, canal, numero = clave
        if tipo == "nota":
            return f"Nota {numero} (canal {canal + 1})"
        if tipo == "cc":
            return f"Perilla {numero} (canal {canal + 1})"
        return f"Rueda de tono (canal {canal + 1})"

    # -- guardar y cargar --------------------------------------------------

    def a_dict(self) -> dict:
        """Versión lista para JSON: {"asignaciones": {"cc:0:7": "A.pitch"}}."""
        return {
            "version": 1,
            "asignaciones": {clave_a_texto(c): i for c, i in self.asignaciones.items()},
        }

    @classmethod
    def desde_dict(cls, d: dict | None, tipos: dict) -> "Mapa":
        """Reconstruye un mapa; descarta ids que la página ya no tiene."""
        mapa = cls(tipos)
        asignaciones = (d or {}).get("asignaciones") if isinstance(d, dict) else None
        if not isinstance(asignaciones, dict):
            return mapa
        for texto, id_control in asignaciones.items():
            clave = texto_a_clave(texto)
            if clave is None or id_control not in mapa.tipos:
                continue
            mapa.asignar(clave, id_control)
        return mapa


# ---------------------------------------------------------------------------
# Guardado por controlador
# ---------------------------------------------------------------------------


class GuardaMapas:
    """Guarda un ``Mapa`` por cada controlador (por su nombre).

    ``almacen`` es cualquier objeto con ``estado(clave, defecto)`` y
    ``guardar_estado(clave, valor)`` (la colección de la app los tiene).
    Se conservan como mucho ``MAXIMO`` controladores: al pasarse se olvida el
    que hace más tiempo que no se guardó.
    """

    CLAVE = "platos_midi"
    MAXIMO = 20

    def __init__(self, almacen) -> None:
        self.almacen = almacen

    def _todo(self) -> dict:
        try:
            datos = self.almacen.estado(self.CLAVE, {})
        except Exception:
            datos = {}
        if not isinstance(datos, dict):
            return {}
        dispositivos = datos.get("dispositivos")
        return dict(dispositivos) if isinstance(dispositivos, dict) else {}

    def nombres(self) -> list[str]:
        """Controladores que tienen un mapa guardado."""
        return list(self._todo())

    def cargar(self, nombre_dispositivo: str, tipos: dict) -> Mapa:
        """Mapa guardado para ese controlador (vacío si no hay ninguno)."""
        return Mapa.desde_dict(self._todo().get(str(nombre_dispositivo)), tipos)

    def guardar(self, nombre_dispositivo: str, mapa: Mapa) -> None:
        """Guarda el mapa de ese controlador."""
        dispositivos = self._todo()
        nombre = str(nombre_dispositivo)
        dispositivos.pop(nombre, None)
        dispositivos[nombre] = mapa.a_dict()  # al final = el más reciente
        while len(dispositivos) > self.MAXIMO:
            dispositivos.pop(next(iter(dispositivos)))
        self.almacen.guardar_estado(self.CLAVE, {"dispositivos": dispositivos})

    def olvidar(self, nombre_dispositivo: str) -> None:
        """Borra el mapa guardado de ese controlador."""
        dispositivos = self._todo()
        if dispositivos.pop(str(nombre_dispositivo), None) is not None:
            self.almacen.guardar_estado(self.CLAVE, {"dispositivos": dispositivos})


# ---------------------------------------------------------------------------
# Entrada MIDI de Windows (winmm.dll por ctypes)
# ---------------------------------------------------------------------------

MMSYSERR_NOERROR = 0
CALLBACK_FUNCTION = 0x00030000
MIM_OPEN = 0x3C1
MIM_CLOSE = 0x3C2
MIM_DATA = 0x3C3
MIM_LONGDATA = 0x3C4
MIM_ERROR = 0x3C5

HMIDIIN = ctypes.c_void_p
DWORD_PTR = ctypes.c_size_t
UINT = ctypes.c_uint
DWORD = ctypes.c_ulong
WORD = ctypes.c_ushort
MMRESULT = ctypes.c_uint


class MIDIINCAPSW(ctypes.Structure):
    _fields_ = [
        ("wMid", WORD),
        ("wPid", WORD),
        ("vDriverVersion", UINT),
        ("szPname", ctypes.c_wchar * 32),
        ("dwSupport", DWORD),
    ]


if sys.platform == "win32":
    _FUNCION_MIDI = ctypes.WINFUNCTYPE(None, HMIDIIN, UINT, DWORD_PTR, DWORD_PTR, DWORD_PTR)
else:  # pragma: no cover - fuera de Windows no hay entrada MIDI
    _FUNCION_MIDI = ctypes.CFUNCTYPE(None, HMIDIIN, UINT, DWORD_PTR, DWORD_PTR, DWORD_PTR)

_winmm = None
_winmm_intentado = False


def _cargar_winmm():
    """Carga winmm.dll una sola vez; None si no está disponible."""
    global _winmm, _winmm_intentado
    if _winmm_intentado:
        return _winmm
    _winmm_intentado = True
    if sys.platform != "win32":
        return None
    try:
        dll = ctypes.WinDLL("winmm")
        dll.midiInGetNumDevs.argtypes = []
        dll.midiInGetNumDevs.restype = UINT
        dll.midiInGetDevCapsW.argtypes = [DWORD_PTR, ctypes.POINTER(MIDIINCAPSW), UINT]
        dll.midiInGetDevCapsW.restype = MMRESULT
        dll.midiInOpen.argtypes = [ctypes.POINTER(HMIDIIN), UINT, DWORD_PTR, DWORD_PTR, DWORD]
        dll.midiInOpen.restype = MMRESULT
        for nombre in ("midiInStart", "midiInStop", "midiInReset", "midiInClose"):
            funcion = getattr(dll, nombre)
            funcion.argtypes = [HMIDIIN]
            funcion.restype = MMRESULT
    except (OSError, AttributeError):
        return None
    _winmm = dll
    return dll


def dispositivos() -> list[str]:
    """Nombres de los controladores MIDI de entrada conectados.

    Devuelve [] si no hay ninguno, si no es Windows o si algo falla.
    """
    dll = _cargar_winmm()
    if dll is None:
        return []
    try:
        cantidad = int(dll.midiInGetNumDevs())
        nombres = []
        for i in range(cantidad):
            caps = MIDIINCAPSW()
            if dll.midiInGetDevCapsW(i, ctypes.byref(caps), ctypes.sizeof(caps)) != MMSYSERR_NOERROR:
                nombres.append(f"Controlador MIDI {i + 1}")
            else:
                nombres.append(caps.szPname or f"Controlador MIDI {i + 1}")
        return nombres
    except Exception:
        return []


class EntradaMidi(QObject):
    """Escucha un controlador MIDI y emite ``mensaje`` con cada ``Mensaje``.

    Windows llama a la función de aviso desde otro hilo: ahí solo se guarda el
    dato en una cola. Un temporizador de 5 ms en el hilo de Qt vacía la cola,
    la pasa por el ``Analizador`` y emite las señales, así que la página
    recibe todo en su propio hilo.
    """

    mensaje = Signal(object)
    error = Signal(str)

    TEXTO_DESCONECTADO = "Se desconectó el controlador MIDI."
    INTERVALO_REVISION = 1.0  # cada cuánto se comprueba que siga enchufado

    def __init__(self, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self.analizador = Analizador()
        self._cola: queue.SimpleQueue = queue.SimpleQueue()
        self._manejador = HMIDIIN()
        self._abierta = False
        self._cerrando = False
        self._nombre = ""
        self._ultima_revision = 0.0
        self._funcion = _FUNCION_MIDI(self._aviso_winmm)  # debe seguir viva
        self._temporizador = QTimer(self)
        self._temporizador.setTimerType(Qt.PreciseTimer)
        self._temporizador.setInterval(5)
        self._temporizador.timeout.connect(self.procesar_pendientes)

    @property
    def nombre(self) -> str:
        """Nombre del controlador abierto ("" si no hay ninguno)."""
        return self._nombre

    @property
    def abierta(self) -> bool:
        return self._abierta

    # -- hilo de Windows: lo mínimo ----------------------------------------

    def _aviso_winmm(self, _h, mensaje, _instancia, param1, _param2) -> None:
        try:
            if mensaje == MIM_DATA:
                if (param1 & 0xFF) >= 0xF8:
                    return  # reloj / active sensing: se descartan aquí mismo
                self._cola.put((param1, time.monotonic()))
            elif mensaje == MIM_CLOSE:
                self._cola.put((None, time.monotonic()))
        except Exception:
            pass

    # -- hilo de Qt --------------------------------------------------------

    def procesar_pendientes(self) -> None:
        """Vacía la cola: analiza los datos y emite ``mensaje``."""
        desconectado = False
        while True:
            try:
                dato, t = self._cola.get_nowait()
            except queue.Empty:
                break
            if dato is None:
                desconectado = True
                continue
            for m in self.analizador.alimentar(*desempaquetar(dato), t=t):
                self.mensaje.emit(m)
        if desconectado and not self._cerrando and self._abierta:
            self._perdido()
            return
        if self._abierta:
            ahora = time.monotonic()
            if ahora - self._ultima_revision >= self.INTERVALO_REVISION:
                self._ultima_revision = ahora
                if self._nombre and self._nombre not in dispositivos():
                    self._perdido()

    def _perdido(self) -> None:
        self.cerrar()
        self.error.emit(self.TEXTO_DESCONECTADO)

    def abrir(self, indice: int) -> bool:
        """Abre el controlador número ``indice`` (de ``dispositivos()``)."""
        self.cerrar()
        nombres = dispositivos()
        nombre = nombres[indice] if 0 <= indice < len(nombres) else f"Controlador MIDI {indice + 1}"
        dll = _cargar_winmm()
        if dll is None or not 0 <= indice < len(nombres):
            self.error.emit(
                f"No se encontró el controlador «{nombre}». Revisa que esté enchufado "
                "y vuelve a elegirlo en la lista."
            )
            return False
        texto_error = (
            f"No se pudo abrir el controlador «{nombre}». Puede que otro programa lo esté "
            "usando: ciérralo y vuelve a intentarlo."
        )
        self.analizador.reiniciar()
        self._vaciar_cola_sin_procesar()
        manejador = HMIDIIN()
        try:
            direccion = ctypes.cast(self._funcion, ctypes.c_void_p).value or 0
            resultado = dll.midiInOpen(
                ctypes.byref(manejador), indice, direccion, 0, CALLBACK_FUNCTION
            )
            if resultado != MMSYSERR_NOERROR or not manejador.value:
                self.error.emit(texto_error)
                return False
            if dll.midiInStart(manejador) != MMSYSERR_NOERROR:
                dll.midiInClose(manejador)
                self.error.emit(texto_error)
                return False
        except Exception:
            self.error.emit(texto_error)
            return False
        self._manejador = manejador
        self._nombre = nombre
        self._abierta = True
        self._cerrando = False
        self._ultima_revision = time.monotonic()
        self._temporizador.start()
        return True

    def cerrar(self) -> None:
        """Deja de escuchar y suelta el controlador (no falla si no hay)."""
        self._temporizador.stop()
        manejador = self._manejador
        if self._abierta and manejador.value:
            self._cerrando = True
            dll = _cargar_winmm()
            if dll is not None:
                try:
                    dll.midiInStop(manejador)
                    dll.midiInReset(manejador)
                    dll.midiInClose(manejador)
                except Exception:
                    pass
        self._manejador = HMIDIIN()
        self._abierta = False
        self._nombre = ""
        self._vaciar_cola_sin_procesar()
        self._cerrando = False

    def _vaciar_cola_sin_procesar(self) -> None:
        while True:
            try:
                self._cola.get_nowait()
            except queue.Empty:
                break
