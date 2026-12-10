# -*- coding: utf-8 -*-
"""Avisos sociales en el escritorio (mensajes, solicitudes, me gusta a tu perfil, reacciones a tu nota,
canciones en tu mural, grupos y menciones, resumen semanal), como notificaciones de Windows mientras
Caudal está abierta o en la bandeja.

Usa lo mismo que el teléfono (supabase/notificaciones_v2.sql): este equipo registra su propio token de
dispositivo y pregunta `novedades_dispositivo_v2` cada poco. Aquí vive la parte sin ventana (qué hay de
nuevo, una sola vez por evento, agrupado, y los textos, iguales a FuenteSondeo.kt); la bandeja la pone
ui/notificaciones_ui.py.

Todo se guarda en notificaciones.json (carpeta de datos): el token, los interruptores, los cursores del
servidor y lo ya avisado."""

import json
import uuid

from .config import carpeta_datos
from .nube import ErrorNube, SinConexion

TIPOS = {
    "mensajes": "Mensajes",
    "amigos": "Solicitudes de amistad",
    "likes": "Me gusta a tu perfil",
    "reacciones": "Me gusta a tu nota e historias",
    "mural": "Canciones en tu mural",
    "grupos": "Grupos",
    "resumen": "Resumen semanal",
}
TOPE_RECUERDOS = 200
# lo que es del equipo (no de la cuenta): se queda al cambiar de cuenta
CONSERVAR = ("token", "tipos", "activos", "bandeja_al_cerrar", "arranque_ahora_no", "arranque_hasta", "aperturas")


def _archivo():
    return carpeta_datos() / "notificaciones.json"


def leer_estado():
    try:
        d = json.loads(_archivo().read_text(encoding="utf-8"))
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def guardar_estado(estado):
    try:
        _archivo().write_text(json.dumps(estado, ensure_ascii=False), encoding="utf-8")
    except OSError:
        pass


def token(estado):
    """El token de este equipo (se crea una vez)."""
    t = str(estado.get("token") or "")
    if len(t) != 36:
        t = str(uuid.uuid4())
        estado["token"] = t
    return t


def activo(estado, tipo):
    """¿Avisa este tipo? Todo encendido por defecto; «activos» = False lo apaga todo."""
    if estado.get("activos") is False:
        return False
    return bool((estado.get("tipos") or {}).get(tipo, True))


def olvidar_cuenta(estado, user_id):
    """Cambió la cuenta: se olvida lo avisado de la anterior (el token y los interruptores se quedan)."""
    if estado.get("cuenta") == user_id:
        return estado
    nuevo = {k: estado[k] for k in CONSERVAR if k in estado}
    nuevo["cuenta"] = user_id
    return nuevo


# ---------------------------------------------------------------- textos (los mismos que en Android)

def juntar(nombres, total):
    v = list(nombres)[:2]
    resto = total - len(v)
    if resto > 0:
        return ", ".join(v) + f" y {resto} más"
    if len(v) == 2:
        return f"{v[0]} y {v[1]}"
    return v[0] if v else ""


def texto_likes(nombres, total):
    if total <= 1:
        return f"A {nombres[0]} le gustó tu perfil", "Toca para ver tu perfil"
    if total == 2 and len(nombres) >= 2:
        return f"A {nombres[0]} y {nombres[1]} les gustó tu perfil", "Toca para ver tu perfil"
    return f"{total} personas le dieron me gusta a tu perfil", juntar(nombres, total)


def texto_reacciones(lista):
    # las notas ya no se reaccionan con emojis: cada reacción (vieja o nueva) es un «me gusta»
    if len(lista) == 1:
        return f"A {lista[0][0]} le gustó tu nota", "Toca para verla"
    return f"A {len(lista)} personas les gustó tu nota", juntar([n for n, _e in lista], len(lista))


def texto_likes_historia(nombres):
    if len(nombres) == 1:
        return f"A {nombres[0]} le gustó tu historia", "Toca para ver tu perfil"
    return f"A {len(nombres)} personas les gustó tu historia", juntar(nombres, len(nombres))


def texto_mural(entradas):
    if len(entradas) == 1:
        x = entradas[0]
        titulo = (f"{_nombre(x)} te dedicó una canción por tu cumple 🎂" if x.get("de_cumple")
                  else f"{_nombre(x)} te dejó una canción en tu mural")
        partes = [f"♪ {x['titulo']}" if x.get("titulo") else "", x.get("mensaje") or ""]
        return titulo, " — ".join(p for p in partes if p) or "Toca para escucharla"
    nombres = list(dict.fromkeys(_nombre(x) for x in entradas))
    return f"{len(entradas)} canciones nuevas en tu mural", "De " + juntar(nombres, len(nombres))


def texto_resumen(visitas, escuchas, reacciones):
    partes = []
    if visitas > 0:
        partes.append("1 persona vio tu perfil" if visitas == 1 else f"{visitas} personas vieron tu perfil")
    if escuchas > 0:
        partes.append("1 escuchó tu música" if escuchas == 1 else f"{escuchas} escucharon tu música")
    if reacciones > 0:
        partes.append("a 1 le gustó tu nota" if reacciones == 1 else f"a {reacciones} les gustó tu nota")
    return ("Esta semana " + ", ".join(partes)) if partes else None


def _nombre(o):
    return str(o.get("nombre") or o.get("usuario") or "Alguien")


def _int(v, defecto=0):
    try:
        return int(v)
    except (TypeError, ValueError):
        return defecto


# ---------------------------------------------------------------- lo nuevo

def armar(respuesta, estado):
    """De la respuesta del servidor a la lista de avisos NUEVOS: [{tipo, titulo, texto, destino}].
    Actualiza `estado` (lo avisado y los cursores). `destino` es la página de Caudal que abre."""
    avisos = []
    r = respuesta if isinstance(respuesta, dict) else {}

    # solicitudes: una por id
    avisadas = set(estado.get("solicitudes") or [])
    for s in r.get("solicitudes") or []:
        i = _int(s.get("id"))
        if i <= 0 or i in avisadas:
            continue
        avisadas.add(i)
        avisos.append({"tipo": "amigos", "titulo": "Nueva solicitud de amistad",
                       "texto": f"{_nombre(s)} quiere ser tu amigo en Caudal", "destino": {"pagina": "amigos"}})
    estado["solicitudes"] = sorted(avisadas)[-50:]

    # mensajes: una por chat, si hay alguno más nuevo que el último avisado
    chats = dict(estado.get("chats") or {})
    for m in r.get("mensajes") or []:
        chat, ultimo = str(m.get("chat") or ""), _int(m.get("ultimo"))
        if not chat or ultimo <= _int(chats.get(chat)):
            continue
        chats[chat] = ultimo
        cuantos, t = _int(m.get("cuantos"), 1), str(m.get("texto") or "")
        avisos.append({"tipo": "mensajes", "titulo": _nombre(m), "chat": chat,
                       "texto": f"{t} (+{cuantos - 1} más)" if cuantos > 1 else t,
                       "destino": {"pagina": "mensajes", "chat": chat, "usuario": str(m.get("usuario") or ""),
                                   "nombre": _nombre(m)}})
    estado["chats"] = dict(list(chats.items())[-TOPE_RECUERDOS:])

    # me gusta: una vez por persona
    vistos = list(estado.get("likes") or [])
    crudos = [x for x in r.get("likes") or [] if isinstance(x, dict)]
    nuevos = [x for x in crudos if str(x.get("usuario")) not in vistos]
    if nuevos:
        vistos += [str(x.get("usuario")) for x in nuevos]
        total = len(nuevos) + max(0, _int(r.get("likes_total")) - len(crudos))
        titulo, texto = texto_likes([_nombre(x) for x in nuevos], total)
        avisos.append({"tipo": "likes", "titulo": titulo, "texto": texto, "destino": {"pagina": "perfil"}})
    estado["likes"] = vistos[-TOPE_RECUERDOS:]

    # reacciones a mi nota: una vez por persona y nota
    reac_vistas = list(estado.get("reacciones") or [])
    reac = []
    for x in r.get("reacciones") or []:
        clave = f"{x.get('nota')}:{x.get('usuario')}"
        if clave in reac_vistas:
            continue
        reac_vistas.append(clave)
        reac.append((_nombre(x), str(x.get("emoji") or "")))
    if reac:
        titulo, texto = texto_reacciones(reac)
        avisos.append({"tipo": "reacciones", "titulo": titulo, "texto": texto, "destino": {"pagina": "perfil"}})
    estado["reacciones"] = reac_vistas[-TOPE_RECUERDOS:]

    # me gusta a mis historias (novedades_dispositivo_v3): una vez por persona e historia
    lh_vistos = list(estado.get("likes_historias") or [])
    lh = []
    for x in r.get("likes_historias") or []:
        if not isinstance(x, dict):
            continue
        clave = f"{x.get('historia')}:{x.get('usuario')}"
        if clave in lh_vistos:
            continue
        lh_vistos.append(clave)
        lh.append(_nombre(x))
    if lh:
        titulo, texto = texto_likes_historia(lh)
        avisos.append({"tipo": "reacciones", "titulo": titulo, "texto": texto, "destino": {"pagina": "perfil"}})
    estado["likes_historias"] = lh_vistos[-TOPE_RECUERDOS:]

    # mural: el cursor del servidor ya evita repetir
    mural = [x for x in r.get("mural") or [] if isinstance(x, dict)]
    if mural:
        titulo, texto = texto_mural(mural)
        avisos.append({"tipo": "mural", "titulo": titulo, "texto": texto, "destino": {"pagina": "perfil"}})

    # grupos: uno por grupo; la mención nueva se nota
    grupos = dict(estado.get("grupos") or {})
    menciones = dict(estado.get("menciones") or {})
    ahora = set()
    for g in r.get("grupos") or []:
        gid = str(g.get("grupo") or "")
        if not gid:
            continue
        ahora.add(gid)
        ultimo, n_menc = _int(g.get("ultimo")), _int(g.get("menciones"))
        mencion_nueva = n_menc > _int(menciones.get(gid))
        menciones[gid] = n_menc
        if ultimo <= _int(grupos.get(gid)):
            continue
        grupos[gid] = ultimo
        cuantos = _int(g.get("cuantos"), 1)
        linea = f"{g.get('autor') or 'Alguien'}: {g.get('texto') or ''}" + (f" (+{cuantos - 1} más)" if cuantos > 1 else "")
        nombre = str(g.get("nombre") or "Tu grupo")
        avisos.append({"tipo": "grupos", "mencion": mencion_nueva, "grupo": gid,
                       "titulo": f"Te mencionaron en {nombre}" if mencion_nueva else nombre,
                       "texto": linea, "destino": {"pagina": "grupos", "grupo": gid, "nombre": nombre}})
    estado["grupos"] = dict(list(grupos.items())[-TOPE_RECUERDOS:])
    estado["menciones"] = {k: v for k, v in menciones.items() if k in ahora}

    # resumen semanal (el servidor lo manda una vez por semana)
    s = r.get("resumen")
    if isinstance(s, dict):
        t = texto_resumen(_int(s.get("visitas")), _int(s.get("escuchas")), _int(s.get("reacciones")))
        if t:
            avisos.append({"tipo": "resumen", "titulo": "Tu semana en Caudal", "texto": t,
                           "destino": {"pagina": "perfil"}})

    if isinstance(r.get("cursores"), dict):
        estado["cursores"] = r["cursores"]
    return [a for a in avisos if activo(estado, a["tipo"])]


def registrar(sesion, estado):
    """Da de alta el token de este equipo en la cuenta (una vez por cuenta)."""
    if estado.get("registrado") == sesion.user_id:
        return
    sesion.rpc("registrar_dispositivo_aviso", p_token=token(estado))
    estado["registrado"] = sesion.user_id


def revisar(sesion):
    """Pregunta lo nuevo (en un hilo: hace red). Devuelve los avisos que hay que enseñar."""
    estado = olvidar_cuenta(leer_estado(), sesion.user_id)
    if estado.get("activos") is False:
        guardar_estado(estado)
        return []
    registrar(sesion, estado)
    # v3 = v2 + me gusta a mis historias (likes_respuestas.sql); si el servidor aún no la tiene, la v2
    try:
        r = sesion.rpc("novedades_dispositivo_v3", p_token=token(estado), p_desde=estado.get("cursores") or {})
    except SinConexion:
        raise
    except ErrorNube:
        r = sesion.rpc("novedades_dispositivo_v2", p_token=token(estado), p_desde=estado.get("cursores") or {})
    if r is None:
        # el token ya no está en el servidor (se cerró sesión en otro lado o se reemplazó): se registra otra vez
        estado.pop("registrado", None)
        guardar_estado(estado)
        return []
    primera = "cursores" not in estado
    avisos = armar(r, estado)
    guardar_estado(estado)
    # la primera vez en este equipo no se llena la pantalla con lo viejo: solo se toma nota
    return [] if primera else avisos


def poner_activos(si):
    estado = leer_estado()
    estado["activos"] = bool(si)
    guardar_estado(estado)


def activos():
    return leer_estado().get("activos") is not False


def poner_tipo(tipo, si):
    estado = leer_estado()
    tipos = dict(estado.get("tipos") or {})
    tipos[tipo] = bool(si)
    estado["tipos"] = tipos
    guardar_estado(estado)


def tipo_activo(tipo):
    return bool((leer_estado().get("tipos") or {}).get(tipo, True))


def bandeja_al_cerrar():
    """Al cerrar la ventana (sin música), ¿seguir en la bandeja para avisar? Apagado por defecto."""
    return leer_estado().get("bandeja_al_cerrar") is True


def poner_bandeja_al_cerrar(si):
    estado = leer_estado()
    estado["bandeja_al_cerrar"] = bool(si)
    guardar_estado(estado)


# ---------------------------------------------------------------- tarjeta «Abrir al encender la PC»
# Mismas reglas que la guía del teléfono: nunca en la primera apertura, una vez por sesión, «Ahora no» la
# aparta 7 días y a la tercera ya no sale sola (queda en Ajustes › Notificaciones).

ESPERA_DIAS = 7
TOPE_AHORA_NO = 3


def contar_apertura():
    """Cuenta una apertura y dice si es la primera de todas en este equipo."""
    estado = leer_estado()
    n = _int(estado.get("aperturas"))
    if n < 5:
        estado["aperturas"] = n + 1
        guardar_estado(estado)
    return n == 0


def toca_tarjeta_arranque(arranque_activo, ahora):
    """¿Se ofrece «Abrir Caudal al encender la PC»? `ahora` en segundos (time.time())."""
    if arranque_activo:
        return False
    estado = leer_estado()
    if _int(estado.get("arranque_ahora_no")) >= TOPE_AHORA_NO:
        return False
    return ahora >= float(estado.get("arranque_hasta") or 0)


def arranque_ahora_no(ahora):
    estado = leer_estado()
    estado["arranque_ahora_no"] = _int(estado.get("arranque_ahora_no")) + 1
    estado["arranque_hasta"] = ahora + ESPERA_DIAS * 86400
    guardar_estado(estado)
