// Grabar un set de los Platos y pasarlo a un archivo.
//
// El teléfono no puede capturar lo que sale por el altavoz mezclado (dos motores mpv que suenan cada uno
// por su lado), así que se graba LA LÍNEA DE TIEMPO de lo que se hace en la mesa y después se vuelve a
// «tocar» sin conexión con ffmpeg: mismas posiciones, velocidades, bucles, volúmenes y ecualizador, con
// las mismas cuentas (`platos.dart`) que el vivo. Sale un M4A (o MP3) con capítulos y la lista de temas.
//
// ---------------------------------------------------------------------------------------------------
// Formato `set_grabado`, versión 1 (JSON; el mismo nombre y campos que puede usar Caudal para PC)
// ---------------------------------------------------------------------------------------------------
// {
//   "formato": "set_grabado", "version": 1,
//   "plataforma": "movil" | "escritorio",
//   "creado": "2026-12-02T16:30:00.000",   // hora local ISO 8601 del inicio
//   "duracion": 1834.52,                    // segundos del set (de 0 al último momento grabado)
//   "platos": ["a", "b"],
//   "pistas": [                             // cada canción cargada (una vez aunque se cargue dos veces)
//     {"id": 0, "clave": "yt:abc", "titulo": "…", "artista": "…", "duracion": 245.1,
//      "bpm": 128.0, "camelot": "8A", "pista": {…la pista de Caudal: clave, video_id, archivo…}}
//   ],
//   "eventos": [ {"t": 12.345, "tipo": "…", "plato": "a", …campos del tipo…}, … ]
// }
// `t` son segundos desde que empezó la grabación (reloj que solo avanza); `pos`, `a`, `b` son segundos
// DE LA CANCIÓN. Los eventos van en orden de `t`. Al empezar a grabar se anota el estado entero de cada
// plato en t = 0 (carga, velocidad, eq, volumen, bucle y play/pausa), así que se puede grabar a mitad.
// Tipos:
//   carga     {plato, pista}            el plato carga la pista `id` (queda en pausa en 0, sin bucle)
//   play      {plato, pos}              empieza a sonar desde `pos`
//   pausa     {plato, pos}              se para (`pos` informativo)
//   salto     {plato, pos}              salta a `pos` (CUE, puntos rápidos, SYNC, arrastrar la onda…)
//   velocidad {plato, v, tono_fijo}     velocidad de reproducción (1 = normal; 1.02 = +2 %); `tono_fijo`
//                                       true = sin cambiar el tono (keylock: scaletempo / atempo),
//                                       false = como un vinilo (el tono sube y baja con la velocidad)
//   bucle     {plato, a, b}             bucle entre `a` y `b` (al llegar a `b` vuelve a `a`); a/b null = sin bucle
//   volumen   {plato, g}                ganancia LINEAL final del plato (canal × crossfader × margen × corte)
//   eq        {plato, graves, medios, agudos, filtro}   perillas −1..1; los dB salen de `EqPlato.db()`
//   fx        {plato, nombre, activo}   anotación (corte, barrido, freno, repetir): el sonido ya va en los
//                                       eventos de bajo nivel que produjo (volumen, eq, velocidad, bucle…)
//   muestra   {sonido, g, voz}          (sin plato) suena un sonido del sampler (`sampler_dj.dart`):
//                                       `sonido` = id de fábrica ('bocina', 'eeey', 'rebobinar', 'laser',
//                                       'aplausos', 'sirena', 'bombazo', 'scratch') o 'propio:<archivo>';
//                                       `g` = ganancia lineal; `voz` = qué motor del sampler sonó (0–2).
//                                       Quien no lo entienda puede ignorarlo: el resto del set no cambia
//   fin       {}                        fin de la grabación
//
// El render (planRender) hace, por plato, un archivo con cada «tramo» (de un evento al siguiente, con la
// posición avanzando a la velocidad y dando la vuelta en los bucles) y luego los mezcla aplicando el
// volumen y el ecualizador con `asendcmd` en los mismos tiempos. Diferencias con el vivo (documentadas):
// * el tono fijo en vivo es el `scaletempo` de mpv y aquí `atempo` (los dos WSOLA; pueden sonar algo
//   distinto en velocidades lejanas a 1);
//   `atempo` adelanta los golpes ~18 ms (medido) y se compensa leyendo antes ([adelantoAtempo]); no se
//   sabe aún si el `scaletempo` del teléfono hace lo mismo en vivo (hay que medirlo en un teléfono real);
// * en cada cambio de velocidad empieza un tramo nuevo: el estirador arranca de cero (en vivo es continuo);
// * al final va un limitador de picos (`alimiter`, −0,2 dB) para que el archivo nunca sature; en vivo no
//   hay limitador en el teléfono (el margen de −2,5 dB por canal evita casi siempre el recorte);
// * el volumen y el ecualizador cambian por bloques de ~1024 muestras (igual que en mpv).

import 'dart:convert';
import 'dart:math';

import 'coleccion.dart' show Json;
import 'platos.dart';

const formatoSetGrabado = 'set_grabado';
const versionSetGrabado = 1;

/// Tasa de muestreo del render.
const hzRender = 44100;

class EventoSet {
  const EventoSet(this.t, this.tipo, {this.plato = '', this.datos = const {}});
  final double t;
  final String tipo;
  final String plato;
  final Map<String, Object?> datos;

  double? num_(String k) => datos[k] is num ? (datos[k] as num).toDouble() : null;

  Map<String, Object?> aJson() => {
        't': double.parse(t.toStringAsFixed(4)),
        'tipo': tipo,
        if (plato.isNotEmpty) 'plato': plato,
        ...datos,
      };

  static EventoSet? deJson(Object? d) {
    if (d is! Map || d['t'] is! num || d['tipo'] is! String) return null;
    final datos = <String, Object?>{
      for (final e in d.entries)
        if (e.key != 't' && e.key != 'tipo' && e.key != 'plato') '${e.key}': e.value,
    };
    return EventoSet((d['t'] as num).toDouble(), d['tipo'] as String, plato: '${d['plato'] ?? ''}', datos: datos);
  }
}

class PistaSet {
  const PistaSet({required this.id, required this.pista, this.duracion = 0, this.bpm = 0, this.camelot = ''});
  final int id;
  final Json pista;
  final double duracion;
  final double bpm;
  final String camelot;

  String get clave => '${pista['clave'] ?? ''}';
  String get titulo => '${pista['titulo'] ?? ''}';
  String get artista => '${pista['artista'] ?? ''}';

  /// «Artista – Título» (o solo el título).
  String get nombre => artista.trim().isEmpty ? titulo : '$artista – $titulo';

  Map<String, Object?> aJson() => {
        'id': id, 'clave': clave, 'titulo': titulo, 'artista': artista,
        'duracion': double.parse(duracion.toStringAsFixed(3)), 'bpm': bpm, 'camelot': camelot,
        'pista': {
          for (final k in const ['tipo', 'clave', 'video_id', 'titulo', 'artista', 'duracion', 'miniatura', 'archivo', 'url_directa'])
            if (pista[k] != null) k: pista[k],
        },
      };

  static PistaSet? deJson(Object? d) {
    if (d is! Map || d['id'] is! num) return null;
    final p = d['pista'] is Map ? Map<String, dynamic>.from(d['pista'] as Map) : <String, dynamic>{};
    p.putIfAbsent('clave', () => d['clave']);
    p.putIfAbsent('titulo', () => d['titulo']);
    p.putIfAbsent('artista', () => d['artista']);
    return PistaSet(
      id: (d['id'] as num).toInt(), pista: p,
      duracion: d['duracion'] is num ? (d['duracion'] as num).toDouble() : 0,
      bpm: d['bpm'] is num ? (d['bpm'] as num).toDouble() : 0,
      camelot: '${d['camelot'] ?? ''}',
    );
  }
}

class SetGrabado {
  const SetGrabado({
    required this.creado,
    required this.duracion,
    required this.pistas,
    required this.eventos,
    this.plataforma = 'movil',
  });

  final DateTime creado;
  final double duracion;
  final List<PistaSet> pistas;
  final List<EventoSet> eventos;
  final String plataforma;

  PistaSet? pista(int? id) {
    for (final p in pistas) {
      if (p.id == id) return p;
    }
    return null;
  }

  Map<String, Object?> aJson() => {
        'formato': formatoSetGrabado,
        'version': versionSetGrabado,
        'plataforma': plataforma,
        'creado': creado.toIso8601String(),
        'duracion': double.parse(duracion.toStringAsFixed(3)),
        'platos': const ['a', 'b'],
        'pistas': [for (final p in pistas) p.aJson()],
        'eventos': [for (final e in eventos) e.aJson()],
      };

  String aTexto() => jsonEncode(aJson());

  /// Lee un set grabado; null si no es un `set_grabado` de una versión que se entienda.
  static SetGrabado? deJson(Object? d) {
    if (d is String) {
      try {
        d = jsonDecode(d);
      } catch (_) {
        return null;
      }
    }
    if (d is! Map || d['formato'] != formatoSetGrabado || d['version'] is! num) return null;
    if ((d['version'] as num).toInt() > versionSetGrabado) return null;
    final eventos = [
      for (final e in (d['eventos'] is List ? d['eventos'] as List : const []))
        if (EventoSet.deJson(e) != null) EventoSet.deJson(e)!
    ]..sort((a, b) => a.t.compareTo(b.t));
    return SetGrabado(
      creado: DateTime.tryParse('${d['creado']}') ?? DateTime.fromMillisecondsSinceEpoch(0),
      duracion: d['duracion'] is num ? (d['duracion'] as num).toDouble() : (eventos.isEmpty ? 0 : eventos.last.t),
      pistas: [
        for (final p in (d['pistas'] is List ? d['pistas'] as List : const []))
          if (PistaSet.deJson(p) != null) PistaSet.deJson(p)!
      ],
      eventos: eventos,
      plataforma: '${d['plataforma'] ?? 'movil'}',
    );
  }
}

/// Anota lo que pasa en la mesa mientras se graba.
class GrabadorSet {
  GrabadorSet({double Function()? reloj, DateTime? creado})
      : _reloj = reloj ?? _relojPropio(),
        creado = creado ?? DateTime.now() {
    _inicio = _reloj();
  }

  static double Function() _relojPropio() {
    final s = Stopwatch()..start();
    return () => s.elapsedMicroseconds / 1e6;
  }

  final double Function() _reloj;
  final DateTime creado;
  late final double _inicio;
  final List<EventoSet> _eventos = [];
  final List<PistaSet> _pistas = [];
  bool _cerrado = false;

  /// Segundos grabados hasta ahora.
  double get transcurrido => _reloj() - _inicio;

  int get cuantosEventos => _eventos.length;
  bool get cerrado => _cerrado;

  /// El número de la pista en el set (la misma clave reutiliza el número).
  int pista(Json p, {double duracion = 0, double bpm = 0, String camelot = ''}) {
    final clave = '${p['clave'] ?? ''}';
    for (final x in _pistas) {
      if (x.clave == clave && clave.isNotEmpty) return x.id;
    }
    final id = _pistas.length;
    _pistas.add(PistaSet(id: id, pista: p, duracion: duracion, bpm: bpm, camelot: camelot));
    return id;
  }

  void anotar(String tipo, {String plato = '', Map<String, Object?> datos = const {}}) {
    if (_cerrado) return;
    _eventos.add(EventoSet(max(0.0, transcurrido), tipo, plato: plato, datos: datos));
  }

  SetGrabado terminar() {
    if (!_cerrado) {
      anotar('fin');
      _cerrado = true;
    }
    final fin = _eventos.isEmpty ? 0.0 : _eventos.last.t;
    return SetGrabado(creado: creado, duracion: fin, pistas: List.of(_pistas), eventos: List.of(_eventos));
  }
}

// ============================================================ simulación: los tramos que suenan

/// Un trozo de un plato que suena seguido: de [desde] a [hasta] (segundos del set) la canción [pista] va
/// de [pos] en adelante a velocidad [v].
class TramoSet {
  const TramoSet({required this.desde, required this.hasta, required this.pos, required this.v,
      required this.tonoFijo, required this.pista});
  final double desde, hasta, pos, v;
  final bool tonoFijo;
  final int pista;

  double get duracion => hasta - desde;

  /// Hasta dónde llega la canción al final del tramo.
  double get posFin => pos + duracion * v;

  @override
  String toString() => 'Tramo(${desde.toStringAsFixed(3)}–${hasta.toStringAsFixed(3)} pos ${pos.toStringAsFixed(3)} v $v)';
}

/// Los tramos que suenan en el plato [plato] (en orden). Reproduce la lógica de mpv: avanza a la velocidad,
/// en el bucle salta de B a A y al acabar la canción se queda parado.
List<TramoSet> tramosDe(SetGrabado s, String plato) {
  final salida = <TramoSet>[];
  int? pista;
  var dur = 0.0;
  var sonando = false;
  var pos = 0.0, v = 1.0;
  var tonoFijo = true;
  double? a, b;
  var t0 = 0.0;

  void emitir(double desde, double hasta, double p) {
    if (hasta - desde < 1e-6 || pista == null) return;
    final ult = salida.isEmpty ? null : salida.last;
    if (ult != null && ult.pista == pista && ult.v == v && ult.tonoFijo == tonoFijo &&
        (ult.hasta - desde).abs() < 1e-6 && (ult.posFin - p).abs() < 1e-4) {
      salida[salida.length - 1] =
          TramoSet(desde: ult.desde, hasta: hasta, pos: ult.pos, v: v, tonoFijo: tonoFijo, pista: pista);
      return;
    }
    salida.add(TramoSet(desde: desde, hasta: hasta, pos: p, v: v, tonoFijo: tonoFijo, pista: pista));
  }

  void avanzar(double t1) {
    var vueltas = 0;
    while (sonando && t0 < t1 - 1e-9 && vueltas++ < 100000) {
      final resto = t1 - t0;
      final adelante = resto * v;
      final bb = b, aa = a;
      if (aa != null && bb != null && bb - aa > 1e-3 && pos < bb && pos + adelante >= bb && bb <= dur) {
        final dt = (bb - pos) / v;
        emitir(t0, t0 + dt, pos);
        t0 += dt;
        pos = aa;
        continue;
      }
      if (dur > 0 && pos + adelante >= dur) {
        final dt = max(0.0, (dur - pos) / v);
        emitir(t0, t0 + dt, pos);
        t0 += dt;
        pos = dur;
        sonando = false;
        break;
      }
      emitir(t0, t1, pos);
      pos += adelante;
      t0 = t1;
    }
    t0 = max(t0, t1);
  }

  for (final e in s.eventos) {
    if (e.tipo != 'fin' && e.plato != plato) continue;
    avanzar(e.t);
    t0 = e.t;
    switch (e.tipo) {
      case 'carga':
        final id = (e.datos['pista'] as num?)?.toInt();
        pista = id;
        dur = s.pista(id)?.duracion ?? 0;
        pos = 0;
        sonando = false;
        a = b = null;
      case 'play':
        pos = e.num_('pos') ?? pos;
        sonando = pista != null && (dur <= 0 || pos < dur);
      case 'pausa':
        sonando = false;
      case 'salto':
        pos = max(0.0, e.num_('pos') ?? pos);
        if (dur > 0 && pos >= dur) sonando = false;
      case 'velocidad':
        v = (e.num_('v') ?? v).clamp(0.01, 4.0);
        tonoFijo = e.datos['tono_fijo'] != false;
      case 'bucle':
        a = e.num_('a');
        b = e.num_('b');
        if (a == null || b == null) a = b = null;
    }
  }
  avanzar(s.duracion);
  return salida;
}

/// La ganancia lineal del plato a lo largo del set: [(t, g)] (empieza en 0 hasta el primer evento).
List<(double, double)> volumenesDe(SetGrabado s, String plato) => [
      for (final e in s.eventos)
        if (e.plato == plato && e.tipo == 'volumen') (e.t, (e.num_('g') ?? 0).clamp(0.0, 4.0)),
    ];

/// Lo más que se mezclan golpes del sampler en un archivo (cada uno es una rama del grafo de ffmpeg).
const maxMuestrasRender = 300;

/// Los golpes del sampler del set: [(t, sonido, g)], en orden.
List<(double, String, double)> muestrasDe(SetGrabado s) => [
      for (final e in s.eventos)
        if (e.tipo == 'muestra' && '${e.datos['sonido'] ?? ''}'.isNotEmpty)
          (e.t, '${e.datos['sonido']}', (e.num_('g') ?? 0.5).clamp(0.0, 2.0)),
    ];

/// El ecualizador del plato a lo largo del set: [(t, eq)].
List<(double, EqPlato)> ecualizadoresDe(SetGrabado s, String plato) => [
      for (final e in s.eventos)
        if (e.plato == plato && e.tipo == 'eq') (e.t, EqPlato.deJson(e.datos)),
    ];

// ============================================================ capítulos y lista de temas

class CapituloSet {
  const CapituloSet({required this.inicio, required this.fin, required this.pista});
  final double inicio, fin;
  final PistaSet pista;
}

/// Desde cuánta ganancia se considera que una canción «se oye» (para los capítulos).
const umbralCapitulo = 0.2;

/// Un capítulo por canción, desde que empieza a OÍRSE (sonando y con volumen); el primero desde 0 y cada
/// uno hasta que empieza el siguiente.
List<CapituloSet> capitulosDe(SetGrabado s) {
  final entradas = <(double, int)>[];
  for (final plato in const ['a', 'b']) {
    final tramos = tramosDe(s, plato);
    final vols = volumenesDe(s, plato);
    double g(double t) {
      var x = 0.0;
      for (final (tv, gv) in vols) {
        if (tv <= t + 1e-9) {
          x = gv;
        } else {
          break;
        }
      }
      return x;
    }

    final vistas = <int>{};
    // momentos candidatos: inicios de tramo y cambios de volumen dentro de un tramo
    final momentos = <(double, int)>[
      for (final tr in tramos) (tr.desde, tr.pista),
      for (final (tv, _) in vols)
        for (final tr in tramos)
          if (tv >= tr.desde && tv < tr.hasta) (tv, tr.pista),
    ]..sort((x, y) => x.$1.compareTo(y.$1));
    // cada carga cuenta una vez: se marca la pista hasta que el plato carga otra
    int? anterior;
    for (final (t, p) in momentos) {
      if (p != anterior) vistas.remove(p);
      anterior = p;
      if (vistas.contains(p)) continue;
      if (g(t) >= umbralCapitulo) {
        vistas.add(p);
        entradas.add((t, p));
      }
    }
  }
  entradas.sort((x, y) => x.$1.compareTo(y.$1));
  final limpias = <(double, int)>[];
  for (final e in entradas) {
    if (limpias.isNotEmpty && limpias.last.$2 == e.$2) continue;
    limpias.add(e);
  }
  final caps = <CapituloSet>[];
  for (var i = 0; i < limpias.length; i++) {
    final p = s.pista(limpias[i].$2);
    if (p == null) continue;
    final inicio = i == 0 ? 0.0 : limpias[i].$1;
    final fin = i + 1 < limpias.length ? limpias[i + 1].$1 : s.duracion;
    if (fin - inicio < 0.5 && i + 1 < limpias.length) continue;
    caps.add(CapituloSet(inicio: inicio, fin: max(inicio + 0.001, fin), pista: p));
  }
  return caps;
}

String _reloj(double s) {
  final t = s.round();
  final h = t ~/ 3600, m = (t % 3600) ~/ 60, x = t % 60;
  final mm = m.toString().padLeft(2, '0'), ss = x.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// La lista de temas para compartir: «00:00 Artista – Título», una por línea.
String listaDeTemas(SetGrabado s) => [for (final c in capitulosDe(s)) '${_reloj(c.inicio)} ${c.pista.nombre}'].join('\n');

String _metaEscapar(String t) => t.replaceAllMapped(RegExp(r'[=;#\\\n]'), (m) => m[0] == '\n' ? ' ' : '\\${m[0]}');

/// El archivo de metadatos de ffmpeg (FFMETADATA1) con título, lista de temas y capítulos.
String metadatosFfmpeg(SetGrabado s, {String titulo = 'Set de Caudal'}) {
  final b = StringBuffer(';FFMETADATA1\n')
    ..writeln('title=${_metaEscapar(titulo)}')
    ..writeln('artist=Caudal · Platos')
    ..writeln('comment=${_metaEscapar(listaDeTemas(s).replaceAll('\n', ' · '))}');
  for (final c in capitulosDe(s)) {
    b
      ..writeln('[CHAPTER]')
      ..writeln('TIMEBASE=1/1000')
      ..writeln('START=${(c.inicio * 1000).round()}')
      ..writeln('END=${(c.fin * 1000).round()}')
      ..writeln('title=${_metaEscapar(c.pista.nombre)}');
  }
  return b.toString();
}

// ============================================================ plan del render (órdenes de ffmpeg)

enum FormatoSet {
  m4a('m4a', 'M4A (AAC)'),
  mp3('mp3', 'MP3');

  const FormatoSet(this.extension, this.nombre);
  final String extension;
  final String nombre;
}

/// Una pasada de ffmpeg: [argumentos] tal cual (sin shell), [fase] para la pantalla y [segundos] de audio
/// que produce (para repartir la barra de avance).
class PasoFfmpeg {
  const PasoFfmpeg(this.argumentos, {required this.fase, required this.segundos});
  final List<String> argumentos;
  final String fase;
  final double segundos;
}

/// Todo lo que hace falta para renderizar: archivos de texto que escribir antes ([archivos]: ruta →
/// contenido) y las pasadas de ffmpeg en orden. La última produce [salida].
class PlanRender {
  const PlanRender({required this.archivos, required this.pasos, required this.salida, required this.duracion});
  final Map<String, String> archivos;
  final List<PasoFfmpeg> pasos;
  final String salida;
  final double duracion;
}

/// Kbps para que un set de [segundos] quepa en [bytes] (p. ej. los 15 MB de la comunidad), con margen;
/// null si haría falta bajar de 48 kbps (se oiría mal: mejor compartirlo de otra forma).
int? kbpsParaTope(double segundos, int bytes, {int maximo = 192}) {
  if (segundos <= 0) return maximo;
  final k = (bytes * 8 * 0.92 / segundos / 1000).floor();
  if (k < 48) return null;
  return min(maximo, k);
}

/// Escapa un valor para ponerlo dentro de una opción de un filtro en `-filter_complex` (dos niveles:
/// el de las opciones y el del grafo).
String escaparEnFiltro(String v) {
  final uno = v.replaceAllMapped(RegExp(r"[\\':]"), (m) => '\\${m[0]}');
  return uno.replaceAllMapped(RegExp(r"[\\'\[\],;]"), (m) => '\\${m[0]}');
}

/// Lo que `atempo` adelanta los golpes (segundos de la salida), medido con clics a 0,92–1,08: 18 ms de
/// media (pico de energía ±8 ms tras compensar). El tramo se lee ese tanto antes.
const adelantoAtempo = 0.018;

String _comillasConcat(String ruta) => "'${ruta.replaceAll("'", r"'\''")}'";

String _n(double x, [int d = 6]) => x.toStringAsFixed(d);

/// Los filtros de tempo de un tramo: tono fijo = `atempo` (como el `scaletempo` de mpv); sin tono fijo =
/// cambiar la frecuencia de muestreo (como un vinilo, igual que mpv sin corrección de tono).
String filtroTempo(double v, bool tonoFijo) {
  if ((v - 1).abs() < 1e-5) return '';
  if (tonoFijo && v >= 0.5 && v <= 2.0) return 'atempo=${_n(v)}';
  return 'asetrate=${max(1, (hzRender * v).round())},aresample=$hzRender';
}

/// El plan para renderizar [s]. [origenes]: id de pista → archivo o enlace que ffmpeg pueda leer; los
/// enlaces (http) se copian antes a un archivo local en [carpeta] (los tramos los leen muchas veces).
/// [carpeta] es temporal (todo lo intermedio va ahí) y [salida] el archivo final. [muestras]: id de cada
/// sonido del sampler → su WAV (los golpes de sonidos que no estén ahí no suenan en el archivo).
PlanRender planRender(
  SetGrabado s, {
  required Map<int, String> origenes,
  required String carpeta,
  required String salida,
  FormatoSet formato = FormatoSet.m4a,
  int kbps = 192,
  String titulo = 'Set de Caudal',
  Map<String, String> muestras = const {},
}) {
  String ruta(String nombre) => '$carpeta/$nombre';
  final archivos = <String, String>{};
  final pasos = <PasoFfmpeg>[];
  final total = (s.duracion * hzRender).round();

  // 1) lo que viene por internet se baja una vez a un FLAC local
  final locales = <int, String>{};
  for (final e in origenes.entries) {
    if (e.value.startsWith('http')) {
      final r = ruta('pista_${e.key}.flac');
      pasos.add(PasoFfmpeg(
        ['-y', '-v', 'error', '-i', e.value, '-vn', '-ac', '2', '-ar', '$hzRender', '-c:a', 'flac', r],
        fase: 'Bajando «${s.pista(e.key)?.titulo ?? 'una canción'}»',
        segundos: s.pista(e.key)?.duracion ?? 0,
      ));
      locales[e.key] = r;
    } else {
      locales[e.key] = e.value;
    }
  }

  // 2) cada plato: un archivo por tramo (con el silencio de antes), luego una lista para concatenarlos
  final entradas = <String>[];
  var nEntradas = 0;
  final etiquetas = <String>[];
  final grafo = <String>[];
  for (final plato in const ['a', 'b']) {
    final tramos = tramosDe(s, plato);
    if (tramos.isEmpty) continue;
    final lista = StringBuffer('ffconcat version 1.0\n');
    var previo = 0;
    for (var k = 0; k < tramos.length; k++) {
      final tr = tramos[k];
      final origen = locales[tr.pista];
      final ini = (tr.desde * hzRender).round(), fin = (tr.hasta * hzRender).round();
      if (fin <= previo) continue;
      final hueco = max(0, ini - previo);
      final largo = fin - max(ini, previo);
      final archivo = ruta('${plato}_$k.flac');
      final tempo = filtroTempo(tr.v, tr.tonoFijo);
      final cadena = [
        'aresample=$hzRender',
        if (tempo.isNotEmpty) tempo,
        'aformat=sample_fmts=s16:sample_rates=$hzRender:channel_layouts=stereo',
        if (hueco > 0) 'adelay=delays=${hueco}S:all=1',
        'apad=whole_len=${hueco + largo}',
        'atrim=end_sample=${hueco + largo}',
      ].join(',');
      final necesita = tr.duracion * tr.v + 0.3;
      // atempo saca los golpes ~18 ms antes de tiempo (medido): se lee un poco antes para compensarlo
      final desde = max(0.0, tr.pos - (tempo.startsWith('atempo') ? adelantoAtempo * tr.v : 0));
      pasos.add(PasoFfmpeg(
        origen == null
            // sin de dónde leer: silencio del mismo largo (la pista falta, el set no se descuadra)
            ? ['-y', '-v', 'error', '-f', 'lavfi', '-i', 'anullsrc=r=$hzRender:cl=stereo', '-af', 'atrim=end_sample=${hueco + largo}',
                '-c:a', 'flac', archivo]
            : ['-y', '-v', 'error', '-ss', _n(desde), '-t', _n(necesita), '-i', origen, '-vn',
                '-af', cadena, '-c:a', 'flac', archivo],
        fase: 'Plato ${plato.toUpperCase()}: «${s.pista(tr.pista)?.titulo ?? ''}»',
        segundos: tr.duracion,
      ));
      lista.writeln('file ${_comillasConcat(archivo)}');
      previo = fin;
    }
    final rutaLista = ruta('plato_$plato.txt');
    archivos[rutaLista] = lista.toString();

    // volumen y ecualizador en el tiempo del set, con los mismos nombres de filtro que en vivo
    final vols = volumenesDe(s, plato);
    final eqs = ecualizadoresDe(s, plato);
    var g0 = 0.0;
    var eq0 = const EqPlato();
    final ordenes = <double, List<String>>{};
    for (final (t, g) in vols) {
      if (t <= 1e-6) {
        g0 = g;
      } else {
        (ordenes[t] ??= []).add('volume@v$plato volume ${_n(g)}');
      }
    }
    var eqAntes = const EqPlato();
    for (final (t, eq) in eqs) {
      if (t <= 1e-6) {
        eq0 = eq;
        eqAntes = eq;
        continue;
      }
      for (final (orden, valor, filtro) in ordenesEqPlato(plato, eqAntes, eq)) {
        (ordenes[t] ??= []).add('$filtro $orden $valor');
      }
      eqAntes = eq;
    }
    final tiempos = ordenes.keys.toList()..sort();
    final comandos = StringBuffer();
    for (final t in tiempos) {
      comandos.writeln('${_n(t, 4)} ${ordenes[t]!.join(', ')};');
    }
    final rutaOrdenes = ruta('ordenes_$plato.txt');
    archivos[rutaOrdenes] = comandos.toString();
    final i = nEntradas++;
    entradas.addAll(['-f', 'concat', '-safe', '0', '-i', rutaLista]);
    final cadena = [
      if (tiempos.isNotEmpty) "asendcmd=f=${escaparEnFiltro(rutaOrdenes)}",
      ...piezasEqPlato(plato, eq0),
      'volume@v$plato=volume=${_n(g0)}:precision=float',
      'apad=whole_len=$total',
      'atrim=end_sample=$total',
    ].join(',');
    grafo.add('[$i:a]$cadena[d$plato]');
    etiquetas.add('[d$plato]');
  }

  // 3) el sampler: cada sonido usado entra una vez y se reparte (asplit) en un golpe por vez, cada uno
  // retrasado a su momento exacto (en muestras) y con su volumen
  final golpes = [for (final m in muestrasDe(s)) if (muestras.containsKey(m.$2) && m.$1 < s.duracion) m]
      .take(maxMuestrasRender)
      .toList();
  if (golpes.isNotEmpty) {
    final porSonido = <String, List<(double, double)>>{};
    for (final (t, id, g) in golpes) {
      (porSonido[id] ??= []).add((t, g));
    }
    final ramas = <String>[];
    var r = 0;
    for (final e in porSonido.entries) {
      final k = nEntradas++;
      entradas.addAll(['-i', muestras[e.key]!]);
      final n = e.value.length;
      final nombres = [for (var j = 0; j < n; j++) '[m${k}_$j]'];
      grafo.add('[$k:a]aresample=$hzRender,aformat=sample_fmts=fltp:sample_rates=$hzRender:channel_layouts=stereo,'
          '${n == 1 ? 'anull' : 'asplit=$n'}${nombres.join()}');
      for (var j = 0; j < n; j++) {
        final (t, g) = e.value[j];
        final retraso = (t * hzRender).round();
        grafo.add('${nombres[j]}${retraso > 0 ? 'adelay=delays=${retraso}S:all=1,' : ''}volume=${_n(g)}[s$r]');
        ramas.add('[s$r]');
        r++;
      }
    }
    grafo.add(ramas.length == 1 ? '${ramas.single}anull[dm]' : '${ramas.join()}amix=inputs=${ramas.length}:normalize=0:duration=longest[dm]');
    etiquetas.add('[dm]');
  }

  // 4) metadatos con capítulos y la mezcla final
  final rutaMeta = ruta('metadatos.txt');
  archivos[rutaMeta] = metadatosFfmpeg(s, titulo: titulo);
  final String fuente;
  if (etiquetas.isEmpty) {
    fuente = 'anullsrc=r=$hzRender:cl=stereo,atrim=end_sample=${max(1, total)}[o]';
  } else {
    final mezcla = etiquetas.length == 1
        ? '${etiquetas.single}anull'
        : '${etiquetas.join()}amix=inputs=${etiquetas.length}:normalize=0:duration=longest';
    fuente = '${grafo.join(';')};$mezcla,alimiter=limit=0.977:level=0:attack=2:release=40,'
        'apad=whole_len=$total,atrim=end_sample=$total[o]';
  }
  final codec = formato == FormatoSet.mp3
      ? ['-c:a', 'libmp3lame', '-b:a', '${kbps}k', '-id3v2_version', '3']
      : ['-c:a', 'aac', '-b:a', '${kbps}k', '-movflags', '+faststart'];
  pasos.add(PasoFfmpeg(
    [
      '-y', '-v', 'error', ...entradas,
      '-f', 'ffmetadata', '-i', rutaMeta,
      '-filter_complex', fuente,
      '-map', '[o]', '-map_metadata', '$nEntradas', '-map_chapters', '$nEntradas',
      '-ar', '$hzRender', '-ac', '2', ...codec, salida,
    ],
    fase: 'Mezclando y guardando',
    segundos: s.duracion,
  ));
  return PlanRender(archivos: archivos, pasos: pasos, salida: salida, duracion: s.duracion);
}
