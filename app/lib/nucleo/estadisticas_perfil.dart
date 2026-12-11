import 'chat.dart' show Chat;
import 'coleccion.dart' show Json;
import 'nube.dart';
import 'social.dart' show Subida;

/// «Su música esta semana» en el perfil (supabase/estadisticas_perfil.sql): lo que alguien escucha
/// estos días contado en frases, y la fila «Tus amigos esta semana».
///
/// El servidor decide quién ve qué (el ajuste «Mostrar mis estadísticas de la semana», menores,
/// bloqueos, perfil privado). Aquí solo se pregunta, se convierte en objetos tolerantes y se arman
/// las frases.

String _s(Object? v) => v == null ? '' : '$v';
int _i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
Json? _mapa(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

// ============================================================ privacidad

/// Quién ve tus estadísticas de la semana (el dueño siempre ve las suyas).
enum NivelEstadisticas {
  nadie('nadie', 'Nadie', 'Solo tú las ves.'),
  amigos('amigos', 'Amigos', 'Solo tus amigos.'),
  seguidores('seguidores', 'Amigos y seguidores', 'Tus amigos y quienes te siguen.'),
  todos('todos', 'Todos', 'Cualquiera que pueda ver tu perfil.');

  const NivelEstadisticas(this.clave, this.nombre, this.detalle);
  final String clave;
  final String nombre;
  final String detalle;

  static NivelEstadisticas de(Object? v) {
    for (final n in values) {
      if (n.clave == '$v') return n;
    }
    return amigos;
  }
}

/// Mi ajuste y si soy menor (a un menor nunca lo ven desconocidos, elija lo que elija).
class AjusteEstadisticas {
  const AjusteEstadisticas({required this.nivel, this.menor = false});
  final NivelEstadisticas nivel;
  final bool menor;

  static AjusteEstadisticas? desde(Object? r) {
    final m = _mapa(r);
    if (m == null) return null;
    return AjusteEstadisticas(nivel: NivelEstadisticas.de(m['nivel']), menor: m['menor'] == true);
  }

  /// Lo que pasa de verdad con ese nivel (para la letra pequeña del selector).
  String get explicacion => menor && (nivel == NivelEstadisticas.seguidores || nivel == NivelEstadisticas.todos)
      ? 'Por tu edad, solo te ven tus amigos aunque elijas «${nivel.nombre}».'
      : nivel.detalle;
}

// ============================================================ canciones

/// Una canción tal como la manda el servidor, lista para sonar: las de la Comunidad se arman como
/// las arma la app (con su audio); las de YouTube, con su video.
Json pistaDeEstadistica(Json c) {
  final clave = _s(c['clave']);
  if (clave.startsWith('sub:')) {
    return Subida.desde({
      'id': _s(c['subida_id']).isEmpty ? clave.substring(4) : c['subida_id'],
      'usuario': c['usuario'],
      'titulo': c['titulo'],
      'artista': c['artista'],
      'album': c['album'],
      'duracion': c['duracion'],
      'ruta': c['ruta'],
      'portada': c['portada'],
    }).comoPista();
  }
  final limpia = Map<String, dynamic>.from(c)..remove('veces');
  return Chat.pistaJugable(limpia);
}

/// La carátula de una canción (las de la Comunidad la traen como ruta).
String portadaDeEstadistica(Json? c) {
  if (c == null) return '';
  final m = _s(c['miniatura']);
  if (m.isNotEmpty) return m;
  if (_s(c['clave']).startsWith('sub:')) return _s(pistaDeEstadistica(c)['miniatura']);
  return '';
}

// ============================================================ modelo

class ArtistaSemana {
  const ArtistaSemana({required this.nombre, this.veces = 0, this.minutos = 0, this.cancion});
  final String nombre;
  final int veces;
  final int minutos;
  final Json? cancion;
}

class RachaArtista {
  const RachaArtista({required this.nombre, required this.dias, this.cancion});
  final String nombre;
  final int dias;
  final Json? cancion;
}

class DiaMusica {
  const DiaMusica(this.dia, this.minutos);
  final DateTime dia;
  final int minutos;
}

class GeneroSemana {
  const GeneroSemana(this.nombre, this.veces);
  final String nombre;
  final int veces;
}

class EstadisticasPerfil {
  const EstadisticasPerfil({
    this.esMio = false,
    this.sonando,
    this.minutos = 0,
    this.minutosAnterior = 0,
    this.escuchas = 0,
    this.canciones = 0,
    this.artistas = 0,
    this.dias = const [],
    this.artista,
    this.cancion,
    this.vecesCancion = 0,
    this.rachaArtista,
    this.rachaDias = 0,
    this.hora,
    this.generos = const [],
    this.ajuste,
  });

  final bool esMio;
  final Json? sonando;
  final int minutos;
  final int minutosAnterior;
  final int escuchas;
  final int canciones;
  final int artistas;
  final List<DiaMusica> dias;
  final ArtistaSemana? artista;
  final Json? cancion;
  final int vecesCancion;
  final RachaArtista? rachaArtista;
  final int rachaDias;

  /// Hora del día favorita (0-23, hora de Lima), o null si aún no hay bastante.
  final int? hora;
  final List<GeneroSemana> generos;

  /// Solo en el propio: mi ajuste.
  final AjusteEstadisticas? ajuste;

  /// ¿Escuchó algo esta semana?
  bool get hayAlgo => escuchas > 0;

  static EstadisticasPerfil? desde(Object? r) {
    final m = _mapa(r);
    if (m == null) return null;
    final sem = _mapa(m['semana']) ?? const {};
    final art = _mapa(m['artista']);
    final rac = _mapa(m['racha_artista']);
    final can = _mapa(m['cancion']);
    final hor = _mapa(m['hora']);
    final esMio = m['es_mio'] == true;
    return EstadisticasPerfil(
      esMio: esMio,
      sonando: _mapa(m['sonando']),
      minutos: _i(sem['minutos']),
      minutosAnterior: _i(sem['minutos_anterior']),
      escuchas: _i(sem['escuchas']),
      canciones: _i(sem['canciones']),
      artistas: _i(sem['artistas']),
      dias: [
        for (final d in (sem['dias'] is List ? sem['dias'] as List : const []))
          if (d is Map && DateTime.tryParse(_s(d['dia'])) != null) DiaMusica(DateTime.parse(_s(d['dia'])), _i(d['minutos'])),
      ],
      artista: art == null || _s(art['nombre']).trim().isEmpty
          ? null
          : ArtistaSemana(nombre: _s(art['nombre']).trim(), veces: _i(art['veces']), minutos: _i(art['minutos']),
              cancion: _mapa(art['cancion'])),
      cancion: can == null || _s(can['titulo']).trim().isEmpty ? null : can,
      vecesCancion: can == null ? 0 : _i(can['veces']),
      rachaArtista: rac == null || _i(rac['dias']) < 2 || _s(rac['nombre']).trim().isEmpty
          ? null
          : RachaArtista(nombre: _s(rac['nombre']).trim(), dias: _i(rac['dias']), cancion: _mapa(rac['cancion'])),
      rachaDias: _i(m['racha_dias']),
      hora: hor == null || hor['hora'] == null ? null : _i(hor['hora']).clamp(0, 23),
      generos: [
        for (final g in (m['generos'] is List ? m['generos'] as List : const []))
          if (g is Map && _s(g['nombre']).isNotEmpty) GeneroSemana(_s(g['nombre']), _i(g['veces'])),
      ],
      ajuste: esMio && m.containsKey('nivel') ? AjusteEstadisticas.desde(m) : null,
    );
  }

  /// Cuánto más (o menos) que la semana anterior, en %; null si no hay con qué comparar.
  int? get cambio {
    if (minutosAnterior <= 0 || minutos <= 0) return null;
    return ((minutos - minutosAnterior) * 100 / minutosAnterior).round();
  }

  /// La frase grande: la racha con un artista o, si no, su artista de la semana.
  /// [propio] cambia «Lleva» por «Llevas»; con [nombre] la frase empieza por él («Ana lleva…»).
  String fraseDestacada({bool propio = false, String nombre = ''}) {
    final quien = nombre.trim();
    final r = rachaArtista;
    if (r != null) {
      final verbo = propio ? 'Llevas' : (quien.isEmpty ? 'Lleva' : '$quien lleva');
      return '$verbo ${r.dias} días seguidos escuchando a ${r.nombre}';
    }
    final a = artista;
    if (a != null) {
      if (propio) return 'Tu artista de la semana es ${a.nombre}';
      return quien.isEmpty ? 'Su artista de la semana es ${a.nombre}' : 'El artista de la semana de $quien es ${a.nombre}';
    }
    return '';
  }

  /// El artista de la frase grande (para resaltarlo).
  String get artistaDestacado => rachaArtista?.nombre ?? artista?.nombre ?? '';

  /// La canción para el botón de la frase grande.
  Json? get cancionDestacada => rachaArtista?.cancion ?? artista?.cancion ?? cancion;
}

/// Una frase de «Tus amigos esta semana».
class FraseAmigo {
  const FraseAmigo({
    required this.usuario,
    this.nombre = '',
    this.fotoUrl = '',
    required this.tipo,
    this.artista = '',
    this.dias = 0,
    this.cancion,
    this.minutos = 0,
  });

  final String usuario;
  final String nombre;
  final String fotoUrl;

  /// racha · artista · cancion
  final String tipo;
  final String artista;
  final int dias;
  final Json? cancion;
  final int minutos;

  String get visible => nombre.trim().isEmpty ? '@$usuario' : nombre.trim().split(RegExp(r'\s+')).first;

  static FraseAmigo? desde(Object? r) {
    final m = _mapa(r);
    if (m == null || _s(m['usuario']).isEmpty) return null;
    final tipo = _s(m['tipo']);
    if (!const ['racha', 'artista', 'cancion'].contains(tipo)) return null;
    final c = _mapa(m['cancion']);
    final f = FraseAmigo(
      usuario: _s(m['usuario']),
      nombre: _s(m['nombre']),
      fotoUrl: _s(m['foto_url']),
      tipo: tipo,
      artista: _s(m['artista']).trim(),
      dias: _i(m['dias']),
      cancion: c == null || _s(c['titulo']).trim().isEmpty ? null : c,
      minutos: _i(m['minutos']),
    );
    return f.texto.isEmpty ? null : f;
  }

  String get texto => switch (tipo) {
        'racha' when artista.isNotEmpty && dias >= 2 => '$visible lleva $dias días seguidos escuchando a $artista',
        'artista' when artista.isNotEmpty => '$visible no para de escuchar a $artista',
        'cancion' when cancion != null => '$visible tiene en bucle «${_s(cancion!['titulo']).trim()}»',
        _ => '',
      };
}

// ============================================================ textos

class TextosEstadisticas {
  TextosEstadisticas._();

  /// «45 min», «2 h», «2 h 15 min».
  static String minutos(int m) {
    if (m < 60) return '$m min';
    final h = m ~/ 60, r = m % 60;
    return r == 0 ? '$h h' : '$h h $r min';
  }

  /// «las 11 de la noche», «la 1 de la madrugada», «las 12 del mediodía».
  static String hora(int h) {
    final h12 = h % 12 == 0 ? 12 : h % 12;
    final art = h12 == 1 ? 'la' : 'las';
    final parte = switch (h) {
      0 => 'de la noche',
      < 6 => 'de la madrugada',
      < 12 => 'de la mañana',
      12 => 'del mediodía',
      < 20 => 'de la tarde',
      _ => 'de la noche',
    };
    return '$art $h12 $parte';
  }

  /// Inicial del día de la semana (lunes = L).
  static String inicialDia(DateTime d) => const ['L', 'M', 'X', 'J', 'V', 'S', 'D'][d.weekday - 1];

  static const nombresDia = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
}

// ============================================================ servidor

class EstadisticasApi {
  EstadisticasApi(this._llamar);
  factory EstadisticasApi.de(Sesion sesion) => EstadisticasApi(sesion.rpc);

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  /// Lecturas: un fallo del servidor (función sin aplicar, permisos) da nulo; sin red se lanza.
  Future<dynamic> _leer(String nombre, [Map<String, dynamic> p = const {}]) async {
    try {
      return await _llamar(nombre, p);
    } on SinConexion {
      rethrow;
    } on ErrorNube {
      return null;
    }
  }

  static String _u(String usuario) => usuario.trim().replaceFirst('@', '').toLowerCase();

  /// Null si no se pueden ver (o el servidor aún no tiene estadisticas_perfil.sql).
  Future<EstadisticasPerfil?> de(String usuario) async =>
      EstadisticasPerfil.desde(await _leer('perfil_estadisticas', {'p_usuario': _u(usuario)}));

  Future<List<FraseAmigo>> amigos({int limite = 5}) async {
    final r = await _leer('estadisticas_amigos', {'p_limite': limite});
    return [for (final x in (r is List ? r : const [])) ?FraseAmigo.desde(x)];
  }

  Future<AjusteEstadisticas?> ajuste() async => AjusteEstadisticas.desde(await _leer('mi_ajuste_estadisticas'));

  /// Guarda el nivel; los errores (sin red, sin servidor) se lanzan para avisar.
  Future<AjusteEstadisticas?> ajustar(NivelEstadisticas nivel) async =>
      AjusteEstadisticas.desde(await _llamar('ajustar_estadisticas', {'p_nivel': nivel.clave}));
}
