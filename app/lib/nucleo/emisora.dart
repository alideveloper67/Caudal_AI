import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'coleccion.dart';
import 'juntos.dart';
import 'nube.dart';

/// «Emisora en vivo»: lo que suena en el Caudal de alguien lo oyen, a la vez, quienes entren (como un
/// directo de radio). Cada oyente reproduce la canción en su propia app.
///
/// Reutiliza el mecanismo de «Escuchar juntos» (`juntos.dart`, `supabase/JUNTOS.md`): el mismo
/// [CanalRealtime] (Broadcast + Presence), el mismo evento `estado` del anfitrión, el mismo
/// `ping`/`pong` para el reloj y la misma corrección con [posicionEsperada] y [desfaseMaximo]. La
/// diferencia: aquí el mando NO pasa a nadie (solo el locutor pone la música) y los oyentes no piden
/// cambios. El canal es secreto: solo lo da `emisora_entrar` (supabase/emisoras.sql), que mira quién
/// puede oírla, los bloqueos y las expulsiones.

String _s(Object? v, [String defecto = '']) => v == null ? defecto : '$v';
int _i(Object? v, [int defecto = 0]) => v is num ? v.toInt() : int.tryParse('$v') ?? defecto;
bool _b(Object? v) => v is bool ? v : '$v' == 'true';
DateTime? _f(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
int _ahora() => DateTime.now().millisecondsSinceEpoch;

// ================================================================== modelos

/// Quién puede oír la emisora.
enum AlcanceEmisora {
  amigos('amigos', 'Solo amigos', 'Solo tus amigos la ven y la oyen.'),
  seguidores('seguidores', 'Seguidores y amigos', 'Quien te sigue y tus amigos.'),
  todos('todos', 'Todos', 'Cualquiera en Caudal puede entrar.');

  const AlcanceEmisora(this.clave, this.etiqueta, this.detalle);
  final String clave;
  final String etiqueta;
  final String detalle;

  static AlcanceEmisora de(Object? v) =>
      AlcanceEmisora.values.firstWhere((a) => a.clave == '$v', orElse: () => AlcanceEmisora.amigos);
}

/// Una emisora en el aire, como sale en la lista «En vivo ahora».
@immutable
class EmisoraResumen {
  const EmisoraResumen({required this.id, required this.titulo, this.alcance = AlcanceEmisora.amigos,
      this.usuario = '', this.nombre = '', this.fotoUrl = '', this.pista, this.oyentes = 0, this.empezo,
      this.cercana = false, this.esMia = false});

  final String id;
  final String titulo;
  final AlcanceEmisora alcance;
  final String usuario;
  final String nombre;
  final String fotoUrl;

  /// Lo que suena: {titulo, artista, miniatura, video_id}. Nulo si aún no suena nada.
  final Json? pista;
  final int oyentes;
  final DateTime? empezo;

  /// Es de alguien que sigues o de un amigo.
  final bool cercana;
  final bool esMia;

  String get visible => nombre.trim().isNotEmpty ? nombre.trim() : usuario;
  String get tituloPista => _s(pista?['titulo']);
  String get artistaPista => _s(pista?['artista']);
  String get miniatura => _s(pista?['miniatura']);

  /// Lo que viene de `emisoras_en_vivo` (filas planas) o de `emisora_json` (con `locutor` dentro).
  static EmisoraResumen? desde(Object? v) {
    if (v is! Map) return null;
    final id = _s(v['id']);
    if (id.isEmpty) return null;
    final loc = v['locutor'] is Map ? v['locutor'] as Map : v;
    final p = v['pista'];
    return EmisoraResumen(
      id: id,
      titulo: _s(v['titulo'], 'Emisora'),
      alcance: AlcanceEmisora.de(v['alcance']),
      usuario: _s(loc['usuario']),
      nombre: _s(loc['nombre']),
      fotoUrl: _s(loc['foto_url']),
      pista: p is Map && _s(p['titulo']).isNotEmpty ? p.cast<String, dynamic>() : null,
      oyentes: _i(v['oyentes']).clamp(0, 1 << 30),
      empezo: _f(v['empezo']),
      cercana: _b(v['cercana']),
      esMia: _b(v['es_mia']),
    );
  }

  static List<EmisoraResumen> lista(Object? v) =>
      v is List ? [for (final x in v) desde(x)].whereType<EmisoraResumen>().toList() : const [];
}

/// Respuesta de `emisora_entrar`.
@immutable
class EntradaEmisora {
  const EntradaEmisora({required this.estado, this.emisora, this.canal = '', this.clave = '',
      this.claveLocutor = '', this.miNombre = '', this.soyLocutor = false, this.silenciado = false,
      this.puedoCerrar = false});

  final String estado;
  final EmisoraResumen? emisora;
  final String canal;
  final String clave;
  final String claveLocutor;
  final String miNombre;
  final bool soyLocutor;
  final bool silenciado;
  final bool puedoCerrar;

  bool get ok => estado == 'ok' && emisora != null && canal.isNotEmpty && clave.isNotEmpty;

  static EntradaEmisora desde(Object? v) {
    if (v is! Map) return const EntradaEmisora(estado: 'no_disponible');
    return EntradaEmisora(
      estado: _s(v['estado'], 'no_disponible'),
      emisora: EmisoraResumen.desde(v['emisora']),
      canal: _s(v['canal']),
      clave: _s(v['clave']),
      claveLocutor: _s(v['clave_locutor']),
      miNombre: _s(v['mi_nombre'], 'Oyente'),
      soyLocutor: _b(v['soy_locutor']),
      silenciado: _b(v['silenciado']),
      puedoCerrar: _b(v['puedo_cerrar']),
    );
  }
}

/// Respuesta de `emisora_iniciar`.
@immutable
class InicioEmisora {
  const InicioEmisora(this.estado, {this.id = '', this.alcance = AlcanceEmisora.amigos, this.ajustado = false});
  final String estado;
  final String id;
  final AlcanceEmisora alcance;

  /// Se pidió más alcance del que se puede (un menor solo emite para amigos).
  final bool ajustado;

  static InicioEmisora desde(Object? v) {
    if (v is! Map) return const InicioEmisora('error');
    return InicioEmisora(_s(v['estado'], 'error'),
        id: _s(v['emisora_id']), alcance: AlcanceEmisora.de(v['alcance']), ajustado: _b(v['ajustado']));
  }
}

/// Alguien que escucha, visto por el locutor (`emisora_oyentes`).
@immutable
class OyenteEmisora {
  const OyenteEmisora({required this.clave, required this.nombre, this.usuario = '', this.fotoUrl = '',
      this.silenciado = false, this.entro});
  final String clave;
  final String nombre;

  /// Vacío si su perfil no se puede ver (sale como «Oyente XXXX»).
  final String usuario;
  final String fotoUrl;
  final bool silenciado;
  final DateTime? entro;

  bool get anonimo => usuario.isEmpty;

  static List<OyenteEmisora> lista(Object? v) => v is List
      ? [
          for (final x in v)
            if (x is Map && _s(x['clave']).isNotEmpty)
              OyenteEmisora(clave: _s(x['clave']), nombre: _s(x['nombre'], 'Oyente'), usuario: _s(x['usuario']),
                  fotoUrl: _s(x['foto_url']), silenciado: _b(x['silenciado']), entro: _f(x['entro'])),
        ]
      : const [];
}

/// Respuesta del latido de un oyente.
@immutable
class LatidoOyente {
  const LatidoOyente({required this.viva, this.motivo = '', this.expulsado = false, this.silenciado = false,
      this.silenciados = const {}});
  final bool viva;
  final String motivo;
  final bool expulsado;
  final bool silenciado;
  final Set<String> silenciados;

  static LatidoOyente desde(Object? v) {
    if (v is! Map) return const LatidoOyente(viva: true); // respuesta rara: no se echa a nadie
    return LatidoOyente(
      viva: _b(v['viva']),
      motivo: _s(v['motivo']),
      expulsado: _b(v['expulsado']),
      silenciado: _b(v['silenciado']),
      silenciados: {for (final x in (v['silenciados'] is List ? v['silenciados'] as List : const [])) '$x'},
    );
  }
}

/// Lo que se le dice a la persona según lo que respondió el servidor (nulo = todo bien).
String? textoEstadoEmisora(String estado) => switch (estado) {
      'ok' => null,
      'sin_sesion' => 'Entra con tu cuenta para usar las emisoras.',
      'titulo_largo' => 'El título puede tener hasta 60 letras.',
      'alcance_no_valido' => 'Elige quién puede oír tu emisora.',
      'moderada' => 'Un moderador cerró tu emisora hace poco. Podrás volver a ponerte en vivo en media hora.',
      'limite' => 'Ya empezaste muchas emisoras en la última hora. Prueba un poco más tarde.',
      'no_disponible' => 'Esta emisora no está disponible para ti.',
      'expulsado' => 'Quien hace esta emisora te sacó de ella.',
      'terminada' => 'Esta emisora ya terminó.',
      _ => 'No se pudo abrir la emisora. Revisa tu conexión a internet.',
    };

/// Por qué terminó una emisora, en palabras.
String textoFinEmisora(String motivo, {bool soyLocutor = false}) => switch (motivo) {
      'locutor' => soyLocutor ? 'Terminaste tu emisora.' : 'La emisora terminó.',
      'moderacion' => soyLocutor
          ? 'Un moderador de Caudal cerró tu emisora.'
          : 'Un moderador de Caudal cerró esta emisora.',
      'inactividad' => soyLocutor
          ? 'Tu emisora se cortó: estuvo un rato sin conexión.'
          : 'Se perdió la señal de la emisora y terminó.',
      'expulsado' => 'Quien hace esta emisora te sacó de ella.',
      'nueva' => soyLocutor ? 'Empezaste otra emisora.' : 'La emisora terminó.',
      'no_disponible' => 'Esta emisora ya no está disponible para ti.',
      _ => 'La emisora terminó.',
    };

// ================================================================== servidor

/// Lo que la emisora necesita del servidor (así se prueba sin red).
abstract class ServidorEmisoras {
  Future<InicioEmisora> iniciar(String titulo, AlcanceEmisora alcance);
  Future<EntradaEmisora> entrar(String id);
  Future<bool> latido(String id, Json? pista, int oyentes);
  Future<LatidoOyente> latidoOyente(String id);
  Future<void> terminar(String id);
  Future<void> salir(String id);
  Future<(String, AlcanceEmisora, bool)> ajustar(String id, {String? titulo, AlcanceEmisora? alcance});
  Future<List<OyenteEmisora>> oyentes(String id);
  Future<String> moderar(String id, String clave, String accion);
  Future<List<EmisoraResumen>> enVivo({int limite = 30});
  Future<EmisoraResumen?> de(String usuario);
  Future<String> cerrarModeracion(String id, String motivo);
}

/// Las funciones de supabase/emisoras.sql.
class EmisorasApi implements ServidorEmisoras {
  EmisorasApi(this.sesion);
  final Sesion sesion;

  @override
  Future<InicioEmisora> iniciar(String titulo, AlcanceEmisora alcance) async =>
      InicioEmisora.desde(await sesion.rpc('emisora_iniciar', {'p_titulo': titulo.trim(), 'p_alcance': alcance.clave}));

  @override
  Future<EntradaEmisora> entrar(String id) async =>
      EntradaEmisora.desde(await sesion.rpc('emisora_entrar', {'p_id': id}));

  @override
  Future<bool> latido(String id, Json? pista, int oyentes) async {
    final r = await sesion.rpc('emisora_latido', {
      'p_id': id,
      'p_pista': pista == null ? null : pistaParaCompartir(pista),
      'p_oyentes': oyentes,
    });
    return r is Map ? r['viva'] == true : true;
  }

  @override
  Future<LatidoOyente> latidoOyente(String id) async =>
      LatidoOyente.desde(await sesion.rpc('emisora_oyente_latido', {'p_id': id}));

  @override
  Future<void> terminar(String id) => sesion.rpc('emisora_terminar', {'p_id': id});

  @override
  Future<void> salir(String id) => sesion.rpc('emisora_salir', {'p_id': id});

  @override
  Future<(String, AlcanceEmisora, bool)> ajustar(String id, {String? titulo, AlcanceEmisora? alcance}) async {
    final r = await sesion.rpc('emisora_ajustar', {'p_id': id, 'p_titulo': titulo, 'p_alcance': alcance?.clave});
    final m = r is Map ? r : const {};
    return (_s(m['estado'], 'error'), AlcanceEmisora.de(m['alcance']), _b(m['ajustado']));
  }

  @override
  Future<List<OyenteEmisora>> oyentes(String id) async =>
      OyenteEmisora.lista(await sesion.rpc('emisora_oyentes', {'p_id': id}));

  @override
  Future<String> moderar(String id, String clave, String accion) async {
    final r = await sesion.rpc('emisora_moderar_oyente', {'p_id': id, 'p_clave': clave, 'p_accion': accion});
    return r is Map ? _s(r['estado'], 'error') : 'error';
  }

  @override
  Future<List<EmisoraResumen>> enVivo({int limite = 30}) async =>
      EmisoraResumen.lista(await sesion.rpc('emisoras_en_vivo', {'p_limite': limite}));

  @override
  Future<EmisoraResumen?> de(String usuario) async {
    final r = await sesion.rpc('emisora_de', {'p_usuario': usuario.trim().replaceFirst(RegExp(r'^@+'), '')});
    if (r is! Map) return null;
    return EmisoraResumen.desde({...r, 'usuario': usuario});
  }

  @override
  Future<String> cerrarModeracion(String id, String motivo) async {
    final r = await sesion.rpc('emisora_cerrar_moderacion', {'p_id': id, 'p_motivo': motivo});
    return r is Map ? _s(r['estado'], 'error') : 'error';
  }
}

// ================================================================== chat

/// Un mensaje del chat en vivo. No se guarda: el locutor pasa los últimos a quien entra.
@immutable
class MensajeEmisora {
  const MensajeEmisora(this.clave, this.nombre, this.texto, this.t, {this.locutor = false});
  final String clave;
  final String nombre;
  final String texto;
  final int t;
  final bool locutor;

  static const largo = 200;
  static const historial = 30;

  Map<String, dynamic> aJson() => {'clave': clave, 'nombre': nombre, 'texto': texto, 't': t};

  static MensajeEmisora? desde(Object? d, {String claveLocutor = ''}) {
    if (d is! Map) return null;
    final clave = _s(d['clave']);
    var texto = _s(d['texto']).trim().replaceAll(RegExp(r'\n{3,}'), '\n\n');
    if (clave.isEmpty || texto.isEmpty) return null;
    if (texto.length > largo) texto = texto.substring(0, largo);
    var nombre = _s(d['nombre'], 'Oyente').trim();
    if (nombre.isEmpty) nombre = 'Oyente';
    if (nombre.length > 40) nombre = nombre.substring(0, 40);
    return MensajeEmisora(clave, nombre, texto, d['t'] is num ? (d['t'] as num).toInt() : _ahora(),
        locutor: claveLocutor.isNotEmpty && clave == claveLocutor);
  }
}

/// Ritmo máximo por persona: [minimo] entre dos y como mucho [maximo] dentro de [ventana].
/// Lo aplica quien escribe (no deja mandar) y quien recibe (descarta lo que se pasa).
class LimiteRitmo {
  LimiteRitmo({required this.minimo, required this.maximo, required this.ventana});
  final Duration minimo;
  final int maximo;
  final Duration ventana;
  final _veces = <String, List<int>>{};

  /// Chat: uno cada 1,2 s y hasta 8 cada 20 s.
  factory LimiteRitmo.chat() =>
      LimiteRitmo(minimo: const Duration(milliseconds: 1200), maximo: 8, ventana: const Duration(seconds: 20));

  /// Reacciones: hasta 6 cada 3 s.
  factory LimiteRitmo.reacciones() =>
      LimiteRitmo(minimo: const Duration(milliseconds: 150), maximo: 6, ventana: const Duration(seconds: 3));

  bool admitir(String quien, int ahora) {
    final l = _veces.putIfAbsent(quien, () => []);
    l.removeWhere((t) => ahora - t > ventana.inMilliseconds);
    if (l.isNotEmpty && ahora - l.last < minimo.inMilliseconds) return false;
    if (l.length >= maximo) return false;
    l.add(ahora);
    if (_veces.length > 600) _veces.remove(_veces.keys.first);
    return true;
  }
}

// ================================================================== la emisora abierta

/// Una reacción flotante.
@immutable
class ReaccionEmisora {
  const ReaccionEmisora(this.emoji, this.nombre, this.deMi);
  final String emoji;
  final String nombre;
  final bool deMi;
}

const emojisEmisora = ['❤️', '🔥', '🙌', '😍', '🎶', '👏', '😂', '🕺'];

/// Cada cuánto manda el locutor su latido al servidor y cada cuánto lo manda un oyente.
const latidoLocutor = Duration(seconds: 25);
const latidoOyente = Duration(seconds: 30);

/// Sin ver al locutor en la emisora este tiempo, se avisa «Se cortó la señal».
const esperaSenal = Duration(seconds: 15);

/// Y pasado este (el mismo del servidor), se pregunta si sigue en el aire.
const esperaFin = Duration(seconds: 95);

/// La emisora abierta en este aparato (como locutor o como oyente). Sigue viva aunque se cierre la
/// pantalla, hasta [terminar] / [salir], o hasta que el servidor diga que acabó.
class EmisoraEnVivo extends ChangeNotifier {
  EmisoraEnVivo._(this.servidor, this.control, this.entrada, {this.alcanceInicial})
      : miId = '${entrada.soyLocutor ? 'L' : 'O'}${entrada.clave}',
        silenciado = entrada.silenciado,
        titulo = entrada.emisora?.titulo ?? 'Emisora',
        alcance = alcanceInicial ?? entrada.emisora?.alcance ?? AlcanceEmisora.amigos {
    final tema = 'realtime:emisora-${entrada.canal}';
    void alConexion(bool c) {
      conectado = c;
      if (c) _alReconectar();
      notifyListeners();
    }

    final prueba = canalDePrueba;
    canal = prueba != null
        ? prueba(tema, miId, _alMensaje, _alPresencia, alConexion)
        : CanalRealtime(tema, clavePresencia: miId, alMensaje: _alMensaje, alPresencia: _alPresencia,
            alEstadoConexion: alConexion);
  }

  /// Solo para pruebas: un canal sin red en lugar del de Supabase (misma firma que en Juntos).
  @visibleForTesting
  static CanalRealtime Function(String tema, String clavePresencia,
      void Function(String, Map<String, dynamic>) alMensaje, void Function() alPresencia,
      void Function(bool) alConexion)? canalDePrueba;

  /// La emisora abierta en la app (una a la vez).
  static final ValueNotifier<EmisoraEnVivo?> activa = ValueNotifier(null);

  final ServidorEmisoras servidor;
  final ControlJuntos control;
  final EntradaEmisora entrada;
  final AlcanceEmisora? alcanceInicial;
  final String miId;
  late final CanalRealtime canal;

  String get id => entrada.emisora!.id;
  bool get soyLocutor => entrada.soyLocutor;
  String get miClave => entrada.clave;
  String get miNombre => entrada.miNombre;
  String get claveLocutor => entrada.claveLocutor;
  String get idLocutor => 'L$claveLocutor';
  EmisoraResumen get datos => entrada.emisora!;

  String titulo;
  AlcanceEmisora alcance;
  bool conectado = false;
  bool cerrada = false;

  /// Por qué terminó (ver [textoFinEmisora]); nulo mientras sigue.
  String? motivoFin;
  bool silenciado;
  Set<String> silenciados = {};

  /// Un aviso de un momento para enseñar (la pantalla lo consume).
  String? aviso;

  /// Oyente: sigue al locutor. Si toca su reproductor (otra canción, pausa) deja de seguirlo hasta
  /// que pulse «Volver al directo».
  bool siguiendo = true;

  /// Oyente: hace rato que no se ve al locutor.
  bool senalPerdida = false;

  final List<MensajeEmisora> chat = [];
  final _chat = StreamController<MensajeEmisora>.broadcast();
  final _reacciones = StreamController<ReaccionEmisora>.broadcast();
  Stream<MensajeEmisora> get mensajes => _chat.stream;
  Stream<ReaccionEmisora> get reacciones => _reacciones.stream;
  final _ritmoChat = LimiteRitmo.chat();
  final _ritmoReacciones = LimiteRitmo.reacciones();
  final _miRitmoChat = LimiteRitmo.chat();
  final _miRitmoReacciones = LimiteRitmo.reacciones();

  Timer? _tic;
  Timer? _ping;
  Timer? _latido;
  int _entro = 0;

  // locutor: lo último que mandó (para notar saltos y cambios)
  int _seq = 0;
  String _envClave = '';
  bool _envSonando = false;
  int _envPos = 0;
  int _envEn = 0;
  int _envForzado = 0;

  // oyente
  Map<String, dynamic>? ultimoEstado;
  int _recibidoEn = 0;
  int diferenciaReloj = 0;
  int? _mejorIda;
  final List<(int, int)> _medidas = [];
  bool _aplicando = false;
  String _cargandoClave = '';
  int _ultimoSalto = 0;
  int _accionPropiaEn = 0;
  String _claveLocal = '';
  bool _sonandoLocal = false;
  int _sinLocutorDesde = 0;
  bool _preguntandoFin = false;

  /// Pista que suena en la emisora.
  Json? get pista {
    if (soyLocutor) return control.pista;
    final p = ultimoEstado?['pista'];
    return p is Map ? p.cast<String, dynamic>() : null;
  }

  bool get suena => soyLocutor ? control.sonando : ultimoEstado?['sonando'] == true;

  /// Cuántos escuchan ahora (los presentes en el canal, sin el locutor).
  int get oyentesAhora => canal.presentes.keys.where((k) => !k.startsWith('L')).length;

  bool get locutorPresente => soyLocutor || canal.presentes.containsKey(idLocutor);

  // ----------------------------------------------------------------- abrir

  /// Ponerse en vivo con lo que suena en [control].
  static Future<EmisoraEnVivo> empezar({required ServidorEmisoras servidor, required ControlJuntos control,
      required String titulo, required AlcanceEmisora alcance}) async {
    final ini = await servidor.iniciar(titulo, alcance);
    if (ini.estado != 'ok' || ini.id.isEmpty) throw ErrorJuntos(textoEstadoEmisora(ini.estado) ?? 'No se pudo empezar.');
    final ent = await servidor.entrar(ini.id);
    if (!ent.ok || !ent.soyLocutor) {
      throw ErrorJuntos(textoEstadoEmisora(ent.estado) ?? 'No se pudo empezar la emisora.');
    }
    final e = EmisoraEnVivo._(servidor, control, ent, alcanceInicial: ini.alcance);
    if (ini.ajustado) e.aviso = 'Como eres menor de edad, tu emisora solo la oyen tus amigos.';
    await e._abrir();
    return e;
  }

  /// Entrar a escuchar la emisora [id] (o retomar la mía si soy su locutor).
  static Future<EmisoraEnVivo> sintonizar(String id, {required ServidorEmisoras servidor,
      required ControlJuntos control}) async {
    final ent = await servidor.entrar(id);
    if (!ent.ok) throw ErrorJuntos(textoEstadoEmisora(ent.estado) ?? 'No se pudo abrir la emisora.');
    final e = EmisoraEnVivo._(servidor, control, ent);
    await e._abrir();
    return e;
  }

  Future<void> _abrir() async {
    _entro = _ahora();
    canal.presentarme({'nombre': miNombre, 'clave': miClave, 'rol': soyLocutor ? 'locutor' : 'oyente', 'entro': _entro});
    try {
      await canal.abrir();
    } catch (e) {
      // sin canal no hay emisora: que el servidor sepa que no estoy
      if (!soyLocutor) unawaited(servidor.salir(id).catchError((_) {}));
      rethrow;
    }
    conectado = true;
    control.addListener(_alCambiarReproductor);
    _tic = Timer.periodic(const Duration(milliseconds: 500), (_) => _cadaMedioSegundo());
    if (soyLocutor) {
      _mandarEstado();
      _latido = Timer.periodic(latidoLocutor, (_) => _latirLocutor());
    } else {
      _claveLocal = clavePista(control.pista);
      _sonandoLocal = control.sonando;
      canal.difundir('hola', {'de': miId});
      _ping = Timer.periodic(const Duration(seconds: 4), (_) => _medirReloj());
      _latido = Timer.periodic(latidoOyente, (_) => _latirOyente());
      unawaited(_latirOyente());
    }
    notifyListeners();
  }

  void _alReconectar() {
    if (soyLocutor) {
      _mandarEstado();
    } else {
      canal.difundir('hola', {'de': miId});
    }
  }

  void _alPresencia() {
    if (!soyLocutor) {
      if (locutorPresente) {
        _sinLocutorDesde = 0;
        senalPerdida = false;
      } else if (_sinLocutorDesde == 0) {
        _sinLocutorDesde = _ahora();
      }
    }
    notifyListeners();
  }

  // ----------------------------------------------------------------- locutor

  void _alCambiarReproductor() {
    if (!soyLocutor) {
      _vigilarOyente();
      return;
    }
    if (clavePista(control.pista) != _envClave || control.sonando != _envSonando) {
      _mandarEstado();
      notifyListeners();
    }
  }

  /// El mismo `estado` que manda el anfitrión de «Escuchar juntos».
  void _mandarEstado() {
    if (!soyLocutor || cerrada) return;
    final p = control.pista;
    final ahora = _ahora();
    _envClave = clavePista(p);
    _envSonando = control.sonando;
    _envPos = control.posicion.inMilliseconds;
    _envEn = ahora;
    canal.difundir('estado', {
      'de': miId,
      'rango': _entro,
      'seq': ++_seq,
      'pista': p == null ? null : pistaParaCompartir(p),
      'pos': _envPos,
      'sonando': _envSonando,
      't': ahora,
      'todos': false, // nadie más cambia la canción
      'titulo_emisora': titulo,
    });
  }

  Future<void> _latirLocutor() async {
    if (cerrada || !soyLocutor) return;
    try {
      final viva = await servidor.latido(id, control.pista, oyentesAhora);
      if (!viva) {
        // la cerró un moderador o se cortó demasiado tiempo
        final l = await servidor.latidoOyente(id).catchError((_) => const LatidoOyente(viva: false));
        await _finalizar(l.motivo.isEmpty ? 'inactividad' : l.motivo, avisarServidor: false);
      }
    } catch (_) {
      // sin internet un momento: el siguiente latido lo intenta otra vez
    }
  }

  /// Locutor: cambia el título o quién puede oírla.
  Future<String?> ajustar({String? nuevoTitulo, AlcanceEmisora? nuevoAlcance}) async {
    if (!soyLocutor || cerrada) return null;
    try {
      final (estado, a, ajustado) = await servidor.ajustar(id, titulo: nuevoTitulo, alcance: nuevoAlcance);
      if (estado != 'ok') return textoEstadoEmisora(estado);
      if (nuevoTitulo != null && nuevoTitulo.trim().isNotEmpty) titulo = nuevoTitulo.trim();
      alcance = a;
      _mandarEstado();
      notifyListeners();
      return ajustado ? 'Como eres menor de edad, tu emisora solo la oyen tus amigos.' : null;
    } on ErrorNube catch (e) {
      return e.mensaje;
    } catch (_) {
      return 'No se pudo guardar. Revisa tu conexión.';
    }
  }

  /// Locutor: quién escucha (con nombres solo de quien se puede ver).
  Future<List<OyenteEmisora>> oyentes() => soyLocutor ? servidor.oyentes(id) : Future.value(const []);

  /// Locutor: 'silenciar', 'quitar_silencio' o 'expulsar'. Devuelve un texto si no se pudo.
  Future<String?> moderar(String clave, String accion) async {
    if (!soyLocutor || cerrada) return null;
    try {
      final r = await servidor.moderar(id, clave, accion);
      if (r != 'ok') return 'Esa persona ya no está en tu emisora.';
      if (accion == 'quitar_silencio') {
        silenciados.remove(clave);
      } else {
        silenciados.add(clave);
      }
      if (accion != 'quitar_silencio') chat.removeWhere((m) => m.clave == clave);
      // que todos pregunten al servidor ya (no se fían del aviso: lo confirma la base)
      canal.difundir('moderar', {'de': miId, if (accion == 'expulsar') 'expulsar': clave});
      notifyListeners();
      return null;
    } on ErrorNube catch (e) {
      return e.mensaje;
    } catch (_) {
      return 'No se pudo. Revisa tu conexión.';
    }
  }

  /// Locutor: termina la emisora para todos.
  Future<void> terminar() async {
    if (cerrada) return;
    if (!soyLocutor) return salir();
    canal.difundir('fin', {'de': miId});
    await _finalizar('locutor');
  }

  // ----------------------------------------------------------------- oyente

  /// Oyente: deja la emisora.
  Future<void> salir() => _finalizar('salio');

  /// Oyente: vuelve a seguir lo que suena en la emisora tras haber tocado su reproductor.
  void volverAlDirecto() {
    if (soyLocutor || siguiendo) return;
    siguiendo = true;
    _ultimoSalto = 0;
    notifyListeners();
    unawaited(_seguir());
  }

  Future<void> _latirOyente() async {
    if (cerrada || soyLocutor) return;
    try {
      final l = await servidor.latidoOyente(id);
      if (cerrada) return;
      if (!l.viva) {
        await _finalizar(l.expulsado ? 'expulsado' : (l.motivo.isEmpty ? 'inactividad' : l.motivo),
            avisarServidor: !l.expulsado);
        return;
      }
      if (l.silenciado != silenciado) {
        silenciado = l.silenciado;
        aviso = silenciado ? 'Quien hace la emisora te silenció en el chat.' : 'Ya puedes volver a escribir en el chat.';
      }
      silenciados = l.silenciados;
      chat.removeWhere((m) => silenciados.contains(m.clave));
      notifyListeners();
    } catch (_) {}
  }

  void _cadaMedioSegundo() {
    if (cerrada) return;
    final ahora = _ahora();
    if (soyLocutor) {
      final esperada = _envSonando ? _envPos + (ahora - _envEn) : _envPos;
      final salto = (control.posicion.inMilliseconds - esperada).abs() > desfaseMaximo.inMilliseconds;
      if ((salto && !control.cargando) || ahora - _envEn > 2500 || (_envForzado > 0 && ahora > _envForzado)) {
        _envForzado = 0;
        _mandarEstado();
      }
      return;
    }
    // el locutor no está: primero «se cortó la señal», luego se pregunta si sigue en el aire
    if (!locutorPresente && _sinLocutorDesde > 0) {
      if (!senalPerdida && ahora - _sinLocutorDesde > esperaSenal.inMilliseconds) {
        senalPerdida = true;
        notifyListeners();
      }
      if (ahora - _sinLocutorDesde > esperaFin.inMilliseconds && !_preguntandoFin) {
        _preguntandoFin = true;
        _latirOyente().whenComplete(() {
          _preguntandoFin = false;
          _sinLocutorDesde = _ahora() - esperaSenal.inMilliseconds; // vuelve a esperar antes de preguntar
        });
      }
    }
    _vigilarOyente();
    unawaited(_seguir());
  }

  void _alMensaje(String ev, Map<String, dynamic> d) {
    if (cerrada) return;
    switch (ev) {
      case 'estado':
        if (soyLocutor || d['de'] != idLocutor) return;
        ultimoEstado = d;
        _recibidoEn = _ahora();
        final t = '${d['titulo_emisora'] ?? ''}'.trim();
        if (t.isNotEmpty && t.length <= 60) titulo = t;
        unawaited(_seguir());
        notifyListeners();
      case 'hola':
        if (soyLocutor) {
          _envForzado = _ahora() + 150;
          if (chat.isNotEmpty) {
            canal.difundir('chat_historial', {
              'para': d['de'],
              'mensajes': [for (final m in chat.skip(max(0, chat.length - MensajeEmisora.historial))) m.aJson()],
            });
          }
        }
      case 'ping':
        if (soyLocutor && d['a'] == miId) canal.difundir('pong', {'para': d['de'], 't0': d['t0'], 'th': _ahora()});
      case 'pong':
        if (d['para'] == miId) _alPong(d);
      case 'chat':
        final m = MensajeEmisora.desde(d, claveLocutor: claveLocutor);
        if (m == null || m.clave == miClave || silenciados.contains(m.clave)) return;
        if (!_ritmoChat.admitir(m.clave, _ahora())) return;
        _sumarChat(m);
      case 'chat_historial':
        if (d['para'] == miId && chat.isEmpty) {
          for (final x in (d['mensajes'] is List ? d['mensajes'] as List : const [])) {
            final m = MensajeEmisora.desde(x, claveLocutor: claveLocutor);
            if (m != null && !silenciados.contains(m.clave)) _sumarChat(m);
          }
        }
      case 'reaccion':
        final e = '${d['emoji'] ?? ''}';
        final quien = '${d['clave'] ?? ''}';
        if (e.isEmpty || e.runes.length > 8 || quien.isEmpty || silenciados.contains(quien)) return;
        if (!_ritmoReacciones.admitir(quien, _ahora())) return;
        _reacciones.add(ReaccionEmisora(e, '${d['nombre'] ?? ''}', false));
      case 'moderar':
        // el servidor confirma (un aviso así lo podría mandar cualquiera)
        if (!soyLocutor) unawaited(_latirOyente());
      case 'fin':
        if (!soyLocutor) unawaited(_latirOyente());
    }
  }

  void _medirReloj() {
    if (soyLocutor || cerrada || !locutorPresente) return;
    canal.difundir('ping', {'de': miId, 'a': idLocutor, 't0': _ahora()});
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
    final mejor = _medidas.reduce((a, b) => a.$1 <= b.$1 ? a : b);
    _mejorIda = mejor.$1;
    diferenciaReloj = mejor.$2;
  }

  /// Oyente: si toca su reproductor (otra canción, pausa) deja de seguir la emisora: aquí nadie más
  /// que el locutor cambia la música, así que no se le pide nada a nadie.
  void _vigilarOyente() {
    if (soyLocutor || cerrada) return;
    final clave = clavePista(control.pista);
    final sonando = control.sonando;
    final claveAntes = _claveLocal;
    final sonabaAntes = _sonandoLocal;
    _claveLocal = clave;
    _sonandoLocal = sonando;
    final e = ultimoEstado;
    if (e == null || !siguiendo || _aplicando || _cargandoClave.isNotEmpty || control.cargando) return;
    if (_ahora() - _accionPropiaEn < 1500) return;
    final claveSala = clavePista(pista);
    final cambioCancion = clave != claveAntes && clave.isNotEmpty && clave != claveSala;
    final pauso = clave == claveSala && clave == claveAntes && sonabaAntes && !sonando && e['sonando'] == true;
    if (cambioCancion || pauso) {
      siguiendo = false;
      aviso = 'Dejaste de seguir la emisora. Toca «Volver al directo» cuando quieras.';
      notifyListeners();
    }
  }

  /// Lleva el reproductor a lo que suena en la emisora (lo mismo que hace un invitado de Juntos).
  Future<void> _seguir() async {
    final e = ultimoEstado;
    if (e == null || soyLocutor || _aplicando || cerrada || !siguiendo) return;
    _aplicando = true;
    var actuo = false;
    try {
      final p = e['pista'] is Map ? (e['pista'] as Map).cast<String, dynamic>() : null;
      final sonando = e['sonando'] == true;
      final esperada = posicionEsperada(
        posMs: (e['pos'] as num?)?.toInt() ?? 0,
        sonando: sonando,
        enviadoMs: (e['t'] as num?)?.toInt() ?? _recibidoEn,
        diferencia: _mejorIda == null ? ((e['t'] as num?)?.toInt() ?? _recibidoEn) - _recibidoEn : diferenciaReloj,
      );
      if (p == null) {
        if (control.sonando) {
          actuo = true;
          await control.pausar();
        }
        return;
      }
      final clave = clavePista(p);
      if (clavePista(control.pista) != clave) {
        if (_cargandoClave == clave) return;
        if ('${p['video_id'] ?? ''}'.isEmpty) {
          if (_cargandoClave != 'archivo:$clave') {
            _cargandoClave = '';
            aviso = 'El locutor está oyendo un archivo suyo que no está en internet: esta no la puedes oír.';
            notifyListeners();
          }
          if (control.sonando) {
            actuo = true;
            await control.pausar();
          }
          return;
        }
        _cargandoClave = clave;
        actuo = true;
        await control.cargar(p, inicio: esperada, pausado: !sonando);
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

  // ----------------------------------------------------------------- chat y reacciones

  /// Manda un mensaje. Devuelve un texto si no se pudo (silenciado, muy largo, muy seguido).
  String? enviarChat(String texto) {
    final t = texto.trim();
    if (cerrada || t.isEmpty) return null;
    if (silenciado) return 'Quien hace la emisora te silenció: no puedes escribir en este chat.';
    if (t.length > MensajeEmisora.largo) return 'El mensaje puede tener hasta ${MensajeEmisora.largo} letras.';
    if (!_miRitmoChat.admitir(miClave, _ahora())) return 'Vas muy rápido. Espera un momento antes de escribir otra vez.';
    final m = MensajeEmisora(miClave, miNombre, t, _ahora(), locutor: soyLocutor);
    canal.difundir('chat', m.aJson());
    _sumarChat(m);
    return null;
  }

  void reaccionar(String emoji) {
    if (cerrada || silenciado) return;
    if (!_miRitmoReacciones.admitir(miClave, _ahora())) return;
    canal.difundir('reaccion', {'emoji': emoji, 'nombre': miNombre, 'clave': miClave});
    _reacciones.add(ReaccionEmisora(emoji, miNombre, true));
  }

  void _sumarChat(MensajeEmisora m) {
    chat.add(m);
    if (chat.length > MensajeEmisora.historial * 4) chat.removeRange(0, chat.length - MensajeEmisora.historial * 4);
    if (!_chat.isClosed) _chat.add(m);
    notifyListeners();
  }

  // ----------------------------------------------------------------- cierre

  Future<void> _finalizar(String motivo, {bool avisarServidor = true}) async {
    if (cerrada) return;
    cerrada = true;
    motivoFin = motivo;
    _tic?.cancel();
    _ping?.cancel();
    _latido?.cancel();
    control.removeListener(_alCambiarReproductor);
    if (avisarServidor) {
      try {
        if (soyLocutor) {
          await servidor.terminar(id);
        } else {
          await servidor.salir(id);
        }
      } catch (_) {}
    }
    await canal.cerrar();
    if (identical(activa.value, this)) activa.value = null;
    notifyListeners();
    await _chat.close();
    await _reacciones.close();
  }

  /// Texto de por qué terminó (nulo si sigue).
  String? get textoFin => motivoFin == null || motivoFin == 'salio' ? null : textoFinEmisora(motivoFin!, soyLocutor: soyLocutor);
}
