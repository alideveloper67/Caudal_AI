# -*- coding: utf-8 -*-
"""Arreglar las etiquetas de lo descargado con MusicBrainz: buscar (una o todas), revisar antes y
después campo por campo con la carátula, aplicar lo marcado y deshacer."""

import os
import threading

from PySide6.QtCore import QObject, Qt, Signal
from PySide6.QtGui import QPixmap
from PySide6.QtWidgets import (QCheckBox, QFrame, QGridLayout, QHBoxLayout, QLabel, QMenu, QProgressBar,
                               QPushButton, QVBoxLayout, QWidget)

from ... import etiquetas_musicbrainz as EM
from ... import huella_acustica as HA
from ...hilos import en_segundo_plano
from .. import iconos
from ..componentes import Pagina, SinResultados, formato_tiempo
from ..estilos import C


class _Senal(QObject):
    llego = Signal(int, object)          # (índice, resultado)
    paso = Signal(int, int, str)


def revisar(pista, exe, buscar=EM.buscar, bajar=EM.bajar_portada):
    """Lo de una canción: qué dice hoy el archivo, qué propone MusicBrainz y su carátula."""
    archivo = pista.get("archivo")
    actuales = EM.etiquetas_actuales(archivo, exe) if exe else {}
    titulo = actuales.get("titulo") or pista.get("titulo") or os.path.splitext(os.path.basename(archivo))[0]
    artista = actuales.get("artista") or pista.get("artista") or ""
    propuestas = buscar(titulo, artista, pista.get("duracion") or 0)
    if not propuestas:
        return {"actuales": actuales, "propuestas": [], "elegida": None, "portada": None}
    elegida = propuestas[0]
    portada = bajar(elegida) if EM.es_fiable(elegida, 0.6) else None
    return {"actuales": actuales, "propuestas": propuestas[:6], "elegida": 0, "portada": portada}


class TarjetaArchivo(QFrame):
    """Una canción descargada: antes y después, y qué se aplica."""

    def __init__(self, pagina, indice, pista, padre=None):
        super().__init__(padre)
        self.pagina = pagina
        self.indice = indice
        self.pista = pista
        self.revision = None
        self.casillas = {}
        self.setObjectName("tarjeta_et")
        self.setStyleSheet(f"QFrame#tarjeta_et{{background:{C['superficie2']};border-radius:12px;}}")
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(16, 12, 16, 12)
        self.v.setSpacing(8)
        arriba = QHBoxLayout()
        arriba.setSpacing(10)
        textos = QVBoxLayout()
        textos.setSpacing(0)
        t = QLabel(pista.get("titulo") or "Sin título")
        t.setStyleSheet("font-size:14px;font-weight:700;")
        textos.addWidget(t)
        ext = os.path.splitext(pista.get("archivo") or "")[1].upper().lstrip(".")
        s = QLabel(" · ".join(x for x in (pista.get("artista") or "", ext,
                                           formato_tiempo(pista.get("duracion") or 0)) if x))
        s.setObjectName("secundario")
        textos.addWidget(s)
        arriba.addLayout(textos, 1)
        self.estado = QLabel("")
        self.estado.setObjectName("secundario")
        arriba.addWidget(self.estado)
        self.bt_buscar = QPushButton("Buscar")
        self.bt_buscar.setObjectName("contorno")
        self.bt_buscar.setCursor(Qt.PointingHandCursor)
        self.bt_buscar.clicked.connect(lambda: self.pagina.buscar([self.indice]))
        arriba.addWidget(self.bt_buscar)
        self.v.addLayout(arriba)
        self.detalle = QWidget()
        self.dv = QHBoxLayout(self.detalle)
        self.dv.setContentsMargins(0, 4, 0, 0)
        self.dv.setSpacing(16)
        self.detalle.hide()
        self.v.addWidget(self.detalle)

    def buscando(self):
        self.estado.setText("Buscando…")
        self.bt_buscar.setEnabled(False)

    def poner(self, revision):
        self.revision = revision
        self.bt_buscar.setEnabled(True)
        self.bt_buscar.setText("Buscar otra vez")
        if isinstance(revision, Exception):
            self.estado.setText("No se pudo consultar MusicBrainz")
            self.estado.setToolTip(str(revision)[:300])
            self.detalle.hide()
            return
        if not revision["propuestas"]:
            self.estado.setText("Sin coincidencias en MusicBrainz")
            self.detalle.hide()
            return
        self._pintar()

    def propuesta(self):
        r = self.revision
        return r["propuestas"][r["elegida"]] if r and r.get("propuestas") else None

    def _pintar(self):
        while self.dv.count():
            it = self.dv.takeAt(0)
            w = it.widget()
            if w is not None:
                w.deleteLater()
            elif it.layout() is not None:
                from ..componentes import _borrar_layout
                _borrar_layout(it.layout())
        r, prop = self.revision, self.propuesta()
        cambios = EM.cambios_propuestos(r["actuales"], prop)
        conf = round(prop["confianza"] * 100)
        self.estado.setText(f"Coincidencia {conf} %" + ("" if cambios or r.get("portada") else " · ya está bien"))
        # carátula
        tapa = QLabel()
        tapa.setFixedSize(112, 112)
        tapa.setAlignment(Qt.AlignCenter)
        tapa.setStyleSheet(f"background:{C['superficie3']};border-radius:8px;color:{C['texto3']};font-size:11px;")
        pm = QPixmap()
        if r.get("portada") and pm.loadFromData(r["portada"]):
            tapa.setPixmap(pm.scaled(112, 112, Qt.KeepAspectRatioByExpanding, Qt.SmoothTransformation))
            tapa.setToolTip(f"Carátula de {prop.get('album') or 'MusicBrainz'} ({pm.width()}×{pm.height()})")
        else:
            tapa.setText("Sin carátula\nnueva")
        caja_tapa = QVBoxLayout()
        caja_tapa.setSpacing(4)
        caja_tapa.addWidget(tapa)
        self.casilla_tapa = QCheckBox("Poner carátula")
        ext = os.path.splitext(self.pista.get("archivo") or "")[1].lower()
        puede = bool(r.get("portada")) and ext in EM.CON_PORTADA
        self.casilla_tapa.setChecked(puede and (not r["actuales"].get("portada") or prop["confianza"] >= 0.85))
        self.casilla_tapa.setEnabled(puede)
        if r.get("portada") and not puede:
            self.casilla_tapa.setToolTip("Este formato no guarda carátula")
        caja_tapa.addWidget(self.casilla_tapa)
        caja_tapa.addStretch(1)
        self.dv.addLayout(caja_tapa)
        # antes y después
        tabla = QGridLayout()
        tabla.setHorizontalSpacing(14)
        tabla.setVerticalSpacing(4)
        for col, texto in enumerate(("", "Campo", "Ahora", "Propuesto")):
            e = QLabel(texto)
            e.setObjectName("secundario")
            tabla.addWidget(e, 0, col)
        self.casillas = {}
        fila = 1
        for campo, nombre in EM.CAMPOS:
            antes = r["actuales"].get(campo)
            despues = prop.get(campo)
            if campo == "pista" and despues and prop.get("pistas"):
                despues_txt = f"{despues} de {prop['pistas']}"
            else:
                despues_txt = "" if despues in (None, "") else str(despues)
            cambia = campo in cambios
            c = QCheckBox()
            c.setChecked(cambia and prop["confianza"] >= 0.85)
            c.setEnabled(cambia)
            self.casillas[campo] = c
            tabla.addWidget(c, fila, 0)
            tabla.addWidget(QLabel(nombre), fila, 1)
            a = QLabel(str(antes) if antes not in (None, "") else "—")
            a.setStyleSheet(f"color:{C['texto2']};" + ("text-decoration:line-through;" if cambia else ""))
            a.setWordWrap(True)
            tabla.addWidget(a, fila, 2)
            d = QLabel(despues_txt or "—")
            d.setStyleSheet(f"color:{C['acento'] if cambia else C['texto2']};font-weight:{700 if cambia else 400};")
            d.setWordWrap(True)
            tabla.addWidget(d, fila, 3)
            fila += 1
        tabla.setColumnStretch(2, 1)
        tabla.setColumnStretch(3, 1)
        caja = QVBoxLayout()
        caja.addLayout(tabla)
        botones = QHBoxLayout()
        botones.setSpacing(8)
        if len(r["propuestas"]) > 1:
            otra = QPushButton(f"Otras coincidencias ({len(r['propuestas']) - 1})")
            otra.setObjectName("enlace")
            otra.setCursor(Qt.PointingHandCursor)
            otra.clicked.connect(lambda: self._menu_otras(otra))
            botones.addWidget(otra)
        botones.addStretch(1)
        aplicar = QPushButton("Aplicar")
        aplicar.setObjectName("principal")
        aplicar.setCursor(Qt.PointingHandCursor)
        aplicar.clicked.connect(lambda: self.pagina.aplicar([self.indice]))
        botones.addWidget(aplicar)
        caja.addLayout(botones)
        self.dv.addLayout(caja, 1)
        self.detalle.show()

    def _menu_otras(self, boton):
        menu = QMenu(self)
        for i, p in enumerate(self.revision["propuestas"]):
            texto = f"{p['titulo']} — {p['artista']} · {p.get('album') or 'sin álbum'}" \
                    + (f" ({p['anio']})" if p.get("anio") else "") + f" · {round(p['confianza'] * 100)} %"
            a = menu.addAction(texto, lambda i=i: self._elegir(i))
            a.setCheckable(True)
            a.setChecked(i == self.revision["elegida"])
        menu.exec(boton.mapToGlobal(boton.rect().bottomLeft()))

    def _elegir(self, i):
        self.revision["elegida"] = i
        self.revision["portada"] = None
        self.pagina.bajar_portada(self.indice)
        self._pintar()

    def cambios_marcados(self):
        """(cambios {campo: valor}, bytes de la carátula o None) de lo que está marcado."""
        prop = self.propuesta()
        if prop is None:
            return {}, None
        cambios = {campo: prop.get(campo) for campo, c in self.casillas.items() if c.isChecked()}
        if "pista" in cambios and prop.get("pistas"):
            cambios["pistas"] = prop["pistas"]
        if "album" in cambios and prop.get("artista_album"):
            cambios["artista_album"] = prop["artista_album"]
        tapa = self.revision.get("portada") if getattr(self, "casilla_tapa", None) is not None \
            and self.casilla_tapa.isChecked() else None
        return cambios, tapa

    def aplicada(self, ok, texto):
        self.estado.setText(texto)
        if ok:
            self.detalle.hide()
            self.bt_buscar.setText("Buscar otra vez")


class PaginaEtiquetas(Pagina):
    def __init__(self, ctx, padre=None):
        super().__init__(ctx, padre)
        self.titulo = "Arreglar etiquetas"
        self.exe = HA.ffmpeg_exe()
        self._parar = None
        self._trabajando = False
        t = QLabel("Arreglar etiquetas")
        t.setObjectName("titulo_pagina")
        t.setStyleSheet("font-size:30px;font-weight:900;")
        self.cuerpo.addWidget(t)
        s = QLabel("Busca tus canciones descargadas en MusicBrainz y propone título, artista, álbum, año, número "
                   "de pista y carátula. Solo se envía el título, el artista y la duración. El sonido no se toca "
                   "y el archivo original se guarda para poder deshacer.")
        s.setObjectName("secundario")
        s.setWordWrap(True)
        self.cuerpo.addWidget(s)

        panel = QFrame()
        panel.setObjectName("panel_et")
        panel.setStyleSheet(f"QFrame#panel_et{{background:{C['superficie2']};border-radius:12px;}}")
        pv = QVBoxLayout(panel)
        pv.setContentsMargins(18, 14, 18, 14)
        pv.setSpacing(8)
        fila = QHBoxLayout()
        fila.setSpacing(8)
        self.estado = QLabel("")
        self.estado.setStyleSheet("font-size:14px;font-weight:700;")
        fila.addWidget(self.estado, 1)
        self.bt_todas = QPushButton("  Buscar todas")
        self.bt_todas.setObjectName("contorno")
        self.bt_todas.setIcon(iconos.icono("lupa", 15, C["texto"]))
        self.bt_todas.setCursor(Qt.PointingHandCursor)
        self.bt_todas.clicked.connect(lambda: self.buscar(list(range(len(self.pistas)))))
        fila.addWidget(self.bt_todas)
        self.bt_aplicar = QPushButton("  Aplicar lo marcado")
        self.bt_aplicar.setObjectName("principal")
        self.bt_aplicar.setIcon(iconos.icono("listo", 15, C["acento_texto"]))
        self.bt_aplicar.setCursor(Qt.PointingHandCursor)
        self.bt_aplicar.clicked.connect(lambda: self.aplicar(None))
        self.bt_aplicar.setEnabled(False)
        fila.addWidget(self.bt_aplicar)
        self.bt_parar = QPushButton("Detener")
        self.bt_parar.setObjectName("contorno")
        self.bt_parar.clicked.connect(lambda: self._parar and self._parar.set())
        self.bt_parar.hide()
        fila.addWidget(self.bt_parar)
        pv.addLayout(fila)
        self.barra = QProgressBar()
        self.barra.setTextVisible(False)
        self.barra.setFixedHeight(6)
        self.barra.hide()
        pv.addWidget(self.barra)
        self.paso = QLabel("")
        self.paso.setObjectName("secundario")
        self.paso.hide()
        pv.addWidget(self.paso)
        fila2 = QHBoxLayout()
        self.et_respaldos = QLabel("")
        self.et_respaldos.setObjectName("ayuda")
        fila2.addWidget(self.et_respaldos, 1)
        self.bt_respaldos = QPushButton("Borrar las copias")
        self.bt_respaldos.setObjectName("enlace")
        self.bt_respaldos.setCursor(Qt.PointingHandCursor)
        self.bt_respaldos.clicked.connect(self._vaciar_respaldos)
        fila2.addWidget(self.bt_respaldos)
        pv.addLayout(fila2)
        self.cuerpo.addWidget(panel)

        self.zona = QVBoxLayout()
        self.zona.setSpacing(10)
        self.cuerpo.addLayout(self.zona)
        self.cuerpo.addStretch(1)
        self.senal = _Senal(self)
        self.senal.llego.connect(self._llego)
        self.senal.paso.connect(self._avance)
        self._cargar()

    def _cargar(self):
        self.pistas = [p for p in self.ctx.coleccion.descargadas(solo_audio=True)
                       if os.path.splitext(p.get("archivo") or "")[1].lower() in EM.FORMATOS]
        self.tarjetas = []
        n = len(self.pistas)
        self.estado.setText(f"{n} {'canción descargada' if n == 1 else 'canciones descargadas'}")
        self.bt_todas.setEnabled(bool(n) and bool(self.exe))
        if not self.exe:
            self.estado.setText("Falta ffmpeg: no se pueden leer ni escribir etiquetas.")
        if not n:
            self.zona.addWidget(SinResultados("descargar", "Aún no hay canciones descargadas",
                                              "Descarga canciones en audio y aquí podrás arreglar sus etiquetas."))
        for i, p in enumerate(self.pistas):
            tj = TarjetaArchivo(self, i, p)
            tj.bt_buscar.setEnabled(bool(self.exe))
            self.tarjetas.append(tj)
            self.zona.addWidget(tj)
        self._contar_respaldos()

    def _contar_respaldos(self):
        r = EM.respaldos(self.ctx.coleccion)
        if not r:
            self.et_respaldos.setText("Los originales que cambies se guardan aquí 30 días para poder deshacer.")
            self.bt_respaldos.hide()
            return
        mb = sum(os.path.getsize(x["respaldo"]) for x in r if os.path.isfile(x["respaldo"])) / 1e6
        self.et_respaldos.setText(f"Copias de los originales: {len(r)} ({mb:.1f} MB). "
                                  "Se borran solas a los 30 días, o bórralas ya si todo está como quieres.")
        self.bt_respaldos.show()

    def _vaciar_respaldos(self):
        from PySide6.QtWidgets import QMessageBox
        r = QMessageBox.question(self, "Borrar las copias",
                                 "Ya no se podrá volver a las etiquetas de antes. ¿Borrar las copias?")
        if r == QMessageBox.Yes:
            liberado = EM.vaciar_respaldos(self.ctx.coleccion)
            self.ctx.aviso.emit(f"Copias borradas ({liberado / 1e6:.1f} MB liberados)")
            self._contar_respaldos()

    # ------------------------------------------------------------ buscar

    def _empezar(self, texto):
        self._trabajando = True
        self._parar = threading.Event()
        self.bt_parar.show()
        self.barra.show()
        self.paso.show()
        self.paso.setText(texto)
        self.barra.setRange(0, 0)
        self.bt_todas.setEnabled(False)

    def _terminar(self):
        self._trabajando = False
        try:
            self.bt_parar.hide()
            self.barra.hide()
            self.paso.hide()
            self.bt_todas.setEnabled(bool(self.pistas) and bool(self.exe))
            self.bt_aplicar.setEnabled(any(t.propuesta() for t in self.tarjetas))
        except RuntimeError:
            pass

    def _avance(self, i, n, texto):
        self.barra.setRange(0, max(1, n))
        self.barra.setValue(i)
        self.paso.setText(f"{texto}  ({i} de {n})")

    def buscar(self, indices):
        if self._trabajando or not indices:
            return
        self._empezar("Consultando MusicBrainz (una canción por segundo)…")
        for i in indices:
            self.tarjetas[i].buscando()
        senal, parar, pistas, exe = self.senal, self._parar, self.pistas, self.exe

        def trabajo():
            for k, i in enumerate(indices):
                if parar.is_set():
                    break
                try:
                    senal.paso.emit(k, len(indices), f"Buscando «{pistas[i].get('titulo') or ''}»")
                    r = revisar(pistas[i], exe)
                except Exception as e:  # noqa: BLE001
                    r = e
                try:
                    senal.llego.emit(i, r)
                except RuntimeError:
                    return
        en_segundo_plano(trabajo, ok=lambda _r: self._terminar(), error=lambda _e: self._terminar(), dueno=self)

    def _llego(self, i, r):
        if 0 <= i < len(self.tarjetas):
            self.tarjetas[i].poner(r)
            self.bt_aplicar.setEnabled(True)

    def bajar_portada(self, i):
        prop = self.tarjetas[i].propuesta()
        if not prop:
            return

        def listo(datos):
            try:
                t = self.tarjetas[i]
                t.revision["portada"] = datos
                t._pintar()
            except (RuntimeError, IndexError):
                pass
        en_segundo_plano(EM.bajar_portada, prop, ok=listo, error=lambda _e: None, dueno=self)

    # ------------------------------------------------------------ aplicar

    def aplicar(self, indices=None):
        if self._trabajando:
            return
        if indices is None:
            indices = [i for i, t in enumerate(self.tarjetas) if t.propuesta() and t.detalle.isVisible()]
        tareas = []
        for i in indices:
            cambios, tapa = self.tarjetas[i].cambios_marcados()
            if cambios or tapa:
                tareas.append((i, cambios, tapa))
        if not tareas:
            self.ctx.aviso.emit("No hay cambios marcados")
            return
        self._empezar("Escribiendo etiquetas (el audio se copia tal cual)…")
        col, exe, pistas, parar = self.ctx.coleccion, self.exe, self.pistas, self._parar
        carpeta = EM.carpeta_respaldo(col)
        senal = self.senal

        def trabajo():
            hechos = []
            for k, (i, cambios, tapa) in enumerate(tareas):
                if parar.is_set():
                    break
                p = pistas[i]
                senal.paso.emit(k, len(tareas), f"Arreglando «{p.get('titulo') or ''}»")
                try:
                    respaldo = EM.aplicar(p["archivo"], cambios, exe, tapa, carpeta)
                    hechos.append((i, p, respaldo, cambios, None))
                except Exception as e:  # noqa: BLE001
                    hechos.append((i, p, None, cambios, str(e)))
            return hechos
        en_segundo_plano(trabajo, ok=self._aplicadas, error=lambda e: (self._terminar(),
                                                                         self.ctx.aviso.emit(f"No se pudo: {e}")),
                         dueno=self, lento=True)

    def _aplicadas(self, hechos):
        self._terminar()
        col = self.ctx.coleccion
        bien = []
        for i, p, respaldo, cambios, error in hechos:
            if error:
                self.tarjetas[i].aplicada(False, error[:90])
                continue
            EM.anotar_respaldo(col, p["archivo"], respaldo, p.get("descarga_id"),
                               {"titulo": p.get("titulo"), "artista": p.get("artista")})
            EM.poner_en_coleccion(col, p.get("descarga_id"), cambios.get("titulo"), cambios.get("artista"))
            self.tarjetas[i].aplicada(True, "Etiquetas arregladas")
            bien.append((p, respaldo))
        self._contar_respaldos()
        if bien:
            self.ctx.descargas_cambio.emit()
            n = len(bien)
            self.ctx.avisar(f"{n} {'canción arreglada' if n == 1 else 'canciones arregladas'}",
                            lambda: self._deshacer(bien))
        fallidas = sum(1 for h in hechos if h[4])
        if fallidas and not bien:
            self.ctx.aviso.emit(f"{fallidas} no se pudieron arreglar (mira el detalle en cada una)")

    def _deshacer(self, hechos):
        col = self.ctx.coleccion
        vueltas = 0
        for p, respaldo in hechos:
            try:
                EM.deshacer(p["archivo"], respaldo)
                EM.poner_en_coleccion(col, p.get("descarga_id"), p.get("titulo"), p.get("artista"))
                vueltas += 1
            except Exception:  # noqa: BLE001
                pass
        quedan = [r for r in (col.estado(EM.CLAVE_RESPALDOS, None) or [])
                  if r.get("respaldo") not in {x[1] for x in hechos}]
        col.guardar_estado(EM.CLAVE_RESPALDOS, quedan)
        self.ctx.descargas_cambio.emit()
        self.ctx.aviso.emit(f"Se volvió a lo de antes en {vueltas} {'canción' if vueltas == 1 else 'canciones'}")
        self._contar_respaldos()
