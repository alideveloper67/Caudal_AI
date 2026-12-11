import 'dart:convert';

import 'package:http/http.dart' as http;

import 'coleccion.dart' show Json;
import 'generos.dart' show generoDe;
import 'huella_acustica.dart' show plano;
import 'mixes.dart' show Escucha;
import 'nube.dart';

/// Los juegos de la sección «Jugar» (supabase/juegos_musicales.sql):
///
///   · «Adivina la canción»: 10 fragmentos (12, 8 o 5 s según la dificultad), 4 opciones, puntos por
///     acierto, rapidez y racha (×0,75 en Fácil, ×1,5 en Difícil).
///     Solo, duelo con un amigo (las mismas 10 preguntas para los dos) o partida de un grupo.
///   · «Duelos de canciones»: torneo semanal de 8 canciones; un voto por duelo; porcentajes al votar.
///   · «Retos de escucha»: 4 retos por semana con barra de progreso.
///
/// La base decide todo (respuestas, tiempos, progreso). Aquí van los modelos, la API y la cuenta que
/// la app hace por adelantado para que la barra se mueva sin esperar a la sincronización.

int _n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
int? _nn(Object? v) => v == null ? null : _n(v);
String _t(Object? v) => v == null ? '' : '$v';
List _l(Object? v) => v is List ? v : const [];
Json _m(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

// ============================================================ reglas (las mismas de la base)

class ReglasAdivina {
  ReglasAdivina._();

  /// Segundos que sonaba cada fragmento antes de las dificultades (lo que se usa si la base no dice nada).
  static const fragmento = Duration(seconds: 5);

  /// Tiempo para responder desde que salen las opciones.
  static const limite = Duration(seconds: 15);
  static const preguntas = 10;

  /// Puntos de un acierto: 100 por acertar + hasta 100 por rapidez + 10 por cada acierto seguido (máx. 50),
  /// multiplicado según la dificultad (fácil ×0,75, difícil ×1,5). Igual que adivina_puntos() por
  /// adivina_factor() de la base (que es la que cuenta de verdad).
  static int puntos(int ms, int racha, {DificultadAdivina dificultad = DificultadAdivina.normal}) {
    final t = ms.clamp(0, limite.inMilliseconds);
    final rapidez = (100 * (limite.inMilliseconds - t) / limite.inMilliseconds).round();
    final bonus = (10 * (racha - 1)).clamp(0, 50);
    return ((100 + rapidez + bonus) * dificultad.factor).round();
  }

  /// Lo máximo que da una pregunta en Normal (acierto instantáneo con la racha llena).
  static const maximo = 250;
}

/// Las tres dificultades (adivina_dificultad.sql). En duelo y grupo todos juegan la misma.
enum DificultadAdivina {
  facil('Fácil', 12, 0.75, 'Suenan 12 s desde que empieza la letra. Opciones de artistas distintos.'),
  normal('Normal', 8, 1, 'Suenan 8 s de la mitad de la canción. Opciones que se parecen.'),
  dificil('Difícil', 5, 1.5, 'Solo 5 s del coro, y las opciones son del mismo artista o muy parecidas.');

  const DificultadAdivina(this.texto, this.segundos, this.factor, this.detalle);

  /// «Fácil», «Normal», «Difícil».
  final String texto;

  /// Segundos que suena el fragmento.
  final int segundos;

  /// Cuánto valen los puntos (×0,75, ×1, ×1,5).
  final double factor;

  /// Una línea para elegirla.
  final String detalle;

  /// «×1,5 puntos» (sin nada en Normal).
  String get puntosTexto => switch (this) {
        DificultadAdivina.facil => '×0,75 puntos',
        DificultadAdivina.normal => '',
        DificultadAdivina.dificil => '×1,5 puntos',
      };

  /// Cuántas rayitas llenas (1, 2 o 3) para dibujarla.
  int get nivel => index + 1;

  static DificultadAdivina desde(Object? v) =>
      DificultadAdivina.values.firstWhere((d) => d.name == '$v', orElse: () => DificultadAdivina.normal);
}

/// Los géneros que se pueden elegir (las claves de generos.dart, con su nombre en pantalla).
const generosJuego = <String, String>{
  'urbano': 'Urbano',
  'pop': 'Pop',
  'rock': 'Rock',
  'cumbia': 'Cumbia',
  'salsa': 'Salsa',
  'bachata': 'Bachata y merengue',
  'hiphop': 'Hip hop',
  'balada': 'Baladas',
  'regional': 'Regional mexicano',
  'electronica': 'Electrónica',
  'folclore': 'Folclore',
  'clasica': 'Clásica y jazz',
  'kpop': 'K-pop',
  'vallenato': 'Vallenato',
};

// ============================================================ modelos comunes

class PersonaJuego {
  const PersonaJuego({this.id, this.usuario = '', this.nombre = '', this.fotoUrl, this.anonimo = false, this.yo = false});
  final String? id;
  final String usuario, nombre;
  final String? fotoUrl;
  final bool anonimo, yo;

  /// Lo que se muestra: el nombre, o «Un oyente de Caudal» si no se puede saber quién es.
  String get visible {
    if (anonimo) return nombre.isEmpty ? 'Un oyente de Caudal' : nombre;
    if (nombre.trim().isNotEmpty) return nombre.trim();
    return usuario.isEmpty ? 'Alguien' : '@$usuario';
  }

  static PersonaJuego desde(Object? d) => d is Map
      ? PersonaJuego(id: d['id'] == null ? null : _t(d['id']), usuario: _t(d['usuario']), nombre: _t(d['nombre']),
          fotoUrl: d['foto_url'] is String ? d['foto_url'] as String : null, anonimo: d['anonimo'] == true, yo: d['yo'] == true)
      : const PersonaJuego(anonimo: true);
}

class CancionJuego {
  const CancionJuego({required this.videoId, this.titulo = '', this.artista = '', this.miniatura = '', this.duracion = 0});
  final String videoId, titulo, artista, miniatura;
  final int duracion;

  static CancionJuego? desde(Object? d) {
    if (d is! Map) return null;
    final vid = _t(d['video_id']);
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(vid)) return null;
    return CancionJuego(videoId: vid, titulo: _t(d['titulo']).isEmpty ? 'Sin título' : _t(d['titulo']),
        artista: _t(d['artista']), miniatura: _t(d['miniatura']), duracion: _n(d['duracion']));
  }

  /// Como pista de Caudal (para sonarla con el reproductor de siempre).
  Json comoPista() => {
        'tipo': 'pista',
        'clave': 'yt:$videoId',
        'video_id': videoId,
        'titulo': titulo,
        'artistas': artista.isEmpty ? const [] : [{'nombre': artista, 'id': ''}],
        'artista': artista,
        'album': <String, dynamic>{},
        'duracion': duracion,
        'miniatura': miniatura.isNotEmpty ? miniatura : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
      };

  /// Segundo donde empieza el fragmento para escucharla en un duelo (como las encuestas: por el 30 %).
  int get inicioFragmento => duracion < 60 ? 0 : (duracion * 0.3).round().clamp(0, 600);
}

class InsigniaJuego {
  const InsigniaJuego({required this.clave, this.juego = '', this.titulo = '', this.detalle = '', this.ganada});
  final String clave, juego, titulo, detalle;
  final DateTime? ganada;

  static InsigniaJuego? desde(Object? d) => d is Map && _t(d['clave']).isNotEmpty
      ? InsigniaJuego(clave: _t(d['clave']), juego: _t(d['juego']).isNotEmpty ? _t(d['juego']) : _t(d['clave']).split('_').first,
          titulo: _t(d['titulo']), detalle: _t(d['detalle']),
          ganada: d['ganada'] == null ? null : DateTime.fromMillisecondsSinceEpoch(_n(d['ganada'])))
      : null;
}

// ============================================================ Adivina la canción

enum ModoAdivina { solo, duelo, grupo }

enum FuenteAdivina { popular, amigos, genero }

extension NombreFuente on FuenteAdivina {
  String get texto => switch (this) {
        FuenteAdivina.popular => 'Lo más popular',
        FuenteAdivina.amigos => 'Lo que escuchan tus amigos',
        FuenteAdivina.genero => 'Un género',
      };
}

class JugadorAdivina {
  const JugadorAdivina({required this.persona, this.puntos = 0, this.aciertos = 0, this.respondidas = 0,
      this.msTotal = 0, this.terminado = false, this.rechazado = false, this.yo = false});
  final PersonaJuego persona;
  final int puntos, aciertos, respondidas, msTotal;
  final bool terminado, rechazado, yo;

  static JugadorAdivina desde(Object? d) {
    final m = _m(d);
    return JugadorAdivina(persona: PersonaJuego.desde(m['persona']), puntos: _n(m['puntos']), aciertos: _n(m['aciertos']),
        respondidas: _n(m['respondidas']), msTotal: _n(m['ms_total']), terminado: m['terminado'] == true,
        rechazado: m['rechazado'] == true, yo: m['yo'] == true);
  }
}

class RespuestaHecha {
  const RespuestaHecha({required this.n, this.elegida, this.correcta = false, this.correctaIdx = 0, this.ms = 0,
      this.puntos = 0, this.cancion});
  final int n;
  final int? elegida;
  final bool correcta;
  final int correctaIdx, ms, puntos;
  final CancionJuego? cancion;

  static RespuestaHecha desde(Object? d) {
    final m = _m(d);
    return RespuestaHecha(n: _n(m['n']), elegida: _nn(m['elegida']), correcta: m['correcta'] == true,
        correctaIdx: _n(m['correcta_idx']), ms: _n(m['ms']), puntos: _n(m['puntos']), cancion: CancionJuego.desde(m['cancion']));
  }
}

class PartidaAdivina {
  const PartidaAdivina({required this.id, this.modo = ModoAdivina.solo, this.fuente = FuenteAdivina.popular,
      this.genero, this.generoNombre = '', this.total = 10, this.creada, this.vence, this.abierta = true,
      this.creador = const PersonaJuego(), this.rival, this.grupoId, this.grupoNombre = '', this.misPuntos = 0,
      this.misAciertos = 0, this.misRespondidas = 0, this.empece = false, this.termine = false, this.rechace = false,
      this.respuestas = const [], this.jugadores = const [], this.resuelto = false, this.resultado,
      this.dificultad = DificultadAdivina.normal});
  final int id;
  final ModoAdivina modo;
  final FuenteAdivina fuente;
  final String? genero;
  final String generoNombre;
  final int total;
  final DateTime? creada, vence;
  final bool abierta;
  final PersonaJuego creador;
  final PersonaJuego? rival;
  final String? grupoId;
  final String grupoNombre;
  final int misPuntos, misAciertos, misRespondidas;
  final bool empece, termine, rechace;
  final List<RespuestaHecha> respuestas;
  final List<JugadorAdivina> jugadores;
  final bool resuelto;

  /// Solo en duelos resueltos: 'ganaste', 'perdiste' o 'empate'.
  final String? resultado;

  /// La misma para todos los que la juegan (las partidas de antes son Normal).
  final DificultadAdivina dificultad;

  /// ¿Puede jugar todavía? (abierta y sin terminar ni rechazar)
  bool get porJugar => abierta && !termine && !rechace;

  /// «Duelo con Beto», «Los del barrio», «Partida solo».
  String get titulo => switch (modo) {
        ModoAdivina.duelo => creador.yo ? 'Duelo con ${rival?.visible ?? 'un amigo'}' : '${creador.visible} te reta',
        ModoAdivina.grupo => grupoNombre.isEmpty ? 'Partida del grupo' : grupoNombre,
        ModoAdivina.solo => 'Partida solo',
      };

  String get fuenteTexto => fuente == FuenteAdivina.genero && generoNombre.isNotEmpty ? generoNombre : fuente.texto;

  static PartidaAdivina? desde(Object? d) {
    if (d is! Map || d['id'] == null) return null;
    final yo = d['yo'] is Map ? d['yo'] as Map : null;
    final g = d['grupo'] is Map ? d['grupo'] as Map : null;
    DateTime? f(Object? v) => v == null ? null : DateTime.fromMillisecondsSinceEpoch(_n(v));
    return PartidaAdivina(
      id: _n(d['id']),
      modo: ModoAdivina.values.firstWhere((m) => m.name == d['modo'], orElse: () => ModoAdivina.solo),
      fuente: FuenteAdivina.values.firstWhere((m) => m.name == d['fuente'], orElse: () => FuenteAdivina.popular),
      genero: d['genero'] == null ? null : _t(d['genero']),
      generoNombre: _t(d['genero_nombre']),
      total: d['total'] == null ? 10 : _n(d['total']),
      creada: f(d['creada']),
      vence: f(d['vence']),
      abierta: d['abierta'] != false,
      creador: PersonaJuego.desde(d['creador']),
      rival: d['rival'] is Map ? PersonaJuego.desde(d['rival']) : null,
      grupoId: g == null ? null : _t(g['id']),
      grupoNombre: g == null ? '' : _t(g['nombre']),
      misPuntos: _n(yo?['puntos']),
      misAciertos: _n(yo?['aciertos']),
      misRespondidas: _n(yo?['respondidas']),
      empece: yo != null,
      termine: yo?['terminado'] == true,
      rechace: yo?['rechazado'] == true,
      respuestas: [for (final r in _l(d['respuestas'])) RespuestaHecha.desde(r)],
      jugadores: [for (final j in _l(d['jugadores'])) JugadorAdivina.desde(j)],
      resuelto: d['resuelto'] == true,
      resultado: d['resultado'] == null ? null : _t(d['resultado']),
      dificultad: DificultadAdivina.desde(d['dificultad']),
    );
  }
}

/// Una pregunta: la canción (para sonarla; la pantalla NO la enseña) y desde qué segundo.
class PreguntaAdivina {
  const PreguntaAdivina({required this.n, required this.total, required this.pista, this.inicio = 0,
      this.fragmento = ReglasAdivina.fragmento, this.momento = 'medio', this.puedeCambiar = false, this.cambiada = false});
  final int n, total;
  final CancionJuego pista;
  final int inicio;
  final Duration fragmento;

  /// De qué parte de la canción es: 'estrofa', 'medio', 'estribillo' o 'comienzo'.
  final String momento;

  /// ¿Se puede cambiar por otra si no suena? (la base lo permite antes de ver las opciones, 3 por partida)
  final bool puedeCambiar;

  /// ¿Es una que ya se cambió?
  final bool cambiada;

  /// «8 s de la mitad de la canción».
  String get queSuena {
    final s = '${fragmento.inSeconds} s';
    return switch (momento) {
      'estrofa' => '$s del comienzo de la letra',
      'estribillo' => '$s del coro',
      'comienzo' => '$s del comienzo',
      _ => '$s de la mitad de la canción',
    };
  }
}

/// Lo que devuelve pedir la siguiente pregunta: una pregunta o el final de la partida.
class TurnoAdivina {
  const TurnoAdivina.pregunta(PreguntaAdivina this.pregunta) : partida = null;
  const TurnoAdivina.fin(this.partida) : pregunta = null;
  final PreguntaAdivina? pregunta;
  final PartidaAdivina? partida;
  bool get fin => pregunta == null;

  static TurnoAdivina? desde(Object? d) {
    if (d is! Map) return null;
    if (d['fin'] == true) return TurnoAdivina.fin(PartidaAdivina.desde(d['partida']));
    final c = CancionJuego.desde(d['pista']);
    if (c == null) return null;
    return TurnoAdivina.pregunta(PreguntaAdivina(n: _n(d['n']), total: _n(d['total']), pista: c, inicio: _n(d['inicio']),
        fragmento: Duration(seconds: d['fragmento_s'] == null ? 5 : _n(d['fragmento_s'])),
        momento: d['momento'] == null ? 'medio' : _t(d['momento']),
        puedeCambiar: d['puede_cambiar'] == true, cambiada: d['cambiada'] == true));
  }
}

class OpcionAdivina {
  const OpcionAdivina(this.titulo, this.artista);
  final String titulo, artista;

  /// «Título — Artista».
  String get texto => artista.isEmpty ? titulo : '$titulo — $artista';
}

class OpcionesAdivina {
  const OpcionesAdivina({required this.n, required this.opciones, this.restante = ReglasAdivina.limite});
  final int n;
  final List<OpcionAdivina> opciones;
  final Duration restante;

  static OpcionesAdivina? desde(Object? d) => d is Map
      ? OpcionesAdivina(
          n: _n(d['n']),
          opciones: [for (final o in _l(d['opciones'])) if (o is Map) OpcionAdivina(_t(o['titulo']), _t(o['artista']))],
          restante: Duration(milliseconds: d['restante_ms'] == null ? ReglasAdivina.limite.inMilliseconds : _n(d['restante_ms'])))
      : null;
}

class ResultadoRespuesta {
  const ResultadoRespuesta({required this.n, this.correcta = false, this.correctaIdx = 0, this.elegida, this.ms = 0,
      this.puntos = 0, this.racha = 0, this.cancion, this.fin = false, this.totalPuntos = 0});
  final int n;
  final bool correcta;
  final int correctaIdx;
  final int? elegida;
  final int ms, puntos, racha;
  final CancionJuego? cancion;
  final bool fin;
  final int totalPuntos;

  static ResultadoRespuesta? desde(Object? d) => d is Map
      ? ResultadoRespuesta(n: _n(d['n']), correcta: d['correcta'] == true, correctaIdx: _n(d['correcta_idx']),
          elegida: _nn(d['elegida']), ms: _n(d['ms']), puntos: _n(d['puntos']), racha: _n(d['racha']),
          cancion: CancionJuego.desde(d['cancion']), fin: d['fin'] == true, totalPuntos: _n(d['total_puntos']))
      : null;
}

class FilaRanking {
  const FilaRanking({required this.puesto, required this.persona, this.puntos = 0, this.partidas = 0});
  final int puesto;
  final PersonaJuego persona;
  final int puntos, partidas;
}

class RankingAdivina {
  const RankingAdivina({this.semana = '', this.amigos = false, this.filas = const [], this.insignias = const []});
  final String semana;
  final bool amigos;
  final List<FilaRanking> filas;
  final List<InsigniaJuego> insignias;

  FilaRanking? get mia => filas.where((f) => f.persona.yo).firstOrNull;

  static RankingAdivina desde(Object? d) {
    final m = _m(d);
    return RankingAdivina(
      semana: _t(m['semana']),
      amigos: m['alcance'] == 'amigos',
      filas: [
        for (final f in _l(m['filas']))
          if (f is Map) FilaRanking(puesto: _n(f['puesto']), persona: PersonaJuego.desde(f['persona']),
              puntos: _n(f['puntos']), partidas: _n(f['partidas']))
      ],
      insignias: [for (final i in _l(m['insignias'])) ?InsigniaJuego.desde(i)],
    );
  }
}

class MisPartidas {
  const MisPartidas({this.pendientes = const [], this.recientes = const []});
  final List<PartidaAdivina> pendientes, recientes;

  static MisPartidas desde(Object? d) {
    final m = _m(d);
    return MisPartidas(pendientes: [for (final p in _l(m['pendientes'])) ?PartidaAdivina.desde(p)],
        recientes: [for (final p in _l(m['recientes'])) ?PartidaAdivina.desde(p)]);
  }
}

/// Cuenta de una partida en marcha (en la pantalla, mientras la base confirma).
class MarcadorAdivina {
  int puntos = 0, aciertos = 0, racha = 0, mejorRacha = 0, respondidas = 0;

  void anotar(ResultadoRespuesta r) {
    respondidas++;
    puntos = r.totalPuntos > 0 ? r.totalPuntos : puntos + r.puntos;
    if (r.correcta) aciertos++;
    racha = r.racha;
    if (racha > mejorRacha) mejorRacha = racha;
  }

  /// Una frase para el final según cuántas acertó.
  static String frase(int aciertos, int total) {
    if (total <= 0) return '';
    final p = aciertos / total;
    if (p >= 1) return '¡Oído perfecto!';
    if (p >= 0.8) return '¡Tremendo oído!';
    if (p >= 0.5) return 'Nada mal: te sabes tus canciones.';
    if (p > 0) return 'Hay canciones que se resisten. ¿Otra?';
    return 'Hoy no fue tu día. La revancha espera.';
  }
}

// ============================================================ Duelos de canciones

class CruceDuelo {
  const CruceDuelo({required this.id, required this.ronda, required this.pos, required this.a, required this.b,
      this.ganador, this.abierto = false, this.miVoto, this.votos, this.pctA, this.abre, this.cierra});
  final int id, ronda, pos, a, b;
  final int? ganador;
  final bool abierto;
  final int? miVoto, votos, pctA;
  /// Cuándo se abre y se cierra la votación de este duelo.
  final DateTime? abre, cierra;

  bool get cerrado => ganador != null;

  /// ¿Se ven los porcentajes? (tras votar o al cerrar)
  bool get conResultado => pctA != null;
  int? get pctB => pctA == null ? null : 100 - pctA!;

  static CruceDuelo? desde(Object? d) => d is Map
      ? CruceDuelo(id: _n(d['id']), ronda: _n(d['ronda']), pos: _n(d['pos']), a: _n(d['a']), b: _n(d['b']),
          ganador: _nn(d['ganador']), abierto: d['abierto'] == true, miVoto: _nn(d['mi_voto']), votos: _nn(d['votos']),
          pctA: _nn(d['pct_a']),
          abre: d['desde'] == null ? null : DateTime.fromMillisecondsSinceEpoch(_n(d['desde'])),
          cierra: d['hasta'] == null ? null : DateTime.fromMillisecondsSinceEpoch(_n(d['hasta'])))
      : null;
}

String nombreRonda(int r) => switch (r) { 1 => 'Cuartos de final', 2 => 'Semifinales', 3 => 'Final', _ => '' };

class SemanaDuelos {
  const SemanaDuelos({this.semana = '', this.existe = false, this.ronda, this.cerrado = false, this.canciones = const [],
      this.campeon, this.cruces = const [], this.propuesta, this.propuestas = 0, this.fin});
  final String semana;
  final bool existe;
  final int? ronda;
  final bool cerrado;
  final List<CancionJuego> canciones;
  final int? campeon;
  final List<CruceDuelo> cruces;
  final CancionJuego? propuesta;
  final int propuestas;
  final DateTime? fin;

  CancionJuego? cancion(int i) => i >= 0 && i < canciones.length ? canciones[i] : null;
  CancionJuego? get campeona => campeon == null ? null : cancion(campeon!);
  List<CruceDuelo> deRonda(int r) => [for (final c in cruces) if (c.ronda == r) c]..sort((x, y) => x.pos.compareTo(y.pos));
  List<CruceDuelo> get abiertos => [for (final c in cruces) if (c.abierto) c];
  int get porVotar => abiertos.where((c) => c.miVoto == null).length;

  static SemanaDuelos? desde(Object? d) {
    if (d is! Map) return null;
    return SemanaDuelos(
      semana: _t(d['semana']), existe: d['existe'] == true, ronda: _nn(d['ronda']), cerrado: d['cerrado'] == true,
      canciones: [for (final c in _l(d['canciones'])) ?CancionJuego.desde(c)],
      campeon: _nn(d['campeon']),
      cruces: [for (final c in _l(d['cruces'])) ?CruceDuelo.desde(c)],
      propuesta: CancionJuego.desde(d['propuesta']),
      propuestas: _n(d['propuestas']),
      fin: d['hasta'] == null ? null : DateTime.fromMillisecondsSinceEpoch(_n(d['hasta'])),
    );
  }
}

class CampeonaPasada {
  const CampeonaPasada(this.semana, this.cancion);
  final String semana;
  final CancionJuego cancion;
}

// ============================================================ Retos de escucha

class RetoEscucha {
  const RetoEscucha({required this.clave, this.grupo = 'escuchar', this.titulo = '', this.detalle = '', this.meta = 1,
      this.valor = 0, this.hecho = false, this.local = 0});
  final String clave, grupo, titulo, detalle;
  final int meta, valor;
  final bool hecho;

  /// Lo que la app ya contó en este teléfono (puede ir por delante de la base hasta sincronizar).
  final int local;

  /// Lo que se muestra: lo de la base o, si la app va por delante, lo del teléfono (sin pasar la meta).
  int get mostrado => hecho ? meta : (valor > local ? valor : local).clamp(0, meta);
  double get fraccion => meta <= 0 ? 0 : mostrado / meta;

  /// ¿El teléfono ya llegó pero la base aún no lo confirmó?
  bool get porConfirmar => !hecho && local >= meta;

  RetoEscucha conLocal(int v) => RetoEscucha(clave: clave, grupo: grupo, titulo: titulo, detalle: detalle, meta: meta,
      valor: valor, hecho: hecho, local: v);

  static RetoEscucha? desde(Object? d) => d is Map && _t(d['clave']).isNotEmpty
      ? RetoEscucha(clave: _t(d['clave']), grupo: _t(d['grupo']), titulo: _t(d['titulo']), detalle: _t(d['detalle']),
          meta: d['meta'] == null ? 1 : _n(d['meta']), valor: _n(d['valor']), hecho: d['hecho'] == true)
      : null;
}

class SemanaRetos {
  const SemanaRetos({this.semana = '', this.retos = const [], this.semanasCompletas = 0, this.fin});
  final String semana;
  final List<RetoEscucha> retos;
  final int semanasCompletas;
  final DateTime? fin;

  int get hechos => retos.where((r) => r.hecho).length;
  bool get completa => retos.isNotEmpty && hechos == retos.length;

  SemanaRetos conLocal(Map<String, int> local) => SemanaRetos(semana: semana, semanasCompletas: semanasCompletas, fin: fin,
      retos: [for (final r in retos) local.containsKey(r.clave) ? r.conLocal(local[r.clave]!) : r]);

  static SemanaRetos? desde(Object? d) => d is Map
      ? SemanaRetos(semana: _t(d['semana']), retos: [for (final r in _l(d['retos'])) ?RetoEscucha.desde(r)],
          semanasCompletas: _n(d['semanas_completas']),
          fin: d['hasta'] == null ? null : DateTime.fromMillisecondsSinceEpoch(_n(d['hasta'])))
      : null;
}

/// Los retos de escuchar contados con el historial del teléfono, con las mismas reglas que la base
/// (retos_escucha_valor): géneros distintos, artistas que no salían antes del lunes, canciones de un
/// mismo disco, días con música y canciones distintas. [historial] puede traer escuchas de antes del lunes
/// (hacen falta para saber qué artista es nuevo).
Map<String, int> progresoLocalRetos(List<Escucha> historial, DateTime lunes) {
  final fin = DateTime(lunes.year, lunes.month, lunes.day + 7);
  final generos = <String>{};
  final artistasSemana = <String>{};
  final artistasAntes = <String>{};
  final discos = <String, Set<String>>{};
  final dias = <String>{};
  final canciones = <String>{};
  for (final e in historial) {
    final p = e.pista;
    final a = _artistaClave(p);
    if (e.fecha.isBefore(lunes)) {
      if (a.isNotEmpty) artistasAntes.add(a);
      continue;
    }
    if (!e.fecha.isBefore(fin)) continue;
    final clave = e.clave;
    if (clave.isEmpty) continue;
    canciones.add(clave);
    dias.add('${e.fecha.year}-${e.fecha.month}-${e.fecha.day}');
    if (a.isNotEmpty) artistasSemana.add(a);
    final g = generoDe(p);
    if (g != null) generos.add(g);
    final alb = p['album'];
    if (alb is Map) {
      final id = '${alb['id'] ?? ''}'.trim();
      final nombre = plano('${alb['nombre'] ?? ''}').trim();
      final k = id.isNotEmpty ? id : nombre;
      if (k.isNotEmpty) discos.putIfAbsent(k, () => {}).add(clave);
    }
  }
  var disco = 0;
  for (final s in discos.values) {
    if (s.length > disco) disco = s.length;
  }
  return {
    'generos': generos.length,
    'artistas_nuevos': artistasSemana.difference(artistasAntes).length,
    'disco': disco,
    'dias': dias.length,
    'canciones': canciones.length,
  };
}

/// El artista principal como lo compara la base: el primero de la lista (o el texto), sin tildes.
String _artistaClave(Json p) {
  final l = p['artistas'];
  var n = '';
  if (l is List && l.isNotEmpty && l.first is Map) n = '${(l.first as Map)['nombre'] ?? ''}';
  if (n.trim().isEmpty) n = '${p['artista'] ?? ''}';
  return plano(n).trim();
}

/// Cuánto falta para que termine algo: «Quedan 3 días», «Quedan 5 horas», «Termina pronto».
String textoQueda(DateTime? fin, {DateTime? ahora}) {
  if (fin == null) return '';
  final d = fin.difference(ahora ?? DateTime.now());
  if (d.isNegative) return 'Terminó';
  if (d.inHours >= 48) return 'Quedan ${d.inHours ~/ 24} días';
  if (d.inHours >= 1) return d.inHours == 1 ? 'Queda 1 hora' : 'Quedan ${d.inHours} horas';
  return 'Termina pronto';
}

class PendientesJuegos {
  const PendientesJuegos({this.duelos = 0, this.grupos = 0, this.votar = 0});
  final int duelos, grupos, votar;
  int get total => duelos + grupos;

  static PendientesJuegos desde(Object? d) {
    final m = _m(d);
    return PendientesJuegos(duelos: _n(m['duelos']), grupos: _n(m['grupos']), votar: _n(m['votar']));
  }
}

// ============================================================ la API

class ErrorJuego implements Exception {
  const ErrorJuego(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

/// La frase de una respuesta de error de la base: las de juegos_musicales.sql tal cual.
String mensajeErrorJuegoHttp(int estado, String cuerpo) {
  Object? d;
  try {
    d = jsonDecode(cuerpo);
  } catch (_) {}
  final m = d is Map ? '${d['message'] ?? ''}' : '';
  final codigo = d is Map ? '${d['code'] ?? ''}' : '';
  if (codigo == 'P0001' && m.isNotEmpty) return m;
  if (codigo == 'PGRST202' || m.toLowerCase().contains('could not find the function')) {
    return 'Los juegos todavía no están activos en el servidor de Caudal.';
  }
  if (estado == 401 || codigo == '42501') return 'Entra con tu cuenta para jugar.';
  if (estado == 429) return 'Demasiados intentos seguidos. Espera un momento.';
  if (estado >= 500 || estado == 0) return 'No pudimos hablar con Caudal. Revisa tu internet y vuelve a probar.';
  return 'Algo falló. Vuelve a intentarlo.';
}

String mensajeErrorJuego(Object e) {
  if (e is ErrorJuego) return e.mensaje;
  if (e is ErrorNube) return e.mensaje;
  return 'Algo falló. Vuelve a intentarlo.';
}

typedef LlamadaJuego = Future<dynamic> Function(String nombre, Map<String, dynamic> parametros);

/// POST `/rest/v1/rpc/<nombre>` con la sesión de la cuenta (conserva las frases de la base).
LlamadaJuego llamadaJuegos(Sesion sesion, {http.Client? cliente}) => (nombre, parametros) async {
      final c = cliente ?? http.Client();
      try {
        final r = await c
            .post(Uri.parse('${Nube.url}/rest/v1/rpc/$nombre'),
                headers: {
                  'apikey': Nube.clavePublica,
                  'Authorization': 'Bearer ${await sesion.token()}',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode(parametros))
            .timeout(const Duration(seconds: 25));
        final cuerpo = utf8.decode(r.bodyBytes);
        if (r.statusCode >= 400) throw ErrorJuego(mensajeErrorJuegoHttp(r.statusCode, cuerpo));
        return cuerpo.trim().isEmpty ? null : jsonDecode(cuerpo);
      } on ErrorJuego {
        rethrow;
      } catch (_) {
        throw ErrorJuego(mensajeErrorJuegoHttp(0, ''));
      } finally {
        if (cliente == null) c.close();
      }
    };

class JuegosApi {
  JuegosApi(this._llamar);
  factory JuegosApi.de(Sesion sesion) => JuegosApi(llamadaJuegos(sesion));

  final LlamadaJuego _llamar;

  // ---------------------------------------------------------------- Adivina
  /// En Normal no se manda la dificultad: así también funciona con una base que aún no la conoce.
  Future<PartidaAdivina?> crearPartida(ModoAdivina modo,
      {FuenteAdivina fuente = FuenteAdivina.popular, String? genero, String? rival, String? grupo,
      DificultadAdivina dificultad = DificultadAdivina.normal}) async {
    try {
      return PartidaAdivina.desde(await _llamar('adivina_crear', {
        'p_modo': modo.name,
        'p_fuente': fuente.name,
        'p_genero': fuente == FuenteAdivina.genero ? genero : null,
        'p_rival': modo == ModoAdivina.duelo ? rival : null,
        'p_grupo': modo == ModoAdivina.grupo ? grupo : null,
        if (dificultad != DificultadAdivina.normal) 'p_dificultad': dificultad.name,
      }));
    } on ErrorJuego catch (e) {
      if (dificultad != DificultadAdivina.normal && e.mensaje == mensajeErrorJuegoHttp(404, '{"code":"PGRST202"}')) {
        throw const ErrorJuego('Las dificultades todavía no están activas en Caudal. Mientras tanto, juega en Normal.');
      }
      rethrow;
    }
  }

  /// La canción de la pregunta [n] no suena en este teléfono: la base la cambia por otra (solo para mí,
  /// antes de ver las opciones; no cuenta como fallo).
  Future<TurnoAdivina?> cambiarPregunta(int id, int n) async =>
      TurnoAdivina.desde(await _llamar('adivina_cambiar', {'p_partida': id, 'p_n': n}));

  Future<PartidaAdivina?> partida(int id) async => PartidaAdivina.desde(await _llamar('adivina_partida', {'p_partida': id}));
  Future<TurnoAdivina?> pregunta(int id) async => TurnoAdivina.desde(await _llamar('adivina_pregunta', {'p_partida': id}));
  Future<OpcionesAdivina?> opciones(int id, int n) async =>
      OpcionesAdivina.desde(await _llamar('adivina_opciones', {'p_partida': id, 'p_n': n}));

  /// [opcion] 0..3, o null para «No sé».
  Future<ResultadoRespuesta?> responder(int id, int n, int? opcion) async =>
      ResultadoRespuesta.desde(await _llamar('adivina_responder', {'p_partida': id, 'p_n': n, 'p_opcion': opcion}));
  Future<PartidaAdivina?> rechazar(int id) async => PartidaAdivina.desde(await _llamar('adivina_rechazar', {'p_partida': id}));
  Future<MisPartidas> mias() async => MisPartidas.desde(await _llamar('adivina_mias', const {}));
  Future<RankingAdivina> ranking({bool amigos = false}) async =>
      RankingAdivina.desde(await _llamar('adivina_ranking', {'p_alcance': amigos ? 'amigos' : 'global'}));

  // ---------------------------------------------------------------- Duelos
  Future<SemanaDuelos?> duelos() async => SemanaDuelos.desde(await _llamar('duelos_actual', const {}));

  /// [lado] 0 = la de arriba (a), 1 = la de abajo (b).
  Future<SemanaDuelos?> votarDuelo(int cruce, int lado) async =>
      SemanaDuelos.desde(await _llamar('duelos_votar', {'p_cruce': cruce, 'p_lado': lado}));
  Future<SemanaDuelos?> proponer(Json pista) async => SemanaDuelos.desde(await _llamar('duelos_proponer', {
        'p_cancion': {
          'video_id': pista['video_id'],
          'titulo': pista['titulo'],
          'artista': pista['artista'] ?? '',
          'artistas': pista['artistas'] ?? const [],
          'miniatura': pista['miniatura'] ?? '',
          'duracion': pista['duracion'] ?? 0,
        }
      }));
  Future<List<CampeonaPasada>> campeonas() async {
    final r = await _llamar('duelos_semanas_pasadas', {'p_cuantas': 8});
    return [
      for (final x in _l(r))
        if (x is Map && CancionJuego.desde(x['campeona']) != null) CampeonaPasada(_t(x['semana']), CancionJuego.desde(x['campeona'])!)
    ];
  }

  // ---------------------------------------------------------------- Retos y comunes
  Future<SemanaRetos?> retos() async => SemanaRetos.desde(await _llamar('retos_escucha_semana', const {}));
  Future<List<InsigniaJuego>> misInsignias() async =>
      [for (final i in _l(await _llamar('juegos_mis_insignias', const {}))) ?InsigniaJuego.desde(i)];
  Future<PendientesJuegos> pendientes() async => PendientesJuegos.desde(await _llamar('juegos_pendientes', const {}));
}

/// «7 de diciembre» desde «2026-12-07».
String fechaCorta(String iso) {
  const meses = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre',
    'noviembre', 'diciembre'];
  final d = DateTime.tryParse(iso);
  return d == null ? iso : '${d.day} de ${meses[d.month - 1]}';
}
