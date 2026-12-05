import 'dart:async';

import 'package:flutter/foundation.dart';

import 'coleccion.dart' show Json;
import 'nube.dart';

/// «Escuchando ahora»: qué suena cada amigo, para verlo en la lista de chats y en la cabecera de la
/// conversación. Lo guarda la nube (supabase/chat_musical.sql) con poca frecuencia: al cambiar de canción
/// y un repaso cada [PublicadorEscuchando.repaso] con la misma; si se deja de actualizar, caduca solo a los
/// 10 minutos. Solo lo ven los amigos y solo si la persona lo permite («Mostrar lo que escucho»).
class Escuchando {
  const Escuchando({required this.id, required this.usuario, required this.nombre, required this.pista,
      this.sala, required this.actualizado});

  final String id;
  final String usuario;
  final String nombre;
  final Json pista;

  /// Su sala de «Escuchar juntos» (null si no está en ninguna).
  final String? sala;
  final DateTime actualizado;

  String get visible => nombre.trim().isNotEmpty ? nombre.trim() : usuario;
  String get titulo => '${pista['titulo'] ?? ''}'.trim();
  String get artista => '${pista['artista'] ?? ''}'.trim();

  /// «Título · Artista» (o solo el título).
  String get cancion => artista.isEmpty ? titulo : '$titulo · $artista';

  static Escuchando? desde(Object? v) {
    if (v is! Map || v['pista'] is! Map || '${v['id'] ?? ''}'.isEmpty) return null;
    final p = Map<String, dynamic>.from(v['pista'] as Map);
    final vid = '${p['video_id'] ?? ''}';
    if (vid.isEmpty) return null;
    final sala = '${v['sala'] ?? ''}'.trim().toUpperCase();
    return Escuchando(
      id: '${v['id']}',
      usuario: '${v['usuario'] ?? ''}',
      nombre: '${v['nombre'] ?? ''}',
      pista: {
        ...p,
        'tipo': 'pista',
        'clave': '${p['clave'] ?? ''}'.isNotEmpty ? p['clave'] : 'yt:$vid',
        if ('${p['miniatura'] ?? ''}'.isEmpty) 'miniatura': 'https://i.ytimg.com/vi/$vid/hqdefault.jpg',
      },
      sala: RegExp(r'^[A-Z0-9]{6}$').hasMatch(sala) ? sala : null,
      actualizado: DateTime.tryParse('${v['actualizado']}')?.toLocal() ?? DateTime.now(),
    );
  }
}

/// Las llamadas a la nube.
class ApiEscuchando {
  ApiEscuchando(this.sesion);
  final Sesion sesion;

  /// Lo que suenan mis amigos ahora, por id de cada uno.
  Future<Map<String, Escuchando>> amigos() async {
    final r = await sesion.pedir('POST', 'rpc/escuchando_amigos', cuerpo: {});
    final mapa = <String, Escuchando>{};
    for (final d in (r as List? ?? const [])) {
      final e = Escuchando.desde(d);
      if (e != null) mapa[e.id] = e;
    }
    return mapa;
  }

  /// Sube lo que suena (null: ya no suena nada). Devuelve si se está mostrando (false con el ajuste apagado).
  Future<bool> poner(Json? pista, {String? sala}) async {
    final r = await sesion.pedir('POST', 'rpc/poner_escuchando', cuerpo: {
      'p_pista': pista == null ? null : PublicadorEscuchando.paraSubir(pista),
      'p_sala': sala,
    });
    return r != false;
  }

  Future<void> quitar() => sesion.pedir('POST', 'rpc/quitar_escuchando', cuerpo: {});

  Future<bool> ajuste() async => await sesion.pedir('POST', 'rpc/mi_ajuste_escuchando', cuerpo: {}) != false;

  Future<bool> ajustar(bool mostrar) async =>
      await sesion.pedir('POST', 'rpc/ajustar_escuchando', cuerpo: {'p_mostrar': mostrar}) != false;
}

/// Qué hacer con lo que suena.
enum AccionEscuchando { nada, publicar, quitar }

/// Decide CUÁNDO subir lo que suena (lógica pura, se prueba sin red): al cambiar de canción o de sala, un
/// repaso cada [repaso] con la misma (para que no caduque una canción o sesión larga) y, tras [pausaLarga]
/// en pausa, se quita. Nunca más de una vez cada [minimo] (saltar canciones a lo loco no inunda la nube).
class PublicadorEscuchando {
  PublicadorEscuchando({
    this.repaso = const Duration(minutes: 5),
    this.pausaLarga = const Duration(minutes: 2),
    this.minimo = const Duration(seconds: 20),
  });

  final Duration repaso;
  final Duration pausaLarga;
  final Duration minimo;

  String? _clave;
  String? _sala;
  DateTime? _ultima;
  DateTime? _pausaDesde;
  bool _publicado = false;

  /// Lo que se subió la última vez (null: nada).
  String? get clavePublicada => _publicado ? _clave : null;

  static String claveDe(Json? p) {
    if (p == null) return '';
    final v = '${p['video_id'] ?? ''}';
    return v.isEmpty ? '' : 'yt:$v';
  }

  /// Solo lo sencillo: título, artista, portada, duración y el id (nunca rutas de archivos).
  static Json paraSubir(Json p) => {
        'video_id': '${p['video_id'] ?? ''}',
        'clave': claveDe(p),
        'titulo': '${p['titulo'] ?? ''}',
        'artista': '${p['artista'] ?? ''}',
        if ('${p['miniatura'] ?? ''}'.startsWith('https://')) 'miniatura': '${p['miniatura']}',
        if (p['duracion'] != null) 'duracion': '${p['duracion']}',
      };

  AccionEscuchando decidir({required Json? pista, required bool sonando, String? sala, required DateTime ahora}) {
    final clave = claveDe(pista);
    if (!sonando || clave.isEmpty) {
      // un archivo del teléfono es como no sonar nada; una pausa corta no cuenta
      if (!_publicado) return AccionEscuchando.nada;
      if (clave.isEmpty) return AccionEscuchando.quitar;
      _pausaDesde ??= ahora;
      return ahora.difference(_pausaDesde!) >= pausaLarga ? AccionEscuchando.quitar : AccionEscuchando.nada;
    }
    _pausaDesde = null;
    final ultima = _ultima;
    if (ultima != null && ahora.difference(ultima) < minimo) return AccionEscuchando.nada;
    if (!_publicado || clave != _clave || sala != _sala) return AccionEscuchando.publicar;
    return ultima == null || ahora.difference(ultima) >= repaso ? AccionEscuchando.publicar : AccionEscuchando.nada;
  }

  /// Anota que se subió (o se quitó) de verdad.
  void hecho(AccionEscuchando a, {Json? pista, String? sala, required DateTime ahora}) {
    if (a == AccionEscuchando.publicar) {
      _clave = claveDe(pista);
      _sala = sala;
      _publicado = true;
      _ultima = ahora;
      _pausaDesde = null;
    } else if (a == AccionEscuchando.quitar) {
      _publicado = false;
      _clave = null;
      _sala = null;
      _pausaDesde = null;
    }
  }

  void reiniciar() {
    _publicado = false;
    _clave = null;
    _sala = null;
    _ultima = null;
    _pausaDesde = null;
  }
}

/// El que mira el reproductor y sube lo que suena cuando toca (uno por cuenta: [EscuchandoAhora.i]).
class EscuchandoAhora {
  EscuchandoAhora._();
  static final EscuchandoAhora i = EscuchandoAhora._();

  final _decide = PublicadorEscuchando();
  ApiEscuchando? _api;
  Listenable? _fuente;
  VoidCallback? _oyente;
  Timer? _reloj;
  bool _enCamino = false;

  /// Con el ajuste apagado no se sube nada hasta esta hora (se vuelve a mirar de vez en cuando).
  DateTime? _apagadoHasta;

  late Json? Function() _actual;
  late bool Function() _sonando;
  late String? Function() _sala;

  /// Empieza a mirar [fuente] (el reproductor). Sin sesión no hace nada. Al cambiar de cuenta se vuelve a
  /// llamar y suelta lo anterior.
  void iniciar({required Listenable fuente, required Json? Function() actual, required bool Function() sonando,
      required Sesion? sesion, String? Function()? sala}) {
    detener();
    if (sesion == null || sesion.acceso.isEmpty) return;
    _api = ApiEscuchando(sesion);
    _fuente = fuente;
    _actual = actual;
    _sonando = sonando;
    _sala = sala ?? () => null;
    _oyente = _mirar;
    fuente.addListener(_oyente!);
    // el repaso y la pausa larga también pasan sin que el reproductor avise
    _reloj = Timer.periodic(const Duration(seconds: 30), (_) => _mirar());
    _mirar();
  }

  void detener() {
    final f = _fuente, o = _oyente;
    if (f != null && o != null) f.removeListener(o);
    _fuente = null;
    _oyente = null;
    _reloj?.cancel();
    _reloj = null;
    _api = null;
    _apagadoHasta = null;
    _decide.reiniciar();
  }

  /// Se cambió el ajuste en esta pantalla: se vuelve a intentar subir en el acto.
  void ajusteCambiado(bool mostrar) {
    _apagadoHasta = mostrar ? null : DateTime.now().add(const Duration(days: 1));
    _decide.reiniciar();
    if (mostrar) _mirar();
  }

  Future<void> _mirar() async {
    final api = _api;
    if (api == null || _enCamino) return;
    final ahora = DateTime.now();
    if (_apagadoHasta != null && ahora.isBefore(_apagadoHasta!)) return;
    final pista = _actual();
    final sala = _sala();
    final a = _decide.decidir(pista: pista, sonando: _sonando(), sala: sala, ahora: ahora);
    if (a == AccionEscuchando.nada) return;
    _enCamino = true;
    try {
      if (a == AccionEscuchando.publicar) {
        final mostrando = await api.poner(pista, sala: sala);
        if (!identical(api, _api)) return;
        _decide.hecho(a, pista: pista, sala: sala, ahora: ahora);
        // con el ajuste apagado no se insiste: se vuelve a mirar dentro de un rato
        if (!mostrando) _apagadoHasta = ahora.add(const Duration(minutes: 30));
      } else {
        await api.quitar();
        if (identical(api, _api)) _decide.hecho(a, ahora: ahora);
      }
    } catch (_) {
      // sin red o con una base vieja (sin chat_musical.sql): se reintenta en el próximo repaso
      if (identical(api, _api)) _decide.hecho(AccionEscuchando.publicar, pista: pista, sala: sala, ahora: ahora);
    } finally {
      _enCamino = false;
    }
  }
}
