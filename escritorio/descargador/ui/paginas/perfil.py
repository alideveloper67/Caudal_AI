# -*- coding: utf-8 -*-
"""Perfil de una persona (el tuyo o el de otra): portada teñida con su color, notas,
insignias, top del mes, afinidad, me gusta, amistad y su música subida.

Lo social nuevo (perfil_social.py, igual que en la app): nota musical sobre la foto, Aro Caudal, racha,
ánimo, canción de presentación, vitrina musical, mural, visitas, «completa tu perfil» y cumpleaños.
Si la nube aún no tiene esas funciones, esas partes no salen y el perfil se ve como antes.

    PaginaPerfil(ctx, usuario=None)    # usuario=None -> mi perfil
"""

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QDialog, QFrame, QHBoxLayout, QLabel, QMenu, QPushButton, QVBoxLayout, QWidget

from ... import perfil_social as PS
from ... import social as S
from ...hilos import en_segundo_plano
from .. import iconos
from ..componentes import Pagina, Portada, SinResultados
from ..estilos import C
from ..premium_estilos import nombre_efecto
from . import perfil_comun as PC
from . import perfil_social_ui as PSU


class PaginaPerfil(Pagina):
    def __init__(self, ctx, usuario=None, padre=None):
        super().__init__(ctx, padre)
        self.titulo = "Mi perfil" if not usuario else "Perfil"
        mio = ((getattr(ctx, "cuenta", None) or {}).get("usuario") or "").lower()
        self.usuario = (usuario or mio or "").strip().lstrip("@").lower()
        self.social = S.social_de(ctx)
        self.api = PS.api_de(ctx) if self.social is not None else None
        self.p = None
        self.ps = None                 # lo social nuevo (None: la nube aún no lo tiene o no se puede ver)
        self.actividad = None          # mi semana (solo en el mío)
        self.temporada_de = None       # marco de temporada e insignias de otra persona (temporadas.sql)
        self.franja = None
        self._visita_hecha = False     # la visita se anota una vez por cada vez que se abre
        self._presentacion_sonada = False
        self._ocupado = False
        self.lienzo.alto_degradado = 380
        if self.social is None or not self.usuario:
            self._sin_cuenta()
        else:
            self.cargar()

    # ------------------------------------------------------------ carga
    def _sin_cuenta(self):
        self.vaciar()
        self.cuerpo.addWidget(SinResultados(
            "usuario", "Los perfiles necesitan tu cuenta",
            "Abre Caudal con internet e inicia sesión para ver tu perfil y el de otras personas."))
        self.cuerpo.addStretch(1)

    def cargar(self):
        self._callar_presentacion()
        self.vaciar()
        self.cargando("", "filas")
        en_segundo_plano(self._traer, self.usuario, ok=self._llego,
                         error=self._fallo, dueno=self, urgente=True)

    def _traer(self, usuario):
        """El perfil y, a la vez, lo social nuevo. Si lo social falla, el perfil sale igual."""
        from concurrent.futures import ThreadPoolExecutor
        api = self.api
        mio = usuario == ((getattr(self.ctx, "cuenta", None) or {}).get("usuario") or "").lower()

        def social():
            if api is None:
                return None, None
            try:
                if mio:
                    api.revisar_completo()     # por si lo completó desde «Editar perfil»
                ps = api.de(usuario)
            except Exception:  # noqa: BLE001
                return None, None
            act = None
            if ps is not None and ps["es_mio"]:
                try:
                    act = api.actividad(7)
                except Exception:  # noqa: BLE001
                    act = None
            return ps, act

        def temporada():
            if api is None or mio:
                return None
            from ... import temporadas as T
            return T.de(api.sesion, usuario)

        def redes():
            # sus redes (supabase/redes_perfil.sql): el servidor decide quién las ve
            if api is None:
                return []
            try:
                return api.redes(usuario)
            except Exception:  # noqa: BLE001
                return []
        with ThreadPoolExecutor(max_workers=3) as hilo:
            futuro = hilo.submit(social)
            futuro_t = hilo.submit(temporada)
            futuro_r = hilo.submit(redes)
            p = self.social.ver_perfil(usuario)
            ps, act = futuro.result()
            temp = futuro_t.result()
            rs = futuro_r.result()
        return p, ps, act, temp, rs

    def _llego(self, r):
        p, ps, act, *resto = r
        self.ps, self.actividad = ps, act
        self.temporada_de = resto[0] if resto else None
        self.redes = resto[1] if len(resto) > 1 else []
        self._pintar(p)
        if p is not None and not p["es_mio"] and not self._visita_hecha and self.api is not None:
            self._visita_hecha = True
            en_segundo_plano(self.api.registrar_visita, p["usuario"], urgente=True)

    def _fallo(self, e):
        self.error(S.explicar(e, "cargar este perfil"), self.cargar)

    # ------------------------------------------------------------ pintar
    def _ps_visible(self, p):
        """Lo social que se puede enseñar: nada si es privado y no es el mío (igual que en la app)."""
        if self.ps is None or p is None or (p["privado"] and not p["es_mio"]):
            return None
        return self.ps

    def _pintar(self, p):
        sonador = self.franja.sonador if self.franja is not None else None
        self.franja = None
        self.mural = None
        self.vaciar()
        if sonador is not None and (p is None or p["privado"] or self._ps_visible(p) is None):
            sonador.al_terminar = None
            sonador.callar()
            sonador = None
        if p is None:
            self.cuerpo.addWidget(SinResultados(
                "usuario", "No encontramos este perfil",
                "Puede que la persona ya no exista o que no puedas verla."))
            self.cuerpo.addStretch(1)
            return
        self.p = p
        self.titulo = "Mi perfil" if p["es_mio"] else S.nombre_visible(p)
        ps = self._ps_visible(p)
        color = PC.color_de(p)
        if ps is not None and ps["animo"]:
            color = PS.color_con_animo(color, ps["animo"])      # el ánimo tiñe el perfil
        self.set_color(PC.tinte(color, 0.30))
        col = PC.columna_central(self.cuerpo, 920)
        col.addWidget(self._hero(p, color, ps))
        if p["privado"]:
            col.addWidget(self._aviso_privado(p))
            self.cuerpo.addStretch(1)
            return
        # el orden del perfil (igual que en la app): cabecera, cifras y botones → escuchando ahora → historias
        # destacadas → presentación → su música esta semana → lo demás
        amigo = not p["es_mio"] and p.get("id") and p.get("relacion") == "amigo"
        if amigo:
            # qué suena ahora (solo entre amigos y si lo muestra: lo filtra la nube); sola si suena algo
            from ..compatibilidad_ui import EscuchandoEnPerfil
            col.addWidget(EscuchandoEnPerfil(self.ctx, p["id"], S.nombre_visible(p), color))
        # las historias destacadas: en el mío y en el de cualquiera que pueda ver (la nube decide: donadores,
        # sin bloqueos); solas si hay alguna que ver
        from .historias_ui import FilaDestacadas
        col.addWidget(FilaDestacadas(self.ctx, p["usuario"], color))
        tarjetas = []

        def poner(w):
            col.addWidget(w)
            tarjetas.append(w)
        if ps is not None:
            self._social_arriba(p, ps, color, poner, sonador)
        # «Su música esta semana» (estadisticas_perfil.sql): sola si se puede ver y hay algo que contar
        from .estadisticas_perfil_ui import SeccionEstadisticas
        col.addWidget(SeccionEstadisticas(self.ctx, p["usuario"], p["es_mio"], color, social=self.social))
        if amigo:
            # entre amigos, la compatibilidad con su porqué; con una base vieja, la afinidad de siempre
            from ..compatibilidad_ui import TarjetaCompatibilidad
            col.addWidget(TarjetaCompatibilidad(
                self.ctx, p["id"], S.nombre_visible(p), color,
                respaldo=self._afinidad(p, color) if p["afinidad"] is not None else None))
        elif p["afinidad"] is not None:
            poner(self._afinidad(p, color))
        if not p["es_mio"] and p.get("id"):
            from .chat_musical import LoQueLosDosAman
            col.addWidget(LoQueLosDosAman(self.ctx, p["id"], S.nombre_visible(p)))   # se muestra sola si hay algo
        if p["bio"] or p["artista_fav"] or p["generos"] or getattr(self, "redes", None):
            poner(self._sobre(p, color))
        elif p["es_mio"]:
            poner(self._invitar_a_completar())
        if p["cancion_fav"]:
            poner(self._favorita(p, color))
        if ps is not None:
            poner(self._vitrinas(p, ps, color))
        temporadas = self._temporadas(p)
        if temporadas is not None:
            poner(temporadas)
        if p["insignias"]:
            poner(self._insignias(p))
        if p["top_artistas"] or p["top_canciones"]:
            poner(self._top(p, color))
        poner(self._listas(p))
        if ps is not None and self.api is not None:
            from .perfil_mural import SeccionMural
            self.mural = SeccionMural(self.ctx, self.api, p["usuario"], S.nombre_visible(p), p["es_mio"], color,
                                      al_cambiar_abierto=self._cambiar_mural if p["es_mio"] else None)
            col.addWidget(self.mural)
        poner(self._subidas(p))
        self.cuerpo.addStretch(1)
        PC.entrada(tarjetas)

    def _hero(self, p, color, ps=None):
        """Imagen de fondo a todo el ancho, un panel de cristal con el nombre encima y la foto
        grande solapada con el borde del fondo."""
        alto_fondo = 270
        cont = QWidget()
        cont.setMinimumHeight(alto_fondo + 92)
        v = QVBoxLayout(cont)
        v.setContentsMargins(0, 0, 0, 0)
        v.setSpacing(0)
        self.fondo = PC.FondoPerfil(alto_fondo, 20, False, 0.82, color, p.get("banner_url"), animar=True)
        fl = QVBoxLayout(self.fondo)
        fl.setContentsMargins(186, 0, 18, 16)
        fl.addStretch(1)
        cristal = QFrame()
        cristal.setObjectName("cristal")
        cristal.setStyleSheet("QFrame#cristal{background:rgba(8, 10, 14, 0.58);"
                              "border:1px solid rgba(255, 255, 255, 0.12);border-radius:16px;}")
        cv = QVBoxLayout(cristal)
        cv.setContentsMargins(18, 12, 18, 12)
        cv.setSpacing(4)
        notas = PC.notas_de(p)
        if notas:
            fila = QHBoxLayout()
            fila.setSpacing(6)
            for n in notas:
                fila.addWidget(n)
            fila.addStretch(1)
            cv.addLayout(fila)
        marco, efecto = self._premium_de(p)
        # el marco de temporada, si la persona lo eligió y su temporada está activa, va en lugar del de
        # donador y del Aro Caudal (que vuelven solos al terminar la temporada)
        temporada = self._marco_temporada(p)
        if temporada:
            marco = None
        # con su color de donador, si tiene (el mío sale al instante del gestor premium)
        nombre = nombre_efecto(S.nombre_visible(p), f"color:{C['texto']};font-size:32px;font-weight:900;",
                               efecto, True, siempre=True, ctx=self.ctx, usuario=p.get("usuario"))
        cv.addWidget(nombre)
        datos = [f"@{p['usuario']}"]
        if p["creado"] and S.mes_anio(p["creado"]):
            datos.append("en Caudal desde " + S.mes_anio(p["creado"]))
        cv.addWidget(PC.etiqueta("  ·  ".join(datos), f"color:{C['texto2']};font-size:13px;font-weight:600;"))
        if p["frase"]:
            cv.addWidget(PC.etiqueta(f"“{p['frase']}”", f"color:{C['texto']};font-size:14px;font-style:italic;"))
        if ps is not None:
            self._chips_sociales(p, ps, cv)
        fl.addWidget(cristal)
        v.addWidget(self.fondo)
        # bajo la portada, junto a la foto: las cifras (seguidores · siguiendo · amigos · me gusta) y los botones
        bloque = QVBoxLayout()
        bloque.setContentsMargins(186, 12, 0, 12)
        bloque.setSpacing(12)
        bloque.addLayout(self._cifras(p, ps))
        bloque.addLayout(self._acciones(p))
        v.addLayout(bloque)
        v.addStretch(1)
        cont.setMinimumHeight(alto_fondo + 150)
        animar = not PSU.quieto(self.ctx)
        if ps is not None and ps["cumple_hoy"]:
            self.fiesta = PSU.FiestaCumple(animar, padre=self.fondo)
            self.fiesta.setGeometry(0, 0, 2000, alto_fondo)
            self.fiesta.raise_()
        else:
            self._decoracion_temporada(temporada, alto_fondo, animar)
        self.aro = None
        if ps is not None and ps["aro"] and _sin_marco(marco) and not temporada:
            self.aro = PSU.AroCaudal(148, 4, animar, padre=cont)
            self.aro.move(26 - self.aro.margen, alto_fondo - 78 - self.aro.margen)
            self.aro.raise_()
        av = PC.Avatar(148, S.nombre_visible(p), color, p["foto_url"], anillo=C["panel"], padre=cont,
                       animar=True, marco=marco, marco_siempre=True, persona_id=p.get("id"))
        av.move(26, alto_fondo - 78)
        av.raise_()
        self.marco_temporada = None
        if temporada:
            from ..temporadas_ui import MarcoTemporada
            self.marco_temporada = MarcoTemporada(148, temporada, animar, padre=cont)
            self.marco_temporada.centrar_en(av)
            self.marco_temporada.raise_()
        # las historias musicales: aro de colores alrededor de la foto (y el «+» en el mío)
        from .historias_ui import HistoriasEnAvatar
        self.historias = HistoriasEnAvatar(self.ctx, av, p["usuario"], propio=p["es_mio"],
                                           puede_responder=p.get("relacion") == "amigo") if ps is not None else None
        self.burbuja = None
        if ps is not None and (ps["nota"] is not None or p["es_mio"]):
            b = PSU.BurbujaNota(ps["nota"], invitar=p["es_mio"], color=color, ancho=164, animar=animar, padre=cont)
            b.pulsado.connect(self._tocar_nota)
            b.move(max(4, 26 + 74 - b.width() // 2), max(4, alto_fondo - 78 - b.height() + 18))
            b.raise_()
            self.burbuja = b
        return cont

    # ------------------------------------------------------------ lo social nuevo
    def _chips_sociales(self, p, ps, cv):
        """En el cristal, bajo el nombre: el ánimo y la racha."""
        mio = p["es_mio"]
        hay_animo = ps["animo"] is not None or mio
        racha = ps["racha"]
        hay_racha = racha is not None and (racha["actual"] > 0 or mio)
        if not (hay_animo or hay_racha):
            return
        fila = QHBoxLayout()
        fila.setContentsMargins(0, 4, 0, 0)
        fila.setSpacing(8)
        self.chip_animo = None
        if hay_animo:
            self.chip_animo = PSU.ChipAnimo(ps["animo"], mio, self._elegir_animo if mio else None)
            fila.addWidget(self.chip_animo)
        self.llama = None
        if hay_racha:
            self.llama = PSU.LlamaRacha(racha, animar=not PSU.quieto(self.ctx))
            fila.addWidget(self.llama)
        fila.addStretch(1)
        cv.addLayout(fila)

    def _social_arriba(self, p, ps, color, poner, sonador=None):
        """Bajo la cabecera: cumpleaños, «completa tu perfil», mi semana y la canción de presentación."""
        mio = p["es_mio"]
        animar = not PSU.quieto(self.ctx)
        if not mio and ps["cumple_hoy"] and ps["puedo_escribir_mural"]:
            poner(PSU.BotonCumple(S.nombre_visible(p), self._dedicar_cumple))
        if mio:
            pasos = ps["pasos"]
            if ps["completo"] or pasos:
                self.progreso = PSU.ProgresoPerfil(pasos, ps["completo"], ps["usar_aro_completo"], animar)
                self.progreso.paso.connect(self._paso)
                self.progreso.cambiar_aro.connect(self._cambiar_aro)
                poner(self.progreso)
            if self.actividad is not None:
                vis = PSU.TarjetaVisitas(self.actividad, color)
                vis.pulsado.connect(lambda: PSU.DialogoVisitas(self.ctx, self.actividad, self).exec())
                poner(vis)
        # la canción de fondo de un donador (sola se oculta si no tiene): con un botón para escucharla
        self._callar_cancion_perfil()
        if not mio and self.api is not None:
            from .cancion_perfil_ui import FranjaCancionPerfil
            self.franja_cancion = FranjaCancionPerfil(self.ctx, self.api, p["usuario"], color)
            poner(self.franja_cancion)
        if ps["presentacion"] is not None or mio:
            # solo suena sola en perfiles de donadores (lo dice la nube: perfil_v2.sql); en los demás queda el
            # botón para escucharla. Una vez por cada vez que se abre el perfil.
            suena = not self._presentacion_sonada and not mio and bool(ps.get("suena_sola"))
            self._presentacion_sonada = True
            self.franja = PSU.FranjaPresentacion(self.ctx, ps["presentacion"], p["usuario"], color, self.api,
                                                 propia=mio, al_editar=self._editar_presentacion if mio else None,
                                                 sonar_sola=suena, sonador=sonador)
            poner(self.franja)
        elif sonador is not None:
            sonador.al_terminar = None
            sonador.callar()

    def _vitrinas(self, p, ps, color):
        """La vitrina musical y, al lado, la de logros."""
        caja = QWidget()
        h = QHBoxLayout(caja)
        h.setContentsMargins(0, 0, 0, 0)
        h.setSpacing(12)
        mio = p["es_mio"]
        self.vitrina = PSU.VitrinaMusical(ps["vitrina"], color, mio, self._editar_vitrina if mio else None)
        self.vitrina.abrir.connect(self._abrir_pieza)
        h.addWidget(self.vitrina, 3)
        try:
            from ..logros_ui import VitrinaLogros
            self.vitrina_logros = VitrinaLogros(self.ctx, p["usuario"], mio)
            h.addWidget(self.vitrina_logros, 2)
        except Exception:  # noqa: BLE001
            self.vitrina_logros = None
        caja.setVisible(self.vitrina.isVisibleTo(caja) or self.vitrina_logros is not None)
        return caja

    def _abrir_pieza(self, x):
        if x["tipo"] == "cancion":
            pista = PS.pista_de_cancion(x["cancion"])
            if pista:
                self.ctx.reproducir_pista(pista)
            return
        self._abrir_lista({"id": x["id"], "nombre": x.get("nombre")}, self.p["es_mio"])

    def _guardar_social(self, funcion, *args, que="guardar eso", aviso=None):
        if self.api is None:
            return

        def listo(ps):
            if ps is not None:
                self.ps = ps
            if aviso:
                PC.aviso(self.ctx, aviso)
            self._pintar(self.p)
        en_segundo_plano(funcion, *args, ok=listo,
                         error=lambda e: PC.aviso(self.ctx, S.explicar(e, que)), dueno=self, urgente=True)

    def _tocar_nota(self):
        ps = self.ps
        if ps is None or self.api is None:
            return
        p = self.p
        nota = ps["nota"]
        if nota is None:
            if p["es_mio"]:
                d = PSU.DialogoPublicarNota(self.ctx, self.api, p["publico"], None, self)
                if d.exec() and d.nota is not None:
                    self._nota_cambio(d.nota, "Tu nota ya está arriba de tu foto durante 24 horas.")
            return
        d = PSU.DialogoVerNota(self.ctx, self.api, nota, usuario=p["usuario"], nombre=S.nombre_visible(p),
                               puede_reaccionar=p["relacion"] == "amigo", publico=p["publico"], padre=self)
        d.cambio.connect(self._nota_cambio)
        d.exec()

    def _nota_cambio(self, nota, aviso=None):
        if self.ps is None:
            return
        self.ps = dict(self.ps)
        self.ps["nota"] = nota
        if self.ps.get("pasos") is not None and nota is not None:
            self.ps["pasos"] = dict(self.ps["pasos"], nota=True)
        if aviso:
            PC.aviso(self.ctx, aviso)
        self._pintar(self.p)

    def _elegir_animo(self):
        d = PSU.DialogoAnimo((self.ps or {}).get("animo"), self)
        if d.exec() != QDialog.Accepted:
            return
        self._guardar_social(self.api.guardar_animo, None if d.quitar else d.resultado, que="guardar tu ánimo")

    def _editar_presentacion(self):
        d = PSU.DialogoPresentacion(self.ctx, (self.ps or {}).get("presentacion"), self)
        if d.exec() != QDialog.Accepted:
            return
        self._guardar_social(self.api.guardar_presentacion, None if d.quitar else d.resultado,
                             que="guardar tu presentación")

    def _editar_vitrina(self):
        def abrir(listas):
            d = PSU.DialogoVitrina(self.ctx, (self.ps or {}).get("vitrina") or [], listas or [], self)
            if d.exec() == QDialog.Accepted and d.resultado is not None:
                self._guardar_social(self.api.guardar_vitrina, d.resultado, que="guardar tu vitrina")
        en_segundo_plano(self.social.listas_de_perfil, self.usuario, ok=abrir, error=lambda _e: abrir([]),
                         dueno=self, urgente=True)

    def _cambiar_aro(self, si):
        self._guardar_social(self.api.guardar, {"usar_aro_completo": bool(si)}, que="cambiar el aro")

    def _cambiar_mural(self, abrir, recargar=None):
        def listo(ps):
            if ps is not None:
                self.ps = ps
            PC.aviso(self.ctx, "Tu mural está abierto." if abrir else "Cerraste tu mural.")
            if recargar:
                recargar()
        en_segundo_plano(self.api.guardar, {"mural_abierto": bool(abrir)}, ok=listo,
                         error=lambda e: PC.aviso(self.ctx, S.explicar(e, "cambiar tu mural")),
                         dueno=self, urgente=True)

    def _paso(self, k):
        """Un paso de «completa tu perfil»: lleva a donde se hace."""
        if k in ("foto", "descripcion"):
            self._editar()
        elif k == "nota":
            self._tocar_nota()
        elif k == "vitrina":
            self._editar_vitrina()
        elif k == "presentacion":
            self._editar_presentacion()
        elif k == "animo":
            self._elegir_animo()

    def _dedicar_cumple(self):
        from .perfil_mural import dedicar
        if dedicar(self.ctx, self.api, self.p["usuario"], S.nombre_visible(self.p), True, self):
            m = getattr(self, "mural", None)
            if m is not None:
                try:
                    m.cargar()
                except RuntimeError:
                    pass

    def _callar_cancion_perfil(self):
        f = getattr(self, "franja_cancion", None)
        if f is not None:
            try:
                f.salir()
            except RuntimeError:
                pass

    def _callar_presentacion(self):
        self._callar_cancion_perfil()
        f = self.franja
        if f is not None:
            try:
                f.salir()
            except RuntimeError:
                pass

    def hideEvent(self, e):
        # al dejar el perfil el fragmento se calla; al minimizar la ventana, no
        ventana = self.window()
        if ventana is None or not ventana.isMinimized():
            self._callar_presentacion()
        super().hideEvent(e)

    # ------------------------------------------------------------ temporadas
    def _marco_temporada(self, p):
        """El marco de temporada que se ve hoy (el mío sale al instante de este equipo)."""
        if p.get("privado") and not p.get("es_mio"):
            return None
        from ... import temporadas as T
        if p.get("es_mio"):
            return T.ESTADO.marco_mio()
        return (self.temporada_de or {}).get("marco")

    def _decoracion_temporada(self, temporada, alto_fondo, animar):
        """Nieve, corazones, calabazas... sobre la cabecera mientras dura la temporada."""
        from ... import temporadas as T
        deco = temporada or (T.ESTADO.principal() or {}).get("id")
        self.decoracion = None
        if not deco:
            return
        from ..temporadas_ui import DecoracionTemporada
        self.decoracion = DecoracionTemporada(deco, animar, padre=self.fondo)
        self.decoracion.setGeometry(0, 0, 2000, alto_fondo)
        self.decoracion.raise_()

    def _temporadas(self, p):
        """Insignias de temporada (en el mío, además, la temporada activa con su marco)."""
        if p["privado"] and not p["es_mio"]:
            return None
        try:
            from ..temporadas_ui import SeccionTemporadas
            self.seccion_temporadas = SeccionTemporadas(self.ctx, p["es_mio"], self.temporada_de)
        except Exception:  # noqa: BLE001 - las temporadas nunca deben romper el perfil
            return None
        if p["es_mio"] and not getattr(self, "_temporada_conectada", False):
            from ... import temporadas as T
            self._temporada_conectada = True          # una sola vez por página
            T.ESTADO.cambiado.connect(self._temporada_cambio)
        return self.seccion_temporadas

    def _temporada_cambio(self):
        """Me puse o me quité el marco: se repinta la cabecera."""
        from ... import temporadas as T
        try:
            actual = self.marco_temporada.t["id"] if self.marco_temporada is not None else None
        except RuntimeError:
            actual = None
        if self.p is not None and self.p.get("es_mio") and T.ESTADO.marco_mio() != actual:
            self._pintar(self.p)

    def _premium_de(self, p):
        """(marco, efecto) de esta persona. En mi perfil se ve al instante lo que acabo de elegir."""
        gestor = getattr(self.ctx, "premium", None)
        if p.get("es_mio") and gestor is not None:
            return gestor.marco_efectivo(), gestor.efecto_efectivo()
        return p.get("marco"), p.get("efecto_nombre")

    def _estadisticas(self, p, color):
        fila = QHBoxLayout()
        fila.setSpacing(12)
        datos = [(str(p["likes"]), "me gusta", "corazon_lleno"),
                 (str(p["num_subidas"]), "canciones subidas", "musica"),
                 (str(len(p["insignias"])), "insignias", "estrella")]
        if p["afinidad"] is not None:
            datos.append((f"{int(p['afinidad'])} %", "de afinidad contigo", "usuario"))
        tarjetas = []
        for valor, rotulo, icono in datos:
            f, v = PC.tarjeta()
            v.setContentsMargins(16, 12, 16, 12)
            v.setSpacing(0)
            h = QHBoxLayout()
            ic = QLabel()
            ic.setPixmap(iconos.pixmap(icono, 18, color))
            ic.setStyleSheet("background:transparent;")
            h.addWidget(ic)
            h.addWidget(PC.etiqueta(valor, "font-size:22px;font-weight:900;", False))
            h.addStretch(1)
            v.addLayout(h)
            v.addWidget(PC.etiqueta(rotulo, f"color:{C['texto3']};font-size:11.5px;", False))
            fila.addWidget(f, 1)
            tarjetas.append(f)
        caja = QWidget()
        caja.setLayout(fila)
        caja._tarjetas = tarjetas
        return caja

    # ------------------------------------------------------------ acciones
    def _abrir_adn(self):
        from ..adn_musical import abrir_adn
        abrir_adn(self.ctx, self.window())

    def _cifras(self, p, ps):
        """Seguidores · siguiendo · amigos · me gusta (como en la app). Seguidores y siguiendo llegan aparte
        (seguidores.sql); amigos, de lo social (perfil_v2.sql). Lo que la nube no sabe, no sale."""
        fila = QHBoxLayout()
        fila.setSpacing(28)
        self.cifras = {}

        def cifra(clave, valor, rotulo):
            caja = QWidget()
            caja.setStyleSheet("background:transparent;")
            v = QVBoxLayout(caja)
            v.setContentsMargins(0, 0, 0, 0)
            v.setSpacing(0)
            numero = PC.etiqueta(valor, f"color:{C['texto']};font-size:19px;font-weight:800;", False)
            texto = PC.etiqueta(rotulo, f"color:{C['texto2']};font-size:12px;font-weight:600;", False)
            v.addWidget(numero)
            v.addWidget(texto)
            caja.setVisible(valor != "")
            self.cifras[clave] = (caja, numero, texto)
            fila.addWidget(caja)
        from ... import seguidores as SG
        privado_ajeno = p["privado"] and not p["es_mio"]
        cifra("seguidores", "", "seguidores")
        cifra("seguidos", "", "siguiendo")
        amigos = (ps or {}).get("amigos")
        cifra("amigos", SG.numero_corto(amigos) if amigos is not None else "", "amigo" if amigos == 1 else "amigos")
        cifra("likes", "" if privado_ajeno else SG.numero_corto(p["likes"]), "me gusta")
        fila.addStretch(1)
        return fila

    def _poner_seguimiento(self, d):
        from ... import seguidores as SG
        cifras = getattr(self, "cifras", None) or {}
        for clave, rotulo in (("seguidores", None), ("seguidos", "siguiendo")):
            if clave not in cifras:
                continue
            caja, numero, texto = cifras[clave]
            try:
                caja.setVisible(d is not None)
                if d is not None:
                    numero.setText(SG.numero_corto(d[clave]))
                    texto.setText(rotulo or ("seguidor" if d[clave] == 1 else "seguidores"))
            except RuntimeError:
                pass

    def _acciones(self, p):
        fila = QHBoxLayout()
        fila.setSpacing(8)
        self.fila_acciones = fila
        if p["es_mio"]:
            fila.addWidget(PC.boton("Editar perfil", "principal", "editar", al_pulsar=self._editar))
            if not p["privado"]:
                self.bt_compartir = self._boton_compartir()
                fila.addWidget(self.bt_compartir)
            fila.addWidget(PC.boton("Subir música", "contorno", "compartir",
                                    al_pulsar=lambda: self.ctx.navegar({"pagina": "subir_musica"})))
            fila.addWidget(PC.boton("Tu ADN musical", "contorno", "estrella", al_pulsar=self._abrir_adn))
            estado = "Público" if p["publico"] else "Privado"
            ayuda = ("Cualquier persona mayor de 18 años puede verlo en Perfiles de Caudal." if p["publico"]
                     else "Solo tus amigos lo ven. Puedes hacerlo público al editar.")
            fila.addWidget(self._etiqueta_estado(f"Tu perfil es {estado.lower()}", ayuda))
            self._seguimiento(p, fila)
            fila.addStretch(1)
            return fila
        # Agregar (amistad) · Seguir · Me gusta · ⋯  (compartir, quitar, reportar y bloquear van en «⋯»)
        self._boton_amistad(p, fila)
        self._seguimiento(p, fila)
        if not p["privado"]:
            self.bt_like = PC.boton(self._texto_like(p), "contorno", "corazon_lleno" if p["di_like"] else "corazon",
                                    C["acento"] if p["di_like"] else C["texto"],
                                    "Quitar tu me gusta" if p["di_like"] else "Dar me gusta a este perfil", self._like)
            fila.addWidget(self.bt_like)
        mas = PC.boton_redondo("puntos", "Más opciones", self._menu_mas)
        fila.addWidget(mas)
        fila.addStretch(1)
        return fila

    def _seguimiento(self, p, fila):
        """Seguir sin ser amigos (supabase/seguidores.sql): las cifras «seguidores · siguiendo» y, en el perfil
        ajeno, «Seguir / Siguiendo». Se piden aparte: si la nube aún no lo tiene, no sale nada."""
        from ... import seguidores as SG
        if self.social is None or (p["privado"] and not p["es_mio"]):
            return
        api = SG.Seguidores(self.social.sesion)
        bt = None
        te_sigue = None
        if not p["es_mio"]:
            bt = PC.boton("Seguir", "contorno", "mas", ayuda="Verás lo que comparte. Seguir no los hace amigos.")
            bt.hide()
            fila.addWidget(bt)
            te_sigue = self._etiqueta_estado("Te sigue", "Esta persona te sigue")
            te_sigue.hide()
        estado = {"d": None, "ocupado": False}

        def pintar(d):
            estado["d"] = d
            self._poner_seguimiento(d)
            try:
                if te_sigue is not None:
                    te_sigue.setVisible(d is not None and bool(d["me_sigue"]))
                if bt is not None:
                    bt.setVisible(d is not None and (d["lo_sigo"] or d["puedo_seguir"]))
                    if d is not None:
                        bt.setText("  " + ("Siguiendo" if d["lo_sigo"] else "Seguir"))
                        bt.setIcon(iconos.icono("listo" if d["lo_sigo"] else "mas", 16, C["texto"]))
            except RuntimeError:
                pass

        def alternar():
            d = estado["d"]
            if d is None or estado["ocupado"]:
                return
            estado["ocupado"] = True
            seguir = not d["lo_sigo"]

            def listo(r):
                estado["ocupado"] = False
                sigue = r.get("estado") == "siguiendo"
                if seguir and not sigue:
                    PC.aviso(self.ctx, SG.aviso_de(r.get("estado")) or "No se pudo seguir a esta persona.")
                    return
                pintar(dict(d, lo_sigo=sigue, seguidores=SG._entero(r.get("seguidores"))))

            def fallo(e):
                estado["ocupado"] = False
                PC.aviso(self.ctx, S.explicar(e, "seguir a esta persona"))
            en_segundo_plano(api.seguir if seguir else api.dejar_de_seguir, p["usuario"], ok=listo, error=fallo,
                             dueno=self, urgente=True)
        if bt is not None:
            bt.clicked.connect(lambda _=False: alternar())
        if te_sigue is not None:
            fila.addWidget(te_sigue)
        en_segundo_plano(api.de, p["usuario"], ok=pintar, error=lambda _e: None, dueno=self)

    def _boton_compartir(self):
        return PC.boton("Compartir perfil", "contorno", "compartir",
                        ayuda="Crea una imagen vertical de este perfil para un estado o una historia",
                        al_pulsar=self._compartir)

    def _compartir(self):
        from .perfil_compartir import DialogoCompartirPerfil
        DialogoCompartirPerfil(self.ctx, self.p, self, social=self._ps_visible(self.p)).exec()

    def _etiqueta_estado(self, texto, ayuda=""):
        et = QLabel(texto)
        et.setToolTip(ayuda)
        et.setStyleSheet(f"background:{PC.rgba('#000000', 0.25)};color:{C['texto']};border-radius:13px;"
                         "padding:5px 12px;font-size:12px;font-weight:700;")
        return et

    def _texto_like(self, p):
        return f"{p['likes']}" if p["likes"] else "Me gusta"

    def _boton_amistad(self, p, fila):
        texto, accion, ayuda = S.accion_amistad(p["relacion"])
        if accion is None:
            return
        if accion == "escribir":
            fila.addWidget(PC.boton("Mensaje", "principal", "chat", ayuda=ayuda, al_pulsar=self._escribir))
            fila.addWidget(self._etiqueta_estado("✓ Amigos"))
            return
        nombre = "contorno" if accion in ("cancelar", "desbloquear") else "principal"
        fila.addWidget(PC.boton(texto, nombre, "mas" if accion in ("enviar", "aceptar") else None,
                                ayuda=ayuda, al_pulsar=lambda a=accion: self._amistad(a)))

    def _amistad(self, accion):
        p = self.p
        nombre = S.nombre_visible(p)
        if accion == "cancelar":
            if not PC.confirmar(self, "Cancelar solicitud", f"¿Cancelar la solicitud que le enviaste a {nombre}?",
                                "Cancelar solicitud"):
                return
            funcion, args = self.social.cancelar_solicitud, (p["id"],)
            nueva = lambda _r: "ninguna"   # noqa: E731
        elif accion == "desbloquear":
            funcion, args = self.social.desbloquear, (p["id"],)
            nueva = lambda _r: "ninguna"   # noqa: E731
        else:
            funcion, args = self.social.enviar_solicitud, (p["id"],)
            nueva = S.relacion_tras_envio

        def listo(r):
            if accion in ("enviar", "aceptar"):
                PC.aviso(self.ctx, S.mensaje_tras_envio(r, nombre))
            elif accion == "cancelar":
                PC.aviso(self.ctx, "Solicitud cancelada")
            else:
                PC.aviso(self.ctx, f"Desbloqueaste a {nombre}")
            self.cargar()
        en_segundo_plano(funcion, *args, ok=listo,
                         error=lambda e: PC.aviso(self.ctx, S.explicar(e, "hacer eso")),
                         dueno=self, urgente=True)

    def _escribir(self):
        p = self.p
        self.ctx.chat_pendiente = {"id": p["id"], "usuario": p["usuario"], "nombre": p["nombre"],
                                   "visible": S.nombre_visible(p)}
        self.ctx.navegar({"pagina": "mensajes"})

    def _like(self):
        p = self.p
        funcion = self.social.quitar_like if p["di_like"] else self.social.dar_like

        def listo(total):
            p["di_like"] = not p["di_like"]
            p["likes"] = total
            self._pintar(p)
        en_segundo_plano(funcion, p["id"], ok=listo,
                         error=lambda e: PC.aviso(self.ctx, S.explicar(e, "dar me gusta")),
                         dueno=self, urgente=True)

    def _menu_mas(self):
        from PySide6.QtGui import QCursor
        self._armar_menu_mas().exec(QCursor.pos())

    def _armar_menu_mas(self):
        """«⋯» del perfil ajeno: compartir, quitar de amigos, reportar y bloquear."""
        p = self.p
        m = QMenu(self)
        if not p["privado"]:
            m.addAction(iconos.icono("compartir", 16, C["texto2"]), "Compartir perfil", self._compartir)
        if p["relacion"] == "amigo":
            m.addAction(iconos.icono("cerrar", 16, C["texto2"]), "Quitar de mis amigos", self._quitar_amigo)
        m.addAction(iconos.icono("aviso", 16, C["texto2"]), "Reportar perfil", self._reportar)
        m.addAction(iconos.icono("candado", 16, C["texto2"]), "Bloquear", self._bloquear)
        return m

    MOTIVOS_REPORTE = ("Se hace pasar por otra persona", "Foto, nombre o descripción ofensivos",
                       "Spam o publicidad", "Acoso o amenazas", "Otro motivo")

    def _reportar(self):
        """Reportar el perfil (perfil_v2.sql: uno por persona, con tope por hora)."""
        from PySide6.QtWidgets import QInputDialog
        p = self.p
        motivo, ok = QInputDialog.getItem(self, "Reportar perfil", f"¿Qué pasa con el perfil de {S.nombre_visible(p)}?",
                                          list(self.MOTIVOS_REPORTE), 0, False)
        if not ok or not motivo:
            return

        def listo(r):
            PC.aviso(self.ctx, r if isinstance(r, str) and r.strip()
                     else "Gracias por avisar. El equipo de Caudal revisará este perfil.")
        en_segundo_plano(lambda: self.social.sesion.rpc("reportar_perfil", p_usuario=p["usuario"], p_motivo=motivo),
                         ok=listo, error=lambda e: PC.aviso(self.ctx, S.explicar(e, "enviar el reporte")),
                         dueno=self, urgente=True)

    def _quitar_amigo(self):
        p = self.p
        if not PC.confirmar(self, "Quitar amigo", f"¿Quitar a {S.nombre_visible(p)} de tus amigos? "
                            "Ya no podrán escribirse.", "Quitar"):
            return
        en_segundo_plano(self.social.quitar_amigo, p["id"],
                         ok=lambda _r: (PC.aviso(self.ctx, "Ya no son amigos"), self.cargar()),
                         error=lambda e: PC.aviso(self.ctx, S.explicar(e, "quitar al amigo")),
                         dueno=self, urgente=True)

    def _bloquear(self):
        p = self.p
        if not PC.confirmar(self, "Bloquear", f"¿Bloquear a {S.nombre_visible(p)}? No podrán verse, "
                            "escribirse ni enviarse solicitudes. Puedes desbloquear cuando quieras en "
                            "Mensajes → Amigos.", "Bloquear"):
            return

        def listo(_r):
            PC.aviso(self.ctx, f"Bloqueaste a {S.nombre_visible(p)}")
            self.cargar()
        en_segundo_plano(self.social.bloquear, p["id"], ok=listo,
                         error=lambda e: PC.aviso(self.ctx, S.explicar(e, "bloquear")),
                         dueno=self, urgente=True)

    def _editar(self):
        from .perfil_editar import DialogoEditarPerfil
        d = DialogoEditarPerfil(self.ctx, self.social, self.p, self)
        if d.exec() == QDialog.Accepted:
            self.cargar()

    # ------------------------------------------------------------ secciones
    def _aviso_privado(self, p):
        f, v = PC.tarjeta()
        v.addWidget(PC.etiqueta("Este perfil es privado", "font-size:17px;font-weight:800;"))
        v.addWidget(PC.etiqueta("Solo sus amigos pueden ver su descripción, su música y sus gustos. "
                                "Envíale una solicitud de amistad para conocerle mejor.",
                                f"color:{C['texto2']};"))
        return f

    def _invitar_a_completar(self):
        f, v = PC.tarjeta()
        v.addWidget(PC.etiqueta("Cuéntale al mundo quién eres", "font-size:17px;font-weight:800;"))
        v.addWidget(PC.etiqueta("Añade una foto, una descripción, tu canción favorita y un color. "
                                "Pulsa «Editar perfil» para empezar.", f"color:{C['texto2']};"))
        return f

    def _afinidad(self, p, color):
        f, v = PC.tarjeta()
        a = int(p["afinidad"])
        v.addWidget(PC.etiqueta(f"Os parecéis un {a} %", "font-size:17px;font-weight:800;"))
        v.addWidget(PC.BarraAfinidad(a, color))
        v.addWidget(PC.etiqueta("Lo calculamos con los artistas que los dos han escuchado en los últimos meses.",
                                f"color:{C['texto3']};font-size:11.5px;"))
        return f

    def _sobre(self, p, color):
        f, v = PC.tarjeta()
        if p["bio"]:
            v.addWidget(PC.etiqueta(p["bio"], "font-size:14px;"))
        if p["artista_fav"]:
            v.addWidget(PC.etiqueta(f"Artista favorito: <b>{_h(p['artista_fav'])}</b>", f"color:{C['texto2']};"))
        if p["generos"]:
            flujo = PC.FlujoChips()
            for g in p["generos"]:
                flujo.agregar(PC.chip_texto(g))
            v.addWidget(flujo)
        redes = getattr(self, "redes", None) or []
        if redes:
            from .perfil_social_ui import FilaRedes
            v.addWidget(FilaRedes(redes))
        return f

    def _favorita(self, p, color):
        c = p["cancion_fav"]
        f, v = PC.tarjeta(PC.mezclar(C["borde"], color, 0.6))
        f.setStyleSheet(f"QFrame#tarjeta_social{{background:qlineargradient(x1:0,y1:0,x2:1,y2:1,"
                        f"stop:0 {PC.tinte(color, 0.32)},stop:0.6 {C['panel']});border:1px solid "
                        f"{PC.mezclar(C['borde'], color, 0.6)};border-radius:16px;}}")
        v.addWidget(PC.etiqueta("CANCIÓN FAVORITA", f"color:{C['texto3']};font-size:11px;font-weight:800;"
                                                    "letter-spacing:1px;"))
        h = QHBoxLayout()
        h.setSpacing(18)
        por = Portada(148, radio=16)
        from PySide6.QtGui import QColor
        from PySide6.QtWidgets import QGraphicsDropShadowEffect
        brillo = QGraphicsDropShadowEffect(por)
        brillo.setBlurRadius(46)
        brillo.setOffset(0, 8)
        brillo.setColor(QColor(color))
        por.setGraphicsEffect(brillo)
        por.set_url(c["miniatura"] or (f"https://i.ytimg.com/vi/{c['video_id']}/hqdefault.jpg"
                                       if c["video_id"] else ""))
        h.addWidget(por)
        col = QVBoxLayout()
        col.addStretch(1)
        col.addWidget(PC.etiqueta(c["titulo"], "font-size:20px;font-weight:800;"))
        if c["artista"]:
            col.addWidget(PC.etiqueta(c["artista"], f"color:{C['texto2']};font-size:14px;"))
        pista = S.pista_de_favorita(c)
        if pista:
            fila = QHBoxLayout()
            fila.addWidget(PC.boton("Escuchar", "principal", "reproducir",
                                    al_pulsar=lambda: self.ctx.reproducir_pista(pista)))
            fila.addStretch(1)
            col.addSpacing(6)
            col.addLayout(fila)
        col.addStretch(1)
        h.addLayout(col, 1)
        v.addLayout(h)
        return f

    def _insignias(self, p):
        f, v = PC.tarjeta()
        v.addWidget(PC.titulo_seccion("Insignias"))
        flujo = PC.FlujoChips()
        for i in p["insignias"]:
            flujo.agregar(PC.chip_insignia(i))
        v.addWidget(flujo)
        return f

    def _top(self, p, color):
        f, v = PC.tarjeta()
        v.addWidget(PC.titulo_seccion("Lo más escuchado este mes"))
        if p["top_artistas"]:
            fila = QHBoxLayout()
            fila.setSpacing(14)
            for a in p["top_artistas"][:5]:
                caja = QVBoxLayout()
                caja.setSpacing(4)
                por = Portada(76, forma="redonda", icono="usuario")
                por.set_url(a.get("portada") or "")
                caja.addWidget(por, 0, Qt.AlignHCenter)
                n = PC.etiqueta(a["nombre"], "font-size:12px;font-weight:700;")
                n.setAlignment(Qt.AlignHCenter)
                n.setMaximumWidth(92)
                caja.addWidget(n)
                caja.addWidget(PC.etiqueta(f"{a.get('veces', 0)} veces",
                                           f"color:{C['texto3']};font-size:11px;"))
                fila.addLayout(caja)
            fila.addStretch(1)
            v.addLayout(fila)
        for x in p["top_canciones"][:5]:
            pista = S.pista_de_top(x)
            if pista:
                v.addWidget(self._fila_top(pista, x.get("veces", 0)))
        return f

    def _fila_top(self, pista, veces):
        b = QPushButton()
        b.setCursor(Qt.PointingHandCursor)
        b.setFixedHeight(54)
        b.setStyleSheet(f"QPushButton{{background:transparent;border:none;border-radius:10px;text-align:left;}}"
                        f"QPushButton:hover{{background:{C['superficie']};}}")
        h = QHBoxLayout(b)
        h.setContentsMargins(6, 4, 10, 4)
        por = Portada(42, radio=6)
        por.set_url(pista.get("miniatura") or "")
        h.addWidget(por)
        col = QVBoxLayout()
        col.setSpacing(0)
        col.addWidget(PC.etiqueta(pista["titulo"], "font-size:13px;font-weight:700;", False))
        col.addWidget(PC.etiqueta(pista["artista"], f"color:{C['texto2']};font-size:11.5px;", False))
        h.addLayout(col, 1)
        h.addWidget(PC.etiqueta(f"{veces} veces", f"color:{C['texto3']};font-size:11.5px;", False))
        for w in b.findChildren(QLabel):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        b.clicked.connect(lambda _=False: self.ctx.reproducir_pista(pista))
        return b

    # ------------------------------------------------------------ listas
    def _listas(self, p):
        """Las listas que su dueño eligió mostrar. En mi perfil salen todas, con una marca en las ocultas.
        La tarjeta se queda escondida hasta saber si hay algo que enseñar."""
        mio = p["es_mio"]
        f, v = PC.tarjeta()
        f.hide()
        v.addWidget(PC.titulo_seccion(
            "Mis listas" if mio else "Listas",
            "Solo se muestran las que eliges hacer públicas y mostrar aquí. "
            "Las marcadas las ves solo tú." if mio else "Listas que compartió con la comunidad."))
        cont = QVBoxLayout()
        cont.setSpacing(2)
        v.addLayout(cont)

        def pintar(listas):
            if not listas:
                return
            for l in listas:
                cont.addWidget(self._fila_lista(l, mio))
            f.show()
        en_segundo_plano(self.social.listas_de_perfil, self.usuario, ok=pintar,
                         error=lambda e: None, dueno=self)
        return f

    def _fila_lista(self, l, mio):
        b = QPushButton()
        b.setCursor(Qt.PointingHandCursor)
        b.setFixedHeight(58)
        b.setStyleSheet(f"QPushButton{{background:transparent;border:none;border-radius:10px;text-align:left;}}"
                        f"QPushButton:hover{{background:{C['superficie']};}}")
        h = QHBoxLayout(b)
        h.setContentsMargins(6, 4, 10, 4)
        por = Portada(46, radio=6)
        canciones = l.get("canciones") or []
        por.set_url(next((c.get("miniatura") for c in canciones if c.get("miniatura")), "") or "")
        h.addWidget(por)
        col = QVBoxLayout()
        col.setSpacing(0)
        col.addWidget(PC.etiqueta(l.get("nombre") or "Lista", "font-size:13px;font-weight:700;", False))
        total = int(l.get("total") or 0)
        col.addWidget(PC.etiqueta("1 canción" if total == 1 else f"{total} canciones",
                                  f"color:{C['texto2']};font-size:11.5px;", False))
        h.addLayout(col, 1)
        if mio and not l.get("en_perfil"):
            marca = "Privada" if not l.get("publica") else "Oculta en tu perfil"
            h.addWidget(PC.etiqueta(marca, f"color:{C['texto3']};font-size:11.5px;", False))
        for w in b.findChildren(QLabel):
            w.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        b.clicked.connect(lambda _=False, l=l: self._abrir_lista(l, mio))
        return b

    def _abrir_lista(self, l, mio):
        if mio:
            fila = self.ctx.coleccion.con.execute("SELECT id FROM listas WHERE uuid = ?",
                                                  (l.get("id"),)).fetchone()
            if fila:
                self.ctx.navegar({"pagina": "mi_lista", "id": fila["id"]})
                return

        def listo(d):
            pistas = [x for x in (S.pista_de_item(i) for i in (d or {}).get("canciones") or []) if x]
            if not pistas:
                self.ctx.aviso.emit("Esta lista no tiene canciones para escuchar.")
                return
            self.ctx.reproducir_lista(pistas, 0, {"tipo": "lista_publica", "id": l.get("id"),
                                                  "titulo": l.get("nombre") or "Lista"})
        en_segundo_plano(self.social.ver_lista_publica, l.get("id"), ok=listo,
                         error=lambda e: self.ctx.aviso.emit(S.explicar(e, "abrir la lista")),
                         dueno=self, urgente=True)

    def _subidas(self, p):
        f, v = PC.tarjeta()
        v.addWidget(PC.titulo_seccion("Música subida" if not p["es_mio"] else "Mi música",
                                      "Canciones que compartió con la comunidad." if not p["es_mio"] else
                                      "Lo que subiste. Las puede escuchar toda la comunidad."))
        subidas = p["subidas"]
        if not subidas:
            v.addWidget(PC.etiqueta("Todavía no subió música." if not p["es_mio"] else
                                    "Aún no subiste nada. Pulsa «Subir música» para compartir tu primera canción.",
                                    f"color:{C['texto2']};"))
            return f
        publicas = [s for s in subidas if s["estado"] == "publicada"]
        if publicas:
            v.addWidget(PC.boton("Reproducir todo", "contorno", "reproducir",
                                 al_pulsar=lambda: PC.reproducir_subidas(self.ctx, self.social, publicas, 0, self)))
        for i, s in enumerate(subidas):
            t = PC.TarjetaSubida(s, propia=p["es_mio"], mostrar_autor=False)
            t.reproducir.connect(lambda s=s: self._tocar(s, subidas))
            t.reportar.connect(lambda s=s: PC.reportar_subida(self.ctx, self.social, s, self))
            t.borrar.connect(lambda s=s: PC.borrar_subida(self.ctx, self.social, s, self, self.cargar))
            v.addWidget(t)
        return f


    def _tocar(self, s, subidas):
        pub = [x for x in subidas if x["estado"] == "publicada"]
        if s in pub:
            PC.reproducir_subidas(self.ctx, self.social, pub, pub.index(s), self)
        else:
            PC.reproducir_subidas(self.ctx, self.social, [s], 0, self)


def _sin_marco(marco):
    """¿Sin marco de donador? (el Aro Caudal solo se pone si no lleva otro)."""
    from ...premium_datos import NINGUNO
    return not marco or marco == NINGUNO


def _h(t):
    return str(t).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
