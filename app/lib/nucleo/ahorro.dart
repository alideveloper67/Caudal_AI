// «Ahorro» de batería y datos (Ajustes › Ahorro): Automático (se enciende solo con la batería baja o
// con el ahorro de energía del teléfono), Siempre o Nunca.
//
// Con el ahorro encendido:
// - con datos móviles el sonido baja a la calidad «ahorro» (Reproductor._calidadAudio);
// - fuera la imagen que nadie ve: no se prepara el video de cada canción por si acaso y la letra no
//   baja trozos de audio para sincronizarse con datos;
// - quietas las animaciones pesadas (como el modo ligero: escenario del reproductor, fondos
//   animados, personaje que baila, visualizador más lento);
// - la descarga previa nunca va con datos (ya era así: solo con wifi).
//
// La batería la cuenta Android (Energia.kt, método «bateria»): nivel, si está cargando y si el
// ahorro de energía del sistema está puesto. Se pregunta cada 2 minutos (y al volver a la app), que
// es barato y basta. En iPhone y en la web Automático no tiene de dónde leer: solo cuenta «Siempre».

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ajustes.dart';
import 'plataforma.dart';
import 'vida_app.dart';

/// Clave del ajuste: automatico | siempre | nunca.
const claveAhorro = 'ahorro';

/// Con esto o menos (sin cargar) se enciende solo; se apaga al pasar de [nivelApagar].
const nivelEncender = 20;
const nivelApagar = 25;

/// Lo que sabe el teléfono de su batería.
class EstadoBateria {
  const EstadoBateria({this.nivel = -1, this.cargando = false, this.ahorroSistema = false});
  final int nivel; // 0..100, -1 si no se sabe
  final bool cargando;
  final bool ahorroSistema;

  static EstadoBateria? de(Object? v) {
    if (v is! Map) return null;
    return EstadoBateria(
      nivel: (v['nivel'] as num?)?.toInt() ?? -1,
      cargando: v['cargando'] == true,
      ahorroSistema: v['ahorro'] == true,
    );
  }
}

/// ¿Va el ahorro automático? [antes]: si ya iba (para no encender y apagar en el borde del 20 %).
bool ahorroAutomatico(EstadoBateria b, {bool antes = false}) {
  if (b.ahorroSistema) return true;
  if (b.cargando || b.nivel < 0) return false;
  return antes ? b.nivel <= nivelApagar : b.nivel <= nivelEncender;
}

/// ¿Va el ahorro con este ajuste?
bool ahorroActivo(String modo, EstadoBateria b, {bool antes = false}) => switch (modo) {
      'siempre' => true,
      'nunca' => false,
      _ => ahorroAutomatico(b, antes: antes),
    };

class Ahorro extends ChangeNotifier {
  Ahorro._();
  static final Ahorro i = Ahorro._();

  static const _canal = MethodChannel('caudal/energia');

  Ajustes? _ajustes;
  Timer? _reloj;
  EstadoBateria bateria = const EstadoBateria();
  bool _activo = false;

  /// Avisa (una vez) cuando se enciende SOLO: el texto del aviso discreto.
  final _avisos = StreamController<String>.broadcast();
  Stream<String> get avisos => _avisos.stream;

  /// ¿Está puesto ahora?
  bool get activo => _activo;

  /// ¿Se encendió solo (no porque se eligió «Siempre»)?
  bool get porBateria => _activo && modo == 'automatico';

  String get modo {
    final m = _ajustes?.texto(claveAhorro) ?? 'automatico';
    return const {'automatico', 'siempre', 'nunca'}.contains(m) ? m : 'automatico';
  }

  /// ¿Hay de dónde leer la batería? (solo Android)
  static bool get leeBateria => Plataforma.esAndroid;

  /// Se engancha a los ajustes de la cuenta y empieza a mirar la batería.
  void vincular(Ajustes a) {
    _ajustes?.removeListener(_recalcular);
    _ajustes = a;
    a.addListener(_recalcular);
    _recalcular();
    if (!leeBateria) return;
    _reloj?.cancel();
    _reloj = Timer.periodic(const Duration(minutes: 2), (_) => unawaited(leer()));
    VidaApp.primerPlano.removeListener(_alVolver);
    VidaApp.primerPlano.addListener(_alVolver);
    unawaited(leer());
  }

  void soltar() {
    _ajustes?.removeListener(_recalcular);
    _ajustes = null;
    _reloj?.cancel();
    _reloj = null;
    VidaApp.primerPlano.removeListener(_alVolver);
    _poner(false, solo: false);
  }

  void _alVolver() {
    if (VidaApp.primerPlano.value) unawaited(leer());
  }

  /// Pregunta a Android por la batería. Nunca lanza.
  Future<void> leer() async {
    try {
      final b = EstadoBateria.de(await _canal.invokeMethod<Object?>('bateria').timeout(const Duration(seconds: 3)));
      if (b == null) return;
      bateria = b;
      _recalcular();
    } catch (_) {}
  }

  /// Para las pruebas (y por si otra pieza ya sabe la batería).
  @visibleForTesting
  void ponerBateria(EstadoBateria b) {
    bateria = b;
    _recalcular();
  }

  void _recalcular() {
    final m = modo;
    _poner(ahorroActivo(m, bateria, antes: _activo), solo: m == 'automatico');
  }

  void _poner(bool v, {required bool solo}) {
    if (v == _activo) return;
    _activo = v;
    if (v && solo) {
      _avisos.add(bateria.ahorroSistema
          ? 'Ahorro activado: el teléfono está ahorrando energía. Menos animaciones y sonido más ligero con datos.'
          : 'Ahorro activado: queda poca batería. Menos animaciones y sonido más ligero con datos.');
    }
    notifyListeners();
  }
}
