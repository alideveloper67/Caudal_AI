import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../reproduccion/jugador.dart';
import 'ahorro.dart';
import 'coleccion.dart' show Json;
import 'nube.dart';
import 'social.dart';
import 'streams.dart' show Fuente;

// «Perfil con canción de fondo» (beneficio de donador, supabase/cancion_perfil_donador.sql): el donador elige
// una canción de YouTube o de la Comunidad (nunca un archivo de su teléfono: nadie más lo podría oír) y un
// tramo de hasta 30 s. Cuando alguien visita su perfil suena ese fragmento suave, con fundido de entrada y de
// salida, en un motor de sonido APARTE ([FragmentoPerfil]): no toca la cola, ni el historial, ni la
// notificación del visitante. Si el visitante ya está escuchando algo, no suena sola: solo se ofrece.
//
// Aquí solo datos, servidor y sonido; los widgets están en ui/premium/cancion_perfil_ui.dart. Si la base aún
// no tiene el archivo aplicado, nada de esto aparece y nada se rompe.

/// La canción del perfil de alguien y su tramo.
@immutable
class CancionPerfil {
  const CancionPerfil({required this.cancion, this.inicio = 0, this.largo = largoPorDefecto});

  static const largoMinimo = 5;
  static const largoMaximo = 30;
  static const largoPorDefecto = 20;

  /// La canción limpia: `{video_id, titulo, artista, miniatura}` o `{subida_id, titulo, artista, miniatura}`
  /// (las de la Comunidad que llegan del servidor traen además `audio`, `portada`, `duracion` y `subido_por`).
  final Json cancion;
  final int inicio;
  final int largo;

  String get videoId => '${cancion['video_id'] ?? ''}'.trim();
  String get subidaId => '${cancion['subida_id'] ?? ''}'.trim();
  bool get deComunidad => videoId.isEmpty && subidaId.isNotEmpty;
  String get titulo => '${cancion['titulo'] ?? ''}'.trim();
  String get artista => '${cancion['artista'] ?? ''}'.trim();

  String get miniatura {
    final m = '${cancion['miniatura'] ?? ''}'.trim();
    if (m.isNotEmpty) return m;
    final p = '${cancion['portada'] ?? ''}'.trim();
    return p.isEmpty ? '' : (p.startsWith('http') ? p : Social.urlMusica(p));
  }

  /// La dirección del audio de una canción de la Comunidad (vacía en las de YouTube).
  String get urlAudio {
    final a = '${cancion['audio'] ?? cancion['url_directa'] ?? ''}'.trim();
    return a.isEmpty ? '' : (a.startsWith('http') ? a : Social.urlMusica(a));
  }

  /// ¿Se puede hacer sonar? (las de la Comunidad necesitan su audio)
  bool get sonable => videoId.isNotEmpty || urlAudio.isNotEmpty;

  /// «Título · Artista».
  String get linea => [titulo, artista].where((x) => x.isNotEmpty).join(' · ');

  /// Para escucharla completa en el reproductor de Caudal (la pista de siempre).
  Json comoPista() => deComunidad
      ? {
          'tipo': 'pista',
          'clave': 'sub:$subidaId',
          'video_id': '',
          'titulo': titulo.isEmpty ? 'Sin título' : titulo,
          'artista': artista.isEmpty ? 'Comunidad Caudal' : artista,
          'miniatura': miniatura,
          'archivo': urlAudio,
          'es_audio': true,
          'subida_id': subidaId,
          'url_directa': urlAudio,
          'subido_por': '${cancion['subido_por'] ?? ''}',
        }
      : {
          'tipo': 'pista',
          'clave': 'yt:$videoId',
          'video_id': videoId,
          'titulo': titulo,
          'artista': artista,
          'miniatura': miniatura,
        };

  static int _entero(Object? v, int d) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? d;

  /// El tramo dentro de sus límites (como lo deja el servidor).
  static int largoValido(Object? v) => _entero(v, largoPorDefecto).clamp(largoMinimo, largoMaximo);
  static int inicioValido(Object? v) => _entero(v, 0).clamp(0, 3600);

  /// La respuesta de `cancion_perfil_donador` / `mi_cancion_perfil` ya limpia (null si no hay canción).
  static CancionPerfil? desde(Object? v) {
    final m = v is List && v.isNotEmpty ? v.first : v;
    if (m is! Map) return null;
    final c = m['cancion'];
    if (c is! Map) return null;
    final limpia = cancionDe(Map<String, dynamic>.from(c), conExtras: true);
    if (limpia == null) return null;
    return CancionPerfil(cancion: limpia, inicio: inicioValido(m['inicio']), largo: largoValido(m['largo']));
  }

  static final _vid = RegExp(r'^[A-Za-z0-9_-]{1,32}$');
  static final _uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

  /// Lo que se guarda a partir de una pista del reproductor o del buscador: de YouTube o de la Comunidad.
  /// Null si es un archivo del teléfono (o algo que nadie más podría oír).
  static Json? cancionDe(Json p, {bool conExtras = false}) {
    String s(String k) => '${p[k] ?? ''}'.trim();
    final vid = s('video_id');
    if (_vid.hasMatch(vid)) {
      return {
        'video_id': vid,
        'titulo': _corta(s('titulo')),
        'artista': _corta(s('artista')),
        'miniatura': s('miniatura').length > 300 ? '' : s('miniatura'),
      };
    }
    final sid = s('subida_id');
    if (!_uuid.hasMatch(sid)) return null;
    return {
      'subida_id': sid.toLowerCase(),
      'titulo': _corta(s('titulo')),
      'artista': _corta(s('artista')),
      'miniatura': s('miniatura').length > 300 ? '' : s('miniatura'),
      if (conExtras) ...{
        for (final k in const ['audio', 'portada', 'subido_por', 'url_directa'])
          if (s(k).isNotEmpty) k: s(k),
        if (p['duracion'] != null) 'duracion': _entero(p['duracion'], 0),
      },
    };
  }

  static String _corta(String t) => t.length > 150 ? t.substring(0, 150) : t;

  @override
  bool operator ==(Object other) =>
      other is CancionPerfil && mapEquals(other.cancion, cancion) && other.inicio == inicio && other.largo == largo;

  @override
  int get hashCode => Object.hash(videoId, subidaId, inicio, largo);

  // ------------------------------------------------------------ la de otros

  static final Map<String, (DateTime, CancionPerfil?)> _sabidas = {};
  static final Map<String, Future<CancionPerfil?>> _enCamino = {};

  /// Cuánto se recuerda lo sabido de un perfil (para no preguntar cada vez que se vuelve a él).
  static const recuerdo = Duration(minutes: 5);

  /// Olvida lo sabido (al cambiar la propia canción, y en las pruebas).
  static void olvidar() {
    _sabidas.clear();
    _enCamino.clear();
  }

  static String _norm(String u) => u.trim().replaceFirst('@', '').toLowerCase();

  /// Lo último sabido de [usuario] (sin preguntar).
  static CancionPerfil? sabida(String usuario) => _sabidas[_norm(usuario)]?.$2;

  /// La canción del perfil de [usuario] (null si no tiene, si no se puede oír o si algo falla). Una sola
  /// pregunta a la vez por perfil.
  static Future<CancionPerfil?> cargar(Social social, String usuario) {
    final u = _norm(usuario);
    final s = _sabidas[u];
    if (s != null && DateTime.now().difference(s.$1) < recuerdo) return Future.value(s.$2);
    return _enCamino[u] ??= () async {
      try {
        final c = desde(await social.sesion.rpc('cancion_perfil_donador', {'p_usuario': u}));
        _sabidas[u] = (DateTime.now(), c);
        return c;
      } catch (_) {
        return null; // sin internet o sin la función en la base: no suena nada
      } finally {
        unawaited(Future<void>(() => _enCamino.remove(u)));
      }
    }();
  }

  // ------------------------------------------------------------ con la canción de presentación

  static final Map<String, Completer<bool>> _anunciadas = {};

  /// El perfil de [usuario] se está abriendo con su canción de donador: la canción de presentación espera a
  /// saber si la hay (si la hay, la de presentación no suena sola: manda la del donador).
  static Completer<bool> anunciar(String usuario) {
    final u = _norm(usuario);
    final c = _anunciadas[u];
    if (c != null && !c.isCompleted) return c;
    return _anunciadas[u] = Completer<bool>();
  }

  /// ¿Tiene [usuario] canción de donador? Null si nadie la está buscando (no hay nada que esperar).
  static Future<bool>? tieneCancion(String usuario) {
    final c = _anunciadas[_norm(usuario)];
    if (c == null) return null;
    return c.future.timeout(const Duration(seconds: 5), onTimeout: () => false);
  }
}

// =============================================================== lo mío

/// Lo que eligió la cuenta (tal cual está guardado, aunque ahora no tenga beneficios). Una sola instancia.
class MiCancionPerfil extends ChangeNotifier {
  MiCancionPerfil._();
  static final MiCancionPerfil i = MiCancionPerfil._();

  CancionPerfil? cancion;
  bool puede = false;
  String _cuenta = '';

  void leer(Object? v) {
    final m = v is List && v.isNotEmpty ? v.first : v;
    if (m is! Map) return;
    cancion = CancionPerfil.desde(m);
    puede = m['puede'] == true;
  }

  Map<String, Object?> _aJson() => {
        'cancion': cancion?.cancion,
        'inicio': cancion?.inicio ?? 0,
        'largo': cancion?.largo ?? CancionPerfil.largoPorDefecto,
        'puede': puede,
      };

  /// Primero lo guardado en el teléfono (instantáneo) y después lo de la nube.
  Future<void> cargar(String cuentaId, Social? social) async {
    if (cuentaId != _cuenta) {
      _cuenta = cuentaId;
      await _leerLocal();
    }
    if (social == null) return;
    try {
      final r = await social.sesion.rpc('mi_cancion_perfil');
      if (r == null) return;
      leer(r);
      await _guardarLocal();
      notifyListeners();
    } catch (_) {
      // sin internet o sin la función en la base: se queda lo del teléfono
    }
  }

  /// Guarda [nueva] (null = quitarla). Si el servidor no la acepta, vuelve a lo de antes y lanza [ErrorNube].
  Future<void> guardar(Social social, CancionPerfil? nueva) async {
    final antes = _aJson();
    cancion = nueva;
    notifyListeners();
    try {
      await social.sesion.pedir('PATCH', 'perfiles?id=eq.${social.yo}', cuerpo: {
        'cancion_perfil': nueva == null ? null : CancionPerfil.cancionDe(nueva.cancion),
        'cancion_perfil_inicio': nueva?.inicio ?? 0,
        'cancion_perfil_largo': nueva?.largo ?? CancionPerfil.largoPorDefecto,
      });
      await _guardarLocal();
    } catch (e) {
      leer(antes);
      notifyListeners();
      if (e is SinConexion) throw const ErrorNube('Sin internet: no se pudo guardar. Inténtalo otra vez.');
      if (e is ErrorNube && e.mensaje.contains('respondió un error (4')) {
        throw const ErrorNube('Esto todavía no está disponible en tu cuenta. Prueba más tarde.');
      }
      if (e is ErrorNube) rethrow;
      throw const ErrorNube('No se pudo guardar. Revisa tu internet e inténtalo otra vez.');
    }
  }

  String get _clave => 'cancion_perfil_$_cuenta';

  Future<void> _leerLocal() async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getString(_clave);
      if (t == null) return;
      leer(jsonDecode(t));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _guardarLocal() async {
    if (_cuenta.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_clave, jsonEncode(_aJson()));
    } catch (_) {}
  }

  void reiniciar() {
    _cuenta = '';
    cancion = null;
    puede = false;
    notifyListeners();
  }
}

// =============================================================== el ajuste del visitante

/// «Reproducir canciones de perfiles» (Ajustes): encendido por defecto. Con el ahorro de batería y datos
/// puesto, las canciones de los perfiles no suenan solas (siempre se pueden escuchar con el botón).
class CancionesDePerfiles {
  CancionesDePerfiles._();

  static const clave = 'canciones_perfiles_suenan';

  static final ValueNotifier<bool> encendido = ValueNotifier(true);
  static bool _leido = false;

  static Future<void> leer() async {
    if (_leido) return;
    try {
      encendido.value = (await SharedPreferences.getInstance()).getBool(clave) ?? true;
    } catch (_) {}
    _leido = true;
  }

  static Future<void> poner(bool si) async {
    encendido.value = si;
    _leido = true;
    try {
      await (await SharedPreferences.getInstance()).setBool(clave, si);
    } catch (_) {}
  }

  /// ¿Puede sonar sola ahora? (el ajuste encendido y sin ahorro de datos)
  static Future<bool> suenanSolas() async {
    await leer();
    return encendido.value && !Ahorro.i.activo;
  }

  @visibleForTesting
  static void reiniciar() {
    encendido.value = true;
    _leido = false;
  }
}

// =============================================================== el sonido

enum EstadoFragmento { parado, cargando, sonando }

/// Hace sonar el tramo de una [CancionPerfil] en un motor de sonido APARTE (el mismo de los juegos y de los
/// sonidos de ambiente: [Jugador.crearAparte]), con fundido de entrada y de salida. Así no pasa por el
/// reproductor de Caudal: no cambia la cola, no entra al historial, ni a «Escuchando ahora», ni sale en la
/// notificación. Si la persona pidió escucharla mientras sonaba su música, esa música se pausa y vuelve
/// sola al terminar.
class FragmentoPerfil {
  FragmentoPerfil({
    required this.resolver,
    required this.crearMotor,
    required this.musicaSonando,
    required this.pausarMusica,
    required this.reanudarMusica,
    this.volumen = 62,
    this.fundidoEntrada = const Duration(milliseconds: 1400),
    this.fundidoSalida = const Duration(milliseconds: 1600),
    this.esperaMaxima = const Duration(seconds: 15),
    this.paso = const Duration(milliseconds: 80),
  });

  /// El enlace de sonido de un video de YouTube (solo audio).
  final Future<Fuente> Function(String videoId) resolver;
  final Jugador Function() crearMotor;
  final bool Function() musicaSonando;
  final Future<void> Function() pausarMusica;
  final Future<void> Function() reanudarMusica;

  /// Hasta dónde sube (de 0 a 100): suave, por debajo de la música normal.
  final double volumen;
  final Duration fundidoEntrada, fundidoSalida, esperaMaxima, paso;

  final ValueNotifier<EstadoFragmento> estado = ValueNotifier(EstadoFragmento.parado);

  /// De 0 a 1: cuánto del tramo ya sonó.
  final ValueNotifier<double> avance = ValueNotifier(0);

  Jugador? _motor;
  int _gen = 0;
  bool _pausamos = false;

  @visibleForTesting
  Jugador? get motor => _motor;

  /// Suena el tramo de [c]. Con [aunqueSuene] (la persona tocó «Escuchar»), pausa la música que sonaba y la
  /// devuelve al final; sin él, si hay música sonando no hace nada. Devuelve si llegó a sonar. Nunca lanza.
  Future<bool> sonar(CancionPerfil c, {bool aunqueSuene = false}) async {
    if (!c.sonable) return false;
    if (!aunqueSuene && musicaSonando()) return false;
    final gen = ++_gen;
    estado.value = EstadoFragmento.cargando;
    avance.value = 0;
    try {
      if (!_pausamos && musicaSonando()) {
        _pausamos = true;
        await pausarMusica();
      }
      final m = _motor ??= crearMotor();
      await m.setVolume(0);
      final fuente = c.deComunidad ? Fuente(url: c.urlAudio) : await resolver(c.videoId).timeout(esperaMaxima);
      if (gen != _gen) return false;
      await m.open(fuente, inicio: Duration(seconds: c.inicio), play: true);
      var esperado = Duration.zero;
      while (!m.state.playing) {
        if (gen != _gen || esperado >= esperaMaxima) {
          if (gen == _gen) _terminar();
          return false;
        }
        await Future<void>.delayed(paso);
        esperado += paso;
      }
      if (gen != _gen) return false;
      estado.value = EstadoFragmento.sonando;
      final largo = Duration(seconds: c.largo);
      final salida = largo - fundidoSalida;
      var sonado = Duration.zero;
      while (sonado < largo) {
        await Future<void>.delayed(paso);
        if (gen != _gen) return true;
        sonado += paso;
        avance.value = (sonado.inMilliseconds / largo.inMilliseconds).clamp(0.0, 1.0);
        // fundido: sube al empezar y baja al final (curva suave)
        double k = 1;
        if (sonado < fundidoEntrada) k = _suave(sonado.inMilliseconds / fundidoEntrada.inMilliseconds);
        if (sonado > salida) k = _suave(1 - (sonado - salida).inMilliseconds / fundidoSalida.inMilliseconds);
        await m.setVolume(volumen * k.clamp(0.0, 1.0));
      }
      if (gen == _gen) _terminar();
      return true;
    } catch (_) {
      if (gen == _gen) _terminar();
      return false;
    }
  }

  static double _suave(double t) {
    final x = t.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  /// Calla el fragmento con un fundido corto (o de golpe con [suave] en false) y devuelve la música que sonaba.
  Future<void> callar({bool suave = true}) async {
    final gen = ++_gen;
    final m = _motor;
    if (m != null && suave && estado.value == EstadoFragmento.sonando) {
      try {
        for (var k = 1.0; k > 0; k -= 0.2) {
          await m.setVolume(volumen * k);
          await Future<void>.delayed(paso);
          if (gen != _gen) return;
        }
      } catch (_) {}
    }
    _terminar();
  }

  void _terminar() {
    final m = _motor;
    _motor = null;
    estado.value = EstadoFragmento.parado;
    avance.value = 0;
    if (m != null) {
      unawaited(() async {
        try {
          await m.stop();
          await m.dispose();
        } catch (_) {}
      }());
    }
    if (_pausamos) {
      _pausamos = false;
      unawaited(reanudarMusica().catchError((_) {}));
    }
  }

  /// Al salir de la pantalla: calla sin esperar.
  void soltar() {
    _gen++;
    _terminar();
  }
}
