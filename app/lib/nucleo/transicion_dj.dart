// Transiciones de DJ de verdad en el teléfono: el PLAN (lógica pura, sin motores ni pantallas, probada aparte).
// Mismos conceptos y nombres que la PC (escritorio/descargador/transicion_dj.py):
//
// * Ancla: la que sale se mezcla desde un inicio de frase suyo (`salida_inicio`) y la que entra desde un inicio
//   de frase suyo; los «unos» de las dos caen a la vez y después cada pulso (fase amarrada con `rejilla` + `uno`).
// * Tempo: la que entra se acerca al de la que sale SIN cambiar el tono (velocidad de mpv con su corrección de
//   tono, `scaletempo`), como mucho un 8 %; tras el cambio vuelve poco a poco a su tempo. Si hace falta más del
//   8 %, no se estira: corte limpio en el uno.
// * Automatización continua con lo que trae el libmpv del teléfono (`equalizer`, cambiado al momento con
//   `af-command`, sin rehacer la cadena): cambio de graves (unos `equalizer` apilados entre 45 y 105 Hz), barrido
//   de la que sale (le quita graves y medios graves) y la que entra con los agudos cerrados (otros `equalizer`
//   entre 5 y 14 kHz). Volumen de potencia constante por motor (cos/sen), con un pequeño margen en el centro para
//   que la suma no sature.
// * Estilo por pareja: mezcla larga con cambio de graves, filtro (tonalidades que chocan), corte (tempos lejanos)
//   o fundido (sin análisis, o un motor sin filtros).
//
// El reproductor (reproduccion/reproductor.dart) lo ejecuta: arranca la que entra callada [adelantoEntrada] s
// antes de la ventana, la amarra con [CorrectorFase] y aplica [PlanTransicion.punto] unas 30 veces por segundo.

import 'dart:math';

import 'armonia.dart' as armonia;
import 'mezcla_dj.dart' show TipoTransicion;
import 'ritmo.dart';

/// Lo más que se estira el tempo de la que entra (8 %).
const double maxEstiramiento = 0.08;

/// Segundos que la que entra suena callada antes de la ventana: tiempo para amarrar la fase sin que se oiga.
const double adelantoEntrada = 1.5;

/// dB del grave quitado en el cambio de graves (lo que cae a ~60 Hz con las tres bandas juntas es más).
const double dbGravesFuera = -26;

/// dB del barrido de filtro (graves y medios graves de la que sale; agudos de la que entra).
const double dbCorteFiltro = -24;

/// Lo que se le deja de margen a la suma en el centro del cruce (dB).
const double margenCruceDb = 1.5;

const int tiemposPorCompas = 4;

/// Compases de una mezcla larga, normal y corta.
const int compasesLargos = 16, compasesMezcla = 8, compasesCortos = 4;

/// Si la siguiente es así de más tranquila (energía 0 a 1), la que suena se cierra con filtro en 8 compases:
/// la bajada no suena a golpe (un cambio de graves la delata). Igual que `CAIDA_ENERGIA` de la PC.
const double caidaEnergiaDj = 0.35;

/// Un salto de energía así (hacia arriba o abajo) no deja mezclar 16 compases: como mucho 8.
const double saltoEnergiaDj = 0.35;

double _energiaDj(AnalisisRitmo a) => a.energia.clamp(0.0, 1.0);

/// Etiqueta de la cadena de filtros del DJ (la orden es `af-command dj g <dB> equalizer@djg1`).
const String etiquetaDj = 'dj';

/// El estirador de tiempo de la que entra (sin cambiar el tono). El `scaletempo2` que mpv pone solo busca en 30 ms
/// y corre los golpes hasta ~22 ms (de media ~12 ms, hacia el lado del estirón); con 20 ms se quedan en ~11 ms
/// como mucho y ±3 ms de media, con la misma calidad (distorsión −55 dB). Medido con el libmpv de la PC
/// (herramientas/medir_transicion_dj.py). Con menos de 20 ms deja de estirar y solo remuestrea (cambia el tono).
const String estiradorDj = 'scaletempo2=search-interval=20:window-size=20';

// ============================================================ rejilla de pulsos

/// La rejilla de pulsos de una canción, numerada de corrido (el pulso k cae en [tiempo]`(k)`). Entre tramos, y
/// antes y después de la rejilla, se sigue con el periodo más cercano.
class RejillaDj {
  RejillaDj._(this._t0, this._p, this._n, this._k0, this.kUno);

  final List<double> _t0, _p;
  final List<int> _n, _k0;

  /// Índice del pulso que es un «uno» (inicio de compás).
  final int kUno;

  /// Null si la canción no tiene pulso fiable con fase (sin tempo, o tempo a mano sin saber dónde cae el compás).
  static RejillaDj? de(AnalisisRitmo? a) {
    if (a == null || !a.valido || a.sinFase) return null;
    var tramos = [for (final t in a.rejilla) if (t.periodo > 0 && t.n > 0) t]..sort((x, y) => x.inicio.compareTo(y.inicio));
    if (tramos.isEmpty) {
      final p = 60 / a.bpm;
      final t0 = a.primerTiempo - (a.primerTiempo / p).floor() * p;
      tramos = [TramoRejilla(t0, p, 100000)];
    }
    final t0 = <double>[], p = <double>[], n = <int>[], k0 = <int>[];
    var k = 0;
    for (final t in tramos) {
      // un tramo que empieza antes de que acabe el anterior: se recorta (la rejilla va siempre hacia delante)
      if (t0.isNotEmpty && t.inicio <= t0.last + (n.last - 1) * p.last + 1e-6) continue;
      t0.add(t.inicio);
      p.add(t.periodo);
      n.add(t.n);
      k0.add(k);
      k += t.n;
    }
    final r = RejillaDj._(t0, p, n, k0, 0);
    return RejillaDj._(t0, p, n, k0, r.indice(a.uno).round());
  }

  double _fin(int j) => _t0[j] + (_n[j] - 1) * _p[j];

  /// Índice (con decimales) del pulso en el segundo [t].
  double indice(double t) {
    if (t < _t0.first) return _k0.first + (t - _t0.first) / _p.first;
    for (var j = 0; j < _t0.length; j++) {
      if (t <= _fin(j)) return _k0[j] + (t - _t0[j]) / _p[j];
      if (j + 1 < _t0.length && t < _t0[j + 1]) {
        final a = (_k0[j] + _n[j] - 1).toDouble();
        return a + (t - _fin(j)) / (_t0[j + 1] - _fin(j));
      }
    }
    final j = _t0.length - 1;
    return _k0[j] + (t - _t0[j]) / _p[j];
  }

  /// Segundo en que cae el pulso [k] (con decimales).
  double tiempo(double k) {
    if (k < _k0.first) return _t0.first + (k - _k0.first) * _p.first;
    for (var j = 0; j < _t0.length; j++) {
      final ultimo = _k0[j] + _n[j] - 1;
      if (k <= ultimo) return _t0[j] + (k - _k0[j]) * _p[j];
      if (j + 1 < _t0.length && k < _k0[j + 1]) return _fin(j) + (k - ultimo) * (_t0[j + 1] - _fin(j));
    }
    final j = _t0.length - 1;
    return _t0[j] + (k - _k0[j]) * _p[j];
  }

  /// Segundos entre pulsos alrededor del segundo [t].
  double periodoEn(double t) {
    final k = indice(t);
    return tiempo(k + 0.5) - tiempo(k - 0.5);
  }

  /// ¿Es [k] el primer pulso de un compás?
  bool esUno(int k) => (k - kUno) % tiemposPorCompas == 0;

  /// El índice del «uno» más cercano al segundo [t] (o el siguiente / el anterior).
  int unoCercano(double t, {bool? haciaDelante}) {
    final c = (indice(t) - kUno) / tiemposPorCompas;
    final m = haciaDelante == null ? c.round() : (haciaDelante ? (c - 1e-9).ceil() : (c + 1e-9).floor());
    return kUno + m * tiemposPorCompas;
  }
}

// ============================================================ filtros (equalizer del teléfono)

/// Las bandas del DJ: (nombre, Hz, ancho Q). Todas `equalizer` (lo único del libmpv del teléfono).
const bandasDj = [
  ('djg1', 45, 1.2), ('djg2', 70, 1.2), ('djg3', 105, 1.2), // graves (cambio de graves)
  ('djm1', 200, 1.0), ('djm2', 400, 1.0), // medios graves (barrido de la que sale)
  ('dja1', 5000, 0.9), ('dja2', 9000, 0.9), ('dja3', 14000, 0.9), // agudos (la que entra, cerrada)
];

/// El estado de los filtros de un motor: dB (≤ 0) de graves, del barrido (graves + medios graves) y de agudos.
class FiltroDj {
  const FiltroDj({this.graves = 0, this.corte = 0, this.agudos = 0});

  final double graves, corte, agudos;

  static const neutro = FiltroDj();

  bool get esNeutro => graves == 0 && corte == 0 && agudos == 0;

  /// dB de cada banda de [bandasDj].
  Map<String, double> bandas() {
    final g = (graves + corte).clamp(-40.0, 0.0);
    return {
      'djg1': g, 'djg2': g, 'djg3': g,
      'djm1': corte * 0.8, 'djm2': corte * 0.5,
      'dja1': agudos * 0.6, 'dja2': agudos * 0.9, 'dja3': agudos,
    };
  }

  @override
  String toString() => 'FiltroDj(graves: ${graves.toStringAsFixed(1)}, corte: ${corte.toStringAsFixed(1)}, '
      'agudos: ${agudos.toStringAsFixed(1)})';
}

String _db(double v) {
  final s = v.toStringAsFixed(2);
  return s == '-0.00' ? '0.00' : s;
}

/// La cadena `af` del DJ para un motor (va detrás de los filtros de siempre). Se pone antes de abrir la canción
/// y después solo se cambia con [ordenesDj] (sin rehacer la cadena: sin cortes). [estirar]: con [estiradorDj]
/// (la que entra con el tempo igualado), que mpv usa para su velocidad en vez del suyo.
String cadenaDj([FiltroDj f = FiltroDj.neutro, bool estirar = false]) {
  final b = f.bandas();
  final eq = '@$etiquetaDj:lavfi=[${[
    for (final (n, hz, q) in bandasDj) 'equalizer@$n=f=$hz:t=q:w=$q:g=${_db(b[n]!)}',
  ].join(',')}]';
  return estirar ? '$eq,@${etiquetaDj}tempo:$estiradorDj' : eq;
}

/// Órdenes `af-command` (comando, valor, filtro) para pasar de [antes] a [despues]: solo las bandas que se
/// movieron al menos [paso] dB (y siempre la que llega a 0, para que quede neutra de verdad). Sin [antes], todas.
List<(String, String, String)> ordenesDj(FiltroDj? antes, FiltroDj despues, {double paso = 0.2}) =>
    _ordenes(antes?.bandas(), despues.bandas(), paso);

List<(String, String, String)> _ordenes(Map<String, double>? a, Map<String, double> d, double paso) => [
      for (final (n, _, _) in bandasDj)
        if (a == null || (d[n]! - a[n]!).abs() >= paso || (d[n] == 0 && a[n] != 0)) ('g', _db(d[n]!), 'equalizer@$n'),
    ];

/// Lo que de verdad se le mandó a los filtros de un motor, banda a banda: las órdenes se comparan con ESO (no con
/// el tic anterior), así un barrido lento que se mueve menos de [paso] por tic también llega, a saltitos de [paso].
class EnvioFiltroDj {
  EnvioFiltroDj([FiltroDj? puesto]) : _enviado = puesto?.bandas();

  Map<String, double>? _enviado;

  /// Lo que tiene puesto ahora el motor (null: no se sabe; la próxima vez se mandan todas las bandas).
  Map<String, double>? get enviado => _enviado == null ? null : Map.unmodifiable(_enviado!);

  /// Las órdenes para llegar a [f]; se dan por enviadas.
  List<(String, String, String)> ordenes(FiltroDj f, {double paso = 0.2}) {
    final d = f.bandas();
    final o = _ordenes(_enviado, d, paso);
    final e = _enviado ?? <String, double>{};
    for (final (_, v, filtro) in o) {
      e[filtro.substring('equalizer@'.length)] = double.parse(v);
    }
    _enviado = e;
    return o;
  }
}

/// El volumen que hay que darle al motor para que suene a [amplitud] (0..1) de lo normal. El volumen de mpv es
/// cúbico (amplitud = (volumen/100)³; medido con el libmpv de la PC); el de ExoPlayer, lineal.
double factorVolumenDj(double amplitud, {bool cubico = true}) {
  final a = amplitud.clamp(0.0, 1.0);
  return cubico ? pow(a, 1 / 3).toDouble() : a;
}

// ============================================================ un punto de la transición

/// Cómo suena cada canción en un momento del cambio: volúmenes (amplitud 0..1, potencia constante: sale² + entra²
/// = 1), el margen común (≤ 1) y los filtros de cada motor.
class PuntoDj {
  const PuntoDj({required this.volSale, required this.volEntra, this.margen = 1,
      this.sale = FiltroDj.neutro, this.entra = FiltroDj.neutro});

  final double volSale, volEntra, margen;
  final FiltroDj sale, entra;

  /// Amplitudes finales de cada motor (con el margen).
  double get ampSale => volSale * margen;
  double get ampEntra => volEntra * margen;
}

double _suave(double t) {
  final x = t.clamp(0.0, 1.0);
  return x * x * (3 - 2 * x);
}

// ============================================================ el plan

/// Cómo se pasa de una canción a la otra: dónde, cuánto dura, a qué velocidad entra la nueva y cómo suena
/// cada momento. Los segundos son de cada canción (no de reloj): el reproductor los mira en sus motores.
class PlanTransicion {
  PlanTransicion._({
    required this.tipo,
    required this.alineado,
    required this.ancla,
    required this.anclaEntra,
    required this.desde,
    required this.hasta,
    required this.compases,
    required this.multiplo,
    required this.razon,
    required this.regreso,
    required this.filtros,
    required this.motivo,
    this.estira = false,
    RejillaDj? sale,
    RejillaDj? entra,
  })  : _rs = sale,
        _re = entra,
        _kS0 = sale == null ? 0 : sale.indice(ancla),
        _kE0 = entra == null ? 0 : entra.indice(anclaEntra) {
    var a = desde - adelantoEntrada;
    var e = entradaEn(a);
    if (e < 0) {
      e = 0;
      a = saleEn(0);
    }
    arranqueSale = a;
    arranqueEntra = e;
  }

  /// El estilo: graves (mezcla larga con cambio de graves), filtro, corte o fundido.
  final TipoTransicion tipo;

  /// ¿Van amarradas al pulso? (false: fundido libre, sin análisis)
  final bool alineado;

  /// El «uno» de la que sale y el de la que entra que suenan a la vez (segundos de cada canción).
  final double ancla, anclaEntra;

  /// La ventana que se oye (segundos de la que sale): de [desde] a [hasta] los volúmenes y filtros van de un
  /// lado al otro.
  final double desde, hasta;

  /// Compases que dura el cambio (0 en el corte y el fundido libre).
  final int compases;

  /// Pulsos de la que entra por cada pulso de la que sale (0,5 | 1 | 2: tempos a la mitad o al doble).
  final double multiplo;

  /// Velocidad de la que entra respecto a su tempo al empezar el cambio (1 = no se estira).
  final double razon;

  /// Segundos (de reloj) en que la que entra vuelve a su tempo después del cambio.
  final double regreso;

  /// ¿Se usan los filtros (cambio de graves, barridos)? (no en ExoPlayer ni si un filtro falló)
  final bool filtros;

  /// ¿La que entra sigue el pulso de la que sale (tempo igualado)? Si no, va a su tempo y solo coinciden los unos
  /// del ancla (corte, iPhone sin `scaletempo`).
  final bool estira;

  /// Por qué se eligió este cambio, en palabras de la app (para el registro y la pantalla).
  final String motivo;

  final RejillaDj? _rs, _re;
  final double _kS0, _kE0;

  /// Cuándo (segundo de la que sale) arranca callada la que entra, y desde qué segundo suyo.
  late final double arranqueSale, arranqueEntra;

  double get duracion => hasta - desde;

  /// Segundo de la que entra que debe sonar cuando la que sale va por [s] (la fase amarrada).
  double entradaEn(double s) {
    final rs = _rs, re = _re;
    if (!estira || rs == null || re == null) return anclaEntra + (s - ancla) * razon;
    return re.tiempo(_kE0 + (rs.indice(s) - _kS0) * multiplo);
  }

  /// Al revés: segundo de la que sale cuando la que entra va por [e].
  double saleEn(double e) {
    final rs = _rs, re = _re;
    if (!estira || rs == null || re == null) return ancla + (e - anclaEntra) / razon;
    return rs.tiempo(_kS0 + (re.indice(e) - _kE0) / multiplo);
  }

  /// Velocidad (respecto a la suya) a la que debe ir la que entra cuando la que sale va por [s].
  double razonEn(double s) {
    if (!estira || _rs == null) return razon;
    const h = 0.05;
    final r = (entradaEn(s + h) - entradaEn(s - h)) / (2 * h);
    return r.clamp(1 - maxEstiramiento, 1 + maxEstiramiento);
  }

  /// 0 al empezar la ventana, 1 al acabar (sin acotar).
  double avance(double s) => duracion <= 0 ? (s >= hasta ? 1 : 0) : (s - desde) / duracion;

  /// Volúmenes y filtros en [avance] (se acota a 0..1).
  PuntoDj punto(double avance) {
    final a = avance.clamp(0.0, 1.0);
    final th = a * pi / 2;
    final vs = cos(th), ve = sin(th);
    final margen = min(1.0, pow(10, margenCruceDb / 20) / (vs + ve)).toDouble();
    if (!filtros) return PuntoDj(volSale: vs, volEntra: ve, margen: margen);
    switch (tipo) {
      case TipoTransicion.graves:
        // el cambio de graves cae en un uno a mitad del cambio y dura un pulso: nunca suenan dos graves
        final c = compases <= 1 ? 0.5 : (compases / 2).round() / compases;
        final w = 1 / (tiemposPorCompas * max(1, compases));
        // (termina justo antes del uno: el golpe de la nueva ya entra con todo su grave)
        final q = _suave((a - (c - 0.6 * w)) / (0.55 * w));
        return PuntoDj(volSale: vs, volEntra: ve, margen: margen,
            sale: FiltroDj(graves: dbGravesFuera * q), entra: FiltroDj(graves: dbGravesFuera * (1 - q)));
      case TipoTransicion.filtro:
      case TipoTransicion.eco:
        // la que sale pierde graves y medios graves; la que entra abre sus agudos y recibe los graves a mitad
        final barrido = _suave(a);
        final q = _suave((a - 0.45) / 0.15);
        return PuntoDj(volSale: vs, volEntra: ve, margen: margen,
            sale: FiltroDj(corte: dbCorteFiltro * barrido),
            entra: FiltroDj(agudos: dbCorteFiltro * (1 - barrido), graves: dbGravesFuera * (1 - q)));
      case TipoTransicion.corte:
      case TipoTransicion.fundido:
        return PuntoDj(volSale: vs, volEntra: ve, margen: margen);
    }
  }

  /// Velocidad de la que entra [segundos] después de acabar el cambio: vuelve de [razonFinal] a 1 sin saltos.
  double razonTras(double segundos) {
    final r0 = razonFinal;
    if (r0 == 1 || regreso <= 0) return 1;
    final u = (segundos / regreso).clamp(0.0, 1.0);
    return r0 + (1 - r0) * (1 - cos(pi * u)) / 2;
  }

  /// Velocidad de la que entra al acabar el cambio.
  double get razonFinal => razonEn(hasta);

  Map<String, Object> aJson() => {
        'tipo': tipo.name, 'alineado': alineado, 'ancla': ancla, 'ancla_entra': anclaEntra, 'desde': desde,
        'hasta': hasta, 'compases': compases, 'multiplo': multiplo, 'razon': razon, 'regreso': regreso,
        'filtros': filtros, 'estira': estira, 'arranque_sale': arranqueSale, 'arranque_entra': arranqueEntra, 'motivo': motivo,
      };

  @override
  String toString() => 'PlanTransicion(${tipo.name}, $compases compases, ancla ${ancla.toStringAsFixed(3)} → '
      '${anclaEntra.toStringAsFixed(3)}, ×${razon.toStringAsFixed(4)}: $motivo)';
}

/// Pulsos de la que entra por pulso de la que sale (0,5 | 1 | 2) y la velocidad que hace falta, o null si
/// alguno no tiene tempo.
(double, double)? tempoRelativo(double bpmSale, double bpmEntra) {
  if (bpmSale < 40 || bpmEntra < 40) return null;
  var mejor = (1.0, bpmSale / bpmEntra);
  for (final m in const [0.5, 2.0]) {
    final r = m * bpmSale / bpmEntra;
    if ((r - 1).abs() < (mejor.$2 - 1).abs()) mejor = (m, r);
  }
  return mejor;
}

/// El estilo que le va a una pareja según su tempo y su tonalidad (lo usa [planificarTransicion]).
/// [puedeEstirar]: hay `scaletempo` (no en iPhone). [puedeFiltrar]: hay `equalizer` con `af-command`.
TipoTransicion estiloTransicion(AnalisisRitmo? sale, AnalisisRitmo? entra,
    {bool puedeEstirar = true, bool puedeFiltrar = true}) {
  final rs = RejillaDj.de(sale), re = RejillaDj.de(entra);
  if (rs == null || re == null) return TipoTransicion.fundido;
  final t = tempoRelativo(sale!.bpm, entra!.bpm)!;
  final dif = (t.$2 - 1).abs();
  // sin estirar, solo se mezcla largo si la fase apenas se corre (≤ 20 ms en 4 compases)
  final mezclable = puedeEstirar ? dif <= maxEstiramiento : dif * 16 * 60 / sale.bpm <= 0.02;
  if (!mezclable) return TipoTransicion.corte;
  if (!puedeFiltrar) return TipoTransicion.fundido;
  final tono = armonia.compatibilidadTono(sale.camelot, sale.tonoConf, entra.camelot, entra.tonoConf);
  if (tono.relacion == 'choca' && tono.peso > 0.3) return TipoTransicion.filtro;
  if (_energiaDj(sale) - _energiaDj(entra) > caidaEnergiaDj) return TipoTransicion.filtro;
  return TipoTransicion.graves;
}

int _potenciaDe2(double compases) {
  const opciones = [1, 2, 4, 8, 16, 32];
  var mejor = opciones.first;
  for (final o in opciones) {
    if ((log(o) - log(max(0.5, compases))).abs() < (log(mejor) - log(max(0.5, compases))).abs()) mejor = o;
  }
  return mejor;
}

/// Planea el paso de [sale] a [entra].
///
/// * [duracionSale] / [duracionEntra]: segundos de cada canción (si el análisis no trae el fin de la música).
/// * [desde]: el primer segundo de la que sale en que se puede empezar (lo que suena ahora + lo que tarda en
///   cargar la otra). Nunca se planea antes.
/// * [puedeEstirar], [puedeFiltrar]: lo que tiene el motor de este teléfono.
/// * [tipo], [segundos], [salida], [entrada]: lo que pidió la persona en la mesa del Mezclador (si no, se elige).
/// * [compasesPlantilla]: los compases exactos que pide una plantilla («Filtro lento»: 16); manda sobre [segundos].
/// * [fundidoBase]: lo que dura el fundido cuando no hay análisis.
PlanTransicion planificarTransicion({
  required AnalisisRitmo? sale,
  required AnalisisRitmo? entra,
  required double duracionSale,
  double duracionEntra = 0,
  double desde = 0,
  bool puedeEstirar = true,
  bool puedeFiltrar = true,
  TipoTransicion? tipo,
  double? segundos,
  double? salida,
  double? entrada,
  int? compasesPlantilla,
  double fundidoBase = 8,
}) {
  final rs = RejillaDj.de(sale), re = RejillaDj.de(entra);
  var finS = duracionSale;
  if (sale != null && sale.finMusica > 0 && (duracionSale <= 0 || sale.finMusica <= duracionSale + 0.5)) {
    finS = sale.finMusica;
  }
  final inicioE = entra != null && entra.inicioMusica > 0 ? entra.inicioMusica : 0.0;

  PlanTransicion libre(String motivo) {
    final largo = max(1.0, segundos ?? fundidoBase);
    var ini = salida ?? finS - largo;
    ini = max(ini, desde);
    final fin = max(ini + 0.5, min(finS, ini + largo));
    return PlanTransicion._(
      tipo: TipoTransicion.fundido, alineado: false, ancla: ini, anclaEntra: max(0, entrada ?? inicioE),
      desde: ini, hasta: fin, compases: 0, multiplo: 1, razon: 1, regreso: 0, filtros: false, motivo: motivo,
    );
  }

  if (rs == null || re == null) {
    return libre(rs == null && re == null
        ? 'Sin análisis de ritmo: fundido suave.'
        : 'Falta el análisis de ${rs == null ? 'la que suena' : 'la siguiente'}: fundido suave.');
  }
  final s = sale!, e = entra!;
  final (multiplo, razonTempo) = tempoRelativo(s.bpm, e.bpm)!;
  final dif = (razonTempo - 1).abs();
  final auto = estiloTransicion(s, e, puedeEstirar: puedeEstirar, puedeFiltrar: puedeFiltrar);
  var estilo = tipo ?? auto;
  if (estilo == TipoTransicion.eco) estilo = TipoTransicion.filtro; // el teléfono no tiene eco
  // tempos que no se pueden igualar: lo pedido se queda en corte (mezclar largo sonaría a golpes desfasados)
  if (auto == TipoTransicion.corte) estilo = TipoTransicion.corte;
  final estirar = puedeEstirar && dif <= maxEstiramiento && estilo != TipoTransicion.corte;
  final razon = estirar ? razonTempo : 1.0;
  final filtros = puedeFiltrar && (estilo == TipoTransicion.graves || estilo == TipoTransicion.filtro);
  if (!puedeFiltrar && (estilo == TipoTransicion.graves || estilo == TipoTransicion.filtro)) {
    estilo = TipoTransicion.fundido;
  }

  final barS = rs.periodoEn(finS - 10) * tiemposPorCompas;
  final cae = _energiaDj(s) - _energiaDj(e) > caidaEnergiaDj;
  final salto = (_energiaDj(e) - _energiaDj(s)).abs() > saltoEnergiaDj;
  // compases del cambio
  int compases;
  if (estilo == TipoTransicion.corte) {
    compases = 0;
  } else if (compasesPlantilla != null && compasesPlantilla > 0) {
    compases = _potenciaDe2(compasesPlantilla.toDouble());
  } else if (segundos != null) {
    compases = _potenciaDe2(segundos / barS);
  } else if (estilo == TipoTransicion.filtro) {
    // la bajada de energía se cierra despacio; el choque de tonos, rápido (se pisan menos)
    final tono = armonia.compatibilidadTono(s.camelot, s.tonoConf, e.camelot, e.tonoConf);
    compases = cae && !(tono.relacion == 'choca' && tono.peso > 0.3) ? compasesMezcla : compasesCortos;
  } else if (!filtros) {
    compases = compasesCortos; // sin cambio de graves, cuanto más corto menos se pisan los graves
  } else {
    final tono = armonia.compatibilidadTono(s.camelot, s.tonoConf, e.camelot, e.tonoConf);
    compases = tono.relacion == 'misma' || tono.relacion == 'relativa' || tono.relacion == 'adyacente'
        ? compasesLargos
        : compasesMezcla;
    if (salto) compases = min(compases, compasesMezcla);
  }

  // el ancla: un uno de la que sale (inicio de frase si se puede) con sitio para el cambio antes del final
  final kMin = rs.unoCercano(desde + (estilo == TipoTransicion.corte ? 0.4 : 0), haciaDelante: true);
  bool cabe(int k, int c) => rs.tiempo((k + c * tiemposPorCompas).toDouble()) <= finS + 0.05;
  int? kAncla;
  final frasesS = [
    for (final f in {...s.frases, if (s.salidaInicio != null) s.salidaInicio!}) rs.unoCercano(f),
  ]..sort();
  if (salida != null) {
    // lo marcado: la frase a menos de 2 compases, si no el uno más cercano
    final k = rs.unoCercano(salida);
    final frase = frasesS.where((f) => (f - k).abs() <= 2 * tiemposPorCompas && f >= kMin).firstOrNull;
    kAncla = max(kMin, frase ?? k);
    while (compases > 1 && !cabe(kAncla, compases)) {
      compases ~/= 2;
    }
  } else {
    for (var c = compases; kAncla == null; c ~/= 2) {
      final preferida = s.salidaInicio == null ? null : rs.unoCercano(s.salidaInicio!);
      if (preferida != null && preferida >= kMin && cabe(preferida, c)) {
        kAncla = preferida;
      } else {
        final buenas = [for (final f in frasesS) if (f >= kMin && cabe(f, c)) f];
        if (buenas.isNotEmpty) kAncla = buenas.last;
      }
      if (kAncla != null) {
        compases = c;
      } else if (c <= 1) {
        // ni una frase: el último uno que deja sitio
        var k = rs.unoCercano(finS - c * barS, haciaDelante: false);
        while (k > kMin && !cabe(k, max(c, 0))) {
          k -= tiemposPorCompas;
        }
        kAncla = max(k, kMin);
        compases = c;
      }
    }
  }
  if (estilo != TipoTransicion.corte) compases = max(1, compases);
  final ancla = rs.tiempo(kAncla.toDouble());
  if (ancla >= finS) return libre('La que suena ya no tiene sitio para mezclar: fundido corto.');

  // la que entra: desde un inicio de frase (o un uno) al empezar su música
  int kEntra;
  if (entrada != null) {
    kEntra = re.unoCercano(entrada);
  } else {
    final frasesE = [for (final f in e.frases) if (f >= inicioE - 0.05) re.unoCercano(f)]..sort();
    kEntra = frasesE.isNotEmpty ? frasesE.first : re.unoCercano(inicioE, haciaDelante: true);
  }
  final anclaEntra = max(0.0, re.tiempo(kEntra.toDouble()));

  double ventanaDesde, ventanaHasta;
  if (estilo == TipoTransicion.corte) {
    // un cruce cortito justo antes del uno: en el golpe la nueva suena entera y la otra ya casi no (−17 dB)
    final f = (rs.periodoEn(ancla) / 2).clamp(0.12, 0.3);
    ventanaDesde = ancla - f;
    ventanaHasta = ancla + 0.1 * f;
  } else {
    ventanaDesde = ancla;
    ventanaHasta = min(finS, rs.tiempo((kAncla + compases * tiemposPorCompas).toDouble()));
  }
  final regreso = razon == 1 ? 0.0 : (8 * tiemposPorCompas * 60 / e.bpm).clamp(6.0, 16.0);
  final nombreTono = s.camelotFiable.isNotEmpty && e.camelotFiable.isNotEmpty
      ? ' (${s.camelotFiable} → ${e.camelotFiable})'
      : '';
  final bpmTxt = '${s.bpm.round()} → ${e.bpm.round()} BPM';
  final motivo = switch (estilo) {
    TipoTransicion.graves => 'Mezcla de $compases compases con cambio de graves, al compás$nombreTono; $bpmTxt.',
    TipoTransicion.filtro => tipo == null && cae && auto == TipoTransicion.filtro &&
            armonia.compatibilidadTono(s.camelot, s.tonoConf, e.camelot, e.tonoConf).relacion != 'choca'
        ? 'La siguiente es más tranquila: la que suena se cierra con filtro en $compases compases; $bpmTxt.'
        : tipo == TipoTransicion.filtro
            ? 'Barrido de filtro de $compases compases$nombreTono; $bpmTxt.'
            : 'Tonos que chocan$nombreTono: barrido de filtro de $compases compases; $bpmTxt.',
    TipoTransicion.corte => dif > maxEstiramiento
        ? 'Tempos muy distintos ($bpmTxt): corte limpio en el uno.'
        : 'Corte limpio en el uno; $bpmTxt.',
    _ => filtros || puedeFiltrar
        ? 'Fundido de $compases compases al compás; $bpmTxt.'
        : 'Fundido de $compases compases al compás (este motor no tiene filtros); $bpmTxt.',
  };
  return PlanTransicion._(
    tipo: estilo, alineado: true, ancla: ancla, anclaEntra: anclaEntra, desde: ventanaDesde, hasta: ventanaHasta,
    compases: compases, multiplo: multiplo, razon: razon, regreso: regreso, filtros: filtros, motivo: motivo,
    estira: estirar, sale: rs, entra: re,
  );
}

// ============================================================ amarrar la fase

/// Qué hacer con la que entra en un paso del reloj del cambio.
class AccionFase {
  const AccionFase({required this.razon, required this.error, this.irA});

  /// Velocidad (respecto a la suya) que debe llevar la que entra ahora.
  final double razon;

  /// Segundos de desfase medidos (positivo: la que entra va adelantada).
  final double error;

  /// Si no es null: saltar la que entra a ese segundo (solo mientras casi no se oye).
  final double? irA;
}

/// Mantiene la que entra amarrada al pulso de la que sale. Mientras no se oye, salta al punto exacto (aprende lo
/// que tarda el salto); cuando ya se oye, solo empuja la velocidad (± [maxAjuste], sin cambiar el tono) para
/// corregir los milisegundos que queden, sin saltos.
class CorrectorFase {
  CorrectorFase(this.plan, {this.puedeAjustarTempo = true, this.maxAjuste = 0.03, this.segundosCorreccion = 1.0,
      this.zonaMuerta = 0.003, this.umbralSalto = 0.025, this.maxSaltos = 6});

  final PlanTransicion plan;
  final bool puedeAjustarTempo;
  final double maxAjuste, segundosCorreccion, zonaMuerta, umbralSalto;
  final int maxSaltos;

  int saltos = 0;
  double _filtrado = 0, _compensa = 0;
  int _esperando = 0;
  int _seguidas = 0;
  double? _destino;

  /// El último desfase medido y el filtrado (segundos).
  double ultimoError = 0;

  /// El mayor desfase medido mientras ya se oía (segundos; para el registro del teléfono).
  double maxErrorAudible = 0;
  double get errorFiltrado => _filtrado;

  AccionFase corregir({required double posSale, required double posEntra, required double volEntra}) {
    final objetivo = plan.entradaEn(posSale);
    final base = plan.razonEn(posSale);
    final err = posEntra - objetivo;
    ultimoError = err;
    if (_destino != null) {
      // tras un salto, hasta que la posición lo refleje no se mide nada
      if ((err).abs() > 0.4 && _esperando < 6) {
        _esperando++;
        return AccionFase(razon: base, error: err);
      }
      // lo que quedó tras el salto es lo que tarda: el próximo se apunta más allá
      _compensa = (_compensa - err).clamp(-0.3, 0.3);
      _destino = null;
      _filtrado = err;
    } else {
      _filtrado += 0.35 * (err - _filtrado);
    }
    _seguidas = err.abs() > umbralSalto ? _seguidas + 1 : 0;
    final callada = volEntra < 0.25;
    if (!callada) maxErrorAudible = max(maxErrorAudible, err.abs());
    if (callada && _seguidas >= 2 && saltos < maxSaltos) {
      saltos++;
      _seguidas = 0;
      _esperando = 0;
      _destino = max(0.0, objetivo + _compensa);
      return AccionFase(razon: base, error: err, irA: _destino);
    }
    var razon = base;
    if (puedeAjustarTempo && _filtrado.abs() > zonaMuerta) {
      razon = base * (1 - (_filtrado / segundosCorreccion).clamp(-maxAjuste, maxAjuste));
    }
    return AccionFase(razon: razon, error: err);
  }
}
