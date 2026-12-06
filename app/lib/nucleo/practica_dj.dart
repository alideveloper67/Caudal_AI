// Modo práctica de los Platos: la app propone dos canciones de tempo parecido (pero no igual), el
// usuario las cuadra a oído, SIN SYNC (con el tempo, la rueda y la onda), y la app califica qué tan
// cuadradas quedaron mientras suenan juntas y se oyen las dos.
//
// Cómo se califica (cada [pasoPractica] s, con la posición exacta de cada motor: `medirMezcla`):
// * fase: cuántos milisegundos se separan los golpes de las dos. Hasta [faseSinError] ms el oído no lo
//   nota (100 puntos); a partir de [faseMaxima] ms suena a «caballos al galope» (0 puntos);
// * tempo: cuánto se separan los tempos que se oyen. Hasta 0,1 % es perfecto; a partir de [tempoMaximo]
//   (1,5 %) en pocos compases se descuadran del todo (0 puntos);
// * cada medida vale 65 % fase y 35 % tempo, y la nota es la media de todas. Hacen falta al menos
//   [minimoPractica] s mezclando para que cuente; a los [maximoPractica] s termina sola.

import 'dart:math';

import 'coleccion.dart' show Json;
import 'platos.dart' show velocidadSync;
import 'ritmo.dart' show AnalisisRitmo;

const pasoPractica = 0.25;
const faseSinError = 8.0;
const faseMaxima = 50.0;
const tempoSinError = 0.001;
const tempoMaximo = 0.015;
const minimoPractica = 20.0;
const maximoPractica = 60.0;

/// Puntos (0–100) de un error de fase de [ms] milisegundos.
double puntosFase(double ms) => 100 * (1 - (ms.abs() - faseSinError) / (faseMaxima - faseSinError)).clamp(0.0, 1.0);

/// Puntos (0–100) de un error de tempo [f] (0,01 = 1 %).
double puntosTempo(double f) => 100 * (1 - (f.abs() - tempoSinError) / (tempoMaximo - tempoSinError)).clamp(0.0, 1.0);

/// Puntos de una medida.
double puntosMedida(double faseMs, double tempo) => 0.65 * puntosFase(faseMs) + 0.35 * puntosTempo(tempo);

/// La cuenta de una práctica.
class PuntuacionPractica {
  final List<double> notas = [];
  double _fase = 0, _tempo = 0;

  /// Segundos medidos con las dos sonando y oyéndose.
  double get segundos => notas.length * pasoPractica;
  bool get cuenta => segundos >= minimoPractica;
  bool get terminada => segundos >= maximoPractica;

  void anotar(double faseMs, double tempo) {
    notas.add(puntosMedida(faseMs, tempo));
    _fase += faseMs.abs();
    _tempo += tempo.abs();
  }

  /// La nota (0–100).
  int get puntos => notas.isEmpty ? 0 : (notas.reduce((a, b) => a + b) / notas.length).round();

  /// La nota de los últimos [segundos] (para el marcador en vivo).
  int puntosRecientes([double segundos = 3]) {
    if (notas.isEmpty) return 0;
    final n = max(1, (segundos / pasoPractica).round());
    final ult = notas.sublist(max(0, notas.length - n));
    return (ult.reduce((a, b) => a + b) / ult.length).round();
  }

  double get faseMedia => notas.isEmpty ? 0 : _fase / notas.length;
  double get tempoMedio => notas.isEmpty ? 0 : _tempo / notas.length;

  /// Lo que se le dice al terminar.
  String get veredicto {
    final p = puntos;
    if (p >= 90) return '¡Impecable! Suenan como una sola.';
    if (p >= 75) return 'Muy cuadradas: casi de cabina.';
    if (p >= 55) return 'Bien, con algún tropiezo.';
    if (p >= 30) return 'Se nota el esfuerzo: afina primero el tempo.';
    return 'Descuadradas: iguala el tempo y luego empuja hasta que los golpes caigan juntos.';
  }

  /// El consejo según lo que más falló.
  String get consejo {
    if (notas.isEmpty) return '';
    final pf = puntosFase(faseMedia), pt = puntosTempo(tempoMedio);
    if (pt < pf - 10) return 'Lo que más falló fue el tempo: mueve el deslizador hasta que no se separen solas.';
    if (pf < pt - 10) return 'El tempo iba bien; faltó juntar los golpes: empuja con la rueda un poquito.';
    return 'Tempo y golpes iban parejos: sigue así.';
  }
}

/// ¿Sirve la canción para practicar? (tiene pulso con fase)
bool sirvePractica(AnalisisRitmo? r) => r != null && r.valido && (r.rejilla.isNotEmpty || !r.sinFase);

/// Dos canciones para practicar entre [pistas] (con su análisis en [ritmo]): mejor si sus tempos se
/// separan entre 1,5 % y 8 % (hay que ajustarlo, pero se puede); si no, cualquiera que se pueda igualar
/// (±16 %). Null si no hay dos que sirvan.
(Json, Json)? elegirParPractica(List<Json> pistas, AnalisisRitmo? Function(String clave) ritmo, {Random? azar}) {
  final r = azar ?? Random();
  final vistas = <String>{};
  final buenas = <(Json, double)>[];
  for (final p in pistas) {
    final c = '${p['clave'] ?? ''}';
    if (c.isEmpty || !vistas.add(c)) continue;
    final a = ritmo(c);
    if (sirvePractica(a)) buenas.add((p, a!.bpm));
  }
  final retos = <(Json, Json)>[], posibles = <(Json, Json)>[];
  for (var i = 0; i < buenas.length; i++) {
    for (var j = i + 1; j < buenas.length; j++) {
      final v = velocidadSync(buenas[i].$2, buenas[j].$2);
      if (v == null) continue;
      final d = (v - 1).abs();
      (d >= 0.015 && d <= 0.08 ? retos : posibles).add((buenas[i].$1, buenas[j].$1));
    }
  }
  final l = retos.isNotEmpty ? retos : posibles;
  if (l.isEmpty) return null;
  final par = l[r.nextInt(l.length)];
  return r.nextBool() ? par : (par.$2, par.$1);
}

/// El récord guardado (estado local 'platos_practica').
class RecordPractica {
  const RecordPractica({this.puntos = 0, this.intentos = 0, this.fecha});
  final int puntos;
  final int intentos;
  final DateTime? fecha;

  static const clave = 'platos_practica';

  Map<String, Object?> aJson() => {'record': puntos, 'intentos': intentos, 'fecha': fecha?.toIso8601String()};

  static RecordPractica deJson(Object? d) {
    if (d is! Map) return const RecordPractica();
    return RecordPractica(
      puntos: d['record'] is num ? (d['record'] as num).toInt().clamp(0, 100) : 0,
      intentos: d['intentos'] is num ? (d['intentos'] as num).toInt() : 0,
      fecha: DateTime.tryParse('${d['fecha']}'),
    );
  }

  /// Con un intento nuevo de [p] puntos (cuenta el intento; el récord sube si lo supera).
  RecordPractica con(int p, DateTime ahora) =>
      p > puntos ? RecordPractica(puntos: p, intentos: intentos + 1, fecha: ahora) : RecordPractica(puntos: puntos, intentos: intentos + 1, fecha: fecha);
}
