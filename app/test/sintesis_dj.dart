import 'dart:math';
import 'dart:typed_data';

/// Audio sintetico para probar el analisis del DJ: lo mismo que
/// `escritorio/pruebas/sintesis_dj.py` (mismas piezas y parametros; el ruido del charles
/// sale de otro generador, asi que las muestras no son identicas bit a bit).

const int srSintesis = 11025;
const List<int> mayor = [0, 4, 7], menor = [0, 3, 7];

double frecuencia(num midi) => 440.0 * pow(2, (midi - 69) / 12.0);

Float64List notaSierra(double f, double segundos, {int parciales = 6, double amp = 0.1}) {
  final n = (segundos * srSintesis).floor();
  final x = Float64List(n);
  for (var i = 0; i < n; i++) {
    final t = i / srSintesis;
    var v = 0.0;
    for (var k = 1; k <= parciales; k++) {
      if (f * k < srSintesis / 2) v += sin(2 * pi * f * k * t) / k;
    }
    final env = (min(1.0, t / 0.02) * min(1.0, (segundos - t) / 0.05)).clamp(0.0, 1.0);
    x[i] = amp * v * env;
  }
  return x;
}

Float64List acorde(int tonica, List<int> tipo, double segundos, {int octava = 4, double amp = 0.08}) {
  final base = 12 * (octava + 1) + tonica;
  final n = (segundos * srSintesis).floor();
  final x = Float64List(n);
  void sumar(Float64List y) {
    for (var i = 0; i < n && i < y.length; i++) {
      x[i] += y[i];
    }
  }

  for (final i in tipo) {
    sumar(notaSierra(frecuencia(base + i), segundos, amp: amp));
  }
  sumar(notaSierra(frecuencia(base - 12), segundos, amp: amp * 1.2));
  return x;
}

Float64List progresion(List<(int, List<int>)> acordes, double segundosCada, {int repeticiones = 1}) {
  final partes = [for (final a in acordes) acorde(a.$1, a.$2, segundosCada)];
  final salida = <double>[];
  for (var r = 0; r < repeticiones; r++) {
    for (final p in partes) {
      salida.addAll(p);
    }
  }
  return Float64List.fromList(salida);
}

Float64List bombo({double fuerza = 0.9}) {
  final n = (0.15 * srSintesis).floor();
  final x = Float64List(n);
  var fase = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / srSintesis;
    fase += 2 * pi * (50 + 90 * exp(-t / 0.02)) / srSintesis;
    x[i] = fuerza * sin(fase) * exp(-t / 0.05);
  }
  return x;
}

Float64List charles({double fuerza = 0.2, int semilla = 1}) {
  final rnd = Random(semilla);
  final n = (0.05 * srSintesis).floor();
  final x = Float64List(n);
  var antes = 0.0;
  for (var i = 0; i < n; i++) {
    final r = rnd.nextDouble() * 2 - 1;
    x[i] = fuerza * (r - antes) * exp(-(i / srSintesis) / 0.012);
    antes = r;
  }
  return x;
}

void pegar(Float64List x, List<double> golpe, double t, [double ganancia = 1]) {
  final i = (t * srSintesis).round();
  if (i < 0 || i >= x.length) return;
  for (var k = 0; k < golpe.length && i + k < x.length; k++) {
    x[i + k] += golpe[k] * ganancia;
  }
}

/// Bombo en cada tiempo (o cada [bomboCada]) y charles a contratiempo. [deriva]: cambio
/// relativo del tempo de principio a fin. Devuelve (audio, pulsos en segundos).
(Float64List, List<double>) ritmo(double bpm, double segundos,
    {double desfase = 0.13, bool charlesOn = true, double deriva = 0, int bomboCada = 1}) {
  final x = Float64List((segundos * srSintesis).floor());
  final b = bombo(), h = charles();
  final pulsos = <double>[];
  var t = desfase;
  var k = 0;
  while (t < segundos - 0.2) {
    pulsos.add(t);
    if (k % bomboCada == 0) pegar(x, b, t, k % 4 == 0 ? 1.0 : 0.7);
    final periodo = 60.0 / (bpm * (1 + deriva * t / segundos));
    if (charlesOn) pegar(x, h, t + periodo / 2);
    t += periodo;
    k++;
  }
  return (x, pulsos);
}

/// Cancion con forma: intro (charles y acordes suaves), cuerpo (bombo, bajo, acordes),
/// break (sin bombo), drop (todo, mas fuerte) y outro (bombo y charles). Devuelve
/// (audio, inicios de cada parte en segundos).
(Float64List, Map<String, double>) cancion({
  double bpm = 124,
  int intro = 16,
  int cuerpo = 32,
  int pausa = 16,
  int subida = 32,
  int salida = 16,
  int tonica = 9,
  List<int> modo = menor,
  double desfase = 0.25,
}) {
  final periodo = 60.0 / bpm, compas = 4 * periodo;
  final partes = [('intro', intro), ('cuerpo', cuerpo), ('break', pausa), ('drop', subida), ('outro', salida)];
  final total = desfase + compas * partes.fold<int>(0, (a, p) => a + p.$2) + 2.0;
  final x = Float64List((total * srSintesis).floor());
  final progr = [
    (tonica, modo),
    ((tonica + 5) % 12, identical(modo, menor) ? menor : mayor),
    ((tonica + 7) % 12, mayor),
    (tonica, modo),
  ];
  const volumen = {'intro': 0.025, 'cuerpo': 0.06, 'break': 0.035, 'drop': 0.07, 'outro': 0.0};
  final b = bombo(), h = charles();
  final cacheAcordes = <String, Float64List>{};
  final cacheBajo = <int, Float64List>{};
  final inicios = <String, double>{};
  var t = desfase;
  var kTotal = 0;
  for (final (nombre, n) in partes) {
    inicios[nombre] = t;
    for (var c = 0; c < n; c++) {
      final ac = progr[kTotal % 4];
      kTotal++;
      final vol = volumen[nombre]!;
      if (vol > 0) {
        final a = cacheAcordes.putIfAbsent('${ac.$1}-${ac.$2}-$vol', () => acorde(ac.$1, ac.$2, compas, amp: vol));
        pegar(x, a, t);
      }
      for (var q = 0; q < 4; q++) {
        final tq = t + q * periodo;
        if (nombre == 'cuerpo' || nombre == 'drop' || nombre == 'outro') {
          pegar(x, b, tq, nombre != 'outro' ? 0.9 : 0.5);
        }
        if (nombre != 'break') pegar(x, h, tq + periodo / 2, nombre == 'intro' ? 0.6 : 1.0);
        if (nombre == 'cuerpo' || nombre == 'drop') {
          final nb = cacheBajo.putIfAbsent(
              ac.$1, () => notaSierra(frecuencia(12 * 2 + ac.$1 + 12), periodo * 0.45, parciales: 3, amp: 0.12));
          pegar(x, nb, tq + periodo / 2);
        }
      }
      t += compas;
    }
  }
  inicios['fin'] = t;
  return (x, inicios);
}

/// Como lo entrega ffmpeg: a 16 bits y de vuelta a -1..1 (sin saturar).
Float32List a16Bits(List<double> x) {
  var m = 1e-9;
  for (final v in x) {
    if (v.abs() > m) m = v.abs();
  }
  final g = m > 0.98 ? 0.98 / m : 1.0;
  return Float32List.fromList([for (final v in x) (v * g * 32767).round() / 32768.0]);
}
