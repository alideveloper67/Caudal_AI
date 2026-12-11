# -*- coding: utf-8 -*-
"""«Mascotitas» del reproductor: un personajito que camina sobre la barra de progreso.

Exclusivo de las cuentas «Donador de Caudal» y «Fundador de Caudal»: usa el mismo permiso que
el fondo (lo decide el servidor, aquí solo se lee `ctx.fondo.puede`). La elegida se guarda en la
carpeta de la cuenta, para que aparezca al abrir Caudal sin esperar a la red.
"""

import json
import os
import sys
import time
from pathlib import Path

from PySide6.QtCore import QObject, Signal
from PySide6.QtGui import QPixmap

from .config import carpeta_perfil


def _carpeta_arte():
    base = Path(getattr(sys, "_MEIPASS", "")) / "descargador" if getattr(sys, "frozen", False) else Path(__file__).parent
    return base / "mascotas"


ARTE = _carpeta_arte()
_PIXMAPS = {}


# el catálogo se lee una vez y se guarda en memoria: la barra lo consultaba en cada cuadro
# (decenas de veces por segundo). Se vuelve a leer solo si cambia el archivo (o la carpeta ARTE).
_CATALOGO = {"ruta": None, "huella": None, "mirado": 0.0, "lista": [], "indice": {}, "version": 0}
MIRAR_CADA = 60.0     # segundos entre comprobaciones del archivo (preguntar al disco cada segundo, en el
                      # hilo que pinta, llegó a parar la interfaz 220 ms con el disco ocupado)


def _catalogo_vivo():
    ruta = ARTE / "catalogo.json"
    c = _CATALOGO
    if c["ruta"] != str(ruta):
        _releer_catalogo(ruta)          # la primera vez (o otra carpeta): hace falta ya
        return c
    ahora = time.monotonic()
    if ahora - c["mirado"] >= MIRAR_CADA and not c.get("mirando"):
        # La comprobación va en un hilo: aunque sea cada minuto, un os.stat con el disco de platos
        # dormido paró la ventana 33 s dentro de un paintEvent (trabones.txt del 11/12). Mientras
        # tanto se sigue pintando con lo que ya hay.
        c["mirado"] = ahora
        c["mirando"] = True
        import threading
        threading.Thread(target=_releer_catalogo, args=(ruta,), name="mascotas-catalogo", daemon=True).start()
    return c


def _releer_catalogo(ruta):
    c = _CATALOGO
    try:
        _releer_catalogo_ya(ruta)
    finally:
        c["mirando"] = False


def _releer_catalogo_ya(ruta):
    c = _CATALOGO
    try:
        st = os.stat(ruta)
        huella = (st.st_mtime_ns, st.st_size)
    except OSError:
        huella = None
    c["mirado"] = time.monotonic()
    if c["ruta"] == str(ruta) and huella == c["huella"]:
        return c
    lista = []
    if huella is not None:
        try:
            datos = json.loads(ruta.read_text(encoding="utf-8"))
            lista = [m for m in datos if isinstance(m, dict) and m.get("clave")]
        except (OSError, ValueError, TypeError):
            lista = []
    c.update(ruta=str(ruta), huella=huella, lista=lista,
             indice={m["clave"]: m for m in reversed(lista)}, version=c["version"] + 1)
    return c


# ---------------------------------------------------------------- mascotitas propias
# Las que el equipo de Caudal (la cuenta que revisa la música) crea con sus imágenes desde la app del
# teléfono: viven en la nube (supabase/mascotas_propias.sql) y aquí se bajan a la carpeta de la cuenta
# (hoja + personaje grande) para verse sin red. Mismas claves que en el teléfono: «propia_<id>».
_PROPIAS = {"lista": [], "indice": {}, "version": 0}


def _carpeta_propias():
    c = carpeta_perfil() / "mascotas_propias"
    try:
        c.mkdir(parents=True, exist_ok=True)
    except OSError:
        pass
    return c


def ficha_propia(fila):
    """La ficha de catálogo de una fila de `mascotas_propias_ver` (None si no sirve)."""
    if not isinstance(fila, dict) or not fila.get("id") or not fila.get("hoja"):
        return None
    def entero(k, defecto):
        try:
            return int(fila.get(k) or defecto)
        except (TypeError, ValueError):
            return defecto
    para_todos = fila.get("para_todos") is True
    return {
        "clave": "propia_%s" % fila["id"],
        "nombre": str(fila.get("nombre") or "Mi mascotita"),
        "origen": "Hecha por el equipo de Caudal",
        "ancho": entero("ancho", 48), "alto": entero("alto", 50),
        "cuadros": max(2, entero("cuadros", 4)), "densidad": max(1, entero("densidad", 4)),
        "arcoiris": False, "estela": "",
        "solo_cuentas": [] if para_todos else [str(fila.get("user_id") or "")],
        "propia": True, "mia": fila.get("mia") is True, "para_todos": para_todos,
        "hoja": str(fila["hoja"]), "grande": str(fila.get("grande") or ""),
    }


def poner_propias(fichas):
    """Cambia la lista de propias (las de la nube) y avisa al catálogo."""
    lista = [f for f in fichas if f]
    _PROPIAS.update(lista=lista, indice={m["clave"]: m for m in lista}, version=_PROPIAS["version"] + 1)
    for m in lista:
        _PIXMAPS.pop(m["clave"], None)


def ruta_hoja(clave):
    """El PNG de la hoja: el de la app o, si es propia, el bajado a la carpeta de la cuenta."""
    if clave in _PROPIAS["indice"]:
        return _carpeta_propias() / f"{clave}.png"
    return ARTE / f"{clave}.png"


def ruta_grande(clave):
    """El personaje grande (para el fondo) de una propia ya bajada, o None."""
    if clave not in _PROPIAS["indice"]:
        return None
    p = _carpeta_propias() / f"{clave}_grande.png"
    return p if p.exists() else None


def _leer_propias_guardadas():
    try:
        datos = json.loads((_carpeta_propias() / "propias.json").read_text(encoding="utf-8"))
        poner_propias([ficha_propia(f) for f in datos if isinstance(f, dict)])
    except Exception:  # noqa: BLE001 - sin copia: se queda vacío hasta que llegue la nube
        poner_propias([])


def traer_propias(sesion, descargar=None):
    """(Bloquea; va en segundo plano) Trae de la nube las propias, baja las imágenes que falten y
    guarda la copia local. Devuelve la lista de filas, o None si no hay red o el servidor aún no
    tiene la tabla (entonces se queda lo guardado)."""
    from . import social as S
    try:
        filas = sesion.rpc("mascotas_propias_ver") or []
    except Exception:  # noqa: BLE001
        return None
    if descargar is None:
        import requests

        def descargar(url):
            r = requests.get(url, timeout=20)
            r.raise_for_status()
            return r.content
    carpeta = _carpeta_propias()
    buenas = []
    for f in filas:
        m = ficha_propia(f)
        if m is None:
            continue
        try:
            for ruta, nombre in ((m["hoja"], f"{m['clave']}.png"), (m["grande"], f"{m['clave']}_grande.png")):
                destino = carpeta / nombre
                if ruta and not destino.exists():
                    destino.write_bytes(descargar(S.url_publica("avatares", ruta)))
            buenas.append(f)
        except Exception:  # noqa: BLE001 - la que no se pudo bajar se intenta la próxima vez
            continue
    try:
        (carpeta / "propias.json").write_text(json.dumps(buenas, ensure_ascii=False), encoding="utf-8")
    except OSError:
        pass
    return buenas


def olvidar_catalogo():
    """Fuerza a releer el catálogo en la próxima consulta."""
    _CATALOGO.update(ruta=None, huella=None, mirado=0.0)


def catalogo():
    """Las mascotas disponibles: [{clave, nombre, origen, ancho, alto, arcoiris}] (las propias primero)."""
    return list(_PROPIAS["lista"]) + list(_catalogo_vivo()["lista"])


def cuenta_id(ctx):
    """El id (en la nube) de la cuenta que está dentro, o ''."""
    return str((getattr(ctx, "cuenta", None) or {}).get("id") or "")


def cuenta_usuario(ctx):
    """El usuario de la cuenta que está dentro (en minúsculas), o ''."""
    return str((getattr(ctx, "cuenta", None) or {}).get("usuario") or "").strip().lower()


def es_de(m, ctx):
    """¿Esta mascota es de la cuenta que está dentro? Las de todos, sí; las exclusivas, por id o por usuario."""
    if not es_exclusiva(m):
        return True
    yo, usuario = cuenta_id(ctx), cuenta_usuario(ctx)
    usuarios = [str(u).lower() for u in (m.get("solo_usuarios") or [])]
    return (bool(yo) and yo in cuentas_de(m)) or (bool(usuario) and usuario in usuarios)


def cuentas_de(m):
    """Las cuentas (ids en la nube) dueñas de una mascota exclusiva (campo `solo_cuentas`); [] si es de todos."""
    m = m or {}
    lista = m.get("solo_cuentas") or ([m["solo_cuenta"]] if m.get("solo_cuenta") else [])
    return [str(x) for x in lista if x]


def es_exclusiva(m):
    """Mascota solo de unas cuentas."""
    return bool(cuentas_de(m))


def disponible_para(m, cuenta):
    """Las de todos, y las exclusivas solo para sus cuentas."""
    return bool(m) and (not es_exclusiva(m) or cuenta in cuentas_de(m))


def catalogo_de(ctx):
    """Lo que esta cuenta puede ver: sin las exclusivas de otras cuentas."""
    return [m for m in catalogo() if es_de(m, ctx)]


def por_clave(clave):
    if not clave:
        return None
    return _PROPIAS["indice"].get(clave) or _catalogo_vivo()["indice"].get(clave)


def estela_hoja(clave):
    """QPixmap de la estela (2 variantes de 11x11 lado a lado) o None."""
    k = "estela_" + clave
    if k in _PIXMAPS:
        return _PIXMAPS[k]
    pm = QPixmap(str(ARTE / f"{clave}.png".replace(clave, k)))
    _PIXMAPS[k] = None if pm.isNull() else pm
    return _PIXMAPS[k]


def num_cuadros(datos):
    """Cuántos cuadros de animación trae la hoja de una mascota (campo `cuadros` del catálogo; por defecto 2)."""
    try:
        return max(2, int((datos or {}).get("cuadros", 2)))
    except (TypeError, ValueError):
        return 2


def densidad(datos):
    """Píxeles de la hoja por píxel en pantalla (campo `densidad`; por defecto 1). Con 2 la mascota se ve
    igual de grande pero con el doble de detalle."""
    try:
        return max(1, int((datos or {}).get("densidad", 1)))
    except (TypeError, ValueError):
        return 1


def cuadros(clave):
    """Los cuadros de la animación como QPixmap (2 o más, lado a lado en la hoja), o None si no existe el dibujo."""
    if clave in _PIXMAPS:
        return _PIXMAPS[clave]
    hoja = QPixmap(str(ruta_hoja(clave)))
    if hoja.isNull():
        if clave not in _PROPIAS["indice"]:      # una propia que aún se baja: no se recuerda el fallo
            _PIXMAPS[clave] = None
        return None
    n = num_cuadros(por_clave(clave))
    ancho = hoja.width() // n
    res = tuple(hoja.copy(i * ancho, 0, ancho, hoja.height()) for i in range(n))
    _PIXMAPS[clave] = res
    return res


class GestorMascota(QObject):
    cambiada = Signal()

    def __init__(self, ctx, padre=None):
        super().__init__(padre)
        self.ctx = ctx
        self.clave = ""
        self.en_fondo = True
        _leer_propias_guardadas()
        self._cargar()
        fondo = getattr(ctx, "fondo", None)
        if fondo is not None:
            fondo.permiso_cambiado.connect(lambda _p: self.cambiada.emit())

    @staticmethod
    def _archivo():
        return carpeta_perfil() / "mascota.json"

    def _cargar(self):
        try:
            datos = json.loads(self._archivo().read_text(encoding="utf-8"))
            clave = str(datos.get("clave") or "")
            self.en_fondo = datos.get("en_fondo", True) is not False
        except Exception:  # noqa: BLE001
            clave = ""
        # una propia aún sin bajar se recuerda igual (llega con la nube)
        self.clave = clave if (por_clave(clave) or clave.startswith("propia_")) else ""

    def _guardar(self):
        try:
            self._archivo().write_text(json.dumps({"clave": self.clave, "en_fondo": self.en_fondo},
                                                  ensure_ascii=False), encoding="utf-8")
        except OSError:
            pass

    @property
    def puede(self):
        return bool(getattr(getattr(self.ctx, "fondo", None), "puede", False))

    def puede_elegir(self, clave):
        """Las de siempre: donadores y fundadores. Una exclusiva: solo su cuenta (aunque no sea donadora)."""
        m = por_clave(clave)
        if not m:
            return False
        if es_exclusiva(m):
            return es_de(m, self.ctx)
        return self.puede

    @property
    def tiene_exclusivas(self):
        """Esta cuenta tiene alguna mascota solo suya."""
        return any(es_exclusiva(m) and es_de(m, self.ctx) for m in catalogo())

    @property
    def activa(self):
        return bool(self.clave) and self.puede_elegir(self.clave)

    def elegir(self, clave):
        """Pone la mascota (o la quita con ''). Devuelve False si la cuenta no puede."""
        clave = clave if por_clave(clave) else ""
        if clave and not self.puede_elegir(clave):
            return False
        if clave == self.clave:
            return True
        self.clave = clave
        self._guardar()
        self.cambiada.emit()
        return True

    def sincronizar_propias(self):
        """Trae las mascotitas propias de la nube sin frenar la ventana; al llegar, se repinta."""
        sesion = (getattr(self.ctx, "cuenta", None) or {}).get("sesion")
        if sesion is None:
            return
        from .hilos import en_segundo_plano

        def listo(filas):
            if filas is None:
                return
            poner_propias([ficha_propia(f) for f in filas])
            self._datos_cache = None
            self.cambiada.emit()
        en_segundo_plano(traer_propias, sesion, ok=listo, error=lambda _e: None, lento=True)

    def poner_en_fondo(self, si):
        self.en_fondo = bool(si)
        self._guardar()
        self.cambiada.emit()

    def personaje_fondo(self):
        """La imagen grande de la mascotita propia elegida, para el personaje del fondo (o None)."""
        if not self.en_fondo or not self.activa or not self.clave.startswith("propia_"):
            return None
        return ruta_grande(self.clave)

    def datos(self):
        """La mascota activa (o None). Se recuerda mientras no cambie nada de lo que la decide:
        la barra la pide en cada cuadro."""
        clave_cache = (self.clave, self.puede, cuenta_id(self.ctx), cuenta_usuario(self.ctx),
                       _catalogo_vivo()["version"], _PROPIAS["version"])
        cache = getattr(self, "_datos_cache", None)
        if cache is not None and cache[0] == clave_cache:
            return cache[1]
        valor = por_clave(self.clave) if self.activa else None
        self._datos_cache = (clave_cache, valor)
        return valor


COLORES_ARCOIRIS = ("#ff0000", "#ff9900", "#ffff00", "#33ff00", "#0099ff", "#6633ff")


_REDUCIDAS = {}
_EN_HILO = {}                 # (clave, i, ancho, alto) -> QImage ya reducida en un hilo (falta pasarla a QPixmap)
_PREPARANDO = set()           # claves que un hilo está reduciendo ahora


def preparar_reducidas(datos, ancho, alto):
    """Reduce todos los cuadros de una mascota grande en un hilo (QImage se puede usar fuera de la interfaz).
    Hacerlo al pintar paraba el karaoke más de medio segundo la primera vez."""
    import threading
    clave = (datos or {}).get("clave")
    if not clave or clave in _PREPARANDO or ancho <= 0 or alto <= 0:
        return
    _PREPARANDO.add(clave)

    def trabajo():
        try:
            from PySide6.QtCore import Qt
            from PySide6.QtGui import QImage
            hoja = QImage(str(ruta_hoja(clave)))
            if hoja.isNull() or hoja.height() <= alto * 2:
                return
            n = num_cuadros(por_clave(clave))
            a = hoja.width() // n
            for i in range(n):
                _EN_HILO[(clave, i, ancho, alto)] = hoja.copy(i * a, 0, a, hoja.height()).scaled(
                    ancho, alto, Qt.IgnoreAspectRatio, Qt.SmoothTransformation)
        except Exception:  # noqa: BLE001 - se reducirá al pintar, como antes
            pass
        finally:
            _PREPARANDO.discard(clave)
    threading.Thread(target=trabajo, name="mascota-reducir", daemon=True).start()


def _reducida(clave, i, pm, ancho, alto, dpr):
    """El cuadro `i` reducido con filtro de calidad a `ancho`×`alto` píxeles reales (se guarda: la barra lo
    pide en cada cuadro). Si no hace falta reducir más de 2:1, se devuelve tal cual."""
    if ancho <= 0 or alto <= 0 or pm.height() <= alto * 2:
        return pm
    clave_c = (clave, i, ancho, alto)
    r = _REDUCIDAS.get(clave_c)
    if r is None:
        from PySide6.QtCore import Qt
        from PySide6.QtGui import QPixmap
        if len(_REDUCIDAS) > 256:
            _REDUCIDAS.clear()
        img = _EN_HILO.pop(clave_c, None)
        if img is None and clave in _PREPARANDO:
            return pm                     # un hilo la está reduciendo: mientras, la de siempre (un instante)
        if img is None:
            img = pm.toImage().scaled(ancho, alto, Qt.IgnoreAspectRatio, Qt.SmoothTransformation)
        r = QPixmap.fromImage(img)
        r.setDevicePixelRatio(dpr)
        _REDUCIDAS[clave_c] = r
    return r


def pintar(p, datos, x, y, margen, ancho_total, cuadro, fase, escala=1, gorro=False):
    """Dibuja la mascota con los pies sobre la línea `y`, centrada en `x`.

    La usan la barra del reproductor y la vista previa de Ajustes, para que se vean igual.
    """
    from PySide6.QtCore import QRectF
    from PySide6.QtGui import QColor, QPainter
    cuadros_ = cuadros(datos["clave"])
    if not cuadros_:
        return
    w, h = datos["ancho"] * escala, datos["alto"] * escala
    izq = max(0.0, min(x - w / 2, ancho_total - w))
    arriba = y - h + 1 * escala
    p.setRenderHint(QPainter.Antialiasing, False)
    p.setRenderHint(QPainter.SmoothPixmapTransform, False)
    if datos.get("arcoiris"):
        # la estela de arcoíris de Nyan Cat: seis franjas con un vaivén suave
        fino = 3 * escala
        base = arriba + h * 0.30
        xi = margen
        fin = izq + w * 0.25
        while xi < fin:
            onda = escala * (1 if int((xi - margen) / (5 * escala) + fase) % 2 else 0)
            for i, col in enumerate(COLORES_ARCOIRIS):
                p.fillRect(QRectF(xi, base + i * fino + onda, min(2 * escala, fin - xi) + 0.5, fino), QColor(col))
            xi += 2 * escala
    elif datos.get("estela"):
        _pintar_estela(p, datos["clave"], x, y, margen, w, h, fase, escala)
    pm = cuadros_[cuadro % len(cuadros_)]
    # hoja con más detalle que la pantalla (densidad 2 o 4 en una pantalla al 100 %): se reduce suave para no
    # perder trazos; si la pantalla tiene densidad suficiente se dibuja nítido, píxel a píxel
    dpr = p.device().devicePixelRatioF() if p.device() is not None else 1.0
    reducir = densidad(datos) > 1 and dpr < densidad(datos)
    if reducir:
        # a más de 2:1 el filtro bilineal del pintor se salta píxeles (sale granulado): se reduce una vez con
        # el filtro bueno al tamaño real en pantalla y se guarda
        pm = _reducida(datos["clave"], cuadro % len(cuadros_), pm, round(w * dpr), round(h * dpr), dpr)
        p.setRenderHint(QPainter.SmoothPixmapTransform, True)
    p.drawPixmap(QRectF(izq, arriba, w, h), pm, QRectF(pm.rect()))
    if reducir:
        p.setRenderHint(QPainter.SmoothPixmapTransform, False)
    if gorro:
        # cumpleaños de la persona: gorrito de fiesta sobre la cabeza
        from .ui.cumpleanos_ui import pintar_gorro
        p.setOpacity(1.0)
        pintar_gorro(p, izq + w / 2 + w * 0.05, arriba + h * 0.1, w * 0.34)
        p.setRenderHint(QPainter.Antialiasing, False)


def _pintar_estela(p, clave, x, y, margen, w, h, fase, escala):
    """El detallito de cada mascota (corazones, estrellas, hojas…) que va quedando atrás y se desvanece.
    No guarda nada: se calcula de la posición, así también se ve bien al saltar a otro punto."""
    import math
    from PySide6.QtCore import QRectF
    hoja = estela_hoja(clave)
    if hoja is None:
        return
    n, paso = 7, 21 * escala
    centro = x - w * 0.32
    for i in range(n):
        px = centro - (i + 1) * paso
        if px < margen:
            break
        vida = 1.0 - i / n
        tam = (18 * escala) * (0.6 + 0.4 * vida)
        vaiven = math.sin(fase * 0.9 + i * 1.3) * 3 * escala
        py = y - h * 0.42 + vaiven - (1 - vida) * 3 * escala
        var = (i + int(fase)) % 2
        p.setOpacity(0.25 + 0.75 * vida)
        p.drawPixmap(QRectF(px - tam / 2, py - tam / 2, tam, tam), hoja, QRectF(var * 11, 0, 11, 11))
    p.setOpacity(1.0)
