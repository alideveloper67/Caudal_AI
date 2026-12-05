# -*- coding: utf-8 -*-
"""«Abrir Caudal al encender la PC, en la bandeja»: una entrada en
HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run con el argumento --bandeja.

Con --bandeja Caudal arranca sin ventana (solo el icono junto al reloj), sin sonar nada, para que los
avisos de mensajes y amigos lleguen aunque no la hayas abierto. Si ya hay una Caudal abierta, la segunda
se va sin molestar (no la trae al frente). Solo para la cuenta de Windows actual; no pide permisos."""

import os
import sys

CLAVE = r"Software\Microsoft\Windows\CurrentVersion\Run"
NOMBRE = "Caudal"
ARGUMENTO = "--bandeja"


def disponible():
    return sys.platform == "win32"


def comando():
    """Lo que se apunta en el registro: el .exe (o pythonw + main.py al correr desde el código)."""
    if getattr(sys, "frozen", False):
        return f'"{sys.executable}" {ARGUMENTO}'
    py = sys.executable
    sin_consola = os.path.join(os.path.dirname(py), "pythonw.exe")
    if os.path.exists(sin_consola):
        py = sin_consola
    principal = os.path.join(os.path.dirname(os.path.abspath(__file__)), "main.py")
    return f'"{py}" "{principal}" {ARGUMENTO}'


class _Registro:
    """El registro de verdad (se cambia en las pruebas)."""

    def leer(self):
        import winreg
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, CLAVE) as k:
                return winreg.QueryValueEx(k, NOMBRE)[0]
        except OSError:
            return None

    def escribir(self, valor):
        import winreg
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, CLAVE) as k:
            winreg.SetValueEx(k, NOMBRE, 0, winreg.REG_SZ, valor)

    def borrar(self):
        import winreg
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, CLAVE, 0, winreg.KEY_SET_VALUE) as k:
                winreg.DeleteValue(k, NOMBRE)
        except OSError:
            pass


registro = _Registro()


def activo():
    if not disponible():
        return False
    v = registro.leer()
    return bool(v) and ARGUMENTO in str(v)


def poner(si):
    """Enciende o apaga el arranque con Windows. Devuelve si quedó encendido."""
    if not disponible():
        return False
    try:
        if si:
            registro.escribir(comando())
        else:
            registro.borrar()
    except OSError:
        pass
    return activo()


def al_actualizar():
    """Si estaba encendido y Caudal cambió de sitio (versión nueva en otra carpeta), se corrige."""
    if activo() and registro.leer() != comando():
        poner(True)


def es_arranque_en_bandeja(argumentos):
    return ARGUMENTO in (argumentos or [])
