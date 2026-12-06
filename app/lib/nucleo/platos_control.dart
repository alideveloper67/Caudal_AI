// La mesa de los Platos en vivo: dos motores (libmpv a través de media_kit en el teléfono) con su
// ecualizador por `af-command`, SYNC de tempo y fase con corrección de deriva, CUE, puntos rápidos,
// bucles por pulsos, empujar y arrastrar, crossfader con curvas, efectos y la grabación de la línea de
// tiempo (`set_grabado.dart`). Las cuentas están en `platos.dart`; aquí solo se aplican y se anotan.
//
// Lo que se manda a cada motor es lo mismo que anota el grabador (velocidad, volumen lineal, perillas,
// bucle, saltos), así el render suena como lo que se oyó.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'coleccion.dart' show Json;
import 'platos.dart';
import 'ritmo.dart';
import 'set_grabado.dart';

/// Un motor de sonido para un plato (mpv en el teléfono; uno de mentira en las pruebas).
abstract class MotorPlato {
  /// Abre la canción en pausa al principio.
  Future<void> abrir(String origen);
  Future<void> reproducir();
  Future<void> pausar();
  Future<void> ir(double segundos);
  Future<void> velocidad(double v);

  /// Volumen de mpv (0–100, cúbico).
  Future<void> volumen(double v);

  /// Propiedad de mpv (`af`, `audio-pitch-correction`, `ab-loop-a`…). Lanza si mpv la rechaza.
  Future<void> propiedad(String clave, String valor);

  /// Orden de mpv (`af-command`…).
  Future<void> orden(List<String> orden);

  /// La posición exacta ahora (consulta a mpv), o null.
  Future<double?> posicion();

  Stream<double> get posiciones;
  Stream<double> get duraciones;
  Stream<bool> get terminado;
  Future<void> cerrar();
}

typedef CrearMotorPlato = MotorPlato Function();

/// Lo que pide la mesa a la pantalla al cambiar los puntos de una canción (para guardarlos): el CUE,
/// los 8 pads (formato «puntos_dj») y el color de cada pad (null = el de siempre).
typedef GuardarCues = void Function(String clave, double cue, List<double?> cues, List<int?> colores);

/// Un plato: la canción cargada y todo su estado.
class Plato {
  Plato(this.id);
  final String id;

  MotorPlato? motor;
  Json? pista;
  AnalisisRitmo? ritmo;
  RejillaPlato rejilla = RejillaPlato.vacia();
  double duracion = 0;
  bool cargando = false;
  String? error;

  bool sonando = false;

  /// pitch elegido (−rango…+rango) y el rango (0,08 o 0,16)
  double pitch = 0;
  double rango = 0.08;
  bool tonoFijo = true;
  bool sync = false;

  /// ajustes que se multiplican a la velocidad: corrección de deriva y empujar con el dedo
  double ajusteDeriva = 1;
  double empuje = 1;

  double cue = 0;
  final List<double?> cues = List.filled(cuantosCues, null);

  /// El color elegido para cada pad (ARGB), o null para el de siempre ([coloresPuntos]).
  final List<int?> coloresCues = List.filled(cuantosCues, null);

  /// El último punto que se borró de cada pad (para reponerlo con una pulsación larga).
  final List<double?> borrados = List.filled(cuantosCues, null);

  /// «Q»: los saltos a los pads caen en el mismo punto del pulso (con SYNC siempre).
  bool cuantizar = true;

  /// El color con que se pinta el pad [i].
  int colorCue(int i) => coloresCues[i] ?? coloresPuntos[i % coloresPuntos.length];

  (double, double)? bucle;
  int pulsosBucle = 4;

  EqPlato eq = const EqPlato();
  bool sinEq = false;
  double volumen = 1;

  final Set<FxPlato> fx = {};
  final Set<FxPlato> fxFijos = {};
  bool corteCerrado = false;

  // posición estimada entre avisos del motor
  double _posBase = 0;
  double _relojBase = 0;

  // lo último que se mandó (para no repetir ni anotar de más)
  double? _vEnviada;
  bool? _tonoEnviado;
  double? _gEnviada;

  bool get cargado => pista != null && motor != null;
  double get velocidadBase => 1 + pitch;
  double get velocidad => velocidadBase * ajusteDeriva * empuje;

  /// El tempo que se oye (BPM de la canción × velocidad); 0 sin pulso.
  double get bpmOido {
    final b = ritmo?.valido == true ? ritmo!.bpm : 0.0;
    return b * velocidadBase;
  }

  String get titulo => '${pista?['titulo'] ?? ''}';
  String get artista => '${pista?['artista'] ?? ''}';
  String get clave => '${pista?['clave'] ?? ''}';
}

class MesaPlatos extends ChangeNotifier {
  MesaPlatos({
    required CrearMotorPlato crearMotor,
    double Function()? reloj,
    this.puedeTonoFijo = true,
    this.guardarCues,
    this.latenciaSalida = 0.06,
    bool vigilar = true,
  })  : _crear = crearMotor,
        _reloj = reloj ?? _relojPropio() {
    if (vigilar) {
      _vigia = Timer.periodic(const Duration(milliseconds: 300), (_) => unawaited(_vigilarFase()));
      _fxReloj = Timer.periodic(const Duration(milliseconds: 10), (_) => _tickFx());
    }
  }

  static double Function() _relojPropio() {
    final s = Stopwatch()..start();
    return () => s.elapsedMicroseconds / 1e6;
  }

  final CrearMotorPlato _crear;
  final double Function() _reloj;

  /// ¿Puede mantener el tono al cambiar la velocidad? (hace falta `scaletempo`: Android sí, iPhone no)
  final bool puedeTonoFijo;
  final GuardarCues? guardarCues;

  /// Segundos que tarda un cambio de volumen en oírse (el corte se adelanta eso). Hay que afinarlo en un
  /// teléfono real: depende de la salida de sonido.
  final double latenciaSalida;

  final a = Plato('a');
  final b = Plato('b');
  Plato plato(String id) => id == 'b' ? b : a;
  Plato otro(Plato p) => identical(p, a) ? b : a;
  List<Plato> get platos => [a, b];

  double cruce = 0;
  CurvaCruce curva = CurvaCruce.suave;

  /// Modo práctica: se mezcla a oído, así que SYNC queda apagado.
  bool practica = false;

  void ponerPractica(bool v) {
    practica = v;
    if (v) {
      for (final p in platos) {
        if (p.sync) {
          p.sync = false;
          p.ajusteDeriva = 1;
          unawaited(_aplicarVelocidad(p));
        }
      }
    }
    _notificar();
  }

  GrabadorSet? _grabador;
  bool get grabando => _grabador != null;
  double get segundosGrabados => _grabador?.transcurrido ?? 0;

  Timer? _vigia, _fxReloj;
  bool _cerrado = false;
  final List<StreamSubscription<Object?>> _subs = [];

  /// Avisos para la pantalla (texto claro de lo que pasó o por qué no se pudo).
  final avisos = StreamController<String>.broadcast();

  void _avisar(String t) {
    if (!avisos.isClosed) avisos.add(t);
  }

  double get ahora => _reloj();

  @override
  void dispose() {
    _cerrado = true;
    _vigia?.cancel();
    _fxReloj?.cancel();
    for (final t in _temporizadores) {
      t.cancel();
    }
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    for (final p in platos) {
      final m = p.motor;
      p.motor = null;
      if (m != null) unawaited(m.cerrar().catchError((_) {}));
    }
    unawaited(avisos.close());
    super.dispose();
  }

  void _notificar() {
    if (!_cerrado) notifyListeners();
  }

  final List<Timer> _temporizadores = [];

  Timer _despues(Duration d, void Function() f) {
    late Timer t;
    t = Timer(d, () {
      _temporizadores.remove(t);
      if (!_cerrado) f();
    });
    _temporizadores.add(t);
    return t;
  }

  // ------------------------------------------------------------ posición

  /// Dónde va la canción del plato ahora (estimado entre avisos del motor, con el bucle).
  double posicion(Plato p) {
    if (!p.sonando) return p._posBase;
    final dt = max(0.0, _reloj() - p._relojBase) * p.velocidad;
    final bu = p.bucle;
    var x = avanzarConBucle(p._posBase, dt, bu?.$1, bu?.$2);
    if (p.duracion > 0) x = min(x, p.duracion);
    return x;
  }

  void _fijarPos(Plato p, double pos) {
    p._posBase = max(0.0, pos);
    p._relojBase = _reloj();
  }

  void _alPosicion(Plato p, double pos) {
    // el aviso del motor manda (salvo saltos pequeños hacia atrás por redondeo mientras suena)
    final est = posicion(p);
    if (p.sonando && pos < est && est - pos < 0.03 && p.bucle == null) return;
    _fijarPos(p, pos);
  }

  // ------------------------------------------------------------ grabación

  void _anotar(String tipo, Plato p, [Map<String, Object?> datos = const {}]) =>
      _grabador?.anotar(tipo, plato: p.id, datos: datos);

  /// Empieza a grabar: anota el estado entero de los dos platos en t = 0.
  void empezarGrabacion() {
    if (_grabador != null) return;
    final g = _grabador = GrabadorSet(reloj: _reloj);
    for (final p in platos) {
      if (!p.cargado) continue;
      final id = g.pista(p.pista!, duracion: p.duracion, bpm: p.ritmo?.valido == true ? p.ritmo!.bpm : 0,
          camelot: p.ritmo?.camelotFiable ?? '');
      _anotar('carga', p, {'pista': id});
      _anotar('velocidad', p, {'v': p.velocidad, 'tono_fijo': p.tonoFijo && puedeTonoFijo});
      _anotar('eq', p, p.eq.aJson());
      _anotar('volumen', p, {'g': _ganancia(p)});
      final bu = p.bucle;
      if (bu != null) _anotar('bucle', p, {'a': bu.$1, 'b': bu.$2});
      if (p.sonando) _anotar('play', p, {'pos': posicion(p)});
    }
    _notificar();
  }

  /// Termina la grabación y devuelve el set (null si no se grababa).
  SetGrabado? pararGrabacion() {
    final g = _grabador;
    if (g == null) return null;
    _grabador = null;
    _notificar();
    return g.terminar();
  }

  // ------------------------------------------------------------ cargar

  /// Carga [pista] en el plato [id] desde [origen] (archivo o enlace). [ritmo]: el análisis si ya está;
  /// [cue]/[cues]: los puntos guardados de esa canción.
  Future<bool> cargar(String id, Json pista, String origen,
      {AnalisisRitmo? ritmo, double? cue, List<double?>? cues, List<int?>? colores}) async {
    final p = plato(id);
    if (p.sonando) await _pausarMotor(p);
    p
      ..pista = pista
      ..cargando = true
      ..error = null
      ..duracion = ((pista['duracion'] as num?) ?? 0).toDouble()
      ..bucle = null
      ..sync = false
      ..ajusteDeriva = 1
      ..empuje = 1
      ..fx.clear()
      ..fxFijos.clear()
      ..corteCerrado = false;
    for (var i = 0; i < cuantosCues; i++) {
      p.cues[i] = cues != null && i < cues.length ? cues[i] : null;
      p.coloresCues[i] = colores != null && i < colores.length ? colores[i] : null;
      p.borrados[i] = null;
    }
    _ponerRitmo(p, ritmo);
    p.cue = cue ?? _cueInicial(p);
    _fijarPos(p, p.cue);
    _notificar();
    try {
      var m = p.motor;
      if (m == null) {
        m = p.motor = _crear();
        _escuchar(p, m);
      }
      await m.abrir(origen);
      await _ponerCadena(p);
      try {
        await m.propiedad('audio-pitch-correction', p.tonoFijo && puedeTonoFijo ? 'yes' : 'no');
      } catch (_) {}
      await _limpiarBucleMotor(p);
      p._vEnviada = null;
      p._gEnviada = null;
      await _aplicarVelocidad(p, anotar: false);
      await _aplicarVolumen(p, anotar: false);
      if (p.cue > 0) await m.ir(p.cue);
      _fijarPos(p, p.cue);
      p.cargando = false;
      final g = _grabador;
      if (g != null) {
        final idp = g.pista(pista, duracion: p.duracion, bpm: p.ritmo?.valido == true ? p.ritmo!.bpm : 0,
            camelot: p.ritmo?.camelotFiable ?? '');
        _anotar('carga', p, {'pista': idp});
        _anotar('velocidad', p, {'v': p.velocidad, 'tono_fijo': p.tonoFijo && puedeTonoFijo});
        _anotar('eq', p, p.eq.aJson());
        _anotar('volumen', p, {'g': _ganancia(p)});
        if (p.cue > 0) _anotar('salto', p, {'pos': p.cue});
      }
      _notificar();
      return true;
    } catch (_) {
      p
        ..cargando = false
        ..pista = null
        ..error = 'No se pudo abrir «${pista['titulo'] ?? 'esa canción'}». Prueba con otra o descárgala primero.';
      _avisar(p.error!);
      _notificar();
      return false;
    }
  }

  void _escuchar(Plato p, MotorPlato m) {
    _subs.add(m.posiciones.listen((s) => _alPosicion(p, s)));
    _subs.add(m.duraciones.listen((d) {
      if (d > 0 && (d - p.duracion).abs() > 0.05) {
        p.duracion = d;
        _notificar();
      }
    }));
    _subs.add(m.terminado.listen((fin) {
      if (fin && p.sonando) {
        p.sonando = false;
        _fijarPos(p, p.duracion);
        _anotar('pausa', p, {'pos': p.duracion});
        _notificar();
      }
    }));
  }

  double _cueInicial(Plato p) {
    final r = p.ritmo;
    if (r == null || !r.valido) return 0;
    if (p.rejilla.valida) {
      // el primer tiempo fuerte desde que empieza la música
      final desde = max(0.0, r.inicioMusica - 0.05);
      var i = p.rejilla.pulsoEn(desde).ceil();
      while (!p.rejilla.esInicioDeCompas(i)) {
        i++;
      }
      return max(0.0, p.rejilla.tiempoDePulso(i.toDouble()));
    }
    return max(0.0, r.inicioMusica);
  }

  void _ponerRitmo(Plato p, AnalisisRitmo? r) {
    p.ritmo = r;
    p.rejilla = RejillaPlato.de(r, duracion: p.duracion);
  }

  /// Llega el análisis de ritmo de la canción del plato (se analizó después de cargarla).
  void ponerRitmo(String id, AnalisisRitmo? r) {
    final p = plato(id);
    final sinCue = p.cue == 0 && !p.sonando && posicion(p) == 0;
    _ponerRitmo(p, r);
    if (sinCue) p.cue = _cueInicial(p);
    _notificar();
  }

  Future<void> _ponerCadena(Plato p) async {
    final m = p.motor;
    if (m == null) return;
    try {
      await m.propiedad('af', cadenaPlato(p.id, p.eq));
      p.sinEq = false;
    } catch (_) {
      p.sinEq = true;
    }
  }

  // ------------------------------------------------------------ volumen y velocidad

  double _ganancia(Plato p) {
    final (ga, gb) = gananciasCruce(cruce, curva);
    final x = identical(p, a) ? ga : gb;
    return margenCanal * gananciaCanal(p.volumen) * x * (p.corteCerrado ? 0 : 1);
  }

  /// La ganancia lineal que lleva el plato ahora (para el medidor de la pantalla).
  double ganancia(Plato p) => _ganancia(p);

  Future<void> _aplicarVolumen(Plato p, {bool anotar = true}) async {
    final m = p.motor;
    if (m == null) return;
    final g = _ganancia(p);
    if (p._gEnviada != null && (p._gEnviada! - g).abs() < 1e-4) return;
    p._gEnviada = g;
    if (anotar) _anotar('volumen', p, {'g': g});
    try {
      await m.volumen(volumenMpv(g));
    } catch (_) {}
  }

  Future<void> _aplicarVelocidad(Plato p, {bool anotar = true, bool? tonoFijo}) async {
    final m = p.motor;
    if (m == null) return;
    final v = p.velocidad.clamp(0.01, 4.0);
    final tono = tonoFijo ?? (p.tonoFijo && puedeTonoFijo);
    if (p._vEnviada != null && (p._vEnviada! - v).abs() < 1e-6 && p._tonoEnviado == tono) return;
    // la posición estimada sigue desde aquí con la velocidad nueva
    _fijarPos(p, posicion(p));
    if (p._tonoEnviado != tono) {
      try {
        await m.propiedad('audio-pitch-correction', tono ? 'yes' : 'no');
      } catch (_) {}
    }
    p._vEnviada = v;
    p._tonoEnviado = tono;
    if (anotar) _anotar('velocidad', p, {'v': v, 'tono_fijo': tono});
    try {
      await m.velocidad(v);
    } catch (_) {}
  }

  Future<void> ponerVolumen(String id, double v) async {
    final p = plato(id);
    p.volumen = v.clamp(0.0, 1.0);
    _notificar();
    await _aplicarVolumen(p);
  }

  Future<void> ponerCruce(double x) async {
    cruce = x.clamp(-1.0, 1.0);
    _notificar();
    await _aplicarVolumen(a);
    await _aplicarVolumen(b);
  }

  Future<void> ponerCurva(CurvaCruce c) async {
    curva = c;
    _notificar();
    await _aplicarVolumen(a);
    await _aplicarVolumen(b);
  }

  // ------------------------------------------------------------ ecualizador y filtro

  final Map<String, EqPlato> _eqEnviado = {};
  final Map<String, bool> _enviandoEq = {};

  Future<void> ponerEq(String id, String banda, double v) async {
    final p = plato(id);
    p.eq = p.eq.conPerilla(banda, v.clamp(-1.0, 1.0));
    _notificar();
    await _enviarEq(p);
  }

  /// Manda el ecualizador al motor con `af-command` (sin cortar el sonido). Si llegan muchos cambios
  /// seguidos (arrastrar la perilla) se manda solo el último.
  Future<void> _enviarEq(Plato p) async {
    if (_enviandoEq[p.id] == true) return;
    _enviandoEq[p.id] = true;
    try {
      while (!_cerrado) {
        final antes = _eqEnviado[p.id] ?? const EqPlato();
        final ahora = p.eq;
        final ordenes = ordenesEqPlato(p.id, antes, ahora);
        if (ordenes.isEmpty) break;
        _eqEnviado[p.id] = ahora;
        _anotar('eq', p, ahora.aJson());
        final m = p.motor;
        if (m == null || p.sinEq) continue;
        for (final (orden, valor, filtro) in ordenes) {
          try {
            await m.orden(['af-command', etiquetaPlato(p.id), orden, valor, filtro]);
          } catch (_) {}
        }
      }
    } finally {
      _enviandoEq[p.id] = false;
    }
  }

  // ------------------------------------------------------------ play, CUE y puntos rápidos

  Future<void> _pausarMotor(Plato p) async {
    final pos = posicion(p);
    p.sonando = false;
    _fijarPos(p, pos);
    _anotar('pausa', p, {'pos': pos});
    try {
      await p.motor?.pausar();
    } catch (_) {}
  }

  Future<void> _sonarMotor(Plato p) async {
    final m = p.motor;
    if (m == null) return;
    var pos = posicion(p);
    if (p.duracion > 0 && pos >= p.duracion - 0.05) return _avisar('La canción del plato ${p.id.toUpperCase()} ya terminó.');
    // en SYNC entra en fase con el maestro
    final o = otro(p);
    if (p.sync && o.sonando && o.rejilla.valida && p.rejilla.valida) {
      final m2 = multiploSync(o.bpmOido, p.ritmo!.bpm);
      final destino = posicionEnFase(p.rejilla, pos, o.rejilla.pulsoEn(posicion(o)), m2);
      if ((destino - pos).abs() > 0.001) {
        pos = destino;
        await m.ir(pos);
        _anotar('salto', p, {'pos': pos});
      }
    }
    _fijarPos(p, pos);
    p.sonando = true;
    _anotar('play', p, {'pos': pos});
    _medidas[p.id]?.clear();
    try {
      await m.reproducir();
    } catch (_) {}
  }

  Future<void> alternarPlay(String id) async {
    final p = plato(id);
    if (!p.cargado || p.cargando) return;
    if (p.sonando) {
      await _pausarMotor(p);
    } else {
      await _sonarMotor(p);
    }
    _notificar();
  }

  Future<void> _ir(Plato p, double pos) async {
    pos = pos.clamp(0.0, p.duracion > 0 ? max(0.0, p.duracion - 0.05) : double.infinity);
    _fijarPos(p, pos);
    _anotar('salto', p, {'pos': pos});
    _medidas[p.id]?.clear();
    try {
      await p.motor?.ir(pos);
    } catch (_) {}
  }

  bool _previaCue = false;

  /// El botón CUE (al estilo de un CDJ): sonando vuelve al CUE y pausa; en pausa fuera del CUE lo fija
  /// ahí (al pulso más cercano); en pausa sobre el CUE suena mientras se mantiene.
  Future<AccionCue?> pulsarCue(String id) async {
    final p = plato(id);
    if (!p.cargado) return null;
    final accion = alPulsarCue(sonando: p.sonando, pos: posicion(p), cue: p.cue);
    switch (accion) {
      case AccionCue.volverYPausar:
        await _pausarMotor(p);
        await _ir(p, p.cue);
      case AccionCue.fijarAqui:
        final aqui = p.rejilla.valida ? p.rejilla.cuantizar(posicion(p)) : posicion(p);
        p.cue = max(0.0, aqui);
        await _ir(p, p.cue);
        _guardarCues(p);
      case AccionCue.previa:
        _previaCue = true;
        await _sonarMotor(p);
    }
    _notificar();
    return accion;
  }

  Future<void> soltarCue(String id) async {
    final p = plato(id);
    if (!_previaCue) return;
    _previaCue = false;
    if (p.sonando) {
      await _pausarMotor(p);
      await _ir(p, p.cue);
    }
    _notificar();
  }

  void _guardarCues(Plato p) => guardarCues?.call(p.clave, p.cue, List.of(p.cues), List.of(p.coloresCues));

  double _aqui(Plato p) {
    final pos = posicion(p);
    return max(0.0, p.rejilla.valida ? p.rejilla.cuantizar(pos) : pos);
  }

  /// Punto rápido [i]: vacío lo guarda aquí (al pulso); lleno salta a él. Con SYNC o «Q», mientras
  /// suena cae en el mismo punto del pulso ([destinoPunto]) para no descuadrar la mezcla.
  Future<void> tocarCue(String id, int i) async {
    final p = plato(id);
    if (!p.cargado || i < 0 || i >= cuantosCues) return;
    final c = p.cues[i];
    if (c == null) {
      p.cues[i] = _aqui(p);
      p.borrados[i] = null;
      _guardarCues(p);
      _notificar();
      return;
    }
    final destino = destinoPunto(p.rejilla, pos: posicion(p), punto: c, cuantizado: p.sync || p.cuantizar, sonando: p.sonando);
    if (p.bucle != null) await _quitarBucle(p);
    await _ir(p, destino);
    _notificar();
  }

  /// Borra el pad [i] (se recuerda para poder reponerlo).
  void borrarCue(String id, int i) {
    final p = plato(id);
    if (i < 0 || i >= cuantosCues || p.cues[i] == null) return;
    p.borrados[i] = p.cues[i];
    p.cues[i] = null;
    _guardarCues(p);
    _notificar();
  }

  /// Repone el pad [i]: el que se borró si estaba vacío y hay uno; si no, lo mueve a donde va la
  /// canción ahora (al pulso).
  void reponerCue(String id, int i) {
    final p = plato(id);
    if (!p.cargado || i < 0 || i >= cuantosCues) return;
    final viejo = p.borrados[i];
    p.cues[i] = p.cues[i] == null && viejo != null ? viejo : _aqui(p);
    p.borrados[i] = null;
    _guardarCues(p);
    _notificar();
  }

  /// Cambia el color del pad [i] (null = el de siempre).
  void pintarCue(String id, int i, int? color) {
    final p = plato(id);
    if (i < 0 || i >= cuantosCues) return;
    p.coloresCues[i] = color == coloresPuntos[i % coloresPuntos.length] ? null : color;
    _guardarCues(p);
    _notificar();
  }

  /// Enciende o apaga «Q» (saltos cuantizados) en el plato.
  void alternarCuantizar(String id) {
    final p = plato(id);
    p.cuantizar = !p.cuantizar;
    _notificar();
  }

  // ------------------------------------------------------------ tempo y SYNC

  Future<void> ponerPitch(String id, double pitch, {bool desdeSync = false}) async {
    final p = plato(id);
    if (!desdeSync && p.sync) p.sync = false; // mover el pitch a mano suelta el SYNC
    p.pitch = pitch.clamp(-p.rango, p.rango);
    _notificar();
    await _aplicarVelocidad(p);
    // si el otro le sigue, va detrás
    final o = otro(p);
    if (!desdeSync && o.sync) await _seguir(o, alinear: false);
  }

  Future<void> ponerRango(String id, double rango) async {
    final p = plato(id);
    p.rango = rango;
    if (p.pitch.abs() > rango) await ponerPitch(id, p.pitch.clamp(-rango, rango));
    _notificar();
  }

  Future<void> alternarTonoFijo(String id) async {
    final p = plato(id);
    if (!puedeTonoFijo) {
      _avisar('Este teléfono no puede mantener el tono al cambiar la velocidad: suena como un vinilo.');
      return;
    }
    p.tonoFijo = !p.tonoFijo;
    _notificar();
    await _aplicarVelocidad(p);
  }

  /// SYNC: el plato iguala el tempo que se oye del otro (el maestro) y entra en su fase; mientras siga
  /// en SYNC, la deriva se corrige sola. Pide pulso en las dos canciones.
  Future<void> alternarSync(String id) async {
    final p = plato(id);
    if (p.sync) {
      p.sync = false;
      p.ajusteDeriva = 1;
      _notificar();
      await _aplicarVelocidad(p);
      return;
    }
    if (practica) return _avisar('En el modo práctica se mezcla a oído: SYNC está apagado hasta que termines.');
    final o = otro(p);
    if (!p.cargado || !o.cargado) return _avisar('Carga una canción en los dos platos para usar SYNC.');
    if (!p.rejilla.valida || !o.rejilla.valida) {
      return _avisar('Falta el ritmo de ${!p.rejilla.valida ? 'esta canción' : 'la del otro plato'}: espera a que se analice o escribe su tempo en el Mezclador.');
    }
    if (velocidadSync(o.bpmOido, p.ritmo!.bpm) == null) {
      return _avisar('Los tempos están demasiado lejos (más de 16 %) para igualarlos.');
    }
    o.sync = false;
    o.ajusteDeriva = 1;
    p.sync = true;
    await _seguir(p, alinear: true);
    _notificar();
  }

  Future<void> _seguir(Plato p, {required bool alinear}) async {
    final o = otro(p);
    final v = p.ritmo?.valido == true ? velocidadSync(o.bpmOido, p.ritmo!.bpm) : null;
    if (v == null) {
      p.sync = false;
      _avisar('SYNC se soltó: los tempos quedaron demasiado lejos.');
      _notificar();
      return;
    }
    if ((v - 1).abs() > p.rango) p.rango = rangosPitch.last;
    p.pitch = v - 1;
    p.ajusteDeriva = 1;
    await _aplicarVelocidad(p);
    if (alinear && p.sonando && o.sonando) await _alinear(p);
    _notificar();
  }

  Future<void> _alinear(Plato p) async {
    final o = otro(p);
    final m = multiploSync(o.bpmOido, p.ritmo!.bpm);
    final pos = posicion(p);
    final destino = posicionEnFase(p.rejilla, pos, o.rejilla.pulsoEn(posicion(o)), m);
    if ((destino - pos).abs() > 0.002) await _ir(p, destino);
  }

  // corrección de deriva: las últimas medidas de error (ms) por plato
  final Map<String, List<double>> _medidas = {'a': [], 'b': []};
  double _esperaDeriva = 0;
  bool _midiendo = false;

  /// Cada 0,3 s: si un plato está en SYNC y los dos suenan, mide la fase con la posición exacta de cada
  /// motor y corrige (acelerando apenas o, si es mucho, con un salto). Mediana de 3 medidas: lo que
  /// informa mpv tiene ruido de unos ms.
  Future<void> _vigilarFase() async {
    if (_midiendo || _cerrado) return;
    final s = a.sync ? a : (b.sync ? b : null);
    if (s == null) return;
    final o = otro(s);
    if (!s.sonando || !o.sonando || !s.rejilla.valida || !o.rejilla.valida || s.empuje != 1 || o.empuje != 1) return;
    if (s.bucle != null || o.bucle != null || s.fx.contains(FxPlato.freno) || o.fx.contains(FxPlato.freno)) return;
    if (_reloj() < _esperaDeriva) return;
    _midiendo = true;
    try {
      final po = await o.motor?.posicion();
      final ps = await s.motor?.posicion();
      if (po == null || ps == null || _cerrado) return;
      final m = multiploSync(o.bpmOido, s.ritmo!.bpm);
      final d = desfasePulsos(o.rejilla.pulsoEn(po), s.rejilla.pulsoEn(ps), m);
      final err = errorFaseMs(d, o.rejilla.periodoEn(po), o.velocidad);
      final lista = _medidas[s.id]!..add(err);
      if (lista.length > 3) lista.removeAt(0);
      if (lista.length < 3) return;
      final orden = [...lista]..sort();
      final mediana = orden[1];
      final c = CorreccionDeriva.para(mediana, correccionFase(d, s.rejilla.periodoEn(ps), m));
      if (c.nada) return;
      lista.clear();
      if (c.salto != 0) {
        await _ir(s, ps + c.salto);
        _esperaDeriva = _reloj() + 0.6;
      } else {
        s.ajusteDeriva = c.factor;
        await _aplicarVelocidad(s);
        _esperaDeriva = _reloj() + c.segundos + 0.4;
        _despues(Duration(milliseconds: (c.segundos * 1000).round()), () async {
          s.ajusteDeriva = 1;
          await _aplicarVelocidad(s);
        });
      }
    } finally {
      _midiendo = false;
    }
  }

  // ------------------------------------------------------------ empujar y arrastrar

  /// Empujar con el dedo mientras suena: más rápido (factor > 1) o más lento (< 1); 1 = soltar.
  Future<void> empujar(String id, double factor) async {
    final p = plato(id);
    if (!p.sonando) return;
    p.empuje = factor.clamp(0.8, 1.2);
    await _aplicarVelocidad(p);
  }

  /// Mover la canción con el dedo en pausa ([segundos] de la canción, + adelante).
  Future<void> arrastrar(String id, double segundos) async {
    final p = plato(id);
    if (!p.cargado || p.sonando) return;
    await _ir(p, posicion(p) + segundos);
    _notificar();
  }

  /// Ir a un punto (tocar la onda entera en pausa).
  Future<void> irA(String id, double pos) async {
    final p = plato(id);
    if (!p.cargado) return;
    await _ir(p, pos);
    _notificar();
  }

  // ------------------------------------------------------------ bucles

  Future<void> _ponerBucleMotor(Plato p, (double, double)? bu) async {
    final m = p.motor;
    if (m == null) return;
    try {
      await m.propiedad('ab-loop-a', bu == null ? 'no' : bu.$1.toStringAsFixed(4));
      await m.propiedad('ab-loop-b', bu == null ? 'no' : bu.$2.toStringAsFixed(4));
    } catch (_) {}
  }

  Future<void> _limpiarBucleMotor(Plato p) => _ponerBucleMotor(p, null);

  Future<void> _fijarBucle(Plato p, (double, double)? bu) async {
    _fijarPos(p, posicion(p));
    p.bucle = bu;
    _anotar('bucle', p, {'a': bu?.$1, 'b': bu?.$2});
    await _ponerBucleMotor(p, bu);
  }

  Future<void> _quitarBucle(Plato p) => _fijarBucle(p, null);

  /// Pone o quita el bucle de [Plato.pulsosBucle] pulsos desde el pulso más cercano.
  Future<void> alternarBucle(String id) async {
    final p = plato(id);
    if (!p.cargado) return;
    if (p.bucle != null) {
      await _quitarBucle(p);
    } else {
      final bu = bucleDesde(p.rejilla, posicion(p), p.pulsosBucle.toDouble());
      if (bu == null) return _avisar('Para los bucles por pulsos hace falta el ritmo de la canción. Espera a que se analice.');
      await _fijarBucle(p, bu);
    }
    _notificar();
  }

  /// Bucle a la mitad o al doble (si está puesto, cambia su largo sin mover el inicio).
  Future<void> largoBucle(String id, {required bool doble}) async {
    final p = plato(id);
    p.pulsosBucle = doble ? bucleDoble(p.pulsosBucle) : bucleMitad(p.pulsosBucle);
    final bu = p.bucle;
    if (bu != null) {
      final nuevo = bucleConLargo(p.rejilla, bu.$1, p.pulsosBucle.toDouble());
      if (nuevo != null) {
        // si la canción ya pasó el nuevo final, vuelve al inicio del bucle (como mpv al llegar a B)
        final pos = posicion(p);
        await _fijarBucle(p, nuevo);
        if (pos >= nuevo.$2) await _ir(p, nuevo.$1 + (pos - nuevo.$1) % (nuevo.$2 - nuevo.$1));
      }
    }
    _notificar();
  }

  // ------------------------------------------------------------ efectos

  final Map<String, ({double filtro, double desde})> _barrido = {};
  final Map<String, ({double pos, double reloj, (double, double)? previo})> _repetir = {};

  bool fxActivo(String id, FxPlato fx) => plato(id).fx.contains(fx);

  /// Enciende o apaga un efecto. [fijo]: queda puesto hasta volver a tocarlo (si no, es mientras se mantiene).
  Future<void> ponerFx(String id, FxPlato fx, bool activo, {bool fijo = false}) async {
    final p = plato(id);
    if (!p.cargado) return;
    if (activo && fx != FxPlato.barrido && fx != FxPlato.freno && !p.rejilla.valida) {
      return _avisar('«${fx.nombre}» va pegado al pulso: hace falta el ritmo de la canción.');
    }
    if (activo == p.fx.contains(fx)) {
      if (activo && fijo) p.fxFijos.add(fx);
      _notificar();
      return;
    }
    if (activo) {
      p.fx.add(fx);
      if (fijo) p.fxFijos.add(fx);
    } else {
      p.fx.remove(fx);
      p.fxFijos.remove(fx);
    }
    _anotar('fx', p, {'nombre': fx.name, 'activo': activo});
    switch (fx) {
      case FxPlato.corte:
        if (!activo && p.corteCerrado) {
          p.corteCerrado = false;
          await _aplicarVolumen(p);
        }
      case FxPlato.barrido:
        if (activo) {
          _barrido[p.id] = (filtro: p.eq.filtro, desde: _reloj());
        } else {
          final b0 = _barrido.remove(p.id);
          if (b0 != null) await _volverFiltro(p, b0.filtro);
        }
      case FxPlato.freno:
        if (activo) unawaited(_frenar(p));
      case FxPlato.repetir:
        if (activo) {
          final bu = bucleRepetir(p.rejilla, posicion(p), pulsoRepetir);
          if (bu == null) break;
          _repetir[p.id] = (pos: posicion(p), reloj: _reloj(), previo: p.bucle);
          await _fijarBucle(p, bu);
        } else {
          final r = _repetir.remove(p.id);
          if (r != null) {
            // slip: sigue donde iría si no hubiera repetido
            final dt = (_reloj() - r.reloj) * p.velocidad;
            final destino = p.sonando ? avanzarConBucle(r.pos, dt, r.previo?.$1, r.previo?.$2) : r.pos;
            await _fijarBucle(p, r.previo);
            await _ir(p, destino);
          }
        }
    }
    _notificar();
  }

  Future<void> _volverFiltro(Plato p, double hasta) async {
    final desde = p.eq.filtro;
    for (var i = 1; i <= 6; i++) {
      if (_cerrado) return;
      p.eq = p.eq.con(filtro: desde + (hasta - desde) * i / 6);
      await _enviarEq(p);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    _notificar();
  }

  /// Freno: la velocidad cae a cero en un pulso (sin tono fijo, como un vinilo) y el plato queda en pausa.
  Future<void> _frenar(Plato p) async {
    if (!p.sonando) {
      p.fx.remove(FxPlato.freno);
      _notificar();
      return;
    }
    final periodo = p.rejilla.valida ? p.rejilla.periodoEn(posicion(p)) / max(0.01, p.velocidad) : 0.5;
    final segundos = periodo.clamp(0.3, 1.0);
    final v0 = p.velocidad;
    final pasos = pasosFreno(v0, segundos);
    for (final v in pasos) {
      if (_cerrado || !p.sonando) break;
      p.empuje = v / (p.velocidadBase * p.ajusteDeriva);
      await _aplicarVelocidad(p, tonoFijo: false);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (_cerrado) return;
    if (p.sonando) await _pausarMotor(p);
    p.empuje = 1;
    await _aplicarVelocidad(p);
    p.fx.remove(FxPlato.freno);
    p.fxFijos.remove(FxPlato.freno);
    _notificar();
  }

  /// Cada 10 ms: el corte (abre y cierra el volumen pegado a la rejilla, adelantado lo que tarda en oírse)
  /// y el barrido del filtro.
  void _tickFx() {
    if (_cerrado) return;
    for (final p in platos) {
      if (p.fx.contains(FxPlato.corte) && p.rejilla.valida) {
        final futuro = posicion(p) + (p.sonando ? latenciaSalida * p.velocidad : 0);
        final cerrado = p.sonando && !corteAbierto(p.rejilla.pulsoEn(futuro));
        if (cerrado != p.corteCerrado) {
          p.corteCerrado = cerrado;
          unawaited(_aplicarVolumen(p));
        }
      }
      final bz = _barrido[p.id];
      if (bz != null && p.fx.contains(FxPlato.barrido)) {
        final periodo = p.rejilla.valida ? p.rejilla.periodoEn(posicion(p)) / max(0.01, p.velocidad) : 0.5;
        final i = (_reloj() - bz.desde) / periodo;
        final f = filtroBarrido(bz.filtro, i);
        if ((f - p.eq.filtro).abs() > 0.01) {
          p.eq = p.eq.con(filtro: f);
          unawaited(_enviarEq(p));
          _notificar();
        }
      }
    }
  }

  // ------------------------------------------------------------ el pulso para otros (sampler, práctica)

  /// El plato que marca el pulso ahora: el que suena con ritmo y más se oye (null si ninguno).
  Plato? get platoQueMarca {
    Plato? mejor;
    for (final p in platos) {
      if (!p.sonando || !p.rejilla.valida) continue;
      if (mejor == null || _ganancia(p) > _ganancia(mejor)) mejor = p;
    }
    return mejor;
  }

  /// Segundos que faltan para el siguiente pulso (o fracción de pulso) del plato que marca; null si
  /// no suena nada con ritmo. 0 = ahora mismo.
  double? hastaElPulso({double fraccion = 1}) {
    final p = platoQueMarca;
    if (p == null) return null;
    return hastaSiguientePulso(p.rejilla, posicion(p), p.velocidad, fraccion: fraccion);
  }

  /// Anota en la grabación que sonó un sonido del sampler ([sonido], ganancia lineal [g], [voz]).
  void anotarMuestra(String sonido, double g, {int voz = 0}) =>
      _grabador?.anotar('muestra', datos: {'sonido': sonido, 'g': g, 'voz': voz});

  /// Qué tan cuadrados van los dos platos ahora, con la posición exacta de cada motor: (error de fase
  /// en ms de lo que se oye, error de tempo en fracción: 0,01 = 1 %). Null si no suenan los dos con
  /// ritmo o los tempos no se pueden comparar.
  Future<(double, double)?> medirMezcla() async {
    if (!a.sonando || !b.sonando || !a.rejilla.valida || !b.rejilla.valida) return null;
    final pa = await a.motor?.posicion() ?? posicion(a);
    final pb = await b.motor?.posicion() ?? posicion(b);
    if (_cerrado) return null;
    final ta = a.rejilla.bpmEn(pa) * a.velocidad, tb = b.rejilla.bpmEn(pb) * b.velocidad;
    if (ta <= 0 || tb <= 0) return null;
    final m = multiploSync(ta, b.rejilla.bpmEn(pb));
    final d = desfasePulsos(a.rejilla.pulsoEn(pa), b.rejilla.pulsoEn(pb), m);
    final err = errorFaseMs(d, a.rejilla.periodoEn(pa), a.velocidad);
    return (err, tb * m / ta - 1);
  }

  /// Para pruebas: un paso del reloj de efectos y del vigía de fase.
  @visibleForTesting
  void tickFx() => _tickFx();

  @visibleForTesting
  Future<void> vigilarFase() => _vigilarFase();
}
