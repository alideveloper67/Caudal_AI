import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Las traducciones de letras ya hechas, guardadas en el teléfono: una letra que se tradujo una vez se vuelve
/// a ver traducida al instante y sin conexión.
///
/// Se guardan las [tope] más recientes (la que se vuelve a usar pasa a ser la más nueva). Cada una lleva la
/// huella de su letra: si la letra cambia (otra versión, una corrección), la traducción vieja no se usa.
/// Misma forma que en el escritorio (escritorio/descargador/traductor.py, «traducciones_letra.json»):
/// `{"v": 1, "letras": {clave: {"h": huella, "i": idioma, "l": [líneas], "m": 1 si ya estaba en ese idioma}}}`.
class TraduccionesGuardadas extends ChangeNotifier {
  TraduccionesGuardadas._();
  static final TraduccionesGuardadas i = TraduccionesGuardadas._();

  /// Para pruebas: una instancia suelta.
  @visibleForTesting
  TraduccionesGuardadas.prueba();

  static const claveAlmacen = 'traducciones_letra_1';
  static const version = 1;
  static const tope = 200;

  // en orden de uso: la primera es la más antigua
  Map<String, Map<String, dynamic>>? _mem;
  Future<void>? _cargando;

  Future<void> cargar() => _cargando ??= _leer();

  Future<void> _leer() async {
    final m = <String, Map<String, dynamic>>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final crudo = prefs.getString(claveAlmacen);
      final d = crudo == null ? null : jsonDecode(crudo);
      if (d is Map && d['v'] == version && d['letras'] is Map) {
        for (final e in (d['letras'] as Map).entries) {
          if (e.value is Map) m['${e.key}'] = Map<String, dynamic>.from(e.value as Map);
        }
      }
    } catch (_) {}
    _mem = m;
  }

  /// Cuántas letras traducidas hay guardadas.
  int get cuantas => _mem?.length ?? 0;

  /// La huella de una letra (FNV-1a de 32 bits de sus líneas, más cuántas son): cambia si cambia la letra.
  static String huella(List<String> lineas) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(lineas.map((l) => l.trim()).join('\n'))) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return '${h.toRadixString(16).padLeft(8, '0')}-${lineas.length}';
  }

  /// La traducción guardada de [clave] si es de esta misma letra; null si no hay.
  Future<({List<String> lineas, String idioma, bool mismo})?> leer(String clave, List<String> lineas) async {
    await cargar();
    final m = _mem!;
    final e = m[clave];
    if (e == null || e['h'] != huella(lineas)) return null;
    // la que se vuelve a usar pasa a ser la más nueva
    m.remove(clave);
    m[clave] = e;
    final mismo = e['m'] == 1 || e['m'] == true;
    final l = e['l'];
    final salida = [for (final x in (l is List ? l : const [])) '$x'];
    if (!mismo && salida.length != lineas.length) return null;
    return (lineas: salida, idioma: '${e['i'] ?? ''}', mismo: mismo);
  }

  /// Guarda la traducción de [clave] (y suelta las más antiguas si pasa del [tope]).
  Future<void> guardar(String clave, List<String> lineas,
      {required List<String> traducidas, String idioma = '', bool mismo = false}) async {
    await cargar();
    final m = _mem!;
    m.remove(clave);
    m[clave] = {
      'h': huella(lineas),
      'i': idioma,
      if (mismo) 'm': 1 else 'l': traducidas,
    };
    while (m.length > tope) {
      m.remove(m.keys.first);
    }
    await _escribir();
    notifyListeners();
  }

  /// Borra todas las traducciones guardadas (se vuelven a pedir cuando haga falta).
  Future<void> borrarTodo() async {
    await cargar();
    _mem!.clear();
    await _escribir();
    notifyListeners();
  }

  Future<void> _escribir() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(claveAlmacen, jsonEncode({'v': version, 'letras': _mem}));
    } catch (_) {}
  }

  /// Para pruebas: olvida lo leído (se vuelve a leer del teléfono).
  @visibleForTesting
  void reiniciar() {
    _mem = null;
    _cargando = null;
  }
}
