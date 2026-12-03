import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../nucleo/platos_control.dart';

MotorPlato crearMotorPlato() => _MotorPlatoMpv();

/// Un libmpv para un plato. En Android suena por `opensles` (lo que pone media_kit): nunca abre
/// `audiotrack`, así que no choca con la regla de salida única de los motores del reproductor
/// (salida_unica.dart).
class _MotorPlatoMpv implements MotorPlato {
  _MotorPlatoMpv()
      : _p = Player(configuration: const PlayerConfiguration(
          title: 'Caudal Platos',
          bufferSize: 32 * 1024 * 1024,
          logLevel: MPVLogLevel.warn,
        )) {
    _listo = _afinar();
  }

  final Player _p;
  late final Future<void> _listo;

  NativePlayer? get _n => _p.platform is NativePlayer ? _p.platform as NativePlayer : null;

  Future<void> _afinar() async {
    const opciones = {
      // al terminar la canción se queda parada al final (un plato no se descarga solo)
      'keep-open': 'yes',
      'cache': 'yes',
      'cache-on-disk': 'no',
      'cache-secs': '60',
      'demuxer-max-back-bytes': '8MiB',
      'cache-pause-initial': 'no',
      'ytdl': 'no',
      // menos colchón de salida: lo que se toca se oye antes (corte, CUE, empujar)
      'audio-buffer': '0.12',
      // el bucle A–B de mpv es exacto (sin esperar al siguiente fotograma de video)
      'hr-seek': 'yes',
      'vid': 'no',
    };
    for (final e in opciones.entries) {
      try {
        await _n?.setProperty(e.key, e.value);
      } catch (_) {}
    }
  }

  @override
  Future<void> abrir(String origen) async {
    await _listo;
    await _p.open(Media(origen), play: false);
  }

  @override
  Future<void> reproducir() => _p.play();
  @override
  Future<void> pausar() => _p.pause();
  @override
  Future<void> ir(double segundos) => _p.seek(Duration(microseconds: (segundos * 1e6).round()));
  @override
  Future<void> velocidad(double v) => _p.setRate(v);
  @override
  Future<void> volumen(double v) => _p.setVolume(v.clamp(0.0, 130.0));

  @override
  Future<void> propiedad(String clave, String valor) async {
    final n = _n;
    if (n == null) throw StateError('sin mpv');
    await n.setProperty(clave, valor);
  }

  @override
  Future<void> orden(List<String> orden) async => _n?.command(orden);

  @override
  Future<double?> posicion() async {
    try {
      final t = await _n?.getProperty('time-pos');
      return t == null ? null : double.tryParse(t);
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<double> get posiciones => _p.stream.position.map((d) => d.inMicroseconds / 1e6);
  @override
  Stream<double> get duraciones => _p.stream.duration.map((d) => d.inMicroseconds / 1e6);
  @override
  Stream<bool> get terminado => _p.stream.completed;

  @override
  Future<void> cerrar() => _p.dispose();
}
