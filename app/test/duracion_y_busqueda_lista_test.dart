// Dos fallos de la 2.11.0:
// * la duración llegaba como texto («215») desde grupos y «Escuchando ahora» y `as num?` rompía la
//   pantalla de la lista (TypeError en coleccion_pagina) y la carga de la canción;
// * con la búsqueda puesta en una lista, al tocar una canción la cola era solo lo encontrado: ahora
//   suena la lista entera desde la tocada.
import 'package:caudal/nucleo/duracion_segura.dart';
import 'package:caudal/ui/paginas/coleccion_pagina.dart' show indiceEnLista;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la duración se entiende venga como venga', () {
    expect(segundosDe(215), 215);
    expect(segundosDe(215.7), 215);
    expect(segundosDe('215'), 215);
    expect(segundosDe(' 3:35 '), 215);
    expect(segundosDe('1:02:03'), 3723);
    expect(segundosDe(null), 0);
    expect(segundosDe(''), 0);
    expect(segundosDe('abc'), 0);
    expect(segundosDe('3:xx'), 0);
    expect(segundosDe(double.nan), 0);
    expect(segundosDeDouble('12.5'), 12.5);
    expect(conDuracionNumerica({'duracion': '200'})['duracion'], 200);
  });

  test('con búsqueda, la canción tocada se busca en la lista entera', () {
    final todas = [
      {'clave': 'a', 'titulo': 'Uno'},
      {'clave': 'b', 'titulo': 'Dos amor'},
      {'clave': 'c', 'titulo': 'Tres'},
      {'clave': 'd', 'titulo': 'Cuatro amor'},
    ];
    final visibles = todas.where((p) => '${p['titulo']}'.contains('amor')).toList();
    // la segunda visible («Cuatro amor») es la cuarta de la lista
    expect(indiceEnLista(todas, visibles[1], 1), 3);
    // una copia (no la misma fila) se encuentra por su clave
    expect(indiceEnLista(todas, {'clave': 'b'}, 0), 1);
    // si no está, el respaldo dentro de los límites
    expect(indiceEnLista(todas, {'clave': 'zz'}, 9), 3);
  });
}
