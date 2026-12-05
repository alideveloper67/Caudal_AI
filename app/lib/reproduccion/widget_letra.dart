import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../nucleo/letra_pantalla_bloqueo.dart';
import '../nucleo/plataforma.dart';

/// El widget grande con la letra en vivo (CaudalWidgetLetra.kt): carátula difuminada, título,
/// el verso que suena en grande y el siguiente más tenue.
///
/// Usa la MISMA fuente que la letra de la pantalla bloqueada ([LetraEnBloqueo]): la letra de la
/// caché y el verso que toca según la posición, mandado solo cuando cambia de verso (no a cada
/// segundo). Lo único distinto es a dónde va (el canal `caudal/widget_letra`) y cuándo está
/// encendido: solo mientras haya un widget grande puesto en la pantalla de inicio, así sin widget
/// no se gasta nada.
class LetraWidget extends LetraEnBloqueo {
  LetraWidget({PuenteWidgetLetra? puente, super.cargarLetra, this.hayWidget = _preguntarSiHay})
      : super(puente: puente ?? PuenteWidgetLetra());

  static final LetraWidget i = LetraWidget();

  /// ¿Hay algún widget grande puesto? (en las pruebas, uno de mentira).
  final Future<bool> Function() hayWidget;

  static Future<bool> _preguntarSiHay() => PuenteWidgetLetra.hay();

  bool _escuchando = false;

  /// No hay ajuste que leer: se enciende si hay un widget grande en la pantalla de inicio.
  @override
  Future<void> leerAjuste() async {
    if (!Plataforma.esAndroid) {
      activa.value = false;
      return;
    }
    if (!_escuchando) {
      _escuchando = true;
      // el widget avisa cuando se pone el primero o se quita el último
      PuenteWidgetLetra.alCambiar = (hay) => poner(hay);
    }
    activa.value = await hayWidget();
  }

  /// Encender o apagar sin guardar nada (lo decide el propio widget).
  @override
  Future<void> poner(bool si) async {
    if (activa.value == si) return;
    activa.value = si;
  }
}

/// El puente con CaudalWidgetLetra.kt (solo Android). `mostrar` lleva el verso y el siguiente;
/// `quitar` deja el widget en «Sin letra para esta canción» (o en reposo si no suena nada).
class PuenteWidgetLetra extends PuenteLetraBloqueo {
  PuenteWidgetLetra();

  static const _canal = MethodChannel('caudal/widget_letra');

  /// Lo llama el lado nativo cuando se pone el primer widget grande o se quita el último.
  static void Function(bool hay)? alCambiar;
  static bool _enganchado = false;

  static void _enganchar() {
    if (_enganchado || !Plataforma.esAndroid) return;
    _enganchado = true;
    _canal.setMethodCallHandler((llamada) async {
      if (llamada.method == 'hay') alCambiar?.call(llamada.arguments == true);
      return null;
    });
  }

  static Future<bool> hay() async {
    if (!Plataforma.esAndroid) return false;
    _enganchar();
    try {
      return await _canal.invokeMethod<bool>('hay') ?? false;
    } catch (e) {
      debugPrint('widget de letra: $e');
      return false;
    }
  }

  @override
  Future<void> mostrar(Map<String, Object?> datos) async {
    if (!Plataforma.esAndroid) return;
    try {
      await _canal.invokeMethod('mostrar', datos);
    } catch (_) {}
  }

  @override
  Future<void> quitar() async {
    if (!Plataforma.esAndroid) return;
    try {
      await _canal.invokeMethod('quitar');
    } catch (_) {}
  }
}
