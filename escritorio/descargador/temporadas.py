# -*- coding: utf-8 -*-
"""Temporadas del perfil: insignias y marcos que solo existen en ciertas fechas (Navidad, Año Nuevo,
verano, San Valentín, Fiestas Patrias, Halloween y Día de la Canción Criolla), para que la gente vuelva.

Igual que app/lib/nucleo/temporadas.dart (mismo calendario, mismas palabras, mismas metas; la prueba
test_temporadas.py lo comprueba) y supabase/temporadas.sql.

- Las fechas se miran en hora de Lima (como el servidor).
- Cada temporada tiene una INSIGNIA que se gana haciendo algo en esas fechas; esta app cuenta lo que
  suena y la reclama al servidor, que comprueba que la temporada esté activa. La de San Valentín la
  comprueba entera el servidor (una canción dedicada en el mural de un amigo).
- Quien gana la insignia puede ponerse el MARCO de esa temporada, pero solo mientras dura. Luego queda
  en su colección como recuerdo y vuelve a poder usarse el año siguiente.
- Prioridad: el marco de temporada solo sale si la persona lo elige; mientras su temporada dura va en
  lugar del marco de donador y del Aro Caudal, que vuelven solos al terminar.
"""

import json
import os
import re
import time
import unicodedata
from datetime import date, datetime, timedelta, timezone

from PySide6.QtCore import QObject, Signal

DIAS_GRACIA = 2

# Criterios (los mismos nombres que en la app, en minúsculas)
NAVIDENAS, FIN_DE_ANIO, DIAS, DEDICAR, PERUANAS, NOCHE, CRIOLLAS31 = (
    "navidenas", "fin_de_anio", "dias", "dedicar", "peruanas", "noche", "criollas31")

# El calendario, en el mismo orden que supabase/temporadas.sql.
CALENDARIO = [
    {"id": "navidad", "desde": (12, 1), "hasta": (12, 26), "meta": 10,
     "nombre": "Navidad", "insignia": "Espíritu navideño",
     "como": "Escucha 10 canciones navideñas distintas del 1 al 26 de diciembre.",
     "marco": "Marco de nieve", "llegada": "¡Llegó Navidad!",
     "colores": ["#E53950", "#2BB673", "#EAF6FF"], "criterio": NAVIDENAS, "prioridad": 5},
    {"id": "anio_nuevo", "desde": (12, 27), "hasta": (1, 2), "meta": 10,
     "nombre": "Año Nuevo", "insignia": "Brindis musical",
     "como": "Escucha 10 canciones distintas el 31 de diciembre o el 1 de enero.",
     "marco": "Marco de fuegos artificiales", "llegada": "¡Se viene el Año Nuevo!",
     "colores": ["#FFC857", "#7C5CFF", "#FFF4D6"], "criterio": FIN_DE_ANIO, "prioridad": 4},
    {"id": "verano", "desde": (1, 3), "hasta": (3, 20), "meta": 15,
     "nombre": "Verano", "insignia": "Verano con ritmo",
     "como": "Escucha música 15 días distintos del 3 de enero al 20 de marzo.",
     "marco": "Marco de sol", "llegada": "¡Llegó el verano!",
     "colores": ["#FF9F1C", "#22D3EE", "#FFF1A8"], "criterio": DIAS, "prioridad": 6},
    {"id": "san_valentin", "desde": (2, 7), "hasta": (2, 15), "meta": 1,
     "nombre": "San Valentín", "insignia": "Flechazo",
     "como": "Dedica una canción en el mural de un amigo del 7 al 15 de febrero.",
     "marco": "Marco de corazones", "llegada": "¡Llegó San Valentín!",
     "colores": ["#FF4F8B", "#B5179E", "#FFD6E5"], "criterio": DEDICAR, "prioridad": 0},
    {"id": "fiestas_patrias", "desde": (7, 20), "hasta": (7, 31), "meta": 10,
     "nombre": "Fiestas Patrias", "insignia": "Contigo Perú",
     "como": "Escucha 10 canciones peruanas distintas del 20 al 31 de julio.",
     "marco": "Marco bicolor", "llegada": "¡Felices Fiestas Patrias!",
     "colores": ["#D91023", "#FFFFFF", "#FFD1D6"], "criterio": PERUANAS, "prioridad": 3},
    {"id": "halloween", "desde": (10, 24), "hasta": (10, 31), "meta": 13,
     "nombre": "Halloween", "insignia": "Noche de miedo",
     "como": "Escucha 13 canciones entre las 9 de la noche y las 3 de la madrugada, del 24 al 31 de octubre.",
     "marco": "Marco de calabazas", "llegada": "¡Llegó Halloween!",
     "colores": ["#FF7A1A", "#7C3AED", "#FFD08A"], "criterio": NOCHE, "prioridad": 2},
    {"id": "cancion_criolla", "desde": (10, 28), "hasta": (11, 1), "meta": 5,
     "nombre": "Día de la Canción Criolla", "insignia": "Corazón criollo",
     "como": "Escucha 5 canciones criollas distintas el 31 de octubre.",
     "marco": "Marco flor de la canela", "llegada": "¡Se viene el Día de la Canción Criolla!",
     "colores": ["#B5651D", "#F4C430", "#FFE8C7"], "criterio": CRIOLLAS31, "prioridad": 1},
]
POR_ID = {t["id"]: t for t in CALENDARIO}

# Palabras que se buscan en el título, el artista y el álbum (sin tildes ni mayúsculas). Una palabra
# que termina en «*» vale como comienzo.
PALABRAS_NAVIDAD = [
    'navidad', 'navide*', 'christmas', 'xmas', 'villancico*', 'noche de paz', 'silent night', 'jingle bell*',
    'santa claus', 'papa noel', 'nochebuena', 'tamborilero', 'little drummer boy', 'rudolph', 'rodolfo el reno',
    'let it snow', 'mistletoe', 'holly jolly', 'sleigh ride', 'burrito sabanero', 'los peces en el rio',
    'campana sobre campana', 'adeste fideles', 'o holy night', 'santa baby', 'winter wonderland', 'frosty',
    'feliz navidad', 'blanca navidad', 'arbolito', 'mi burrito', 'noel', 'nino dios', 'belen', 'reyes magos',
    'el nino del tambor', 'ven a mi casa esta navidad', 'snowman',
]

PALABRAS_CRIOLLAS = [
    'criollo', 'criolla', 'criollos', 'criollas', 'vals peruano', 'marinera*', 'festejo', 'zamacueca',
    'resbalosa', 'lando', 'tondero', 'polka criolla', 'jarana', 'flor de la canela', 'fina estampa',
    'que somos amantes', 'carino bonito', 'el plebeyo', 'alma corazon y vida', 'mal paso', 'todos vuelven',
    'jose antonio', 'la contamanina', 'chabuca granda', 'eva ayllon', 'arturo cavero', 'zambo cavero',
    'oscar aviles', 'lucha reyes', 'los morochucos', 'jesus vasquez', 'cecilia barraza', 'felipe pinglo',
    'augusto polo campos', 'los embajadores criollos', 'los troveros criollos', 'pepe vasquez', 'susana baca',
    'manuel donayre', 'bartola', 'peru negro', 'nicomedes santa cruz', 'victoria santa cruz', 'la valentina',
]

PALABRAS_PERUANAS = [
    'peru', 'peruano', 'peruana', 'peruanos', 'peruanas', 'huayno', 'huaylas', 'chicha', 'cumbia peruana',
    'contigo peru', 'y se llama peru', 'el condor pasa', 'valicha', 'ojos azules', 'gian marco',
    'pedro suarez vertiz', 'libido', 'mar de copas', 'bareto', 'los mirlos', 'grupo 5', 'agua marina',
    'corazon serrano', 'hermanos yaipen', 'armonia 10', 'daniela darcourt', 'amaranta', 'jaime cuadra', 'uchpa',
    'william luna', 'dina paucar', 'los destellos', 'juaneco', 'los shapis', 'chacalon', 'tongo', 'rossy war',
    'explosion de iquitos', 'yma sumac', 'juan diego florez', 'renata flores', 'la sarita', 'tony succar',
    'christian meier', 'los pasteles verdes', 'grupo nectar', 'bryan arambulo', 'josimar', 'novalima',
    'los saicos', 'we the lion', 'kanaku y el tigre', 'pelo madueno', 'nosequien y los nosecuantos', 'zen',
    'los ecos', 'eva ayllon', 'chabuca granda',
]

_MESES = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre",
          "octubre", "noviembre", "diciembre"]


# ------------------------------------------------------------ fechas
def hora_lima(t=None):
    """La hora de Lima (Perú no cambia la hora) como fecha «de pared», sin zona."""
    if t is None:
        t = datetime.now(timezone.utc)
    elif isinstance(t, (int, float)):
        t = datetime.fromtimestamp(t, timezone.utc)
    elif t.tzinfo is None:
        t = t.astimezone(timezone.utc)
    return (t.astimezone(timezone.utc) - timedelta(hours=5)).replace(tzinfo=None)


def _md(m, d):
    return m * 100 + d


def edicion_de(t, dia):
    """La edición (año en que empieza) de la temporada que incluye ese día (de Lima), o None."""
    x = _md(dia.month, dia.day)
    a, b = _md(*t["desde"]), _md(*t["hasta"])
    if a <= b:
        return dia.year if a <= x <= b else None
    if x >= a:
        return dia.year
    if x <= b:
        return dia.year - 1
    return None


def edicion_reclamable(t, dia):
    """La edición que todavía se puede reclamar ese día (la activa o la que terminó hace poco)."""
    d0 = date(dia.year, dia.month, dia.day)
    for k in range(DIAS_GRACIA + 1):
        e = edicion_de(t, d0 - timedelta(days=k))
        if e is not None:
            return e
    return None


def activas_el(dia_lima):
    """Las temporadas activas ese día de Lima, de la más especial a la menos."""
    return sorted((t for t in CALENDARIO if edicion_de(t, dia_lima) is not None), key=lambda t: t["prioridad"])


def activas(ahora=None):
    return activas_el(hora_lima(ahora))


def fechas_texto(t):
    (dm, dd), (hm, hd) = t["desde"], t["hasta"]
    if dm == hm:
        return f"del {dd} al {hd} de {_MESES[hm - 1]}"
    return f"del {dd} de {_MESES[dm - 1]} al {hd} de {_MESES[hm - 1]}"


def proxima(ahora=None):
    """La próxima temporada que empieza después de hoy (o None)."""
    lima = hora_lima(ahora)
    hoy = date(lima.year, lima.month, lima.day)
    for k in range(1, 367):
        a = activas_el(hoy + timedelta(days=k))
        if a:
            return a[0]
    return None


def _fecha(d):
    return f"{d.year:04d}-{d.month:02d}-{d.day:02d}"


# ------------------------------------------------------------ qué canción es de qué temporada
def normalizar(texto):
    """En minúsculas, sin tildes y solo letras y números separados por un espacio."""
    t = unicodedata.normalize("NFKD", str(texto or "").lower())
    t = "".join(c for c in t if not unicodedata.combining(c))
    return " ".join(re.sub(r"[^a-z0-9]+", " ", t).split())


def tiene_palabra(normalizado, palabras):
    t = f" {normalizado} "
    for p in palabras:
        if p.endswith("*"):
            if f" {p[:-1]}" in t:
                return True
        elif f" {p} " in t:
            return True
    return False


def texto_de_pista(pista):
    if not isinstance(pista, dict):
        return ""
    partes = [str(pista.get("titulo") or pista.get("title") or ""), str(pista.get("artista") or ""),
              str(pista.get("album") or "")]
    for a in pista.get("artistas") or []:
        partes.append(str(a.get("nombre") or "") if isinstance(a, dict) else str(a))
    return normalizar(" ".join(partes))


def es_navidena(pista):
    return tiene_palabra(texto_de_pista(pista), PALABRAS_NAVIDAD)


def es_criolla(pista):
    return tiene_palabra(texto_de_pista(pista), PALABRAS_CRIOLLAS)


def es_peruana(pista):
    t = texto_de_pista(pista)
    return tiene_palabra(t, PALABRAS_PERUANAS) or tiene_palabra(t, PALABRAS_CRIOLLAS)


def cuenta_para(t, pista, lima):
    c = t["criterio"]
    if c == NAVIDENAS:
        return es_navidena(pista)
    if c == FIN_DE_ANIO:
        return (lima.month, lima.day) in ((12, 31), (1, 1))
    if c == DIAS:
        return True
    if c == PERUANAS:
        return es_peruana(pista)
    if c == NOCHE:
        return lima.hour >= 21 or lima.hour < 3
    if c == CRIOLLAS31:
        return lima.month == 10 and lima.day == 31 and es_criolla(pista)
    return False


# ------------------------------------------------------------ lo ganado
def premios_limpios(v):
    salida = []
    for x in v if isinstance(v, list) else []:
        if not isinstance(x, dict):
            continue
        t, e, g = str(x.get("temporada") or ""), x.get("edicion"), x.get("ganada")
        if t not in POR_ID or isinstance(e, bool) or not isinstance(e, (int, float)):
            continue
        salida.append({"temporada": t, "edicion": int(e),
                       "ganada": int(g) if isinstance(g, (int, float)) and not isinstance(g, bool) else 0})
    return salida


def titulo_premio(p):
    t = POR_ID.get(p["temporada"])
    return f"{t['nombre'] if t else p['temporada']} {p['edicion']}"


def temporada_de_limpia(v):
    """Lo de otra persona (temporada_de): {'marco': id o None, 'premios': [...]}, o None."""
    if not isinstance(v, dict):
        return None
    m = str(v.get("marco") or "")
    return {"marco": m if m in POR_ID else None, "premios": premios_limpios(v.get("premios"))}


class Progreso:
    """Lo que se cuenta en este equipo (una entrada por cuenta): qué sumó cada edición, lo ganado aquí
    y lo que dijo la nube. Sin red ni ventanas, para probarlo con cualquier fecha."""

    def __init__(self):
        self.cuentas = {}          # "navidad@2026" -> set de claves (o días)
        self.ganadas_aqui = {}     # "navidad@2026" -> segundos
        self.premios_nube = []
        self.marco_elegido = None
        self.banners_cerrados = set()
        self.rechazadas = set()

    def valor(self, t, edicion):
        return len(self.cuentas.get(f"{t['id']}@{edicion}", ()))

    def anotar(self, pista, cuando=None):
        """Suma una canción que sonó (20 s o más). Devuelve las insignias recién ganadas."""
        lima = hora_lima(cuando)
        clave = str((pista or {}).get("clave") or "") if isinstance(pista, dict) else ""
        nuevas = []
        for t in CALENDARIO:
            ed = edicion_de(t, lima)
            if ed is None or not cuenta_para(t, pista, lima):
                continue
            k = f"{t['id']}@{ed}"
            if t["criterio"] == DIAS:
                que = _fecha(lima)
            elif t["criterio"] == NOCHE:
                noche = lima - timedelta(days=1) if lima.hour < 3 else lima
                que = f"{_fecha(noche)}|{clave}" if clave else ""
            else:
                que = clave
            if not que:
                continue
            s = self.cuentas.setdefault(k, set())
            if len(s) >= 400:
                continue
            s.add(que)
            if len(s) >= t["meta"] and k not in self.ganadas_aqui and not self.tiene_edicion(t["id"], ed):
                self.ganadas_aqui[k] = int(cuando.timestamp() if isinstance(cuando, datetime)
                                           else (cuando if isinstance(cuando, (int, float)) else time.time()))
                nuevas.append(t)
        return nuevas

    def tiene_edicion(self, temporada, edicion):
        return (f"{temporada}@{edicion}" in self.ganadas_aqui
                or any(p["temporada"] == temporada and p["edicion"] == edicion for p in self.premios_nube))

    def tiene(self, temporada):
        return (any(k.startswith(temporada + "@") for k in self.ganadas_aqui)
                or any(p["temporada"] == temporada for p in self.premios_nube))

    def todas(self):
        m = {f"{p['temporada']}@{p['edicion']}": p for p in self.premios_nube}
        for k, g in self.ganadas_aqui.items():
            t, _, ed = k.partition("@")
            if t in POR_ID and ed.isdigit():
                m.setdefault(k, {"temporada": t, "edicion": int(ed), "ganada": int(g)})
        return sorted(m.values(), key=lambda p: (-p["ganada"], f"{p['temporada']}@{p['edicion']}"))

    def por_reclamar(self):
        nube = {f"{p['temporada']}@{p['edicion']}" for p in self.premios_nube}
        return [k for k in self.ganadas_aqui if k not in nube and k not in self.rechazadas]

    def marco_visible(self, ahora=None):
        m = self.marco_elegido
        t = POR_ID.get(m) if m else None
        if t is None or not self.tiene(m):
            return None
        return m if edicion_de(t, hora_lima(ahora)) is not None else None

    def mezclar_nube(self, r):
        if not isinstance(r, dict):
            return
        self.premios_nube = premios_limpios(r.get("premios"))
        e = str(r.get("elegido") or "")
        self.marco_elegido = e if e in POR_ID else None

    def a_json(self):
        return {"version": 1, "cuentas": {k: sorted(v) for k, v in self.cuentas.items()},
                "ganadas": dict(self.ganadas_aqui), "nube": list(self.premios_nube), "marco": self.marco_elegido,
                "banners": sorted(self.banners_cerrados), "rechazadas": sorted(self.rechazadas)}

    def cargar(self, d):
        if not isinstance(d, dict):
            return
        for k, v in (d.get("cuentas") or {}).items():
            if isinstance(v, list):
                self.cuentas[str(k)] = {str(x) for x in v}
        for k, v in (d.get("ganadas") or {}).items():
            if isinstance(v, (int, float)) and not isinstance(v, bool):
                self.ganadas_aqui[str(k)] = int(v)
        self.premios_nube = premios_limpios(d.get("nube"))
        m = str(d.get("marco") or "")
        self.marco_elegido = m if m in POR_ID else None
        self.banners_cerrados |= {str(x) for x in d.get("banners") or []}
        self.rechazadas |= {str(x) for x in d.get("rechazadas") or []}
        anio = date.today().year
        for k in [k for k in self.cuentas if not k.split("@")[-1].isdigit() or int(k.split("@")[-1]) < anio - 1]:
            del self.cuentas[k]


# ------------------------------------------------------------ el estado de la cuenta abierta
class EstadoTemporadas(QObject):
    """Lo de la cuenta abierta: progreso guardado en disco y lo que dice la nube. Las llamadas a la nube
    bloquean (usar en segundo plano)."""

    cambiado = Signal()
    ganada = Signal(object)          # la temporada recién ganada (para el aviso)

    def __init__(self):
        super().__init__()
        self.reloj = lambda: datetime.now(timezone.utc)
        self.progreso = Progreso()
        self.ruta = None

    # ---- disco
    def abrir(self, ruta):
        self.progreso = Progreso()
        self.ruta = ruta
        try:
            from . import disco
            disco.vaciar(ruta, 2.0)            # si quedó un guardado en fila, que se lea lo último
            with open(ruta, encoding="utf-8") as f:
                self.progreso.cargar(json.load(f))
        except Exception:  # noqa: BLE001 - sin archivo (o roto) se empieza de cero
            pass
        self.cambiado.emit()

    def guardar(self):
        if not self.ruta:
            return
        # por el escritor de fondo (disco.py): se guarda en cada canción contada y en el hilo de la
        # interfaz esperaba al disco hasta 484 ms (trabones.txt del 11/12)
        try:
            from . import disco
            disco.escribir(self.ruta, json.dumps(self.progreso.a_json(), ensure_ascii=False))
        except Exception:  # noqa: BLE001
            pass

    def reiniciar(self):
        self.progreso = Progreso()
        self.ruta = None
        self.cambiado.emit()

    # ---- lo que se sabe
    def activas(self):
        return activas(self.reloj())

    def principal(self):
        a = self.activas()
        return a[0] if a else None

    def edicion_activa(self, t):
        return edicion_de(t, hora_lima(self.reloj()))

    def marco_mio(self):
        return self.progreso.marco_visible(self.reloj())

    def banner_pendiente(self):
        for t in self.activas():
            ed = self.edicion_activa(t)
            if ed is not None and f"{t['id']}@{ed}" not in self.progreso.banners_cerrados:
                return t
        return None

    def cerrar_banner(self, t):
        ed = self.edicion_activa(t)
        if ed is None:
            return
        self.progreso.banners_cerrados.add(f"{t['id']}@{ed}")
        self.guardar()
        self.cambiado.emit()

    def anotar_pista(self, pista, cuando=None):
        nuevas = self.progreso.anotar(pista, cuando or self.reloj())
        self.guardar()
        if nuevas:
            for t in nuevas:
                self.ganada.emit(t)
            self.cambiado.emit()
        return nuevas

    # ---- la nube (bloquean)
    def sincronizar(self, sesion):
        """Lee lo de la nube y reclama lo ganado aquí. Devuelve las temporadas ganadas en el servidor
        (San Valentín) para avisar. Sin red no pasa nada."""
        ganadas = []
        try:
            r = sesion.rpc("temporada_mias")
        except Exception:  # noqa: BLE001 - sin red o sin temporadas.sql en la nube
            return ganadas
        if isinstance(r, dict):
            self.progreso.mezclar_nube(r)
        hoy = hora_lima(self.reloj())
        for k in self.progreso.por_reclamar():
            tid, _, ed = k.partition("@")
            t = POR_ID.get(tid)
            if t is None or not ed.isdigit():
                continue
            if edicion_reclamable(t, hoy) != int(ed):
                self.progreso.rechazadas.add(k)
                continue
            try:
                self.progreso.mezclar_nube(sesion.rpc("temporada_reclamar", p_temporada=tid,
                                                      p_progreso=self.progreso.valor(t, int(ed))))
            except Exception as e:  # noqa: BLE001
                if type(e).__name__ == "SinConexion":
                    break
                self.progreso.rechazadas.add(k)
        sv = POR_ID["san_valentin"]
        ed = edicion_reclamable(sv, hoy)
        if ed is not None and not self.progreso.tiene_edicion("san_valentin", ed):
            try:
                self.progreso.mezclar_nube(sesion.rpc("temporada_reclamar", p_temporada="san_valentin", p_progreso=1))
                if self.progreso.tiene_edicion("san_valentin", ed):
                    ganadas.append(sv)
            except Exception:  # noqa: BLE001 - aún no dedicó nada
                pass
        return ganadas

    def elegir_marco(self, sesion, temporada):
        """Pone (o quita, con None) mi marco de temporada. Devuelve la respuesta de la nube; lanza
        ValueError con un texto para enseñar si no se puede."""
        if temporada is not None:
            t = POR_ID.get(temporada)
            if t is None:
                raise ValueError("Ese marco no existe.")
            if self.edicion_activa(t) is None:
                raise ValueError(f"Este marco solo se puede poner durante {t['nombre']}.")
            if not self.progreso.tiene(temporada):
                raise ValueError(f"Primero gana la insignia «{t['insignia']}».")
            if not any(p["temporada"] == temporada for p in self.progreso.premios_nube):
                self.sincronizar(sesion)
        return sesion.rpc("temporada_elegir_marco", p_marco=temporada)

    def aplicar(self, r):
        """Guarda la respuesta de la nube (en el hilo de la ventana)."""
        self.progreso.mezclar_nube(r)
        self.guardar()
        self.cambiado.emit()


def de(sesion, usuario):
    """El marco puesto y las insignias de otra persona (None si no se puede ver). Bloquea."""
    try:
        return temporada_de_limpia(sesion.rpc("temporada_de", p_usuario=str(usuario or "").strip().lstrip("@").lower()))
    except Exception:  # noqa: BLE001
        return None


ESTADO = EstadoTemporadas()
