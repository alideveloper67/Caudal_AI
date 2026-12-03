// Separación de golpes en Dart (lib/nucleo/separacion.dart): calidad en una mezcla sintética y tiempo en 4
// minutos (para decidir si el teléfono puede quitar la batería).

import 'dart:math';
import 'dart:typed_data';

import 'package:caudal/nucleo/separacion.dart';
import 'package:flutter_test/flutter_test.dart';

const hz = 44100;

/// Bombo cada 0,5 s + acorde sostenido (do mayor con armónicos).
(Float32List, Float32List, Float32List) mezcla(double segundos) {
  final n = (segundos * hz).round();
  final golpes = Float32List(n), acorde = Float32List(n);
  final rnd = Random(3);
  for (var k = 0.0; k < segundos - 0.3; k += 0.5) {
    final i0 = (k * hz).round();
    var fase = 0.0;
    for (var i = 0; i < (0.2 * hz).round() && i0 + i < n; i++) {
      final t = i / hz;
      fase += 2 * pi * (50 + 70 * exp(-t * 30)) / hz;
      golpes[i0 + i] += (sin(fase) * exp(-t * 18) + (i < 60 ? rnd.nextDouble() - 0.5 : 0)) * 0.7;
    }
  }
  for (var i = 0; i < n; i++) {
    final t = i / hz;
    var v = 0.0;
    for (final f in [261.63, 329.63, 392.0]) {
      v += sin(2 * pi * f * t) + 0.5 * sin(4 * pi * f * t);
    }
    acorde[i] = v * 0.08;
  }
  final x = Float32List(n);
  for (var i = 0; i < n; i++) {
    x[i] = golpes[i] + acorde[i];
  }
  return (x, golpes, acorde);
}

double sdr(Float32List ref, Float32List est) {
  var s = 0.0, e = 0.0;
  for (var i = 0; i < ref.length; i++) {
    s += ref[i] * ref[i];
    final d = ref[i] - est[i];
    e += d * d;
  }
  return 10 * log(s / (e + 1e-12)) / ln10;
}

void main() {
  test('FFT ida y vuelta', () {
    final f = Fft(16);
    final re = Float64List.fromList(List.generate(16, (i) => sin(i * 0.7)));
    final im = Float64List(16);
    final orig = Float64List.fromList(re);
    f.directa(re, im);
    f.directa(re, im, inversa: true);
    for (var i = 0; i < 16; i++) {
      expect(re[i], closeTo(orig[i], 1e-9));
    }
  });

  test('mediana por filas y columnas', () {
    final m = Float32List.fromList([1, 9, 2, 8, 3, 7, 4, 6, 5]); // 3 x 3
    final t = mediana(m, 3, 3, 3, 0); // a lo largo del tiempo: en (1,1) mira 9, 3 y 6
    expect(t[3 * 1 + 1], 6);
    final f = mediana(m, 3, 3, 3, 1); // a lo largo de la frecuencia: en (1,1) mira 8, 3 y 7
    expect(f[3 * 1 + 1], 7);
    expect(t[1], 3); // borde por reflejo: (0,1) mira 3, 9 y 3
  });

  test('golpes y acorde por su lado, y suman la mezcla', () {
    final (x, golpes, acorde) = mezcla(8);
    final r = separarGolpes(x, x);
    var maxErr = 0.0;
    for (var i = 0; i < x.length; i++) {
      maxErr = max(maxErr, (r.golpesIzq[i] + r.restoIzq[i] - x[i]).abs());
    }
    expect(maxErr, lessThan(1e-4));
    final sGolpes = sdr(golpes, r.golpesIzq);
    final sAcorde = sdr(acorde, r.restoIzq);
    // ignore: avoid_print
    print('SDR golpes ${sGolpes.toStringAsFixed(1)} dB, acorde ${sAcorde.toStringAsFixed(1)} dB');
    expect(sGolpes, greaterThan(9)); // medido: 12,7 dB
    expect(sAcorde, greaterThan(9)); // medido: 12,1 dB
  });

  test('cancelar corta', () {
    final x = Float32List(hz * 3);
    expect(() => separarGolpes(x, x, cancelar: () => true), throwsA(isA<SeparacionCancelada>()));
  });

  test('tiempo en 4 minutos (medición)', () {
    final (x, _, _) = mezcla(240);
    final reloj = Stopwatch()..start();
    final r = separarGolpes(x, x);
    reloj.stop();
    // ignore: avoid_print
    print('4 min separados en Dart: ${(reloj.elapsedMilliseconds / 1000).toStringAsFixed(1)} s (esta PC, VM de pruebas)');
    expect(r.golpesIzq.length, x.length);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
