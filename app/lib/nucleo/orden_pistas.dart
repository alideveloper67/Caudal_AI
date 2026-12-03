/// «Ordenar» del modo selección y de las listas: por título, artista, tempo, energía, fecha en que
/// se añadió o veces escuchada. Mismos criterios que Caudal Escritorio
/// (escritorio/descargador/orden_pistas.py).
///
/// Ordenar lo elegido lo reacomoda en los MISMOS huecos que ocupaba: con «Todas» se ordena la
/// lista entera; con unas pocas, solo esas cambian de sitio entre sí.
library;

import 'coleccion.dart';
import 'huella_acustica.dart' show plano;
import 'rasgos_biblioteca.dart';

/// (campo, texto, sentido).
const criteriosOrden = <(String, String, String)>[
  ('titulo', 'Título (A-Z)', 'asc'),
  ('artista', 'Artista (A-Z)', 'asc'),
  ('bpm', 'Tempo (más lento primero)', 'asc'),
  ('energia', 'Energía (más calmada primero)', 'asc'),
  ('agregada', 'Añadida (más reciente primero)', 'desc'),
  ('reproducciones', 'Más escuchadas primero', 'desc'),
];

String sentidoDe(String campo) =>
    criteriosOrden.where((c) => c.$1 == campo).map((c) => c.$3).firstOrNull ?? 'asc';

(int, Object) _clave(String campo, Json r) {
  final v = r[campo];
  if (campo == 'titulo' || campo == 'artista') return (0, plano('${v ?? ''}'));
  if (v == null) return (1, 0);
  return (0, (v as num).toDouble());
}

/// Las pistas ordenadas por [campo] ([rasgos] en el mismo orden que [pistas]). Lo que no se
/// sabe (sin tempo medido…) va al final, conservando su orden.
List<Json> ordenar(List<Json> pistas, List<Json> rasgos, String campo, [String sentido = 'asc']) {
  final pares = [for (var i = 0; i < pistas.length; i++) (i, pistas[i], rasgos[i])];
  final con = [for (final x in pares) if (_clave(campo, x.$3).$1 == 0) x];
  final sin = [for (final x in pares) if (_clave(campo, x.$3).$1 == 1) x];
  con.sort((a, b) {
    final va = _clave(campo, a.$3).$2, vb = _clave(campo, b.$3).$2;
    var c = va is String ? va.compareTo(vb as String) : (va as double).compareTo(vb as double);
    if (sentido == 'desc') c = -c;
    return c != 0 ? c : a.$1.compareTo(b.$1); // estable, como en escritorio
  });
  return [for (final x in [...con, ...sin]) x.$2];
}

/// [todas] con las elegidas puestas en [ordenadas] dentro de los huecos que ocupaban.
List<T> ordenarEnHuecos<T>(List<T> todas, Set<String> elegidasIds, List<T> ordenadas, String Function(T) ident) {
  final huecos = [for (var i = 0; i < todas.length; i++) if (elegidasIds.contains(ident(todas[i]))) i];
  final salida = List<T>.of(todas);
  for (var k = 0; k < huecos.length && k < ordenadas.length; k++) {
    salida[huecos[k]] = ordenadas[k];
  }
  return salida;
}

/// [todas] con lo elegido ordenado por [campo] en sus huecos. [agregadas]: {clave: fecha} de
/// cuándo entró cada una a ESTA lista (para «Añadida»); si no, la fecha general.
Future<List<Json>> ordenarSeleccion(Coleccion col, List<Json> todas, List<Json> elegidas, String campo,
    {Map<String, double>? agregadas}) async {
  final rasgos = await rasgosDePistas(col, elegidas);
  return ordenarSeleccionCon(todas, elegidas, rasgos, campo, agregadas: agregadas);
}

/// Lo mismo que [ordenarSeleccion] con los rasgos ya leídos (sin base de datos: para pruebas).
List<Json> ordenarSeleccionCon(List<Json> todas, List<Json> elegidas, List<Json> rasgos, String campo,
    {Map<String, double>? agregadas}) {
  if (agregadas != null && agregadas.isNotEmpty) {
    rasgos = [
      for (final r in rasgos) agregadas.containsKey(r['clave']) ? {...r, 'agregada': agregadas[r['clave']]} : r,
    ];
  }
  final ordenadas = ordenar(elegidas, rasgos, campo, sentidoDe(campo));
  String ident(Json p) => '${p['clave'] ?? ''}';
  return ordenarEnHuecos(todas, {for (final p in elegidas) ident(p)}, ordenadas, ident);
}
