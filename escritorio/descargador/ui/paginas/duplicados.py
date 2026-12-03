# -*- coding: utf-8 -*-
"""Canciones repetidas por su sonido: grupos con su parecido, duración y de dónde viene cada una.
Se propone conservar la mejor (el archivo descargado, la de más calidad) y quitar SOLO las que son
la misma grabación; las versiones en vivo o remasterizadas se enseñan, pero deciden tú."""

import threading

from PySide6.QtCore import QObject, Qt, Signal
from PySide6.QtWidgets import (QCheckBox, QFrame, QHBoxLayout, QLabel, QMenu, QProgressBar, QPushButton,
                               QVBoxLayout, QWidget)

from ... import huella_acustica as HA
from ...hilos import en_segundo_plano
from .. import iconos
from ..componentes import BotonIcono, Pagina, SinResultados, formato_tiempo
from ..estilos import C


class _Avance(QObject):
    paso = Signal(int, int, str)


def _origen_internet(p):
    """La dirección del audio de una canción que solo está en internet (la más ligera)."""
    from ... import catalogo
    if not p.get("video_id"):
        return None, None
    try:
        f = catalogo.resolver(p["video_id"], modo="audio", calidad="ahorro")
    except Exception:  # noqa: BLE001
        return None, None
    f = dict(f or {})
    return f.get("audio_url") or f.get("url"), f.get("cabeceras")


def analizar(col, cache, incluir_internet, avance=None, parar=None, exe=None, origen_internet=_origen_internet):
    """El trabajo de fondo: huellas de lo tuyo (de la caché o calculándolas) y los grupos.
    Devuelve {'items', 'grupos', 'solo_internet', 'sin_analizar', 'fallidas'}."""
    copiar = getattr(col, "copia_de_lectura", None)
    propia = copiar() if copiar is not None and str(getattr(col, "archivo", "")) != ":memory:" else None
    c = propia or col
    try:
        canciones = HA.canciones_propias(c)
        archivos = {p["clave"]: HA.archivo_de(c, p) for p in canciones}
    finally:
        if propia is not None:
            propia.con.close()
    exe = exe or HA.ffmpeg_exe()
    items, fallidas, sin_analizar = [], 0, 0
    total = len(canciones)
    for k, p in enumerate(canciones):
        if parar is not None and parar.is_set():
            break
        clave = p["clave"]
        guardada = cache.leer(clave)
        if guardada is None:
            archivo = archivos.get(clave)
            if archivo:
                if avance:
                    avance(k, total, f"Escuchando «{p.get('titulo') or ''}»")
                r = HA.calcular(archivo, exe)
                origen = "archivo"
            elif incluir_internet and p.get("video_id"):
                if avance:
                    avance(k, total, f"Escuchando por internet «{p.get('titulo') or ''}»")
                url, cab = origen_internet(p)
                r = HA.calcular(url, exe, cabeceras=cab) if url else None
                origen = "internet"
            else:
                sin_analizar += 1
                continue
            if r is None:
                fallidas += 1
                continue
            cache.guardar(clave, r[0], r[1], r[2], origen)
            guardada = {"duracion": r[0], "contorno": r[1], "huella": r[2], "origen": origen}
        items.append(dict(p, huella=guardada["huella"], contorno=guardada["contorno"],
                          duracion=p.get("duracion") or guardada["duracion"], titulo_n=HA.titulo_normal(p),
                          _origen=p.get("_origen") or guardada.get("origen") or ""))
    if avance:
        avance(total, total, "Comparando…")

    def comparando(i, n):
        if avance and (i % 25 == 0 or i == n):
            avance(i, n, "Comparando las que podrían ser iguales…")
    grupos = HA.agrupar(items, al_avanzar=comparando)
    solo_internet = sum(1 for p in canciones if p.get("_origen") == "internet" and cache.leer(p["clave"]) is None)
    return {"items": items, "grupos": grupos, "solo_internet": solo_internet if not incluir_internet else 0,
            "sin_analizar": sin_analizar, "fallidas": fallidas, "total": total}


def acciones_con(grupo, items, conservar):
    """{indice: 'conservar'|'quitar'|'otra_version'} tomando `conservar` como la que se queda."""
    salida = {}
    for i in grupo["miembros"]:
        if i == conservar:
            salida[i] = "conservar"
            continue
        par = HA.parecido_entre(grupo, i, conservar)
        if par is None:
            par = min(r["parecido"] for k, r in grupo["parecidos"].items() if i in k)
        salida[i] = "quitar" if par >= HA.MISMA_GRABACION else "otra_version"
    return salida


def parecido_con(grupo, i, conservar):
    par = HA.parecido_entre(grupo, i, conservar)
    if par is None:
        vals = [r["parecido"] for k, r in grupo["parecidos"].items() if i in k]
        par = min(vals) if vals else 0.0
    return par


# ================================================================ un grupo

class TarjetaGrupo(QFrame):
    def __init__(self, pagina, grupo, items, padre=None):
        super().__init__(padre)
        self.pagina = pagina
        self.ctx = pagina.ctx
        self.grupo = grupo
        self.items = items
        mejor, _acc = HA.proponer(grupo, items, self.ctx.coleccion.me_gusta, self._escuchas)
        self.conservar = mejor
        self.setObjectName("grupo_rep")
        self.setStyleSheet(f"QFrame#grupo_rep{{background:{C['superficie2']};border-radius:12px;}}")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(18, 14, 18, 14)
        self.v.setSpacing(6)
        self.cabeza = QLabel("")
        self.cabeza.setStyleSheet("font-size:15px;font-weight:800;")
        self.v.addWidget(self.cabeza)
        self.sub = QLabel("")
        self.sub.setObjectName("secundario")
        self.sub.setWordWrap(True)
        self.v.addWidget(self.sub)
        self.filas = QVBoxLayout()
        self.filas.setSpacing(2)
        self.v.addLayout(self.filas)
        pie = QHBoxLayout()
        pie.setSpacing(8)
        pie.addStretch(1)
        self.bt_quitar = QPushButton("  Quitar las marcadas")
        self.bt_quitar.setObjectName("contorno")
        self.bt_quitar.setIcon(iconos.icono("papelera", 15, C["texto"]))
        self.bt_quitar.setCursor(Qt.PointingHandCursor)
        self.bt_quitar.clicked.connect(self._menu_quitar)
        pie.addWidget(self.bt_quitar)
        self.v.addLayout(pie)
        self.casillas = {}
        self._pintar()

    def _escuchas(self, clave):
        f = self.ctx.coleccion.con.execute("SELECT COUNT(*) n FROM reproducciones WHERE clave = ?",
                                           (clave,)).fetchone()
        return f["n"] if f else 0

    def _pintar(self):
        while self.filas.count():
            w = self.filas.takeAt(0).widget()
            if w is not None:
                w.deleteLater()
        acciones = acciones_con(self.grupo, self.items, self.conservar)
        iguales = sum(1 for a in acciones.values() if a == "quitar")
        n = len(self.grupo["miembros"])
        if iguales == n - 1:
            self.cabeza.setText(f"La misma grabación · {n} copias")
            self.sub.setText("Suenan igual aunque tengan otro nombre o sean otra subida.")
        elif iguales:
            self.cabeza.setText(f"{iguales + 1} copias iguales y {n - iguales - 1} "
                                f"{'versión parecida' if n - iguales - 1 == 1 else 'versiones parecidas'}")
            self.sub.setText("Las parecidas pueden ser en vivo, remasterizadas u otra mezcla: no se marcan solas.")
        else:
            self.cabeza.setText(f"Versiones parecidas · {n}")
            self.sub.setText("No suenan igual: pueden ser en vivo, remasterizadas u otra mezcla. Escúchalas y decide.")
        self.casillas = {}
        col = self.ctx.coleccion
        orden = [self.conservar] + [i for i in self.grupo["miembros"] if i != self.conservar]
        for i in orden:
            p = self.items[i]
            fila = QWidget()
            h = QHBoxLayout(fila)
            h.setContentsMargins(0, 4, 0, 4)
            h.setSpacing(10)
            casilla = QCheckBox()
            casilla.setToolTip("Marcar para quitar")
            casilla.setChecked(acciones[i] == "quitar")
            casilla.setEnabled(i != self.conservar)
            self.casillas[i] = casilla
            h.addWidget(casilla)
            play = BotonIcono("reproducir", 16, "Escuchar para comparar", 30)
            play.clicked.connect(lambda _=False, p=p: self.ctx.reproducir_pista(p))
            h.addWidget(play)
            textos = QVBoxLayout()
            textos.setSpacing(0)
            t = QLabel(p.get("titulo") or "Sin título")
            t.setStyleSheet("font-size:14px;font-weight:700;")
            textos.addWidget(t)
            donde = []
            if col.me_gusta(p.get("clave")):
                donde.append("Me gusta")
            n_listas = len(col.listas_con(p.get("clave")))
            if n_listas:
                donde.append(f"{n_listas} {'lista' if n_listas == 1 else 'listas'}")
            artista = p.get("artista") or ""
            s = QLabel(" · ".join([x for x in [artista] + donde if x]))
            s.setObjectName("secundario")
            textos.addWidget(s)
            h.addLayout(textos, 1)
            dur = QLabel(formato_tiempo(p.get("duracion") or 0))
            dur.setObjectName("secundario")
            dur.setFixedWidth(48)
            h.addWidget(dur)
            local = p.get("_origen") == "archivo" or bool(p.get("archivo"))
            fuente = QLabel("Archivo" if local else "Internet")
            fuente.setAlignment(Qt.AlignCenter)
            fuente.setFixedWidth(76)
            fuente.setStyleSheet(f"background:{C['superficie3']};border-radius:9px;padding:3px 8px;"
                                 f"font-size:12px;font-weight:700;color:{C['acento'] if local else C['texto2']};")
            h.addWidget(fuente)
            if i == self.conservar:
                estado = QLabel("Se conserva")
                estado.setStyleSheet(f"color:{C['exito']};font-weight:800;")
            else:
                par = parecido_con(self.grupo, i, self.conservar)
                igual = acciones[i] == "quitar"
                estado = QLabel(f"{round(par * 100)} % · {'misma grabación' if igual else 'otra versión'}")
                estado.setStyleSheet(f"color:{C['texto'] if igual else C['aviso']};font-weight:700;")
            estado.setFixedWidth(190)
            h.addWidget(estado)
            quedar = QPushButton("Conservar esta")
            quedar.setObjectName("enlace")
            quedar.setCursor(Qt.PointingHandCursor)
            quedar.setVisible(i != self.conservar)
            quedar.setFixedWidth(118)
            quedar.clicked.connect(lambda _=False, i=i: self._conservar(i))
            h.addWidget(quedar)
            if i == self.conservar:
                h.addSpacing(118 + 10)
            self.filas.addWidget(fila)

    def _conservar(self, i):
        self.conservar = i
        self._pintar()

    def marcadas(self):
        return [self.items[i] for i, c in self.casillas.items() if c.isChecked() and i != self.conservar]

    def _menu_quitar(self):
        pistas = self.marcadas()
        if not pistas:
            self.ctx.aviso.emit("Marca primero las copias que quieres quitar")
            return
        col = self.ctx.coleccion
        menu = QMenu(self)
        n = len(pistas)
        gustan = [p for p in pistas if col.me_gusta(p.get("clave"))]
        listas = {}
        for p in pistas:
            for lid in col.listas_con(p.get("clave")):
                listas.setdefault(lid, []).append(p)
        archivos = [p for p in pistas if p.get("descarga_id") and p.get("archivo")]
        a = menu.addAction(iconos.icono("corazon", 16, C["texto2"]), f"Quitar de Tus me gusta ({len(gustan)})",
                           lambda: self.pagina.tras_quitar(self.ctx.quitar_varios_me_gusta(gustan)))
        a.setEnabled(bool(gustan))
        a = menu.addAction(iconos.icono("lista", 16, C["texto2"]),
                           f"Quitar de tus listas ({sum(len(v) for v in listas.values())})",
                           lambda: self.pagina.tras_quitar(self._quitar_de_listas(listas)))
        a.setEnabled(bool(listas))
        a = menu.addAction(iconos.icono("papelera", 16, C["texto2"]), f"Borrar del disco ({len(archivos)})",
                           lambda: self.pagina.tras_quitar(self.ctx.borrar_varios_del_disco(archivos)))
        a.setEnabled(bool(archivos))
        if not (gustan or listas or archivos):
            menu.addSeparator()
            x = menu.addAction(f"{'Esa copia' if n == 1 else 'Esas copias'} no está en tus me gusta, listas ni disco")
            x.setEnabled(False)
        menu.exec(self.bt_quitar.mapToGlobal(self.bt_quitar.rect().topLeft()))

    def _quitar_de_listas(self, listas):
        total = 0
        for lid, ps in listas.items():
            total += self.ctx.quitar_varias_de_lista(lid, ps) or 0
        return total


# ================================================================ la página

class PaginaDuplicados(Pagina):
    def __init__(self, ctx, padre=None):
        super().__init__(ctx, padre)
        self.titulo = "Canciones repetidas"
        self._parar = None
        self._trabajando = False
        self._cache = HA.CacheHuellas.de_coleccion(ctx.coleccion)
        self.destroyed.connect(lambda *_a: self._detener())
        cab = QVBoxLayout()
        cab.setSpacing(6)
        t = QLabel("Canciones repetidas")
        t.setObjectName("titulo_pagina")
        t.setStyleSheet("font-size:30px;font-weight:900;")
        cab.addWidget(t)
        s = QLabel("Caudal escucha tus canciones y encuentra las que suenan igual aunque tengan otro nombre "
                   "o sean otra subida. Las versiones en vivo o remasterizadas se muestran aparte: decides tú.")
        s.setObjectName("secundario")
        s.setWordWrap(True)
        cab.addWidget(s)
        self.cuerpo.addLayout(cab)

        panel = QFrame()
        panel.setObjectName("panel_rep")
        panel.setStyleSheet(f"QFrame#panel_rep{{background:{C['superficie2']};border-radius:12px;}}")
        pv = QVBoxLayout(panel)
        pv.setContentsMargins(18, 14, 18, 14)
        pv.setSpacing(8)
        fila = QHBoxLayout()
        self.estado = QLabel("")
        self.estado.setStyleSheet("font-size:14px;font-weight:700;")
        self.estado.setWordWrap(True)
        fila.addWidget(self.estado, 1)
        self.bt_buscar = QPushButton("  Buscar repetidas")
        self.bt_buscar.setObjectName("principal")
        self.bt_buscar.setIcon(iconos.icono("lupa", 15, C["acento_texto"]))
        self.bt_buscar.setCursor(Qt.PointingHandCursor)
        self.bt_buscar.clicked.connect(lambda: self.buscar())
        fila.addWidget(self.bt_buscar)
        self.bt_parar = QPushButton("Detener")
        self.bt_parar.setObjectName("contorno")
        self.bt_parar.setCursor(Qt.PointingHandCursor)
        self.bt_parar.clicked.connect(self._detener)
        self.bt_parar.hide()
        fila.addWidget(self.bt_parar)
        pv.addLayout(fila)
        self.internet = QCheckBox("Incluir también las que solo están en internet (usa datos y tarda más)")
        self.internet.hide()
        pv.addWidget(self.internet)
        self.barra = QProgressBar()
        self.barra.setTextVisible(False)
        self.barra.setFixedHeight(6)
        self.barra.hide()
        pv.addWidget(self.barra)
        self.paso = QLabel("")
        self.paso.setObjectName("secundario")
        self.paso.hide()
        pv.addWidget(self.paso)
        self.cuerpo.addWidget(panel)

        self.zona = QWidget()
        self.zv = QVBoxLayout(self.zona)
        self.zv.setContentsMargins(0, 0, 0, 0)
        self.zv.setSpacing(14)
        self.cuerpo.addWidget(self.zona)
        self.cuerpo.addStretch(1)
        if not HA.numpy_disponible():
            self.estado.setText("Esta instalación no trae lo necesario para escuchar el audio (numpy).")
            self.bt_buscar.setEnabled(False)
            return
        self.buscar(solo_lo_guardado=False)

    # ------------------------------------------------------------ trabajo

    def buscar(self, solo_lo_guardado=False):
        if self._trabajando:
            return
        self._trabajando = True
        self._parar = threading.Event()
        avance = _Avance(self)
        avance.paso.connect(self._avance)
        self.bt_buscar.setEnabled(False)
        self.bt_parar.show()
        self.barra.show()
        self.paso.show()
        self.barra.setRange(0, 0)
        self.paso.setText("Preparando…")
        incluir = self.internet.isChecked() and self.internet.isVisible()

        def emitir(i, n, texto):
            try:
                avance.paso.emit(i, n, texto)
            except RuntimeError:
                pass
        en_segundo_plano(analizar, self.ctx.coleccion, self._cache, incluir, emitir, self._parar,
                         ok=self._listo, error=self._fallo, dueno=self, lento=True)

    def _avance(self, i, n, texto):
        if n > 0:
            self.barra.setRange(0, n)
            self.barra.setValue(min(i, n))
        self.paso.setText(f"{texto}  ({min(i, n)} de {n})" if n else texto)

    def _detener(self):
        if self._parar is not None:
            self._parar.set()

    def _terminar_trabajo(self):
        self._trabajando = False
        try:
            self.bt_buscar.setEnabled(True)
            self.bt_parar.hide()
            self.barra.hide()
            self.paso.hide()
        except RuntimeError:
            pass

    def _fallo(self, e):
        self._terminar_trabajo()
        self.estado.setText(f"No se pudo terminar: {str(e)[:160]}")

    def _listo(self, r):
        self._terminar_trabajo()
        self.resultado = r
        items, grupos = r["items"], r["grupos"]
        partes = [f"{len(items)} de tus canciones escuchadas"]
        if r["solo_internet"]:
            partes.append(f"{r['solo_internet']} solo están en internet")
        if r["fallidas"]:
            partes.append(f"{r['fallidas']} no se pudieron leer")
        self.estado.setText(" · ".join(partes))
        self.internet.setVisible(bool(r["solo_internet"]))
        self.internet.setText(f"Incluir también las {r['solo_internet']} que solo están en internet "
                              "(usa datos y tarda más)")
        self.bt_buscar.setText("  Buscar otra vez")
        self._pintar(items, grupos)

    def _pintar(self, items, grupos):
        while self.zv.count():
            w = self.zv.takeAt(0).widget()
            if w is not None:
                w.deleteLater()
        if not grupos:
            self.zv.addWidget(SinResultados("listo", "No hay canciones repetidas",
                                            "Ninguna de tus canciones escuchadas suena igual a otra."))
            return
        iguales = sum(1 for g in grupos if any(a == "quitar" for _i, a in HA.proponer(g, items)[1]))
        t = QLabel(f"{len(grupos)} {'grupo' if len(grupos) == 1 else 'grupos'}"
                   + (f" · {iguales} con copias iguales" if iguales else ""))
        t.setObjectName("titulo_seccion")
        self.zv.addWidget(t)
        for g in grupos:
            self.zv.addWidget(TarjetaGrupo(self, g, items))

    def tras_quitar(self, _n):
        """Tras quitar algo, se vuelve a mirar (las huellas ya están guardadas: es rápido)."""
        if not self._trabajando:
            self.buscar()
