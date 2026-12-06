// «DJ en vivo»: la cola de siempre (y la reproducción automática) suena como un set. Esto es la parte sin motores:
// qué canciones hay que escuchar por adelantado (la que suena y las próximas, de una en una, en un isolate con el
// analizador de ritmo) y qué se le dice a la persona. El reproductor (reproductor.dart) planea cada cambio con
// nucleo/transicion_dj.dart y lo ejecuta; si una canción aún no está analizada, entra con un fundido suave.
//
// Cada cambio de la cola (saltar, reordenar, añadir, quitar) vuelve a ordenar lo pendiente al momento: primero la
// que suena, después la siguiente de verdad, después las demás.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../nucleo/coleccion.dart' show Json;
import '../nucleo/ritmo.dart';
import '../nucleo/transicion_dj.dart';
import '../nucleo/duracion_segura.dart';

/// Cómo va la siguiente para el DJ en vivo.
enum EstadoDjVivo { apagado, sinSiguiente, escuchando, lista, sinAnalisis }

class DjEnVivo extends ChangeNotifier {
  DjEnVivo({required this.leer, required this.analizar, required this.origen, this.adelante = 2,
      DateTime Function()? reloj})
      : _reloj = reloj ?? DateTime.now;

  /// Tras un fallo (sin internet, enlace caducado), se vuelve a intentar pasado este tiempo, igual que la PC
  /// (`SEG_REINTENTO`): un corte de red de un momento no deja la canción sin mezclar toda la sesión.
  static const reintento = Duration(seconds: 120);

  final DateTime Function() _reloj;

  /// El análisis ya guardado de una canción (por su clave), o null.
  final AnalisisRitmo? Function(String clave) leer;

  /// Analiza una canción desde [origen] (archivo o enlace) y lo guarda; null si no se pudo.
  final Future<AnalisisRitmo?> Function(String clave, String origen, double duracion) analizar;

  /// De dónde se escucha una canción para analizarla (null: no se puede, p. ej. sin internet).
  final Future<String?> Function(Json pista) origen;

  /// Cuántas de las próximas se analizan por adelantado (además de la que suena).
  final int adelante;

  /// Lo que se le dice a la persona bajo el interruptor (la pantalla lo escucha sin tocar el reproductor).
  static final ValueNotifier<String> aviso = ValueNotifier(textoApagado);

  static const textoApagado = 'Mezcla cada canción con la siguiente, como un DJ: al compás y sin cortes.';

  bool _activo = false;
  bool get activo => _activo;

  Json? _actual, _siguiente;
  List<Json> _proximas = const [];
  final List<Json> _pendientes = [];
  Json? _analizando;
  final Map<String, DateTime> _fallidas = {};
  String _huella = '';
  PlanTransicion? _plan;
  Json? _planPara;
  String _notaPlan = '';

  /// ¿Falló hace poco? (pasado [reintento] se olvida y se vuelve a intentar)
  bool _fallo(String c) {
    final t = _fallidas[c];
    if (t == null) return false;
    if (_reloj().difference(t) >= reintento) {
      _fallidas.remove(c);
      return false;
    }
    return true;
  }

  static String claveDe(Json p) => '${p['clave'] ?? p['video_id'] ?? ''}';

  /// Lo que se está analizando ahora (null: nada).
  Json? get analizando => _analizando;

  /// Lo que queda por analizar, en orden.
  List<Json> get pendientes => List.unmodifiable(_pendientes);

  AnalisisRitmo? ritmo(Json? p) {
    if (p == null) return null;
    final c = claveDe(p);
    return c.isEmpty ? null : leer(c);
  }

  bool _falta(Json p) {
    final c = claveDe(p);
    if (c.isEmpty || _fallo(c)) return false;
    if (_analizando != null && claveDe(_analizando!) == c) return false;
    return leer(c)?.necesitaAnalisis ?? true;
  }

  void encender(bool v) {
    if (v == _activo) return;
    _activo = v;
    _huella = '';
    if (!v) {
      _pendientes.clear();
      _plan = null;
    }
    _actualizarAviso();
    notifyListeners();
    if (v) alCambiarCola(_actual, _proximas);
  }

  /// La cola cambió. [proximas]: lo que viene, en orden (la primera es la siguiente). Devuelve si cambió la
  /// siguiente (hay que volver a planear el cambio).
  bool alCambiarCola(Json? actual, List<Json> proximas) {
    final siguiente = proximas.isEmpty ? null : proximas.first;
    final cambio = !identical(siguiente, _siguiente) || !identical(actual, _actual);
    _actual = actual;
    _siguiente = siguiente;
    _proximas = List.of(proximas.take(adelante));
    if (cambio && !identical(_planPara, siguiente)) _plan = null;
    if (!_activo) return cambio;
    final quiero = [?actual, ...proximas.take(adelante)];
    final huella = quiero.map(claveDe).join('|');
    // una que falló hace más de [reintento] vuelve a la lista aunque la cola no haya cambiado
    final reintentar = quiero.any((p) => _fallidas.containsKey(claveDe(p)) && !_fallo(claveDe(p)));
    if (huella != _huella || cambio || reintentar) {
      _huella = huella;
      _pendientes
        ..clear()
        ..addAll(quiero.where(_falta));
      _actualizarAviso();
      notifyListeners();
      unawaited(_bombear());
    }
    return cambio;
  }

  /// El reproductor planeó el cambio hacia [siguiente]: se cuenta en el aviso. [nota]: de dónde salió (una
  /// plantilla elegida o un cambio que guardaste), en palabras de la app.
  void ponerPlan(PlanTransicion? plan, Json? siguiente, {String nota = ''}) {
    _plan = plan;
    _planPara = siguiente;
    _notaPlan = nota;
    _actualizarAviso();
  }

  Future<void> _bombear() async {
    if (_analizando != null || _pendientes.isEmpty || !_activo) return;
    final p = _pendientes.removeAt(0);
    if (!_falta(p)) return _bombear();
    _analizando = p;
    _actualizarAviso();
    notifyListeners();
    final c = claveDe(p);
    try {
      final o = await origen(p);
      final r = o == null ? null : await analizar(c, o, segundosDeDouble(p['duracion']));
      if (r == null) _fallidas[c] = _reloj();
    } catch (e) {
      debugPrint('Caudal DJ: no se pudo analizar «${p['titulo'] ?? c}» ($e)');
      _fallidas[c] = _reloj();
    } finally {
      _analizando = null;
      _actualizarAviso();
      notifyListeners();
      unawaited(_bombear());
    }
  }

  EstadoDjVivo get estado {
    if (!_activo) return EstadoDjVivo.apagado;
    final s = _siguiente;
    if (s == null) return EstadoDjVivo.sinSiguiente;
    final c = claveDe(s);
    final r = ritmo(s);
    if (r != null && !r.necesitaAnalisis) return r.valido ? EstadoDjVivo.lista : EstadoDjVivo.sinAnalisis;
    if (_fallo(c)) return EstadoDjVivo.sinAnalisis;
    return EstadoDjVivo.escuchando;
  }

  /// El texto bajo el interruptor, en palabras de la app.
  String get texto {
    switch (estado) {
      case EstadoDjVivo.apagado:
        return textoApagado;
      case EstadoDjVivo.sinSiguiente:
        return 'Encendido. Cuando haya otra canción en la cola, entrará mezclada.';
      case EstadoDjVivo.escuchando:
        return 'Escuchando la siguiente para mezclarla al compás…';
      case EstadoDjVivo.sinAnalisis:
        final r = ritmo(_siguiente);
        return r != null && !r.valido
            ? 'La siguiente no tiene un pulso claro: entrará con un fundido suave.'
            : 'No se pudo escuchar la siguiente (¿sin internet?): entrará con un fundido suave.';
      case EstadoDjVivo.lista:
        final p = _plan;
        final t = '${_siguiente?['titulo'] ?? ''}'.trim();
        final quien = t.isEmpty ? 'Siguiente' : 'Siguiente, «$t»';
        return p != null && identical(_planPara, _siguiente)
            ? '$quien: ${p.motivo}$_notaPlan'
            : t.isEmpty ? 'La siguiente está lista para mezclarse.' : '«$t» está lista para mezclarse.';
    }
  }

  void _actualizarAviso() => aviso.value = texto;
}
