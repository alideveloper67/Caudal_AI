/// Arreglar las etiquetas de lo descargado con MusicBrainz. Mismas reglas que Caudal Escritorio
/// (escritorio/descargador/etiquetas_musicbrainz.py).
///
/// * Se busca la grabación en MusicBrainz con SOLO título, artista y duración (nada más sale del
///   teléfono), a 1 petición por segundo y con un User-Agent que dice quiénes somos, como piden.
/// * De sus lanzamientos se elige el más «original» (oficial, álbum antes que recopilatorio, el más
///   antiguo) y la carátula grande sale del Cover Art Archive.
/// * Se escribe con ffmpeg copiando el audio tal cual (`-c copy`): el sonido no se toca. El archivo
///   nuevo se escribe aparte, se comprueba (mismo audio, misma duración, mismas etiquetas) y solo
///   entonces reemplaza al original; el original queda guardado para poder deshacer.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:http/http.dart' as http;

import 'coleccion.dart';
import 'huella_acustica.dart' show plano;

const userAgentMusicBrainz = 'Caudal/1.0 ( https://github.com/alideveloper67/Caudal_AI )';
const apiMusicBrainz = 'https://musicbrainz.org/ws/2/recording';
const coverArtArchive = 'https://coverartarchive.org';
const claveRespaldos = 'etiquetas_respaldos';
const formatosAudio = {'.mp3', '.m4a', '.mp4', '.flac', '.ogg', '.opus', '.wav', '.aac', '.webm', '.mka', '.wma'};
const conPortada = {'.mp3', '.m4a', '.mp4', '.flac'}; // ffmpeg puede incrustar la carátula aquí
const sinEtiquetas = {'.aac'}; // ADTS suelto: no guarda etiquetas

/// Los campos que se enseñan antes/después.
const camposEtiquetas = [
  ('titulo', 'Título'), ('artista', 'Artista'), ('album', 'Álbum'), ('anio', 'Año'), ('pista', 'N.º de pista'),
];

// ================================================================ turno: 1 petición por segundo

/// Una petición por segundo para todo Caudal (lo que pide MusicBrainz).
class TurnoMusicBrainz {
  TurnoMusicBrainz._();
  static DateTime _ultima = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<void> _cola = Future.value();

  /// Para las pruebas: olvidar la última petición.
  static void reiniciar() => _ultima = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<void> esperar([Duration intervalo = const Duration(milliseconds: 1050)]) {
    final turno = _cola.then((_) async {
      final falta = _ultima.add(intervalo).difference(DateTime.now());
      if (falta > Duration.zero) await Future<void>.delayed(falta);
      _ultima = DateTime.now();
    });
    _cola = turno.catchError((_) {});
    return turno;
  }
}

// ================================================================ qué se pregunta

final _adornos = RegExp(
    r'\s*[\(\[][^\)\]]*(official|oficial|video|vídeo|lyrics?|letra|audio|hd|hq|4k|mv|visualizer|'
    r'remaster(ed)?|explicit|clean|en vivo|live|videoclip|clip)[^\)\]]*[\)\]]',
    caseSensitive: false);
final _sobraArtista = RegExp(r'\s*(-\s*topic|vevo|official|oficial)\s*$', caseSensitive: false);
final _featParentesis = RegExp(r'\s*[\(\[]\s*(feat|ft)\.?[^\)\]]*[\)\]]', caseSensitive: false);
final _featSuelto = RegExp(r'\s+(feat|ft)\.?\s+.*$', caseSensitive: false);

String _plano(Object? t) => plano('${t ?? ''}').replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// (título, artista) listos para preguntar: sin «(Official Video)», «Artista - Título» separado
/// y sin el «- Topic» de los canales de YouTube.
(String, String) limpiar(Object? titulo, Object? artista) {
  var t = '${titulo ?? ''}'.replaceAll(_adornos, '').trim();
  var a = '${artista ?? ''}'.replaceAll(_sobraArtista, '').trim();
  final i = t.indexOf(' - ');
  if (i >= 0) {
    final izq = t.substring(0, i).trim(), der = t.substring(i + 3).trim();
    if (a.isEmpty || _plano(izq).contains(_plano(a)) || _plano(a).contains(_plano(izq))) {
      a = a.isEmpty ? izq : a;
      t = der;
    }
  }
  t = t.replaceAll(_featParentesis, '').trim();
  t = t.replaceAll(_featSuelto, '').trim();
  return (t, a);
}

String _lucene(String t) => t.replaceAllMapped(RegExp(r'([+\-&|!(){}\[\]^"~*?:\\/])'), (m) => '\\${m[1]}');

/// La consulta de búsqueda (Lucene) para MusicBrainz.
String consulta(Object? titulo, Object? artista, [num duracion = 0]) {
  final (t, a) = limpiar(titulo, artista);
  final partes = ['recording:"${_lucene(t)}"'];
  if (a.isNotEmpty) partes.add('artist:"${_lucene(a)}"');
  if (duracion > 20) {
    final ms = (duracion * 1000).toInt();
    partes.add('dur:[${ms - 4000} TO ${ms + 4000}]');
  }
  return partes.join(' AND ');
}

Uri urlBusqueda(Object? titulo, Object? artista, [num duracion = 0, int limite = 25]) =>
    Uri.parse(apiMusicBrainz).replace(queryParameters: {
      'query': consulta(titulo, artista, duracion),
      'fmt': 'json',
      'limit': '$limite',
    });

// ================================================================ leer la respuesta

int? _anio(Object? fecha) {
  final m = RegExp(r'^(\d{4})').firstMatch('${fecha ?? ''}');
  return m == null ? null : int.parse(m.group(1)!);
}

Map _mapa(Object? v) => v is Map ? v : const {};
List _lista(Object? v) => v is List ? v : const [];

String _artista(Object? credito) => _lista(credito)
    .map((c) {
      final m = _mapa(c);
      final nombre = '${m['name'] ?? ''}'.isNotEmpty ? '${m['name']}' : '${_mapa(m['artist'])['name'] ?? ''}';
      return '$nombre${m['joinphrase'] ?? ''}';
    })
    .join()
    .trim();

/// Cuanto menos, mejor: oficial, álbum, sin «recopilatorio/en vivo», el más antiguo.
double _puntosLanzamiento(Map r) {
  final grupo = _mapa(r['release-group']);
  final tipo = '${grupo['primary-type'] ?? ''}'.toLowerCase();
  final secundarios = [for (final s in _lista(grupo['secondary-types'])) '$s'.toLowerCase()];
  var puntos = 0.0;
  if ('${r['status'] ?? ''}'.toLowerCase() != 'official') puntos += 100;
  puntos += const {'album': 0, 'ep': 10, 'single': 20}[tipo] ?? 30;
  if (secundarios.contains('compilation')) puntos += 40;
  if (secundarios.contains('live')) puntos += 60;
  if (secundarios.isNotEmpty && !secundarios.contains('compilation') && !secundarios.contains('live')) {
    puntos += 25; // banda sonora, remix…
  }
  final anio = _anio(r['date']);
  puntos += anio != null ? (anio - 1900) / 1000 : 0.5;
  return puntos;
}

int? _entero(Object? v) => v == null ? null : int.tryParse('$v'.trim());

/// (número, total) de la canción dentro del lanzamiento.
(int?, int?) _pistaEn(Map r) {
  for (final mm in _lista(r['media'])) {
    final m = _mapa(mm);
    final pistas = _lista(m['track']).isNotEmpty ? _lista(m['track']) : _lista(m['tracks']);
    if (pistas.isEmpty) continue;
    final p0 = _mapa(pistas[0]);
    final offset = m['track-offset'];
    int? numero;
    // «number» puede ser «B1» en un vinilo: entonces vale la posición en el disco
    for (final v in [p0['number'], p0['position'], offset is int ? offset + 1 : null]) {
      numero = _entero(v);
      if (numero != null) break;
    }
    final total = m['track-count'];
    return (numero, total == null || total == 0 ? null : _entero(total));
  }
  return (null, null);
}

final _otraVersion = RegExp(
    r'karaoke|instrumental|en vivo|live|remix|cover|demo|acoustic|acústic|'
    r'5\.1|mix|edit|version|versión|tribute|tributo|cappella|sped up|slowed',
    caseSensitive: false);

void _ordenEstable<T>(List<T> l, int Function(T, T) cmp) {
  final conIndice = [for (var i = 0; i < l.length; i++) (i, l[i])];
  conIndice.sort((a, b) {
    final c = cmp(a.$2, b.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  for (var i = 0; i < l.length; i++) {
    l[i] = conIndice[i].$2;
  }
}

double _r3(double v) => (v * 1000).round() / 1000;

/// Las propuestas (de más a menos fiable) de una respuesta de /ws/2/recording en JSON:
/// [{titulo, artista, album, artista_album, anio, pista, pistas, mbid, lanzamiento, grupo,
///   portada, portada_grupo, confianza 0..1, duracion}].
///
/// Muchas grabaciones salen con puntuación 100 (la misma canción en recopilatorios, karaokes…):
/// a igual confianza gana la que tiene un lanzamiento más «original» y más antiguo, y se castiga
/// la grabación marcada como karaoke, en vivo, remix… salvo que el título pedido lo diga.
List<Json> interpretar(Object? datos, [num duracion = 0, String titulo = '', String artista = '']) {
  final pedido = titulo.isNotEmpty ? limpiar(titulo, artista).$1 : '';
  final pedidoOtra = _otraVersion.hasMatch(titulo);
  final salida = <(Json, double)>[];
  for (final recCrudo in _lista(_mapa(datos)['recordings'])) {
    final rec = _mapa(recCrudo);
    var puntos = ((rec['score'] as num?) ?? 0) / 100.0;
    final largo = ((rec['length'] as num?) ?? 0) / 1000.0;
    if (duracion != 0 && largo != 0) {
      final dif = (largo - duracion).abs();
      if (dif > 10) continue; // otra grabación (otra duración)
      puntos *= dif <= 3 ? 1.0 : 0.85;
    } else if (duracion != 0) {
      puntos *= 0.9;
    }
    final tituloRec = '${rec['title'] ?? ''}';
    if (pedido.isNotEmpty && !_plano(tituloRec).contains(_plano(pedido)) && !_plano(pedido).contains(_plano(tituloRec))) {
      puntos *= 0.8;
    }
    final desambiguacion = '${rec['disambiguation'] ?? ''} $tituloRec';
    var castigo = 0.0;
    if (_otraVersion.hasMatch(desambiguacion) && !pedidoOtra) {
      puntos *= 0.7;
      castigo = 80;
    }
    final lanzamientos = [for (final l in _lista(rec['releases'])) _mapa(l)];
    _ordenEstable(lanzamientos, (a, b) => _puntosLanzamiento(a).compareTo(_puntosLanzamiento(b)));
    final r = lanzamientos.isNotEmpty ? lanzamientos.first : const {};
    final (numPista, total) = _pistaEn(r);
    final grupo = '${_mapa(r['release-group'])['id'] ?? ''}';
    final anio = _anio(r['date']) ?? _anio(rec['first-release-date']);
    final estreno = _anio(rec['first-release-date']) ?? anio ?? 2100;
    final calidad = (r.isNotEmpty ? _puntosLanzamiento(r) : 200) + castigo;
    final id = '${r['id'] ?? ''}';
    final conf = puntos > 1.0 ? 1.0 : puntos;
    salida.add((
      {
        'titulo': tituloRec,
        'artista': _artista(rec['artist-credit']),
        'album': '${r['title'] ?? ''}',
        'artista_album': _artista(r['artist-credit']).isNotEmpty ? _artista(r['artist-credit']) : _artista(rec['artist-credit']),
        'anio': anio,
        'pista': numPista,
        'pistas': total,
        'mbid': '${rec['id'] ?? ''}',
        'lanzamiento': id,
        'grupo': grupo,
        'portada': id.isNotEmpty ? '$coverArtArchive/release/$id/front-1200' : '',
        'portada_grupo': grupo.isNotEmpty ? '$coverArtArchive/release-group/$grupo/front-1200' : '',
        'confianza': _r3(conf),
        'duracion': largo,
      },
      (1.0 - conf) * 200 + calidad + (estreno - 1900) / 50.0,
    ));
  }
  _ordenEstable(salida, (a, b) => a.$2.compareTo(b.$2));
  return [for (final x in salida) x.$1];
}

bool esFiable(Json? propuesta, [double minimo = 0.85]) =>
    propuesta != null && ((propuesta['confianza'] as num?) ?? 0) >= minimo;

// ================================================================ internet

/// Una petición GET: (código, cuerpo en bytes). Se inyecta en las pruebas.
typedef PedirGet = Future<(int, Uint8List)> Function(Uri url);

Future<(int, Uint8List)> _pedirReal(Uri url) async {
  final r = await http.get(url, headers: {'User-Agent': userAgentMusicBrainz, 'Accept': 'application/json'})
      .timeout(const Duration(seconds: 30));
  return (r.statusCode, r.bodyBytes);
}

/// Propuestas de MusicBrainz para una canción (solo viaja título, artista y duración).
Future<List<Json>> buscarEnMusicBrainz(String titulo, String artista, num duracion,
    {PedirGet? pedir, Future<void> Function()? esperarTurno, Future<void> Function(Duration)? dormir}) async {
  final get = pedir ?? _pedirReal;
  final turno = esperarTurno ?? TurnoMusicBrainz.esperar;
  final pausa = dormir ?? (d) => Future<void>.delayed(d);
  for (var intento = 0; intento < 3; intento++) {
    await turno();
    final (codigo, cuerpo) = await get(urlBusqueda(titulo, artista, duracion));
    if (codigo == 503 && intento < 2) {
      await pausa(Duration(seconds: 2 + intento * 2)); // demasiado rápido: esperar y repetir
      continue;
    }
    if (codigo >= 400) throw HttpException('MusicBrainz respondió $codigo');
    return interpretar(jsonDecode(utf8.decode(cuerpo)), duracion, titulo, artista);
  }
  return [];
}

/// Los bytes de la carátula grande (JPEG/PNG) del lanzamiento o de su grupo, o null.
Future<Uint8List?> bajarPortada(Json propuesta, {PedirGet? pedir, Future<void> Function()? esperarTurno}) async {
  final get = pedir ?? _pedirReal;
  final turno = esperarTurno ?? TurnoMusicBrainz.esperar;
  for (final url in [propuesta['portada'], propuesta['portada_grupo']]) {
    if ('${url ?? ''}'.isEmpty) continue;
    await turno();
    try {
      final (codigo, b) = await get(Uri.parse('$url'));
      if (codigo == 200 && b.length > 3 && (_esJpeg(b) || _esPng(b))) return b;
    } catch (_) {}
  }
  return null;
}

bool _esJpeg(List<int> b) => b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
bool _esPng(List<int> b) => b.length >= 3 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E;

// ================================================================ leer y escribir con ffmpeg

/// Lo que se necesita de ffmpeg/ffprobe (el de la app, o uno de mentira en las pruebas).
abstract class HerramientasAudio {
  /// Ejecuta ffmpeg con [args]; true si terminó bien.
  Future<bool> ffmpeg(List<String> args);

  /// La salida JSON de ffprobe (-show_format -show_streams) de un archivo, o null.
  Future<Json?> sondear(String archivo);
}

/// ffmpeg_kit, el que ya trae la app.
class HerramientasFfmpegKit implements HerramientasAudio {
  const HerramientasFfmpegKit();

  @override
  Future<bool> ffmpeg(List<String> args) async {
    final s = await FFmpegKit.executeWithArguments(args);
    return ReturnCode.isSuccess(await s.getReturnCode());
  }

  @override
  Future<Json?> sondear(String archivo) async {
    try {
      final s = await FFprobeKit.executeWithArguments(
          ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', archivo]);
      if (!ReturnCode.isSuccess(await s.getReturnCode())) return null;
      final texto = await s.getOutput() ?? '';
      final i = texto.indexOf('{');
      if (i < 0) return null;
      return Map<String, dynamic>.from(jsonDecode(texto.substring(i)) as Map);
    } catch (_) {
      return null;
    }
  }
}

/// {etiquetas, audio: {codec, hz, canales}, duracion, portada: bool} o null.
Future<Json?> leerArchivo(String archivo, HerramientasAudio h) async {
  final d = await h.sondear(archivo);
  if (d == null) return null;
  final fmt = _mapa(d['format']);
  final etiquetas = <String, String>{
    for (final e in _mapa(fmt['tags']).entries) '${e.key}'.toLowerCase(): '${e.value}',
  };
  final streams = [for (final s in _lista(d['streams'])) _mapa(s)];
  final audio = streams.where((s) => s['codec_type'] == 'audio').firstOrNull;
  for (final s in streams) {
    if (s['codec_type'] == 'audio') {
      // ogg/opus: las etiquetas van en la pista
      for (final e in _mapa(s['tags']).entries) {
        etiquetas.putIfAbsent('${e.key}'.toLowerCase(), () => '${e.value}');
      }
    }
  }
  final portada = streams.any((s) {
    final disp = _mapa(s['disposition'])['attached_pic'];
    return s['codec_type'] == 'video' && disp != null && disp != 0 && disp != false;
  });
  return {
    'etiquetas': etiquetas,
    'audio': audio == null
        ? null
        : {'codec': audio['codec_name'], 'hz': audio['sample_rate'], 'canales': audio['channels']},
    'duracion': double.tryParse('${fmt['duration'] ?? 0}') ?? 0.0,
    'portada': portada,
  };
}

/// Lo que el archivo dice hoy, con los nombres de Caudal.
Future<Json> etiquetasActuales(String archivo, HerramientasAudio h) async {
  final info = await leerArchivo(archivo, h) ?? const {};
  final e = (info['etiquetas'] as Map?) ?? const {};
  final pista = '${e['track'] ?? ''}';
  return {
    'titulo': '${e['title'] ?? ''}',
    'artista': '${e['artist'] ?? ''}',
    'album': '${e['album'] ?? ''}',
    'anio': _anio(e['date'] ?? e['year']),
    'pista': _entero(pista.split('/').first),
    'portada': info['portada'] == true,
  };
}

bool _hay(Object? v) => v != null && '$v'.isNotEmpty && v != 0 && v != false;

/// Pares -metadata de ffmpeg para los campos que cambian.
List<String> metadatos(Json cambios) {
  final s = <String>[];
  if (_hay(cambios['titulo'])) s.addAll(['-metadata', 'title=${cambios['titulo']}']);
  if (_hay(cambios['artista'])) s.addAll(['-metadata', 'artist=${cambios['artista']}']);
  if (_hay(cambios['album'])) s.addAll(['-metadata', 'album=${cambios['album']}']);
  if (_hay(cambios['artista_album'])) s.addAll(['-metadata', 'album_artist=${cambios['artista_album']}']);
  if (_hay(cambios['anio'])) s.addAll(['-metadata', 'date=${cambios['anio']}']);
  if (_hay(cambios['pista'])) {
    final total = _hay(cambios['pistas']) ? '/${cambios['pistas']}' : '';
    s.addAll(['-metadata', 'track=${cambios['pista']}$total']);
  }
  return s;
}

String extensionDe(String ruta) {
  final nombre = ruta.split(RegExp(r'[\\/]')).last;
  final i = nombre.lastIndexOf('.');
  return i <= 0 ? '' : nombre.substring(i).toLowerCase();
}

/// Los argumentos de ffmpeg que reescriben las etiquetas copiando el audio sin recomprimir.
List<String> comando(String origen, String destino, Json cambios, [String? portada]) {
  final ext = extensionDe(origen);
  final cmd = ['-hide_banner', '-nostdin', '-loglevel', 'error', '-y', '-i', origen];
  if (portada != null && conPortada.contains(ext)) {
    cmd.addAll(['-i', portada, '-map', '0:a', '-map', '1:0', '-c', 'copy',
      '-disposition:v:0', 'attached_pic', '-metadata:s:v', 'title=Album cover',
      '-metadata:s:v', 'comment=Cover (front)']);
  } else {
    cmd.addAll(conPortada.contains(ext)
        ? ['-map', '0:a', '-map', '0:v?', '-c', 'copy']
        : ['-map', '0:a', '-c', 'copy']);
  }
  cmd.addAll(['-map_metadata', '0', ...metadatos(cambios)]);
  if (ext == '.mp3') cmd.addAll(['-id3v2_version', '3']);
  if (ext == '.m4a' || ext == '.mp4') cmd.addAll(['-movflags', '+faststart']);
  if (ext == '.ogg' || ext == '.opus') {
    // en Ogg las etiquetas viven en la pista de audio: se escriben ahí también
    cmd.addAll([for (final x in metadatos(cambios)) x == '-metadata' ? '-metadata:s:a:0' : x]);
  }
  cmd.add(destino);
  return cmd;
}

/// MD5 de los paquetes de audio (sin decodificar): igual antes y después si no se tocó el sonido.
Future<String?> huellaAudio(String archivo, HerramientasAudio h) async {
  final salida = File('$archivo.caudal-md5.txt');
  try {
    final ok = await h.ffmpeg(['-hide_banner', '-nostdin', '-loglevel', 'error', '-y', '-i', archivo,
      '-map', '0:a:0', '-c', 'copy', '-f', 'md5', salida.path]);
    if (!ok || !await salida.exists()) return null;
    final t = (await salida.readAsString()).trim();
    return t.isEmpty ? null : t;
  } catch (_) {
    return null;
  } finally {
    try {
      if (await salida.exists()) await salida.delete();
    } catch (_) {}
  }
}

class ErrorEtiquetas implements Exception {
  const ErrorEtiquetas(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

Future<void> _mover(File de, String a) async {
  try {
    await de.rename(a);
  } on FileSystemException {
    await de.copy(a); // otra unidad: copiar y borrar
    await de.delete();
  }
}

/// Escribe las etiquetas. Devuelve la ruta del respaldo del original.
///
/// 1. Se escribe un archivo nuevo junto al original (`.caudal-nuevo`), con el audio copiado.
/// 2. Se comprueba: el audio es idéntico (MD5 de los paquetes), dura lo mismo y dice lo pedido.
/// 3. Solo entonces el original pasa a la carpeta de respaldo y el nuevo ocupa su lugar.
/// Si algo falla, el original no se toca.
Future<String> aplicarEtiquetas(String archivo, Json cambios, HerramientasAudio h,
    {Uint8List? portadaBytes, String? carpetaRespaldos}) async {
  final ext = extensionDe(archivo);
  if (sinEtiquetas.contains(ext)) throw const ErrorEtiquetas('Este formato (AAC suelto) no guarda etiquetas.');
  final original = File(archivo);
  if (!await original.exists()) throw const ErrorEtiquetas('El archivo ya no está en el teléfono.');
  final corte = archivo.lastIndexOf(RegExp(r'[\\/]'));
  final carpeta = corte < 0 ? '.' : archivo.substring(0, corte);
  final nombre = archivo.substring(corte + 1);
  final base = ext.isEmpty ? nombre : nombre.substring(0, nombre.length - ext.length);
  final nuevo = File('$carpeta/$base.caudal-nuevo$ext');
  File? tapa;
  try {
    if (portadaBytes != null && portadaBytes.isNotEmpty && conPortada.contains(ext)) {
      tapa = File('$carpeta/$base.caudal-portada${_esPng(portadaBytes) ? '.png' : '.jpg'}');
      await tapa.writeAsBytes(portadaBytes, flush: true);
    }
    final ok = await h.ffmpeg(comando(archivo, nuevo.path, cambios, tapa?.path));
    if (!ok || !await nuevo.exists() || await nuevo.length() == 0) {
      throw const ErrorEtiquetas('ffmpeg no pudo escribir las etiquetas; no se cambió nada.');
    }
    final antes = await huellaAudio(archivo, h), despues = await huellaAudio(nuevo.path, h);
    if (antes == null || antes != despues) {
      throw const ErrorEtiquetas('El audio del archivo nuevo no salió idéntico; no se cambió nada.');
    }
    final infoA = await leerArchivo(archivo, h), infoN = await leerArchivo(nuevo.path, h);
    if (infoA != null && infoN != null &&
        ((infoA['duracion'] as double) - (infoN['duracion'] as double)).abs() > 0.5) {
      throw const ErrorEtiquetas('El archivo nuevo no dura lo mismo; no se cambió nada.');
    }
    if (infoN != null && _hay(cambios['titulo']) &&
        '${(infoN['etiquetas'] as Map)['title'] ?? ''}' != '${cambios['titulo']}') {
      throw const ErrorEtiquetas('Las etiquetas no quedaron escritas; no se cambió nada.');
    }
    final respaldos = Directory(carpetaRespaldos ?? '$carpeta/.caudal-respaldo');
    await respaldos.create(recursive: true);
    final respaldo = '${respaldos.path}/${DateTime.now().millisecondsSinceEpoch}_$nombre';
    await _mover(original, respaldo);
    try {
      await _mover(nuevo, archivo);
    } catch (_) {
      await _mover(File(respaldo), archivo); // vuelve el original
      rethrow;
    }
    return respaldo;
  } finally {
    for (final resto in [nuevo, tapa]) {
      try {
        if (resto != null && await resto.exists()) await resto.delete();
      } catch (_) {}
    }
  }
}

/// Devuelve el original guardado a su sitio.
Future<void> deshacerEtiquetas(String archivo, String respaldo) async {
  final r = File(respaldo);
  if (respaldo.isEmpty || !await r.exists()) throw const ErrorEtiquetas('La copia del original ya no está.');
  final actual = File(archivo);
  if (await actual.exists()) await actual.delete();
  await _mover(r, archivo);
}

// ================================================================ cambios propuestos

/// {campo: (antes, después)} de lo que de verdad cambia.
Map<String, (Object?, Object?)> cambiosPropuestos(Json actuales, Json propuesta) {
  final salida = <String, (Object?, Object?)>{};
  for (final (campo, _) in camposEtiquetas) {
    final nuevo = propuesta[campo];
    final viejo = actuales[campo];
    if (nuevo == null || '$nuevo'.isEmpty) continue;
    if ('${viejo ?? ''}'.trim() != '$nuevo'.trim()) salida[campo] = (viejo, nuevo);
  }
  return salida;
}

// ================================================================ respaldos en la colección

/// Carpeta de las copias de los originales, junto a la base de la colección.
Future<String> carpetaRespaldo(Coleccion col) async {
  final corte = col.ruta.lastIndexOf(RegExp(r'[\\/]'));
  final base = col.ruta == ':memory:' || corte < 0 ? Directory.systemTemp.path : col.ruta.substring(0, corte);
  final d = Directory('$base/respaldo_etiquetas');
  await d.create(recursive: true);
  return d.path;
}

Future<List<Json>> _todosRespaldos(Coleccion col) async {
  final d = await col.estado(claveRespaldos);
  return [for (final x in (d is List ? d : const [])) if (x is Map) Map<String, dynamic>.from(x)];
}

Future<void> anotarRespaldo(Coleccion col, String archivo, String respaldo, Object? descargaId, Json antes) async {
  final lista = await _todosRespaldos(col);
  lista.add({
    'archivo': archivo, 'respaldo': respaldo, 'descarga_id': descargaId, 'antes': antes,
    'fecha': DateTime.now().millisecondsSinceEpoch / 1000.0,
  });
  await col.guardarEstado(claveRespaldos, lista.length > 500 ? lista.sublist(lista.length - 500) : lista);
}

/// Los respaldos cuyo original guardado sigue en el teléfono.
Future<List<Json>> respaldos(Coleccion col) async => [
      for (final r in await _todosRespaldos(col))
        if ('${r['respaldo'] ?? ''}'.isNotEmpty && File('${r['respaldo']}').existsSync()) r,
    ];

/// Olvida un respaldo (tras deshacer).
Future<void> quitarRespaldo(Coleccion col, String respaldo) async => col.guardarEstado(
    claveRespaldos, [for (final r in await _todosRespaldos(col)) if (r['respaldo'] != respaldo) r]);

/// Borra las copias de los originales (cuando ya todo está bien). Devuelve bytes liberados.
Future<int> vaciarRespaldos(Coleccion col) async {
  var total = 0;
  for (final r in await _todosRespaldos(col)) {
    try {
      final f = File('${r['respaldo']}');
      total += await f.length();
      await f.delete();
    } catch (_) {}
  }
  await col.guardarEstado(claveRespaldos, []);
  return total;
}

const diasRespaldo = 30;

/// Las copias de los originales se borran solas a los 30 días (antes se puede deshacer). Se llama al
/// abrir la app. Devuelve cuántas se borraron. Igual que caducar_respaldos de escritorio.
Future<int> caducarRespaldos(Coleccion col, {DateTime? ahora, int dias = diasRespaldo}) async {
  final limite = (ahora ?? DateTime.now()).millisecondsSinceEpoch / 1000.0 - dias * 86400;
  final quedan = <Json>[];
  var borradas = 0;
  for (final r in await _todosRespaldos(col)) {
    final f = r['fecha'];
    if (f is! num || f >= limite) {
      quedan.add(r);
      continue;
    }
    try {
      final a = File('${r['respaldo'] ?? ''}');
      if ('${r['respaldo'] ?? ''}'.isNotEmpty && await a.exists()) await a.delete();
      borradas++;
    } catch (_) {
      quedan.add(r); // en uso: otro día
    }
  }
  if (borradas > 0) await col.guardarEstado(claveRespaldos, quedan);
  return borradas;
}

/// Lo que enseña Caudal (título y artista de la descarga) sigue a la etiqueta nueva.
Future<void> ponerEnColeccion(Coleccion col, Object? descargaId, {String? titulo, String? artista}) async {
  final id = descargaId is num ? descargaId.toInt() : int.tryParse('${descargaId ?? ''}');
  if (id == null) return;
  final valores = <String, Object?>{
    if (titulo != null && titulo.isNotEmpty) 'titulo': titulo,
    if (artista != null && artista.isNotEmpty) 'artista': artista,
  };
  if (valores.isEmpty) return;
  await col.db.update('descargas', valores, where: 'id = ?', whereArgs: [id]);
  await col.refrescarMemoria();
}
