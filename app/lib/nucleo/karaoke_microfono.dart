// El micrófono del puntaje del karaoke. Solo se enciende con su botón (y con el permiso de Android pedido en
// ese momento). Del sonido se mira el volumen, en memoria y al momento ([nivelPcm16]): no se graba, no se
// guarda en ningún archivo y no sale del teléfono. Al apagarlo se suelta el micrófono.
//
// Solo en Android: en iPhone abrir el micrófono cambia la sesión de sonido que usa el reproductor, y en la
// web el motor es otro. Allí el botón se esconde con una explicación.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'karaoke_audio.dart';

/// Cómo quedó el permiso al pedirlo.
enum PermisoMicro { concedido, negado, bloqueado }

/// Lo que da sonido al karaoke: el micrófono de verdad o uno de mentira en las pruebas.
abstract class FuenteMicrofono {
  Future<PermisoMicro> pedirPermiso();

  /// Trozos PCM de 16 bits mono a [tasaMicrofono].
  Future<Stream<Uint8List>> abrir();
  Future<void> cerrar();
}

class FuenteMicrofonoReal implements FuenteMicrofono {
  AudioRecorder? _rec;

  @override
  Future<PermisoMicro> pedirPermiso() async {
    var e = await Permission.microphone.status;
    if (e.isGranted) return PermisoMicro.concedido;
    if (e.isPermanentlyDenied || e.isRestricted) return PermisoMicro.bloqueado;
    e = await Permission.microphone.request();
    if (e.isGranted) return PermisoMicro.concedido;
    return e.isPermanentlyDenied ? PermisoMicro.bloqueado : PermisoMicro.negado;
  }

  @override
  Future<Stream<Uint8List>> abrir() async {
    final r = _rec = AudioRecorder();
    return r.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: tasaMicrofono,
      numChannels: 1,
      // sin esto el micrófono pide el foco de sonido y la música se pausaría
      audioInterruption: AudioInterruptionMode.none,
      // sin pasar unos audífonos bluetooth a «modo llamada» (la música sonaría como por teléfono)
      androidConfig: AndroidRecordConfig(manageBluetooth: false),
    ));
  }

  @override
  Future<void> cerrar() async {
    final r = _rec;
    _rec = null;
    if (r == null) return;
    try {
      await r.stop();
    } catch (_) {}
    try {
      await r.dispose();
    } catch (_) {}
  }
}

class MicrofonoKaraoke extends ChangeNotifier {
  MicrofonoKaraoke({FuenteMicrofono? fuente}) : _fuente = fuente ?? crearFuente();

  /// Quién da el sonido (las pruebas ponen uno de mentira).
  static FuenteMicrofono Function() crearFuente = FuenteMicrofonoReal.new;

  /// ¿Hay micrófono para el karaoke en este aparato? (las pruebas lo cambian)
  static bool Function() disponible = () => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final FuenteMicrofono _fuente;
  StreamSubscription<Uint8List>? _sub;

  /// El volumen de ahora (0..1). Se lee en cada cuadro; no avisa (sería repintar 20 veces por segundo).
  double nivelAhora = 0;
  String error = '';
  bool encendido = false;
  bool _abriendo = false;

  /// Pide el permiso (si hace falta) y empieza a escuchar. Devuelve cómo quedó el permiso.
  Future<PermisoMicro> encender() async {
    if (encendido || _abriendo) return PermisoMicro.concedido;
    _abriendo = true;
    error = '';
    try {
      final p = await _fuente.pedirPermiso();
      if (p != PermisoMicro.concedido) {
        error = p == PermisoMicro.bloqueado
            ? 'El micrófono está bloqueado para Caudal. Puedes activarlo en los ajustes del teléfono.'
            : 'Sin el micrófono no hay puntaje, pero puedes cantar igual.';
        return p;
      }
      final s = await _fuente.abrir();
      _sub = s.listen((t) => nivelAhora = nivelPcm16(t), onError: (_) => _perdido(), onDone: () {
        if (encendido) _perdido();
      });
      encendido = true;
      return p;
    } catch (_) {
      error = 'No se pudo usar el micrófono. Revisa que ninguna otra app lo esté usando.';
      await _fuente.cerrar();
      return PermisoMicro.negado;
    } finally {
      _abriendo = false;
      if (!_soltado) notifyListeners();
    }
  }

  void _perdido() {
    error = 'Se perdió el micrófono.';
    unawaited(apagar());
  }

  Future<void> apagar() async {
    final s = _sub;
    _sub = null;
    final estaba = encendido;
    encendido = false;
    nivelAhora = 0;
    // se suelta el micrófono ya, sin esperar a que la escucha termine de cancelarse
    final cancelar = s?.cancel();
    await _fuente.cerrar();
    try {
      await cancelar;
    } catch (_) {}
    if (estaba && !_soltado) notifyListeners();
  }

  bool _soltado = false;

  @override
  void dispose() {
    _soltado = true;
    unawaited(apagar());
    super.dispose();
  }
}
