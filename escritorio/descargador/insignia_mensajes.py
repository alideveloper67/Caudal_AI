# -*- coding: utf-8 -*-
"""La insignia roja del botón de mensajes de Inicio: cuántos mensajes hay sin leer.

La regla es la misma que la de la app (app/lib/nucleo/insignia_mensajes.dart):
  * 0 o menos: no se enseña (None),
  * de 1 a 99: el número,
  * 100 o más: «+99».
"""


def texto_insignia(sin_leer):
    try:
        n = int(sin_leer or 0)
    except (TypeError, ValueError):
        n = 0
    if n <= 0:
        return None
    if n >= 100:
        return "+99"
    return str(n)


def descripcion_insignia(sin_leer):
    """Lo que dice el lector de pantalla y el globito de ayuda."""
    t = texto_insignia(sin_leer)
    if t is None:
        return "Mensajes"
    if t == "+99":
        return "Mensajes, más de 99 sin leer"
    return f"Mensajes, {t} sin leer"


def total_sin_leer(chats, grupos):
    """Suma lo sin leer de los chats privados y de los grupos (None = no se pudo saber, no cuenta)."""
    return max(0, int(chats or 0)) + max(0, int(grupos or 0))
