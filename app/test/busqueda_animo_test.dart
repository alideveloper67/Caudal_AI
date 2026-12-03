// Buscar por ánimo: lo que se entiende de frases en español (con negaciones e intensidad) y cómo
// se ordena tu biblioteca. Mismos casos que escritorio/pruebas/test_busqueda_animo.py.
import 'package:caudal/nucleo/busqueda_animo.dart';
import 'package:flutter_test/flutter_test.dart';

(Map<String, dynamic>, Map<String, dynamic>) _r(String clave,
    {String animo = '', String genero = '', double? bpm, double? energia}) {
  return (
    {'clave': clave, 'titulo': clave},
    {
      'clave': clave, 'titulo': clave, 'artista': '', 'me_gusta': false, 'genero': genero, 'animo': animo,
      'bpm': bpm, 'energia': energia,
    },
  );
}

void main() {
  test('el ejemplo del pedido', () {
    final o = entender('noche lluviosa, triste pero no lenta');
    expect(o.explicacion(), 'triste · energía media · 95–115 BPM');
    expect(o.bpm, (95.0, 115.0));
    expect(o.animos, contains('triste'));
    expect(o.etiquetas, ['de noche', 'lluviosa', 'triste', 'no lenta']);
  });

  group('tempo', () {
    const casos = {
      'algo para correr': (140, 180),
      'rápida y con mucha energía': (120, 180),
      'lenta': (55, 95),
      'tempo medio': (95, 120),
      'para el gimnasio': (118, 150),
      'nada movido para dormir': (50, 85),
      'chill': (60, 105),
    };
    for (final e in casos.entries) {
      test(e.key, () {
        final o = entender(e.key);
        expect(o.bpm, isNotNull);
        expect(o.bpm!.$1, closeTo(e.value.$1, 0.6));
        expect(o.bpm!.$2, closeTo(e.value.$2, 0.6));
      });
    }
  });

  group('energía', () {
    const casos = {
      'muy tranquila': 'energía baja',
      'rock intenso': 'energía alta',
      'fiesta': 'energía alta',
      'energía baja pero no triste': 'energía baja',
      'triste pero no lenta': 'energía media',
      'para manejar de noche': 'energía media',
    };
    for (final e in casos.entries) {
      test(e.key, () => expect(entender(e.key).explicacion(), contains(e.value)));
    }
  });

  group('ánimos', () {
    const casos = {
      'triste': 'triste', 'melancólica': 'triste', 'con despecho': 'triste', 'desamor': 'triste',
      'feliz': 'alegre', 'buena vibra': 'alegre', 'para perrear': 'fiesta', 'bailable': 'fiesta',
      'romántica para una cena': 'romantica', 'enamorado': 'romantica', 'día de lluvia': 'triste',
    };
    for (final e in casos.entries) {
      test(e.key, () => expect(entender(e.key).animos, contains(e.value)));
    }
  });

  group('negaciones de ánimo', () {
    const casos = {
      'no quiero nada triste': 'triste',
      'lenta pero no triste': 'triste',
      'música para estudiar': 'fiesta',
      'para dormir': 'fiesta',
    };
    for (final e in casos.entries) {
      test(e.key, () {
        final o = entender(e.key);
        expect(o.evitarAnimos, contains(e.value));
        expect(o.animos, isNot(contains(e.value)));
      });
    }
    test('sin romance no rompe', () => expect(() => entender('sin romance'), returnsNormally));
  });

  test('la negación solo alcanza a lo siguiente', () {
    final o = entender('nada movido para dormir');
    expect(o.etiquetas, containsAll(['no rápida', 'para descansar']));
    expect(o.etiquetas, isNot(contains('no para descansar')));
  });

  test('no lenta y no rápida', () {
    expect(entender('no lenta').bpm, (95.0, bpmMax));
    expect(entender('no tan rápida').bpm, (bpmMin, 120.0));
  });

  test('géneros buscados y evitados', () {
    var o = entender('fiesta sin reggaeton');
    expect(o.evitarGeneros, {'urbano'});
    expect(o.generos, isEmpty);
    o = entender('cumbia para bailar');
    expect(o.generos, {'cumbia'});
    expect(o.animos, contains('fiesta'));
    expect(entender('salsa o bachata').generos, {'salsa', 'bachata'});
    expect(entender('algo tranquilo sin reguetón').explicacion(), contains('sin reguetón'));
  });

  test('intensidad', () {
    final muy = entender('muy triste'), normal = entender('triste'), poco = entender('un poco triste');
    expect(muy.animos['triste']!, greaterThan(normal.animos['triste']!));
    expect(normal.animos['triste']!, greaterThan(poco.animos['triste']!));
    expect(muy.bpm!.$2, lessThan(normal.bpm!.$2));
    expect(normal.bpm!.$2, lessThan(poco.bpm!.$2));
    expect(entender('algo para correr').bpm, entender('para correr').bpm);
  });

  test('palabras cortas no casan dentro de otras', () {
    expect(entender('soledad').animos, isNot(contains('alegre')));
    expect(entender('soledad').animos, contains('triste'));
    expect(entender('rapsodia').generos, isEmpty);
  });

  test('lo explícito manda sobre el contexto', () {
    expect(entender('lluvia pero rápida').bpm!.$1, greaterThanOrEqualTo(120));
  });

  test('frases sin nada que entender', () {
    expect(entender('asdf qwer').vacio, isTrue);
    expect(entender('').vacio, isTrue);
    expect(buscarPorAnimo('hola qué tal', const []).$2, isEmpty);
  });

  test('ordenar la biblioteca', () {
    final pares = [
      _r('triste_lenta', animo: 'triste', bpm: 72, energia: 0.2),
      _r('triste_justa', animo: 'triste', bpm: 104, energia: 0.45),
      _r('fiesta', animo: 'fiesta', bpm: 124, energia: 0.9),
      _r('sin_medir_triste', animo: 'triste'),
      _r('doble_tempo', animo: 'triste', bpm: 210, energia: 0.45),
    ];
    final (_, res) = buscarPorAnimo('noche lluviosa, triste pero no lenta', pares, minimo: 0);
    final orden = [for (final x in res) x.pista['clave']];
    expect(orden.first, 'triste_justa');
    expect(orden.indexOf('doble_tempo'), lessThan(orden.indexOf('triste_lenta')));
    expect(orden.indexOf('sin_medir_triste'), lessThan(orden.indexOf('fiesta')));
    expect(orden.last, 'fiesta');
    final motivos = {for (final x in res) x.pista['clave']: x.motivos};
    expect(motivos['triste_justa'], containsAll(['104 BPM', 'triste']));
  });

  test('evitar un género baja la puntuación', () {
    final pares = [
      _r('reguet', genero: 'urbano', animo: 'fiesta', bpm: 95, energia: 0.85),
      _r('cumbia', genero: 'cumbia', animo: 'fiesta', bpm: 100, energia: 0.8),
    ];
    final (_, res) = buscarPorAnimo('fiesta sin reggaeton', pares, minimo: 0);
    expect(res.first.pista['clave'], 'cumbia');
    expect(res.firstWhere((x) => x.pista['clave'] == 'reguet').puntos, lessThan(0.5));
  });

  test('pista nueva de internet', () {
    var o = entender('fiesta sin reggaeton');
    expect(encajaPistaNueva(o, {'titulo': 'Tusa', 'artista': 'Karol G'}), isFalse);
    expect(encajaPistaNueva(o, {'titulo': 'Cariñito', 'artista': 'Los Hijos del Sol'}), isTrue);
    o = entender('no quiero nada triste');
    expect(encajaPistaNueva(o, {'titulo': 'Lágrimas negras', 'artista': 'x'}), isFalse);
  });

  group('muchas frases dan algo coherente', () {
    for (final frase in const [
      'mañana soleada alegre', 'algo oscuro de madrugada', 'para cocinar el domingo', 'road trip con amigos',
      'música para concentrarme', 'épica para entrenar', 'algo romántico pero movido', 'tarde de invierno',
      'triste, muy lenta y sin reguetón', 'fiesta en la playa', 'relajante para meditar', ...ejemplosAnimo,
    ]) {
      test(frase, () {
        final o = entender(frase);
        expect(o.vacio, isFalse);
        expect(o.explicacion(), isNotEmpty);
        if (o.bpm != null) {
          expect(o.bpm!.$1, greaterThanOrEqualTo(bpmMin));
          expect(o.bpm!.$1, lessThanOrEqualTo(o.bpm!.$2));
          expect(o.bpm!.$2, lessThanOrEqualTo(bpmMax));
        }
        if (o.energia != null) {
          expect(o.energia!.$1, greaterThanOrEqualTo(0));
          expect(o.energia!.$1, lessThanOrEqualTo(o.energia!.$2));
          expect(o.energia!.$2, lessThanOrEqualTo(1));
        }
      });
    }
  });
}
