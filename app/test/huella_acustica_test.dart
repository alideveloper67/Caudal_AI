import 'dart:math';
import 'dart:typed_data';

import 'package:caudal/nucleo/huella_acustica.dart';
import 'package:flutter_test/flutter_test.dart';

const _hz = HuellaAcustica.hz;

/// Una «canción» sintética: notas con armónicos, bajo y golpes de ruido (como en escritorio).
Float64List cancion(int semilla,
    {double segundos = 60, double tempo = 1.0, List<double> timbre = const [1.0, 0.5, 0.25],
    double ruido = 0, double jitter = 0}) {
  final rng = Random(semilla);
  final rj = Random(semilla + 1000);
  final n = (segundos * _hz).toInt();
  final x = Float64List(n);
  var pos = 0.0;
  const duraciones = [0.25, 0.5, 0.5, 1.0];
  while (pos < segundos) {
    final nota = 45 + rng.nextInt(35);
    final d = duraciones[rng.nextInt(4)] / tempo;
    final f0 = 440 * pow(2, (nota - 69) / 12);
    final ini = pos + (jitter > 0 ? (rj.nextDouble() * 2 - 1) * jitter : 0.0);
    final i0 = max(0, (ini * _hz).toInt()), i1 = min(n, ((ini + d) * _hz).toInt());
    final golpe = min(i1, i0 + (0.05 * _hz).toInt());
    for (var i = i0; i < i1; i++) {
      final t = i / _hz - ini;
      final env = exp(-t * 3);
      var v = 0.0;
      for (var h = 0; h < timbre.length; h++) {
        v += timbre[h] * env * sin(2 * pi * f0 * (h + 1) * t);
      }
      v += 0.6 * env * sin(2 * pi * f0 / 4 * t);
      if (i < golpe) v += 0.3 * (rng.nextDouble() * 2 - 1) * 1.7;
      x[i] += v;
    }
    pos += d;
  }
  if (ruido > 0) {
    for (var i = 0; i < n; i++) {
      x[i] += ruido * (rj.nextDouble() * 2 - 1) * 1.7;
    }
  }
  var mx = 0.0;
  for (final v in x) {
    mx = max(mx, v.abs());
  }
  for (var i = 0; i < n; i++) {
    x[i] = x[i] / mx * 0.8;
  }
  return x;
}

/// «Recomprime»: filtro paso bajo suave, volumen a la mitad y un poco de ruido.
Float64List recodificar(Float64List x, {double volumen = 0.5, double ruido = 0.0015}) {
  final rng = Random(7);
  final y = Float64List(x.length);
  for (var i = 0; i < x.length; i++) {
    final a = x[max(0, i - 1)], b = x[i], c = x[min(x.length - 1, i + 1)];
    y[i] = (0.25 * a + 0.5 * b + 0.25 * c) * volumen + ruido * (rng.nextDouble() * 2 - 1);
  }
  return y;
}

Comparacion guiada(DatosHuella a, DatosHuella b) {
  final lags = desfasesPorContorno(a.contorno, b.contorno);
  final buenos = [for (final (p, s) in lags) if (p >= HuellaAcustica.contornoMin) s];
  return comparar(a.huella, b.huella, desfasesS: buenos.isEmpty ? null : buenos);
}

void main() {
  final original = cancion(1);
  final ha = analizarMuestras(original)!;

  test('la misma grabación recomprimida y con otro volumen es la misma', () {
    final r = guiada(ha, analizarMuestras(recodificar(original))!);
    expect(r.parecido, greaterThanOrEqualTo(HuellaAcustica.mismaGrabacion));
  });

  test('corrida unos segundos (otra intro) sigue siendo la misma y se mide el desfase', () {
    final corrida = Float64List.fromList([...List.filled((4.2 * _hz).toInt(), 0.0), ...recodificar(original)]);
    final hb = analizarMuestras(corrida)!;
    final lags = desfasesPorContorno(ha.contorno, hb.contorno);
    expect(lags.first.$1, greaterThan(HuellaAcustica.contornoMin));
    final r = guiada(ha, hb);
    expect(r.parecido, greaterThanOrEqualTo(HuellaAcustica.mismaGrabacion));
    expect(r.desfaseS, closeTo(4.2, 0.1));
    // la búsqueda completa (sin contorno) llega a lo mismo
    expect(comparar(ha.huella, hb.huella).desfaseS, closeTo(4.2, 0.1));
  });

  test('canciones distintas no se parecen', () {
    for (final s in [2, 3, 4]) {
      final hb = analizarMuestras(cancion(s))!;
      expect(comparar(ha.huella, hb.huella).parecido, lessThan(HuellaAcustica.parecida));
      expect(desfasesPorContorno(ha.contorno, hb.contorno).first.$1, lessThan(HuellaAcustica.contornoMin));
    }
  });

  test('una versión «en vivo» (otro timbre, tiempos sueltos, público) puntúa más bajo', () {
    final recod = guiada(ha, analizarMuestras(recodificar(original))!);
    final vivo = guiada(ha, analizarMuestras(cancion(1, timbre: const [0.6, 0.9, 0.5], ruido: 0.05, jitter: 0.04))!);
    expect(vivo.parecido, lessThan(recod.parecido));
    expect(vivo.parecido, lessThan(HuellaAcustica.mismaGrabacion));
  });

  test('la huella va y vuelve en texto (base64 little endian, como escritorio)', () {
    final t = huellaATexto(ha.huella);
    expect(huellaDeTexto(t), ha.huella);
    expect(huellaATexto(Uint32List.fromList([1, 0xFFFFFFFF])), 'AQAAAP////8=');
  });

  test('agrupar y proponer: se conserva el archivo, se quita la copia igual, lo «en vivo» se deja', () {
    ItemHuella item(String clave, DatosHuella d, Map<String, dynamic> p) => ItemHuella(
        clave: clave, huella: d.huella, contorno: d.contorno, duracion: 60, tituloN: tituloNormal(p), pista: p);
    final items = [
      item('yt:a', analizarMuestras(recodificar(original))!, {'titulo': 'Canción (Official Video)', 'artista': 'X'}),
      item('local:1', ha, {'titulo': 'Canción', 'artista': 'X', 'archivo': '/m/c.mp3', 'calidad': '320k'}),
      item('yt:v', analizarMuestras(cancion(1, timbre: const [0.6, 0.9, 0.5], ruido: 0.05, jitter: 0.04))!,
          {'titulo': 'Canción (En vivo)', 'artista': 'X'}),
      item('yt:otra', analizarMuestras(cancion(9))!, {'titulo': 'Otra', 'artista': 'Y'}),
    ];
    final grupos = agrupar(items);
    expect(grupos, hasLength(1));
    expect(grupos.first.miembros, containsAll([0, 1]));
    expect(grupos.first.miembros, isNot(contains(3)));
    final (mejor, acciones) = proponer(grupos.first, items);
    expect(mejor, 1);
    final porIndice = {for (final (i, a) in acciones) i: a};
    expect(porIndice[0], 'quitar');
    if (porIndice.containsKey(2)) expect(porIndice[2], 'otra_version');
  });

  test('título normal y duración', () {
    expect(tituloNormal({'titulo': 'Queen - Bohemian Rhapsody (Official Video)', 'artista': 'Queen'}),
        'bohemian rhapsody');
    expect(tituloNormal({'titulo': 'Canción [En Vivo]', 'artista': ''}), 'cancion');
    expect(duracionCercana(200, 210), isTrue);
    expect(duracionCercana(200, 260), isFalse);
    expect(duracionCercana(0, 260), isTrue);
  });

  test('32 bits por cuadro y contorno de 4 bandas a bloques de 22 cuadros', () {
    expect(ha.huella.length, greaterThan(2000));
    expect(ha.contorno, hasLength(4));
    expect(ha.contorno.first.length, (ha.huella.length + HuellaAcustica.pasoT) ~/ HuellaAcustica.contornoCuadros);
  });

  test('otro volumen es la misma casi exacta', () {
    final menos = Float64List.fromList([for (final v in original) v * 0.3]);
    expect(guiada(ha, analizarMuestras(menos)!).parecido, greaterThanOrEqualTo(0.95));
  });

  test('otra intro de 7 s delante: la misma, corrida 7 s', () {
    final y = Float64List.fromList([...cancion(99, segundos: 7), ...original]);
    final r = guiada(ha, analizarMuestras(y)!);
    expect(r.parecido, greaterThanOrEqualTo(HuellaAcustica.mismaGrabacion));
    expect(r.desfaseS, closeTo(7.0, 0.1));
  });

  test('«en vivo» se parece más que otra canción, pero menos que la misma', () {
    final vivo = guiada(ha, analizarMuestras(cancion(1, timbre: const [0.6, 0.9, 0.5], ruido: 0.05, jitter: 0.04))!);
    final otra = guiada(ha, analizarMuestras(cancion(7))!);
    expect(vivo.ber, lessThan(otra.ber));
  });

  test('el contorno descarta rápido lo distinto y alinea lo igual', () {
    final igual = desfasesPorContorno(ha.contorno, analizarMuestras(Float64List.fromList([for (final v in original) v * 0.7]))!.contorno);
    expect(igual.first.$1, greaterThan(0.9));
    expect(igual.first.$2, 0.0);
  });
}