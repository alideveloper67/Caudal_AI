import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'coleccion.dart';
import 'decodificar_audio.dart';
import 'ritmo.dart';

AnalisisRitmo? _calcular(({List<double> muestras, int hz, double? bpmFijo}) a) =>
    analizarCancion(a.muestras, a.hz, bpmFijo: a.bpmFijo);

/// Saca el analisis de DJ de las canciones (tempo, rejilla, compas, frases, tonalidad,
/// energia por bandas) con el ffmpeg que ya trae la app y lo guarda para no repetirlo
/// (en el estado de la coleccion, por clave de pista). Analiza la cancion ENTERA (hasta
/// 10 minutos) a 11 025 Hz en un isolate.
class AnalizadorRitmo extends ChangeNotifier {
  AnalizadorRitmo(this.coleccion);

  final Coleccion coleccion;
  static const _clave = 'ritmo_cache';
  static const _tope = 800;
  static const _hz = 11025;
  static const _maxSegundos = 600;

  final Map<String, AnalisisRitmo> _datos = {};
  bool _cargado = false;

  /// Lo ya sabido de una pista (null si aun no se analizo).
  AnalisisRitmo? de(String clave) => _datos[clave];

  Map<String, AnalisisRitmo> get todo => Map.unmodifiable(_datos);

  /// Si conviene analizar (o repetir) una pista: no hay nada, es del analisis de antes
  /// (45 s, sin tonalidad ni frases) o es un tempo a mano al que le falta la rejilla.
  bool necesitaAnalisis(String clave) => _datos[clave]?.necesitaAnalisis ?? true;

  Future<void> cargar() async {
    if (_cargado) return;
    _cargado = true;
    try {
      final d = await coleccion.estado(_clave);
      if (d is Map) {
        for (final e in d.entries) {
          final a = AnalisisRitmo.deJson(e.value);
          if (a != null) _datos['${e.key}'] = a;
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _guardar() async {
    // Puede haber otro analizador sobre la misma clave (la mesa del Mezclador, el modo ensayo, el DJ en vivo del
    // reproductor): lo que él guardó y este no tiene se conserva. Antes el último en guardar lo pisaba.
    try {
      final d = await coleccion.estado(_clave);
      if (d is Map) {
        for (final e in d.entries) {
          if (_datos.containsKey('${e.key}')) continue;
          final a = AnalisisRitmo.deJson(e.value);
          if (a != null) _datos['${e.key}'] = a;
        }
      }
    } catch (_) {}
    while (_datos.length > _tope) {
      _datos.remove(_datos.keys.first);
    }
    try {
      await coleccion.guardarEstado(_clave, {for (final e in _datos.entries) e.key: e.value.aJson()});
    } catch (_) {}
  }

  /// Escribir el tempo a mano (o tocando el ritmo): manda sobre lo detectado. Si es otro
  /// tempo que el de la rejilla, la rejilla se quita y queda `pendiente`: al volver a
  /// analizar se busca con ESTE tempo (no se pisa).
  Future<void> ponerManual(String clave, double bpm, {double? primerTiempo}) async {
    final antes = _datos[clave];
    final mismo = antes != null && antes.bpm > 0 && (bpm / antes.bpm - 1).abs() < 0.002 && antes.rejilla.isNotEmpty;
    _datos[clave] = (antes ?? const AnalisisRitmo(bpm: 0)).copiaCon(
      bpm: bpm,
      primerTiempo: primerTiempo ?? antes?.primerTiempo ?? 0,
      manual: true,
      confianza: 1,
      rejilla: mismo ? antes.rejilla : const [],
      pendiente: !mismo,
      sinFase: antes == null || (antes.barras.isEmpty && antes.rejilla.isEmpty),
    );
    notifyListeners();
    await _guardar();
  }

  Future<AnalisisRitmo?> _anotar(String clave, List<double> muestras, double? bpmFijo) async {
    final r = await compute(_calcular, (muestras: muestras, hz: _hz, bpmFijo: bpmFijo));
    if (r == null) return null;
    _datos[clave] = r;
    notifyListeners();
    await _guardar();
    return r;
  }

  /// Analiza una cancion a partir de un archivo o un enlace que ffmpeg pueda leer.
  /// Si ya hay un analisis completo lo devuelve sin repetirlo; lo escrito a mano no se
  /// pisa (se analiza con ese tempo). Si no se puede (sin red, formato raro...) devuelve
  /// lo que ya habia, o null.
  Future<AnalisisRitmo?> analizar(String clave, String origen, {double duracion = 0}) async {
    final previo = _datos[clave];
    if (previo != null && !previo.necesitaAnalisis) return previo;
    final bpmFijo = previo != null && previo.manual && previo.valido ? previo.bpm : null;
    if (kIsWeb) {
      try {
        final m = await decodificarAudio(origen, hz: _hz, segundos: _maxSegundos.toDouble());
        if (m == null || m.length < _hz * 8) return previo;
        return await _anotar(clave, m, bpmFijo) ?? previo;
      } catch (_) {
        return previo;
      }
    }
    File? salida;
    try {
      final tmp = await getTemporaryDirectory();
      salida = File('${tmp.path}/ritmo_${clave.hashCode.abs()}.raw');
      final sesion = await FFmpegKit.executeWithArguments([
        '-y', '-v', 'error', '-t', '$_maxSegundos', '-i', origen,
        '-vn', '-ac', '1', '-ar', '$_hz', '-f', 's16le', salida.path,
      ]);
      if (!ReturnCode.isSuccess(await sesion.getReturnCode()) || !await salida.exists()) return previo;
      final bytes = await salida.readAsBytes();
      final n = bytes.length ~/ 2;
      if (n < _hz * 8) return previo;
      final datos = ByteData.sublistView(bytes);
      // Float32: una cancion de 10 minutos ocupa 26 MB y no 53
      final muestras = Float32List(n);
      for (var i = 0; i < n; i++) {
        muestras[i] = datos.getInt16(i * 2, Endian.little) / 32768.0;
      }
      return await _anotar(clave, muestras, bpmFijo) ?? previo;
    } catch (_) {
      return previo;
    } finally {
      try {
        await salida?.delete();
      } catch (_) {}
    }
  }
}
