// Listas inteligentes: las reglas, el orden, el límite y lo que se lee de la colección (sin red).
// Mismos casos que escritorio/pruebas/test_listas_inteligentes.py.
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/listas_inteligentes.dart';
import 'package:caudal/nucleo/rasgos_biblioteca.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const ahora = 1800000000.0;
const dia = 86400.0;

Json _r([Json k = const {}]) => {
      'clave': 'yt:x', 'titulo': 'Canción', 'artista': 'Artista', 'me_gusta': false, 'descargada': false,
      'genero': '', 'animo': '', 'bpm': null, 'tonalidad': null, 'energia': null, 'reproducciones': 0,
      'ultima_escucha': null, 'agregada': null, 'duracion': 200, 'fuente': 'youtube', ...k,
    };

void main() {
  test('el ejemplo del pedido: BPM, sin escuchar y me gusta', () {
    final d = {
      'modo': 'todas',
      'reglas': [
        {'campo': 'bpm', 'op': 'entre', 'valor': [120, 128]},
        {'campo': 'ultima_escucha', 'op': 'hace_mas', 'valor': 30},
        {'campo': 'me_gusta', 'op': 'es', 'valor': true},
      ],
    };
    expect(coincide(d, _r({'bpm': 124, 'me_gusta': true, 'ultima_escucha': ahora - 40 * dia}), ahora: ahora), isTrue);
    expect(coincide(d, _r({'bpm': 120, 'me_gusta': true}), ahora: ahora), isTrue);
    expect(coincide(d, _r({'bpm': 124, 'me_gusta': true, 'ultima_escucha': ahora - 3 * dia}), ahora: ahora), isFalse);
    expect(coincide(d, _r({'bpm': 130, 'me_gusta': true}), ahora: ahora), isFalse);
    expect(coincide(d, _r({'bpm': 124, 'me_gusta': false}), ahora: ahora), isFalse);
    expect(coincide(d, _r({'bpm': null, 'me_gusta': true}), ahora: ahora), isFalse);
  });

  test('modo alguna', () {
    final d = {
      'modo': 'alguna',
      'reglas': [
        {'campo': 'genero', 'op': 'es', 'valor': 'salsa'},
        {'campo': 'artista', 'op': 'contiene', 'valor': 'fonsi'},
      ],
    };
    expect(coincide(d, _r({'genero': 'salsa'}), ahora: ahora), isTrue);
    expect(coincide(d, _r({'artista': 'Luis Fonsi'}), ahora: ahora), isTrue);
    expect(coincide(d, _r({'genero': 'rock', 'artista': 'Queen'}), ahora: ahora), isFalse);
  });

  group('cada operador', () {
    final casos = <(Json, Json, bool)>[
      ({'campo': 'artista', 'op': 'contiene', 'valor': 'BAD'}, {'artista': 'Bad Bunny'}, true),
      ({'campo': 'artista', 'op': 'no_contiene', 'valor': 'bad'}, {'artista': 'Bad Bunny'}, false),
      ({'campo': 'artista', 'op': 'es', 'valor': 'queen'}, {'artista': 'Queen'}, true),
      ({'campo': 'titulo', 'op': 'contiene', 'valor': 'cancion'}, {'titulo': 'Canción triste'}, true),
      ({'campo': 'genero', 'op': 'no_es', 'valor': 'urbano'}, {'genero': ''}, true),
      ({'campo': 'animo', 'op': 'es', 'valor': 'triste'}, {'animo': 'triste'}, true),
      ({'campo': 'energia', 'op': 'menor', 'valor': 40}, {'energia': 0.3}, true),
      ({'campo': 'energia', 'op': 'mayor', 'valor': 40}, {'energia': 0.3}, false),
      ({'campo': 'energia', 'op': 'mayor', 'valor': 40}, {'energia': null}, false),
      ({'campo': 'reproducciones', 'op': 'mayor', 'valor': 5}, {'reproducciones': 6}, true),
      ({'campo': 'reproducciones', 'op': 'menor', 'valor': 1}, {'reproducciones': 0}, true),
      ({'campo': 'duracion', 'op': 'entre', 'valor': [3, 4]}, {'duracion': 200}, true),
      ({'campo': 'duracion', 'op': 'entre', 'valor': '4-3'}, {'duracion': 260}, false),
      ({'campo': 'agregada', 'op': 'hace_menos', 'valor': 7}, {'agregada': ahora - 2 * dia}, true),
      ({'campo': 'agregada', 'op': 'hace_menos', 'valor': 7}, {'agregada': null}, false),
      ({'campo': 'ultima_escucha', 'op': 'nunca', 'valor': null}, {'ultima_escucha': null}, true),
      ({'campo': 'fuente', 'op': 'es', 'valor': 'archivo'}, {'fuente': 'archivo'}, true),
      ({'campo': 'descargada', 'op': 'es', 'valor': false}, {'descargada': false}, true),
      ({'campo': 'tonalidad', 'op': 'es', 'valor': '8a'}, {'tonalidad': '8A'}, true),
      ({'campo': 'bpm', 'op': 'entre', 'valor': [100, 90]}, {'bpm': 95}, true),
    ];
    for (final (regla, rasgos, esperado) in casos) {
      test('$regla $rasgos', () => expect(cumple(regla, _r(rasgos), ahora: ahora), esperado));
    }
  });

  test('una regla a medio escribir no filtra', () {
    expect(cumple({'campo': 'bpm', 'op': 'entre', 'valor': ['', null]}, _r(), ahora: ahora), isTrue);
    expect(coincide({'reglas': [{'campo': 'bpm', 'op': 'mayor', 'valor': 'abc'}]}, _r(), ahora: ahora), isTrue);
  });

  test('orden, límite y lo desconocido al final', () {
    final datos = [(128.0, 'b'), (null, 'a'), (90.0, 'c'), (110.0, 'd')];
    final pares = [
      for (var i = 0; i < datos.length; i++)
        (<String, dynamic>{'clave': '$i'}, _r({'clave': '$i', 'bpm': datos[i].$1, 'titulo': datos[i].$2})),
    ];
    List<String> claves(Json d) => [for (final (p, _) in evaluar(d, pares, ahora: ahora)) '${p['clave']}'];
    final d = <String, dynamic>{'reglas': [], 'orden': {'campo': 'bpm', 'sentido': 'asc'}, 'limite': 3};
    expect(claves(d), ['2', '3', '0']);
    d['orden'] = {'campo': 'bpm', 'sentido': 'desc'};
    d['limite'] = 0;
    expect(claves(d), ['0', '3', '2', '1']);
    d['orden'] = {'campo': 'titulo', 'sentido': 'asc'};
    expect(claves(d), ['1', '0', '2', '3']);
    d['orden'] = {'campo': 'azar'};
    expect(claves(d)..sort(), ['0', '1', '2', '3']);
    expect(contar({'reglas': [{'campo': 'bpm', 'op': 'mayor', 'valor': 100}]}, pares, ahora: ahora), 2);
  });

  test('describir', () {
    final d = {
      'modo': 'todas',
      'reglas': [
        {'campo': 'bpm', 'op': 'entre', 'valor': [120, 128]},
        {'campo': 'me_gusta', 'op': 'es', 'valor': true},
        {'campo': 'ultima_escucha', 'op': 'hace_mas', 'valor': 30},
      ],
    };
    expect(describir(d), 'Tempo (BPM) entre 120 y 128 · Me gusta: sí · Última escucha hace más de 30 días');
    expect(describir({'reglas': []}), 'Todas tus canciones');
  });

  test('los ejemplos son válidos y cada campo tiene operadores y opciones', () {
    for (final (_, _, reglas) in ejemplosListas()) {
      expect(reglas.every(reglaValida), isTrue);
    }
    for (final e in camposListas.entries) {
      expect(operadores[e.value.$2], isNotEmpty);
      if (e.value.$2 == 'opcion') expect(opcionesDe(e.key), isNotEmpty);
    }
  });

  test('guardar, leer, borrar y evaluar con la colección', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final col = await Coleccion.abrirEn(inMemoryDatabasePath);
    final pistas = [
      for (var i = 0; i < 6; i++)
        <String, dynamic>{
          'tipo': 'pista', 'clave': 'yt:v${'$i'.padLeft(10, '0')}', 'video_id': 'v${'$i'.padLeft(10, '0')}',
          'titulo': 'Tema $i', 'artista': i.isOdd ? 'Grupo 5' : 'Queen', 'duracion': 180 + i,
        },
    ];
    for (final p in pistas.take(4)) {
      await col.alternarMeGusta(p);
    }
    final lid = await col.crearLista('Mía');
    await col.agregarALista(lid, pistas.sublist(3));
    // lo medido por el analizador de ritmo (solo se lee)
    await col.guardarEstado(claveCacheRitmo, {
      pistas[0]['clave']: {'bpm': 124.0, 'energia': 0.8, 'barras': [0.5]},
      pistas[1]['clave']: {'bpm': 90.0, 'energia': 0.3, 'barras': [0.5], 'camelot': '8a'},
    });
    await col.registrarEscucha(pistas[0], null);
    final li = ListasInteligentes(col);
    final d = nuevaListaInteligente('Para entrenar')
      ..['reglas'] = [
        {'campo': 'bpm', 'op': 'entre', 'valor': [120, 128]},
        {'campo': 'me_gusta', 'op': 'es', 'valor': true},
      ];
    await li.guardar(d);
    expect((await li.una('${d['id']}'))!['nombre'], 'Para entrenar');
    expect([for (final p in await li.pistasDe(d)) p['clave']], [pistas[0]['clave']]);
    final d2 = {...d, 'reglas': [{'campo': 'genero', 'op': 'es', 'valor': 'cumbia'}]};
    await li.guardar(d2);
    expect(await li.todas(), hasLength(1));
    expect({for (final p in await li.pistasDe(d2)) p['clave']}, {for (final i in [1, 3, 5]) pistas[i]['clave']});
    final d3 = {...d, 'reglas': [{'campo': 'reproducciones', 'op': 'menor', 'valor': 1}]};
    expect(await li.pistasDe(d3), hasLength(5));
    final tono = {...d, 'reglas': [{'campo': 'tonalidad', 'op': 'es', 'valor': '8A'}]};
    expect([for (final p in await li.pistasDe(tono)) p['clave']], [pistas[1]['clave']]);
    expect(() => li.guardar({...d, 'nombre': '  '}), throwsFormatException);
    await li.borrar('${d['id']}');
    expect(await li.todas(), isEmpty);
    await col.cerrar();
  });

  test('viajan con la cuenta: van a «guardados» y las de antes se pasan solas', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final col = await Coleccion.abrirEn(inMemoryDatabasePath);
    await col.guardarEstado(claveEstadoListas, [
      {...nuevaListaInteligente('De antes'), 'editada': 1.0},
    ]);
    final li = ListasInteligentes(col);
    expect([for (final d in await li.todas()) d['nombre']], ['De antes']);
    expect(await col.estado(claveEstadoListas), isEmpty);
    final nueva = await li.guardar(nuevaListaInteligente('Nueva'));
    expect(col.guardado(tipoListaInteligente, '${nueva['id']}'), isTrue);
    expect((await li.todas()).every((d) => !d.containsKey('tipo')), isTrue);
    await li.guardar({...nueva, 'nombre': 'Nueva (editada)'});
    expect([for (final d in await li.todas()) d['nombre']], ['De antes', 'Nueva (editada)']);
    await li.borrar('${nueva['id']}');
    expect([for (final d in await li.todas()) d['nombre']], ['De antes']);
    await col.cerrar();
  });
}