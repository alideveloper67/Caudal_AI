// ignore_for_file: experimental_member_use

import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';

import '../nucleo/audifonos.dart';
import '../nucleo/coleccion.dart';

/// Por dónde suena ahora, para el perfil de audífonos: [clave] es lo que se recuerda
/// (`bt:<nombre>` para cada Bluetooth, `cable` para los de cable o USB, `manual` donde el sistema no
/// lo dice) y [nombre] lo que se enseña.
typedef SalidaAudifonos = ({String clave, String nombre, bool bluetooth});

/// De los dispositivos que dice el sistema, la salida que lleva perfil (null: la bocina del teléfono,
/// que no se corrige).
SalidaAudifonos? salidaAudifonosDe(Iterable<AudioDevice> dispositivos) {
  AudioDevice? bt, cable;
  for (final d in dispositivos) {
    if (!d.isOutput) continue;
    switch (d.type) {
      case AudioDeviceType.bluetoothA2dp || AudioDeviceType.bluetoothLe || AudioDeviceType.bluetoothSco:
        // el A2DP es el de la música: si un mismo aparato sale dos veces, gana ese
        if (bt == null || (d.type == AudioDeviceType.bluetoothA2dp && bt.type != AudioDeviceType.bluetoothA2dp)) bt = d;
      case AudioDeviceType.wiredHeadphones || AudioDeviceType.wiredHeadset || AudioDeviceType.usbAudio:
        cable ??= d;
      default:
        break;
    }
  }
  if (bt != null) {
    final n = bt.name.trim().isEmpty ? 'Bluetooth' : bt.name.trim();
    return (clave: 'bt:${normalizarNombre(n)}', nombre: n, bluetooth: true);
  }
  if (cable != null) return (clave: 'cable', nombre: 'Audífonos con cable', bluetooth: false);
  return null;
}

/// «Perfil de tus audífonos» (para todos): la corrección del modelo que eligió la persona para cada
/// salida (cada Bluetooth por su nombre, y los de cable) se pone sola cuando el sonido sale por ahí,
/// sumada al ecualizador propio ([conAudifonos]). El ecualizador adaptable de donadores sigue aparte.
/// Una sola instancia ([ControlAudifonos.i]) enlazada a la cuenta activa (main.dart).
class ControlAudifonos extends ChangeNotifier {
  ControlAudifonos._();
  static final ControlAudifonos i = ControlAudifonos._();

  /// Para pruebas: una instancia suelta, sin sistema de audio.
  @visibleForTesting
  ControlAudifonos.prueba();

  static const _clave = 'audifonos_perfil';

  Coleccion? _c;
  Future<void> Function()? _aplicarSonido;
  StreamSubscription<Set<AudioDevice>>? _sub;
  bool _detecta = false;

  /// salida (`bt:…`, `cable`, `manual`) -> (id del modelo, nombre que se enseña de la salida).
  final Map<String, ({String modelo, String nombre})> _asignados = {};

  /// Si la corrección está encendida (la persona puede apagarla sin olvidar sus audífonos).
  bool _activo = true;
  bool get activo => _activo;

  /// La salida de ahora (null: la bocina del teléfono o nada que corregir).
  SalidaAudifonos? _salida;
  SalidaAudifonos? get salida => _salida;

  /// ¿El sistema dice por dónde sale el sonido? Si no, el perfil se elige «para este equipo».
  bool get detecta => _detecta;

  /// «Antes / Después»: mientras es true suena sin la corrección, para comparar (no se guarda).
  bool _comparando = false;
  bool get comparando => _comparando;

  /// La salida a la que se asigna lo que se elige ahora.
  SalidaAudifonos get salidaParaElegir =>
      _salida ?? (clave: 'manual', nombre: _detecta ? 'Bocina del teléfono' : 'Este equipo', bluetooth: false);

  /// ¿Se puede elegir perfil para la salida de ahora? (en la bocina del teléfono no)
  bool get puedeElegir => _salida != null || !_detecta;

  /// El modelo elegido para la salida de ahora (o null).
  ModeloAudifono? get modeloActual {
    if (!puedeElegir) return null;
    return modeloPorId(_asignados[salidaParaElegir.clave]?.modelo);
  }

  /// Lo que parece estar conectado por su nombre de Bluetooth, si aún no se eligió nada.
  ModeloAudifono? get sugerido {
    final s = _salida;
    if (s == null || !s.bluetooth || _asignados.containsKey(s.clave)) return null;
    return modeloPorNombreDispositivo(s.nombre);
  }

  /// Las salidas recordadas con su modelo.
  List<({String clave, String nombre, ModeloAudifono modelo})> get recordados => [
        for (final e in _asignados.entries)
          if (modeloPorId(e.value.modelo) != null)
            (clave: e.key, nombre: e.value.nombre, modelo: modeloPorId(e.value.modelo)!)
      ];

  /// La curva que suena ahora (null: ninguna).
  List<BandaEq>? get curvaSonando => !_activo || _comparando ? null : modeloActual?.curva;

  /// Lo que pide el reproductor al montar el sonido: su ecualizador más la corrección de los audífonos.
  /// Se llama a menudo (el fundido pide la ganancia muchas veces por segundo): lo de la curva se
  /// calcula una vez por curva.
  (double, List<String>) combinar((double, List<String>) propio) {
    final curva = curvaSonando;
    if (curva == null) return propio;
    if (!identical(curva, _curvaHecha)) {
      _curvaHecha = curva;
      _hecho = combinarConPropio((0.0, const <String>[]), curva);
    }
    final (pre, partes) = _hecho!;
    if (partes.isEmpty) return propio;
    return (((propio.$1 + pre) * 100).roundToDouble() / 100, [...partes, ...propio.$2]);
  }

  List<BandaEq>? _curvaHecha;
  (double, List<String>)? _hecho;

  // ------------------------------------------------------------ enlace

  /// Se engancha a la cuenta: lee lo guardado y escucha por dónde sale el sonido. [aplicarSonido]
  /// rehace la cadena del reproductor. [dispositivos] cambia de dónde salen (pruebas).
  Future<void> enlazar(Coleccion c, Future<void> Function() aplicarSonido,
      {Stream<Set<AudioDevice>>? dispositivos, bool escuchar = true}) async {
    await soltar();
    _c = c;
    _aplicarSonido = aplicarSonido;
    await _leer();
    if (escuchar) _escuchar(dispositivos);
    notifyListeners();
    await _sonar();
  }

  void _escuchar(Stream<Set<AudioDevice>>? inyectado) {
    try {
      final flujo = inyectado ?? _flujoSistema();
      _sub = flujo.listen((ds) => ponerSalida(salidaAudifonosDe(ds), detecta: true), onError: (_) {});
    } catch (_) {
      // este equipo no dice por dónde suena: se elige para «este equipo»
    }
  }

  Stream<Set<AudioDevice>> _flujoSistema() async* {
    final s = await AudioSession.instance;
    yield await s.getDevices();
    yield* s.devicesStream;
  }

  /// Cambia la salida de ahora (lo llama el oyente del sistema; también las pruebas).
  void ponerSalida(SalidaAudifonos? s, {bool detecta = true}) {
    final antes = curvaSonando;
    final cambio = s?.clave != _salida?.clave || detecta != _detecta || s?.nombre != _salida?.nombre;
    _salida = s;
    _detecta = detecta;
    if (!cambio) return;
    notifyListeners();
    if (!identical(antes, curvaSonando)) unawaited(_sonar());
  }

  Future<void> soltar() async {
    await _sub?.cancel();
    _sub = null;
    _c = null;
    _aplicarSonido = null;
    _asignados.clear();
    _activo = true;
    _comparando = false;
    _salida = null;
    _detecta = false;
  }

  // ------------------------------------------------------------ guardado

  Future<void> _leer() async {
    final c = _c;
    if (c == null) return;
    try {
      final d = await c.estado(_clave);
      if (!identical(c, _c) || d is! Map) return;
      _activo = d['activo'] != false;
      final a = d['asignados'];
      if (a is Map) {
        for (final e in a.entries) {
          final v = e.value;
          if (v is Map && modeloPorId('${v['m'] ?? ''}') != null) {
            _asignados['${e.key}'] = (modelo: '${v['m']}', nombre: '${v['n'] ?? ''}');
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _guardar() async {
    try {
      await _c?.guardarEstado(_clave, aJson());
    } catch (_) {}
  }

  @visibleForTesting
  Map<String, Object?> aJson() => {
        'activo': _activo,
        'asignados': {
          for (final e in _asignados.entries) e.key: {'m': e.value.modelo, 'n': e.value.nombre}
        },
      };

  // ------------------------------------------------------------ cambios desde la pantalla

  Future<void> _sonar() async {
    try {
      await _aplicarSonido?.call();
    } catch (_) {/* sin filtros en este equipo: suena igual */}
  }

  /// Elige [m] para la salida de ahora (null: quitarle el perfil).
  Future<void> elegir(ModeloAudifono? m) async {
    if (!puedeElegir) return;
    final s = salidaParaElegir;
    if (m == null) {
      _asignados.remove(s.clave);
    } else {
      _asignados[s.clave] = (modelo: m.id, nombre: s.nombre);
    }
    _comparando = false;
    notifyListeners();
    await _guardar();
    await _sonar();
  }

  /// Olvida el perfil de una salida recordada.
  Future<void> olvidar(String clave) async {
    if (_asignados.remove(clave) == null) return;
    notifyListeners();
    await _guardar();
    await _sonar();
  }

  Future<void> ponerActivo(bool v) async {
    if (v == _activo) return;
    _activo = v;
    _comparando = false;
    notifyListeners();
    await _guardar();
    await _sonar();
  }

  /// «Antes» (true: sin la corrección) o «Después» (false).
  Future<void> comparar(bool sinPerfil) async {
    if (sinPerfil == _comparando) return;
    _comparando = sinPerfil;
    notifyListeners();
    await _sonar();
  }
}

/// El enganche para el reproductor: su ecualizador (dB previos, filtros) más la corrección de los
/// audífonos que suenan. Se llama al montar la cadena de filtros.
(double, List<String>) conAudifonos((double, List<String>) propio) => ControlAudifonos.i.combinar(propio);
