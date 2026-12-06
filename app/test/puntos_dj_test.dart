// «puntos_dj»: los 8 pads de cada canción, una fila por canción en `guardados` (la tabla que ya viaja
// entre el teléfono y la PC), con sus colores, el paso desde los 4 puntos viejos de 'platos_cues' y el
// formato que lee la PC.
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/platos.dart';
import 'package:caudal/nucleo/puntos_dj.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una colección de mentira con `guardados` y `estado` en memoria (y lo que se mandaría a la nube).
class ColeccionGuardados extends ChangeNotifier implements Coleccion {
  final filas = <String, Json>{};
  final estados = <String, Object?>{};
  final anotado = <String>[];

  @override
  Future<void> guardar(Json el) async {
    filas['${el['tipo']}|${el['id']}'] = Map<String, dynamic>.from(el);
    anotado.add('guardado_poner ${el['tipo']} ${el['id']}');
  }

  @override
  Future<void> olvidar(String tipo, String id) async {
    filas.remove('$tipo|$id');
    anotado.add('guardado_quitar $tipo $id');
  }

  @override
  bool guardado(String tipo, String id) => filas.containsKey('$tipo|$id');

  @override
  Future<List<Json>> guardados([String? tipo]) async =>
      [for (final e in filas.entries) if (tipo == null || e.key.startsWith('$tipo|')) e.value];

  @override
  Future<dynamic> estado(String clave) async => estados[clave];
  @override
  Future<void> guardarEstado(String clave, Object? valor) async => estados[clave] = valor;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('una fila por canción con los 8 pads (y los colores solo si hay alguno elegido)', () async {
    final col = ColeccionGuardados();
    final p = PuntosDj(col);
    await p.cargar();
    await p.guardar('yt:a', PuntosCancion(puntos: [1.5, null, 3.25, null, null, null, null, 64.123456]));
    final fila = col.filas['puntos_dj|yt:a']!;
    expect(fila['tipo'], tipoPuntosDj);
    expect(fila['id'], 'yt:a');
    expect(fila['puntos'], [1.5, null, 3.25, null, null, null, null, 64.1235]);
    expect(fila.containsKey('colores'), isFalse);
    expect(col.anotado.single, 'guardado_poner puntos_dj yt:a', reason: 'viaja con la sincronización de guardados');
    await p.guardar('yt:b', PuntosCancion(puntos: [2.0], colores: [null, coloresPuntos[6]]));
    expect(col.filas['puntos_dj|yt:b']!['colores'], [null, coloresPuntos[6], null, null, null, null, null, null]);
    expect(p.mapa, {
      'yt:a': [1.5, null, 3.25, null, null, null, null, 64.123456],
      'yt:b': [2.0, null, null, null, null, null, null, null],
    });
  });

  test('sin ningún pad la fila se borra; lo que llega de la PC se lee al cargar', () async {
    final col = ColeccionGuardados();
    final p = PuntosDj(col);
    await p.guardar('yt:a', PuntosCancion(puntos: [1.0]));
    await p.guardar('yt:a', PuntosCancion());
    expect(col.filas, isEmpty);
    expect(col.anotado.last, 'guardado_quitar puntos_dj yt:a');
    // la PC escribió (tolerante: números raros, de más o de menos)
    col.filas['puntos_dj|yt:c'] = {'tipo': 'puntos_dj', 'id': 'yt:c', 'puntos': [10, 'x', -3, 4.5, null, 6, 7, 8, 9, 10]};
    col.filas['lista_inteligente|z'] = {'tipo': 'lista_inteligente', 'id': 'z'};
    await p.cargar();
    expect(p.de('yt:c').puntos, [10.0, null, null, 4.5, null, 6.0, 7.0, 8.0]);
    expect(p.mapa.keys, ['yt:c']);
    expect(p.de('yt:nada').vacio, isTrue);
  });

  test('los 4 puntos viejos (platos_cues) pasan a «puntos_dj» la primera vez', () async {
    final col = ColeccionGuardados()
      ..estados['platos_cues'] = {
        'yt:v': {'cue': 1.0, 'cues': [5.0, null, 7.5, null]},
      };
    final p = PuntosDj(col);
    await p.cargar();
    final x = p.de('yt:v');
    expect(x.puntos, [5.0, null, 7.5, null, null, null, null, null]);
    await Future<void>.delayed(Duration.zero);
    expect(col.filas['puntos_dj|yt:v']!['puntos'], [5.0, null, 7.5, null, null, null, null, null]);
  });

  test('como en la PC: el mapa entero también en el estado local «puntos_dj»; lo que solo está ahí sube', () async {
    final col = ColeccionGuardados();
    final p = PuntosDj(col);
    await p.guardar('yt:a', PuntosCancion(puntos: [1.0, 2.0]));
    expect(col.estados['puntos_dj'], {
      'yt:a': [1.0, 2.0, null, null, null, null, null, null],
    });
    await p.guardar('yt:a', PuntosCancion());
    expect(col.estados['puntos_dj'], isEmpty);
    // un teléfono con el mapa local pero sin la fila en la nube (p. ej. sin sesión al marcarlos)
    final col2 = ColeccionGuardados()
      ..estados['puntos_dj'] = {
        'yt:z': [3.5, null, null, null, null, null, null, null],
      };
    final p2 = PuntosDj(col2);
    await p2.cargar();
    expect(p2.de('yt:z').puntos.first, 3.5);
    await Future<void>.delayed(Duration.zero);
    expect(col2.filas['puntos_dj|yt:z']!['puntos'], [3.5, null, null, null, null, null, null, null]);
  });

  test('PuntosCancion.deGuardado aguanta cualquier cosa', () {
    expect(PuntosCancion.deGuardado(null).vacio, isTrue);
    expect(PuntosCancion.deGuardado({'puntos': 'no'}).vacio, isTrue);
    final c = PuntosCancion.deGuardado({'puntos': [1], 'colores': [0xFF00FF00, 'rojo']});
    expect(c.colores.take(2), [0xFF00FF00, null]);
  });
}
