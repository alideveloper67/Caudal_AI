// La forma de onda de los Platos, por bandas de frecuencia (como las de los equipos de DJ): graves
// (rojo/naranja), medios (verde) y agudos (azul-blanco). La de detalle se saca decodificando la canción
// en pequeño (mono, 11 025 Hz) con ffmpeg y partiéndola en tres bandas en un isolate; la general, de las
// `bandas` del análisis v3 (64 columnas) si están.

import 'dart:io';
import 'dart:math';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'ritmo.dart' show BandasEnergia;

/// La onda por bandas: [porSegundo] columnas por segundo de canción; cada banda de 0 a 1.
class OndaPlato {
  const OndaPlato(this.graves, this.medios, this.agudos, this.porSegundo);
  final Float32List graves, medios, agudos;
  final double porSegundo;

  int get columnas => graves.length;
  double get duracion => porSegundo <= 0 ? 0 : columnas / porSegundo;

  /// El máximo de cada banda entre los segundos [desde] y [hasta].
  (double, double, double) entre(double desde, double hasta) {
    if (columnas == 0) return (0, 0, 0);
    var i = (desde * porSegundo).floor(), j = (hasta * porSegundo).ceil();
    i = i.clamp(0, columnas - 1);
    j = j.clamp(i + 1, columnas);
    var g = 0.0, m = 0.0, a = 0.0;
    for (var k = i; k < j; k++) {
      g = max(g, graves[k]);
      m = max(m, medios[k]);
      a = max(a, agudos[k]);
    }
    return (g, m, a);
  }

  /// La onda general (pocas columnas) a partir de las `bandas` del análisis.
  static OndaPlato? deBandas(BandasEnergia b, double duracion) {
    if (b.vacias || duracion <= 0) return null;
    Float32List l(List<double> x) => Float32List.fromList([for (final v in x) v.toDouble()]);
    return OndaPlato(l(b.graves), l(b.medios), l(b.agudos), b.graves.length / duracion);
  }
}

/// Tasa a la que se decodifica para dibujar (alcanza para los agudos hasta 5,5 kHz).
const hzOnda = 11025;

/// Columnas por segundo de la onda de detalle (~6,7 ms cada una).
const columnasPorSegundo = 150.0;

class _Biquad {
  _Biquad.pasoBajo(double f, int hz) {
    final w = 2 * pi * f / hz;
    final alfa = sin(w) / (2 * sqrt1_2);
    final c = cos(w);
    final a0 = 1 + alfa;
    b0 = (1 - c) / 2 / a0;
    b1 = (1 - c) / a0;
    b2 = b0;
    a1 = -2 * c / a0;
    a2 = (1 - alfa) / a0;
  }
  late final double b0, b1, b2, a1, a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;

  double paso(double x) {
    final y = b0 * x + b1 * _x1 + b2 * _x2 - a1 * _y1 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }
}

/// Parte [x] (mono, −1..1, a [hz]) en graves (< 200 Hz), medios y agudos (> 2 kHz) y saca el pico de
/// cada banda por columna. Las tres se escalan juntas (al máximo de todas) para que se vea cuánto pesa
/// cada una.
OndaPlato ondaDeMuestras(List<double> x, int hz, {double porSegundo = columnasPorSegundo}) {
  final n = max(1, (x.length / hz * porSegundo).ceil());
  final g = Float32List(n), m = Float32List(n), a = Float32List(n);
  final bajo = _Biquad.pasoBajo(200, hz), medio = _Biquad.pasoBajo(2000, hz);
  final porCol = hz / porSegundo;
  for (var i = 0; i < x.length; i++) {
    final s = x[i];
    final l = bajo.paso(s);
    final lm = medio.paso(s);
    final k = min(n - 1, (i / porCol).floor());
    final vg = l.abs(), vm = (lm - l).abs(), va = (s - lm).abs();
    if (vg > g[k]) g[k] = vg;
    if (vm > m[k]) m[k] = vm;
    if (va > a[k]) a[k] = va;
  }
  var tope = 1e-6;
  for (var k = 0; k < n; k++) {
    tope = max(tope, max(g[k], max(m[k], a[k])));
  }
  for (var k = 0; k < n; k++) {
    g[k] = min(1.0, g[k] / tope);
    m[k] = min(1.0, m[k] / tope);
    a[k] = min(1.0, a[k] / tope);
  }
  return OndaPlato(g, m, a, porSegundo);
}

OndaPlato _deBytes(Uint8List bytes) {
  final d = ByteData.sublistView(bytes);
  final n = bytes.length ~/ 2;
  final x = Float32List(n);
  for (var i = 0; i < n; i++) {
    x[i] = d.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return ondaDeMuestras(x, hzOnda);
}

/// Saca la onda de detalle de un archivo o enlace con el ffmpeg del teléfono (hasta 12 minutos); null si
/// no se puede (sin red, formato raro, la web).
Future<OndaPlato?> ondaPlatoDe(String origen) async {
  if (kIsWeb) return null;
  File? salida;
  try {
    final tmp = await getTemporaryDirectory();
    salida = File('${tmp.path}/onda_plato_${origen.hashCode.abs()}.raw');
    final sesion = await FFmpegKit.executeWithArguments(
        ['-y', '-v', 'error', '-t', '720', '-i', origen, '-vn', '-ac', '1', '-ar', '$hzOnda', '-f', 's16le', salida.path]);
    if (!ReturnCode.isSuccess(await sesion.getReturnCode())) return null;
    return await compute(_deBytes, await salida.readAsBytes());
  } catch (_) {
    return null;
  } finally {
    try {
      await salida?.delete();
    } catch (_) {}
  }
}
