# -*- coding: utf-8 -*-
"""Listas inteligentes: reglas que se actualizan solas («BPM entre 120 y 128, sin escuchar en 30
días, que me gusten»). Mismas reglas y mismos nombres en la app (app/lib/nucleo/listas_inteligentes.dart).

Una lista es un dict:
    {"id": uuid, "nombre", "modo": "todas"|"alguna", "reglas": [{"campo", "op", "valor"}],
     "orden": {"campo", "sentido": "asc"|"desc"}, "limite": 0 (sin límite), "creada", "editada"}

Las listas se guardan en esta PC (estado «listas_inteligentes» de la colección). No viajan a la
nube: la tabla `guardados` de la nube solo acepta álbum, lista y artista (supabase/esquema.sql); para
sincronizarlas haría falta sumar 'lista_inteligente' a ese check y anotar «guardado_poner».
"""

import time
import uuid as _uuid

CLAVE_ESTADO = "listas_inteligentes"
DIA = 86400

# campo -> (texto, tipo). Tipos: bool, texto, opcion, numero, dias
CAMPOS = {
    "me_gusta": ("Me gusta", "bool"),
    "descargada": ("Descargada", "bool"),
    "artista": ("Artista", "texto"),
    "titulo": ("Título", "texto"),
    "genero": ("Género", "opcion"),
    "animo": ("Ánimo", "opcion"),
    "bpm": ("Tempo (BPM)", "numero"),
    "tonalidad": ("Tonalidad (Camelot)", "texto"),
    "energia": ("Energía (%)", "numero"),
    "reproducciones": ("Veces escuchada", "numero"),
    "ultima_escucha": ("Última escucha", "dias"),
    "agregada": ("Añadida", "dias"),
    "duracion": ("Duración (min)", "numero"),
    "fuente": ("De dónde viene", "opcion"),
}
ORDEN_CAMPOS = ("me_gusta", "descargada", "artista", "titulo", "genero", "animo", "bpm", "tonalidad",
                "energia", "reproducciones", "ultima_escucha", "agregada", "duracion", "fuente")

# tipo -> [(op, texto)]
OPERADORES = {
    "bool": [("es", "es"), ("no_es", "no es")],
    "texto": [("contiene", "contiene"), ("no_contiene", "no contiene"), ("es", "es"), ("no_es", "no es")],
    "opcion": [("es", "es"), ("no_es", "no es")],
    "numero": [("entre", "entre"), ("mayor", "más de"), ("menor", "menos de")],
    "dias": [("hace_mas", "hace más de (días)"), ("hace_menos", "en los últimos (días)"), ("nunca", "nunca")],
}

ANIMOS = (("triste", "Triste"), ("fiesta", "Fiesta"), ("romantica", "Romántica"), ("", "Sin ánimo claro"))

ORDENES = (("agregada", "Añadida"), ("titulo", "Título"), ("artista", "Artista"), ("bpm", "Tempo (BPM)"),
           ("energia", "Energía"), ("reproducciones", "Veces escuchada"), ("ultima_escucha", "Última escucha"),
           ("duracion", "Duración"), ("azar", "Al azar"))


def opciones_de(campo):
    """[(valor, texto)] de un campo de tipo opción."""
    if campo == "genero":
        from .generos import GENEROS
        nombres = {"urbano": "Urbano / reguetón", "hiphop": "Hip hop / rap", "electronica": "Electrónica",
                   "folclore": "Folclore", "clasica": "Clásica / jazz", "kpop": "K-pop", "regional": "Regional mexicano"}
        return [(g, nombres.get(g, g.capitalize())) for g in GENEROS]
    if campo == "animo":
        return list(ANIMOS)
    if campo == "fuente":
        from .rasgos_biblioteca import FUENTES
        return list(FUENTES)
    return []


def nueva(nombre="Lista inteligente"):
    ahora = time.time()
    return {"id": str(_uuid.uuid4()), "nombre": nombre, "modo": "todas",
            "reglas": [{"campo": "me_gusta", "op": "es", "valor": True}],
            "orden": {"campo": "agregada", "sentido": "desc"}, "limite": 0,
            "creada": ahora, "editada": ahora}


# ================================================================ reglas

def _bajo(t):
    from .generos import plano
    return plano(t).strip()


def _rango(valor):
    """(mín, máx) de un valor «entre»: [a, b] o «a-b»."""
    if isinstance(valor, (list, tuple)) and len(valor) == 2:
        a, b = valor
    elif isinstance(valor, str) and "-" in valor:
        a, b = valor.split("-", 1)
    else:
        a = b = valor
    a, b = float(a), float(b)
    return (a, b) if a <= b else (b, a)


def _numero_de(campo, r):
    v = r.get(campo)
    if v is None:
        return None
    if campo == "energia":
        return float(v) * 100.0               # se escribe en %, se guarda de 0 a 1
    if campo == "duracion":
        return float(v) / 60.0                # se escribe en minutos
    return float(v)


def regla_valida(regla):
    campo, op = regla.get("campo"), regla.get("op")
    if campo not in CAMPOS:
        return False
    tipo = CAMPOS[campo][1]
    if op not in dict(OPERADORES[tipo]):
        return False
    v = regla.get("valor")
    try:
        if tipo == "numero":
            _rango(v) if op == "entre" else float(v)
        elif tipo == "dias" and op != "nunca":
            float(v)
    except (TypeError, ValueError):
        return False
    return True


def cumple(regla, r, ahora=None):
    """¿La canción con rasgos `r` cumple la regla? Lo que no se sabe (sin tempo medido, sin
    género…) no cumple una regla positiva y sí una negativa («no es», «no contiene»)."""
    if not regla_valida(regla):
        return True                             # una regla a medio escribir no filtra nada
    ahora = ahora or time.time()
    campo, op, v = regla["campo"], regla["op"], regla.get("valor")
    tipo = CAMPOS[campo][1]
    if tipo == "bool":
        quiero = v not in (False, 0, "0", "no", "false", None)
        actual = bool(r.get(campo))
        return actual == quiero if op == "es" else actual != quiero
    if tipo in ("texto", "opcion"):
        actual = _bajo(r.get(campo) or "")
        buscado = _bajo(v if v is not None else "")
        if op == "contiene":
            return bool(buscado) and buscado in actual
        if op == "no_contiene":
            return not buscado or buscado not in actual
        if op == "es":
            return actual == buscado
        return actual != buscado
    if tipo == "numero":
        x = _numero_de(campo, r)
        if x is None:
            return False
        if op == "entre":
            a, b = _rango(v)
            return a <= x <= b
        if op == "mayor":
            return x > float(v)
        return x < float(v)
    # días
    fecha = r.get(campo)
    if op == "nunca":
        return not fecha
    dias = float(v)
    if op == "hace_mas":
        return not fecha or (ahora - fecha) > dias * DIA
    return bool(fecha) and (ahora - fecha) <= dias * DIA


def coincide(definicion, r, ahora=None):
    reglas = [x for x in (definicion.get("reglas") or []) if regla_valida(x)]
    if not reglas:
        return True
    resultados = (cumple(x, r, ahora) for x in reglas)
    return any(resultados) if definicion.get("modo") == "alguna" else all(resultados)


def _clave_orden(campo, r):
    v = r.get(campo)
    if campo in ("titulo", "artista"):
        return (0, _bajo(v or ""))
    if v is None:
        return (1, 0)                            # lo que no se sabe, al final
    return (0, float(v))


def ordenar(pares, campo="agregada", sentido="desc", semilla=None):
    """Ordena [(pista, rasgos)]. Lo desconocido (sin tempo, sin escuchas) va siempre al final."""
    if campo == "azar":
        import random
        # el orden al azar cambia cada día (antes la semilla era solo el id de la lista: el mismo orden
        # para siempre); el mismo día se mantiene, para que no se reordene mientras la escuchas
        dia = time.strftime("%Y%m%d")
        rng = random.Random(dia if semilla is None else f"{semilla}|{dia}")
        pares = list(pares)
        rng.shuffle(pares)
        return pares
    conocidos = [x for x in pares if _clave_orden(campo, x[1])[0] == 0]
    sin_dato = [x for x in pares if _clave_orden(campo, x[1])[0] == 1]
    conocidos.sort(key=lambda x: _clave_orden(campo, x[1])[1], reverse=sentido == "desc")
    return conocidos + sin_dato


def evaluar(definicion, pares, ahora=None):
    """Las canciones de la lista, ya ordenadas y cortadas: [(pista, rasgos)]."""
    ahora = ahora or time.time()
    dentro = [x for x in pares if coincide(definicion, x[1], ahora)]
    orden = definicion.get("orden") or {}
    dentro = ordenar(dentro, orden.get("campo") or "agregada", orden.get("sentido") or "desc",
                     semilla=definicion.get("id"))
    limite = int(definicion.get("limite") or 0)
    return dentro[:limite] if limite > 0 else dentro


def contar(definicion, pares, ahora=None):
    """Cuántas entran (sin límite): lo que se enseña mientras se escriben las reglas."""
    ahora = ahora or time.time()
    return sum(1 for x in pares if coincide(definicion, x[1], ahora))


def describir(definicion):
    """Las reglas en una frase corta («Me gusta es sí · Tempo entre 120 y 128»)."""
    partes = []
    for x in definicion.get("reglas") or []:
        if not regla_valida(x):
            continue
        texto, tipo = CAMPOS[x["campo"]]
        op = dict(OPERADORES[tipo])[x["op"]]
        v = x.get("valor")
        if tipo == "bool":
            partes.append(f"{texto}: {'sí' if v not in (False, 0, None) else 'no'}" if x["op"] == "es"
                          else f"{texto}: {'no' if v not in (False, 0, None) else 'sí'}")
            continue
        if tipo == "opcion":
            v = dict(opciones_de(x["campo"])).get(v, v)
        if tipo == "numero" and x["op"] == "entre":
            a, b = _rango(v)
            partes.append(f"{texto} entre {_n(a)} y {_n(b)}")
            continue
        if tipo == "dias":
            if x["op"] == "nunca":
                partes.append(f"{texto}: nunca")
            elif x["op"] == "hace_mas":
                partes.append(f"{texto} hace más de {_n(v)} días")
            else:
                partes.append(f"{texto} en los últimos {_n(v)} días")
            continue
        partes.append(f"{texto} {op} {_n(v) if tipo == 'numero' else v}")
    union = " · " if definicion.get("modo") != "alguna" else " o "
    return union.join(partes) or "Todas tus canciones"


def _n(v):
    try:
        f = float(v)
    except (TypeError, ValueError):
        return str(v)
    return str(int(f)) if f == int(f) else f"{f:g}"


# ================================================================ guardar (en esta PC)

# Desde el 02/12/2026 viven en la tabla «guardados» (tipo «lista_inteligente»), que se sincroniza con la
# cuenta: la lista creada en la PC aparece en el teléfono y al revés. Las que había solo en esta PC (en el
# estado CLAVE_ESTADO) se pasan solas la primera vez.
TIPO_GUARDADO = "lista_inteligente"


def _migrar(col):
    viejas = col.estado(CLAVE_ESTADO, None)
    if not viejas:
        return
    for d in viejas:
        if isinstance(d, dict) and d.get("id") and not col.guardado(TIPO_GUARDADO, d["id"]):
            col.guardar(dict(d, tipo=TIPO_GUARDADO))
    col.guardar_estado(CLAVE_ESTADO, [])


def _limpia(d):
    return {k: v for k, v in d.items() if k != "tipo"}


def todas(col):
    _migrar(col)
    datos = col.guardados(TIPO_GUARDADO)
    salida = [_limpia(d) for d in datos if isinstance(d, dict) and d.get("id")]
    return sorted(salida, key=lambda d: d.get("creada") or d.get("editada") or 0)


def una(col, ident):
    return next((d for d in todas(col) if d["id"] == ident), None)


def guardar(col, definicion):
    if not (definicion.get("nombre") or "").strip():
        raise ValueError("La lista necesita un nombre.")
    definicion = dict(_limpia(definicion), nombre=definicion["nombre"].strip(), editada=time.time())
    definicion.setdefault("creada", definicion["editada"])
    col.guardar(dict(definicion, tipo=TIPO_GUARDADO))
    return definicion


def borrar(col, ident):
    col.olvidar(TIPO_GUARDADO, ident)


def pistas_de(col, definicion, ahora=None):
    """Las canciones de una lista inteligente, ahora mismo."""
    from .rasgos_biblioteca import biblioteca
    return [p for p, _r in evaluar(definicion, biblioteca(col, ahora), ahora)]


def ejemplos():
    """Plantillas para empezar."""
    return [
        ("Para entrenar", "todas", [{"campo": "bpm", "op": "entre", "valor": [120, 128]},
                                    {"campo": "ultima_escucha", "op": "hace_mas", "valor": 30},
                                    {"campo": "me_gusta", "op": "es", "valor": True}]),
        ("Olvidadas que te gustan", "todas", [{"campo": "me_gusta", "op": "es", "valor": True},
                                              {"campo": "ultima_escucha", "op": "hace_mas", "valor": 90}]),
        ("Nunca escuchadas", "todas", [{"campo": "reproducciones", "op": "menor", "valor": 1}]),
        ("Calmadas en tu equipo", "todas", [{"campo": "descargada", "op": "es", "valor": True},
                                            {"campo": "energia", "op": "menor", "valor": 40}]),
    ]
