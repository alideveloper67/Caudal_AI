// Pronunciación de la letra (romanización): coreano exacto por cálculo, cirílico y kana por tabla, y lo que
// pone el traductor (sin internet: se finge su respuesta). Mismos casos que en el escritorio
// (escritorio/pruebas/test_pronunciacion.py).
import 'dart:convert';

import 'package:caudal/nucleo/pronunciacion.dart';
import 'package:caudal/nucleo/traductor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('coreano (romanización revisada)', () {
    const casos = {
      '한국어': 'hangugeo', // la final pasa a la sílaba que empieza en vocal
      '사랑해': 'saranghae',
      '감사합니다': 'gamsahamnida', // ㅂ + ㄴ → m
      '안녕하세요': 'annyeonghaseyo',
      '신라': 'silla', // ㄴ + ㄹ → ll
      '설날': 'seollal',
      '종로': 'jongno',
      '심리': 'simni',
      '독립': 'dongnip',
      '협력': 'hyeomnyeok',
      '국물': 'gungmul',
      '백마': 'baengma',
      '좋다': 'jota', // la hache aspira a la siguiente
      '많다': 'manta',
      '놓는': 'nonneun',
      '축하': 'chuka',
      '같이': 'gachi', // palatal
      '굳이': 'guji',
      '읽어': 'ilgeo', // finales dobles
      '없어': 'eopseo',
      '많아': 'mana',
      '닭': 'dak',
      '여덟': 'yeodeol',
      '학교': 'hakgyo', // las tensas no se escriben
      '전화': 'jeonhwa',
      '의사': 'uisa',
      '서울': 'seoul',
    };
    for (final e in casos.entries) {
      test('${e.key} → ${e.value}', () => expect(hangulALatin(e.key), e.value));
    }

    test('sílabas', () {
      expect(silabaHangul('한'.runes.first), ('ㅎ', 'a', 'ㄴ'));
      expect(silabaHangul('가'.runes.first), ('ㄱ', 'a', ''));
      expect(silabaHangul('힣'.runes.first), ('ㅎ', 'i', 'ㅎ'));
      expect(silabaHangul('a'.runes.first), isNull);
    });

    test('los cambios no cruzan espacios y lo latino queda', () {
      expect(hangulALatin('Baby 사랑해요 너를'), 'Baby saranghaeyo neoreul');
      expect(hangulALatin('밥 먹어'), 'bap meogeo');
    });
  });

  test('cirílico', () {
    expect(cirilicoALatin('Привет, Мир!'), 'Privet, Mir!');
    expect(cirilicoALatin('щука ёжик'), 'shchuka yozhik');
    expect(cirilicoALatin('Україна'), 'Ukrayina');
  });

  test('kana (Hepburn)', () {
    expect(kanaALatin('きって'), 'kitte');
    expect(kanaALatin('ちょっと'), 'chotto');
    expect(kanaALatin('ラーメン'), 'raamen');
    expect(kanaALatin('しんや'), "shin'ya");
    expect(kanaALatin('パーティー'), 'paatii');
  });

  test('qué necesita pronunciación y qué se hace aquí', () {
    expect(necesitaPronunciacion('Hello my love'), isFalse);
    expect(necesitaPronunciacion('Corazón'), isFalse);
    expect(pronunciacionLocalExacta('사랑'), isTrue);
    expect(pronunciacionLocalExacta('Привет'), isTrue);
    expect(necesitaPronunciacion('君の名は'), isTrue);
    expect(pronunciacionLocalExacta('君の名は'), isFalse); // el kanji lo lee el traductor
    expect(romanizarLocal('Hello'), '');
  });

  group('traductor', () {
    final original = Traductor.googleRm;
    setUp(Traductor.olvidar);
    tearDown(() => Traductor.googleRm = original);

    test('mezcla lo local y lo remoto, y lo guarda', () async {
      final pedidos = <String>[];
      Traductor.googleRm = (texto, destino) async {
        pedidos.add(texto);
        const rom = {'君の名は': 'Kimi no na wa', '我爱你': 'Wǒ ài nǐ'};
        return ('x', texto.split('\n').map((l) => rom[l]!).join('\n'), 'ja');
      };
      final r = await Traductor.pronunciar('a', ['사랑해', 'Hello', '君の名は', 'Привет', '我爱你']);
      expect(r, ['saranghae', '', 'Kimi no na wa', 'Privet', 'Wǒ ài nǐ']);
      expect(pedidos, ['君の名は\n我爱你']); // el coreano y el ruso no salen a internet
      expect(await Traductor.pronunciar('a', ['otra']), r);
    });

    test('sin red: las tablas, y no se guarda', () async {
      Traductor.googleRm = (_, _) async => throw Exception('sin red');
      expect(await Traductor.pronunciar('b', ['きって', '君の名は', '사랑']), ['kitte', '', 'sarang']);
      var pedido = false;
      Traductor.googleRm = (t, _) async {
        pedido = true;
        return ('x', 'kitte\nkimi no na wa\nsarang', 'ja');
      };
      await Traductor.pronunciar('b', ['きって', '君の名は', '사랑']);
      expect(pedido, isTrue); // se reintenta
    });

    test('si Google junta líneas, se piden una por una', () async {
      const romaji = {'君': 'kimi', '愛': 'ai'};
      Traductor.googleRm = (texto, _) async => ('x', texto.split('\n').map((l) => romaji[l]!).join(' '), 'ja');
      expect(await Traductor.pronunciar('c', ['君', '愛']), ['kimi', 'ai']);
    });

    test('lee la pronunciación de la respuesta de Google', () {
      final d = jsonEncode([
        [
          ['te amo', '사랑해', null, null, 10],
          [null, null, null, 'salanghae']
        ],
        null,
        'ko'
      ]);
      expect(Traductor.leerRomanizacion(d), 'salanghae');
      expect(Traductor.leerGoogle(d), ('te amo', 'ko'));
      expect(Traductor.leerRomanizacion(jsonEncode([[['hola', 'hello']], null, 'en'])), '');
    });

    test('una palabra suelta (y guardada)', () async {
      Traductor.googleRm = (t, d) async => ('amor', 'salang', 'ko');
      final r = await Traductor.traducirPalabra('¡사랑,');
      expect(r!.palabra, '사랑');
      expect(r.pronunciacion, 'sarang'); // con la norma, no la de Google
      expect(r.significado, 'amor');
      expect(r.idioma, 'ko');
      Traductor.googleRm = (_, _) async => fail('ya estaba guardada');
      expect((await Traductor.traducirPalabra('사랑'))!.significado, 'amor');
    });

    test('una palabra que no se traduce o sin signos', () async {
      Traductor.googleRm = (t, d) async => ('Maria', '', 'en');
      final r = await Traductor.traducirPalabra('Maria');
      expect(r!.significado, '');
      expect(await Traductor.traducirPalabra('...'), isNull);
    });
  });
}
