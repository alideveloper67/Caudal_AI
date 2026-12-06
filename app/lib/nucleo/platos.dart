// Platos (el DJ a mano del teléfono): la lógica pura, sin pantallas ni motores. La usan la mesa en vivo
// (`platos_control.dart`) y el renderizador del set grabado (`set_grabado.dart`), así que lo que suena en
// vivo y lo que se escribe en el archivo salen de LAS MISMAS cuentas: rejilla de pulsos, SYNC (tempo y
// fase), bucles por pulsos, CUE al estilo de un CDJ, curvas del crossfader, ecualizador de 3 bandas y
// filtro hechos solo con `equalizer` (lo único que trae el libmpv del teléfono) y el volumen cúbico de mpv.

import 'dart:math';

import 'ritmo.dart';

// ============================================================ rejilla de pulsos

/// La rejilla de pulsos de una canción, como la usan los platos: el pulso i (con decimales: 2.5 es el
/// medio entre el 2 y el 3) cae en un segundo de la canción y al revés. Sale del análisis v3
/// (`rejilla` = [[t0, periodo, n], …], varios tramos si el tempo deriva); sin rejilla pero con tempo y
/// primer tiempo fuerte, un solo tramo desde `uno`. Fuera de los tramos se sigue con el periodo del
/// tramo más cercano.
class RejillaPlato {
  RejillaPlato(List<TramoRejilla> tramos, {this.uno = 0, this.frases = const []})
      : tramos = [...tramos]..sort((a, b) => a.inicio.compareTo(b.inicio)) {
    var suma = 0;
    for (final t in this.tramos) {
      _antes.add(suma);
      suma += t.n;
    }
  }

  /// Sin pulso (no se puede SYNC ni bucle por pulsos).
  RejillaPlato.vacia() : this(const []);

  /// La rejilla del análisis guardado de la canción (vacía si no hay pulso o el tempo no tiene fase).
  factory RejillaPlato.de(AnalisisRitmo? a, {double duracion = 0}) {
    if (a == null || !a.valido) return RejillaPlato.vacia();
    if (a.rejilla.isNotEmpty) return RejillaPlato(a.rejilla, uno: a.uno, frases: a.frases);
    if (a.sinFase) return RejillaPlato.vacia();
    final p = 60 / a.bpm;
    final fin = max(duracion, a.inicioAnalizado + a.duracionAnalizada);
    final t0 = a.uno - (a.uno / p).floor() * p;
    final n = max(1, ((max(fin, 600.0) - t0) / p).ceil() + 1);
    return RejillaPlato([TramoRejilla(t0, p, n)], uno: a.uno, frases: a.frases);
  }

  final List<TramoRejilla> tramos;
  final double uno;
  final List<double> frases;
  final List<int> _antes = [];

  bool get valida => tramos.isNotEmpty;

  int _tramoDeTiempo(double t) {
    var k = 0;
    for (var i = 0; i < tramos.length; i++) {
      if (t >= tramos[i].inicio) k = i;
    }
    return k;
  }

  int _tramoDePulso(double i) {
    var k = 0;
    for (var j = 0; j < tramos.length; j++) {
      if (i >= _antes[j]) k = j;
    }
    return k;
  }

  /// Segundos entre dos pulsos cerca de [t] (0 sin rejilla).
  double periodoEn(double t) => valida ? tramos[_tramoDeTiempo(t)].periodo : 0;

  /// El tempo (BPM) de la canción cerca de [t] (0 sin rejilla).
  double bpmEn(double t) => valida ? 60 / periodoEn(t) : 0;

  /// El pulso (con decimales) que suena en el segundo [t] de la canción.
  double pulsoEn(double t) {
    if (!valida) return 0;
    final k = _tramoDeTiempo(t);
    final tr = tramos[k];
    return _antes[k] + (t - tr.inicio) / tr.periodo;
  }

  /// El segundo de la canción en el que cae el pulso [i] (con decimales).
  double tiempoDePulso(double i) {
    if (!valida) return 0;
    final k = _tramoDePulso(i);
    final tr = tramos[k];
    return tr.inicio + (i - _antes[k]) * tr.periodo;
  }

  /// El pulso entero más cercano a [t], en segundos (cuantizar).
  double cuantizar(double t) => valida ? tiempoDePulso(pulsoEn(t).roundToDouble()) : t;

  /// El número del pulso en que cae `uno` (el primer tiempo fuerte): marca dónde empiezan los compases.
  int get pulsoUno => valida ? pulsoEn(uno).round() : 0;

  /// ¿Es el pulso [i] el primero de un compás de 4?
  bool esInicioDeCompas(int i) => (i - pulsoUno) % 4 == 0;

  /// Los pulsos enteros entre [desde] y [hasta] (segundos): (número, segundo).
  Iterable<(int, double)> pulsosEntre(double desde, double hasta) sync* {
    if (!valida || hasta <= desde) return;
    var i = pulsoEn(desde).ceil();
    while (true) {
      final t = tiempoDePulso(i.toDouble());
      if (t > hasta) break;
      yield (i, t);
      i++;
    }
  }
}

// ============================================================ SYNC: tempo y fase

/// Con qué factor (0,5, 1 o 2) se cuentan los pulsos del que sigue para que su tempo quede cerca del
/// maestro: una de 64 BPM sigue a una de 128 contando cada pulso como dos (2).
double multiploSync(double bpmMaestro, double bpmSigue) {
  if (bpmMaestro <= 0 || bpmSigue <= 0) return 1;
  var mejor = 1.0, menor = double.infinity;
  for (final m in const [1.0, 0.5, 2.0]) {
    final d = (bpmMaestro / (bpmSigue * m) - 1).abs();
    if (d < menor - 1e-9) {
      menor = d;
      mejor = m;
    }
  }
  return mejor;
}

/// La velocidad que necesita el que sigue (BPM base [bpmSigue]) para sonar al tempo que SE OYE del maestro
/// ([bpmMaestroOido] = su BPM por su velocidad). Null si haría falta más de [maximo] (±16 %).
double? velocidadSync(double bpmMaestroOido, double bpmSigue, {double maximo = 0.16}) {
  if (bpmMaestroOido <= 0 || bpmSigue <= 0) return null;
  final m = multiploSync(bpmMaestroOido, bpmSigue);
  final v = bpmMaestroOido / (bpmSigue * m);
  return (v - 1).abs() <= maximo + 1e-9 ? v : null;
}

/// Lleva una diferencia de fase (en pulsos) al tramo [-0,5, 0,5).
double envolverFase(double d) {
  final x = d - d.floorToDouble();
  return x >= 0.5 ? x - 1 : x;
}

/// Cuánto va adelantado (+) o atrasado (−) el que sigue respecto del maestro, en pulsos del maestro
/// (−0,5 a 0,5). [m] es el [multiploSync].
double desfasePulsos(double pulsoMaestro, double pulsoSigue, double m) => envolverFase(pulsoSigue * m - pulsoMaestro);

/// El salto (segundos de SU canción) que alinea al que sigue con el maestro: negativo si va adelantado.
/// Usa el periodo de la canción que sigue en ese punto ([periodoSigue]).
double correccionFase(double desfase, double periodoSigue, double m) => -desfase * periodoSigue / m;

/// Error de fase en milisegundos de tiempo real (lo que se oye), con el periodo y la velocidad del maestro.
double errorFaseMs(double desfase, double periodoMaestro, double velocidadMaestro) =>
    velocidadMaestro <= 0 ? 0 : desfase * periodoMaestro / velocidadMaestro * 1000;

/// Posición de la canción que sigue para entrar EN FASE con el maestro: el punto más cercano a [pos] cuyo
/// pulso coincide con el del maestro. Sin rejilla devuelve [pos].
double posicionEnFase(RejillaPlato sigue, double pos, double pulsoMaestro, double m) {
  if (!sigue.valida || m <= 0) return pos;
  final d = desfasePulsos(pulsoMaestro, sigue.pulsoEn(pos), m);
  return max(0.0, pos + correccionFase(d, sigue.periodoEn(pos), m));
}

/// Cómo corregir la deriva de fase que se mide en vivo (dos motores nunca van exactos):
/// * por debajo de [umbralMs]: nada (lo que mide mpv ya tiene ese ruido);
/// * hasta [maxSuaveMs]: acelerar o frenar un poco durante [segundos] (no se oye: menos de 1 %);
/// * más: un salto ([salto] en segundos de la canción).
class CorreccionDeriva {
  const CorreccionDeriva({this.factor = 1, this.segundos = 0, this.salto = 0});
  final double factor;
  final double segundos;
  final double salto;
  bool get nada => factor == 1 && salto == 0;

  static const umbralMs = 12.0;
  static const maxSuaveMs = 70.0;
  static const ajusteMax = 0.008;

  /// [errorMs] del [errorFaseMs] (positivo: el que sigue va adelantado); [correccion] el salto equivalente
  /// en segundos de su canción ([correccionFase]).
  static CorreccionDeriva para(double errorMs, double correccion) {
    final e = errorMs.abs();
    if (e < umbralMs) return const CorreccionDeriva();
    if (e > maxSuaveMs) return CorreccionDeriva(salto: correccion);
    // recuperar el error en ~1 s sin pasar del 0,8 % de velocidad
    final segundos = max(e / 1000 / ajusteMax, 1.0);
    final ajuste = e / 1000 / segundos;
    return CorreccionDeriva(factor: errorMs > 0 ? 1 - ajuste : 1 + ajuste, segundos: segundos);
  }
}

// ============================================================ bucles

/// Tamaños de bucle (pulsos) que se ofrecen: 1, 2, 4, 8 y 16.
const pulsosBucle = [1, 2, 4, 8, 16];

int bucleMitad(int n) => max(pulsosBucle.first, n ~/ 2);
int bucleDoble(int n) => min(pulsosBucle.last, n * 2);

/// Un bucle de [pulsos] pulsos que empieza en el pulso más cercano a [pos] (cuantizado). Null sin rejilla.
(double, double)? bucleDesde(RejillaPlato r, double pos, double pulsos) {
  if (!r.valida || pulsos <= 0) return null;
  final i = r.pulsoEn(pos).roundToDouble();
  return (r.tiempoDePulso(i), r.tiempoDePulso(i + pulsos));
}

/// Un bucle corto («Repetir»): empieza en el último medio pulso que ya sonó, para que se repita al momento.
(double, double)? bucleRepetir(RejillaPlato r, double pos, double pulsos) {
  if (!r.valida || pulsos <= 0) return null;
  final i = (r.pulsoEn(pos) / pulsos).floorToDouble() * pulsos;
  return (r.tiempoDePulso(i), r.tiempoDePulso(i + pulsos));
}

/// El mismo bucle con otro largo (mitad o doble), sin mover el inicio.
(double, double)? bucleConLargo(RejillaPlato r, double a, double pulsos) {
  if (!r.valida || pulsos <= 0) return null;
  final i = r.pulsoEn(a);
  return (a, r.tiempoDePulso(i + pulsos));
}

/// Dónde está la canción tras avanzar desde [pos] durante [segundos] de canción con el bucle [a, b]
/// puesto (mpv salta a A al llegar a B, igual que aquí). Sin bucle: [pos] + [segundos].
double avanzarConBucle(double pos, double segundos, double? a, double? b) {
  final fin = pos + segundos;
  if (a == null || b == null || b - a <= 1e-6 || pos >= b || fin < b) return fin;
  final largo = b - a;
  return a + (fin - b) % largo;
}

// ============================================================ CUE (como un CDJ)

enum AccionCue {
  /// sonando: vuelve al punto CUE y se pausa
  volverYPausar,

  /// en pausa fuera del CUE: el CUE pasa a estar aquí
  fijarAqui,

  /// en pausa sobre el CUE: suena mientras se mantiene y al soltar vuelve
  previa,
}

/// Lo que hace el botón CUE al pulsarlo.
AccionCue alPulsarCue({required bool sonando, required double pos, required double cue}) {
  if (sonando) return AccionCue.volverYPausar;
  if ((pos - cue).abs() > 0.03) return AccionCue.fijarAqui;
  return AccionCue.previa;
}

/// Puntos rápidos (hot cues) por plato: los 8 pads del formato compartido «puntos_dj» (`puntos_dj.dart`).
const cuantosCues = 8;

/// El color de cada pad (ARGB) si el usuario no eligió otro: los de siempre de los equipos de DJ
/// (rojo, naranja, amarillo, verde, turquesa, azul, violeta y rosa). El mismo orden en la PC.
const coloresPuntos = [
  0xFFFF4D5E, 0xFFFF8A2B, 0xFFFFD02B, 0xFF3DDC84,
  0xFF2BD9D9, 0xFF4D8BFF, 0xFFA36BFF, 0xFFFF5FC8,
];

/// Los colores entre los que se puede elegir para un pad (los mismos 8).
const paletaPuntos = coloresPuntos;

/// El salto de un punto rápido. Cuantizado (SYNC encendido o «Q»), mientras suena cae en el mismo
/// punto del pulso en que va la canción: la mezcla no se descuadra y no hay que esperar al siguiente
/// golpe. Sin cuantizar (o en pausa, o sin rejilla) va justo al punto guardado.
double destinoPunto(RejillaPlato r, {required double pos, required double punto, required bool cuantizado,
    required bool sonando}) {
  if (!cuantizado || !sonando || !r.valida) return punto;
  final fase = r.pulsoEn(pos);
  return r.tiempoDePulso(r.pulsoEn(punto).roundToDouble() + (fase - fase.floorToDouble()));
}

/// Segundos (de reloj) hasta el siguiente pulso de la rejilla [r] si la canción va por [pos] a
/// [velocidad]. 0 si cae ahora mismo (menos de [margen] s) o si no hay rejilla. Lo usa el sampler
/// para sonar «al compás».
double hastaSiguientePulso(RejillaPlato r, double pos, double velocidad, {double fraccion = 1, double margen = 0.025}) {
  if (!r.valida || velocidad <= 0 || fraccion <= 0) return 0;
  final p = r.pulsoEn(pos) / fraccion;
  final resto = (p.ceilToDouble() - p) * fraccion;
  final s = resto * r.periodoEn(pos) / velocidad;
  return s < margen ? 0 : s;
}

// ============================================================ volumen: canal, crossfader y mpv

enum CurvaCruce {
  /// potencia constante: el volumen total no baja en el medio (para mezclar largo)
  suave('Suave'),

  /// las dos a tope en el medio y bajan en los extremos (mezcla sin hueco)
  mezcla('Mezcla'),

  /// corte casi en seco en las puntas (scratch, cortes rápidos)
  corte('Corte');

  const CurvaCruce(this.nombre);
  final String nombre;
}

/// Ganancia lineal (0–1) de cada plato con el crossfader en [x]: −1 todo A, 0 medio, 1 todo B.
(double, double) gananciasCruce(double x, CurvaCruce curva) {
  x = x.clamp(-1.0, 1.0);
  switch (curva) {
    case CurvaCruce.suave:
      final u = (x + 1) / 2;
      return (cos(u * pi / 2), sin(u * pi / 2));
    case CurvaCruce.mezcla:
      return (min(1.0, 1 - x), min(1.0, 1 + x));
    case CurvaCruce.corte:
      double lado(double y) => y <= 0.9 ? 1.0 : max(0.0, (1 - y) / 0.1);
      return (lado(x), lado(-x));
  }
}

/// Margen fijo de cada canal (−2,5 dB) para que dos canciones a tope no saturen la salida.
const margenCanal = 0.75;

/// Ganancia lineal del fader de canal [v] (0–1): curva cuadrática (a media altura, −6 dB).
double gananciaCanal(double v) {
  v = v.clamp(0.0, 1.0);
  return v * v;
}

/// El volumen de mpv (0–100) para una ganancia lineal [g]: el volumen de mpv es cúbico ((v/100)³).
double volumenMpv(double g) => g <= 0 ? 0 : 100 * pow(g, 1 / 3).toDouble();

/// La ganancia lineal que da un volumen de mpv (lo contrario de [volumenMpv]).
double gananciaDeVolumenMpv(double v) => v <= 0 ? 0 : pow(v / 100, 3).toDouble();

// ============================================================ ecualizador y filtro (solo `equalizer`)

/// Las bandas del ecualizador de 3 bandas: dos `equalizer` de pico por banda (nombre, Hz, ancho en
/// octavas, banda). Con la perilla al mínimo (−26 dB cada uno) quitan ≥ 20 dB de su banda y dejan
/// las otras casi intactas (medido en las pruebas con el ffmpeg real).
const bandasEqPlato = [
  ('g1', 45, 1.8, 'graves'),
  ('g2', 110, 1.6, 'graves'),
  ('m1', 500, 1.8, 'medios'),
  ('m2', 1600, 1.8, 'medios'),
  ('a1', 5000, 1.8, 'agudos'),
  ('a2', 12000, 1.8, 'agudos'),
];

/// El banco del filtro (paso bajo a la izquierda, paso alto a la derecha): el teléfono no tiene
/// `lowpass`/`highpass`, así que el corte se imita bajando los picos que quedan del otro lado.
const bandasFiltroPlato = [
  ('f1', 40, 1.5),
  ('f2', 90, 1.5),
  ('f3', 200, 1.5),
  ('f4', 450, 1.5),
  ('f5', 1000, 1.5),
  ('f6', 2200, 1.5),
  ('f7', 4800, 1.5),
  ('f8', 10000, 1.5),
  ('f9', 16000, 1.2),
];

/// dB de una perilla del ecualizador (−1 a 1): +6 dB arriba, −26 dB (corte) abajo, curva suave.
double dbPerilla(double k) {
  k = k.clamp(-1.0, 1.0);
  return k >= 0 ? 6 * k : -26 * pow(-k, 1.5).toDouble();
}

/// Frecuencia de corte del filtro con la perilla en [k]: −1 paso bajo a 150 Hz, 1 paso alto a 3 kHz.
double corteFiltroHz(double k) {
  k = k.clamp(-1.0, 1.0);
  if (k < 0) return 20000 * pow(150 / 20000, -k).toDouble();
  if (k > 0) return 20 * pow(3000 / 20, k).toDouble();
  return 0;
}

/// dB de cada pico del filtro con la perilla en [k] (0 = apagado).
Map<String, double> dbFiltro(double k) {
  k = k.clamp(-1.0, 1.0);
  final salida = {for (final b in bandasFiltroPlato) b.$1: 0.0};
  if (k.abs() < 0.02) return salida;
  final fc = corteFiltroHz(k);
  for (final (n, f, _) in bandasFiltroPlato) {
    final d = k < 0 ? log(f / fc) / ln2 : log(fc / f) / ln2;
    salida[n] = -24 * ((d + 0.5) / 1.5).clamp(0.0, 1.0);
  }
  return salida;
}

/// Las perillas del ecualizador y el filtro de un plato (−1 a 1; 0 = plano).
class EqPlato {
  const EqPlato({this.graves = 0, this.medios = 0, this.agudos = 0, this.filtro = 0});
  final double graves, medios, agudos, filtro;

  EqPlato con({double? graves, double? medios, double? agudos, double? filtro}) => EqPlato(
      graves: graves ?? this.graves, medios: medios ?? this.medios, agudos: agudos ?? this.agudos,
      filtro: filtro ?? this.filtro);

  bool get plano => graves == 0 && medios == 0 && agudos == 0 && filtro.abs() < 0.02;

  double perilla(String banda) => switch (banda) {
        'graves' => graves,
        'medios' => medios,
        'agudos' => agudos,
        _ => filtro,
      };

  EqPlato conPerilla(String banda, double v) => switch (banda) {
        'graves' => con(graves: v),
        'medios' => con(medios: v),
        'agudos' => con(agudos: v),
        _ => con(filtro: v),
      };

  /// dB de cada `equalizer` (por nombre, sin la letra del plato).
  Map<String, double> db() => {
        for (final (n, _, _, banda) in bandasEqPlato) n: dbPerilla(perilla(banda)),
        ...dbFiltro(filtro),
      };

  Map<String, double> aJson() => {'graves': graves, 'medios': medios, 'agudos': agudos, 'filtro': filtro};

  static EqPlato deJson(Map d) {
    double n(Object? v) => v is num ? v.toDouble().clamp(-1.0, 1.0) : 0.0;
    return EqPlato(graves: n(d['graves']), medios: n(d['medios']), agudos: n(d['agudos']), filtro: n(d['filtro']));
  }
}

String _g(double db) => db.toStringAsFixed(2);

/// Las piezas `equalizer@<plato><banda>=…` del plato [plato] ('a' o 'b') con las ganancias de [eq]. Son las
/// mismas en vivo (libmpv) y en el render (ffmpeg), con el mismo nombre: así `af-command` y `asendcmd`
/// apuntan al mismo filtro.
List<String> piezasEqPlato(String plato, EqPlato eq) {
  final db = eq.db();
  return [
    for (final (n, f, w, _) in bandasEqPlato) 'equalizer@$plato$n=f=$f:t=o:w=$w:g=${_g(db[n]!)}',
    for (final (n, f, w) in bandasFiltroPlato) 'equalizer@$plato$n=f=$f:t=o:w=$w:g=${_g(db[n]!)}',
  ];
}

/// Etiqueta del filtro de mpv de un plato (para `af-command`).
String etiquetaPlato(String plato) => 'plato$plato';

/// La cadena `af` de mpv de un plato.
String cadenaPlato(String plato, EqPlato eq) => '@${etiquetaPlato(plato)}:lavfi=[${piezasEqPlato(plato, eq).join(',')}]';

/// Las órdenes (comando, valor, filtro) para pasar del ecualizador [antes] a [despues] sin rehacer la cadena:
/// solo los picos que cambian. Sirven para `af-command` (vivo) y `asendcmd` (render).
List<(String, String, String)> ordenesEqPlato(String plato, EqPlato antes, EqPlato despues) {
  final a = antes.db(), d = despues.db();
  return [
    for (final e in d.entries)
      if ((e.value - (a[e.key] ?? 0)).abs() > 0.005) ('g', _g(e.value), 'equalizer@$plato${e.key}'),
  ];
}

// ============================================================ FX

/// Los efectos que de verdad funcionan en el teléfono (con su libmpv):
/// * `corte` (beat cut): el volumen se abre y se cierra en cada ¼ de pulso, pegado a la rejilla;
/// * `barrido`: el filtro baja solo hasta un paso bajo y vuelve (con los `equalizer`);
/// * `freno`: la velocidad cae a cero en un pulso, como un tocadiscos al pararlo;
/// * `repetir`: repite el último ½ pulso mientras se mantiene y al soltar sigue donde iría (slip).
/// El eco y el giro hacia atrás necesitan filtros (`aecho`) o reproducir al revés: solo en la PC.
enum FxPlato {
  corte('Corte'),
  barrido('Barrido'),
  freno('Freno'),
  repetir('Repetir');

  const FxPlato(this.nombre);
  final String nombre;
}

/// Fracción de pulso de cada paso del corte.
const pulsoCorte = 0.25;

/// Fracción de pulso que repite «Repetir».
const pulsoRepetir = 0.5;

/// ¿Está abierto el corte en el pulso [pulso]? (la primera mitad de cada paso suena, la otra no)
bool corteAbierto(double pulso, {double paso = pulsoCorte}) {
  final x = pulso / paso;
  return x - x.floorToDouble() < 0.5;
}

/// Los cambios del corte (pulso, abierto) entre los pulsos [desde] y [hasta].
List<(double, bool)> cambiosCorte(double desde, double hasta, {double paso = pulsoCorte}) {
  final salida = <(double, bool)>[];
  var k = (desde / (paso / 2)).ceil();
  while (k * paso / 2 <= hasta) {
    salida.add((k * paso / 2, k.isEven));
    k++;
  }
  return salida;
}

/// Las velocidades del freno: de [desde] a casi cero en [segundos] con pasos de [paso] s (curva de un
/// plato que se para: rápida al principio). La última es la mínima de mpv (0,01); después, pausa.
List<double> pasosFreno(double desde, double segundos, {double paso = 0.03}) {
  final n = max(2, (segundos / paso).round());
  return [for (var i = 1; i <= n; i++) max(0.01, desde * pow(1 - i / n, 1.6).toDouble())];
}

/// La perilla del filtro durante un barrido de [pulsos] pulsos, en el pulso [i] desde que empezó.
double filtroBarrido(double inicio, double i, {double pulsos = 4, double hasta = -0.85}) {
  final u = (i / pulsos).clamp(0.0, 1.0);
  return inicio + (hasta - inicio) * (1 - pow(1 - u, 2).toDouble());
}

// ============================================================ tempo (pitch)

/// Los rangos del pitch: ±8 % y ±16 %.
const rangosPitch = [0.08, 0.16];

/// El texto del pitch: «+2,4 %».
String textoPitch(double v) {
  final p = (v - 1) * 100;
  final s = p.abs() < 0.05 ? '0,0' : p.abs().toStringAsFixed(1).replaceAll('.', ',');
  return '${p > 0.05 ? '+' : p < -0.05 ? '−' : '±'}$s %';
}
