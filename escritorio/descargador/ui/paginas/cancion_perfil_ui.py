# -*- coding: utf-8 -*-
"""La canción de fondo del perfil de un donador (supabase/cancion_perfil_donador.sql), en el escritorio.

En la app del teléfono suena sola y suave al abrir el perfil (con un motor aparte). Aquí se muestra la canción
con un botón «Escuchar su canción»: si no suena nada, toca su tramo (hasta 30 s) con el reproductor de la app,
igual que la canción de presentación, y lo de antes vuelve al callarse; si ya suena música, la canción se pone
completa (la persona lo pidió). Las de la Comunidad se ponen completas. Si la nube aún no tiene la función, o
la persona no tiene canción, no se ve nada.

    FranjaCancionPerfil(ctx, api, usuario, color)   # api: PerfilSocialApi
"""

from PySide6.QtCore import QTimer
from PySide6.QtWidgets import QFrame, QHBoxLayout, QSizePolicy, QVBoxLayout, QWidget

from ... import perfil_social as PS
from ... import social as S
from ...hilos import en_segundo_plano
from ..componentes import Portada
from ..estilos import C
from . import perfil_comun as PC
from . import perfil_social_ui as PSU

LARGO_MAXIMO = 30


def _t(v):
    return str(v or "").strip()


def cancion_perfil_limpia(v):
    """La respuesta de `cancion_perfil_donador` lista para usar, o None (sin canción o algo raro)."""
    if isinstance(v, list):
        v = v[0] if v else None
    if not isinstance(v, dict) or not isinstance(v.get("cancion"), dict):
        return None
    c = v["cancion"]
    try:
        inicio = max(0, min(3600, int(v.get("inicio") or 0)))
        largo = max(5, min(LARGO_MAXIMO, int(v.get("largo") or 20)))
    except (TypeError, ValueError):
        return None
    vid, sid = _t(c.get("video_id")), _t(c.get("subida_id"))
    if not vid and not (sid and _t(c.get("audio"))):
        return None
    return {"video_id": vid, "subida_id": sid, "titulo": _t(c.get("titulo")), "artista": _t(c.get("artista")),
            "miniatura": _t(c.get("miniatura")), "audio": _t(c.get("audio")), "portada": _t(c.get("portada")),
            "duracion": int(c.get("duracion") or 0), "subido_por": _t(c.get("subido_por")),
            "inicio": inicio, "largo": largo}


def leer_cancion_perfil(api, usuario):
    """Bloquea: úsalo con `en_segundo_plano`. None si no hay o si la nube aún no tiene la función."""
    if api is None:
        return None
    return cancion_perfil_limpia(api._leer("cancion_perfil_donador", p_usuario=_t(usuario).lower()))


class FranjaCancionPerfil(QWidget):
    def __init__(self, ctx, api, usuario, color, padre=None):
        super().__init__(padre)
        self.ctx, self.api, self.usuario, self.color = ctx, api, usuario, color
        self.c = None
        self.sonador = None
        self.sonando = False
        self.v = QVBoxLayout(self)
        self.v.setContentsMargins(0, 0, 0, 0)
        self.setVisible(False)
        en_segundo_plano(leer_cancion_perfil, api, usuario, ok=self._llego, error=lambda _e: None,
                         dueno=self, urgente=True)

    def _llego(self, c):
        self.c = c
        self._pintar()

    def _pintar(self):
        PC.limpiar(self.v)
        c = self.c
        if c is None:
            self.setVisible(False)
            return
        tono = self.color
        f = QFrame()
        f.setObjectName("franja_cancion_perfil")
        alfa = 0.30 if self.sonando else 0.16
        f.setStyleSheet(f"QFrame#franja_cancion_perfil{{background:qlineargradient(x1:0,y1:0,x2:1,y2:0,"
                        f"stop:0 {PC.mezclar(C['panel'], tono, alfa)},stop:0.75 {C['panel']},stop:1 {C['panel']});"
                        f"border:1px solid {PC.rgba(tono, 0.6 if self.sonando else 0.28)};border-radius:20px;}}")
        h = QHBoxLayout(f)
        h.setContentsMargins(9, 8, 8, 8)
        h.setSpacing(10)
        por = Portada(42, forma="redonda")
        mini = c["miniatura"] or (S.url_musica(c["portada"]) if c["portada"] else "")
        por.set_url(mini)
        h.addWidget(por)
        col = QVBoxLayout()
        col.setSpacing(1)
        rot = "SONANDO SU CANCIÓN" if self.sonando else "SU CANCIÓN DE PERFIL"
        col.addWidget(PC.etiqueta(rot, f"color:{PC.mezclar(tono, '#FFFFFF', 0.5)};font-size:10.5px;"
                                       "font-weight:800;letter-spacing:0.6px;", False))
        texto = f"{c['titulo']} · {c['artista']}" if c["artista"] else (c["titulo"] or "Una canción")
        t = PC.etiqueta(texto, "font-size:13.5px;font-weight:700;", False)
        t.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        col.addWidget(t)
        h.addLayout(col, 1)
        if self.sonando:
            self.bt = PC.boton_redondo("altavoz_mute", "Silenciar", self.callar, 36)
        else:
            self.bt = PC.boton("Escuchar su canción", "principal", "reproducir", al_pulsar=self.escuchar)
        h.addWidget(self.bt)
        self.v.addWidget(f)
        self.setVisible(True)

    def escuchar(self):
        c = self.c
        if c is None:
            return
        if c["video_id"]:
            pr = {"cancion": {"video_id": c["video_id"], "titulo": c["titulo"], "artista": c["artista"],
                              "miniatura": c["miniatura"]}, "inicio": c["inicio"]}
            s = PSU.SonadorPresentacion(self.ctx, pr, largo=c["largo"], al_terminar=self._termino,
                                        titulo=f"Canción del perfil de @{self.usuario}")
            if s.puede_sonar() and s.iniciar():
                self.sonador = s
                self.sonando = True
                self._pintar()
                return
            pista = PS.pista_de_cancion(pr["cancion"])
            if pista and hasattr(self.ctx, "reproducir_pista"):
                self.ctx.reproducir_pista(pista)
            return
        # de la Comunidad: completa, como cualquier canción subida
        social = PC.social_de_ctx(self.ctx)
        sub = {"id": c["subida_id"], "ruta": c["audio"], "portada": c["portada"], "titulo": c["titulo"],
               "artista": c["artista"], "album": "", "duracion": c["duracion"], "usuario": c["subido_por"]}
        try:
            PC.reproducir_subidas(self.ctx, social, [sub], 0, dueno=self)
        except Exception:  # noqa: BLE001
            PC.aviso(self.ctx, "No se pudo poner esa canción ahora. Inténtalo otra vez.")

    def _termino(self):
        try:
            if self.sonando:
                self.sonando = False
                self.sonador = None
                QTimer.singleShot(0, self, self._pintar)
        except RuntimeError:
            pass

    def callar(self):
        s = self.sonador
        self.sonador = None
        if s is not None:
            s.al_terminar = None
            s.callar()
        self.sonando = False
        self._pintar()

    def salir(self):
        """Al dejar el perfil, el tramo se calla (si lo que suena sigue siendo él)."""
        s = self.sonador
        if s is not None:
            self.sonador = None
            s.al_terminar = None
            s.callar()
            self.sonando = False
