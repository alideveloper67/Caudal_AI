import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'social.dart';

/// Tu foto de perfil, para el botón «Tú» del Inicio (y lo que quiera mostrarla).
///
/// Se guarda en el teléfono para que salga al instante al abrir Caudal, también
/// sin internet, y se refresca desde tu perfil cuando hay sesión. Al cambiar la
/// foto en «Editar perfil» se avisa con [poner] y el Inicio la cambia al momento.
class MiFoto {
  MiFoto._();

  /// (ruta de la foto, marca para saltarse la caché). Ruta vacía = sin foto.
  static final ValueNotifier<(String, int)> valor = ValueNotifier(('', 0));

  static String _usuario = '';
  static String _clave(String id) => 'mi_foto.$id';

  /// Lo guardado en el teléfono para esta cuenta (al arrancar o al cambiar de cuenta).
  static Future<void> leerGuardada(String userId) async {
    if (userId == _usuario && valor.value.$1.isNotEmpty) return;
    _usuario = userId;
    if (userId.isEmpty) {
      valor.value = ('', 0);
      return;
    }
    try {
      final p = await SharedPreferences.getInstance();
      final g = p.getStringList(_clave(userId));
      if (_usuario != userId) return;
      valor.value = g == null || g.length < 2 ? ('', 0) : (g[0], int.tryParse(g[1]) ?? 0);
    } catch (_) {}
  }

  /// Pregunta a tu perfil cuál es tu foto de ahora (sin bloquear nada si falla).
  static Future<void> refrescar(Social social, String userId) async {
    try {
      await leerGuardada(userId);
      final p = await social.miPerfilEditable().timeout(const Duration(seconds: 8));
      if (_usuario != userId) return;
      if (p.fotoUrl != valor.value.$1) await poner(userId, p.fotoUrl);
    } catch (_) {}
  }

  /// Tu foto cambió (o se quitó): se ve al momento y queda guardada.
  static Future<void> poner(String userId, String ruta) async {
    _usuario = userId;
    final marca = DateTime.now().millisecondsSinceEpoch;
    valor.value = (ruta, marca);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_clave(userId), [ruta, '$marca']);
    } catch (_) {}
  }
}
