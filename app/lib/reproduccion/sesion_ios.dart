// La sesión de audio del iPhone mientras suena Caudal.
//
// El libmpv de iOS, al cerrar su salida `audiounit` (al terminar cada fundido o al saltar de
// canción, cuando se apaga el motor que sale), llama a `AVAudioSession setActive:NO`: eso callaba
// también al motor que estaba sonando y había que reabrirle la salida (`ao-reload`), con un hueco
// audible en cada cambio de canción. En el lado nativo (CaudalSalidas, AppDelegate.swift) se
// ignora esa orden mientras Caudal tiene música sonando o cargando; aquí se le dice cuándo.
//
// Además deja la marca de «sonaba» que usa el registro de cierres del iPhone (como Energia.kt en
// Android): si iOS cierra la app con la música sonando, al volver a abrir se sabe.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SesionIOS {
  SesionIOS._();

  static const _canal = MethodChannel('caudal/salidas');

  static bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static bool? _ultimo;

  /// Suena (o carga la siguiente) / ya no. Nunca lanza.
  static Future<void> sonando(bool si) async {
    if (!_ios || _ultimo == si) return;
    _ultimo = si;
    try {
      await _canal.invokeMethod('sonando', si);
    } catch (_) {}
  }

  /// ¿Se apagó de verdad la sesión desde la última vez que se preguntó? Si el lado nativo no
  /// pudo protegerla (o es una versión sin protección) responde que sí, y el reproductor reabre
  /// la salida como antes.
  static Future<bool> seApago() async {
    if (!_ios) return false;
    try {
      return await _canal.invokeMethod<bool>('seApago').timeout(const Duration(seconds: 1)) ?? true;
    } catch (_) {
      return true;
    }
  }
}
