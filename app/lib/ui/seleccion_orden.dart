import 'package:flutter/material.dart';

import '../nucleo/coleccion.dart';
import '../nucleo/orden_pistas.dart';
import '../nucleo/seleccion.dart';
import 'servicios.dart';
import 'tema.dart';

/// «Ordenar» del modo selección: se elige el criterio y lo elegido se reacomoda en los mismos
/// huecos que ocupaba (con «Todas», la pantalla entera). Devuelve true si se ordenó.
Future<bool> ordenarDesdeSeleccion(BuildContext context, Servicios s) async {
  final sel = s.seleccion;
  final lista = sel.lista;
  final reordenar = lista?.reordenar;
  if (lista == null || reordenar == null) return false;
  final todas = (lista.todasEnOrden ?? lista.visibles)();
  final enPantalla = {for (final p in todas) SeleccionPistas.clave(p)};
  final elegidas = [for (final p in todas) if (sel.esta(p)) p];
  if (elegidas.length < 2) {
    s.avisar('Elige al menos dos canciones para ordenarlas');
    return false;
  }
  final campo = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => HojaOrdenar(
      cuenta: elegidas.length,
      todas: elegidas.length == enPantalla.length,
      guarda: lista.listaPropia != null,
    ),
  );
  if (campo == null) return false;
  Map<String, double>? agregadas;
  final id = lista.listaPropia;
  if (id != null && campo == 'agregada') {
    // «Añadida» en una lista tuya: cuándo entró a ESTA lista
    try {
      final filas = await s.coleccion.db
          .query('lista_items', columns: ['clave', 'agregada'], where: 'lista_id = ?', whereArgs: [id]);
      agregadas = {
        for (final f in filas)
          if (f['agregada'] is num) '${f['clave']}': (f['agregada'] as num).toDouble(),
      };
    } catch (_) {}
  }
  final nueva = await ordenarSeleccion(s.coleccion, todas, elegidas, campo, agregadas: agregadas);
  await reordenar(nueva);
  return true;
}

/// La hoja con los seis criterios.
class HojaOrdenar extends StatelessWidget {
  const HojaOrdenar({super.key, required this.cuenta, required this.todas, required this.guarda});
  final int cuenta;
  final bool todas;
  final bool guarda;

  static const _iconos = {
    'titulo': Icons.sort_by_alpha_rounded,
    'artista': Icons.person_outline_rounded,
    'bpm': Icons.speed_rounded,
    'energia': Icons.bolt_rounded,
    'agregada': Icons.schedule_rounded,
    'reproducciones': Icons.trending_up_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final que = todas ? 'Toda la lista' : 'Las $cuenta elegidas, en los mismos lugares que ocupan';
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 2),
            child: Text('Ordenar', style: estiloTituloSeccion),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(guarda ? '$que. El orden queda guardado en tu lista.' : '$que. Solo cambia lo que ves aquí.',
                style: estiloSecundario),
          ),
          for (final (campo, texto, _) in criteriosOrden)
            ListTile(
              leading: Icon(_iconos[campo], color: C.acento),
              title: Text(texto, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: campo == 'bpm' || campo == 'energia'
                  ? const Text('Las que aún no se midieron van al final', style: estiloDetalle)
                  : null,
              onTap: () => Navigator.pop(context, campo),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}

/// «Mover a otra lista»: añade lo elegido a otra lista tuya y lo quita de esta, con un solo
/// «Deshacer» que lo deja todo como estaba (también el orden).
Future<bool> moverAOtraLista(BuildContext context, Servicios s, int origen, List<Json> elegidas) async {
  final col = s.coleccion;
  final listas = [for (final l in await col.listas()) if ((l['id'] as num?)?.toInt() != origen) l];
  if (!context.mounted) return false;
  if (listas.isEmpty) {
    s.avisar('No tienes otra lista. Crea una desde tu biblioteca.');
    return false;
  }
  final destino = await showModalBottomSheet<Json>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('Mover ${elegidas.length} ${elegidas.length == 1 ? 'canción' : 'canciones'} a…',
                style: estiloTituloSeccion),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final l in listas)
                ListTile(
                  leading: const Icon(Icons.queue_music_rounded, color: C.texto2),
                  title: Text('${l['nombre']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${l['n'] ?? 0} canciones', style: estiloDetalle),
                  onTap: () => Navigator.pop(ctx, l),
                ),
            ]),
          ),
        ]),
      ),
    ),
  );
  if (destino == null) return false;
  final idDestino = (destino['id'] as num).toInt();
  final antes = [for (final p in await col.pistasDeLista(origen)) '${p['clave']}'];
  final mover = [for (final p in elegidas) if (antes.contains('${p['clave']}')) p];
  if (mover.isEmpty) return false;
  final entraron = await col.agregarAListaDetalle(idDestino, mover);
  await col.quitarVariasDeLista(origen, [for (final p in mover) '${p['clave']}']);
  final n = mover.length;
  s.avisar('$n ${n == 1 ? 'canción movida' : 'canciones movidas'} a «${destino['nombre']}»', deshacer: () async {
    if (entraron.isNotEmpty) await col.quitarVariasDeLista(idDestino, entraron);
    await col.agregarALista(origen, mover);
    await col.moverEnLista(origen, antes);
  });
  return true;
}
