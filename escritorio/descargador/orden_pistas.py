# -*- coding: utf-8 -*-
"""«Ordenar» del modo selección y de las listas: por título, artista, tempo, energía, fecha en que
se añadió o veces escuchada (mismos criterios en la app: app/lib/nucleo/orden_pistas.dart).

Ordenar lo elegido lo reacomoda en los MISMOS huecos que ocupaba: con «Todas» se ordena la lista
entera; con unas pocas, solo esas cambian de sitio entre sí."""

CRITERIOS = (("titulo", "Título (A-Z)", "asc"), ("artista", "Artista (A-Z)", "asc"),
             ("bpm", "Tempo (más lento primero)", "asc"), ("energia", "Energía (más calmada primero)", "asc"),
             ("agregada", "Añadida (más reciente primero)", "desc"),
             ("reproducciones", "Más escuchadas primero", "desc"))


def _clave(campo, r):
    from .generos import plano
    v = r.get(campo)
    if campo in ("titulo", "artista"):
        return (0, plano(v or ""))
    if v is None:
        return (1, 0)
    return (0, float(v))


def ordenar(pistas, rasgos, campo, sentido="asc"):
    """Las pistas ordenadas por `campo` (rasgos en el mismo orden que pistas). Lo que no se
    sabe (sin tempo medido…) va al final, conservando su orden."""
    pares = list(zip(pistas, rasgos))
    con = [x for x in pares if _clave(campo, x[1])[0] == 0]
    sin = [x for x in pares if _clave(campo, x[1])[0] == 1]
    con.sort(key=lambda x: _clave(campo, x[1])[1], reverse=sentido == "desc")
    return [p for p, _r in con + sin]


def ordenar_en_huecos(todas, elegidas_ids, ordenadas, ident):
    """La lista `todas` con las elegidas puestas en `ordenadas` dentro de los huecos que ocupaban."""
    huecos = [i for i, p in enumerate(todas) if ident(p) in elegidas_ids]
    salida = list(todas)
    for i, p in zip(huecos, ordenadas):
        salida[i] = p
    return salida


def sentido_de(campo):
    return next((s for c, _t, s in CRITERIOS if c == campo), "asc")


def ordenar_seleccion(col, todas, elegidas, campo, ident, agregadas=None):
    """`todas` con lo elegido ordenado por `campo` en sus huecos. `agregadas`: {clave: fecha} de
    cuándo entró cada una a ESTA lista (para «Añadida»); si no, la fecha general."""
    from .rasgos_biblioteca import rasgos_de_pistas
    rasgos = rasgos_de_pistas(col, elegidas)
    if agregadas:
        for r in rasgos:
            if r["clave"] in agregadas:
                r["agregada"] = agregadas[r["clave"]]
    ordenadas = ordenar(elegidas, rasgos, campo, sentido_de(campo))
    return ordenar_en_huecos(todas, {ident(p) for p in elegidas}, ordenadas, ident)
