import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'coleccion.dart';
import 'nube.dart';
import 'duracion_segura.dart';

/// "Escuchar juntos": salas sin tablas sobre Supabase Realtime (Broadcast +
/// Presence) por websocket, con el protocolo de Phoenix.
///
/// - Presence dice quien esta en la sala (cada aparato es un miembro, aunque
///   dos usen la misma cuenta o cada uno la suya).
/// - El anfitrion manda por Broadcast lo que suena (pista, posicion, pausa)
///   cada pocos segundos y al instante si cambia algo; los demas lo siguen.
/// - La posicion va con la hora del reloj del anfitrion: cada invitado mide
///   la diferencia entre su reloj y el del anfitrion con ping/pong y corrige
///   con un salto si se aleja mas de [desfaseMaximo].
/// - Si el anfitrion se va, lo es el miembro que lleva mas tiempo en la sala.

/// Mas de esto de diferencia con el anfitrion y se salta a su posicion.
const desfaseMaximo = Duration(milliseconds: 1500);

const emojisJuntos = ['❤️', '🔥', '😂', '😍', '👏', '🎉', '😮', '🕺'];

const _alfabeto = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // sin 0/O ni 1/I
final _azar = Random.secure();

int _ahora() => DateTime.now().millisecondsSinceEpoch;

/// Codigo corto de sala: 6 caracteres faciles de dictar.
String nuevoCodigoSala() => List.generate(6, (_) => _alfabeto[_azar.nextInt(_alfabeto.length)]).join();

String enlaceSala(String codigo) => 'caudal://juntos?sala=$codigo';

/// Saca el codigo de un enlace (caudal://juntos?sala=…, o https://…?sala=…)
/// o de lo que se escribio a mano. Nulo si no parece un codigo.
String? codigoDeTexto(String texto) {
  var t = texto.trim();
  final uri = Uri.tryParse(t);
  if (uri != null && uri.queryParameters['sala'] != null) t = uri.queryParameters['sala']!;
  t = t.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  return RegExp('^[$_alfabeto]{6}\$').hasMatch(t) ? t : null;
}

/// Lo que se manda de una pista: solo datos sencillos, nunca rutas de archivos
/// de este aparato (al otro no le sirven).
Json pistaParaCompartir(Json p) => {
      for (final e in p.entries)
        if (e.key != 'archivo' && (e.value is String || e.value is num || e.value is bool)) e.key: e.value,
    };

String clavePista(Json? p) {
  if (p == null) return '';
  final v = '${p['video_id'] ?? ''}';
  if (v.isNotEmpty) return 'v:$v';
  final c = '${p['clave'] ?? ''}';
  if (c.isNotEmpty) return 'c:$c';
  return 't:${p['titulo'] ?? ''}|${p['artista'] ?? ''}';
}

/// Donde deberia ir la cancion del anfitrion AHORA en este aparato.
/// [diferencia] = reloj del anfitrion - reloj local (ms).
Duration posicionEsperada({required int posMs, required bool sonando, required int enviadoMs,
    required int diferencia, int? ahoraLocal, double velocidad = 1}) {
  if (!sonando) return Duration(milliseconds: posMs);
  final transcurrido = max(0, (ahoraLocal ?? _ahora()) + diferencia - enviadoMs);
  return Duration(milliseconds: posMs + (transcurrido * velocidad).round());
}

// ============================================================ cambiar la cancion

/// Lo que cualquiera de la sala puede pedirle al anfitrion (evento `pedir`).
const accionesPedir = {'pista', 'siguiente', 'anterior', 'pausa', 'seguir', 'ir'};

/// Lo minimo entre dos cambios de una misma persona (lo controla quien pide).
const intervaloPedidos = Duration(seconds: 2);

/// El anfitrion admite un poco menos de [intervaloPedidos]: la red puede juntar dos
/// pedidos que salieron bien separados.
const intervaloPedidosAnfitrion = Duration(milliseconds: 1800);

/// Si en este tiempo no llega un `estado` con el cambio, el anfitrion no lo aplico
/// (version vieja que no entiende `pedir`, «Solo yo», o se perdio por el camino).
const esperaPedido = Duration(seconds: 4);

/// Un pedido limpio, o nulo si no sirve. Una cancion pedida debe estar en internet
/// (`video_id`): un archivo del aparato de quien pide no le sirve a nadie mas.
Map<String, dynamic>? pedidoValido(Object? d) {
  if (d is! Map) return null;
  final accion = '${d['accion'] ?? ''}';
  if (!accionesPedir.contains(accion)) return null;
  final de = '${d['de'] ?? ''}';
  final n = '${d['n'] ?? ''}';
  if (de.isEmpty || n.isEmpty || n.length > 64) return null;
  var nombre = '${d['nombre'] ?? ''}'.trim();
  if (nombre.isEmpty) nombre = 'Alguien';
  if (nombre.length > 40) nombre = nombre.substring(0, 40);
  final r = <String, dynamic>{
    'de': de, 'n': n, 'accion': accion, 'nombre': nombre,
    'a': '${d['a'] ?? ''}', 'desde': '${d['desde'] ?? ''}',
  };
  if (accion == 'pista') {
    final p = d['pista'];
    if (p is! Map) return null;
    final limpia = pistaParaCompartir(p.cast<String, dynamic>());
    if ('${limpia['video_id'] ?? ''}'.isEmpty) return null;
    r['pista'] = limpia;
  }
  if (accion == 'ir') {
    final pos = d['pos'];
    if (pos is! num || pos < 0) return null;
    r['pos'] = pos.round();
  }
  return r;
}

/// Lo que ve la sala cuando alguien cambia algo («Ana puso «Flores»»).
String textoCambio(Map ult) {
  final quien = '${ult['nombre'] ?? ''}'.trim().isEmpty ? 'Alguien' : '${ult['nombre']}'.trim();
  switch ('${ult['accion'] ?? ''}') {
    case 'pista':
      final t = '${ult['titulo'] ?? ''}'.trim();
      return t.isEmpty ? '$quien cambió la canción.' : '$quien puso «$t».';
    case 'siguiente':
      return '$quien pasó a la siguiente canción.';
    case 'anterior':
      return '$quien volvió a la canción anterior.';
    case 'pausa':
      return '$quien pausó la música.';
    case 'seguir':
      return '$quien reanudó la música.';
    case 'ir':
      final s = ((ult['pos'] as num?)?.toInt() ?? 0) ~/ 1000;
      return '$quien movió la canción a ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}.';
  }
  return '$quien cambió la canción.';
}

/// El anfitrion no aplica dos veces el mismo pedido (mismo `n`) ni mas de uno cada
/// [intervalo] de una misma persona: asi no hay bucles ni dobles cambios.
class FiltroPedidos {
  FiltroPedidos({this.intervalo = intervaloPedidosAnfitrion, this.recordar = 200});
  final Duration intervalo;
  final int recordar;
  final _vistos = <String>{}; // conserva el orden de llegada
  final _ultimo = <String, int>{};

  bool admitir(String n, String de, int ahora) {
    if (!_vistos.add(n)) return false;
    if (_vistos.length > recordar) _vistos.remove(_vistos.first);
    final u = _ultimo[de];
    if (u != null && ahora - u < intervalo.inMilliseconds) return false;
    _ultimo[de] = ahora;
    return true;
  }
}

/// Un pedido mandado que espera su `estado` de vuelta.
class _Pendiente {
  _Pendiente(this.n, this.accion, this.en, this.desde, this.local, this.clavePedida);
  final String n;
  final String accion;
  final int en;
  final String desde; // la cancion de la sala cuando se pidio
  final bool local; // salio de tocar el reproductor (no se le corrige mientras espera)
  final String clavePedida;
}

// ====================================================================== canal

/// Un canal de Supabase Realtime (protocolo Phoenix 1.0.0) con latido y
/// reconexion. Sin tablas: solo Broadcast y Presence.
class CanalRealtime {
  CanalRealtime(this.tema, {required this.clavePresencia, this.alMensaje, this.alPresencia,
      this.alEstadoConexion, String? urlBase, String? clave})
      : _urlBase = urlBase ?? Nube.url,
        _clave = clave ?? Nube.clavePublica;

  final String tema; // p. ej. realtime:juntos-ABC123
  final String clavePresencia;
  final void Function(String evento, Map<String, dynamic> datos)? alMensaje;
  final void Function()? alPresencia;
  final void Function(bool conectado)? alEstadoConexion;
  final String _urlBase;
  final String _clave;

  WebSocketChannel? _ws;
  bool _wsAbierto = false;
  Timer? _latido;
  Timer? _reintento;
  int _ref = 0;
  String? _refUnion;
  String? _latidoPendiente;
  int _intentos = 0;
  bool _cerrado = false;
  bool unido = false;
  Map<String, dynamic>? _miPresencia;
  Completer<void>? _union;

  /// clave de presencia -> datos (la primera meta de cada una).
  final Map<String, Map<String, dynamic>> presentes = {};

  String _siguienteRef() => '${++_ref}';

  Uri get _uri {
    final base = Uri.parse(_urlBase);
    return Uri(scheme: base.scheme == 'http' ? 'ws' : 'wss', host: base.host, port: base.hasPort ? base.port : null,
        path: '/realtime/v1/websocket', queryParameters: {'apikey': _clave, 'vsn': '1.0.0'});
  }

  /// Conecta y entra en el tema. Falla con [ErrorJuntos] si no se puede.
  Future<void> abrir({Duration espera = const Duration(seconds: 12)}) async {
    _cerrado = false;
    _union = Completer<void>();
    await _conectar();
    await _union!.future.timeout(espera, onTimeout: () {
      throw const ErrorJuntos('La sala no respondió. Revisa tu conexión a internet.');
    });
  }

  Future<void> _conectar() async {
    try {
      // web_socket_channel: el mismo canal en el teléfono, la PC y el navegador
      final ws = WebSocketChannel.connect(_uri);
      await ws.ready.timeout(const Duration(seconds: 10));
      if (_cerrado) {
        await ws.sink.close();
        return;
      }
      _ws = ws;
      _wsAbierto = true;
      _intentos = 0;
      ws.stream.listen(_recibir, onDone: () {
        _wsAbierto = false;
        _caido();
      }, onError: (_) {
        _wsAbierto = false;
        _caido();
      }, cancelOnError: true);
      _refUnion = _siguienteRef();
      _enviarCrudo('phx_join', {
        'config': {
          'broadcast': {'self': false, 'ack': false},
          'presence': {'key': clavePresencia, 'enabled': true},
          'postgres_changes': [],
          'private': false,
        },
      }, ref: _refUnion);
      _latidoPendiente = null;
      _latido?.cancel();
      _latido = Timer.periodic(const Duration(seconds: 25), (_) => _latir());
    } on WebSocketChannelException catch (e) {
      final m = '${e.message}';
      _fallo(ErrorJuntos(m.contains('404') || m.contains('403')
          ? 'El servicio de salas (Supabase Realtime) no está habilitado en el proyecto.'
          : 'No se pudo abrir la sala: $m'));
    } catch (_) {
      _fallo(const ErrorJuntos('Sin conexión con el servicio de salas.'));
    }
  }

  void _fallo(ErrorJuntos e) {
    final u = _union;
    if (u != null && !u.isCompleted) {
      u.completeError(e);
      return;
    }
    _programarReintento();
  }

  void _latir() {
    if (_latidoPendiente != null) {
      // el anterior no volvio: la conexion esta muerta aunque no lo parezca
      _ws?.sink.close();
      return;
    }
    _latidoPendiente = _siguienteRef();
    _ws?.sink.add(jsonEncode({'topic': 'phoenix', 'event': 'heartbeat', 'payload': {}, 'ref': _latidoPendiente}));
  }

  void _enviarCrudo(String evento, Map<String, dynamic> datos, {String? ref}) {
    final ws = _ws;
    if (ws == null || !_wsAbierto) return;
    ws.sink.add(jsonEncode({
      'topic': tema, 'event': evento, 'payload': datos, 'ref': ref ?? _siguienteRef(), 'join_ref': _refUnion,
    }));
  }

  /// Manda un aviso a todos los demas de la sala (no vuelve a uno mismo).
  void difundir(String evento, Map<String, dynamic> datos) {
    if (!unido) return;
    _enviarCrudo('broadcast', {'type': 'broadcast', 'event': evento, 'payload': datos});
  }

  /// Anuncia (o actualiza) quien soy en la lista de la sala.
  void presentarme(Map<String, dynamic> datos) {
    _miPresencia = datos;
    if (unido) _enviarCrudo('presence', {'type': 'presence', 'event': 'track', 'payload': datos});
  }

  void _recibir(dynamic crudo) {
    Map<String, dynamic> m;
    try {
      m = (jsonDecode('$crudo') as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    final evento = '${m['event']}';
    final datos = (m['payload'] is Map) ? (m['payload'] as Map).cast<String, dynamic>() : <String, dynamic>{};
    if (m['topic'] == 'phoenix') {
      if (evento == 'phx_reply' && m['ref'] == _latidoPendiente) _latidoPendiente = null;
      return;
    }
    if (m['topic'] != tema) return;
    switch (evento) {
      case 'phx_reply':
        if (m['ref'] == _refUnion) {
          if (datos['status'] == 'ok') {
            unido = true;
            alEstadoConexion?.call(true);
            if (_miPresencia != null) presentarme(_miPresencia!);
            final u = _union;
            if (u != null && !u.isCompleted) u.complete();
          } else {
            final r = '${(datos['response'] as Map?)?['reason'] ?? datos['response'] ?? ''}';
            _fallo(ErrorJuntos('La sala rechazó la entrada${r.isEmpty ? '' : ': $r'}.'));
          }
        }
      case 'presence_state':
        presentes.clear();
        _sumar(datos);
        alPresencia?.call();
      case 'presence_diff':
        final fuera = (datos['leaves'] as Map?)?.cast<String, dynamic>() ?? {};
        for (final k in fuera.keys) {
          presentes.remove(k);
        }
        _sumar((datos['joins'] as Map?)?.cast<String, dynamic>() ?? {});
        alPresencia?.call();
      case 'broadcast':
        final ev = '${datos['event'] ?? ''}';
        final p = (datos['payload'] is Map) ? (datos['payload'] as Map).cast<String, dynamic>() : <String, dynamic>{};
        alMensaje?.call(ev, p);
      case 'phx_error':
      case 'phx_close':
        if (!_cerrado) _ws?.sink.close();
      case 'system':
        if (datos['status'] == 'error') {
          final u = _union;
          if (u != null && !u.isCompleted) {
            u.completeError(ErrorJuntos('El servicio de salas falló: ${datos['message'] ?? ''}'));
          }
        }
    }
  }

  void _sumar(Map<String, dynamic> entradas) {
    entradas.forEach((clave, v) {
      final metas = (v is Map ? v['metas'] : null) as List?;
      if (metas == null || metas.isEmpty) return;
      presentes[clave] = (metas.last as Map).cast<String, dynamic>();
    });
  }

  void _caido() {
    _latido?.cancel();
    _ws = null;
    if (unido) alEstadoConexion?.call(false);
    unido = false;
    if (_cerrado) return;
    final u = _union;
    if (u != null && !u.isCompleted) {
      u.completeError(const ErrorJuntos('Se cortó la conexión con la sala.'));
      return;
    }
    _programarReintento();
  }

  void _programarReintento() {
    if (_cerrado) return;
    _reintento?.cancel();
    final s = min(30, [1, 2, 4, 8, 15][min(_intentos, 4)]);
    _intentos++;
    _reintento = Timer(Duration(seconds: s), () {
      if (!_cerrado) _conectar();
    });
  }

  Future<void> cerrar() async {
    _cerrado = true;
    _reintento?.cancel();
    _latido?.cancel();
    final ws = _ws;
    if (ws != null && unido) {
      _enviarCrudo('phx_leave', {});
    }
    unido = false;
    _ws = null;
    try {
      await ws?.sink.close(1000);
    } catch (_) {}
  }
}

class ErrorJuntos implements Exception {
  const ErrorJuntos(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

// ================================================================ reproductor

/// Lo que la sala necesita del reproductor (asi se prueba sin libmpv). El
/// adaptador del `Reproductor` de la app es `ControlReproductor`, en la pagina.
abstract class ControlJuntos implements Listenable {
  Json? get pista;
  Duration get posicion;
  bool get sonando;

  /// Cargando una pista (no tiene sentido corregir la posicion todavia).
  bool get cargando;
  Future<void> cargar(Json pista, {Duration inicio = Duration.zero, bool pausado = false});
  Future<void> buscar(Duration p);
  Future<void> pausar();
  Future<void> reanudar();

  /// El anfitrion pone ya esta cancion (la cola que tenia sigue detras).
  Future<void> tocarAhora(Json pista);
  Future<void> siguiente();
  Future<void> anterior();
}

// ======================================================================= sala

class MiembroJuntos {
  const MiembroJuntos({required this.id, required this.nombre, required this.usuario, required this.entro});
  final String id;
  final String nombre;
  final String usuario;
  final int entro;

  factory MiembroJuntos.desde(String clave, Map<String, dynamic> d) => MiembroJuntos(
        id: clave,
        nombre: '${d['nombre'] ?? 'Alguien'}',
        usuario: '${d['usuario'] ?? ''}',
        entro: (d['entro'] as num?)?.toInt() ?? 0,
      );
}

/// Un mensaje del chat de la sala (no se guarda en ningún sitio: quien pone
/// la música pasa los últimos a quien entra). Mismo formato que juntos.py.
class MensajeSala {
  const MensajeSala(this.de, this.nombre, this.texto, this.t);
  final String de;
  final String nombre;
  final String texto;
  final int t;

  static const largo = 500;
  static const historial = 40;

  Map<String, dynamic> aJson() => {'de': de, 'nombre': nombre, 'texto': texto, 't': t};

  static MensajeSala? desde(Object? d) {
    if (d is! Map) return null;
    var texto = '${d['texto'] ?? ''}'.trim();
    if (texto.isEmpty) return null;
    if (texto.length > largo) texto = texto.substring(0, largo);
    final nombre = '${d['nombre'] ?? 'Alguien'}';
    return MensajeSala('${d['de'] ?? ''}', nombre.length > 40 ? nombre.substring(0, 40) : nombre, texto,
        d['t'] is num ? (d['t'] as num).toInt() : DateTime.now().millisecondsSinceEpoch);
  }
}

class ReaccionJuntos {
  const ReaccionJuntos(this.emoji, this.nombre, this.deMi);
  final String emoji;
  final String nombre;
  final bool deMi;
}

/// Una sala de "Escuchar juntos". Se crea con [SalaJuntos.crear] o
/// [SalaJuntos.unirse]; sigue viva aunque se cierre la pantalla, hasta [salir].
class SalaJuntos extends ChangeNotifier {
  SalaJuntos._(this.codigo, this.control, {required this.nombre, required this.usuario,
      required bool anfitrion, String? urlBase, String? clave})
      : miId = List.generate(12, (_) => _alfabeto[_azar.nextInt(_alfabeto.length)]).join(),
        _soyAnfitrionInicial = anfitrion {
    void alConexion(bool c) {
      conectado = c;
      if (c) _alReconectar();
      notifyListeners();
    }

    final prueba = canalDePrueba;
    canal = prueba != null
        ? prueba('realtime:juntos-$codigo', miId, _alMensaje, _alPresencia, alConexion)
        : CanalRealtime('realtime:juntos-$codigo',
            clavePresencia: miId,
            alMensaje: _alMensaje,
            alPresencia: _alPresencia,
            alEstadoConexion: alConexion,
            urlBase: urlBase,
            clave: clave);
  }

  /// Solo para pruebas: un canal sin red en lugar del de Supabase.
  @visibleForTesting
  static CanalRealtime Function(String tema, String clavePresencia,
      void Function(String, Map<String, dynamic>) alMensaje, void Function() alPresencia,
      void Function(bool) alConexion)? canalDePrueba;

  /// La sala abierta en la app (una a la vez). La pantalla la mira.
  static final ValueNotifier<SalaJuntos?> activa = ValueNotifier(null);

  final String codigo;
  final ControlJuntos control;
  final String nombre;
  final String usuario;
  final String miId;
  final bool _soyAnfitrionInicial;
  late final CanalRealtime canal;

  String get enlace => enlaceSala(codigo);
  bool conectado = false;
  bool cerrada = false;
  String? anfitrionId;
  int _rangoAnfitrion = 0; // "entro" del anfitrion, para desempatar
  late int _entro;
  bool get soyAnfitrion => anfitrionId == miId;

  /// Reloj del anfitrion - reloj local, y lo que tardo la mejor medida.
  int diferenciaReloj = 0;
  int? _mejorIda;
  final List<(int, int)> _medidas = []; // (ida y vuelta, diferencia)

  Map<String, dynamic>? ultimoEstado;
  int _recibidoEn = 0;
  String? aviso;

  final _reacciones = StreamController<ReaccionJuntos>.broadcast();

  /// El chat de la sala (lo último que se dijo) y su aviso de mensaje nuevo.
  final List<MensajeSala> chat = [];
  final _chat = StreamController<MensajeSala>.broadcast();
  Stream<MensajeSala> get mensajesChat => _chat.stream;
  Stream<ReaccionJuntos> get reacciones => _reacciones.stream;

  Timer? _tic;
  Timer? _ping;
  Timer? _esperaAnfitrion;
  int _seq = 0;
  int _ultimoSalto = 0;
  bool _aplicando = false;
  String _cargandoClave = '';
  // lo ultimo que mando el anfitrion (para notar saltos y cambios)
  String _envClave = '';
  bool _envSonando = false;
  int _envPos = 0;
  int _envEn = 0;
  int _envForzado = 0;

  // --- cambiar la cancion entre todos (evento `pedir`)
  /// Ajuste del anfitrion: «Todos pueden cambiar la canción» (true) o «Solo yo».
  bool todosPueden = true;
  final _filtro = FiltroPedidos();
  Map<String, dynamic>? _ultPedido; // el ultimo pedido aplicado: viaja en `estado` como `ult`
  Map<String, dynamic>? _por; // quien puso la cancion que suena
  String _porClave = '';
  (String, Map<String, dynamic>)? _porEsperado; // la que se esta poniendo por un pedido
  int _contadorPedidos = 0;
  int _ultimoPedidoEn = 0;
  _Pendiente? _pendiente;
  final _ultVistos = <String>{};
  bool _estadoVisto = false;
  // lo ultimo visto en el reproductor del invitado (para notar lo que toca el usuario)
  String _claveLocal = '';
  bool _sonandoLocal = false;
  String _claveTic = '';
  int _posLocal = 0;
  int _posLocalEn = 0;
  bool _cargabaLocal = false;
  int _accionPropiaEn = 0;

  /// ¿Puedo cambiar la canción? El anfitrión siempre; los demás si él no puso «Solo yo».
  bool get puedoCambiar => soyAnfitrion || ultimoEstado?['todos'] != false;

  /// ¿Suena la música de la sala (o está en pausa)?
  bool get salaSuena => soyAnfitrion ? control.sonando : ultimoEstado?['sonando'] == true;

  /// Se mandó un cambio y aún no volvió aplicado.
  bool get esperandoCambio => _pendiente != null;

  /// Quién puso la canción que suena: {de, nombre}, o nulo.
  Map<String, dynamic>? get porSala {
    if (soyAnfitrion) return _por;
    final p = ultimoEstado?['por'];
    return p is Map ? p.cast<String, dynamic>() : null;
  }

  /// «Puesta por Ana» / «La pusiste tú», o nulo si no se sabe.
  String? get textoPuestaPor {
    final p = porSala;
    if (p == null || pistaSala == null) return null;
    if (p['de'] == miId) return 'La pusiste tú';
    final n = '${p['nombre'] ?? ''}'.trim();
    return n.isEmpty ? null : 'Puesta por $n';
  }

  String get _nombreAnfitrion => anfitrion?.nombre ?? 'quien pone la música';

  List<MiembroJuntos> get miembros {
    final l = canal.presentes.entries.map((e) => MiembroJuntos.desde(e.key, e.value)).toList()
      ..sort((a, b) => a.entro != b.entro ? a.entro.compareTo(b.entro) : a.id.compareTo(b.id));
    return l;
  }

  MiembroJuntos? get anfitrion {
    for (final m in miembros) {
      if (m.id == anfitrionId) return m;
    }
    return null;
  }

  /// Pista que suena en la sala (la del ultimo estado del anfitrion).
  Json? get pistaSala {
    if (soyAnfitrion) return control.pista;
    final p = ultimoEstado?['pista'];
    return p is Map ? p.cast<String, dynamic>() : null;
  }

  static Future<SalaJuntos> crear({required ControlJuntos control, required String nombre,
      String usuario = '', String? urlBase, String? clave}) async {
    final s = SalaJuntos._(nuevoCodigoSala(), control,
        nombre: nombre, usuario: usuario, anfitrion: true, urlBase: urlBase, clave: clave);
    await s._abrir();
    return s;
  }

  static Future<SalaJuntos> unirse(String codigoOEnlace, {required ControlJuntos control,
      required String nombre, String usuario = '', String? urlBase, String? clave}) async {
    final c = codigoDeTexto(codigoOEnlace);
    if (c == null) throw const ErrorJuntos('Ese código no es válido: son 6 letras o números.');
    final s = SalaJuntos._(c, control, nombre: nombre, usuario: usuario, anfitrion: false,
        urlBase: urlBase, clave: clave);
    await s._abrir();
    return s;
  }

  Future<void> _abrir() async {
    _entro = _ahora();
    if (_soyAnfitrionInicial) {
      anfitrionId = miId;
      _rangoAnfitrion = _entro;
    }
    canal.presentarme(_miPresencia());
    await canal.abrir();
    conectado = true;
    control.addListener(_alCambiarReproductor);
    _tic = Timer.periodic(const Duration(milliseconds: 500), (_) => _cadaMedioSegundo());
    _ping = Timer.periodic(const Duration(seconds: 4), (_) => _medirReloj());
    if (soyAnfitrion) {
      _mandarEstado();
    } else {
      canal.difundir('hola', {'de': miId});
      _medirReloj();
      // si nadie responde (sala vacia), uno mismo pasa a ser el anfitrion
      _esperaAnfitrion = Timer(const Duration(seconds: 5), () {
        if (anfitrionId == null) _elegirAnfitrion();
      });
    }
    notifyListeners();
  }

  Map<String, dynamic> _miPresencia() => {'nombre': nombre, 'usuario': usuario, 'entro': _entro};

  void _alReconectar() {
    if (soyAnfitrion) {
      _mandarEstado();
    } else {
      canal.difundir('hola', {'de': miId});
    }
  }

  // ------------------------------------------------------------- anfitrion

  void _alPresencia() {
    if (anfitrionId != null && !canal.presentes.containsKey(anfitrionId) && anfitrionId != miId) {
      // el anfitrion se fue: le toca al que lleva mas tiempo
      anfitrionId = null;
      _elegirAnfitrion();
    }
    notifyListeners();
  }

  void _elegirAnfitrion() {
    final ms = miembros;
    final yo = MiembroJuntos(id: miId, nombre: nombre, usuario: usuario, entro: _entro);
    if (!ms.any((m) => m.id == miId)) ms.add(yo);
    ms.sort((a, b) => a.entro != b.entro ? a.entro.compareTo(b.entro) : a.id.compareTo(b.id));
    final nuevo = ms.first;
    anfitrionId = nuevo.id;
    _rangoAnfitrion = nuevo.entro;
    _reiniciarReloj();
    if (nuevo.id == miId) {
      aviso = 'Ahora eres quien pone la música.';
      _heredarSala();
      _mandarEstado();
    }
    notifyListeners();
  }

  /// Al pasar a poner la música se sigue con el ajuste de la sala y con quién puso lo que suena.
  void _heredarSala() {
    _pendiente = null;
    final e = ultimoEstado;
    if (e == null) return;
    if (e['todos'] is bool) todosPueden = e['todos'] as bool;
    final p = e['pista'];
    _porClave = clavePista(p is Map ? p.cast<String, dynamic>() : null);
    _por = e['por'] is Map ? (e['por'] as Map).cast<String, dynamic>() : null;
  }

  /// Anfitrión: «Todos pueden cambiar la canción» (true) o «Solo yo» (false).
  void fijarTodosPueden(bool v) {
    if (!soyAnfitrion || todosPueden == v) return;
    todosPueden = v;
    _mandarEstado();
    notifyListeners();
  }

  void _reiniciarReloj() {
    _medidas.clear();
    _mejorIda = null;
    diferenciaReloj = 0;
  }

  /// El anfitrion le pasa el mando a otro miembro.
  void cederAnfitrion(String id) {
    if (!soyAnfitrion || id == miId || !canal.presentes.containsKey(id)) return;
    canal.difundir('ceder', {'a': id, 'de': miId});
    anfitrionId = id;
    _rangoAnfitrion = MiembroJuntos.desde(id, canal.presentes[id]!).entro;
    _reiniciarReloj();
    notifyListeners();
  }

  void _alCambiarReproductor() {
    if (!soyAnfitrion) {
      _vigilarInvitado();
      return;
    }
    final c = clavePista(control.pista);
    if (c != _envClave || control.sonando != _envSonando) _mandarEstado();
  }

  void _mandarEstado() {
    if (!soyAnfitrion || cerrada) return;
    final p = control.pista;
    final ahora = _ahora();
    _envClave = clavePista(p);
    _envSonando = control.sonando;
    _envPos = control.posicion.inMilliseconds;
    _envEn = ahora;
    // quien puso lo que suena: el que lo pidio, o el anfitrion si lo puso el
    if (_envClave != _porClave) {
      _porClave = _envClave;
      final e = _porEsperado;
      _porEsperado = null;
      _por = p == null ? null : (e != null && e.$1 == _envClave ? e.$2 : {'de': miId, 'nombre': nombre});
      // la pantalla muestra quién la puso (fuera de este paso: puede venir de otro aviso)
      scheduleMicrotask(() {
        if (!cerrada) notifyListeners();
      });
    }
    canal.difundir('estado', {
      'de': miId,
      'rango': _rangoAnfitrion,
      'seq': ++_seq,
      'pista': p == null ? null : pistaParaCompartir(p),
      'pos': _envPos,
      'sonando': _envSonando,
      't': ahora,
      // campos nuevos (las versiones viejas los ignoran)
      'todos': todosPueden,
      'por': _por,
      'ult': _ultPedido,
    });
  }

  // ------------------------------------------------------ cambiar la cancion

  /// Cambia lo que suena en la sala: [accion] es una de [accionesPedir]. Quien pone la
  /// música lo hace en su reproductor; los demás se lo piden y su `estado` lo trae a todos.
  /// Devuelve un texto para mostrar si no se pudo, o nulo si salió (o se pidió).
  Future<String?> cambiar(String accion, {Json? pista, Duration? pos}) async {
    if (cerrada || !accionesPedir.contains(accion)) return null;
    if (soyAnfitrion) {
      if (accion == 'pista' && pista == null) return null;
      await _aplicar({
        'accion': accion, 'de': miId, 'nombre': nombre,
        if (pista != null) 'pista': Json.of(pista),
        if (pos != null) 'pos': pos.inMilliseconds,
      }, propio: true);
      return null;
    }
    final no = _motivoNoPedir(accion, pista);
    if (no != null) return no;
    _enviarPedido(accion, pista: pista, pos: pos, local: false);
    return null;
  }

  /// Por qué un invitado no puede pedir esto ahora (nulo = sí puede).
  String? _motivoNoPedir(String accion, Json? pista) {
    if (anfitrionId == null) return 'Aún no hay nadie poniendo la música. Espera un momento.';
    if (!puedoCambiar) return 'En esta sala solo $_nombreAnfitrion cambia la canción.';
    if (accion == 'pista' && '${pista?['video_id'] ?? ''}'.isEmpty) {
      return 'Esa canción está solo en tu aparato: los demás no la pueden oír. Elige una de internet.';
    }
    if (_ahora() - _ultimoPedidoEn < intervaloPedidos.inMilliseconds) {
      return 'Espera un momento antes de volver a cambiar la canción.';
    }
    return null;
  }

  void _enviarPedido(String accion, {Json? pista, Duration? pos, required bool local}) {
    final ahora = _ahora();
    final n = '$miId-${++_contadorPedidos}';
    final desde = clavePista(pistaSala);
    final limpia = pista == null ? null : pistaParaCompartir(pista);
    canal.difundir('pedir', {
      'de': miId,
      'a': anfitrionId,
      'accion': accion,
      'pista': ?limpia,
      if (pos != null) 'pos': max(0, pos.inMilliseconds),
      'nombre': nombre,
      'n': n,
      'desde': desde,
    });
    _ultimoPedidoEn = ahora;
    _pendiente = _Pendiente(n, accion, ahora, desde, local, clavePista(limpia));
    notifyListeners();
  }

  /// Anfitrión: llega un pedido de alguien de la sala.
  void _alPedir(Map<String, dynamic> d) {
    if (!soyAnfitrion) return;
    final p = pedidoValido(d);
    if (p == null || p['de'] == miId) return;
    if ((p['a'] as String).isNotEmpty && p['a'] != miId) return;
    if (!todosPueden) return;
    if (!_filtro.admitir(p['n'] as String, p['de'] as String, _ahora())) return;
    // pedido sobre una canción que ya no suena (p. ej. la anterior acabó a la vez): se ignora
    final desde = p['desde'] as String;
    if (p['accion'] != 'pista' && desde.isNotEmpty && desde != clavePista(control.pista)) return;
    unawaited(_aplicar(p));
  }

  /// Hace en el reproductor propio lo pedido y lo anuncia con un `estado` (que lleva `ult`).
  Future<void> _aplicar(Map<String, dynamic> p, {bool propio = false}) async {
    final accion = p['accion'] as String;
    final pista = p['pista'] is Map ? (p['pista'] as Map).cast<String, dynamic>() : null;
    if (!propio) {
      _ultPedido = {
        'n': p['n'], 'de': p['de'], 'nombre': p['nombre'], 'accion': accion,
        if (pista != null) 'titulo': '${pista['titulo'] ?? ''}',
        if (p['pos'] != null) 'pos': p['pos'],
      };
      aviso = textoCambio(_ultPedido!);
      notifyListeners();
    }
    try {
      switch (accion) {
        case 'pista':
          if (pista == null) return;
          _porEsperado = (clavePista(pista), {'de': p['de'], 'nombre': p['nombre']});
          await control.tocarAhora(pista);
        case 'siguiente':
          await control.siguiente();
        case 'anterior':
          await control.anterior();
        case 'pausa':
          await control.pausar();
        case 'seguir':
          await control.reanudar();
        case 'ir':
          await control.buscar(Duration(milliseconds: (p['pos'] as num?)?.toInt() ?? 0));
      }
    } catch (_) {
      _porEsperado = null;
    }
    // siempre: asi quien lo pidio sabe que llego (aunque no cambiara nada)
    _mandarEstado();
  }

  /// Invitado: nota lo que el usuario toca en su reproductor (otra canción, pausa,
  /// seguir…) y se lo pide al anfitrión en vez de deshacerlo.
  void _vigilarInvitado() {
    final clave = clavePista(control.pista);
    final sonando = control.sonando;
    final claveAntes = _claveLocal;
    final sonabaAntes = _sonandoLocal;
    _claveLocal = clave;
    _sonandoLocal = sonando;
    final e = ultimoEstado;
    if (e == null || soyAnfitrion || cerrada || anfitrionId == null) return;
    if (_aplicando || _cargandoClave.isNotEmpty || _ahora() - _accionPropiaEn < 1500) return;
    if (_pendiente?.local == true) return;
    final salaP = e['pista'] is Map ? (e['pista'] as Map).cast<String, dynamic>() : null;
    final claveSala = clavePista(salaP);
    // la canción de la sala acabó sola en este aparato: no es un cambio del usuario
    if (_cercaDelFinal(salaP)) return;
    if (clave != claveAntes && clave.isNotEmpty && clave != claveSala) {
      final p = control.pista!;
      final accion = p['_auto'] == true && claveAntes == claveSala ? 'siguiente' : 'pista';
      _pedirDesdeReproductor(accion, pista: accion == 'pista' ? p : null);
    } else if (clave == claveSala && clave.isNotEmpty && clave == claveAntes && !control.cargando) {
      final salaSuena = e['sonando'] == true;
      if (sonabaAntes && !sonando && salaSuena) {
        _pedirDesdeReproductor('pausa');
      } else if (!sonabaAntes && sonando && !salaSuena) {
        _pedirDesdeReproductor('seguir');
      }
    }
  }

  bool _cercaDelFinal(Json? p) {
    final dur = segundosDe(p?['duracion']) * 1000;
    return dur > 0 && _posLocal >= dur - 4000;
  }

  /// Invitado: el usuario movió la barra de su reproductor (cada 0,5 s).
  void _vigilarSalto(int ahora) {
    final clave = clavePista(control.pista);
    final pos = control.posicion.inMilliseconds;
    final sonando = control.sonando;
    final antes = _posLocal;
    final antesEn = _posLocalEn;
    final misma = clave == _claveTic;
    final cargaba = _cargabaLocal;
    _claveTic = clave;
    _posLocal = pos;
    _posLocalEn = ahora;
    _cargabaLocal = control.cargando;
    final e = ultimoEstado;
    if (e == null || !misma || antesEn == 0 || cargaba || control.cargando || _aplicando) return;
    if (_cargandoClave.isNotEmpty || ahora - _ultimoSalto < 2500 || ahora - _accionPropiaEn < 1500) return;
    if (_pendiente?.local == true) return;
    final salaP = e['pista'] is Map ? (e['pista'] as Map).cast<String, dynamic>() : null;
    if (clave.isEmpty || clave != clavePista(salaP)) return;
    final avance = pos - antes;
    final esperado = sonando ? ahora - antesEn : 0;
    // un corte de red solo frena la canción (avance ~0): un salto la mueve de golpe
    if (avance > esperado + 3000 || avance < -2000) {
      _pedirDesdeReproductor('ir', pos: Duration(milliseconds: pos));
    }
  }

  void _pedirDesdeReproductor(String accion, {Json? pista, Duration? pos}) {
    final no = _motivoNoPedir(accion, pista);
    if (no != null) {
      // no se puede: el siguiente paso de _seguir lo deja como en la sala
      aviso = no;
      notifyListeners();
      return;
    }
    _enviarPedido(accion, pista: pista, pos: pos, local: true);
  }

  /// Texto si el pedido no volvió a tiempo.
  String _textoSinRespuesta() {
    final e = ultimoEstado;
    final quien = _nombreAnfitrion;
    if (e != null && !e.containsKey('todos')) {
      return '$quien tiene una versión de Caudal que aún no deja a los demás cambiar la canción. '
          'Pídele que actualice la app.';
    }
    if (e?['todos'] == false) return 'En esta sala solo $quien cambia la canción.';
    return 'Tu cambio no llegó a $quien. Inténtalo otra vez.';
  }

  void _cadaMedioSegundo() {
    if (cerrada) return;
    if (soyAnfitrion) {
      final ahora = _ahora();
      final esperada = _envSonando ? _envPos + (ahora - _envEn) : _envPos;
      final salto = (control.posicion.inMilliseconds - esperada).abs() > desfaseMaximo.inMilliseconds;
      if ((salto && !control.cargando) || ahora - _envEn > 2500 || (_envForzado > 0 && ahora > _envForzado)) {
        _envForzado = 0;
        _mandarEstado();
      }
    } else {
      final ahora = _ahora();
      final pend = _pendiente;
      if (pend != null && ahora - pend.en > esperaPedido.inMilliseconds) {
        // no volvió: versión vieja del anfitrión, «Solo yo» o se perdió (se vuelve a lo de la sala)
        _pendiente = null;
        aviso = _textoSinRespuesta();
        notifyListeners();
      }
      _vigilarInvitado();
      _vigilarSalto(ahora);
      _seguir();
    }
  }

  // ------------------------------------------------------------- invitados

  void _alMensaje(String ev, Map<String, dynamic> d) {
    if (cerrada) return;
    switch (ev) {
      case 'estado':
        _alEstado(d);
      case 'pedir':
        _alPedir(d);
      case 'hola':
        // alguien entro: que reciba ya lo que suena (y lo ultimo del chat)
        if (soyAnfitrion) {
          _envForzado = _ahora() + 150;
          if (chat.isNotEmpty) {
            canal.difundir('chat_historial', {
              'para': d['de'],
              'mensajes': [for (final m in chat.skip(max(0, chat.length - MensajeSala.historial))) m.aJson()],
            });
          }
        }
      case 'chat':
        final m = MensajeSala.desde(d);
        if (m != null && m.de != miId) _sumarChat(m);
      case 'chat_historial':
        if (d['para'] == miId && chat.isEmpty) {
          for (final x in (d['mensajes'] is List ? d['mensajes'] as List : const [])) {
            final m = MensajeSala.desde(x);
            if (m != null) _sumarChat(m);
          }
        }
      case 'ping':
        if (soyAnfitrion && d['a'] == miId) {
          canal.difundir('pong', {'para': d['de'], 't0': d['t0'], 'th': _ahora()});
        }
      case 'pong':
        if (d['para'] == miId) _alPong(d);
      case 'ceder':
        anfitrionId = '${d['a']}';
        final m = canal.presentes[anfitrionId];
        if (m != null) _rangoAnfitrion = MiembroJuntos.desde(anfitrionId!, m).entro;
        _reiniciarReloj();
        if (soyAnfitrion) {
          aviso = 'Te pasaron el mando: ahora pones la música.';
          _heredarSala();
          _mandarEstado();
        }
        notifyListeners();
      case 'reaccion':
        final e = '${d['emoji'] ?? ''}';
        if (e.isNotEmpty && e.runes.length <= 8) {
          _reacciones.add(ReaccionJuntos(e, '${d['nombre'] ?? ''}', false));
        }
    }
  }

  void _alEstado(Map<String, dynamic> d) {
    final de = '${d['de'] ?? ''}';
    final rango = (d['rango'] as num?)?.toInt() ?? 0;
    if (soyAnfitrion && de != miId) {
      // dos anfitriones a la vez (p. ej. tras un corte): se queda el mas antiguo
      final ganaEl = rango < _rangoAnfitrion || (rango == _rangoAnfitrion && de.compareTo(miId) < 0);
      if (!ganaEl) {
        _mandarEstado();
        return;
      }
    }
    if (anfitrionId != de) {
      anfitrionId = de;
      _rangoAnfitrion = rango;
      _reiniciarReloj();
      _medirReloj();
    }
    _esperaAnfitrion?.cancel();
    ultimoEstado = d;
    _recibidoEn = _ahora();
    _alUltimoCambio(d);
    _seguir();
    notifyListeners();
  }

  /// Invitado: el `estado` trae el último cambio pedido (`ult`): si es el mío, ya llegó;
  /// si es de otro, se avisa. Lo que había al entrar no se avisa.
  void _alUltimoCambio(Map<String, dynamic> d) {
    final ult = d['ult'];
    final pend = _pendiente;
    if (ult is Map) {
      final n = '${ult['n'] ?? ''}';
      if (n.isNotEmpty && _ultVistos.add(n)) {
        if (_ultVistos.length > 200) _ultVistos.remove(_ultVistos.first);
        if (pend != null && pend.n == n) {
          _pendiente = null;
        } else if (_estadoVisto && ult['de'] != miId) {
          aviso = textoCambio(ult);
        }
      }
    }
    final p = d['pista'];
    final clave = clavePista(p is Map ? p.cast<String, dynamic>() : null);
    if (_pendiente != null) {
      // la sala ya pasó a otra cosa: lo pedido sobre la anterior ya no cuenta
      if (pend!.accion == 'pista' ? clave == pend.clavePedida : clave != pend.desde) _pendiente = null;
    }
    _estadoVisto = true;
  }

  void _medirReloj() {
    if (soyAnfitrion || anfitrionId == null || cerrada) return;
    canal.difundir('ping', {'de': miId, 'a': anfitrionId, 't0': _ahora()});
  }

  void _alPong(Map<String, dynamic> d) {
    final t0 = (d['t0'] as num?)?.toInt();
    final th = (d['th'] as num?)?.toInt();
    if (t0 == null || th == null) return;
    final t1 = _ahora();
    final ida = t1 - t0;
    if (ida < 0 || ida > 10000) return;
    _medidas.add((ida, th - (t0 + t1) ~/ 2));
    if (_medidas.length > 10) _medidas.removeAt(0);
    // la medida con menos demora es la mas fiable
    final mejor = _medidas.reduce((a, b) => a.$1 <= b.$1 ? a : b);
    _mejorIda = mejor.$1;
    diferenciaReloj = mejor.$2;
  }

  /// Lleva el reproductor local a lo que dice el anfitrion.
  Future<void> _seguir() async {
    final e = ultimoEstado;
    if (e == null || soyAnfitrion || _aplicando || cerrada) return;
    // lo que tocó el usuario espera su respuesta (máx. [esperaPedido]) sin deshacerse
    if (_pendiente?.local == true) return;
    _aplicando = true;
    var actuo = false; // lo que se hace aqui no es del usuario (ver _vigilarInvitado)
    try {
      final pista = e['pista'] is Map ? (e['pista'] as Map).cast<String, dynamic>() : null;
      final sonando = e['sonando'] == true;
      final esperada = posicionEsperada(
        posMs: (e['pos'] as num?)?.toInt() ?? 0,
        sonando: sonando,
        enviadoMs: (e['t'] as num?)?.toInt() ?? _recibidoEn,
        // sin medida del reloj todavia: se asume que el aviso tardo poco
        diferencia: _mejorIda == null ? ((e['t'] as num?)?.toInt() ?? _recibidoEn) - _recibidoEn : diferenciaReloj,
      );
      if (pista == null) {
        if (control.sonando) {
          actuo = true;
          await control.pausar();
        }
        return;
      }
      final clave = clavePista(pista);
      if (clavePista(control.pista) != clave) {
        if (_cargandoClave == clave) return;
        if ('${pista['video_id'] ?? ''}'.isEmpty) {
          aviso = 'Quien pone la música está oyendo un archivo suyo que no está en internet.';
          notifyListeners();
          return;
        }
        _cargandoClave = clave;
        actuo = true;
        await control.cargar(pista, inicio: esperada, pausado: !sonando);
        _cargandoClave = '';
        _ultimoSalto = 0;
        return;
      }
      if (control.cargando) return;
      if (sonando && !control.sonando) {
        actuo = true;
        await control.reanudar();
      } else if (!sonando && control.sonando) {
        actuo = true;
        await control.pausar();
      }
      final desfase = (control.posicion - esperada).inMilliseconds.abs();
      final ahora = _ahora();
      if (desfase > desfaseMaximo.inMilliseconds && ahora - _ultimoSalto > 2000) {
        _ultimoSalto = ahora;
        actuo = true;
        // un poco por delante: el salto tarda en hacerse
        await control.buscar(esperada + (sonando ? const Duration(milliseconds: 150) : Duration.zero));
      }
    } catch (_) {
      _cargandoClave = '';
    } finally {
      _aplicando = false;
      if (actuo) {
        _accionPropiaEn = _ahora();
        _claveLocal = clavePista(control.pista);
        _sonandoLocal = control.sonando;
      }
    }
  }

  // ------------------------------------------------------------- reacciones

  void reaccionar(String emoji) {
    if (cerrada) return;
    canal.difundir('reaccion', {'emoji': emoji, 'nombre': nombre, 'de': miId});
    _reacciones.add(ReaccionJuntos(emoji, nombre, true));
  }

  bool enviarChat(String texto) {
    var t = texto.trim();
    if (cerrada || t.isEmpty) return false;
    if (t.length > MensajeSala.largo) t = t.substring(0, MensajeSala.largo);
    final m = MensajeSala(miId, nombre, t, _ahora());
    canal.difundir('chat', m.aJson());
    _sumarChat(m);
    return true;
  }

  void _sumarChat(MensajeSala m) {
    chat.add(m);
    if (chat.length > MensajeSala.historial * 3) chat.removeRange(0, chat.length - MensajeSala.historial * 3);
    if (!_chat.isClosed) _chat.add(m);
    notifyListeners();
  }

  Future<void> salir() async {
    if (cerrada) return;
    cerrada = true;
    _tic?.cancel();
    _ping?.cancel();
    _esperaAnfitrion?.cancel();
    control.removeListener(_alCambiarReproductor);
    await canal.cerrar();
    if (identical(activa.value, this)) activa.value = null;
    await _reacciones.close();
    await _chat.close();
    notifyListeners();
  }
}
