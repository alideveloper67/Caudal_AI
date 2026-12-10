import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../nucleo/mascota_app.dart';
import '../nucleo/plataforma.dart';

/// Una canción de la fila «A continuación» del widget grande.
class ProximaWidget {
  const ProximaWidget({required this.titulo, required this.artista, required this.arte});
  final String titulo, artista, arte;

  Map<String, Object?> get json => {'titulo': titulo, 'artista': artista, 'arte': arte};

  String get clave => '$titulo|$artista|$arte';
}

/// El widget de la pantalla de inicio de Android (CaudalWidget.kt): carátula,
/// título, anterior / play-pausa / siguiente y, en el tamaño grande, la fila
/// «A continuación» y la mascotita que baila mientras suena. Dart le cuenta lo
/// que suena por el canal `caudal/widget` y el widget devuelve los toques por
/// el mismo canal. En iPhone no hace nada.
class WidgetInicio {
  WidgetInicio._();

  static const _canal = MethodChannel('caudal/widget');
  static String _ultimo = '';
  static Map<String, Object?>? _datos;

  /// Cuántas canciones caben en la fila de abajo.
  static const maxProximas = 5;

  // la mascotita, ya cortada en cuadros y guardada en archivos para el lado nativo
  static String _mascotaHecha = '';
  static List<String> _cuadros = const [];
  static Future<void>? _haciendo;

  /// [alternar], [siguiente], [anterior] y [saltar] se llaman al tocar los botones del widget.
  /// [saltar] recibe la posición en la fila «A continuación» y la clave de la canción que se vio,
  /// para no saltar a otra si la cola cambió mientras tanto.
  static void iniciar({
    required Future<void> Function() alternar,
    required Future<void> Function() siguiente,
    Future<void> Function()? anterior,
    Future<void> Function(int indice, String clave)? saltar,
  }) {
    if (!Plataforma.esAndroid) return;
    _canal.setMethodCallHandler((llamada) async {
      switch (llamada.method) {
        case 'alternar':
          await alternar();
        case 'siguiente':
          await siguiente();
        case 'anterior':
          if (anterior != null) await anterior();
        case 'saltar':
          final a = llamada.arguments;
          final i = a is Map ? (a['indice'] as num?)?.toInt() ?? -1 : -1;
          final clave = a is Map ? '${a['clave'] ?? ''}' : '';
          if (saltar != null && i >= 0) await saltar(i, clave);
        case 'pedir':
          // el lado nativo acaba de conectarse: repetir lo ultimo
          _ultimo = '';
          final d = _datos;
          if (d != null) await _enviar(d);
      }
      return null;
    });
    // si cambia la mascotita elegida, el widget también
    MascotaApp.i.removeListener(_alCambiarMascota);
    MascotaApp.i.addListener(_alCambiarMascota);
  }

  static void _alCambiarMascota() {
    final d = _datos;
    // MascotaApp avisa por muchas cosas: solo si cambió la elegida
    if (d == null || _claveMascota == _mascotaHecha) return;
    unawaited(_conMascota(d).then(_enviar).catchError((_) {}));
  }

  static Future<void> publicar({
    required bool hay,
    required String titulo,
    required String artista,
    required String arte,
    required bool sonando,
    List<ProximaWidget> proximas = const [],
  }) async {
    if (!Plataforma.esAndroid) return;
    final d = <String, Object?>{
      'hay': hay,
      'titulo': titulo,
      'artista': artista,
      'arte': arte,
      'sonando': sonando,
      'proximas': [for (final p in proximas.take(maxProximas)) p.json],
      'proximasClaves': [for (final p in proximas.take(maxProximas)) p.clave],
      'mascota': _cuadros,
    };
    _datos = d;
    await _enviar(d);
    // la mascota se prepara aparte (decodificar y cortar no debe frenar la música)
    if (_claveMascota != _mascotaHecha) unawaited(_conMascota(d).then(_enviar).catchError((_) {}));
  }

  static String get _claveMascota => MascotaApp.i.activa ? (MascotaApp.i.actual?.clave ?? '') : '';

  /// [d] con los cuadros de la mascotita elegida (vacío si no hay ninguna).
  static Future<Map<String, Object?>> _conMascota(Map<String, Object?> d) async {
    final clave = _claveMascota;
    if (clave != _mascotaHecha) {
      final antes = _haciendo;
      if (antes != null) await antes;
      if (clave != _mascotaHecha) {
        final trabajo = _prepararMascota(clave);
        _haciendo = trabajo;
        await trabajo;
        _haciendo = null;
      }
    }
    final nuevo = <String, Object?>{...(_datos ?? d), 'mascota': _cuadros};
    _datos = nuevo;
    return nuevo;
  }

  static Future<void> _prepararMascota(String clave) async {
    if (clave.isEmpty) {
      _cuadros = const [];
      _mascotaHecha = '';
      return;
    }
    final m = MascotaApp.i.actual;
    try {
      final hoja = m == null ? null : await MascotaApp.i.imagen(m.clave);
      if (m == null || hoja == null) {
        _cuadros = const [];
      } else {
        final dir = await getApplicationSupportDirectory();
        _cuadros = await cortarCuadrosMascota(hoja, m, dir.path);
      }
    } catch (e) {
      debugPrint('widget mascota: $e');
      _cuadros = const [];
    }
    _mascotaHecha = clave;
  }

  static Future<void> _enviar(Map<String, Object?> d) async {
    final clave = '${d['hay']}|${d['titulo']}|${d['artista']}|${d['arte']}|${d['sonando']}|'
        '${(d['proximasClaves'] as List?)?.join('§')}|${(d['mascota'] as List?)?.join('§')}';
    if (clave == _ultimo) return;
    _ultimo = clave;
    try {
      await _canal.invokeMethod('publicar', d);
    } on MissingPluginException {
      // la actividad aun no conecto el canal: lo pedira con 'pedir'
      _ultimo = '';
    } catch (e) {
      _ultimo = '';
      debugPrint('widget: $e');
    }
  }
}

/// Alto (en píxeles) de cada cuadro de la mascota en el widget: nítida sin pesar.
const altoCuadroWidget = 96;

/// Corta la hoja de [m] en sus cuadros, los escala a [altoCuadroWidget] y los guarda como PNG en
/// [carpeta]. Devuelve las rutas en orden (vacío si algo falla).
Future<List<String>> cortarCuadrosMascota(ui.Image hoja, Mascota m, String carpeta) async {
  final n = m.cuadros;
  final anchoCuadro = hoja.width / n;
  final altoHoja = hoja.height.toDouble();
  if (anchoCuadro < 1 || altoHoja < 1) return const [];
  final escala = altoCuadroWidget / altoHoja;
  final w = (anchoCuadro * escala).round().clamp(1, 240);
  final h = altoCuadroWidget;
  final rutas = <String>[];
  final calidad = m.densidad >= 3 ? ui.FilterQuality.medium : ui.FilterQuality.none;
  for (var i = 0; i < n; i++) {
    final grabadora = ui.PictureRecorder();
    final lienzo = ui.Canvas(grabadora);
    lienzo.drawImageRect(
      hoja,
      ui.Rect.fromLTWH(anchoCuadro * i, 0, anchoCuadro, altoHoja),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = calidad,
    );
    final imagen = await grabadora.endRecording().toImage(w, h);
    final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
    imagen.dispose();
    if (datos == null) return const [];
    // el nombre lleva la mascota: así el lado nativo sabe que cambió aunque el número de cuadros sea el mismo
    final seguro = m.clave.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final f = File('$carpeta${Platform.pathSeparator}widget_mascota_${seguro}_$i.png');
    await f.writeAsBytes(datos.buffer.asUint8List(), flush: true);
    rutas.add(f.path);
  }
  return rutas;
}
