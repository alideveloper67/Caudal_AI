/// «Tema que cambia con la canción» (donadores): los colores de la app toman la paleta de la carátula
/// que suena. Aquí está lo que no depende de la pantalla: la opción (guardada en el teléfono), si vale
/// ahora (solo con beneficios de donador) y la cuenta pura que convierte la paleta de una carátula en
/// colores legibles. Lo que la conecta con el reproductor y la pinta está en ui/tema_cancion_ui.dart.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'premium_letras.dart';

/// Los colores del tema para una canción. Todos cumplen el contraste AA (4,5:1) donde llevan texto.
@immutable
class ColoresCancion {
  const ColoresCancion({
    required this.acento,
    required this.acentoAlto,
    required this.acentoTexto,
    required this.cabecera,
    required this.fondo,
    required this.contraste,
  });

  /// Botones, lo que suena, iconos activos: legible sobre el fondo de la app.
  final Color acento;

  /// El acento claro (textos de marca, brillos).
  final Color acentoAlto;

  /// El texto que va encima del acento (en los botones llenos).
  final Color acentoTexto;

  /// Lo alto del degradado del Inicio: el texto claro de la app se lee encima.
  final Color cabecera;

  /// Los dos extremos del degradado del reproductor (la paleta de la carátula, ya legible).
  final Color fondo;
  final Color contraste;

  @override
  bool operator ==(Object other) =>
      other is ColoresCancion && other.acento == acento && other.acentoAlto == acentoAlto &&
      other.acentoTexto == acentoTexto && other.cabecera == cabecera && other.fondo == fondo && other.contraste == contraste;

  @override
  int get hashCode => Object.hash(acento, acentoAlto, acentoTexto, cabecera, fondo, contraste);
}

/// El contraste WCAG entre dos colores (1 a 21).
double contrasteEntre(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// [c] con la luminosidad justa para llegar a [minimo] de contraste con [contra]: lo aclara si [contra] es
/// oscuro y lo oscurece si es claro, conservando el tono. Si ya llega, lo devuelve igual.
Color conContraste(Color c, Color contra, {double minimo = 4.5}) {
  if (contrasteEntre(c, contra) >= minimo) return c;
  final aclarar = contra.computeLuminance() < 0.18;
  final hsl = HSLColor.fromColor(c);
  // búsqueda binaria de la luminosidad más cercana a la original que cumple
  var lo = hsl.lightness, hi = aclarar ? 1.0 : 0.0;
  for (var i = 0; i < 18; i++) {
    final medio = (lo + hi) / 2;
    if (contrasteEntre(hsl.withLightness(medio).toColor(), contra) >= minimo) {
      hi = medio;
    } else {
      lo = medio;
    }
  }
  final r = hsl.withLightness(hi.clamp(0.0, 1.0)).toColor();
  if (contrasteEntre(r, contra) >= minimo) return r;
  return aclarar ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
}

/// Convierte la paleta de una carátula (acento vivo, fondo y un segundo tono) en los colores del tema,
/// asegurando que se lean: el acento contra el fondo de la app ([fondoApp]) y el texto de la app ([texto])
/// sobre la cabecera y sobre el degradado del reproductor.
ColoresCancion coloresDeCancion({
  required Color acento,
  required Color fondo,
  required Color contraste,
  required Color fondoApp,
  Color texto = const Color(0xFFF3F5F9),
}) {
  // el acento se usa como texto e iconos sobre el fondo oscuro de la app
  final a = conContraste(acento, fondoApp);
  final alto = conContraste(Color.lerp(a, const Color(0xFFFFFFFF), 0.35)!, fondoApp);
  // encima del acento: oscuro si el acento es claro, blanco si no (el que más contraste dé)
  final oscuro = Color.lerp(a, const Color(0xFF000000), 0.85)!;
  var sobre = contrasteEntre(oscuro, a) >= contrasteEntre(const Color(0xFFFFFFFF), a) ? oscuro : const Color(0xFFFFFFFF);
  if (contrasteEntre(sobre, a) < 4.5) sobre = conContraste(sobre, a);
  // el degradado de arriba del Inicio: el tono de la carátula, hondo para que el texto claro se lea
  final cab = conContraste(Color.lerp(fondo, fondoApp, 0.35)!, texto);
  final f = conContraste(fondo, texto);
  final c = conContraste(contraste, texto);
  return ColoresCancion(acento: a, acentoAlto: alto, acentoTexto: sobre, cabecera: cab, fondo: f, contraste: c);
}

/// La opción y su estado. Una sola instancia ([TemaCancion.i]); avisa cuando cambia la opción o los colores.
class TemaCancion extends ChangeNotifier {
  TemaCancion();
  static final TemaCancion i = TemaCancion();

  static const _clave = 'tema_cancion';

  /// Lo que eligió (se recuerda aunque se acaben los beneficios).
  bool encendido = false;
  bool _cargado = false;

  /// ¿Vale ahora? Solo con beneficios de donador.
  bool get activo => encendido && esPremiumLetras();

  /// Los colores de la canción que suena, o null si se ve el tema de siempre.
  ColoresCancion? get colores => _colores;
  ColoresCancion? _colores;

  set colores(ColoresCancion? c) {
    if (c == _colores) return;
    _colores = c;
    notifyListeners();
  }

  Future<void> cargar() async {
    if (_cargado) return;
    _cargado = true;
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getBool(_clave) ?? false;
      if (v != encendido) {
        encendido = v;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> poner(bool v) async {
    if (v == encendido) return;
    encendido = v;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setBool(_clave, v);
    } catch (_) {}
  }

  /// Avisa a quien escucha sin cambiar nada (cuando llegan o se pierden los beneficios).
  void revisar() => notifyListeners();

  @visibleForTesting
  void reiniciarParaPruebas() {
    encendido = false;
    _cargado = false;
    _colores = null;
  }
}
