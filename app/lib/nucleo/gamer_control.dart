// El cerebro del «Modo gamer»: interruptor, ahorro al jugar, perfiles de
// sonido, listas por situación y XP por escuchar. No conoce al reproductor:
// quien lo crea le pasa lo que necesita (ver main.dart), y así se prueba solo.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'ajustes.dart';
import 'gamer.dart';
import 'gamer_xp.dart';
import 'nube.dart';
import 'vida_app.dart';

/// Un uuid v4 (aleatorio) con el generador seguro de Dart.
String generarUuidV4() {
  final r = math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class ModoGamerControl extends ChangeNotifier {
  ModoGamerControl({
    required this.ajustes,
    required this.aplicarSonido,
    required this.lanzar,
    this.alSubirNivel,
    this.sesion,
    DateTime Function()? reloj,
    Future<List<Map<String, dynamic>>> Function(Situacion)? buscarPistas,
  })  : _reloj = reloj ?? DateTime.now,
        _buscarPistas = buscarPistas ?? pistasParaSituacion {
    _activo = ajustes.sino('gamer_activo');
    _progreso = ProgresoGamer.deTexto(ajustes.texto('gamer_progreso')).alDia(_reloj());
    // «dispositivo_id» no tiene valor por defecto registrado: se mira si existe antes de leerlo
    var id = ajustes.tiene('dispositivo_id') ? ajustes.texto('dispositivo_id') : '';
    if (id.isEmpty) {
      id = generarUuidV4();
      unawaited(ajustes.poner('dispositivo_id', id, avisar: false));
    }
    _dispositivo = id;
    _leerOtros();
    _publicarMascotas();
    // sin cuenta no hay nada que sincronizar: no se arma ningún reloj
    if (sesion != null) {
      _inicioSync = Timer(const Duration(seconds: 5), () => sincronizar());
      _periodoSync = Timer.periodic(const Duration(minutes: 5), (_) => _sincronizarPeriodico());
    }
  }

  final Ajustes ajustes;

  /// Sesión de la cuenta (null sin cuenta: el progreso queda solo en este equipo).
  final Sesion? sesion;

  /// Identificador de este equipo (uuid guardado en los ajustes).
  late final String _dispositivo;
  String get dispositivoId => _dispositivo;

  /// Lo último que se supo de los OTROS equipos de la cuenta ({dispositivo: (xp, minutos, días)}). Se guarda
  /// en los ajustes de ESTE teléfono (no viaja en la copia: no tiene valor por defecto) para que al abrir la
  /// app, o sin red, el nivel no «baje» a solo lo de aquí hasta que llegue la nube.
  static const claveOtros = 'gamer_nube';
  final Map<String, ({int xp, int minutos, List<String> dias})> _otros = {};
  int get nubeXp => _otros.values.fold(0, (a, o) => a + o.xp);
  int get nubeMinutos => _otros.values.fold(0, (a, o) => a + o.minutos);
  Set<String> get nubeDias => {for (final o in _otros.values) ...o.dias};

  void _leerOtros() {
    if (!ajustes.tiene(claveOtros)) return;
    try {
      final j = jsonDecode(ajustes.texto(claveOtros));
      if (j is! Map) return;
      for (final e in j.entries) {
        final v = e.value;
        if (v is! Map || v['xp'] is! num) continue;
        _otros['${e.key}'] = (
          xp: math.max(0, (v['xp'] as num).toInt()),
          minutos: v['minutos'] is num ? math.max(0, (v['minutos'] as num).toInt()) : 0,
          dias: [for (final d in (v['dias'] is List ? v['dias'] as List : const [])) if (d is String) d],
        );
      }
    } catch (_) {}
  }

  Future<void> _guardarOtros() => ajustes.poner(
      claveOtros,
      jsonEncode({
        for (final e in _otros.entries) e.key: {'xp': e.value.xp, 'minutos': e.value.minutos, 'dias': e.value.dias},
      }),
      avisar: false);

  /// Junta las filas de la nube con lo que ya se sabía. Nunca baja nada: la XP de un equipo solo sube, así
  /// que de cada uno se queda con lo mayor (una respuesta vacía o a medias no quita nivel). Si la fila de
  /// ESTE equipo trae más que lo guardado aquí, se recupera. Devuelve si algo cambió.
  @visibleForTesting
  bool aplicarFilas(List filas) {
    var cambio = false;
    for (final f in filas) {
      if (f is! Map) continue;
      final d = f['dispositivo'];
      final x = f['xp'], m = f['minutos'];
      if (d is! String || x is! num || m is! num) continue;
      final ds = [for (final e in (f['dias'] is List ? f['dias'] as List : const [])) if (e is String) e];
      if (d == _dispositivo) {
        if (x.toInt() > _progreso.xp || m.toInt() * 60 > _progreso.segTotales) {
          _progreso = _progreso.conMinimo(xp: x.toInt(), minutos: m.toInt());
          unawaited(ajustes.poner('gamer_progreso', _progreso.aTexto(), avisar: false));
          cambio = true;
        }
        continue;
      }
      final previo = _otros[d];
      final dias = {...?previo?.dias, ...ds}.toList()..sort();
      final nuevo = (
        xp: math.max(previo?.xp ?? 0, x.toInt()),
        minutos: math.max(previo?.minutos ?? 0, m.toInt()),
        dias: dias.length > maxDiasGuardados ? dias.sublist(dias.length - maxDiasGuardados) : dias,
      );
      if (previo == null || previo.xp != nuevo.xp || previo.minutos != nuevo.minutos ||
          previo.dias.length != nuevo.dias.length) {
        _otros[d] = nuevo;
        cambio = true;
      }
    }
    if (cambio) unawaited(_guardarOtros());
    return cambio;
  }

  /// XP de la cuenta: la de este equipo más la de los demás.
  int get xpTotal => progreso.xp + nubeXp;

  /// Nivel de la cuenta (calculado sobre [xpTotal]).
  int get nivelTotal => nivelDeXp(xpTotal);

  /// Días seguidos hasta hoy (o hasta ayer) con actividad en cualquier equipo.
  int get rachaTotal {
    final dias = {...progreso.dias, ...nubeDias};
    if (dias.isEmpty) return 0;
    var d = _reloj();
    // si hoy aún no hay escucha, la racha sigue viva desde ayer
    if (!dias.contains(claveDia(d))) d = DateTime(d.year, d.month, d.day - 1);
    var n = 0;
    while (dias.contains(claveDia(d))) {
      n++;
      d = DateTime(d.year, d.month, d.day - 1);
    }
    return n;
  }

  Timer? _inicioSync, _periodoSync, _prontoSync;
  bool _sincronizando = false;

  /// Vuelve a montar el sonido con los ajustes actuales (reproductor.aplicarSonido).
  final Future<void> Function() aplicarSonido;

  /// Pone a sonar una lista (reproductor.reproducirLista).
  final Future<void> Function(List<Map<String, dynamic>> pistas, Map<String, dynamic> contexto) lanzar;

  /// Aviso discreto al subir de nivel.
  final void Function(int nivel)? alSubirNivel;
  final DateTime Function() _reloj;
  final Future<List<Map<String, dynamic>>> Function(Situacion) _buscarPistas;

  /// ¿Hay que esconder la mascota y el personaje del fondo? (los lee main.dart y la barra)
  static final ValueNotifier<bool> mascotasOcultas = ValueNotifier(false);

  late bool _activo;
  late ProgresoGamer _progreso;
  bool _cerrado = false;

  bool get activo => _activo;
  bool get ahorro => ajustes.sino('gamer_ahorro');
  PerfilSonido? get perfil => perfilSonidoPorId(ajustes.texto('gamer_sonido'));
  ProgresoGamer get progreso => _progreso;
  DateTime get ahora => _reloj();

  /// Mientras se arma una lista (para que el botón no se pulse dos veces).
  final ValueNotifier<Situacion?> cargando = ValueNotifier(null);

  /// Para quien solo tiene los ajustes (la barra, el fondo).
  static bool ocultaMascota(Ajustes a) => a.sino('gamer_activo') && a.sino('gamer_ahorro');

  void _publicarMascotas() => mascotasOcultas.value = _activo && ahorro;

  // ------------------------------------------------------------ interruptor y ahorro

  Future<void> activar(bool v) async {
    if (v == _activo) return;
    _activo = v;
    await ajustes.poner('gamer_activo', v, avisar: false);
    if (v) {
      if (ahorro) await _aplicarAhorro();
      final p = perfil;
      if (p != null) await _aplicarPerfil(p);
    } else {
      _volcar(); // la XP sigue contando con el modo apagado (igual que en la PC)
      await _devolverAhorro();
      await _devolverSonido();
    }
    _publicarMascotas();
    notifyListeners();
  }

  Future<void> ponerAhorro(bool v) async {
    await ajustes.poner('gamer_ahorro', v, avisar: false);
    if (_activo) {
      if (v) {
        await _aplicarAhorro();
      } else {
        await _devolverAhorro();
      }
    }
    _publicarMascotas();
    notifyListeners();
  }

  /// Guarda cómo estaba el modo ligero y lo enciende (esto sí avisa: la app lo reaplica).
  Future<void> _aplicarAhorro() async {
    if (ajustes.texto('gamer_ligero_previo').isEmpty) {
      await ajustes.poner('gamer_ligero_previo', ajustes.sino('modo_ligero') ? '1' : '0', avisar: false);
    }
    if (!ajustes.sino('modo_ligero')) await ajustes.poner('modo_ligero', true);
  }

  Future<void> _devolverAhorro() async {
    final previo = ajustes.texto('gamer_ligero_previo');
    if (previo.isEmpty) return;
    await ajustes.poner('gamer_ligero_previo', '', avisar: false);
    final antes = previo == '1';
    if (ajustes.sino('modo_ligero') != antes) await ajustes.poner('modo_ligero', antes);
  }

  // ------------------------------------------------------------ sonido

  /// Elige el perfil de sonido de un tipo de juego; `null` lo quita y devuelve el ecualizador de antes.
  Future<void> elegirPerfil(PerfilSonido? p) async {
    if (!_activo) return;
    await ajustes.poner('gamer_sonido', p?.id ?? '', avisar: false);
    if (p == null) {
      await _devolverSonido();
    } else {
      await _aplicarPerfil(p);
    }
    notifyListeners();
  }

  Future<void> _aplicarPerfil(PerfilSonido p) async {
    // se recuerda cómo estaba el ecualizador solo la primera vez (cambiar de perfil no lo pisa)
    if (ajustes.texto('gamer_eq_previo').isEmpty) {
      await ajustes.poner(
          'gamer_eq_previo',
          jsonEncode({
            'e': ajustes.sino('ecualizador'),
            'b': ajustes.bandasEq,
            'p': ajustes.texto('eq_preset'),
          }),
          avisar: false);
    }
    await ajustes.poner('ecualizador', true, avisar: false);
    await ajustes.poner('eq_bandas', p.bandas, avisar: false);
    await ajustes.poner('eq_preset', p.nombre, avisar: false);
    await _reaplicar();
  }

  Future<void> _devolverSonido() async {
    final t = ajustes.texto('gamer_eq_previo');
    if (t.isEmpty) return;
    await ajustes.poner('gamer_eq_previo', '', avisar: false);
    try {
      final j = jsonDecode(t) as Map;
      await ajustes.poner('ecualizador', j['e'] == true, avisar: false);
      await ajustes.poner('eq_bandas', [for (final b in (j['b'] as List)) (b as num).toInt()], avisar: false);
      await ajustes.poner('eq_preset', '${j['p'] ?? 'Plano'}', avisar: false);
    } catch (_) {
      await ajustes.poner('ecualizador', false, avisar: false);
      await ajustes.poner('eq_bandas', List.filled(10, 0), avisar: false);
      await ajustes.poner('eq_preset', 'Plano', avisar: false);
    }
    await _reaplicar();
  }

  Future<void> _reaplicar() async {
    try {
      await aplicarSonido();
    } catch (_) {/* sin el filtro en este teléfono, suena igual */}
  }

  // ------------------------------------------------------------ listas por situación

  /// Arranca la radio de una situación. Devuelve un texto de error, o `null` si salió bien.
  Future<String?> ponerSituacion(Situacion s) async {
    if (!_activo || cargando.value != null) return null;
    cargando.value = s;
    try {
      final pistas = await _buscarPistas(s);
      if (pistas.isEmpty) return 'No encontré canciones para «${s.nombre}». Prueba otra vez.';
      await lanzar(pistas, {'tipo': 'radio', 'id': '${pistas.first['video_id'] ?? ''}', 'titulo': 'Modo gamer · ${s.nombre}',
        'miniatura': '${pistas.first['miniatura'] ?? ''}'});
      return null;
    } catch (e) {
      return 'No se pudo armar «${s.nombre}»: $e';
    } finally {
      cargando.value = null;
    }
  }

  // ------------------------------------------------------------ XP por escuchar

  Timer? _reloj30;
  DateTime? _desde;
  String? _cancionId;
  List<String> _artistas = const [];
  int _segCancion = 0;
  bool _cancionContada = false;

  /// Segundos que se acepta de golpe (si el teléfono durmió, no se regala XP).
  static const _topeVuelco = 120;
  static const _segParaContarCancion = 20;

  /// Lo llama la app cada vez que el reproductor cambia. Solo mira dos cosas (suena / qué canción) y un
  /// reloj de 30 s mientras suena. La XP cuenta siempre, con el modo encendido o no, igual que en la PC:
  /// antes el teléfono solo sumaba con el «Modo gamer» activo y el nivel de la cuenta no cuadraba.
  void alReproductor(bool suena, Map<String, dynamic>? pista) {
    if (_cerrado) return;
    if (!suena || pista == null) {
      if (_desde != null) {
        _volcar();
        _pararEscucha();
      }
      return;
    }
    final id = _idDe(pista);
    if (_desde != null && id != _cancionId) _volcar();
    if (id != _cancionId) {
      _cancionId = id;
      _artistas = _artistasDe(pista);
      _segCancion = 0;
      _cancionContada = false;
    }
    if (_desde == null) {
      _desde = _reloj();
      _reloj30 ??= Timer.periodic(const Duration(seconds: 30), (_) => _volcar());
    }
  }

  static String _idDe(Map<String, dynamic> p) {
    for (final k in ['clave', 'video_id', 'id']) {
      final v = p[k];
      if (v != null && '$v'.isNotEmpty) return '$v';
    }
    return '${p['titulo'] ?? ''}|${p['artista'] ?? p['autor'] ?? ''}';
  }

  static List<String> _artistasDe(Map<String, dynamic> p) {
    final a = p['artistas'];
    if (a is List && a.isNotEmpty) {
      return [for (final x in a) if (x is Map && '${x['nombre'] ?? ''}'.isNotEmpty) '${x['nombre']}'];
    }
    final t = '${p['artista'] ?? p['autor'] ?? ''}';
    return t.isEmpty ? const [] : [for (final x in t.split(RegExp(r',|&'))) x.trim()];
  }

  void _pararEscucha() {
    _desde = null;
    _reloj30?.cancel();
    _reloj30 = null;
  }

  /// Pasa a XP lo escuchado desde la última marca.
  void _volcar() {
    final desde = _desde;
    if (desde == null || _cerrado) return;
    final t = _reloj();
    var seg = t.difference(desde).inSeconds;
    if (seg <= 0) return;
    _desde = t;
    if (seg > _topeVuelco) seg = _topeVuelco;
    _segCancion += seg;
    final cuenta = !_cancionContada && _segCancion >= _segParaContarCancion;
    if (cuenta) _cancionContada = true;
    final antesTotal = nivelDeXp(xpTotal);
    final r = _progreso.registrar(t,
        segundos: seg, cancion: cuenta ? _cancionId : null, artistas: cuenta ? _artistas : const []);
    _progreso = r.progreso;
    // aviso de nivel (sobre el total de la cuenta): solo cuando sube; nunca rompe la escucha
    final nivelTotal = nivelDeXp(xpTotal);
    if (nivelTotal > antesTotal) {
      try {
        alSubirNivel?.call(nivelTotal);
      } catch (_) {}
    }
    unawaited(ajustes.poner('gamer_progreso', _progreso.aTexto(), avisar: false));
    if (r.misiones.isNotEmpty || r.subioNivel) _sincronizarPronto();
    notifyListeners();
  }

  /// Lo último que se subió de este equipo (para no repetirlo en segundo plano).
  String? _aporteSubido;

  /// El latido de cada 5 min. Con Caudal fuera de la vista (pantalla apagada, otra app) solo se sube lo de
  /// este equipo si cambió, sin leer lo de los demás (nadie lo está viendo): antes eran dos peticiones cada
  /// 5 min toda la noche, sonara o no la música.
  void _sincronizarPeriodico() {
    if (VidaApp.primerPlano.value) {
      unawaited(sincronizar());
    } else if (jsonEncode(_progreso.aporte()) != _aporteSubido) {
      unawaited(sincronizar(leer: false));
    }
  }

  /// Sincroniza con la cuenta: escribe la fila de este equipo y (con [leer]) lee la de los demás.
  /// Sin sesión no hace nada; cualquier error es silencioso (lo local sigue).
  Future<void> sincronizar({bool leer = true}) async {
    final s = sesion;
    if (s == null || _cerrado || _sincronizando) return;
    _sincronizando = true;
    try {
      final yo = s.userId;
      final aporte = _progreso.aporte();
      await s.pedir('POST', 'gamer_aportes?on_conflict=user_id,dispositivo',
          cuerpo: {'user_id': yo, 'dispositivo': _dispositivo, ...aporte},
          cabeceras: {'Prefer': 'resolution=merge-duplicates,return=minimal'});
      _aporteSubido = jsonEncode(aporte);
      if (!leer) return;
      final filas = await s.pedir('GET', 'gamer_aportes?select=dispositivo,xp,minutos,dias&user_id=eq.$yo');
      if (filas is! List || _cerrado) return;
      if (aplicarFilas(filas)) notifyListeners();
    } catch (_) {
      // sin red o sin tabla: se sigue con lo local
    } finally {
      _sincronizando = false;
    }
  }

  /// Antirrebote de 20 s: tras cobrar una misión o subir de nivel, se sincroniza una vez.
  void _sincronizarPronto() {
    if (sesion == null || _prontoSync != null) return;
    _prontoSync = Timer(const Duration(seconds: 20), () {
      _prontoSync = null;
      sincronizar();
    });
  }

  /// Fuerza el guardado de lo pendiente (al cerrar la sesión o la app).
  void guardarYa() => _volcar();

  /// Pruebas: los ajustes del progreso, sin pasar por el reproductor.
  @visibleForTesting
  void volcarAhora() => _volcar();

  @override
  void dispose() {
    _volcar();
    _cerrado = true;
    _pararEscucha();
    _inicioSync?.cancel();
    _periodoSync?.cancel();
    _prontoSync?.cancel();
    mascotasOcultas.value = false;
    cargando.dispose();
    super.dispose();
  }
}
