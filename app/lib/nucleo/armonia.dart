import 'dart:math';

/// Tonalidad y mezcla armonica: la rueda de Camelot y la tonalidad desde un croma.
///
/// Logica pura, igual que `escritorio/descargador/armonia.py`: mismos nombres, mismas
/// tablas y mismos resultados.
///
/// * Una tonalidad es (tonica, modo): tonica = clase de altura 0..11 (0 = Do) y modo
///   "mayor" o "menor".
/// * Camelot: numero 1..12 + letra ("A" = menor, "B" = mayor). 8B = Do mayor,
///   8A = La menor. Dos canciones encajan si estan en el mismo codigo, en el numero de
///   al lado con la misma letra (±1) o en su relativa (mismo numero, otra letra).
///   Subir +2 (o +7, un semitono) con la misma letra es el «impulso de energia».

const notas = ['Do', 'Do♯', 'Re', 'Mi♭', 'Mi', 'Fa', 'Fa♯', 'Sol', 'La♭', 'La', 'Si♭', 'Si'];
const notasCortas = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
const modos = ['mayor', 'menor'];

const krumhanslMayor = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88];
const krumhanslMenor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17];
const temperleyMayor = [0.748, 0.060, 0.488, 0.082, 0.670, 0.460, 0.096, 0.715, 0.104, 0.366, 0.057, 0.400];
const temperleyMenor = [0.712, 0.084, 0.474, 0.618, 0.049, 0.460, 0.105, 0.747, 0.404, 0.067, 0.133, 0.330];

/// Por debajo de esta confianza la tonalidad no cuenta para mezclar.
const double confTonoMin = 0.25;

/// Lo bien que suena pasar de una tonalidad a otra (0 a 1).
const puntosRelacion = {
  'misma': 1.0, 'relativa': 0.9, 'adyacente': 0.85, 'impulso': 0.6, 'diagonal': 0.55, 'choca': 0.1,
};
const nivelRelacion = {
  'misma': 'encaja', 'relativa': 'encaja', 'adyacente': 'encaja', 'impulso': 'ajusta',
  'diagonal': 'ajusta', 'choca': 'choca', 'desconocido': 'desconocido',
};

/// Codigo Camelot ("8A") de una tonalidad, o '' si no es valida.
String camelot(int tonica, String modo) {
  if (tonica < 0 || tonica > 11 || !modos.contains(modo)) return '';
  if (modo == 'mayor') return '${(7 * tonica + 7) % 12 + 1}B';
  return '${(7 * tonica + 4) % 12 + 1}A';
}

/// (numero 1..12, letra 'A'|'B') de un codigo, o null.
(int, String)? leerCamelot(String? codigo) {
  final c = (codigo ?? '').trim().toUpperCase();
  if (c.length < 2) return null;
  final letra = c[c.length - 1];
  if (letra != 'A' && letra != 'B') return null;
  final n = int.tryParse(c.substring(0, c.length - 1));
  if (n == null || n < 1 || n > 12) return null;
  return (n, letra);
}

/// (tonica, modo) de un codigo Camelot, o null.
(int, String)? tonalidadDeCamelot(String? codigo) {
  final c = leerCamelot(codigo);
  if (c == null) return null;
  final modo = c.$2 == 'B' ? 'mayor' : 'menor';
  for (var t = 0; t < 12; t++) {
    if (camelot(t, modo) == '${c.$1}${c.$2}') return (t, modo);
  }
  return null;
}

/// «La menor», «Fa♯ mayor»... o '' si no hay tonalidad.
String nombreTono(int tonica, String modo) => camelot(tonica, modo).isEmpty ? '' : '${notas[tonica]} $modo';

/// Notacion corta: «Am», «F#», «Eb»...
String notacionTono(int tonica, String modo) =>
    camelot(tonica, modo).isEmpty ? '' : notasCortas[tonica] + (modo == 'menor' ? 'm' : '');

/// Distancia con signo mas corta de a hacia b, de -5 a +6 semitonos.
int semitonos(int tonicaA, int tonicaB) {
  final d = (tonicaB - tonicaA) % 12;
  return d > 6 ? d - 12 : d;
}

/// Pasos en la rueda: diferencia de numero (0..6) + 1 si cambia la letra. Null si falta alguno.
int? pasosCamelot(String? a, String? b) {
  final ca = leerCamelot(a), cb = leerCamelot(b);
  if (ca == null || cb == null) return null;
  var d = (ca.$1 - cb.$1).abs() % 12;
  d = min(d, 12 - d);
  return d + (ca.$2 == cb.$2 ? 0 : 1);
}

/// Como se pasa de la tonalidad a a la b: misma | relativa | adyacente | impulso |
/// diagonal | choca | desconocido.
String relacionCamelot(String? a, String? b) {
  final ca = leerCamelot(a), cb = leerCamelot(b);
  if (ca == null || cb == null) return 'desconocido';
  final sube = (cb.$1 - ca.$1) % 12;
  if (ca.$2 == cb.$2) {
    if (sube == 0) return 'misma';
    if (sube == 1 || sube == 11) return 'adyacente';
    if (sube == 2 || sube == 7) return 'impulso'; // +2 (un tono) o +7 (un semitono): mas energia
    return 'choca';
  }
  if (sube == 0) return 'relativa';
  if (sube == 1 || sube == 11) return 'diagonal';
  return 'choca';
}

/// Lo que dice la tonalidad del paso de una cancion a otra.
class CompatibilidadTono {
  const CompatibilidadTono(this.relacion, this.nivel, this.puntos, this.peso);
  const CompatibilidadTono.desconocida()
      : relacion = 'desconocido',
        nivel = 'desconocido',
        puntos = null,
        peso = 0;

  /// misma | relativa | adyacente | impulso | diagonal | choca | desconocido
  final String relacion;

  /// encaja | ajusta | choca | desconocido
  final String nivel;

  /// 0 a 1 (null si no se sabe).
  final double? puntos;

  /// Lo que cuenta segun la confianza de las dos tonalidades (0 a 1).
  final double peso;
}

/// El codigo Camelot si la tonalidad es fiable; si no, ''.
String tonoFiable(String camelotCodigo, double conf) =>
    leerCamelot(camelotCodigo) != null && conf >= confTonoMin ? camelotCodigo : '';

/// Compatibilidad de tonalidad entre dos canciones (codigo Camelot y confianza de cada una).
CompatibilidadTono compatibilidadTono(String camelotA, double confA, String camelotB, double confB) {
  final a = tonoFiable(camelotA, confA), b = tonoFiable(camelotB, confB);
  if (a.isEmpty || b.isEmpty) return const CompatibilidadTono.desconocida();
  final rel = relacionCamelot(a, b);
  final peso = ((min(confA, confB) - 0.15) / 0.35).clamp(0.0, 1.0);
  return CompatibilidadTono(rel, nivelRelacion[rel]!, puntosRelacion[rel]!, peso);
}

double _correlacion(List<double> x, List<double> y) {
  final n = x.length;
  var mx = 0.0, my = 0.0;
  for (var i = 0; i < n; i++) {
    mx += x[i];
    my += y[i];
  }
  mx /= n;
  my /= n;
  var sxy = 0.0, sxx = 0.0, syy = 0.0;
  for (var i = 0; i < n; i++) {
    final dx = x[i] - mx, dy = y[i] - my;
    sxy += dx * dy;
    sxx += dx * dx;
    syy += dy * dy;
  }
  if (sxx <= 0 || syy <= 0) return 0;
  return sxy / sqrt(sxx * syy);
}

/// Las 24 tonalidades con su parecido (-1 a 1) al croma, de mejor a peor: (puntos, tonica, modo).
/// Media de los perfiles de Krumhansl-Kessler y de Temperley.
List<(double, int, String)> puntuarTonalidades(List<double> croma) {
  final salida = <(double, int, String)>[];
  for (final (modo, perfiles) in [
    ('mayor', [krumhanslMayor, temperleyMayor]),
    ('menor', [krumhanslMenor, temperleyMenor]),
  ]) {
    for (var t = 0; t < 12; t++) {
      var r = 0.0;
      for (final perfil in perfiles) {
        final girado = [for (var pc = 0; pc < 12; pc++) perfil[(pc - t) % 12]];
        r += _correlacion(croma, girado);
      }
      salida.add((r / perfiles.length, t, modo));
    }
  }
  salida.sort((a, b) {
    final c = b.$1.compareTo(a.$1);
    if (c != 0) return c;
    final m = (a.$3 == 'mayor' ? 0 : 1).compareTo(b.$3 == 'mayor' ? 0 : 1);
    if (m != 0) return m;
    return a.$2.compareTo(b.$2);
  });
  return salida;
}

/// (tonica, modo, confianza 0..1) desde un croma de 12 valores (0 = Do), o (-1, '', 0)
/// si no hay nada tonal.
(int, String, double) estimarTono(List<double> croma) {
  if (croma.length != 12 || croma.reduce(max) <= 0) return (-1, '', 0);
  final media = croma.reduce((a, b) => a + b) / 12;
  if (croma.reduce(max) - croma.reduce(min) < 0.05 * media) return (-1, '', 0);
  final p = puntuarTonalidades(croma);
  final (mejor, t, modo) = p[0];
  final segundo = p[1].$1;
  if (mejor < 0.2) return (-1, '', 0);
  final conf = ((mejor - 0.2) / 0.5).clamp(0.0, 1.0) * ((mejor - segundo) / 0.08).clamp(0.0, 1.0);
  return (t, modo, (conf * 1000).round() / 1000);
}
