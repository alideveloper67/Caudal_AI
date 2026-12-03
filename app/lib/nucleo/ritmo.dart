import 'dart:math';

import 'analisis_cancion.dart';
import 'armonia.dart' as armonia;

export 'analisis_cancion.dart' show analizarCancion, versionAnalisis, pulsosDeRejilla;

/// Un tramo de la rejilla de pulsos: el pulso i cae en `inicio + i * periodo` (i < n).
class TramoRejilla {
  const TramoRejilla(this.inicio, this.periodo, this.n);
  final double inicio;
  final double periodo;
  final int n;

  List<num> aJson() => [inicio, periodo, n];

  static TramoRejilla? deJson(Object? d) {
    if (d is! List || d.length < 3 || d[0] is! num || d[1] is! num || d[2] is! num) return null;
    final p = (d[1] as num).toDouble();
    final n = (d[2] as num).toInt();
    return p > 0 && n > 0 ? TramoRejilla((d[0] as num).toDouble(), p, n) : null;
  }
}

/// Una seccion de la cancion, alineada a frases: intro | cuerpo | break | drop | outro.
class SeccionCancion {
  const SeccionCancion({
    required this.inicio,
    required this.fin,
    required this.compas,
    required this.compases,
    required this.tipo,
    required this.energia,
  });
  final double inicio, fin, energia;
  final int compas, compases;
  final String tipo;

  Map<String, dynamic> aJson() => {
        'inicio': inicio, 'fin': fin, 'compas': compas, 'compases': compases, 'tipo': tipo, 'energia': energia,
      };

  static SeccionCancion? deJson(Object? d) {
    if (d is! Map) return null;
    double n(Object? v) => v is num ? v.toDouble() : 0;
    return SeccionCancion(
      inicio: n(d['inicio']), fin: n(d['fin']), compas: n(d['compas']).toInt(),
      compases: n(d['compases']).toInt(), tipo: '${d['tipo'] ?? 'cuerpo'}', energia: n(d['energia']).clamp(0.0, 1.0),
    );
  }
}

/// Energia por bandas (0 a 1, cada una normalizada a su maximo) en columnas a lo largo
/// de la cancion: graves < 200 Hz, medios 200-2000 Hz, agudos > 2000 Hz.
class BandasEnergia {
  const BandasEnergia(this.graves, this.medios, this.agudos);
  const BandasEnergia.vacias()
      : graves = const [],
        medios = const [],
        agudos = const [];
  final List<double> graves, medios, agudos;
  bool get vacias => graves.isEmpty;

  Map<String, dynamic> aJson() => {'graves': graves, 'medios': medios, 'agudos': agudos};

  static BandasEnergia deJson(Object? d) {
    if (d is! Map) return const BandasEnergia.vacias();
    List<double> l(Object? v) => [for (final x in (v is List ? v : const [])) x is num ? x.toDouble().clamp(0.0, 1.0) : 0.0];
    return BandasEnergia(l(d['graves']), l(d['medios']), l(d['agudos']));
  }
}

/// Lo que se sabe de una cancion para mezclarla como un DJ. Logica pura (sin ffmpeg ni
/// pantallas). Lo calcula [analizarCancion] (`analisis_cancion.dart`), igual que el
/// escritorio (`analisis_audio.py`): mismos campos en el JSON y mismas unidades.
///
/// Formato guardado (version 3; tiempos en segundos de la cancion):
/// * `version` 3 (lo de antes, analizado con 45 s, no la trae: se lee como 1 y
///   [necesitaAnalisis] pide repetirlo), `bpm` (70-180, 0 = sin pulso), `conf` y
///   `bpm_conf` (0..1), `manual` (escrito a mano: no se pisa), `pendiente` (tempo a
///   mano al que le falta la rejilla).
/// * `rejilla` [[t0, periodo, n], ...]: tramos seguidos de pulsos (el i-esimo cae en
///   t0 + i*periodo); `primer` y `uno` el primer tiempo fuerte (inicio del compas 0),
///   `uno_conf`, `compases`.
/// * `frases` inicios de frase (cada 8 compases = 32 pulsos), `frase_desfase` (0..7).
/// * `secciones` [{inicio, fin, compas, compases, tipo, energia}] con tipo intro |
///   cuerpo | break | drop | outro.
/// * `intro_fin` y `salida_inicio`: donde acaba la intro mezclable y donde empieza la
///   salida (inicios de frase; null sin pulso). `inicio_musica` / `fin_musica`.
/// * `energia` 0..1, `curva_energia` (64 columnas), `bandas` {graves, medios, agudos}
///   (64 columnas cada una), `barras` (silueta de volumen de siempre).
/// * `tonica` (0..11, -1 sin tonalidad), `modo`, `camelot` ("8A"), `tono`
///   («La menor»), `tono_conf`, `croma` (12 valores de Do a Si).
/// * `ini` / `dur` / `duracion`: desde donde y cuanto se analizo.
class AnalisisRitmo {
  const AnalisisRitmo({
    required this.bpm,
    this.primerTiempo = 0,
    this.energia = 0.5,
    this.barras = const [],
    this.confianza = 0,
    this.manual = false,
    this.inicioAnalizado = 0,
    this.duracionAnalizada = 0,
    this.version = 0,
    this.pendiente = false,
    this.sinFase = false,
    this.unoConf = 0,
    this.rejilla = const [],
    this.compases = 0,
    this.frases = const [],
    this.fraseDesfase = 0,
    this.secciones = const [],
    this.introFin,
    this.salidaInicio,
    this.inicioMusica = 0,
    this.finMusica = 0,
    this.curvaEnergia = const [],
    this.bandas = const BandasEnergia.vacias(),
    this.tonica = -1,
    this.modo = '',
    this.camelot = '',
    this.tono = '',
    this.tonoConf = 0,
    this.croma = const [],
  });

  /// Pulsos por minuto (0 si no se pudo saber).
  final double bpm;

  /// Segundo (de la cancion) del primer tiempo fuerte («uno»): ancla del compas.
  final double primerTiempo;
  double get uno => primerTiempo;

  /// 0 a 1: lo "intensa" que suena.
  final double energia;

  /// Energia por tramos (0 a 1) de lo analizado, para dibujar las barras.
  final List<double> barras;

  /// 0 a 1: lo claro que era el pulso (bajo = poco fiable).
  final double confianza;

  /// Lo escribio o lo toco la persona (no se recalcula).
  final bool manual;

  /// Desde que segundo de la cancion y cuanto se analizo (para ubicar las barras).
  final double inicioAnalizado;
  final double duracionAnalizada;

  /// Version del analisis (3 = el completo; 1 = el de 45 s de antes; 0 = hecho a mano).
  final int version;

  /// Tempo escrito a mano al que aun le falta la rejilla (se completa al analizar).
  final bool pendiente;

  /// Tempo a mano sin saber donde cae el compas: no se alinea.
  final bool sinFase;

  final double unoConf;
  final List<TramoRejilla> rejilla;
  final int compases;
  final List<double> frases;
  final int fraseDesfase;
  final List<SeccionCancion> secciones;
  final double? introFin;
  final double? salidaInicio;
  final double inicioMusica;
  final double finMusica;
  final List<double> curvaEnergia;
  final BandasEnergia bandas;
  final int tonica;
  final String modo;
  final String camelot;
  final String tono;
  final double tonoConf;
  final List<double> croma;

  bool get valido => bpm >= 40 && bpm <= 240;

  /// Si conviene (re)analizar: es de una version anterior o le falta la rejilla.
  bool get necesitaAnalisis => version < versionAnalisis || pendiente;

  /// El codigo Camelot si la tonalidad es fiable; si no, ''.
  String get camelotFiable => armonia.tonoFiable(camelot, tonoConf);

  /// Segundos entre dos tiempos.
  double get tiempo => valido ? 60 / bpm : 0;

  /// Segundos de un compas de [tiempos] tiempos (4 por defecto).
  double compas([int tiempos = 4]) => tiempo * tiempos;

  /// Los pulsos (segundos) de la rejilla; sin rejilla, desde `uno` con el tempo.
  List<double> get pulsos {
    if (rejilla.isNotEmpty) return pulsosDeRejilla(rejilla);
    final dur = duracionAnalizada > 0 ? inicioAnalizado + duracionAnalizada : 0.0;
    if (!valido || dur <= 0 || sinFase) return const [];
    final p = tiempo;
    var t = primerTiempo - (primerTiempo / p).floor() * p;
    final salida = <double>[];
    while (t < dur) {
      salida.add(t);
      t += p;
    }
    return salida;
  }

  AnalisisRitmo copiaCon({
    double? bpm,
    double? primerTiempo,
    bool? manual,
    List<TramoRejilla>? rejilla,
    bool? pendiente,
    bool? sinFase,
    int? version,
    double? confianza,
  }) =>
      AnalisisRitmo(
        bpm: bpm ?? this.bpm,
        primerTiempo: primerTiempo ?? this.primerTiempo,
        energia: energia,
        barras: barras,
        confianza: confianza ?? this.confianza,
        manual: manual ?? this.manual,
        inicioAnalizado: inicioAnalizado,
        duracionAnalizada: duracionAnalizada,
        version: version ?? this.version,
        pendiente: pendiente ?? this.pendiente,
        sinFase: sinFase ?? this.sinFase,
        unoConf: unoConf,
        rejilla: rejilla ?? this.rejilla,
        compases: compases,
        frases: frases,
        fraseDesfase: fraseDesfase,
        secciones: secciones,
        introFin: introFin,
        salidaInicio: salidaInicio,
        inicioMusica: inicioMusica,
        finMusica: finMusica,
        curvaEnergia: curvaEnergia,
        bandas: bandas,
        tonica: tonica,
        modo: modo,
        camelot: camelot,
        tono: tono,
        tonoConf: tonoConf,
        croma: croma,
      );

  static double _f(double v, int d) => double.parse(v.toStringAsFixed(d));

  Map<String, dynamic> aJson() => {
        'version': version,
        'bpm': _f(bpm, 2),
        'primer': _f(primerTiempo, 3),
        'uno': _f(primerTiempo, 3),
        'energia': _f(energia, 3),
        'barras': [for (final b in barras) _f(b, 3)],
        'conf': _f(confianza, 3),
        'bpm_conf': _f(confianza, 3),
        'manual': manual,
        if (pendiente) 'pendiente': true,
        if (sinFase) 'sin_fase': true,
        'ini': inicioAnalizado,
        'dur': duracionAnalizada,
        'duracion': _f(duracionAnalizada, 2),
        if (version >= 3) ...{
          'uno_conf': _f(unoConf, 3),
          'rejilla': [for (final t in rejilla) t.aJson()],
          'compases': compases,
          'frases': frases,
          'frase_desfase': fraseDesfase,
          'secciones': [for (final s in secciones) s.aJson()],
          'intro_fin': introFin,
          'salida_inicio': salidaInicio,
          'inicio_musica': inicioMusica,
          'fin_musica': finMusica,
          'curva_energia': curvaEnergia,
          'bandas': bandas.aJson(),
          'tonica': tonica,
          'modo': modo,
          'camelot': camelot,
          'tono': tono,
          'tono_conf': tonoConf,
          'croma': croma,
        } else if (rejilla.isNotEmpty)
          'rejilla': [for (final t in rejilla) t.aJson()],
      };

  static AnalisisRitmo? deJson(Object? d) {
    if (d is! Map) return null;
    double n(Object? v, [double def = 0]) => v is num ? v.toDouble() : def;
    double? nn(Object? v) => v is num ? v.toDouble() : null;
    List<double> l(Object? v) => [for (final x in (v is List ? v : const [])) n(x)];
    // lo guardado antes de la version 3 no trae «version»: era el analisis de 45 s
    final version = d['version'] is num ? (d['version'] as num).toInt() : 1;
    return AnalisisRitmo(
      bpm: n(d['bpm']),
      primerTiempo: n(d['primer'] ?? d['uno']),
      energia: n(d['energia'], 0.5).clamp(0.0, 1.0),
      barras: [for (final b in l(d['barras'])) b.clamp(0.0, 1.0)],
      confianza: n(d['conf'] ?? d['bpm_conf']).clamp(0.0, 1.0),
      manual: d['manual'] == true,
      inicioAnalizado: n(d['ini']),
      duracionAnalizada: n(d['dur'] ?? d['duracion']),
      version: version,
      pendiente: d['pendiente'] == true,
      sinFase: d['sin_fase'] == true,
      unoConf: n(d['uno_conf']).clamp(0.0, 1.0),
      rejilla: [
        for (final t in (d['rejilla'] is List ? d['rejilla'] as List : const []))
          if (TramoRejilla.deJson(t) != null) TramoRejilla.deJson(t)!
      ],
      compases: n(d['compases']).toInt(),
      frases: l(d['frases']),
      fraseDesfase: n(d['frase_desfase']).toInt(),
      secciones: [
        for (final s in (d['secciones'] is List ? d['secciones'] as List : const []))
          if (SeccionCancion.deJson(s) != null) SeccionCancion.deJson(s)!
      ],
      introFin: nn(d['intro_fin']),
      salidaInicio: nn(d['salida_inicio']),
      inicioMusica: n(d['inicio_musica']),
      finMusica: n(d['fin_musica']),
      curvaEnergia: [for (final v in l(d['curva_energia'])) v.clamp(0.0, 1.0)],
      bandas: BandasEnergia.deJson(d['bandas']),
      tonica: d['tonica'] is num ? (d['tonica'] as num).toInt() : -1,
      modo: '${d['modo'] ?? ''}',
      camelot: '${d['camelot'] ?? ''}',
      tono: '${d['tono'] ?? ''}',
      tonoConf: n(d['tono_conf']).clamp(0.0, 1.0),
      croma: l(d['croma']),
    );
  }
}

/// Estima el ritmo de [x] (audio mono, muestras de -1 a 1, a [hz] Hz): es el analisis
/// completo de [analizarCancion] (tempo, rejilla, compas, frases, tonalidad...). Lo
/// analizado empieza en el segundo [inicio] de la cancion; [minBpm]/[maxBpm] es el rango
/// del tempo y [barrasN] las barras de la silueta. Devuelve bpm 0 si no hay pulso claro.
AnalisisRitmo estimarRitmo(List<double> x, int hz,
    {double inicio = 0, double minBpm = 70, double maxBpm = 180, int barrasN = 48, double? bpmFijo}) {
  return analizarCancion(x, hz, inicio: inicio, barrasN: barrasN, bMin: minBpm, bMax: maxBpm, bpmFijo: bpmFijo) ??
      AnalisisRitmo(bpm: 0, inicioAnalizado: inicio, duracionAnalizada: x.length / hz);
}

/// Pasa el tempo al rango habitual (70 a 180) doblando o partiendo a la mitad.
double plegarBpm(double bpm, {double min = 70, double max = 180}) {
  if (bpm <= 0) return 0;
  var b = bpm;
  while (b < min) {
    b *= 2;
  }
  while (b > max) {
    b /= 2;
  }
  return b;
}

/// El tempo que sale de unos toques (en milisegundos): la mediana de los
/// intervalos, sin contar los cortes largos. Null si hay menos de 4 toques.
double? bpmDeToques(List<int> toquesMs) {
  if (toquesMs.length < 4) return null;
  final d = <int>[for (var i = 1; i < toquesMs.length; i++) toquesMs[i] - toquesMs[i - 1]]..sort();
  final med = d[d.length ~/ 2];
  if (med <= 0) return null;
  final buenos = [for (final x in d) if (x > med * 0.7 && x < med * 1.4) x];
  final media = buenos.reduce((a, b) => a + b) / buenos.length;
  final bpm = 60000 / media;
  return bpm >= 40 && bpm <= 240 ? bpm : null;
}

/// Que tan bien encajan dos tempos para mezclarlos.
enum Encaje { bueno, regular, choca, desconocido }

/// Cuanto hay que acelerar (>1) o frenar (<1) a la que entra para igualar el
/// tempo de la que sale. Considera tambien el doble y la mitad. Si la
/// diferencia pasa de [maximo] (8 %), devuelve 1: no se estira, se mezcla tal cual.
double razonDeTempo(double bpmSale, double bpmEntra, {double maximo = 0.08}) {
  if (bpmSale < 40 || bpmEntra < 40) return 1;
  var mejor = 1.0;
  var menor = double.infinity;
  for (final m in const [0.5, 1.0, 2.0]) {
    final r = bpmSale / (bpmEntra * m);
    if ((r - 1).abs() < menor) {
      menor = (r - 1).abs();
      mejor = r;
    }
  }
  return menor <= maximo ? mejor : 1;
}

/// Lo parecidos que son dos tempos (contando doble y mitad como iguales).
double diferenciaDeTempo(double a, double b) {
  if (a < 40 || b < 40) return double.nan;
  var m = double.infinity;
  for (final k in const [0.5, 1.0, 2.0]) {
    m = min(m, (a / (b * k) - 1).abs());
  }
  return m;
}

Encaje encajeDe(double? bpmA, double? bpmB) {
  if (bpmA == null || bpmB == null) return Encaje.desconocido;
  final d = diferenciaDeTempo(bpmA, bpmB);
  if (d.isNaN) return Encaje.desconocido;
  if (d <= 0.06) return Encaje.bueno;
  if (d <= 0.12) return Encaje.regular;
  return Encaje.choca;
}

/// El primer inicio de compas de una cancion en o despues de [t] segundos.
/// [primerTiempo] es un tiempo fuerte conocido; el compas dura [tiempos] tiempos.
double alinearAlCompas(double t, double bpm, double primerTiempo, {int tiempos = 4, bool haciaAtras = false}) {
  if (bpm < 40) return t;
  final c = 60 / bpm * tiempos;
  final k = (t - primerTiempo) / c;
  final n = haciaAtras ? k.floor() : k.ceil();
  return primerTiempo + n * c;
}
