// Plantillas de transición y cambios guardados (nucleo/set_dj.dart), las dos hojas pequeñas del DJ:
//
// * [elegirPlantillaDj]: «Subida de fiesta», «Corte seco», «Filtro lento» o «Fundido largo» para un cambio (el
//   próximo del DJ en vivo o uno del Mezclador). En el teléfono no hay «Eco largo»: su motor no tiene eco.
// * [abrirCambiosGuardados]: los cambios que afinaste a mano en el Mezclador y que el DJ en vivo repite en
//   parejas parecidas; aquí se ven y se borran (como escritorio/descargador/ui/cambios_grabados.py).

import 'package:flutter/material.dart';

import '../nucleo/coleccion.dart';
import '../nucleo/set_dj.dart';
import 'servicios.dart';
import 'tema.dart';

/// Devuelve la clave de la plantilla elegida, '' para «que lo elija el DJ» (si [conNinguna]) o null si se cierra.
Future<String?> elegirPlantillaDj(BuildContext context,
    {String? actual, bool conNinguna = true, String titulo = 'Plantilla para el cambio'}) {
  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => SafeArea(
      child: ListaPlantillas(actual: actual, conNinguna: conNinguna, titulo: titulo, alElegir: (c) => Navigator.pop(ctx, c)),
    ),
  );
}

/// La lista de plantillas (sin servicios: se prueba tal cual).
class ListaPlantillas extends StatelessWidget {
  const ListaPlantillas(
      {super.key, this.actual, this.conNinguna = true, this.titulo = 'Plantilla para el cambio', required this.alElegir});
  final String? actual;
  final bool conNinguna;
  final String titulo;
  final ValueChanged<String> alElegir;

  static IconData icono(String clave) => switch (clave) {
        'subida' => Icons.trending_up_rounded,
        'corte' => Icons.content_cut_rounded,
        'filtro' => Icons.graphic_eq_rounded,
        _ => Icons.swap_horiz_rounded,
      };

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 4), child: Text(titulo, style: estiloTituloSeccion)),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('De un toque, cómo entra la siguiente. En el teléfono no hay eco: el «Eco largo» es del PC.',
                style: estiloSecundario),
          ),
          for (final p in plantillasDj)
            ListTile(
              key: ValueKey('plantilla-${p.clave}'),
              leading: Icon(icono(p.clave), color: C.acento),
              title: Text(p.nombre, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(p.ayuda, style: estiloSecundario),
              trailing: actual == p.clave ? Icon(Icons.check_rounded, color: C.acento) : null,
              onTap: () => alElegir(p.clave),
            ),
          if (conNinguna)
            ListTile(
              key: const ValueKey('plantilla-ninguna'),
              leading: const Icon(Icons.auto_awesome_rounded, color: C.texto2),
              title: const Text('Que lo elija el DJ', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Según el tempo, el tono y la energía de las dos canciones.', style: estiloSecundario),
              trailing: actual == null ? Icon(Icons.check_rounded, color: C.acento) : null,
              onTap: () => alElegir(''),
            ),
          const SizedBox(height: 8),
        ]),
      );
}

/// Abre la lista de los cambios guardados (se pueden borrar).
Future<void> abrirCambiosGuardados(BuildContext context) {
  final s = Caudal.of(context);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => CambiosGuardadosContenido(
        coleccion: s.coleccion,
        scroll: scroll,
        alCambiar: () => s.reproductor.olvidarGrabadasDj(),
        avisar: s.avisar,
      ),
    ),
  );
}

class CambiosGuardadosContenido extends StatefulWidget {
  const CambiosGuardadosContenido(
      {super.key, required this.coleccion, this.scroll, this.alCambiar, this.avisar});
  final Coleccion coleccion;
  final ScrollController? scroll;
  final VoidCallback? alCambiar;
  final void Function(String)? avisar;

  @override
  State<CambiosGuardadosContenido> createState() => _CambiosGuardadosContenidoState();
}

class _CambiosGuardadosContenidoState extends State<CambiosGuardadosContenido> {
  List<CambioGrabado>? _lista;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final l = await CambiosGrabados.leer(widget.coleccion);
    if (mounted) setState(() => _lista = l);
  }

  Future<void> _borrar(int i) async {
    await CambiosGrabados.borrar(widget.coleccion, i);
    widget.alCambiar?.call();
    widget.avisar?.call('Cambio borrado');
    await _cargar();
  }

  @override
  Widget build(BuildContext context) {
    final l = _lista;
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        const Text('Tus cambios guardados', style: estiloTituloSeccion),
        const SizedBox(height: 4),
        const Text(
          'Con «DJ en vivo» encendido, cuando dos canciones se parecen a una pareja de aquí (tempo, tono y energía), '
          'el cambio se hace como lo afinaste tú. Se guardan desde el Mezclador con «Guardar este cambio».',
          style: estiloSecundario,
        ),
        const SizedBox(height: 12),
        if (l == null) const Center(child: CircularProgressIndicator()),
        if (l != null && l.isEmpty) const Text('Aún no has guardado ningún cambio.', key: ValueKey('sin-cambios')),
        if (l != null)
          for (var i = 0; i < l.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l[i].nombre, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${l[i].descripcion} · ${l[i].fecha.day}/${l[i].fecha.month}/${l[i].fecha.year}',
                  style: estiloSecundario),
              trailing: IconButton(
                tooltip: 'Borrar este cambio',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () => _borrar(i),
              ),
            ),
      ],
    );
  }
}
