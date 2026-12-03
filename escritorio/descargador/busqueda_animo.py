# -*- coding: utf-8 -*-
"""Buscar por ánimo: «noche lluviosa, triste pero no lenta» -> qué tempo, energía y ánimo
buscar, y tus canciones ordenadas por lo bien que encajan (mismas reglas en la app:
app/lib/nucleo/busqueda_animo.dart).

1. `entender(frase)` lee la frase en español: ánimos (triste, alegre, fiesta, romántica,
   tranquila, intensa…), momento del día, clima, actividades (correr, estudiar, dormir…), géneros,
   palabras de tempo y energía, intensidad («muy», «un poco») y negaciones («pero no lenta»,
   «sin reguetón», «nada movida»). Devuelve un `Objetivo` con rangos de BPM y energía y los
   ánimos y géneros buscados o evitados.
2. `puntuar(objetivo, rasgos)` da 0..1 a una canción (rasgos de rasgos_biblioteca); `buscar`
   ordena tu biblioteca. Lo que no se sabe de una canción (tempo sin medir) puntúa neutro.

Lo explícito («no lenta», «rápida») manda sobre lo que se deduce del contexto (noche, lluvia).
"""

import re
import unicodedata

BPM_MIN, BPM_MAX = 50.0, 200.0

# peso de cada clase de palabra: lo explícito manda sobre lo deducido
EXPLICITO, ANIMO, CONTEXTO = 3, 2, 1


def _plano(t):
    t = unicodedata.normalize("NFD", str(t or "").lower())
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


# ---------------------------------------------------------------- vocabulario
# Cada entrada: (raíces o expresiones, efectos). Efectos: animo (+ busca), bpm (min, max),
# energia (min, max) de 0 a 1, genero, y la etiqueta que se enseña.
# Las raíces casan al inicio de palabra («lluv» casa «lluvia», «lluviosa»).

VOCAB = [
    # --- ánimos
    (("triste", "tristeza", "melancol", "nostalgi", "bajon", "deprim", "desamor", "despecho", "llorar",
      "lloron", "dolid", "corazon roto", "despedida", "extran", "solitari", "soledad"),
     {"animo": "triste", "bpm": (60, 115), "energia": (0.1, 0.55), "clase": ANIMO, "etiqueta": "triste"}),
    (("alegr", "feliz", "contento", "animad", "positiv", "optimist", "buena vibra", "buen rollo", "buen humor",
      "happy"),
     {"animo": "alegre", "bpm": (100, 135), "energia": (0.5, 0.9), "clase": ANIMO, "etiqueta": "alegre"}),
    (("fiesta", "fiester", "perreo", "perrear", "bailar", "bailab", "baile", "rumba", "discoteca", "joda",
      "jarana", "previa", "party", "antro", "parrand"),
     {"animo": "fiesta", "bpm": (95, 132), "energia": (0.65, 1.0), "clase": ANIMO, "etiqueta": "fiesta"}),
    (("romant", "amor", "enamorad", "pareja", "cita", "cena romantica", "besos", "sensual", "cariñ", "carin"),
     {"animo": "romantica", "bpm": (60, 110), "energia": (0.2, 0.6), "clase": ANIMO, "etiqueta": "romántica"}),
    (("tranquil", "calma", "calmad", "relaj", "suave", "chill", "paz", "zen", "sereno", "serena", "ligera",
      "ligero", "apacible", "lofi", "lo fi"),
     {"bpm": (60, 105), "energia": (0.0, 0.45), "clase": ANIMO, "etiqueta": "tranquila"}),
    (("intens", "energ", "potente", "fuerte", "explosiv", "motivac", "motivad", "power", "a tope", "epic",
      "agresiv", "furi", "rabia", "enojad", "eufori"),
     {"bpm": (110, 175), "energia": (0.7, 1.0), "clase": ANIMO, "etiqueta": "intensa"}),
    (("oscur", "sombri", "misterios", "dark"),
     {"animo": "triste", "energia": (0.2, 0.7), "clase": ANIMO, "etiqueta": "oscura"}),
    # --- tempo y energía dichos tal cual (explícito)
    (("lenta", "lento", "lentas", "lentos", "despacio", "pausad", "balada"),
     {"bpm": (55, 95), "clase": EXPLICITO, "tempo": "lento"}),
    (("rapida", "rapido", "rapidas", "rapidos", "veloz", "acelerad", "movid", "ritmic", "ritmo alto"),
     {"bpm": (120, 180), "clase": EXPLICITO, "tempo": "rapido"}),
    (("tempo medio", "ritmo medio", "medio tempo", "moderad"),
     {"bpm": (95, 120), "clase": EXPLICITO, "tempo": "medio"}),
    (("energia alta", "mucha energia", "con energia", "enérgica"),
     {"energia": (0.7, 1.0), "clase": EXPLICITO}),
    (("energia baja", "poca energia", "sin energia", "bajita"),
     {"energia": (0.0, 0.4), "clase": EXPLICITO}),
    (("energia media",),
     {"energia": (0.35, 0.65), "clase": EXPLICITO}),
    # --- momento del día
    (("madrugada", "3am", "insomnio", "desvelo", "trasnoch"),
     {"bpm": (60, 110), "energia": (0.0, 0.5), "clase": CONTEXTO, "etiqueta": "madrugada"}),
    (("noche", "nocturn", "anochec"),
     {"energia": (0.1, 0.65), "clase": CONTEXTO, "etiqueta": "de noche"}),
    (("atardecer", "ocaso", "puesta de sol"),
     {"bpm": (70, 115), "energia": (0.2, 0.6), "clase": CONTEXTO, "etiqueta": "atardecer"}),
    (("manana", "amanec", "desayun", "despertar"),
     {"bpm": (85, 125), "energia": (0.35, 0.75), "clase": CONTEXTO, "etiqueta": "mañana"}),
    (("domingo",),
     {"energia": (0.1, 0.6), "clase": CONTEXTO, "etiqueta": "domingo"}),
    # --- clima
    (("lluv", "llovi", "llueve", "nublad", "gris", "tormenta", "garua", "llovizna"),
     {"animo": "triste", "bpm": (60, 115), "energia": (0.1, 0.55), "clase": CONTEXTO, "etiqueta": "lluviosa",
      "debil": True}),
    (("sol", "soleado", "verano", "playa", "calor", "piscina", "tropical"),
     {"animo": "alegre", "bpm": (95, 130), "energia": (0.5, 0.95), "clase": CONTEXTO, "etiqueta": "soleada",
      "debil": True}),
    (("frio", "invierno", "otono", "nieve"),
     {"bpm": (60, 110), "energia": (0.1, 0.55), "clase": CONTEXTO, "etiqueta": "fría"}),
    # --- actividades
    (("correr", "corriendo", "running", "trotar", "cardio"),
     {"bpm": (140, 180), "energia": (0.7, 1.0), "clase": CONTEXTO, "etiqueta": "para correr"}),
    (("gym", "gimnasio", "entrenar", "entreno", "pesas", "ejercicio", "crossfit"),
     {"bpm": (118, 150), "energia": (0.7, 1.0), "clase": CONTEXTO, "etiqueta": "para entrenar"}),
    (("estudi", "concentr", "trabaj", "leer", "lectura", "programar", "enfoque", "foco"),
     {"bpm": (65, 110), "energia": (0.05, 0.5), "evitar_animo": "fiesta", "clase": CONTEXTO,
      "etiqueta": "para concentrarte"}),
    (("dormir", "sueno", "descansar", "meditar", "meditacion", "siesta", "relajarme"),
     {"bpm": (50, 85), "energia": (0.0, 0.3), "evitar_animo": "fiesta", "clase": CONTEXTO,
      "etiqueta": "para descansar"}),
    (("cocinar", "limpiar", "ordenar la casa", "quehaceres"),
     {"bpm": (95, 125), "energia": (0.45, 0.8), "clase": CONTEXTO, "etiqueta": "en casa"}),
    (("manejar", "conducir", "carretera", "viaje", "viajar", "ruta", "road trip"),
     {"bpm": (95, 130), "energia": (0.45, 0.85), "clase": CONTEXTO, "etiqueta": "de viaje"}),
    (("cena", "cenar", "velas", "vino"),
     {"animo": "romantica", "bpm": (65, 110), "energia": (0.15, 0.55), "clase": CONTEXTO, "etiqueta": "cena",
      "debil": True}),
]

GENEROS_PALABRAS = {
    "cumbia": "cumbia", "chicha": "cumbia", "salsa": "salsa", "bachata": "bachata", "merengue": "bachata",
    "reggaeton": "urbano", "regueton": "urbano", "reguetón": "urbano", "reguet": "urbano", "urbano": "urbano",
    "trap": "hiphop", "rap": "hiphop", "hip hop": "hiphop", "hiphop": "hiphop", "rock": "rock", "metal": "rock",
    "punk": "rock", "pop": "pop", "balada": "balada", "bolero": "balada", "corrido": "regional",
    "regional": "regional", "ranchera": "regional", "mariachi": "regional", "electronica": "electronica",
    "edm": "electronica", "house": "electronica", "techno": "electronica", "huayno": "folclore",
    "folclor": "folclore", "criolla": "folclore", "jazz": "clasica", "clasica": "clasica", "piano": "clasica",
    "kpop": "kpop", "k-pop": "kpop", "vallenato": "vallenato",
}
NOMBRE_GENERO = {"urbano": "reguetón", "hiphop": "rap", "clasica": "clásica/jazz", "kpop": "k-pop",
                 "folclore": "folclore", "electronica": "electrónica", "regional": "regional mexicano"}

NEGACIONES = ("no", "ni", "sin", "nada", "nunca", "evitar", "evita", "menos", "excepto", "salvo")
MUCHO = ("muy", "super", "re", "bien", "bastante", "demasiado", "full", "mega", "requete", "tan")
POCO = ("poco", "algo", "ligeramente", "medio", "apenas", "levemente", "toque")
SEPARADORES = re.compile(r"\s*(?:,|;|\.|\bpero\b|\baunque\b|\by\b|\bcon\b)\s*")


class Objetivo:
    """Lo que se busca: rangos de BPM y energía, ánimos y géneros (buscados y evitados)."""

    def __init__(self):
        self.bpm = None                 # (min, max) o None
        self.energia = None             # (min, max) de 0 a 1 o None
        self.animos = {}                # animo -> peso (positivo busca)
        self.evitar_animos = set()
        self.generos = set()
        self.evitar_generos = set()
        self.etiquetas = []             # lo que se entendió, para enseñar

    def vacio(self):
        return not (self.bpm or self.energia or self.animos or self.evitar_animos or self.generos
                    or self.evitar_generos)

    def como_dict(self):
        return {"bpm": self.bpm, "energia": self.energia, "animos": dict(self.animos),
                "evitar_animos": sorted(self.evitar_animos), "generos": sorted(self.generos),
                "evitar_generos": sorted(self.evitar_generos), "etiquetas": list(self.etiquetas)}

    def explicacion(self):
        """«triste · energía media · 95–115 BPM»."""
        partes = []
        for a, _p in sorted(self.animos.items(), key=lambda x: -x[1]):
            partes.append({"triste": "triste", "alegre": "alegre", "fiesta": "fiesta",
                           "romantica": "romántica"}.get(a, a))
        for a in sorted(self.evitar_animos):
            partes.append("sin " + {"triste": "tristeza", "fiesta": "fiesta", "romantica": "romance",
                                    "alegre": "euforia"}.get(a, a))
        for g in sorted(self.generos):
            partes.append(NOMBRE_GENERO.get(g, g))
        for g in sorted(self.evitar_generos):
            partes.append("sin " + NOMBRE_GENERO.get(g, g))
        if self.energia:
            partes.append(texto_energia(self.energia))
        if self.bpm:
            a, b = self.bpm
            if a <= BPM_MIN + 1:
                partes.append(f"hasta {int(b)} BPM")
            elif b >= BPM_MAX - 1:
                partes.append(f"desde {int(a)} BPM")
            else:
                partes.append(f"{int(a)}–{int(b)} BPM")
        return " · ".join(partes)


def texto_energia(r):
    a, b = r
    if b <= 0.42:
        return "energía baja"
    if a >= 0.62:
        return "energía alta"
    if a >= 0.28 and b <= 0.72:
        return "energía media"
    if b <= 0.62:
        return "energía media-baja"
    if a >= 0.38:
        return "energía media-alta"
    return "energía variada"


# ---------------------------------------------------------------- entender

_CORTAS_ENTERAS = {"sol", "gris", "paz", "cita", "frio", "vino", "rap", "pop", "edm", "rock", "ruta", "cena",
                   "baile", "tan", "re", "e"}


def _patron(raiz):
    """Casa la raíz (o expresión) al inicio de una palabra; las cortas, solo enteras
    («sol» no es «soledad», «rap» no es «rapida»)."""
    patron = r"(?<![a-z0-9])" + re.escape(raiz)
    if len(raiz) <= 3 or raiz in _CORTAS_ENTERAS:
        patron += r"(?![a-z0-9])"
    return re.compile(patron)


def _hallazgos(trozo):
    """[(posición, índice en VOCAB)] de lo que dice el trozo. Gana la expresión más larga
    («energía baja» antes que «energ»), y cada entrada cuenta una vez por trozo."""
    todos = []
    for k, (raices, _ef) in enumerate(VOCAB):
        for r in raices:
            for m in _patron(r).finditer(trozo):
                todos.append((len(r), m.start(), k))
    todos.sort(key=lambda h: (-h[0], h[1]))
    usados, vistos, elegidos = [], set(), []
    for largo, p, k in todos:
        if k in vistos or any(p < f and p + largo > i for i, f in usados):
            continue
        usados.append((p, p + largo))
        vistos.add(k)
        elegidos.append((p, k))
    return sorted(elegidos)


def _negada(trozo, pos, desde=0):
    """¿Hay una negación en las 3 palabras antes de `pos`? Solo mira desde `desde` (el final de lo
    anterior que se entendió): en «nada movido para dormir» el «nada» es de «movido», no de «dormir»."""
    antes = re.findall(r"[a-z0-9]+", trozo[desde:pos])[-3:]
    return any(p in NEGACIONES for p in antes)


def _intensidad(trozo, pos):
    """«muy triste» 1,5; «un poco triste» 0,5. Solo cuenta la palabra justo antes («algo para
    correr» no es «un poco»)."""
    antes = re.findall(r"[a-z0-9]+", trozo[:pos])
    previa = antes[-1] if antes else ""
    if previa in POCO:
        return 0.5
    if previa in MUCHO:
        return 1.5
    return 1.0


def _invertir_bpm(r):
    """«no lenta» -> desde el tope de lenta; «no rápida» -> hasta el inicio de rápida."""
    a, b = r
    if a <= 60:
        return (b, BPM_MAX)
    if b >= 170:
        return (BPM_MIN, a)
    return None                             # «no a tempo medio»: no dice mucho


def _invertir_energia(r):
    a, b = r
    if a <= 0.05:
        return (max(0.0, b - 0.05), 1.0)
    if b >= 0.95:
        return (0.0, min(1.0, a + 0.05))
    return None


def _acercar(r, factor, limites):
    """Con «muy» el rango se va al extremo; con «un poco» se abre hacia el centro."""
    a, b = r
    lo, hi = limites
    centro = (lo + hi) / 2
    if factor > 1:
        if b >= hi - 1e-6 or b > centro and a > centro:
            a = a + (b - a) * 0.35
        elif a <= lo + 1e-6 or a < centro and b < centro:
            b = b - (b - a) * 0.35
    elif factor < 1:
        a = a - (a - lo) * 0.25 if a > lo else a
        b = b + (hi - b) * 0.25 if b < hi else b
    return (round(a, 3), round(b, 3))


def entender(frase):
    """El `Objetivo` de una frase en español."""
    obj = Objetivo()
    texto = _plano(frase)
    texto = re.sub(r"[¡!¿?\"'()]", " ", texto)
    trozos = [t.strip() for t in SEPARADORES.split(texto) if t and t.strip()]
    restricciones = {"bpm": [], "energia": []}     # (rango, peso, explícito)

    for trozo in trozos:
        fin_anterior = 0
        for pos, k in _hallazgos(trozo):
            ef = VOCAB[k][1]
            negada = _negada(trozo, pos, fin_anterior)
            fin_anterior = pos + 1
            fuerza = _intensidad(trozo, pos)
            clase = ef.get("clase", CONTEXTO)
            peso = clase * fuerza
            if negada:
                if ef.get("animo"):
                    obj.evitar_animos.add(ef["animo"])
                    obj.animos.pop(ef["animo"], None)
                if ef.get("bpm") and (clase == EXPLICITO or ef.get("tempo")):
                    inv = _invertir_bpm(ef["bpm"])
                    if inv:
                        restricciones["bpm"].append((inv, EXPLICITO, True))
                    if ef.get("tempo") == "lento":
                        # «no lenta»: tampoco apagada (empuja la energía un poco hacia arriba)
                        restricciones["energia"].append(((0.3, 1.0), ANIMO, False))
                    elif ef.get("tempo") == "rapido":
                        restricciones["energia"].append(((0.0, 0.75), ANIMO, False))
                elif ef.get("bpm") and clase == ANIMO and not ef.get("animo"):
                    inv = _invertir_bpm(ef["bpm"])
                    if inv:
                        restricciones["bpm"].append((inv, ANIMO, False))
                if ef.get("energia") and not ef.get("animo"):
                    inv = _invertir_energia(ef["energia"])
                    if inv:
                        restricciones["energia"].append((inv, clase, clase == EXPLICITO))
                etiqueta = ef.get("etiqueta") or {"lento": "lenta", "rapido": "rápida",
                                                    "medio": "tempo medio"}.get(ef.get("tempo"), "")
                if etiqueta:
                    obj.etiquetas.append("no " + etiqueta)
                continue
            if ef.get("animo"):
                p = peso * (0.6 if ef.get("debil") else 1.0)
                if ef["animo"] not in obj.evitar_animos:
                    obj.animos[ef["animo"]] = max(obj.animos.get(ef["animo"], 0), p)
            if ef.get("evitar_animo"):
                obj.evitar_animos.add(ef["evitar_animo"])
                obj.animos.pop(ef["evitar_animo"], None)
            if ef.get("bpm"):
                restricciones["bpm"].append((_acercar(ef["bpm"], fuerza, (BPM_MIN, BPM_MAX)), peso,
                                             clase == EXPLICITO))
            if ef.get("energia"):
                restricciones["energia"].append((_acercar(ef["energia"], fuerza, (0.0, 1.0)), peso,
                                                 clase == EXPLICITO))
            if ef.get("etiqueta"):
                obj.etiquetas.append(ef["etiqueta"])
            elif ef.get("tempo"):
                obj.etiquetas.append({"lento": "lenta", "rapido": "rápida", "medio": "tempo medio"}[ef["tempo"]])
        # géneros
        for palabra, genero in GENEROS_PALABRAS.items():
            m = _patron(_plano(palabra)).search(trozo)
            if not m:
                continue
            p = m.start()
            if _negada(trozo, p):
                obj.evitar_generos.add(genero)
                obj.generos.discard(genero)
            elif genero not in obj.evitar_generos:
                obj.generos.add(genero)

    obj.bpm = _combinar(restricciones["bpm"], (BPM_MIN, BPM_MAX))
    obj.energia = _combinar(restricciones["energia"], (0.0, 1.0))
    return obj


def _combinar(lista, limites):
    """Junta rangos: primero los explícitos (se cortan entre sí), luego los demás de mayor a
    menor peso, solo si dejan algo en común. Si dos explícitos chocan, gana el último dicho."""
    if not lista:
        return None
    lo, hi = limites
    actual = (lo, hi)
    explicitos = [x for x in lista if x[2]]
    otros = sorted([x for x in lista if not x[2]], key=lambda x: -x[1])
    for (a, b), _p, _e in explicitos:
        n = (max(actual[0], a), min(actual[1], b))
        actual = n if n[0] <= n[1] else (a, b)
    for (a, b), _p, _e in otros:
        n = (max(actual[0], a), min(actual[1], b))
        if n[1] - n[0] >= (hi - lo) * 0.06:           # que quede un margen útil
            actual = n
    if actual == (lo, hi):
        return None
    return (round(actual[0], 3), round(actual[1], 3))


# ---------------------------------------------------------------- puntuar y buscar

def _encaje(x, rango, ancho):
    """1 dentro del rango; baja suave fuera (a `ancho` de distancia vale 0)."""
    a, b = rango
    if a <= x <= b:
        return 1.0
    d = a - x if x < a else x - b
    return max(0.0, 1.0 - d / ancho)


def puntuar(obj, r):
    """(0..1, [motivos]) de una canción para ese objetivo. Lo que no se sabe vale 0,5."""
    total, pesos, motivos = 0.0, 0.0, []
    if obj.bpm:
        bpm = r.get("bpm")
        if bpm:
            # el tempo medido a veces sale al doble o la mitad: se mira también así (con algo de castigo)
            e = max(_encaje(bpm, obj.bpm, 25), 0.85 * _encaje(bpm / 2, obj.bpm, 25),
                    0.85 * _encaje(bpm * 2, obj.bpm, 25))
            if e >= 0.99:
                motivos.append(f"{int(round(bpm))} BPM")
        else:
            e = 0.5
        total += 2.0 * e
        pesos += 2.0
    if obj.energia:
        en = r.get("energia")
        e = _encaje(en, obj.energia, 0.3) if en is not None else 0.5
        total += 2.0 * e
        pesos += 2.0
    if obj.animos:
        a = r.get("animo") or ""
        buscado = max(obj.animos.values())
        if a in obj.animos:
            e = 1.0
            motivos.append({"triste": "triste", "fiesta": "de fiesta", "romantica": "romántica"}.get(a, a))
        elif a == "" or (a == "fiesta" and "alegre" in obj.animos):
            e = 0.45 if a == "" else 0.8
        else:
            e = 0.1
        peso = 1.0 + buscado / 2
        total += peso * e
        pesos += peso
    evitada = (obj.evitar_animos and (r.get("animo") or "") in obj.evitar_animos) or \
        (obj.evitar_generos and (r.get("genero") or "") in obj.evitar_generos)
    if obj.generos:
        g = r.get("genero") or ""
        e = 1.0 if g in obj.generos else (0.4 if not g else 0.05)
        if g in obj.generos:
            motivos.append(NOMBRE_GENERO.get(g, g))
        total += 1.5 * e
        pesos += 1.5
    if pesos == 0:
        return (0.0 if evitada else 0.6), motivos
    puntos = max(0.0, min(1.0, total / pesos))
    return (puntos * 0.3 if evitada else puntos), motivos      # lo que se pidió evitar casi no entra


def buscar(frase, pares, minimo=0.55, limite=60):
    """(objetivo, [(pista, puntos, motivos)]) de tu biblioteca, de mejor a peor encaje."""
    obj = entender(frase)
    if obj.vacio():
        return obj, []
    salida = []
    for p, r in pares:
        puntos, motivos = puntuar(obj, r)
        if puntos >= minimo:
            # a igual encaje, mejor lo que sabemos (medido) y lo que te gusta
            extra = (0.02 if r.get("bpm") else 0) + (0.01 if r.get("me_gusta") else 0)
            salida.append((p, round(puntos, 3), motivos, puntos + extra))
    salida.sort(key=lambda x: -x[3])
    return obj, [(p, pt, m) for p, pt, m, _o in salida[:limite]]


def encaja_pista_nueva(obj, pista):
    """Para filtrar recomendaciones de internet (sin tempo medido): solo ánimo y género del texto."""
    from . import generos
    from .recomendador import animo_de
    a = animo_de(f"{pista.get('titulo') or ''} {pista.get('artista') or ''}")
    if a and a in obj.evitar_animos:
        return False
    g = generos.genero_de(pista)
    if g and g in obj.evitar_generos:
        return False
    if obj.generos and g and g not in obj.generos:
        return False
    return True
