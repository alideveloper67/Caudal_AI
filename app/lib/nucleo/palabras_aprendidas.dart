import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «Mis palabras»: las palabras que se guardan en el modo aprender, por idioma, en el teléfono.
///
/// La misma forma que en el escritorio (escritorio/descargador/palabras_aprendidas.py):
/// `{"v": 1, "palabras": [{"palabra", "pronunciacion", "significado", "idioma", "cancion", "artista",
/// "cuando", "repasos", "sabida"}]}`. Sin cuentas ni internet. La misma palabra en el mismo idioma se guarda
/// una sola vez (la última gana).
class PalabrasAprendidas extends ChangeNotifier {
  PalabrasAprendidas._();
  static final PalabrasAprendidas i = PalabrasAprendidas._();

  /// Para pruebas: una instancia suelta.
  @visibleForTesting
  PalabrasAprendidas.prueba();

  static const _clave = 'palabras_aprendidas';
  static const version = 1;
  static const maximo = 5000;

  List<Map<String, dynamic>>? _lista;
  Future<void>? _cargando;

  Future<void> cargar() => _cargando ??= _leer();

  /// Para pruebas: olvida lo leído (se vuelve a leer del teléfono).
  @visibleForTesting
  void reiniciar() {
    _lista = null;
    _cargando = null;
  }

  Future<void> _leer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final crudo = prefs.getString(_clave);
      final d = crudo == null ? null : jsonDecode(crudo);
      final lista = d is Map && d['v'] == version && d['palabras'] is List ? d['palabras'] as List : const [];
      _lista = [
        for (final x in lista)
          if (x is Map && '${x['palabra'] ?? ''}'.isNotEmpty) Map<String, dynamic>.from(x)
      ];
    } catch (_) {
      _lista = [];
    }
    notifyListeners();
  }

  List<Map<String, dynamic>> get _todas => _lista ?? const [];

  /// Las guardadas (las más nuevas primero); con [idioma], solo las de ese idioma.
  List<Map<String, dynamic>> todas([String? idioma]) {
    final l = [for (final x in _todas) if (idioma == null || x['idioma'] == idioma) x];
    l.sort((a, b) => ((b['cuando'] as num?) ?? 0).compareTo((a['cuando'] as num?) ?? 0));
    return l;
  }

  /// [(código, cuántas)] de los idiomas con palabras, el de más palabras primero.
  List<(String, int)> idiomas() {
    final cuenta = <String, int>{};
    for (final x in _todas) {
      final c = '${x['idioma'] ?? ''}';
      cuenta[c] = (cuenta[c] ?? 0) + 1;
    }
    final l = [for (final e in cuenta.entries) (e.key, e.value)];
    l.sort((a, b) => b.$2 != a.$2 ? b.$2 - a.$2 : a.$1.compareTo(b.$1));
    return l;
  }

  bool esta(String palabra, String idioma) => _todas.any((x) => _claveDe('${x['palabra']}', '${x['idioma']}') ==
      _claveDe(palabra, idioma));

  Future<void> guardar(String palabra, String idioma,
      {String pronunciacion = '', String significado = '', String cancion = '', String artista = ''}) async {
    await cargar();
    final entrada = <String, dynamic>{
      'palabra': palabra.trim(),
      'idioma': idioma.split('-').first,
      'pronunciacion': pronunciacion.trim(),
      'significado': significado.trim(),
      'cancion': cancion,
      'artista': artista,
      'cuando': DateTime.now().millisecondsSinceEpoch / 1000,
      'repasos': 0,
      'sabida': false,
    };
    final k = _claveDe(entrada['palabra'] as String, entrada['idioma'] as String);
    final lista = _lista ??= [];
    final antes = lista.where((x) => _claveDe('${x['palabra']}', '${x['idioma']}') == k).toList();
    for (final a in antes) {
      entrada['repasos'] = a['repasos'] ?? 0;
      entrada['sabida'] = a['sabida'] ?? false;
      lista.remove(a);
    }
    lista.add(entrada);
    if (lista.length > maximo) lista.removeRange(0, lista.length - maximo);
    await _escribir();
  }

  Future<bool> quitar(String palabra, String idioma) async {
    await cargar();
    final k = _claveDe(palabra, idioma);
    final antes = _todas.length;
    _lista = [for (final x in _todas) if (_claveDe('${x['palabra']}', '${x['idioma']}') != k) x];
    if (_lista!.length == antes) return false;
    await _escribir();
    return true;
  }

  /// Anota un repaso: «la sabía» o «otra vez».
  Future<void> repasada(String palabra, String idioma, bool sabida) async {
    await cargar();
    final k = _claveDe(palabra, idioma);
    for (final x in _todas) {
      if (_claveDe('${x['palabra']}', '${x['idioma']}') == k) {
        x['repasos'] = ((x['repasos'] as num?) ?? 0).toInt() + 1;
        x['sabida'] = sabida;
        await _escribir();
        return;
      }
    }
  }

  Future<void> _escribir() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_clave, jsonEncode({'v': version, 'palabras': _todas}));
    } catch (_) {
      // sin poder escribir: queda en memoria hasta la próxima
    }
  }

  static String _claveDe(String palabra, String idioma) =>
      '${idioma.split('-').first}|${palabra.trim().toLowerCase()}';
}

const _idiomas = {
  'ko': 'Coreano', 'ja': 'Japonés', 'zh': 'Chino', 'ru': 'Ruso', 'uk': 'Ucraniano', 'en': 'Inglés',
  'fr': 'Francés', 'pt': 'Portugués', 'it': 'Italiano', 'de': 'Alemán', 'es': 'Español', 'tr': 'Turco',
  'ar': 'Árabe', 'hi': 'Hindi', 'th': 'Tailandés', 'vi': 'Vietnamita', 'id': 'Indonesio', 'pl': 'Polaco',
  'nl': 'Neerlandés', 'sv': 'Sueco', 'el': 'Griego', 'he': 'Hebreo', 'tl': 'Tagalo', 'bg': 'Búlgaro',
  'sr': 'Serbio', 'ca': 'Catalán', 'la': 'Latín',
};

/// «Coreano», «Japonés»… (o el código en mayúsculas si no se conoce).
String nombreIdioma(String codigo) {
  final c = codigo.split('-').first.toLowerCase();
  if (c.isEmpty) return 'Otro idioma';
  return _idiomas[c] ?? c.toUpperCase();
}
