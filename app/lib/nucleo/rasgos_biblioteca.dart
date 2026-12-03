/// Lo que se sabe de cada canción de tu biblioteca, junto en un solo lugar: si te gusta, si está
/// descargada, artista, género, ánimo, tempo y energía (del análisis del DJ, solo se lee), veces
/// escuchada, última escucha, cuándo la añadiste, duración y de dónde viene.
///
/// Lo usan las listas inteligentes, la búsqueda por ánimo y el «Ordenar» del modo selección.
/// Mismas cuentas que Caudal Escritorio (escritorio/descargador/rasgos_biblioteca.py).
library;

import 'coleccion.dart';
import 'generos.dart';
import 'recomendador.dart' show Rasgos;
import 'ritmo.dart';

const fuentes = <(String, String)>[
  ('archivo', 'Archivo en tu teléfono'),
  ('youtube', 'YouTube'),
  ('soundcloud', 'SoundCloud'),
  ('otra', 'Otra'),
];

/// Clave del estado donde el analizador de ritmo guarda lo medido (solo se lee).
const claveCacheRitmo = 'ritmo_cache';

/// 'archivo' (descargada o importada), 'youtube', 'soundcloud' u 'otra'.
String fuenteDe(Json p) {
  final clave = '${p['clave'] ?? ''}';
  if (clave.startsWith('local:') || '${p['archivo'] ?? ''}'.isNotEmpty) return 'archivo';
  if (clave.startsWith('yt:') || '${p['video_id'] ?? ''}'.isNotEmpty) return 'youtube';
  if (clave.startsWith('sc:') || '${p['url'] ?? ''}'.contains('soundcloud')) return 'soundcloud';
  return 'otra';
}

String _artistaDe(Json p) {
  final a = '${p['artista'] ?? ''}';
  if (a.isNotEmpty) return a;
  final lista = p['artistas'];
  if (lista is List) {
    return lista.map((x) => x is Map ? '${x['nombre'] ?? ''}' : '').join(', ');
  }
  return '';
}

/// Los rasgos de una pista (mapa plano, con los mismos nombres que escritorio).
/// Fechas en segundos desde 1970, como guarda la colección.
Json rasgosDe(Json p,
    {bool meGusta = false,
    bool descargada = false,
    AnalisisRitmo? analisis,
    int reproducciones = 0,
    double? ultimaEscucha,
    double? agregada,
    String? camelot}) {
  final bpm = analisis != null && analisis.valido ? analisis.bpm : null;
  // un tempo escrito a mano sin análisis no trae energía medida (vendría el 0,5 por defecto)
  final energia = analisis != null && (analisis.barras.isNotEmpty || !analisis.manual) ? analisis.energia : null;
  final dur = p['duracion'];
  final duracion = dur is num ? dur.toInt() : int.tryParse('${dur ?? ''}');
  return {
    'clave': '${p['clave'] ?? ''}',
    'titulo': '${p['titulo'] ?? ''}',
    'artista': _artistaDe(p),
    'me_gusta': meGusta,
    'descargada': descargada,
    'genero': generoDe(p) ?? '',
    'animo': Rasgos.animoDe('${p['titulo'] ?? ''} ${p['artista'] ?? ''}'),
    'bpm': bpm,
    // solo si el análisis la trae («8A»…); vacío = no se sabe (hoy la app no la mide)
    'tonalidad': (camelot ?? '').trim().isEmpty ? null : camelot!.trim().toUpperCase(),
    'energia': energia,
    'reproducciones': reproducciones,
    'ultima_escucha': ultimaEscucha,
    'agregada': agregada,
    'duracion': (duracion ?? 0) > 0 ? duracion : null,
    'fuente': fuenteDe(p),
  };
}

double? _menor(Iterable<double?> fechas) {
  final validas = fechas.whereType<double>().where((x) => x > 0).toList();
  if (validas.isEmpty) return null;
  return validas.reduce((a, b) => a < b ? a : b);
}

double? _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');

/// Tonalidad Camelot cruda del análisis, si la trae (`camelot`, `tonalidad`…); vacío = no se sabe.
String? camelotDe(Object? crudo) {
  if (crudo is! Map) return null;
  for (final k in const ['camelot', 'tonalidad', 'clave_camelot']) {
    final v = '${crudo[k] ?? ''}'.trim();
    if (v.isNotEmpty) return v.toUpperCase();
  }
  return null;
}

final Map<String, String> _camelots = {};

/// Lo medido por el analizador de ritmo, por clave (solo lectura). Se lee lo que haya, sin
/// exigir una versión fija: los campos que no existen quedan como «no se sabe».
Future<Map<String, AnalisisRitmo>> leerCacheRitmo(Coleccion col) async {
  final salida = <String, AnalisisRitmo>{};
  _camelots.clear();
  try {
    final d = await col.estado(claveCacheRitmo);
    if (d is Map) {
      for (final e in d.entries) {
        final a = AnalisisRitmo.deJson(e.value);
        if (a != null) salida['${e.key}'] = a;
        final cam = camelotDe(e.value);
        if (cam != null) _camelots['${e.key}'] = cam;
      }
    }
  } catch (_) {}
  return salida;
}

String? _camelotDe(Json p) =>
    _camelots['${p['clave'] ?? ''}'] ?? _camelots['${p['video_id'] ?? ''}'] ?? _camelots['yt:${p['video_id'] ?? ''}'];

class _Datos {
  _Datos(this.cache, this.gustan, this.agregadas, this.escuchas, this.descargas);
  final Map<String, AnalisisRitmo> cache;
  final Map<String, double?> gustan;
  final Map<String, double?> agregadas;
  final Map<String, (int, double?)> escuchas;
  final Map<int, double?> descargas; // id de descarga -> fecha
}

Future<_Datos> _leerDatos(Coleccion col, [List<String>? claves]) async {
  final cache = await leerCacheRitmo(col);
  final gustan = <String, double?>{}, agregadas = <String, double?>{};
  final escuchas = <String, (int, double?)>{};
  Future<void> tanda(String? filtro, List<Object?>? args) async {
    final donde = filtro == null ? '' : ' WHERE clave IN ($filtro)';
    for (final f in await col.db.rawQuery('SELECT clave, fecha FROM me_gusta$donde', args)) {
      gustan['${f['clave']}'] = _num(f['fecha']);
    }
    for (final f in await col.db.rawQuery(
        'SELECT clave, MIN(agregada) a FROM lista_items$donde GROUP BY clave', args)) {
      agregadas['${f['clave']}'] = _num(f['a']);
    }
    for (final f in await col.db.rawQuery(
        'SELECT clave, COUNT(*) n, MAX(fecha) u FROM reproducciones$donde GROUP BY clave', args)) {
      escuchas['${f['clave']}'] = ((f['n'] as num?)?.toInt() ?? 0, _num(f['u']));
    }
  }

  if (claves == null) {
    await tanda(null, null);
  } else {
    for (var i = 0; i < claves.length; i += 400) {
      final parte = claves.sublist(i, i + 400 > claves.length ? claves.length : i + 400);
      await tanda(List.filled(parte.length, '?').join(','), parte);
    }
  }
  final descargas = <int, double?>{};
  for (final f in await col.db.rawQuery('SELECT id, fecha FROM descargas')) {
    final id = (f['id'] as num?)?.toInt();
    if (id != null) descargas[id] = _num(f['fecha']);
  }
  return _Datos(cache, gustan, agregadas, escuchas, descargas);
}

AnalisisRitmo? _analisisDe(Map<String, AnalisisRitmo> cache, Json p) =>
    cache['${p['clave'] ?? ''}'] ?? cache['${p['video_id'] ?? ''}'] ?? cache['yt:${p['video_id'] ?? ''}'];

/// [(pista, rasgos)] de todo lo tuyo: descargas de audio, Tus me gusta y tus listas, sin repetir.
/// Lee la colección y lo ya medido por el analizador de ritmo (sin calcular nada nuevo).
Future<List<(Json, Json)>> biblioteca(Coleccion col) async {
  final d = await _leerDatos(col);
  final vistas = <String>{};
  final salida = <(Json, Json)>[];
  void poner(Json p, [double? fecha]) {
    final c = '${p['clave'] ?? ''}';
    if (c.isEmpty || !vistas.add(c)) return;
    final (n, ultima) = d.escuchas[c] ?? (0, null);
    final descargada = '${p['archivo'] ?? ''}'.isNotEmpty || col.estaDescargada(p);
    salida.add((
      p,
      rasgosDe(p,
          meGusta: d.gustan.containsKey(c),
          descargada: descargada,
          analisis: _analisisDe(d.cache, p),
          camelot: _camelotDe(p),
          reproducciones: n,
          ultimaEscucha: ultima,
          agregada: _menor([fecha, d.gustan[c], d.agregadas[c]])),
    ));
  }

  for (final p in await col.descargadas(soloAudio: true)) {
    poner(p, _num(p['fecha']) ?? d.descargas[(p['descarga_id'] as num?)?.toInt()]);
  }
  for (final p in await col.listaMeGusta()) {
    poner(p);
  }
  for (final l in await col.listas()) {
    final id = (l['id'] as num?)?.toInt();
    if (id == null) continue;
    for (final p in await col.pistasDeLista(id)) {
      poner(p);
    }
  }
  return salida;
}

/// Rasgos de unas pistas cualquiera (las de una lista, resultados de búsqueda…), para ordenar.
Future<List<Json>> rasgosDePistas(Coleccion col, List<Json> pistas) async {
  final claves = [for (final p in pistas) if ('${p['clave'] ?? ''}'.isNotEmpty) '${p['clave']}'];
  _Datos d;
  try {
    d = await _leerDatos(col, claves);
  } catch (_) {
    // sin base a mano (o cerrada): se ordena igual con lo que trae cada pista
    d = _Datos({}, {}, {}, {}, {});
  }
  return [
    for (final p in pistas)
      () {
        final c = '${p['clave'] ?? ''}';
        final (n, ultima) = d.escuchas[c] ?? (0, null);
        return rasgosDe(p,
            meGusta: d.gustan.containsKey(c),
            descargada: '${p['archivo'] ?? ''}'.isNotEmpty,
            analisis: _analisisDe(d.cache, p),
            camelot: _camelotDe(p),
            reproducciones: n,
            ultimaEscucha: ultima,
            agregada: _menor([
              c.startsWith('local:') ? (_num(p['fecha']) ?? d.descargas[(p['descarga_id'] as num?)?.toInt()]) : null,
              d.gustan[c],
              d.agregadas[c],
            ]));
      }(),
  ];
}
