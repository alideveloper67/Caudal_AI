# -*- coding: utf-8 -*-
"""Las pantallas nuevas de la biblioteca, conectadas a la navegación de la ventana con un solo punto
(como perfil_rutas):

    {"pagina": "duplicados"}                     # canciones repetidas por su sonido
    {"pagina": "lista_inteligente", "id": uuid}  # una lista inteligente (sin id o "editar": crearla)
    {"pagina": "etiquetas"}                      # arreglar etiquetas de lo descargado con MusicBrainz
"""

PAGINAS_BIBLIOTECA = ("duplicados", "lista_inteligente", "etiquetas")


def fabricar(ctx, destino):
    pag = (destino or {}).get("pagina")
    if pag == "duplicados":
        from .duplicados import PaginaDuplicados
        return PaginaDuplicados(ctx)
    if pag == "lista_inteligente":
        from .lista_inteligente import PaginaListaInteligente
        return PaginaListaInteligente(ctx, destino)
    if pag == "etiquetas":
        from .etiquetas import PaginaEtiquetas
        return PaginaEtiquetas(ctx)
    return None
