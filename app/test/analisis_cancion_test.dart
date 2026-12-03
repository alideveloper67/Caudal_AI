import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:caudal/nucleo/analisis_cancion.dart';
import 'package:caudal/nucleo/armonia.dart';
import 'package:caudal/nucleo/mezcla_dj.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sintesis_dj.dart';

AnalisisRitmo _analizar(List<double> x, {double? bpmFijo}) =>
    analizarCancion(a16Bits(x), srSintesis, bpmFijo: bpmFijo)!;

double _errorFase(AnalisisRitmo an, List<double> reales) {
  final rej = an.pulsos;
  var peor = 0.0;
  for (final t in reales.sublist(4, reales.length - 4)) {
    final e = rej.map((p) => (p - t).abs()).reduce(min);
    peor = max(peor, e);
  }
  return peor;
}

AnalisisRitmo _an(double bpm, [String camelot = '', double energia = 0.5, double conf = 0.9]) =>
    AnalisisRitmo(bpm: bpm, camelot: camelot, tonoConf: camelot.isEmpty ? 0 : conf, energia: energia, version: 3);

void main() {
  group('FFT', () {
    test('los modulos coinciden con la DFT directa', () {
      final rnd = Random(3);
      const n = 64;
      final x = [for (var i = 0; i < n; i++) rnd.nextDouble() * 2 - 1];
      final w = Float64List(n)..fillRange(0, n, 1);
      final salida = Float64List(n ~/ 2 + 1);
      FftReal(n).modulos(x, 0, w, salida);
      for (var k = 0; k <= n ~/ 2; k++) {
        var re = 0.0, im = 0.0;
        for (var i = 0; i < n; i++) {
          re += x[i] * cos(2 * pi * k * i / n);
          im -= x[i] * sin(2 * pi * k * i / n);
        }
        expect(salida[k], closeTo(sqrt(re * re + im * im), 1e-9));
      }
    });
  });

  group('tempo y rejilla', () {
    for (final bpm in [128.0, 90.0, 174.0]) {
      test('$bpm BPM exacto, en un tramo y en fase', () {
        final (x, pulsos) = ritmo(bpm, 60);
        final an = _analizar(x);
        expect(an.bpm, closeTo(bpm, 0.3));
        expect(an.confianza, greaterThan(0.3));
        expect(an.rejilla, hasLength(1));
        expect(_errorFase(an, pulsos), lessThan(0.015));
        expect(an.version, versionAnalisis);
      });
    }

    test('drum and bass a medio tiempo se pliega a 87 (y 87 equivale a 174)', () {
      final (x, _) = ritmo(174, 60, bomboCada: 2, charlesOn: false);
      final an = _analizar(x);
      expect(an.bpm, closeTo(87, 0.3));
      expect(distanciaTempo(an.bpm, 174)!, lessThan(0.005));
    });

    test('la rejilla sigue un tempo que se mueve', () {
      final (x, pulsos) = ritmo(124, 120, deriva: 0.02);
      final an = _analizar(x);
      expect(an.rejilla.length, greaterThanOrEqualTo(2));
      expect(_errorFase(an, pulsos), lessThan(0.02));
      expect(an.bpm, inInclusiveRange(123, 127));
    });

    test('el ruido no inventa tempo; el silencio queda vacio', () {
      final rnd = Random(7);
      final ruido = [for (var i = 0; i < srSintesis * 30; i++) rnd.nextDouble() * 0.6 - 0.3];
      final an = _analizar(ruido);
      expect(an.bpm, 0);
      expect(an.rejilla, isEmpty);
      expect(an.camelotFiable, '');
      final sil = analizarCancion(List.filled(srSintesis * 20, 0.0), srSintesis)!;
      expect(sil.bpm, 0);
      expect(sil.energia, 0);
    });
  });

  group('tonalidad', () {
    final casos = [
      ([(0, mayor), (5, mayor), (7, mayor), (0, mayor)], '8B', 0, 'mayor'),
      ([(9, menor), (2, menor), (4, mayor), (9, menor)], '8A', 9, 'menor'),
      ([(6, menor), (11, menor), (1, mayor), (6, menor)], '11A', 6, 'menor'),
    ];
    for (final (acordes, cam, tonica, modo) in casos) {
      test('tonalidad $cam', () {
        final an = _analizar(progresion(acordes, 2, repeticiones: 4));
        expect((an.tonica, an.modo, an.camelot), (tonica, modo, cam));
        expect(an.tonoConf, greaterThanOrEqualTo(0.5));
        expect(an.croma, hasLength(12));
        expect(an.croma.reduce(max), 1.0);
      });
    }
  });

  group('forma de la cancion', () {
    late AnalisisRitmo an;
    late Map<String, double> ini;
    late double segundos;
    setUpAll(() {
      final (x, i) = cancion(bpm: 124, tonica: 9, modo: menor, desfase: 0.25);
      final reloj = Stopwatch()..start();
      an = _analizar(x);
      segundos = reloj.elapsedMilliseconds / 1000;
      ini = i;
    });

    test('compas, frases y secciones', () {
      expect(an.bpm, closeTo(124, 0.2));
      expect(an.uno, closeTo(ini['intro']!, 0.02));
      expect(an.fraseDesfase, 0);
      const compas = 4 * 60 / 124.0;
      for (var i = 1; i < an.frases.length; i++) {
        expect(an.frases[i] - an.frases[i - 1], closeTo(8 * compas, 0.02));
      }
      expect([for (final s in an.secciones) (s.tipo, s.compas, s.compases)], [
        ('intro', 0, 16), ('cuerpo', 16, 32), ('break', 48, 16), ('drop', 64, 32), ('outro', 96, 16),
      ]);
      final e = {for (final s in an.secciones) s.tipo: s.energia};
      expect(e['drop']!, greaterThanOrEqualTo(e['cuerpo']!));
      expect(e['cuerpo']!, greaterThan(e['break']!));
      expect(e['intro']!, lessThan(e['cuerpo']!));
    });

    test('puntos de mezcla en inicios de frase', () {
      expect(an.introFin, closeTo(ini['cuerpo']!, 0.02));
      expect(an.salidaInicio, closeTo(ini['outro']!, 0.02));
      expect(an.frases, contains(an.introFin));
      expect(an.frases, contains(an.salidaInicio));
    });

    test('tonalidad, energia y bandas', () {
      expect(an.camelot, '8A');
      expect(an.tono, 'La menor');
      expect(an.energia, inExclusiveRange(0, 1.0001));
      expect(an.curvaEnergia, hasLength(columnasAnalisis));
      for (final b in [an.bandas.graves, an.bandas.medios, an.bandas.agudos]) {
        expect(b, hasLength(columnasAnalisis));
        expect(b.reduce(max), 1.0);
      }
    });

    test('se guarda y se lee igual (los mismos campos que el escritorio)', () {
      final json = jsonDecode(jsonEncode(an.aJson())) as Map<String, dynamic>;
      for (final k in [
        'version', 'bpm', 'bpm_conf', 'uno', 'uno_conf', 'rejilla', 'compases', 'frases', 'frase_desfase',
        'secciones', 'intro_fin', 'salida_inicio', 'inicio_musica', 'fin_musica', 'energia', 'curva_energia',
        'bandas', 'tonica', 'modo', 'camelot', 'tono', 'tono_conf', 'croma', 'duracion',
      ]) {
        expect(json.containsKey(k), isTrue, reason: k);
      }
      final otra = AnalisisRitmo.deJson(json)!;
      expect(otra.necesitaAnalisis, isFalse);
      expect(otra.secciones.map((s) => s.tipo), an.secciones.map((s) => s.tipo));
      expect(otra.rejilla.first.periodo, an.rejilla.first.periodo);
      expect(otra.salidaInicio, an.salidaInicio);
      expect(otra.camelot, '8A');
    });

    test('tiempo de una cancion entera (referencia del rendimiento)', () {
      // ignore: avoid_print
      print('analisis de ${(ini['fin']! + 2).toStringAsFixed(0)} s de audio: ${segundos.toStringAsFixed(2)} s');
      expect(segundos, lessThan(20));
    });
  });

  test('tempo a mano: se respeta', () {
    final (x, _) = cancion(bpm: 124);
    final an = _analizar(x, bpmFijo: 124);
    expect(an.bpm, 124);
    expect(an.manual, isTrue);
    expect(an.rejilla.first.periodo, closeTo(60 / 124, 1e-6));
  });

  test('banco: 4 minutos de audio', () {
    final (x, _) = ritmo(126, 240, deriva: 0.005);
    final m = a16Bits(x);
    final reloj = Stopwatch()..start();
    final an = analizarCancion(m, srSintesis)!;
    final ms = reloj.elapsedMilliseconds;
    // ignore: avoid_print
    print('banco 4 min: $ms ms (bpm ${an.bpm})');
    expect(an.bpm, closeTo(126, 1.5));
    expect(ms, lessThan(30000));
  });

  group('lo guardado antes', () {
    test('el analisis de 45 s se lee y pide repetirse', () {
      final viejo = AnalisisRitmo.deJson({
        'bpm': 120.0, 'primer': 0.3, 'energia': 0.6, 'barras': [0.5, 1.0], 'conf': 0.8,
        'manual': false, 'ini': 30.0, 'dur': 45.0,
      })!;
      expect(viejo.bpm, 120);
      expect(viejo.version, 1);
      expect(viejo.necesitaAnalisis, isTrue);
      expect(viejo.pulsos, isNotEmpty);
      expect(viejo.camelotFiable, '');
    });

    test('version 2 del escritorio tambien se lee', () {
      final v2 = AnalisisRitmo.deJson({'bpm': 128.0, 'uno': 0.5, 'energia': 0.7, 'version': 2, 'duracion': 200.0})!;
      expect(v2.primerTiempo, 0.5);
      expect(v2.duracionAnalizada, 200);
      expect(v2.necesitaAnalisis, isTrue);
    });
  });

  group('Camelot', () {
    test('codigos y relaciones', () {
      expect(camelot(0, 'mayor'), '8B');
      expect(camelot(9, 'menor'), '8A');
      expect(camelot(6, 'menor'), '11A');
      expect(tonalidadDeCamelot('11A'), (6, 'menor'));
      expect(relacionCamelot('8A', '8A'), 'misma');
      expect(relacionCamelot('8A', '8B'), 'relativa');
      expect(relacionCamelot('8A', '9A'), 'adyacente');
      expect(relacionCamelot('12A', '1A'), 'adyacente');
      expect(relacionCamelot('8A', '10A'), 'impulso');
      expect(relacionCamelot('8A', '3A'), 'impulso');
      expect(relacionCamelot('8A', '9B'), 'diagonal');
      expect(relacionCamelot('8A', '2B'), 'choca');
      expect(relacionCamelot('8A', ''), 'desconocido');
      expect(pasosCamelot('8A', '9B'), 2);
      expect(pasosCamelot('1A', '12A'), 1);
      expect(semitonos(0, 7), -5);
      expect(semitonos(0, 6), 6);
      expect(notacionTono(6, 'menor'), 'F#m');
      expect(nombreTono(9, 'menor'), 'La menor');
    });

    test('compatibilidad por tempo y tonalidad', () {
      final a = _an(124, '8A');
      var c = compatibilidadDe(a, _an(125, '9A'));
      expect((c.encaje, c.tono, c.camelotSale, c.camelotEntra), (Encaje.bueno, 'adyacente', '8A', '9A'));
      c = compatibilidadDe(a, _an(124, '2B'));
      expect((c.encaje, c.tempo), (Encaje.choca, Encaje.bueno));
      c = compatibilidadDe(a, _an(124, '2B', 0.5, 0.1));
      expect((c.encaje, c.tono), (Encaje.bueno, 'desconocido'));
      expect(compatibilidadDe(null, a).encaje, Encaje.desconocido);
    });
  });

  group('orden del set', () {
    test('prefiere cadenas de tonalidad', () {
      const codigos = ['8A', '9A', '10A', '11A', '12A', '1A'];
      final mezcla = [for (final i in [3, 0, 5, 2, 4, 1]) codigos[i]];
      final orden = [for (final i in ordenOptimo([for (final c in mezcla) _an(124, c)])) mezcla[i]];
      for (var i = 1; i < orden.length; i++) {
        expect(['misma', 'adyacente'], contains(relacionCamelot(orden[i - 1], orden[i])), reason: '$orden');
      }
    });

    test('arco de energia: sube y baja', () {
      final energias = [for (var i = 0; i < 14; i++) ((0.1 + 0.8 * i / 13) * 1000).round() / 1000]..shuffle(Random(5));
      final e = [for (final i in ordenOptimo([for (final x in energias) _an(124, '8A', x)])) energias[i]];
      final tope = e.reduce(max);
      final pico = e.indexOf(tope);
      expect(pico, inInclusiveRange((0.55 * e.length).ceil(), (0.9 * e.length).floor()));
      expect(e.first, lessThanOrEqualTo((List.of(e)..sort())[2]));
      expect(e.last, lessThan(tope - 0.2));
      for (var i = 0; i < pico; i++) {
        expect(e[i + 1], greaterThanOrEqualTo(e[i] - 0.07));
      }
    });

    test('40 canciones: rapido, determinista y mejor que el orden de entrada', () {
      final rnd = Random(11);
      final claves = [for (var n = 1; n <= 12; n++) for (final l in ['A', 'B']) '$n$l'];
      const tempos = [90, 100, 122, 124, 126, 128, 140, 174];
      final ans = [
        for (var i = 0; i < 40; i++)
          _an(tempos[rnd.nextInt(tempos.length)] + rnd.nextDouble() * 2 - 1, claves[rnd.nextInt(claves.length)],
              0.1 + 0.85 * rnd.nextDouble())
      ];
      final reloj = Stopwatch()..start();
      final o1 = ordenOptimo(ans);
      final ms = reloj.elapsedMilliseconds;
      // ignore: avoid_print
      print('orden de 40: $ms ms');
      expect(List.of(o1)..sort(), List.generate(40, (i) => i));
      expect(ms, lessThan(3000));
      expect(ordenOptimo(ans), o1);
      final (t, a) = matricesDeOrden(ans);
      expect(costoOrden(o1, t, a), lessThan(costoOrden(List.generate(40, (i) => i), t, a)));
    });

    test('mismo orden que el escritorio (caso fijo)', () {
      // calculado con descargador.mezcla_dj.orden_optimo sobre estos mismos analisis
      final ans = [
        _an(124, '8A', 0.8), _an(122, '9A', 0.3), _an(126, '10A', 0.5), _an(128, '3B', 0.9),
        _an(100, '8B', 0.4), _an(174, '7A', 0.6), _an(125, '', 0.2), _an(90, '11B', 0.7),
      ];
      expect(ordenOptimo(ans), [6, 1, 4, 5, 7, 3, 0, 2]);
      // 40 canciones deterministas (la misma formula en el script de Python)
      final claves = [for (var n = 1; n <= 12; n++) for (final l in ['A', 'B']) '$n$l'];
      final ans40 = [
        for (var i = 0; i < 40; i++)
          _an(((90 + (i * 37 % 90) + (i % 3) * 0.4) * 100).round() / 100, claves[(i * 7) % 24],
              ((0.1 + ((i * 13) % 17) / 20) * 1000).round() / 1000)
      ];
      expect(ordenOptimo(ans40), [
        0, 17, 34, 12, 29, 4, 21, 38, 16, 33, 11, 28, 7, 24, 2, 19, 36, 14, 31, 10, //
        27, 5, 22, 39, 9, 26, 18, 1, 35, 13, 30, 8, 25, 3, 20, 37, 15, 32, 23, 6,
      ]);
    });
  });
}
