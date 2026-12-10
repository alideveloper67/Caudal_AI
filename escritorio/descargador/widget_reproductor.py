# -*- coding: utf-8 -*-
"""Lo que decide el widget del reproductor (ui/widget_escritorio.py), sin nada de pantalla.

Mismo diseño que el widget de Android:
- Fondo: el color dominante de la carátula (el más saturado, ponderando saturación × brillo), oscurecido para que
  el texto blanco se lea: S ≤ 0,72 y V 0,36 arriba a la izquierda → 0,13 abajo a la derecha.
- «A continuación»: las 5 próximas canciones (primero las que la persona puso en su cola y luego las de la lista
  que suena, como en el panel «Cola»); un clic hace sonar esa, con las órdenes que ya existen del reproductor.
- La mascotita baila (pasa sus cuadros y da saltitos) mientras suena y se queda quieta (primer cuadro) en pausa.

Todo aquí es a prueba de fallos: si algo no cuadra devuelve un valor neutro, nunca lanza.
"""

import colorsys
import math

S_MAX = 0.72
V_ARRIBA = 0.36
V_ABAJO = 0.13
BANDAS_TONO = 12
NEUTRO = (0.60, 0.35)          # (tono, saturación) si la carátula no tiene color: un azul grisáceo discreto
MIN_PESO = 0.02                # por debajo (de media por píxel) la carátula se considera gris
CUANTAS_PROXIMAS = 5


# ------------------------------------------------------------------ color

def color_dominante(pixeles):
    """El color dominante de una lista de píxeles `(r, g, b)` (0-255) como `(h, s, v)` en 0..1, o None.

    Se agrupan los píxeles en 12 bandas de tono y cada píxel pesa saturación × brillo: gana la banda con más
    peso (los grises y los negros casi no cuentan). Devuelve la media de esa banda, ponderada igual."""
    bandas = {}
    n = 0
    for px in pixeles or ():
        try:
            r, g, b = px[0], px[1], px[2]
        except (TypeError, IndexError):
            continue
        n += 1
        h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
        peso = s * v
        if peso <= 0:
            continue
        banda = int(h * BANDAS_TONO) % BANDAS_TONO
        acc = bandas.setdefault(banda, [0.0, 0.0, 0.0, 0.0])
        acc[0] += r * peso
        acc[1] += g * peso
        acc[2] += b * peso
        acc[3] += peso
    if not bandas or n == 0:
        return None
    mejor = max(bandas.values(), key=lambda a: a[3])
    if mejor[3] / n < MIN_PESO:
        return None
    r, g, b = (mejor[i] / mejor[3] for i in range(3))
    return colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)


def _hex(h, s, v):
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    return "#{:02x}{:02x}{:02x}".format(round(r * 255), round(g * 255), round(b * 255))


def colores_fondo(pixeles):
    """Los dos colores del degradado diagonal `(arriba_izquierda, abajo_derecha)` en hex."""
    try:
        hsv = color_dominante(pixeles)
    except Exception:  # noqa: BLE001 - un fondo neutro antes que un fallo
        hsv = None
    if hsv is None:
        h, s = NEUTRO
    else:
        h, s = hsv[0], min(S_MAX, hsv[1])
    return _hex(h, s, V_ARRIBA), _hex(h, s, V_ABAJO)


# ------------------------------------------------------------------ cola

def proximas(r, n=CUANTAS_PROXIMAS):
    """Las `n` próximas canciones: `[{"grupo": "cola"|"contexto", "indice": int, "pista": dict}]`.

    «cola» = lo que la persona añadió (índice en `r.proximas`); «contexto» = lo que sigue de la lista que suena
    (índice absoluto en `r.secuencia`). El mismo orden que el panel «Cola»."""
    salida = []
    try:
        for i, p in enumerate(list(getattr(r, "proximas", None) or [])):
            if len(salida) >= n:
                return salida
            if isinstance(p, dict):
                salida.append({"grupo": "cola", "indice": i, "pista": p})
        pos = int(getattr(r, "pos", -1))
        siguientes = r.siguientes_de_contexto(n) if hasattr(r, "siguientes_de_contexto") else []
        for i, p in enumerate(list(siguientes or [])):
            if len(salida) >= n:
                break
            if isinstance(p, dict):
                salida.append({"grupo": "contexto", "indice": pos + 1 + i, "pista": p})
    except Exception:  # noqa: BLE001
        return salida[:n]
    return salida[:n]


def saltar_a(r, entrada):
    """Hace sonar la canción de `entrada` (de `proximas`). Comprueba que sigue en su sitio (la cola puede haber
    cambiado desde que se pintó) y, si se movió, la busca por identidad. Devuelve True si mandó la orden."""
    if not entrada or not isinstance(entrada, dict):
        return False
    pista = entrada.get("pista")
    grupo = entrada.get("grupo")
    try:
        i = int(entrada.get("indice", -1))
        if grupo == "cola":
            lista = list(getattr(r, "proximas", None) or [])
            if not (0 <= i < len(lista) and lista[i] is pista):
                i = next((k for k, p in enumerate(lista) if p is pista), -1)
            if i < 0:
                return False
            r.saltar_a_proxima(i)
            return True
        if grupo == "contexto":
            secuencia = list(getattr(r, "secuencia", None) or [])
            pos = int(getattr(r, "pos", -1))
            if not (pos < i < len(secuencia) and secuencia[i] is pista):
                i = next((k for k, p in enumerate(secuencia) if p is pista and k > pos), -1)
            if i < 0:
                return False
            r.saltar_a(i)
            return True
    except Exception:  # noqa: BLE001 - el widget nunca tumba la música
        return False
    return False


# ------------------------------------------------------------------ mascota

def baila(estado):
    return estado == "sonando"


def cuadro_mascota(estado, tic, n_cuadros):
    """Qué cuadro de la hoja se pinta: en pausa (o parado, o cargando) el primero; sonando, va pasando."""
    try:
        n = max(1, int(n_cuadros))
    except (TypeError, ValueError):
        n = 1
    if not baila(estado):
        return 0
    return int(tic) % n


def salto_mascota(estado, tic):
    """Cuántos píxeles sube la mascota en este tic (un saltito a ritmo); 0 si no suena."""
    if not baila(estado):
        return 0.0
    return abs(math.sin(int(tic) * math.pi / 2.0)) * 4.0


# ------------------------------------------------------------------ ventana

def posicion_valida(pos, zonas, ancho, alto):
    """`pos` (x, y) si la ventana de `ancho`×`alto` queda con al menos la mitad dentro de alguna de las `zonas`
    (x, y, w, h) de las pantallas; si no (se desconectó un monitor, valor raro), None."""
    try:
        x, y = int(pos[0]), int(pos[1])
    except (TypeError, ValueError, IndexError):
        return None
    for zx, zy, zw, zh in zonas or ():
        dentro_x = min(x + ancho, zx + zw) - max(x, zx)
        dentro_y = min(y + alto, zy + zh) - max(y, zy)
        if dentro_x >= ancho / 2 and dentro_y >= alto / 2:
            return x, y
    return None


def texto_corto(texto, tope=80):
    texto = " ".join(str(texto or "").split())
    return texto if len(texto) <= tope else texto[:tope - 1] + "…"
