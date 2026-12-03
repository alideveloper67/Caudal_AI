// «Ordenar» del modo selección: criterios y orden dentro de los huecos de lo elegido.
import 'package:caudal/nucleo/orden_pistas.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _p(String c) => {'clave': c, 'titulo': c};

void main() {
  final pistas = [_p('a'), _p('b'), _p('c'), _p('d')];
  final rasgos = <Map<String, dynamic>>[
    {'clave': 'a', 'titulo': 'Zeta', 'artista': 'Ábaco', 'bpm': 128.0, 'energia': 0.9, 'agregada': 10.0, 'reproducciones': 1},
    {'clave': 'b', 'titulo': 'alfa', 'artista': 'beto', 'bpm': null, 'energia': null, 'agregada': 30.0, 'reproducciones': 7},
    {'clave': 'c', 'titulo': 'Ñandú', 'artista': 'Carla', 'bpm': 90.0, 'energia': 0.2, 'agregada': null, 'reproducciones': 0},
    {'clave': 'd', 'titulo': 'Medio', 'artista': 'abel', 'bpm': 110.0, 'energia': 0.5, 'agregada': 20.0, 'reproducciones': 7},
  ];
  List<String> claves(List<Map<String, dynamic>> l) => [for (final p in l) '${p['clave']}'];

  test('seis criterios con su sentido', () {
    expect(criteriosOrden.map((c) => c.$1), ['titulo', 'artista', 'bpm', 'energia', 'agregada', 'reproducciones']);
    expect(sentidoDe('agregada'), 'desc');
    expect(sentidoDe('bpm'), 'asc');
  });

  test('cada criterio; lo que no se sabe va al final en su orden', () {
    expect(claves(ordenar(pistas, rasgos, 'titulo')), ['b', 'd', 'c', 'a']); // sin tildes ni mayúsculas
    expect(claves(ordenar(pistas, rasgos, 'artista')), ['a', 'd', 'b', 'c']);
    expect(claves(ordenar(pistas, rasgos, 'bpm')), ['c', 'd', 'a', 'b']);
    expect(claves(ordenar(pistas, rasgos, 'energia')), ['c', 'd', 'a', 'b']);
    expect(claves(ordenar(pistas, rasgos, 'agregada', 'desc')), ['b', 'd', 'a', 'c']);
    expect(claves(ordenar(pistas, rasgos, 'reproducciones', 'desc')), ['b', 'd', 'a', 'c']); // empate estable
  });

  test('ordenar unas pocas las cambia de sitio solo entre sí', () {
    final todas = [_p('x'), ...pistas, _p('y')];
    final elegidas = [pistas[0], pistas[2], pistas[3]]; // a, c, d
    final r = ordenarSeleccionCon(todas, elegidas, [rasgos[0], rasgos[2], rasgos[3]], 'bpm');
    expect(claves(r), ['x', 'c', 'b', 'd', 'a', 'y']);
  });

  test('«Añadida» usa la fecha de entrada a esta lista si se da', () {
    final r = ordenarSeleccionCon(pistas, pistas, rasgos, 'agregada', agregadas: {'c': 99.0, 'a': 1.0});
    expect(claves(r), ['c', 'b', 'd', 'a']);
  });
}
