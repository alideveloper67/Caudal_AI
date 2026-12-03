# -*- coding: utf-8 -*-
"""«Mis palabras»: las palabras que se guardan en el modo aprender, por idioma, en el equipo.

Se guardan en un JSON de la carpeta de datos (la misma forma que en el teléfono,
app/lib/nucleo/palabras_aprendidas.dart):

    {"v": 1, "palabras": [{"palabra", "pronunciacion", "significado", "idioma", "cancion", "artista",
                           "cuando", "repasos", "sabida"}]}

Sin cuentas ni internet. La misma palabra en el mismo idioma se guarda una sola vez (la última gana).
"""

import json
import threading
import time
from pathlib import Path

VERSION = 1
MAXIMO = 5000

IDIOMAS = {
    "ko": "Coreano", "ja": "Japonés", "zh": "Chino", "ru": "Ruso", "uk": "Ucraniano", "en": "Inglés",
    "fr": "Francés", "pt": "Portugués", "it": "Italiano", "de": "Alemán", "es": "Español", "tr": "Turco",
    "ar": "Árabe", "hi": "Hindi", "th": "Tailandés", "vi": "Vietnamita", "id": "Indonesio", "pl": "Polaco",
    "nl": "Neerlandés", "sv": "Sueco", "el": "Griego", "he": "Hebreo", "tl": "Tagalo", "bg": "Búlgaro",
    "sr": "Serbio", "ca": "Catalán", "la": "Latín",
}


def nombre_idioma(codigo):
    c = str(codigo or "").split("-")[0].lower()
    return IDIOMAS.get(c, c.upper() if c else "Otro idioma")


class PalabrasAprendidas:
    """Las palabras guardadas. `ruta`: el archivo JSON (se crea al guardar la primera)."""

    def __init__(self, ruta):
        self.ruta = Path(ruta)
        self._cerrojo = threading.Lock()
        self._lista = None
        self._oyentes = []

    # -------------------------------------------------------------- leer
    def _cargar(self):
        if self._lista is not None:
            return self._lista
        try:
            d = json.loads(self.ruta.read_text(encoding="utf-8"))
            lista = d.get("palabras") if d.get("v") == VERSION else []
            self._lista = [x for x in lista or [] if isinstance(x, dict) and x.get("palabra")]
        except (OSError, ValueError, AttributeError):
            self._lista = []
        return self._lista

    def todas(self, idioma=None):
        """Las guardadas (las más nuevas primero); con `idioma`, solo las de ese idioma."""
        with self._cerrojo:
            lista = list(self._cargar())
        if idioma:
            lista = [x for x in lista if x.get("idioma") == idioma]
        return sorted(lista, key=lambda x: -float(x.get("cuando") or 0))

    def idiomas(self):
        """[(código, cuántas)] de los idiomas con palabras, el de más palabras primero."""
        cuenta = {}
        for x in self.todas():
            cuenta[x.get("idioma") or ""] = cuenta.get(x.get("idioma") or "", 0) + 1
        return sorted(cuenta.items(), key=lambda kv: (-kv[1], kv[0]))

    def esta(self, palabra, idioma):
        k = _clave(palabra, idioma)
        return any(_clave(x["palabra"], x.get("idioma")) == k for x in self.todas())

    # -------------------------------------------------------------- escribir
    def guardar(self, palabra, idioma, pronunciacion="", significado="", cancion="", artista=""):
        """Guarda (o actualiza) una palabra. Devuelve la entrada guardada."""
        entrada = {"palabra": str(palabra).strip(), "idioma": str(idioma or "").split("-")[0],
                   "pronunciacion": str(pronunciacion or "").strip(), "significado": str(significado or "").strip(),
                   "cancion": str(cancion or ""), "artista": str(artista or ""), "cuando": time.time(),
                   "repasos": 0, "sabida": False}
        k = _clave(entrada["palabra"], entrada["idioma"])
        with self._cerrojo:
            lista = self._cargar()
            antes = next((x for x in lista if _clave(x["palabra"], x.get("idioma")) == k), None)
            if antes is not None:
                entrada["repasos"] = antes.get("repasos", 0)
                entrada["sabida"] = antes.get("sabida", False)
                lista.remove(antes)
            lista.append(entrada)
            del lista[:max(0, len(lista) - MAXIMO)]
            self._escribir(lista)
        self._avisar()
        return entrada

    def quitar(self, palabra, idioma):
        k = _clave(palabra, idioma)
        with self._cerrojo:
            lista = self._cargar()
            nueva = [x for x in lista if _clave(x["palabra"], x.get("idioma")) != k]
            if len(nueva) == len(lista):
                return False
            self._lista = nueva
            self._escribir(nueva)
        self._avisar()
        return True

    def repasada(self, palabra, idioma, sabida):
        """Anota un repaso: «la sabía» o «otra vez»."""
        k = _clave(palabra, idioma)
        with self._cerrojo:
            for x in self._cargar():
                if _clave(x["palabra"], x.get("idioma")) == k:
                    x["repasos"] = int(x.get("repasos") or 0) + 1
                    x["sabida"] = bool(sabida)
                    self._escribir(self._lista)
                    break
        self._avisar()

    def _escribir(self, lista):
        try:
            self.ruta.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.ruta.with_suffix(".tmp")
            tmp.write_text(json.dumps({"v": VERSION, "palabras": lista}, ensure_ascii=False, indent=0),
                           encoding="utf-8")
            tmp.replace(self.ruta)
        except OSError:
            pass

    # -------------------------------------------------------------- avisos
    def suscribir(self, funcion):
        self._oyentes.append(funcion)

    def _avisar(self):
        for f in list(self._oyentes):
            try:
                f()
            except Exception:  # noqa: BLE001 - un oyente roto no tumba el guardado
                pass


def _clave(palabra, idioma):
    return f"{str(idioma or '').split('-')[0]}|{str(palabra or '').strip().lower()}"


_GLOBAL = None


def de_la_app():
    """El almacén de la app (en la carpeta de datos)."""
    global _GLOBAL
    if _GLOBAL is None:
        from .config import carpeta_datos
        _GLOBAL = PalabrasAprendidas(carpeta_datos() / "palabras_aprendidas.json")
    return _GLOBAL
