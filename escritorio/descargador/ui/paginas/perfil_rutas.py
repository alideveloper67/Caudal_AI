# -*- coding: utf-8 -*-
"""Un solo punto para conectar las pantallas sociales a la navegación de la ventana.

En `Ventana._fabricar` basta con:

    from .paginas.perfil_rutas import fabricar
    w = fabricar(self.ctx, destino)      # None si el destino no es social

Destinos (los que se pasan a ctx.navegar):
    {"pagina": "perfil", "usuario": "ana"}      # sin "usuario" -> mi perfil
    {"pagina": "directorio"}
    {"pagina": "amigos", "pestana": "amigos" | "solicitudes" | "seguidores" | "seguidos" | "bloqueados"}
    {"pagina": "subir_musica"}
    {"pagina": "subir_musica", "precarga": {"ruta_audio", "ruta_portada", "titulo", "artista", "album", "nota"}}
                                                # ya rellenada (p. ej. un mashup); los derechos los marca la persona
    {"pagina": "comunidad"}
    {"pagina": "revision"}                      # solo moderación: mostrar la entrada si revision.es_moderador
Para abrir un chat con un amigo desde cualquier sitio: `ctx.chat_pendiente = {"id", "usuario",
"nombre", "visible"}` y navegar a {"pagina": "mensajes"} (Mensajes lo recoge al abrirse).
"""

PAGINAS_SOCIALES = ("perfil", "directorio", "amigos", "subir_musica", "comunidad", "revision")


def fabricar(ctx, destino):
    pag = (destino or {}).get("pagina")
    if pag == "perfil":
        from .perfil import PaginaPerfil
        return PaginaPerfil(ctx, destino.get("usuario"))
    if pag == "directorio":
        from .directorio import PaginaDirectorio
        return PaginaDirectorio(ctx)
    if pag == "amigos":
        from .amigos import PaginaAmigos
        return PaginaAmigos(ctx, destino.get("pestana") or "solicitudes")
    if pag == "subir_musica":
        from .subir_musica import PaginaSubirMusica
        return PaginaSubirMusica(ctx, precarga=destino.get("precarga"))
    if pag == "comunidad":
        from .comunidad import PaginaComunidad
        return PaginaComunidad(ctx, destacar=destino.get("id"), de=destino.get("usuario"))
    if pag == "revision":
        from .revision import PaginaRevision
        return PaginaRevision(ctx)
    return None
