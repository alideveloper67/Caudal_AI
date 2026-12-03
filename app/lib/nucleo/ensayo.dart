// Modo ensayo (para músicos): las cuentas. Mismos nombres y reglas que `escritorio/descargador/ensayo_audio.py`.
//
// - Tempo 50–150 % sin cambiar el tono (velocidad de mpv con su corrección de tono).
// - Tono ±12 semitonos sin cambiar el tempo:
//   * motor completo (Caudal en la PC): `rubberband`, que se cambia al momento con `af-command`;
//   * teléfono (su libmpv solo trae `equalizer`, `aresample` y `scaletempo`): velocidad = factor del tono y
//     `scaletempo=scale=tempo/factor:speed=pitch` (medido con el libmpv de la PC: el tono sube los semitonos
//     pedidos y la duración es la del tempo elegido).
// - Partes al momento: en la PC, bajo por frecuencias (cruce a 150 Hz), voz = centro del estéreo, resto = lados y
//   aire; en el teléfono solo se puede bajar el bajo (cuatro `equalizer` en los graves: −30 a −40 dB entre 40 y
//   130 Hz, −2 dB a 440 Hz). Voz y batería en el teléfono: no hay filtros para eso (se dice en la pantalla).
// - Bucle A–B con `ab-loop-a`/`ab-loop-b` de mpv; aquí se cuentan las vueltas y se calcula la cuenta previa y
//   el metrónomo con el BPM del análisis guardado (`AnalizadorRitmo.de`).

import 'dart:math';

const partesEnsayo = ['voz', 'bateria', 'bajo', 'resto'];
const nombresPartes = {'voz': 'Voz', 'bateria': 'Batería', 'bajo': 'Bajo', 'resto': 'Resto'};
const etiquetaEnsayo = 'ensayo';

const tempoMin = 50, tempoMax = 150, tempoPaso = 5, tempoPasoFino = 1;
const tonoMax = 12;
const cruceBajo = 150;
const corteAire = 7000;
const bucleMinS = 0.25;

// ============================================================ tempo y tono

int tempoValido(num? pct) => pct == null || pct.isNaN ? 100 : pct.round().clamp(tempoMin, tempoMax);

double velocidadDe(num pct) => tempoValido(pct) / 100.0;

int tempoDe(num? velocidad) => velocidad == null ? 100 : tempoValido(velocidad * 100);

int tonoValido(num? n) => n == null ? 0 : n.toInt().clamp(-tonoMax, tonoMax);

double factorTono(num semitonos) => pow(2.0, tonoValido(semitonos) / 12.0).toDouble();

String textoTono(int n) {
  n = tonoValido(n);
  if (n == 0) return 'Tono original';
  final s = n > 0 ? '+$n' : '$n';
  return '$s semitono${n.abs() == 1 ? '' : 's'}';
}

String filtroTono(int semitonos) => 'rubberband@tono=pitch=${factorTono(semitonos).toStringAsFixed(6)}';

/// En el teléfono: (velocidad para mpv, filtro scaletempo o '') para un tempo y un tono a la vez.
(double, String) tonoTelefono(int tempo, int semitonos) {
  final t = velocidadDe(tempo);
  if (tonoValido(semitonos) == 0) return (t, '');
  final p = factorTono(semitonos);
  return (p, '@ensayotono:scaletempo=scale=${(t / p).toStringAsFixed(6)}:speed=pitch');
}

// ============================================================ partes: volumen, silencio y solo

class MezclaEnsayo {
  final volumen = {for (final p in partesEnsayo) p: 1.0};
  final silencio = {for (final p in partesEnsayo) p: false};
  final solo = {for (final p in partesEnsayo) p: false};

  void ponerVolumen(String parte, double v) => volumen[parte] = v.clamp(0.0, 1.0);

  void alternarSilencio(String parte) {
    silencio[parte] = !silencio[parte]!;
    if (silencio[parte]!) solo[parte] = false;
  }

  void alternarSolo(String parte) {
    solo[parte] = !solo[parte]!;
    if (solo[parte]!) silencio[parte] = false;
  }

  void quitar(String parte) {
    reiniciar();
    silencio[parte] = true;
  }

  void reiniciar() {
    for (final p in partesEnsayo) {
      volumen[p] = 1.0;
      silencio[p] = false;
      solo[p] = false;
    }
  }

  Map<String, double> ganancias() {
    final haySolo = solo.values.any((v) => v);
    return {
      for (final p in partesEnsayo)
        p: ((haySolo ? solo[p]! : true) && !silencio[p]!) ? volumen[p]! : 0.0,
    };
  }

  bool get esNormal => ganancias().values.every((v) => v == 1.0);
}

// ============================================================ cadenas de filtros (mpv `af`)

String _vol(String nombre, double v) => 'volume@$nombre=volume=${max(0.0, v).toStringAsFixed(4)}';

Map<String, double> gananciasAlMomento(Map<String, double> g) => {
      'bajo': g['bajo'] ?? 1.0,
      'voz': g['voz'] ?? 1.0,
      'lados': g['resto'] ?? 1.0,
      'aire': g['resto'] ?? 1.0,
    };

/// Motor completo (PC): partes al momento y tono. Igual que `filtro_al_momento` de la PC.
String filtroAlMomento(Map<String, double> g, [int semitonos = 0]) {
  final v = gananciasAlMomento(g);
  const lp = 'lowpass=f=$cruceBajo:p=2,lowpass=f=$cruceBajo:p=2';
  const hp = 'highpass=f=$cruceBajo:p=2,highpass=f=$cruceBajo:p=2';
  const lpA = 'lowpass=f=$corteAire:p=2,lowpass=f=$corteAire:p=2';
  const hpA = 'highpass=f=$corteAire:p=2,highpass=f=$corteAire:p=2';
  var grafo = 'aformat=channel_layouts=stereo,asplit=2[eg][ea];'
      '[eg]$lp,${_vol('bajo', v['bajo']!)}[gb];'
      '[ea]$hp,asplit=2[em][ex];'
      '[ex]$hpA,${_vol('aire', v['aire']!)}[ga];'
      '[em]$lpA,asplit=2[mm][ms];'
      '[mm]pan=mono|c0=0.5*c0+0.5*c1,${_vol('voz', v['voz']!)}[cm];'
      '[ms]pan=mono|c0=0.5*c0-0.5*c1,${_vol('lados', v['lados']!)}[cs];'
      '[cm][cs]amerge=inputs=2,pan=stereo|c0=c0+c1|c1=c0-c1[gm];'
      '[gb][gm][ga]amix=inputs=3:normalize=0';
  if (tonoValido(semitonos) != 0) grafo += ',${filtroTono(semitonos)}';
  return '@$etiquetaEnsayo:lavfi=[$grafo]';
}

/// Las bandas que bajan el bajo en el teléfono: (nombre, Hz, ancho Q, dB con el bajo en 0).
const bandasBajoTelefono = [('b1', 42, 2.0, -24.0), ('b2', 62, 2.0, -24.0), ('b3', 88, 2.0, -24.0), ('b4', 122, 2.2, -20.0)];

/// dB de cada banda para un volumen del bajo (1 = sin tocar, 0 = lo más bajo posible).
double dbBandaBajo(double base, double volumenBajo) {
  final db = base * (1.0 - volumenBajo.clamp(0.0, 1.0));
  return db == 0 ? 0.0 : db; // sin «-0.00» en la orden
}

/// Teléfono: solo el bajo (con `equalizer`, lo único que trae su libmpv). '' si el bajo está entero.
String filtroBajoTelefono(double volumenBajo) {
  final partes = [
    for (final (n, f, q, base) in bandasBajoTelefono)
      'equalizer@$n=f=$f:t=q:w=$q:g=${dbBandaBajo(base, volumenBajo).toStringAsFixed(2)}',
  ];
  return '@$etiquetaEnsayo:lavfi=[${partes.join(',')}]';
}

/// Órdenes `af-command` (comando, valor, filtro) para pasar de un estado a otro sin rehacer la cadena, o null si
/// hay que rehacerla (al poner o quitar el tono: rubberband solo está mientras el tono no es 0).
List<(String, String, String)>? ordenesCambio(
    (Map<String, double>, int) antes, (Map<String, double>, int) despues) {
  final (g0, t0) = antes;
  final (g1, t1) = despues;
  if ((tonoValido(t0) != 0) != (tonoValido(t1) != 0)) return null;
  final v0 = gananciasAlMomento(g0), v1 = gananciasAlMomento(g1);
  final ordenes = <(String, String, String)>[];
  for (final e in v1.entries) {
    if ((e.value - (v0[e.key] ?? 1.0)).abs() > 1e-6) {
      ordenes.add(('volume', e.value.toStringAsFixed(4), 'volume@${e.key}'));
    }
  }
  if (tonoValido(t1) != tonoValido(t0)) {
    ordenes.add(('pitch', factorTono(t1).toStringAsFixed(6), 'rubberband@tono'));
  }
  return ordenes;
}

/// Teléfono: órdenes para el bajo (cada banda con su `g`).
List<(String, String, String)> ordenesBajoTelefono(double volumenBajo) => [
      for (final (n, _, _, base) in bandasBajoTelefono)
        ('g', dbBandaBajo(base, volumenBajo).toStringAsFixed(2), 'equalizer@$n'),
    ];

// ============================================================ bucle A–B

class BucleEnsayo {
  BucleEnsayo([this.duracion = 0]);

  double duracion;
  double? a, b;
  int vueltas = 0; // 0 = sin fin
  int hechas = 0;

  bool get listo => a != null && b != null && b! - a! >= bucleMinS;

  double _acotar(double t) {
    t = max(0.0, t);
    return duracion > 0 ? min(t, duracion) : t;
  }

  void ponerA(double t) {
    a = _acotar(t);
    if (b != null && b! - a! < bucleMinS) b = null;
    hechas = 0;
  }

  void ponerB(double t) {
    t = _acotar(t);
    a ??= 0.0;
    if (t < a!) {
      final x = a!;
      a = t;
      t = x;
    }
    b = t - a! >= bucleMinS ? t : null;
    hechas = 0;
  }

  bool ponerTramo(double x, double y) {
    final p = _acotar(min(x, y)), q = _acotar(max(x, y));
    if (q - p < bucleMinS) return false;
    a = p;
    b = q;
    hechas = 0;
    return true;
  }

  void empujar(String cual, double s) {
    if (cual == 'a' && a != null) {
      final limite = b != null ? b! - bucleMinS : (duracion > 0 ? duracion : double.infinity);
      a = (a! + s).clamp(0.0, limite);
    } else if (cual == 'b' && b != null) {
      b = _acotar(max((a ?? 0) + bucleMinS, b! + s));
    }
  }

  void limpiar() {
    a = b = null;
    hechas = 0;
  }

  /// Con cada posición nueva: 'vuelta', 'fin' (ya dio las pedidas) o null.
  String? alAvanzar(double? antes, double ahora) {
    if (!listo || antes == null) return null;
    if (ahora < antes - 0.2 && (antes - b!).abs() <= 0.6 && (ahora - a!).abs() < 0.6) {
      hechas++;
      if (vueltas > 0 && hechas >= vueltas) return 'fin';
      return 'vuelta';
    }
    return null;
  }

  String texto() {
    if (!listo) return 'Sin bucle';
    final total = vueltas > 0 ? ' de $vueltas' : '';
    return '${tiempoEnsayo(a!)} – ${tiempoEnsayo(b!)} · vuelta ${hechas + 1}$total';
  }
}

String tiempoEnsayo(double s) {
  s = max(0.0, s);
  final m = s ~/ 60;
  final resto = s - m * 60;
  return '$m:${resto.toStringAsFixed(1).padLeft(4, '0')}'.replaceAll('.', ',');
}

// ============================================================ forma de onda

const tasaOnda = 8000;

/// Los picos de [muestras] en [puntos] trozos, de 0 a 1 (1 = el pico más alto de la canción).
List<double> picos(List<double> muestras, int puntos) {
  if (muestras.isEmpty || puntos <= 0) return const [];
  final salida = List<double>.filled(puntos, 0);
  final paso = muestras.length / puntos;
  var tope = 0.0;
  for (var k = 0; k < puntos; k++) {
    final i0 = (k * paso).floor(), i1 = max(i0 + 1, ((k + 1) * paso).floor()).clamp(0, muestras.length);
    var m = 0.0;
    for (var i = i0; i < i1; i++) {
      final v = muestras[i].abs();
      if (v > m) m = v;
    }
    salida[k] = m;
    if (m > tope) tope = m;
  }
  if (tope <= 0) return salida;
  return [for (final v in salida) v / tope];
}

// ============================================================ pulso: cuenta previa y metrónomo

double intervaloS(double bpm, [double velocidad = 1.0]) => 60.0 / bpm / max(0.05, velocidad);

double siguienteTiempo(double t, double bpm, double fase) {
  final p = 60.0 / bpm;
  return fase + ((t - fase) / p - 1e-9).ceil() * p;
}

double tiempoAnterior(double t, double bpm, double fase) {
  final p = 60.0 / bpm;
  return fase + ((t - fase) / p + 1e-9).floor() * p;
}

List<double> tiemposEntre(double desde, double hasta, double bpm, double fase) {
  final p = 60.0 / bpm;
  final salida = <double>[];
  for (var t = siguienteTiempo(desde, bpm, fase); t < hasta - 1e-9; t += p) {
    salida.add(double.parse(t.toStringAsFixed(6)));
  }
  return salida;
}

bool esPrimeroDelCompas(double t, double bpm, double uno, [int compas = 4]) {
  final n = ((t - uno) / (60.0 / bpm)).round();
  return n % compas == 0;
}

List<double> cuentaPrevia(double bpm, [double velocidad = 1.0, int tiempos = 4]) {
  if (bpm <= 0) return const [];
  final i = intervaloS(bpm, velocidad);
  return [for (var k = 0; k < tiempos; k++) double.parse((k * i).toStringAsFixed(6))];
}
