# -*- coding: utf-8 -*-
"""El modo «Descubrir»: fragmentos de 15 s de canciones que aún no has oído, una tras otra (sin Qt).

A la derecha (→) va a Tus me gusta, a la izquierda (←) se salta y arriba (↑) se guarda en la cola o en una
lista. El mazo sale del recomendador: primero «Descubre para ti» de hoy y, cuando se acaba, canciones
parecidas a las que te gustaron aquí (o a tus me gusta). Lo que ya pasó por Descubrir no vuelve (clave
«descubrir_vistas» de la colección). Misma lógica que en el teléfono (app/lib/nucleo/descubrir.dart).
La ventana está en ui/descubrir.py."""

import random

CLAVE_VISTAS = "descubrir_vistas"
TOPE_VISTAS = 800
SEGUNDOS = 15
MINIMO_MAZO = 4


def id_de(p):
    return str((p or {}).get("video_id") or "")


def pista_lista(p):
    """La canción lista para la colección (con su clave aunque venga sin ella)."""
    v = id_de(p)
    if (p or {}).get("clave") or not v:
        return p
    return {**p, "clave": f"yt:{v}"}


def nuevas(candidatas, vistas=(), oidas=(), fuera=()):
    """Las que sirven: con video, sin repetir, no oídas, no vistas aquí y que no están ya en el mazo."""
    vistas, oidas, fuera = set(vistas), set(oidas), set(fuera)
    salida, puestos = [], set()
    for p in candidatas or []:
        v = id_de(p)
        if not v or v in vistas or v in oidas or v in fuera or v in puestos:
            continue
        puestos.add(v)
        salida.append(pista_lista(p))
    return salida


def inicio(p):
    """El segundo donde empieza el fragmento: hacia un tercio de la canción (donde suele estar el estribillo)."""
    from .historias import inicio_sugerido
    try:
        dur = int(float((p or {}).get("duracion") or 0))
    except (TypeError, ValueError):
        dur = 0
    if dur <= 0:
        return 45
    return inicio_sugerido(dur, [])


class Fuentes:
    """De dónde salen las canciones (se cambian en las pruebas). Todas bloquean: llamarlas en segundo plano."""

    def __init__(self, col):
        self.col = col

    def de_hoy(self):
        from . import recomendador
        mix = recomendador.descubrir(self.col) or {}
        return [dict(p) for p in mix.get("pistas") or [] if isinstance(p, dict)]

    def parecidas(self, semilla):
        from . import recomendador
        mix = recomendador.similares(self.col, semilla) or {}
        return [dict(p) for p in mix.get("pistas") or [] if isinstance(p, dict)]

    def oidas(self):
        from . import recomendador
        return set(recomendador.gusto(self.col).oidas)

    def me_gusta(self):
        try:
            return list(self.col.lista_me_gusta())[:40]
        except Exception:  # noqa: BLE001
            return []

    def leer_vistas(self):
        v = self.col.estado(CLAVE_VISTAS, None)
        l = v.get("ids") if isinstance(v, dict) else v
        return [str(x) for x in (l or [])]

    def guardar_vistas(self, vistas):
        self.col.guardar_estado(CLAVE_VISTAS, {"ids": list(vistas)})

    def anotar_salto(self, pista):
        from . import recomendador
        recomendador.anotar_salto(self.col, pista)


class Mazo:
    """La canción de arriba (`actual`) y las que vienen."""

    def __init__(self, fuentes, azar=None):
        self.f = fuentes
        self.azar = azar or random.Random()
        self.mazo = []
        self.vistas = []
        self.oidas = set()
        self.semillas = []
        self.semillas_usadas = set()
        self.preparado = False
        self.pasadas = 0
        self.gustadas = 0

    @property
    def actual(self):
        return self.mazo[0] if self.mazo else None

    @property
    def siguiente(self):
        return self.mazo[1] if len(self.mazo) > 1 else None

    def _fuera(self):
        return {id_de(p) for p in self.mazo}

    def preparar(self):
        """Lee lo visto y lo oído y arma el mazo. True si hay algo que sonar. Bloquea."""
        try:
            self.vistas = list(self.f.leer_vistas())
        except Exception:  # noqa: BLE001
            self.vistas = []
        try:
            self.oidas = set(self.f.oidas())
        except Exception:  # noqa: BLE001
            self.oidas = set()
        try:
            self.mazo.extend(nuevas(self.f.de_hoy(), self.vistas, self.oidas, self._fuera()))
        except Exception:  # noqa: BLE001 - sin red: se busca por otro lado
            pass
        self.preparado = True
        if len(self.mazo) < MINIMO_MAZO:
            self.rellenar()
        return bool(self.mazo)

    def rellenar(self):
        """Busca más canciones parecidas a una semilla. Bloquea."""
        for _ in range(3):
            if len(self.mazo) >= MINIMO_MAZO:
                break
            semilla = self._semilla()
            if semilla is None:
                break
            try:
                mas = nuevas(self.f.parecidas(semilla), self.vistas, self.oidas, self._fuera())
                self.mazo.extend(mas[:25])
            except Exception:  # noqa: BLE001
                continue

    def _semilla(self):
        for s in reversed(self.semillas):
            v = id_de(s)
            if v not in self.semillas_usadas:
                self.semillas_usadas.add(v)
                return s
        try:
            gustan = [p for p in self.f.me_gusta() if id_de(p) and id_de(p) not in self.semillas_usadas]
        except Exception:  # noqa: BLE001
            return None
        if not gustan:
            return None
        s = gustan[self.azar.randrange(min(len(gustan), 12))]
        self.semillas_usadas.add(id_de(s))
        return s

    def quitar(self, como):
        """La de arriba se va («me_gusta», «saltar» o «guardar»): se recuerda para no volver a mostrarla.
        No toca la red: devuelve la pista que se fue (o None)."""
        if not self.mazo:
            return None
        p = self.mazo.pop(0)
        self.pasadas += 1
        v = id_de(p)
        if v in self.vistas:
            self.vistas.remove(v)
        self.vistas.append(v)
        del self.vistas[:-TOPE_VISTAS]
        if como in ("me_gusta", "guardar"):
            self.semillas.append(p)
        if como == "me_gusta":
            self.gustadas += 1
        return p

    def despues_de_quitar(self, p, como):
        """Lo que puede tardar tras quitar una: guardar lo visto, anotar el salto y buscar más. Bloquea."""
        try:
            self.f.guardar_vistas(list(self.vistas))
        except Exception:  # noqa: BLE001
            pass
        if como == "saltar" and p is not None:
            try:
                self.f.anotar_salto(p)
            except Exception:  # noqa: BLE001
                pass
        if len(self.mazo) < MINIMO_MAZO:
            self.rellenar()
        return len(self.mazo)
