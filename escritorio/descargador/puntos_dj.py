# -*- coding: utf-8 -*-
"""Los 8 puntos rápidos (pads / hot cues) de cada canción, compartidos entre la PC y el teléfono.

Formato común de los dos (reglas de la tanda): «puntos_dj» = {clave_de_la_canción: [s0..s7]}, cada uno en segundos
(float) o None. La clave es la misma con la que la colección identifica la canción.

Dónde se guarda:

* en la colección, estado «puntos_dj» (el mapa tal cual: es lo que se lee al cargar una canción en un plato);
* y cada canción, además, como un «guardado» de tipo «puntos_dj» (id = clave, datos = {"puntos": [s0..s7]}): la
  sincronización de siempre sube y baja los guardados, así que los puntos marcados en la PC aparecen en el teléfono
  y al revés (hace falta el SQL `supabase/puntos_dj.sql`, que añade el tipo a la tabla de la nube).

Al leer manda lo que llegó por la sincronización (es lo más nuevo); si la nube aún no tiene una canción, se
queda lo de este equipo y se vuelve a anotar para subir.

Los puntos de antes (estado «platos_cues», {"hot": {"0": s}}) se leen si la canción todavía no tiene puntos nuevos.
"""

CLAVE = "puntos_dj"
TIPO = "puntos_dj"
CUANTOS = 8
MAXIMO = 2000            # canciones con puntos que se recuerdan en el mapa local


def normalizar(lista):
    """Cualquier cosa → lista de 8 floats (redondeados a 0,1 ms) o None."""
    salida = [None] * CUANTOS
    if isinstance(lista, dict):            # {"0": 12.3} (formato viejo de los hot cues)
        lista = [lista.get(str(i), lista.get(i)) for i in range(CUANTOS)]
    if not isinstance(lista, (list, tuple)):
        return salida
    for i, v in enumerate(list(lista)[:CUANTOS]):
        try:
            f = float(v)
        except (TypeError, ValueError):
            continue
        if f == f and 0.0 <= f < 24 * 3600:     # descarta NaN y valores absurdos
            salida[i] = round(f, 4)
    return salida


def vacia(lista):
    return all(v is None for v in lista)


def _mapa(col):
    try:
        m = col.estado(CLAVE, None)
    except Exception:  # noqa: BLE001
        return {}
    return dict(m) if isinstance(m, dict) else {}


def _de_la_nube(col, clave):
    """Lo que trajo la sincronización para esa canción (None si no hay)."""
    try:
        for g in col.guardados(TIPO):
            if str(g.get("id")) == clave:
                return normalizar(g.get("puntos"))
    except Exception:  # noqa: BLE001 - colección sin guardados (pruebas)
        return None
    return None


def leer(col, clave):
    """Los 8 puntos de la canción (lista de float o None)."""
    clave = str(clave or "")
    if col is None or not clave:
        return [None] * CUANTOS
    local = _mapa(col).get(clave)
    nube = _de_la_nube(col, clave)
    if nube is not None:
        if local is None or normalizar(local) != nube:
            _poner_local(col, clave, nube)
        return nube
    if local is not None:
        puntos = normalizar(local)
        if not vacia(puntos):
            _anotar_nube(col, clave, puntos)       # aún no está en la nube: se vuelve a mandar
        return puntos
    viejo = (col.estado("platos_cues", None) or {}).get(clave) if hasattr(col, "estado") else None
    if isinstance(viejo, dict) and viejo.get("hot"):
        return normalizar(viejo["hot"])
    return [None] * CUANTOS


def todos(col):
    """El mapa entero {clave: [s0..s7]} (lo local con lo que llegó de la nube encima)."""
    m = {k: normalizar(v) for k, v in _mapa(col).items()}
    try:
        for g in col.guardados(TIPO):
            if g.get("id"):
                m[str(g["id"])] = normalizar(g.get("puntos"))
    except Exception:  # noqa: BLE001
        pass
    return {k: v for k, v in m.items() if not vacia(v)}


def _poner_local(col, clave, puntos):
    m = _mapa(col)
    m.pop(clave, None)
    if not vacia(puntos):
        m[clave] = puntos                  # al final: el más reciente
    while len(m) > MAXIMO:
        m.pop(next(iter(m)))
    col.guardar_estado(CLAVE, m)


def _anotar_nube(col, clave, puntos):
    try:
        if vacia(puntos):
            col.olvidar(TIPO, clave)
            return
        fila = {"tipo": TIPO, "id": clave, "puntos": puntos}
        # el teléfono guarda además el color de cada pad («colores»): la PC no los usa, pero los conserva
        for g in col.guardados(TIPO):
            if str(g.get("id")) == clave and isinstance(g.get("colores"), list):
                fila["colores"] = g["colores"]
                break
        col.guardar(fila)
    except Exception:  # noqa: BLE001 - colección sin guardados (pruebas)
        pass


def guardar(col, clave, puntos):
    """Guarda los 8 puntos de la canción aquí y para la nube."""
    clave = str(clave or "")
    if col is None or not clave:
        return
    puntos = normalizar(puntos)
    _poner_local(col, clave, puntos)
    _anotar_nube(col, clave, puntos)


def de_hot(hot):
    """{índice: segundos} (lo que usa el plato) → lista de 8."""
    return normalizar({str(i): s for i, s in (hot or {}).items()})


def a_hot(puntos):
    return {i: float(s) for i, s in enumerate(normalizar(puntos)) if s is not None}
