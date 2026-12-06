// El sampler de los Platos: 8 pads con sonidos cortos (bocina, «¡eeey!», rebobinar, láser, aplausos,
// sirena, bombazo y scratch) que suenan encima de la mezcla, «al compás» si se quiere.
//
// * Los sonidos de fábrica se SINTETIZAN aquí, en código (osciladores, ruido, filtros y envolventes):
//   no hay ningún archivo con derechos de autor. Salen siempre iguales (ruido con semilla fija).
// * Cada pad puede llevar un sonido propio: grabado con el micrófono o elegido de un archivo. Se
//   recorta el silencio, se limita a [maxPropio] segundos y se nivela como los de fábrica.
// * Suena con SUS PROPIOS motores (otros libmpv, aparte de los dos platos): [vocesSampler] voces que
//   se turnan, así dos golpes seguidos se pisan sin cortarse. Para que el golpe salga al instante, cada
//   voz tiene abierto un «banco»: un solo WAV con los 8 sonidos uno detrás de otro (con silencio entre
//   medias); tocar = saltar al sonido y dar play (saltar dentro de un WAV ya abierto es inmediato).
//   Abrir un archivo nuevo en cada golpe tardaría más.
// * Nivel: todos se dejan con el pico a −6 dBFS ([picoSampler]) y el volumen del sampler pasa por la
//   misma curva y el mismo margen que un canal de los platos, para que encima de dos canciones a tope
//   se oiga claro sin saturar (las cuentas, en las pruebas).
// * Si se graba el set, cada golpe se anota (`muestra`) y el render lo mezcla en el archivo.

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'platos.dart' show gananciaCanal, margenCanal, volumenMpv;
import 'platos_control.dart' show MotorPlato, CrearMotorPlato;

/// Tasa de muestreo de los sonidos.
const hzSampler = 44100;

/// Pico al que se nivela cada sonido (−6 dBFS).
const picoSampler = 0.5;

/// Lo más largo que puede durar un sonido propio (s).
const maxPropio = 4.0;

/// Silencio entre sonidos dentro del banco (s).
const huecoBanco = 0.3;

/// Voces del sampler (motores aparte que se turnan).
const vocesSampler = 3;

/// Cuántos pads tiene el sampler.
const padsSampler = 8;

/// Un sonido de fábrica: [id] (el que se anota en el set), [nombre] para la pantalla.
class SonidoFabrica {
  const SonidoFabrica(this.id, this.nombre, this.crear);
  final String id;
  final String nombre;
  final Float32List Function() crear;
}

/// Los 8 de fábrica, en el orden de los pads.
final sonidosFabrica = <SonidoFabrica>[
  const SonidoFabrica('bocina', 'Bocina', sintetizarBocina),
  const SonidoFabrica('eeey', '¡Eeey!', sintetizarEeey),
  const SonidoFabrica('rebobinar', 'Rebobinar', sintetizarRebobinar),
  const SonidoFabrica('laser', 'Láser', sintetizarLaser),
  const SonidoFabrica('aplausos', 'Aplausos', sintetizarAplausos),
  const SonidoFabrica('sirena', 'Sirena', sintetizarSirena),
  const SonidoFabrica('bombazo', 'Bombazo', sintetizarBombazo),
  const SonidoFabrica('scratch', 'Scratch', sintetizarScratch),
];

SonidoFabrica? sonidoFabrica(String id) {
  for (final s in sonidosFabrica) {
    if (s.id == id) return s;
  }
  return null;
}

// ============================================================ síntesis

double _ruido(Random r) => r.nextDouble() * 2 - 1;

/// Filtro de un polo (paso bajo) con corte [f] Hz.
class _PasoBajo {
  _PasoBajo(double f) : _a = 1 - exp(-2 * pi * f / hzSampler);
  final double _a;
  double _y = 0;
  double paso(double x) => _y += _a * (x - _y);
}

/// Paso alto de un polo: x − paso bajo.
class _PasoAlto {
  _PasoAlto(double f) : _b = _PasoBajo(f);
  final _PasoBajo _b;
  double paso(double x) => x - _b.paso(x);
}

double _saw(double fase) => 2 * (fase - fase.floorToDouble()) - 1;

/// Quita la continua, suaviza las puntas (sin clics) y deja el pico en [picoSampler].
Float32List nivelar(Float32List x, {double pico = picoSampler, double fundido = 0.004}) {
  if (x.isEmpty) return x;
  var media = 0.0;
  for (final v in x) {
    media += v;
  }
  media /= x.length;
  final n = (fundido * hzSampler).round().clamp(1, max(1, x.length ~/ 2));
  var tope = 1e-9;
  for (var i = 0; i < x.length; i++) {
    var v = x[i] - media;
    if (i < n) v *= i / n;
    if (i >= x.length - n) v *= (x.length - 1 - i) / n;
    x[i] = v;
    tope = max(tope, v.abs());
  }
  final k = pico / tope;
  for (var i = 0; i < x.length; i++) {
    x[i] *= k;
  }
  return x;
}

Float32List _vacio(double segundos) => Float32List((segundos * hzSampler).round());

/// Bocina de estadio: tres toques cortos y uno largo de sierras desafinadas, saturadas y filtradas.
Float32List sintetizarBocina() {
  final x = _vacio(1.25);
  const toques = [(0.0, 0.12), (0.18, 0.12), (0.36, 0.12), (0.54, 0.62)];
  final pb = _PasoBajo(3200);
  final fases = [0.0, 0.0, 0.0, 0.0];
  const tonos = [466.16, 469.0, 463.4, 233.08];
  const pesos = [0.5, 0.35, 0.35, 0.3];
  for (var i = 0; i < x.length; i++) {
    final t = i / hzSampler;
    var env = 0.0, desde = 0.0;
    for (final (a, d) in toques) {
      if (t >= a && t < a + d + 0.03) {
        desde = t - a;
        final ataque = min(1.0, desde / 0.006);
        final suelta = t > a + d ? max(0.0, 1 - (t - a - d) / 0.03) : 1.0;
        env = ataque * suelta;
      }
    }
    // el tono sube un pelo al arrancar cada toque, como el aire al entrar
    final bend = 0.965 + 0.035 * min(1.0, desde / 0.04);
    var v = 0.0;
    for (var k = 0; k < 4; k++) {
      fases[k] += tonos[k] * bend / hzSampler;
      v += pesos[k] * _saw(fases[k]);
    }
    x[i] = pb.paso(_tanh(1.8 * v) * env);
  }
  return nivelar(x);
}

double _tanh(double v) {
  final e = exp(2 * v.clamp(-12.0, 12.0));
  return (e - 1) / (e + 1);
}

/// Formantes de una vocal (Hz, ancho Hz, peso).
typedef _Formante = (double, double, double);

double _peso(double f, List<_Formante> fs) {
  var s = 0.0;
  for (final (c, b, w) in fs) {
    final d = (f - c) / b;
    s += w * exp(-d * d);
  }
  return s;
}

/// «¡Eeey!»: una voz sintética (síntesis por formantes) que sube el tono y pasa de «e» a «i», con un
/// poco de aire y una segunda voz apenas desafinada para que suene a grito.
Float32List sintetizarEeey() {
  final x = _vacio(0.95);
  final r = Random(7);
  final aire = _PasoAlto(1500);
  const e = <_Formante>[(530, 110, 1.0), (1850, 160, 0.55), (2500, 220, 0.35), (3400, 300, 0.12)];
  const ii = <_Formante>[(320, 90, 1.0), (2250, 170, 0.5), (2950, 230, 0.3), (3600, 300, 0.1)];
  for (final (desafino, retraso, peso) in const [(1.0, 0.0, 1.0), (1.007, 0.012, 0.55)]) {
    var fase = 0.0;
    final ini = (retraso * hzSampler).round();
    for (var i = ini; i < x.length; i++) {
      final t = (i - ini) / hzSampler;
      final sube = min(1.0, t / 0.32);
      final f0 = (175 + 85 * (1 - pow(1 - sube, 2))) * desafino * (1 + 0.025 * sin(2 * pi * 5.5 * t) * sube);
      fase += f0 / hzSampler;
      final mezclaI = ((t - 0.45) / 0.35).clamp(0.0, 1.0);
      final env = min(1.0, t / 0.04) * (t > 0.72 ? max(0.0, 1 - (t - 0.72) / 0.2) : 1.0);
      if (env <= 0) continue;
      var v = 0.0;
      final nArm = min(28, (5000 / f0).floor());
      for (var k = 1; k <= nArm; k++) {
        final f = f0 * k;
        final w = _peso(f, e) * (1 - mezclaI) + _peso(f, ii) * mezclaI;
        if (w < 0.004) continue;
        v += w / pow(k, 0.6) * sin(2 * pi * fase * k);
      }
      x[i] += peso * env * (v + 0.06 * aire.paso(_ruido(r)));
    }
  }
  return nivelar(x);
}

/// Rebobinar: una cinta que corre hacia atrás cada vez más rápido (tono que sube a saltos, con
/// temblor) y frena en seco.
Float32List sintetizarRebobinar() {
  final x = _vacio(1.15);
  final r = Random(11);
  final pb = _PasoBajo(5000), ruido = _PasoAlto(800);
  var fase = 0.0, faseT = 0.0;
  for (var i = 0; i < x.length; i++) {
    final t = i / hzSampler;
    final u = min(1.0, t / 1.0);
    final f = 140 + 2600 * u * u;
    final temblor = 6 + 34 * u;
    faseT += temblor / hzSampler;
    final wob = 0.55 + 0.45 * sin(2 * pi * faseT);
    fase += f * (0.85 + 0.3 * wob) / hzSampler;
    final env = min(1.0, t / 0.03) * (t > 1.0 ? max(0.0, 1 - (t - 1.0) / 0.12) : 1.0);
    final tono = _saw(fase) * 0.6 + _saw(fase * 1.5) * 0.3;
    x[i] = pb.paso(env * (tono * wob + 0.35 * u * ruido.paso(_ruido(r))));
  }
  return nivelar(x);
}

/// Láser: dos «piu» que caen de agudo a grave.
Float32List sintetizarLaser() {
  final x = _vacio(0.6);
  for (final (inicio, peso) in const [(0.0, 1.0), (0.26, 0.6)]) {
    var fase = 0.0;
    final ini = (inicio * hzSampler).round();
    for (var i = ini; i < x.length; i++) {
      final t = (i - ini) / hzSampler;
      if (t > 0.24) break;
      final f = 2900 * pow(180 / 2900, t / 0.24);
      fase += f / hzSampler;
      final env = min(1.0, t / 0.002) * exp(-t / 0.09);
      x[i] += peso * env * (sin(2 * pi * fase) + 0.25 * sin(6 * pi * fase));
    }
  }
  return nivelar(x);
}

/// Aplausos: muchas palmadas sueltas (ráfagas de ruido muy cortas y filtradas) que llegan, se
/// sostienen y se apagan.
Float32List sintetizarAplausos() {
  final x = _vacio(1.7);
  final r = Random(23);
  for (var c = 0; c < 150; c++) {
    final t0 = r.nextDouble() * 1.45;
    final densidad = min(1.0, t0 / 0.12) * (t0 > 1.0 ? max(0.0, 1 - (t0 - 1.0) / 0.45) : 1.0);
    if (r.nextDouble() > densidad) continue;
    final ganancia = 0.4 + 0.6 * r.nextDouble();
    final hp = _PasoAlto(500 + 700 * r.nextDouble()), lp = _PasoBajo(2200 + 2500 * r.nextDouble());
    final caida = 0.003 + 0.004 * r.nextDouble();
    final ini = (t0 * hzSampler).round();
    final n = (0.03 * hzSampler).round();
    for (var k = 0; k < n && ini + k < x.length; k++) {
      final t = k / hzSampler;
      x[ini + k] += ganancia * exp(-t / caida) * lp.paso(hp.paso(_ruido(r)));
    }
  }
  return nivelar(x);
}

/// Sirena «dub»: un tono que sube y baja rápido, con su eco (el eco va dentro del sonido: no hace
/// falta ningún filtro en el teléfono).
Float32List sintetizarSirena() {
  final x = _vacio(1.9);
  final pb = _PasoBajo(4000);
  var fase = 0.0;
  for (var i = 0; i < x.length; i++) {
    final t = i / hzSampler;
    if (t > 1.1) break;
    final lfo = (t * 4.2) % 1.0;
    final f = 620 + 520 * (lfo < 0.5 ? lfo * 2 : 2 - lfo * 2) + 260 * min(1.0, t / 1.1);
    fase += f / hzSampler;
    final env = min(1.0, t / 0.01) * (t > 1.0 ? max(0.0, 1 - (t - 1.0) / 0.1) : 1.0);
    final v = sin(2 * pi * fase) + 0.3 * sin(6 * pi * fase) + 0.15 * _saw(fase);
    x[i] = pb.paso(env * v);
  }
  // eco de 0,19 s que se apaga
  final d = (0.19 * hzSampler).round();
  for (var i = d; i < x.length; i++) {
    x[i] += 0.38 * x[i - d];
  }
  return nivelar(x);
}

/// Bombazo: un golpe grave que cae de tono (como un bombo electrónico enorme) con su chasquido.
Float32List sintetizarBombazo() {
  final x = _vacio(1.3);
  final r = Random(5);
  var fase = 0.0;
  for (var i = 0; i < x.length; i++) {
    final t = i / hzSampler;
    final f = 42 + 130 * exp(-t / 0.035);
    fase += f / hzSampler;
    final cuerpo = sin(2 * pi * fase) * exp(-t / 0.5);
    final clic = t < 0.004 ? _ruido(r) * (1 - t / 0.004) * 0.6 : 0.0;
    x[i] = _tanh(1.6 * cuerpo) + clic;
  }
  return nivelar(x);
}

/// Scratch: un trozo de «voz» leído adelante y atrás como un disco movido a mano (tres pasadas).
Float32List sintetizarScratch() {
  final r = Random(3);
  // la fuente: un acorde de sierras con aire, de 0,6 s
  final fuente = Float32List((0.6 * hzSampler).round());
  final pb = _PasoBajo(3500);
  var f1 = 0.0, f2 = 0.0;
  for (var i = 0; i < fuente.length; i++) {
    f1 += 196 / hzSampler;
    f2 += 293.7 / hzSampler;
    fuente[i] = pb.paso(0.5 * _saw(f1) + 0.35 * _saw(f2) + 0.25 * _ruido(r));
  }
  final x = _vacio(0.9);
  for (var i = 0; i < x.length; i++) {
    final t = i / hzSampler;
    // posición en la fuente: va y vuelve 3 veces y media (velocidad = la derivada: suena al revés al volver)
    final p = 0.28 * (1 - cos(2 * pi * 3.5 * t / 0.9)) / 2 * hzSampler * 1.9;
    final k = p.floor().clamp(0, fuente.length - 2);
    final u = p - p.floorToDouble();
    final v = fuente[k] * (1 - u) + fuente[k + 1] * u;
    // en los puntos de giro el disco casi se para: se oye menos (como el fader de un DJ)
    final vel = sin(2 * pi * 3.5 * t / 0.9).abs();
    x[i] = v * (0.25 + 0.75 * vel);
  }
  return nivelar(x);
}

// ============================================================ sonidos propios

/// Recorta el silencio de una grabación (mono, −1..1, a [hz]), la pasa a [hzSampler], la deja en
/// [maxPropio] s como mucho y la nivela. Null si no hay nada que se oiga.
Float32List? limpiarPropio(Float32List x, int hz, {double umbral = 0.02}) {
  if (x.isEmpty || hz <= 0) return null;
  var tope = 0.0;
  for (final v in x) {
    tope = max(tope, v.abs());
  }
  if (tope < 0.005) return null;
  final u = max(umbral * tope, 0.003);
  var a = 0, b = x.length - 1;
  while (a < x.length && x[a].abs() < u) {
    a++;
  }
  while (b > a && x[b].abs() < u) {
    b--;
  }
  // un pelo antes y después (que no empiece cortado)
  a = max(0, a - (0.01 * hz).round());
  b = min(x.length - 1, b + (0.06 * hz).round());
  final largo = min(b - a + 1, (maxPropio * hz).round());
  if (largo < (0.03 * hz).round()) return null;
  final n = (largo * hzSampler / hz).round();
  final salida = Float32List(n);
  for (var i = 0; i < n; i++) {
    final p = a + i * hz / hzSampler;
    final k = p.floor();
    final f = p - k;
    final v0 = x[min(k, x.length - 1)], v1 = x[min(k + 1, x.length - 1)];
    salida[i] = v0 * (1 - f) + v1 * f;
  }
  return nivelar(salida, fundido: 0.008);
}

// ============================================================ WAV

/// Un WAV PCM de 16 bits mono.
Uint8List wavMono16(Float32List x, {int hz = hzSampler}) {
  final datos = x.length * 2;
  final b = ByteData(44 + datos);
  void txt(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      b.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  txt(0, 'RIFF');
  b.setUint32(4, 36 + datos, Endian.little);
  txt(8, 'WAVE');
  txt(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, hz, Endian.little);
  b.setUint32(28, hz * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  txt(36, 'data');
  b.setUint32(40, datos, Endian.little);
  for (var i = 0; i < x.length; i++) {
    b.setInt16(44 + i * 2, (x[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

/// Lee un WAV PCM de 16 bits (mono o estéreo, que se mezcla a mono): (muestras, hz). Null si no lo es.
(Float32List, int)? leerWav(Uint8List bytes) {
  if (bytes.length < 44) return null;
  final b = ByteData.sublistView(bytes);
  String txt(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
  if (txt(0) != 'RIFF' || txt(8) != 'WAVE') return null;
  var o = 12, canales = 0, hz = 0, bits = 0;
  while (o + 8 <= bytes.length) {
    final id = txt(o);
    var largo = b.getUint32(o + 4, Endian.little);
    final cuerpo = o + 8;
    if (id == 'fmt ' && cuerpo + 16 <= bytes.length) {
      if (b.getUint16(cuerpo, Endian.little) != 1) return null;
      canales = b.getUint16(cuerpo + 2, Endian.little);
      hz = b.getUint32(cuerpo + 4, Endian.little);
      bits = b.getUint16(cuerpo + 14, Endian.little);
    } else if (id == 'data') {
      if (canales <= 0 || hz <= 0 || bits != 16) return null;
      // grabadores que no saben el largo al empezar escriben 0 o 0xFFFFFFFF
      if (largo == 0 || cuerpo + largo > bytes.length) largo = bytes.length - cuerpo;
      final n = largo ~/ (2 * canales);
      final x = Float32List(n);
      for (var i = 0; i < n; i++) {
        var s = 0.0;
        for (var c = 0; c < canales; c++) {
          s += b.getInt16(cuerpo + (i * canales + c) * 2, Endian.little) / 32768.0;
        }
        x[i] = s / canales;
      }
      return (x, hz);
    }
    o = cuerpo + largo + (largo.isOdd ? 1 : 0);
  }
  return null;
}

// ============================================================ el banco

/// El banco: los sonidos uno detrás de otro en un solo audio, y dónde empieza y acaba cada uno (s).
class BancoSampler {
  BancoSampler._(this.audio, this.cortes);
  final Float32List audio;
  final List<(double, double)> cortes;

  factory BancoSampler.de(List<Float32List> sonidos) {
    final hueco = (huecoBanco * hzSampler).round();
    var total = hueco;
    for (final s in sonidos) {
      total += s.length + hueco;
    }
    final audio = Float32List(total);
    final cortes = <(double, double)>[];
    var o = hueco;
    for (final s in sonidos) {
      audio.setAll(o, s);
      cortes.add((o / hzSampler, (o + s.length) / hzSampler));
      o += s.length + hueco;
    }
    return BancoSampler._(audio, cortes);
  }

  Uint8List get wav => wavMono16(audio);
}

// ============================================================ el sampler en vivo

/// La ganancia lineal del sampler con su fader en [v] (la misma curva y margen que un canal).
double gananciaSampler(double v) => margenCanal * gananciaCanal(v);

/// Lo que suena en un pad: su [id] (de fábrica o 'propio:…'), [nombre] y el audio.
class SonidoPad {
  const SonidoPad({required this.id, required this.nombre, required this.audio, this.archivo});
  final String id;
  final String nombre;
  final Float32List audio;

  /// El WAV propio guardado (null en los de fábrica).
  final String? archivo;

  bool get propio => archivo != null;
  double get duracion => audio.length / hzSampler;
}

/// El sampler en vivo: las voces (motores aparte), el banco abierto en cada una y los golpes.
class SamplerPlatos {
  SamplerPlatos({
    required CrearMotorPlato crearMotor,
    this.alSonar,
    this.esperaPulso,
  }) : _crear = crearMotor;

  final CrearMotorPlato _crear;

  /// Se llama en cada golpe que suena (para anotarlo en la grabación): (id del sonido, ganancia, voz).
  final void Function(String id, double g, int voz)? alSonar;

  /// Cuánto falta para el siguiente pulso de la mezcla (null si no suena nada con ritmo).
  final double? Function()? esperaPulso;

  final List<MotorPlato> _voces = [];
  final List<Timer?> _paradas = List.filled(vocesSampler, null);
  final List<Timer> _pendientes = [];
  List<SonidoPad> _pads = [];
  BancoSampler? _banco;
  String? _rutaBanco;
  int _siguiente = 0;
  bool _cerrado = false;
  bool _abriendo = false;

  double volumen = 0.85;
  bool alCompas = false;

  List<SonidoPad> get pads => List.unmodifiable(_pads);
  bool get listo => _rutaBanco != null && _voces.isNotEmpty && !_abriendo;

  /// Pone los sonidos de los pads y abre el banco (ya escrito en [ruta]) en todas las voces.
  Future<void> preparar(List<SonidoPad> pads, String ruta, BancoSampler banco) async {
    _pads = List.of(pads);
    _banco = banco;
    _abriendo = true;
    try {
      while (_voces.length < vocesSampler) {
        _voces.add(_crear());
      }
      for (final v in _voces) {
        await v.abrir(ruta);
        await v.volumen(volumenMpv(gananciaSampler(volumen)));
      }
      _rutaBanco = ruta;
    } finally {
      _abriendo = false;
    }
  }

  /// Toca el pad [i]. Con [alCompas] (y algo sonando con ritmo) espera al siguiente pulso.
  /// Devuelve los segundos que esperó (0 = al instante) o null si no pudo sonar.
  double? tocar(int i) {
    if (_cerrado || !listo || i < 0 || i >= _pads.length || _banco == null) return null;
    final espera = alCompas ? (esperaPulso?.call() ?? 0) : 0.0;
    if (espera <= 0) {
      unawaited(_sonar(i));
    } else {
      late Timer t;
      t = Timer(Duration(microseconds: (espera * 1e6).round()), () {
        _pendientes.remove(t);
        unawaited(_sonar(i));
      });
      _pendientes.add(t);
    }
    return espera;
  }

  Future<void> _sonar(int i) async {
    if (_cerrado) return;
    final banco = _banco;
    if (banco == null || i >= banco.cortes.length) return;
    final k = _siguiente;
    _siguiente = (_siguiente + 1) % _voces.length;
    final v = _voces[k];
    final (ini, fin) = banco.cortes[i];
    _paradas[k]?.cancel();
    final g = gananciaSampler(volumen);
    alSonar?.call(_pads[i].id, g, k);
    try {
      await v.volumen(volumenMpv(g));
      await v.ir(ini);
      await v.reproducir();
    } catch (_) {}
    // se para en el silencio de después (el hueco del banco cubre lo que se retrase el temporizador)
    _paradas[k] = Timer(Duration(milliseconds: ((fin - ini) * 1000).round() + 120), () {
      unawaited(v.pausar().catchError((_) {}));
    });
  }

  /// Corta todo lo que suena (y los golpes que esperaban al pulso).
  Future<void> callar() async {
    for (final t in _pendientes) {
      t.cancel();
    }
    _pendientes.clear();
    for (var k = 0; k < _voces.length; k++) {
      _paradas[k]?.cancel();
      try {
        await _voces[k].pausar();
      } catch (_) {}
    }
  }

  Future<void> ponerVolumen(double v) async {
    volumen = v.clamp(0.0, 1.0);
    for (final m in _voces) {
      try {
        await m.volumen(volumenMpv(gananciaSampler(volumen)));
      } catch (_) {}
    }
  }

  Future<void> cerrar() async {
    _cerrado = true;
    for (final t in _pendientes) {
      t.cancel();
    }
    for (final t in _paradas) {
      t?.cancel();
    }
    for (final m in _voces) {
      unawaited(m.cerrar().catchError((_) {}));
    }
    _voces.clear();
  }
}
