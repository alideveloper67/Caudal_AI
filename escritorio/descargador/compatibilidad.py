# -*- coding: utf-8 -*-
"""Compatibilidad musical con un amigo (supabase/compatibilidad.sql): un porcentaje con su explicación
(artistas, canciones, géneros y energía en común). La lista mezclada de los dos es la «mezcla» de siempre
(chat.Chat.mezcla_con). Mismas cuentas y textos que la app (app/lib/nucleo/compatibilidad.dart).

La «huella musical» (energía media y géneros que más escuchas) se calcula en el equipo con lo que ya midió
el análisis de audio y se sube como mucho una vez cada 12 horas; nadie la lee directo: la base solo
devuelve lo que dos amigos tienen EN COMÚN.
"""

import threading
import time

CADA = 12 * 3600          # segundos entre subidas de la huella
NOMBRES_PARTE = {"artistas": "Artistas", "canciones": "Canciones", "generos": "Géneros", "energia": "Energía"}


def _entero(v):
    try:
        if isinstance(v, bool):
            return 0
        return int(round(float(v)))
    except (TypeError, ValueError):
        return 0


def compatibilidad_de(r):
    """Lo que devuelve compatibilidad_con, limpio: {permitido, motivo, porcentaje, nivel, partes [(clave,
    valor)], artistas_comunes, generos_comunes, canciones_comunes, canciones, energia_mia, energia_suya}."""
    if not isinstance(r, dict):
        r = {"permitido": False, "motivo": "no_disponible"}

    def textos(x):
        return [str(e) for e in (x if isinstance(x, list) else []) if str(e).strip()]
    e = r.get("energia") if isinstance(r.get("energia"), dict) else {}
    pct = r.get("porcentaje")
    return {
        "permitido": r.get("permitido") is True,
        "motivo": None if r.get("motivo") is None else str(r.get("motivo")),
        "porcentaje": max(0, min(100, _entero(pct))) if isinstance(pct, (int, float)) and not isinstance(pct, bool)
        else None,
        "nivel": None if r.get("nivel") is None else str(r.get("nivel")),
        "partes": [(str(p["clave"]), max(0, min(100, _entero(p.get("valor")))))
                   for p in (r.get("partes") if isinstance(r.get("partes"), list) else [])
                   if isinstance(p, dict) and p.get("clave") is not None],
        "artistas_comunes": textos(r.get("artistas_comunes"))[:5],
        "generos_comunes": textos(r.get("generos_comunes")),
        "canciones_comunes": _entero(r.get("canciones_comunes")),
        "canciones": [dict(c) for c in (r.get("canciones") if isinstance(r.get("canciones"), list) else [])
                      if isinstance(c, dict)][:5],
        "energia_mia": _entero(e["mia"]) if isinstance(e.get("mia"), (int, float)) else None,
        "energia_suya": _entero(e["suya"]) if isinstance(e.get("suya"), (int, float)) else None,
    }


def frase(c, nombre):
    """La frase grande según el nivel."""
    return {
        "almas": "¡Almas gemelas musicales!",
        "muy": "Muy compatibles: tienen mucho en común.",
        "bien": "Se entienden bien: comparten bastante.",
        "distintos": "Gustos distintos: mucho por descubrir juntos.",
        "opuestos": f"Polos opuestos: {nombre} puede abrirte un mundo nuevo.",
    }.get(c.get("nivel"), "Aún no hay suficiente música de los dos para comparar.")


def explicacion_motivo(motivo, nombre):
    """Por qué no se puede comparar, sin jerga."""
    return {
        "solo_amigos": f"La compatibilidad solo se ve entre amigos. Agrega a {nombre} para conocerla.",
        "ocultas": f"{nombre} prefiere no mostrar lo que escucha, así que no se puede comparar.",
    }.get(motivo, f"Ahora no se puede comparar con {nombre}.")


def _energia_texto(c, nombre):
    a, b = c.get("energia_mia"), c.get("energia_suya")
    if a is None or b is None:
        return ""
    d = a - b
    if abs(d) <= 10:
        return "Su música tiene una energía parecida."
    return (f"Tu música es más movida que la de {nombre}." if d > 0
            else f"La música de {nombre} es más movida que la tuya.")


def razones(c, nombre):
    """Las razones, una por línea, con lo que de verdad tienen en común."""
    r = []
    for clave, _valor in c.get("partes") or []:
        if clave == "artistas":
            a = c.get("artistas_comunes") or []
            r.append(f"Escuchan a los mismos artistas: {', '.join(a[:3])}." if a
                     else "Todavía no escuchan a los mismos artistas.")
        elif clave == "canciones":
            n = c.get("canciones_comunes") or 0
            r.append("Aún no tienen canciones en común." if n == 0 else
                     "Tienen una canción en común." if n == 1 else f"Tienen {n} canciones en común.")
        elif clave == "generos":
            g = c.get("generos_comunes") or []
            r.append(f"Les gusta lo mismo: {', '.join(g)}." if g else "Les gustan géneros distintos.")
        elif clave == "energia":
            r.append(_energia_texto(c, nombre))
    return r


def huella_de_rasgos(rasgos):
    """La huella musical de tu biblioteca (rasgos de rasgos_biblioteca): {energia: 0..100 o None, generos: [≤5]}.

    - Energía: la media de la energía medida por el análisis, pesando cada canción por cuántas veces la
      escuchaste (+1, y +2 si te gusta). Con menos de 3 canciones medidas, None (no se inventa).
    - Géneros: los que más pesan con la misma cuenta, con al menos 2 canciones cada uno; hasta 5."""
    suma = pesos = 0.0
    medidas = 0
    peso_genero, cuantas = {}, {}
    for r in rasgos or ():
        n = r.get("reproducciones")
        n = max(0.0, float(n)) if isinstance(n, (int, float)) and not isinstance(n, bool) else 0.0
        peso = 1.0 + n + (2 if r.get("me_gusta") is True else 0)
        e = r.get("energia")
        if isinstance(e, (int, float)) and not isinstance(e, bool) and 0 <= e <= 1:
            suma += e * peso
            pesos += peso
            medidas += 1
        g = str(r.get("genero") or "").strip()
        if g:
            peso_genero[g] = peso_genero.get(g, 0.0) + peso
            cuantas[g] = cuantas.get(g, 0) + 1
    generos = sorted((g for g in peso_genero if cuantas[g] >= 2), key=lambda g: (-peso_genero[g], g))
    energia = None
    if medidas >= 3 and pesos > 0:
        energia = max(0, min(100, int(_redondear(suma / pesos * 100))))
    return {"energia": energia, "generos": generos[:5]}


def _redondear(x):
    """Como `round()` de Dart (la mitad se aleja del cero), para que salga lo mismo en los dos."""
    return int(x + 0.5) if x >= 0 else -int(-x + 0.5)


class ApiCompatibilidad:
    def __init__(self, sesion):
        self.sesion = sesion

    def con(self, otro):
        return compatibilidad_de(self.sesion.pedir("POST", "rpc/compatibilidad_con", json={"p_otro": otro}))

    def poner_huella(self, huella):
        r = self.sesion.pedir("POST", "rpc/poner_huella_musical",
                              json={"p_energia": huella.get("energia"), "p_generos": list(huella.get("generos") or [])})
        return r is True


def _biblioteca(col):
    """La biblioteca leída desde un hilo: con una copia de lectura de la colección (la conexión de la
    ventana no se puede usar desde otro hilo), como hace el buscador."""
    from .rasgos_biblioteca import biblioteca
    copiar = getattr(col, "copia_de_lectura", None)
    if copiar is None or str(getattr(col, "archivo", "")) == ":memory:":
        return biblioteca(col)
    with copiar() as c:
        return biblioteca(c)


_ultima = {}            # {usuario: segundos} de la última huella subida (en este proceso)
_cerrojo = threading.Lock()


def actualizar_huella(sesion, col, ahora=None, forzar=False):
    """Sube tu huella como mucho una vez cada CADA. Solo hace red y lee la colección: se llama desde un hilo.
    Devuelve True si se subió (sin red o con una base vieja, False y se intenta más tarde)."""
    if sesion is None or col is None or not getattr(sesion, "access", ""):
        return False
    t = time.time() if ahora is None else ahora
    quien = str(getattr(sesion, "user_id", "") or "")
    with _cerrojo:
        if not forzar and quien in _ultima and t - _ultima[quien] < CADA:
            return False
        _ultima[quien] = t          # se marca ya: dos llamadas seguidas no suben dos veces
    try:
        huella = huella_de_rasgos([r for _p, r in _biblioteca(col)])
        ok = ApiCompatibilidad(sesion).poner_huella(huella)
    except Exception:  # noqa: BLE001 - sin red o sin compatibilidad.sql
        ok = False
    if not ok:
        with _cerrojo:
            _ultima.pop(quien, None)
    return ok
