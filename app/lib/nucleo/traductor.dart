import 'dart:async';
import 'dart:convert';

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import 'pronunciacion.dart';
import 'traducciones_guardadas.dart';

/// El idioma del teléfono (o del navegador) como lo entiende el traductor: «es», «en», «pt»…; el chino lleva
/// su variante («zh-CN» o «zh-TW»).
String idiomaDelSistema([ui.Locale? l]) {
  final loc = l ?? ui.PlatformDispatcher.instance.locale;
  final c = loc.languageCode.toLowerCase();
  if (c.isEmpty || c == 'und') return 'es';
  if (c == 'zh') {
    final pais = (loc.countryCode ?? '').toUpperCase();
    final tradicional = loc.scriptCode == 'Hant' || pais == 'TW' || pais == 'HK' || pais == 'MO';
    return tradicional ? 'zh-TW' : 'zh-CN';
  }
  if (c == 'iw') return 'he';
  return c;
}

/// Traduce la letra de una canción línea a línea (como la traducción de letras
/// de YouTube Music Premium).
///
/// Dos caminos sin clave, por si uno falla: el traductor público de Google y,
/// de respaldo, MyMemory (API gratuita y documentada). La letra se manda por
/// trozos con sus saltos de línea, y cada línea traducida vuelve a su sitio.
class Traductor {
  Traductor._();

  static final Map<String, Future<Traduccion?>> _cache = {};

  /// A qué idioma se traduce cuando no se dice: el del teléfono.
  static String Function() destinoActual = idiomaDelSistema;

  /// Dónde quedan las traducciones hechas para verlas luego sin conexión (null = solo en memoria).
  static TraduccionesGuardadas? guardadas = TraduccionesGuardadas.i;

  /// Para pruebas: un traductor falso en lugar de la red (texto, destino) → (traducción, idioma de origen).
  @visibleForTesting
  static Future<(String, String)> Function(String texto, String destino)? motorDePrueba;

  /// Las líneas traducidas a [destino] (misma cantidad que [lineas]); sin [destino], al idioma del teléfono.
  /// Si la letra ya está en ese idioma, [Traduccion.mismoIdioma]. Null si no se pudo.
  ///
  /// Una vez traducida, la letra queda guardada en el teléfono ([guardadas]) y se ve aunque no haya conexión.
  static Future<Traduccion?> traducir(String clave, List<String> lineas, {String? destino}) {
    final d = (destino == null || destino.trim().isEmpty) ? destinoActual() : destino.trim();
    final k = '$clave|$d';
    final f = _cache[k] ??= _traducirGuardando(k, lineas, d);
    // un fallo de red no se queda guardado: se reintenta la próxima vez
    f.then((t) {
      if (t == null) _cache.remove(k);
    });
    return f;
  }

  static Future<Traduccion?> _traducirGuardando(String k, List<String> lineas, String destino) async {
    final g = guardadas;
    if (g != null) {
      try {
        final hecha = await g.leer(k, lineas);
        if (hecha != null) return hecha.mismo ? Traduccion.mismo() : Traduccion(hecha.lineas, hecha.idioma);
      } catch (_) {}
    }
    final t = await _traducir(lineas, destino);
    if (t != null && g != null) {
      try {
        await g.guardar(k, lineas, traducidas: t.lineas, idioma: t.idioma, mismo: t.mismoIdioma);
      } catch (_) {}
    }
    return t;
  }

  static Future<Traduccion?> _traducir(List<String> lineas, String destino) async {
    if (lineas.every((l) => l.trim().isEmpty)) return Traduccion.mismo();
    final prueba = motorDePrueba;
    for (final motor in [
      if (prueba != null) (String t, String d, int _) => prueba(t, d) else _google,
      if (prueba == null) _myMemory,
    ]) {
      try {
        final t = await _porTrozos(lineas, destino, motor);
        if (t != null) return t;
      } on _MismoIdioma {
        return Traduccion.mismo();
      } catch (_) {
        // al siguiente camino
      }
    }
    return null;
  }

  /// Junta las líneas en trozos que quepan en una petición, traduce cada uno y
  /// reparte el resultado de vuelta por líneas.
  static Future<Traduccion?> _porTrozos(List<String> lineas, String destino,
      Future<(String, String)> Function(String texto, String destino, int max) motor) async {
    final max = identical(motor, _myMemory) ? 380 : 1400;
    final trozos = <List<int>>[]; // índices de las líneas con texto de cada trozo
    var actual = <int>[];
    var largo = 0;
    for (var i = 0; i < lineas.length; i++) {
      final l = lineas[i].trim();
      if (l.isEmpty) continue;
      if (actual.isNotEmpty && largo + l.length + 1 > max) {
        trozos.add(actual);
        actual = [];
        largo = 0;
      }
      actual.add(i);
      largo += l.length + 1;
    }
    if (actual.isNotEmpty) trozos.add(actual);

    final salida = List<String>.filled(lineas.length, '');
    var idioma = '';
    for (final t in trozos) {
      final texto = t.map((i) => lineas[i].trim()).join('\n');
      final (traducido, origen) = await motor(texto, destino, max);
      if (idioma.isEmpty) idioma = origen;
      if (origen.isNotEmpty && origen.split('-').first == destino.split('-').first) {
        // ya está en el idioma de destino
        throw _MismoIdioma();
      }
      final partes = traducido.split('\n');
      if (partes.length == t.length) {
        for (var k = 0; k < t.length; k++) {
          salida[t[k]] = partes[k].trim();
        }
      } else {
        // el traductor juntó o partió líneas: se traduce línea a línea
        for (final i in t) {
          final (una, _) = await motor(lineas[i].trim(), destino, max);
          salida[i] = una.replaceAll('\n', ' ').trim();
        }
      }
    }
    // las líneas que ya estaban en el idioma de destino no repiten la traducción
    for (var i = 0; i < lineas.length; i++) {
      if (_igual(salida[i], lineas[i])) salida[i] = '';
    }
    if (salida.every((s) => s.isEmpty)) throw _MismoIdioma();
    return Traduccion(salida, idioma);
  }

  static bool _igual(String a, String b) {
    String n(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    return n(a) == n(b);
  }

  /// Google (traductor web público, sin clave).
  static Future<(String, String)> _google(String texto, String destino, int _) async {
    final r = await http.post(
      Uri.parse('https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=$destino&dt=t'),
      headers: {'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8'},
      body: {'q': texto},
    ).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('google ${r.statusCode}');
    return leerGoogle(utf8.decode(r.bodyBytes));
  }

  /// Separado para probarlo: [[["trad","orig",...],...],null,"en",...]
  static (String, String) leerGoogle(String cuerpo) {
    final d = jsonDecode(cuerpo);
    if (d is! List || d.isEmpty || d[0] is! List) throw const FormatException('respuesta rara');
    final b = StringBuffer();
    for (final seg in d[0] as List) {
      if (seg is List && seg.isNotEmpty && seg[0] is String) b.write(seg[0]);
    }
    final idioma = d.length > 2 && d[2] is String ? d[2] as String : '';
    return (b.toString(), idioma);
  }

  // ------------------------------------------------------------ pronunciación (romanización)

  static final Map<String, Future<List<String>>> _cachePron = {};

  /// Para pruebas: lo que contesta Google con la pronunciación (texto → (traducción, pronunciación, idioma)).
  static Future<(String, String, String)> Function(String texto, String destino) googleRm = _googleRm;

  /// La pronunciación de cada línea en letras latinas ('' si la línea no la necesita).
  ///
  /// El coreano y el cirílico se hacen aquí, exactos y sin internet (pronunciacion.dart). El japonés con kanji
  /// y el chino los lee el traductor público de Google (sabe que 君 es «kimi»); sin red, el kana se hace por
  /// tabla y el kanji se queda sin pronunciación (y no se guarda: se reintenta luego).
  static Future<List<String>> pronunciar(String clave, List<String> lineas) {
    final hecha = _cachePron[clave];
    if (hecha != null) return hecha;
    final f = _pronunciar(clave, lineas);
    // si ya terminó sin red (y se quitó a sí misma), no se guarda
    if (!_sinGuardar.remove(clave)) _cachePron[clave] = f;
    return f;
  }

  static final Set<String> _sinGuardar = {};

  static Future<List<String>> _pronunciar(String clave, List<String> lineas) async {
    final salida = List<String>.filled(lineas.length, '');
    final remotas = <int>[];
    for (var i = 0; i < lineas.length; i++) {
      final l = lineas[i];
      if (!necesitaPronunciacion(l)) continue;
      if (pronunciacionLocalExacta(l)) {
        salida[i] = romanizarLocal(l);
      } else {
        remotas.add(i);
      }
    }
    var ok = true;
    if (remotas.isNotEmpty) {
      List<String>? rom;
      try {
        rom = await _pronunciarRemoto([for (final i in remotas) lineas[i]]);
      } catch (_) {
        rom = null;
      }
      if (rom == null) {
        ok = false;
        for (final i in remotas) {
          if (!alfabetos(lineas[i]).contains('han')) salida[i] = romanizarLocal(lineas[i]);
        }
      } else {
        for (var k = 0; k < remotas.length && k < rom.length; k++) {
          salida[remotas[k]] = rom[k];
        }
      }
    }
    for (var i = 0; i < salida.length; i++) {
      if (_igual(salida[i], lineas[i])) salida[i] = '';
    }
    if (!ok) {
      // sin red: no se guarda, se reintenta la próxima vez
      if (_cachePron.remove(clave) == null) _sinGuardar.add(clave);
    }
    return salida;
  }

  static Future<List<String>> _pronunciarRemoto(List<String> lineas, {int maximo = 1400}) async {
    final trozos = <List<String>>[];
    var trozo = <String>[];
    var largo = 0;
    for (final l in lineas) {
      if (trozo.isNotEmpty && largo + l.length + 1 > maximo) {
        trozos.add(trozo);
        trozo = [];
        largo = 0;
      }
      trozo.add(l.trim());
      largo += l.length + 1;
    }
    if (trozo.isNotEmpty) trozos.add(trozo);
    final salida = <String>[];
    for (final t in trozos) {
      final (_, rom, _) = await googleRm(t.join('\n'), 'es');
      final partes = rom.split('\n');
      if (partes.length == t.length) {
        salida.addAll(partes.map((p) => p.trim()));
      } else {
        // juntó o partió líneas: una por una
        for (final l in t) {
          salida.add((await googleRm(l, 'es')).$2.replaceAll('\n', ' ').trim());
        }
      }
    }
    return salida;
  }

  static Future<(String, String, String)> _googleRm(String texto, String destino) async {
    final r = await http.post(
      Uri.parse('https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=$destino&dt=t&dt=rm'),
      headers: {'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8'},
      body: {'q': texto},
    ).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('google ${r.statusCode}');
    final cuerpo = utf8.decode(r.bodyBytes);
    final (traducido, idioma) = leerGoogle(cuerpo);
    return (traducido, leerRomanizacion(cuerpo), idioma);
  }

  /// La pronunciación del texto original que trae Google con `dt=rm`: el segmento `[null, null, …, "rom"]`.
  static String leerRomanizacion(String cuerpo) {
    final d = jsonDecode(cuerpo);
    if (d is! List || d.isEmpty || d[0] is! List) return '';
    for (final seg in (d[0] as List).reversed) {
      if (seg is List && seg.length >= 4 && seg[0] == null && seg[3] is String) return seg[3] as String;
    }
    return '';
  }

  // ------------------------------------------------------------ una palabra suelta (modo aprender)

  static final Map<String, PalabraTraducida> _cachePalabras = {};

  /// La palabra sin signos alrededor: «¡corazón,» → «corazón».
  static String limpiarPalabra(String palabra) =>
      palabra.replaceAll(RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true), '');

  /// Qué significa y cómo se pronuncia una palabra de la letra, o null sin red.
  static Future<PalabraTraducida?> traducirPalabra(String palabra, {String destino = 'es'}) async {
    final p = limpiarPalabra(palabra);
    if (p.isEmpty) return null;
    final k = '${p.toLowerCase()}|$destino';
    final hecha = _cachePalabras[k];
    if (hecha != null) return hecha;
    String significado;
    String rom;
    String idioma;
    try {
      (significado, rom, idioma) = await googleRm(p, destino);
    } catch (_) {
      try {
        final (t, i) = await _myMemory(p, destino, 380);
        (significado, rom, idioma) = (t, '', i);
      } catch (_) {
        return null;
      }
    }
    significado = significado.trim();
    if (_igual(significado, p)) significado = ''; // un nombre o algo que no se traduce
    // el coreano y el cirílico, con la norma (Google escribe «salang» en vez de «sarang»)
    final pron = pronunciacionLocalExacta(p) ? romanizarLocal(p) : (_igual(rom, p) ? '' : rom.trim());
    final r = PalabraTraducida(palabra: p, pronunciacion: pron, significado: significado, idioma: idioma.split('-').first);
    if (_cachePalabras.length > 2000) _cachePalabras.remove(_cachePalabras.keys.first);
    _cachePalabras[k] = r;
    return r;
  }

  /// Para pruebas: olvida lo guardado.
  static void olvidar() {
    _cache.clear();
    _cachePron.clear();
    _cachePalabras.clear();
  }

  /// MyMemory: gratis, hasta ~5000 caracteres al día por teléfono.
  static Future<(String, String)> _myMemory(String texto, String destino, int _) async {
    final r = await http.get(Uri.https('api.mymemory.translated.net', '/get',
        {'q': texto, 'langpair': 'autodetect|$destino'})).timeout(const Duration(seconds: 15));
    final d = jsonDecode(utf8.decode(r.bodyBytes));
    if (d is! Map) throw const FormatException('respuesta rara');
    final detalle = '${d['responseDetails'] ?? ''}'.toUpperCase();
    if (detalle.contains('DISTINCT LANGUAGES')) throw _MismoIdioma();
    if ('${d['responseStatus']}' != '200' || d['quotaFinished'] == true) {
      throw Exception('mymemory ${d['responseStatus']}');
    }
    final traducido = '${(d['responseData'] as Map?)?['translatedText'] ?? ''}';
    final idioma = '${(d['responseData'] as Map?)?['detectedLanguage'] ?? ''}';
    return (traducido, idioma);
  }
}

class Traduccion {
  Traduccion(this.lineas, this.idioma) : mismoIdioma = false;
  Traduccion.mismo()
      : lineas = const [],
        idioma = '',
        mismoIdioma = true;

  /// La letra ya estaba en el idioma de destino: no hay nada que enseñar.
  final bool mismoIdioma;

  /// Una por cada línea de la letra; vacía si esa línea no necesita traducción.
  final List<String> lineas;
  final String idioma;
}

class _MismoIdioma implements Exception {}

/// Lo que se enseña de una palabra en el modo aprender.
class PalabraTraducida {
  const PalabraTraducida({required this.palabra, this.pronunciacion = '', this.significado = '', this.idioma = ''});
  final String palabra;
  final String pronunciacion;
  final String significado;

  /// Código del idioma de la palabra («ko», «ja»…), si el traductor lo supo.
  final String idioma;
}
