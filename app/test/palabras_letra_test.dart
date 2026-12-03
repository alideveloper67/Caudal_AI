// El tiempo de cada palabra de la letra: el avance palabra a palabra, el LRC «mejorado», que se guarde con la
// letra y «Mis palabras». Mismas reglas que en el escritorio (palabras_letra.py, palabras_aprendidas.py).
import 'package:caudal/nucleo/catalogo.dart';
import 'package:caudal/nucleo/letras_cache.dart';
import 'package:caudal/nucleo/palabras_aprendidas.dart';
import 'package:caudal/nucleo/palabras_letra.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('avance palabra a palabra', () {
    const texto = 'Cuando la noche cae';
    final pal = absolutas(16000, [(0, 300), (400, 700), (1800, 2400), (2500, 3100)]);

    test('entre palabras se espera y la que suena se va llenando', () {
      final a = avancePalabras(texto, pal, 17000)!;
      final b = avancePalabras(texto, pal, 17700)!;
      expect(a, closeTo('Cuando la '.length / texto.length, 1e-9));
      expect(b, a);
      expect(avancePalabras(texto, pal, 18100)!, greaterThan(b + 0.05));
      expect(avancePalabras(texto, pal, 19200), 1.0);
      expect(avancePalabras(texto, pal, 15000), 0.0);
    });

    test('si no son de este texto, no se usan', () {
      expect(avancePalabras('otra cosa', pal, 17000), isNull);
      expect(progresoConPalabras('otra cosa', pal, 16000, 19100, 0.3), 0.3);
      expect(progresoConPalabras(texto, null, 16000, 19100, 0.3), 0.3);
    });

    test('el verso dura hasta su última palabra', () {
      expect(finConPalabras(18000, pal), 19100);
      expect(finConPalabras(20000, pal), 20000);
      expect(finConPalabras(18000, null), 18000);
    });
  });

  group('LRC mejorado', () {
    test('cada palabra con su marca, relativa al verso', () {
      expect(deLrcMejorado('[00:12.00]<00:12.00>Hola <00:12.40>amor <00:13.10>mío<00:13.60>', 12000), [
        [0, 400],
        [400, 1100],
        [1100, 1600],
      ]);
      expect(deLrcMejorado('[00:12.00]Sin marcas', 12000), isNull);
    });

    test('va en el mismo orden que las líneas (con [offset:] y versos repetidos)', () {
      const lrc = '[offset:+500]\n[00:10.00]Uno\n[00:20.50]<00:20.50> Dos <00:21.00> tres <00:21.40>\n'
          '[00:30.00][00:40.00]Coro';
      final lineas = Catalogo.lrcALineas(lrc);
      final pal = palabrasDeLrc(lrc)!;
      expect(pal.length, lineas.length);
      expect(pal[0], isNull);
      expect(pal[1], [
        [0, 500],
        [500, 900]
      ]);
      expect(palabrasDeLrc('[00:10.00]Uno\n[00:20.00]Dos'), isNull);
      final letra = {'lineas': lineas, 'palabras': pal};
      expect(palabrasDeLetra(letra)![1], [(0, 500), (500, 900)]);
      // si las líneas no casan (otra letra), no valen
      expect(palabrasDeLetra({'lineas': lineas.sublist(1), 'palabras': pal}), isNull);
    });
  });

  test('la caché guarda el tiempo de cada palabra con la letra', () {
    final c = LetrasCache.prueba();
    c.guardar('yt:a', {
      'lineas': [
        [1000, 'Hola amor'],
        [3000, 'adiós']
      ],
      'palabras': [
        [
          [0, 300],
          [400, 900]
        ],
        null
      ],
      'texto': '',
    });
    expect(palabrasDeLetra(c.de('yt:a'))![0], [(0, 300), (400, 900)]);
    // palabras que no son de estas líneas: fuera
    c.guardar('yt:b', {
      'lineas': [
        [1000, 'Hola amor']
      ],
      'palabras': [
        [
          [0, 300]
        ]
      ],
    });
    expect(c.de('yt:b')!.containsKey('palabras'), isFalse);
  });

  group('Mis palabras', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('por idioma, sin repetir, con repasos y en el teléfono', () async {
      final a = PalabrasAprendidas.prueba();
      await a.cargar();
      var avisos = 0;
      a.addListener(() => avisos++);
      await a.guardar('사랑', 'ko', pronunciacion: 'sarang', significado: 'amor', cancion: 'Canción');
      await a.guardar('君', 'ja', pronunciacion: 'kimi', significado: 'tú');
      await a.guardar('사랑', 'ko', pronunciacion: 'sarang', significado: 'el amor');
      expect(a.todas('ko').map((x) => x['palabra']), ['사랑']);
      expect(a.todas('ko').first['significado'], 'el amor');
      expect(a.idiomas()..sort((x, y) => x.$1.compareTo(y.$1)), [('ja', 1), ('ko', 1)]);
      expect(a.esta('사랑', 'ko'), isTrue);
      expect(a.esta('사랑', 'ja'), isFalse);
      await a.repasada('사랑', 'ko', true);
      final b = PalabrasAprendidas.prueba();
      await b.cargar();
      expect(b.todas('ko').first['repasos'], 1);
      expect(b.todas('ko').first['sabida'], isTrue);
      expect(await b.quitar('君', 'ja'), isTrue);
      expect(await b.quitar('君', 'ja'), isFalse);
      expect(avisos, 4);
      expect(nombreIdioma('ko'), 'Coreano');
      expect(nombreIdioma('zh-CN'), 'Chino');
      expect(nombreIdioma(''), 'Otro idioma');
    });

    test('lo guardado roto no rompe nada', () async {
      SharedPreferences.setMockInitialValues({'palabras_aprendidas': '{roto'});
      final a = PalabrasAprendidas.prueba();
      await a.cargar();
      expect(a.todas(), isEmpty);
      await a.guardar('love', 'en', significado: 'amor');
      expect(a.todas().single['palabra'], 'love');
    });
  });
}
