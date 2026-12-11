// «Momento Caudal» (supabase/momento_caudal.sql): como BeReal, pero musical. Una vez al día, a una hora
// sorpresa entre las 10:00 y las 22:00 de Lima (la decide el servidor y no la dice antes), todos reciben
// «¡Es el Momento Caudal! Comparte lo que suena en 2 minutos». Compartir = la canción que suena (o una
// elegida) + un texto corto. Después de los 2 minutos sale «tarde». Los de tus amigos y de quien sigues se
// ven solo después de publicar el tuyo, con me gusta y racha de días. Caducan a las 24 h.
//
// Aquí está lo que no dibuja: modelos tolerantes (un campo raro no rompe nada), la cuenta atrás con la hora
// del servidor (un reloj del teléfono adelantado o atrasado no cambia nada) y la API.

import 'nube.dart';
import 'social.dart' show CancionFav;

String _s(Object? v, [String defecto = '']) => v == null ? defecto : '$v';
int _i(Object? v, [int defecto = 0]) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? defecto;
bool _b(Object? v) => v is bool ? v : '$v' == 'true';
DateTime? _f(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
DateTime? _ms(Object? v) {
  final n = _i(v, -1);
  return n <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(n);
}

Map<String, dynamic>? _mapa(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

/// Las reglas (las mismas que el servidor).
class ReglasMomento {
  ReglasMomento._();

  /// Tiempo para llegar «a tiempo».
  static const ventana = Duration(minutes: 2);
  static const maxTexto = 80;

  /// Texto limpio: sin espacios de más y cortado a 80.
  static String limpiarTexto(String t) {
    final x = t.trim().replaceAll(RegExp(r'\s+'), ' ');
    return x.length > maxTexto ? x.substring(0, maxTexto) : x;
  }

  /// «1:59», «0:05».
  static String cuentaAtras(Duration d) {
    final s = d.isNegative ? 0 : (d.inMilliseconds / 1000).ceil();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// «3 min tarde», «2 h tarde», «1 h 5 min tarde».
  static String tarde(int segundos) {
    final m = (segundos / 60).floor();
    if (m < 60) return '${m < 1 ? 1 : m} min tarde';
    final h = m ~/ 60, r = m % 60;
    return r == 0 ? '$h h tarde' : '$h h $r min tarde';
  }

  /// «🔥 5 días seguidos» / «🔥 1 día».
  static String racha(int n) => n == 1 ? '🔥 1 día' : '🔥 $n días seguidos';
}

class PersonaMomento {
  const PersonaMomento({required this.usuario, required this.nombre, this.fotoUrl = ''});
  final String usuario;
  final String nombre;
  final String fotoUrl;

  static PersonaMomento? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    final u = _s(m['usuario']);
    final n = _s(m['nombre']);
    return PersonaMomento(usuario: u, nombre: n.isEmpty ? u : n, fotoUrl: _s(m['foto_url']));
  }

  static List<PersonaMomento> lista(Object? v) =>
      [for (final x in (v is List ? v : const [])) ?PersonaMomento.desde(x)];
}

/// Un Momento publicado.
class Momento {
  const Momento({
    required this.id,
    required this.cancion,
    required this.persona,
    this.texto = '',
    this.tarde = false,
    this.retrasoS = 0,
    this.creado,
    this.vence,
    this.esMio = false,
    this.racha = 0,
    this.meGusta = false,
    this.totalLikes = 0,
    this.personas = const [],
  });

  final int id;
  final CancionFav cancion;
  final PersonaMomento persona;
  final String texto;
  final bool tarde;
  final int retrasoS;
  final DateTime? creado;
  final DateTime? vence;
  final bool esMio;
  final int racha;
  final bool meGusta;
  final int totalLikes;

  /// Quién le dio me gusta (solo llega en el mío).
  final List<PersonaMomento> personas;

  static Momento? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    final id = _i(m['id']);
    final c = CancionFav.desde(m['cancion']);
    if (id <= 0 || c == null) return null;
    return Momento(
      id: id,
      cancion: c,
      persona: PersonaMomento.desde(m) ?? const PersonaMomento(usuario: '', nombre: ''),
      texto: _s(m['texto']),
      tarde: _b(m['tarde']),
      retrasoS: _i(m['retraso_s']),
      creado: _f(m['creado']),
      vence: _f(m['vence']),
      esMio: _b(m['es_mio']),
      racha: _i(m['racha']),
      meGusta: _b(m['me_gusta']),
      totalLikes: _i(m['total_likes']),
      personas: PersonaMomento.lista(m['personas']),
    );
  }

  static List<Momento> lista(Object? v) => [for (final x in (v is List ? v : const [])) ?Momento.desde(x)];

  /// Con el me gusta cambiado al momento (sin esperar al servidor).
  Momento conMeGusta(bool si) => Momento(
        id: id, cancion: cancion, persona: persona, texto: texto, tarde: tarde, retrasoS: retrasoS, creado: creado,
        vence: vence, esMio: esMio, racha: racha, meGusta: si,
        totalLikes: (totalLikes + (si == meGusta ? 0 : (si ? 1 : -1))).clamp(0, 1 << 30), personas: personas,
      );
}

/// Cómo está el Momento ahora (momento_estado). Antes de que empiece no trae la hora.
class EstadoMomento {
  const EstadoMomento({
    this.activo = false,
    this.dia = '',
    this.empezo,
    this.aTiempoHasta,
    this.desfase = Duration.zero,
    this.mio,
    this.racha = 0,
    this.mejor = 0,
  });

  final bool activo;
  final String dia;
  final DateTime? empezo;
  final DateTime? aTiempoHasta;

  /// Hora del servidor − hora del teléfono al recibirlo (para que la cuenta atrás sea la de verdad).
  final Duration desfase;
  final Momento? mio;
  final int racha;
  final int mejor;

  static EstadoMomento? desde(Object? v, {DateTime? recibido}) {
    final m = _mapa(v);
    if (m == null) return null;
    final ahora = _ms(m['ahora']);
    final local = recibido ?? DateTime.now();
    return EstadoMomento(
      activo: _b(m['activo']),
      dia: _s(m['dia']),
      empezo: _ms(m['empezo']),
      aTiempoHasta: _ms(m['a_tiempo_hasta']),
      desfase: ahora == null ? Duration.zero : ahora.difference(local),
      mio: Momento.desde(m['mio']),
      racha: _i(m['racha']),
      mejor: _i(m['mejor']),
    );
  }

  /// La hora del servidor según el reloj del teléfono.
  DateTime ahoraServidor([DateTime? local]) => (local ?? DateTime.now()).add(desfase);

  /// Cuánto queda para llegar a tiempo (cero si ya pasó o no está activo).
  Duration restante([DateTime? local]) {
    final h = aTiempoHasta;
    if (!activo || h == null) return Duration.zero;
    final r = h.difference(ahoraServidor(local));
    return r.isNegative ? Duration.zero : r;
  }

  bool aTiempo([DateTime? local]) => restante(local) > Duration.zero;

  /// Ya publiqué el de hoy.
  bool get publicado => mio != null;

  /// ¿Toca enseñar la tarjeta en Inicio? Mientras está activo (hasta el final del día).
  bool get mostrarTarjeta => activo;

  EstadoMomento conMio(Momento m) => EstadoMomento(
      activo: activo, dia: dia, empezo: empezo, aTiempoHasta: aTiempoHasta, desfase: desfase, mio: m,
      racha: m.racha > 0 ? m.racha : racha, mejor: m.racha > mejor ? m.racha : mejor);
}

/// Los Momentos de hoy (momento_feed).
class FeedMomentos {
  const FeedMomentos({
    this.bloqueado = true,
    this.cuantos = 0,
    this.quienes = const [],
    this.momentos = const [],
    this.mio,
  });

  /// Aún no publiqué el mío: solo se ve cuántos hay y quiénes.
  final bool bloqueado;
  final int cuantos;
  final List<PersonaMomento> quienes;
  final List<Momento> momentos;
  final Momento? mio;

  static FeedMomentos? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return FeedMomentos(
      bloqueado: m['bloqueado'] == null ? true : _b(m['bloqueado']),
      cuantos: _i(m['cuantos']),
      quienes: PersonaMomento.lista(m['quienes']),
      momentos: Momento.lista(m['momentos']),
      mio: Momento.desde(m['mio']),
    );
  }

  FeedMomentos cambiar(Momento nuevo) => FeedMomentos(
      bloqueado: bloqueado, cuantos: cuantos, quienes: quienes, mio: mio,
      momentos: [for (final x in momentos) x.id == nuevo.id ? nuevo : x]);
}

class RachaMomento {
  const RachaMomento({this.racha = 0, this.mejor = 0, this.hoy = false});
  final int racha;
  final int mejor;
  final bool hoy;

  static RachaMomento? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return RachaMomento(racha: _i(m['racha']), mejor: _i(m['mejor']), hoy: _b(m['hoy']));
  }
}

/// Llama a las funciones de supabase/momento_caudal.sql. Si el servidor aún no tiene el archivo, las
/// lecturas devuelven null y la app sigue como siempre.
class MomentoApi {
  MomentoApi(this._llamar);
  factory MomentoApi.de(Sesion sesion) => MomentoApi(sesion.rpc);

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  Future<dynamic> _leer(String nombre, [Map<String, dynamic> p = const {}]) async {
    try {
      return await _llamar(nombre, p);
    } on SinConexion {
      rethrow;
    } on ErrorNube {
      return null;
    }
  }

  Future<EstadoMomento?> estado() async => EstadoMomento.desde(await _leer('momento_estado'));

  Future<FeedMomentos?> feed() async => FeedMomentos.desde(await _leer('momento_feed'));

  Future<Momento?> publicar(CancionFav cancion, {String texto = ''}) async => Momento.desde(
      await _llamar('momento_publicar', {'p_cancion': cancion.toJson(), 'p_texto': ReglasMomento.limpiarTexto(texto)}));

  Future<Momento?> meGusta(int id, bool si) async => Momento.desde(await _llamar('momento_me_gusta', {'p_id': id, 'p_si': si}));

  Future<bool> borrar() async => await _llamar('momento_borrar', const {}) == true;

  /// La racha de alguien (null si no se puede ver o el servidor no la tiene). Nunca lanza.
  Future<RachaMomento?> rachaDe(String usuario) async {
    try {
      return RachaMomento.desde(await _llamar('momento_racha_de', {'p_usuario': usuario.trim().replaceFirst('@', '')}));
    } catch (_) {
      return null;
    }
  }
}
