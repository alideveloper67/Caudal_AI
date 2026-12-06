// Modo ensayo en el teléfono: lo que une las cuentas de `ensayo.dart` con el reproductor. Mismas ideas que
// `ControlEnsayo` de la PC (escritorio/descargador/ui/ensayo.py), con lo que el libmpv del teléfono permite:
// tempo, tono (velocidad + scaletempo), bucle A–B de mpv, bajo con `equalizer`; voz y batería no.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../reproduccion/jugador.dart';
import '../reproduccion/reproductor.dart';
import 'coleccion.dart' show Json;
import 'ensayo.dart';
import 'ritmo.dart';
import 'streams.dart' show Fuente;
import 'duracion_segura.dart';

/// Un golpe del metrónomo o de la cuenta previa ([primero]: el 1 del compás, más agudo).
typedef TicEnsayo = void Function(bool primero);

class ControlEnsayo extends ChangeNotifier {
  ControlEnsayo(this.r, {this.ritmoDe, TicEnsayo? tic, double Function()? reloj})
      : _tic = tic, // ignore: prefer_initializing_formals
        _reloj = reloj ?? _relojReal;

  static final _cronometro = Stopwatch()..start();
  static double _relojReal() => _cronometro.elapsedMicroseconds / 1e6;

  /// Segundos de un reloj que solo avanza (el metrónomo estima la posición entre avisos del reproductor).
  final double Function() _reloj;

  final Reproductor r;

  /// El análisis de ritmo guardado de una pista (por su clave), si lo hay.
  AnalisisRitmo? Function(String clave)? ritmoDe;

  TicEnsayo? _tic;

  final mezcla = MezclaEnsayo();
  final bucle = BucleEnsayo();
  int tempo = 100;
  int tono = 0;

  /// ¿Repite el tramo A–B? (se apaga solo al dar las vueltas pedidas).
  bool repetir = true;
  bool conCuentaPrevia = false;
  bool metronomo = false;

  /// El número de la cuenta previa que se ve (4, 3, 2, 1) o null.
  int? cuenta;

  /// Se enciende un instante con cada tiempo del metrónomo (para el destello).
  final pulsoVisto = ValueNotifier<bool>(false);

  bool _dentro = false;
  double _velocidadAntes = 1.0;
  String _clave = '';
  double? _ultima;
  bool _conBajo = false;
  Timer? _cuentaReloj, _metroReloj;
  VoidCallback? _rebase;
  final List<Timer> _golpes = [];

  // ------------------------------------------------------------ entrar y salir

  Json? get pista => r.actual;

  void entrar() {
    if (_dentro) return;
    _dentro = true;
    _velocidadAntes = r.velocidad;
    tempo = tempoDe(r.velocidad);
    _prepararPista();
    r.posicion.addListener(_alPosicion);
    r.duracion.addListener(_alDuracion);
    r.addListener(_alReproductor);
  }

  Future<void> salir() async {
    if (!_dentro) return;
    _dentro = false;
    r.posicion.removeListener(_alPosicion);
    r.duracion.removeListener(_alDuracion);
    r.removeListener(_alReproductor);
    _pararRelojes();
    try {
      await r.fijarBucleAB(null, null);
      if (r.afEnsayo.isNotEmpty || tono != 0) await r.fijarEnsayo();
      await r.fijarVelocidad(_velocidadAntes, guardar: false);
    } catch (_) {}
  }

  @override
  void dispose() {
    _pararRelojes();
    pulsoVisto.dispose();
    super.dispose();
  }

  void _pararRelojes() {
    _cuentaReloj?.cancel();
    _pararMetronomo();
    for (final t in _golpes) {
      t.cancel();
    }
    _golpes.clear();
    cuenta = null;
  }

  void _prepararPista() {
    _clave = '${pista?['clave'] ?? ''}';
    bucle
      ..limpiar()
      ..duracion = r.duracion.value.inMilliseconds / 1000;
    if (bucle.duracion <= 0) bucle.duracion = segundosDeDouble(pista?['duracion']);
    _ultima = null;
  }

  void _alReproductor() {
    final clave = '${pista?['clave'] ?? ''}';
    if (clave != _clave) {
      // otra canción: el tramo era de la anterior (tempo, tono y partes se quedan: se ensaya igual)
      _prepararPista();
      unawaited(r.fijarBucleAB(null, null));
    }
    notifyListeners();
  }

  void _alDuracion() {
    final d = r.duracion.value.inMilliseconds / 1000;
    if (d > 0) bucle.duracion = d;
  }

  double get posicion => r.posicion.value.inMilliseconds / 1000;

  void _alPosicion() {
    final t = posicion;
    final ev = bucle.alAvanzar(_ultima, t);
    _ultima = t;
    if (ev == 'fin') {
      repetir = false;
      unawaited(r.fijarBucleAB(null, null));
    }
    if (ev != null) notifyListeners();
  }

  // ------------------------------------------------------------ sonido: tempo, tono y bajo

  bool get puedeSonido => r.ensayoConFiltros;

  String _cadena() {
    final (_, afTono) = tonoTelefono(tempo, tono);
    final bajo = mezcla.ganancias()['bajo']!;
    return [if (_conBajo) filtroBajoTelefono(bajo), if (afTono.isNotEmpty) afTono].join(',');
  }

  Future<void> _aplicar() async {
    final (vel, _) = tonoTelefono(tempo, tono);
    if (!puedeSonido) {
      await r.fijarVelocidad(velocidadDe(tempo), guardar: false);
      return;
    }
    await r.fijarVelocidad(vel, guardar: false);
    await r.fijarEnsayo(af: _cadena(), sinCorreccionTono: tono != 0);
  }

  Future<void> ponerTempo(int pct) async {
    pct = tempoValido(pct);
    if (pct == tempo) return;
    tempo = pct;
    notifyListeners();
    if (tono == 0 || !puedeSonido) {
      await r.fijarVelocidad(velocidadDe(tempo), guardar: false); // la corrección de tono de mpv hace el resto
    } else {
      await _aplicar(); // con el tono cambiado, el tempo vive en el scaletempo del ensayo
    }
  }

  Future<void> ponerTono(int n) async {
    n = tonoValido(n);
    if (n == tono || !puedeSonido) return;
    tono = n;
    notifyListeners();
    await _aplicar();
  }

  /// Volumen del bajo (0–1): con `af-command` si el filtro ya está puesto (no corta el sonido).
  Future<void> ponerBajo(double v) async {
    mezcla.ponerVolumen('bajo', v);
    await _alCambiarBajo();
  }

  Future<void> alternarSinBajo() async {
    mezcla.alternarSilencio('bajo');
    await _alCambiarBajo();
  }

  Future<void> todoNormal() async {
    mezcla.reiniciar();
    await _alCambiarBajo();
  }

  Future<void> _alCambiarBajo() async {
    notifyListeners();
    if (!puedeSonido) return;
    final g = mezcla.ganancias()['bajo']!;
    if (_conBajo) {
      for (final (orden, valor, filtro) in ordenesBajoTelefono(g)) {
        await r.ordenEnsayo(orden, valor, filtro);
      }
      return;
    }
    if (g >= 1.0) return;
    _conBajo = true;
    await _aplicar();
  }

  // ------------------------------------------------------------ bucle A–B

  Future<void> _ponerAB() => r.fijarBucleAB(repetir && bucle.listo ? bucle.a : null, repetir && bucle.listo ? bucle.b : null);

  Future<void> ponerA() async {
    bucle.ponerA(posicion);
    repetir = true;
    notifyListeners();
    await _ponerAB();
  }

  Future<void> ponerB() async {
    bucle.ponerB(posicion);
    repetir = true;
    notifyListeners();
    await _ponerAB();
  }

  Future<void> ponerTramo(double a, double b) async {
    if (!bucle.ponerTramo(a, b)) return;
    repetir = true;
    notifyListeners();
    await _ponerAB();
  }

  Future<void> empujar(String cual, double s) async {
    bucle.empujar(cual, s);
    notifyListeners();
    await _ponerAB();
  }

  Future<void> alternarRepetir() async {
    if (!bucle.listo) return;
    repetir = !repetir;
    bucle.hechas = 0;
    notifyListeners();
    await _ponerAB();
  }

  Future<void> ponerVueltas(int n) async {
    bucle
      ..vueltas = max(0, n)
      ..hechas = 0;
    notifyListeners();
  }

  Future<void> limpiarBucle() async {
    bucle.limpiar();
    notifyListeners();
    await r.fijarBucleAB(null, null);
  }

  Future<void> irA(double s) => r.buscar(Duration(milliseconds: (max(0.0, s) * 1000).round()));

  Future<void> saltar(double s) => irA(posicion + s);

  // ------------------------------------------------------------ pulso: cuenta previa y metrónomo

  /// (bpm, primer tiempo) del análisis guardado, o null.
  (double, double)? get pulso {
    final a = ritmoDe?.call(_clave);
    if (a == null || !a.valido) return null;
    return (a.bpm, a.primerTiempo);
  }

  bool get sonando => r.estado == EstadoRepro.sonando;

  void _sonar(bool primero) {
    try {
      (_tic ??= ClicEnsayo.i.sonar)(primero);
    } catch (_) {}
  }

  /// Play/pausa; con la cuenta previa puesta (y BPM conocido), cuatro golpes antes de entrar.
  Future<void> reproducirPausar() async {
    if (cuenta != null) {
      _pararCuenta();
      return;
    }
    if (sonando) {
      await r.pausar();
      return;
    }
    final p = pulso;
    if (!conCuentaPrevia || p == null) {
      await r.reanudar();
      return;
    }
    if (bucle.listo && repetir) await irA(bucle.a!);
    final golpes = cuentaPrevia(p.$1, velocidadDe(tempo));
    for (var i = 0; i < golpes.length; i++) {
      _golpes.add(Timer(Duration(microseconds: (golpes[i] * 1e6).round()), () {
        cuenta = golpes.length - i;
        _sonar(i == 0);
        notifyListeners();
      }));
    }
    final fin = golpes.isEmpty ? 0.0 : golpes.last + intervaloS(p.$1, velocidadDe(tempo));
    _cuentaReloj = Timer(Duration(microseconds: (fin * 1e6).round()), () async {
      _golpes.clear();
      cuenta = null;
      notifyListeners();
      await r.reanudar();
    });
  }

  void _pararCuenta() {
    _cuentaReloj?.cancel();
    for (final t in _golpes) {
      t.cancel();
    }
    _golpes.clear();
    cuenta = null;
    notifyListeners();
  }

  void alternarCuentaPrevia() {
    conCuentaPrevia = !conCuentaPrevia;
    notifyListeners();
  }

  /// El metrónomo sigue a la canción: cada 10 ms mira por dónde va (la posición se estima entre avisos del
  /// reproductor con el reloj y el tempo) y suena al pasar un tiempo del BPM guardado.
  void alternarMetronomo() {
    metronomo = !metronomo;
    _pararMetronomo();
    if (metronomo && pulso != null) {
      double? previo;
      var base = posicion;
      var desde = _reloj();
      void rebase() {
        base = posicion;
        desde = _reloj();
      }

      r.posicion.addListener(_rebase = rebase);
      _metroReloj = Timer.periodic(const Duration(milliseconds: 10), (t) {
        final p = pulso;
        if (!metronomo || p == null || !_dentro) {
          _pararMetronomo();
          return;
        }
        if (!sonando) {
          previo = null;
          return;
        }
        final ahora = base + (_reloj() - desde) * velocidadDe(tempo);
        final tiempo = tiempoAnterior(ahora, p.$1, p.$2);
        if (previo != null && tiempo > previo! + 1e-6) {
          final uno = esPrimeroDelCompas(tiempo, p.$1, p.$2);
          _sonar(uno);
          pulsoVisto.value = true;
          Timer(const Duration(milliseconds: 90), () {
            if (_dentro) pulsoVisto.value = false;
          });
        }
        previo = tiempo;
      });
    }
    notifyListeners();
  }

  void _pararMetronomo() {
    _metroReloj?.cancel();
    _metroReloj = null;
    final f = _rebase;
    if (f != null) r.posicion.removeListener(f);
    _rebase = null;
  }
}

/// El «tic» del metrónomo: un WAV cortito hecho aquí mismo, con un motor aparte del de la música.
class ClicEnsayo {
  ClicEnsayo._();
  static final i = ClicEnsayo._();

  Jugador? _motor;
  final Map<bool, Future<String>> _rutas = {};

  void sonar(bool agudo) => unawaited(_sonar(agudo));

  Future<void> _sonar(bool agudo) async {
    if (kIsWeb) return;
    try {
      final ruta = await (_rutas[agudo] ??= _escribir(agudo));
      final j = _motor ??= Jugador.crearAparte();
      await j.setVolume(70);
      await j.open(Fuente.archivo(ruta));
    } catch (_) {}
  }

  Future<String> _escribir(bool agudo) async {
    final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}caudal_clic_${agudo ? 'uno' : 'tic'}.wav');
    await f.writeAsBytes(wavClic(agudo), flush: true);
    return f.path;
  }
}

/// Un clic de 40 ms (1,5 kHz el 1 del compás, 1 kHz los demás) en WAV de 16 bits.
Uint8List wavClic(bool agudo, {int hz = 22050}) {
  final n = (hz * 0.04).round();
  final datos = ByteData(44 + n * 2);
  void texto(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      datos.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  texto(0, 'RIFF');
  datos.setUint32(4, 36 + n * 2, Endian.little);
  texto(8, 'WAVE');
  texto(12, 'fmt ');
  datos.setUint32(16, 16, Endian.little);
  datos.setUint16(20, 1, Endian.little);
  datos.setUint16(22, 1, Endian.little);
  datos.setUint32(24, hz, Endian.little);
  datos.setUint32(28, hz * 2, Endian.little);
  datos.setUint16(32, 2, Endian.little);
  datos.setUint16(34, 16, Endian.little);
  texto(36, 'data');
  datos.setUint32(40, n * 2, Endian.little);
  final f = agudo ? 1500.0 : 1000.0;
  for (var i = 0; i < n; i++) {
    final v = sin(2 * pi * f * i / hz) * exp(-i / hz * 90) * 0.8;
    datos.setInt16(44 + i * 2, (v * 32767).round(), Endian.little);
  }
  return datos.buffer.asUint8List();
}
