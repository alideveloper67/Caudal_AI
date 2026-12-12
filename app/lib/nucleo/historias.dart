import 'dart:async';

import 'coleccion.dart' show Json;
import 'dedicatorias.dart' show ControlFragmento;
import 'disenos.dart';
import 'nube.dart';
import 'perfil_social.dart' show Etiquetas, PersonaBreve;
import 'social.dart' show CancionFav;

/// Historias musicales de 24 horas (supabase/historias.sql): como las historias de Instagram, pero
/// cada una es una canción del buscador + el segundo donde empieza su fragmento (15 s) + la letra de
/// ese tramo + un texto y un emoji opcionales + un estilo de colores.
///
/// No se sube ningún video: el servidor solo guarda esos datos y cada teléfono la reproduce en vivo
/// (el audio del fragmento con el reproductor de siempre y la letra animada encima). Las reglas de
/// quién la ve son las de las notas (perfil_social.sql): amigos y, si el perfil es público y es mayor
/// de edad, cualquiera con sesión; nunca con bloqueo.
///
/// Aquí está todo lo que no dibuja: los modelos (tolerantes: un campo raro no rompe nada), la letra
/// del tramo, el orden en que se ven, la API y el sonido del fragmento (que pausa lo que suena y lo
/// devuelve al cerrar). Todo se prueba sin servidor ni audio.

String _s(Object? v, [String defecto = '']) => v == null ? defecto : '$v';
int _i(Object? v, [int defecto = 0]) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? defecto;
bool _b(Object? v, [bool defecto = false]) => v is bool ? v : (v == null ? defecto : '$v' == 'true');
DateTime? _f(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
Map<String, dynamic>? _mapa(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

// ============================================================ listas curadas

/// Las mismas listas que el servidor (historia_emojis, historia_estilos) y el escritorio.
class PaletaHistorias {
  PaletaHistorias._();

  static const emojis = ['💖', '🔥', '😍', '😂', '😮', '😢', '🙌', '🎶', '✨', '🌙', '🥳', '💫', '🎧', '💜', '😎', '🌈'];

  /// Los de las respuestas rápidas de antes. Ya no se enseñan (ahora hay me gusta y mensaje); se
  /// quedan por si algo de fuera los usa.
  static const reacciones = ['💖', '🔥', '😍', '😂', '😮', '😢', '🙌', '🎶'];

  /// «portada» usa los colores de la carátula; los 6 degradados son los de las dedicatorias y los 10
  /// nuevos (vinilo, neón…) tienen dibujo propio. La lista vive en [DisenosHistoria].
  static final List<String> estilos = DisenosHistoria.claves;

  /// Lo que dura el fragmento de cada historia si no se elige otra cosa.
  static const largo = Duration(seconds: 15);

  /// Las duraciones que se pueden elegir (como en Instagram). El servidor guarda la más cercana.
  static const largos = [5, 10, 15, 30, 60];

  /// La duración elegible más cercana a [s] segundos.
  static int largoValido(int s) =>
      largos.reduce((a, b) => (a - s).abs() <= (b - s).abs() ? a : b);

  static const maxTexto = 80;
  static const maxLineas = 30;
  static const maxInicio = 600;
  static const maxRespuesta = 300;

  /// Historias activas a la vez (el servidor manda igual).
  static const topeActivas = 10;

  /// Uno desconocido (de una app más nueva) cae a la carátula.
  static String estiloValido(Object? v) => DisenosHistoria.valido(v);

  static String? emojiValido(Object? v) {
    final t = '${v ?? ''}'.trim();
    return emojis.contains(t) ? t : null;
  }

  static String limpiarTexto(String t) {
    final limpio = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    // por letras de verdad (como cuenta el servidor): un emoji del teclado no se parte por la mitad
    final letras = limpio.runes;
    return letras.length <= maxTexto ? limpio : String.fromCharCodes(letras.take(maxTexto)).trimRight();
  }

  static String limpiarRespuesta(String t) {
    final limpio = t.replaceAll('\r', '').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return limpio.length <= maxRespuesta ? limpio : limpio.substring(0, maxRespuesta).trimRight();
  }
}

// ============================================================ la letra del tramo

/// Las líneas de la letra que caen en el fragmento, con su tiempo contado desde el inicio del
/// fragmento: `[(ms, texto), ...]`. La línea que ya se estaba cantando al empezar entra en 0. Como
/// mucho [PaletaHistorias.maxLineas]; sin líneas vacías.
List<(int, String)> letraDelTramo(List<(int, String)> lineas, int inicioSegundos,
    {Duration largo = PaletaHistorias.largo}) {
  final desde = inicioSegundos * 1000;
  final hasta = desde + largo.inMilliseconds;
  final orden = [
    for (final l in lineas)
      if (l.$2.trim().isNotEmpty) (l.$1, l.$2.replaceAll(RegExp(r'\s+'), ' ').trim())
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final res = <(int, String)>[];
  // la que sonaba al empezar (si empezó hace poco: una línea de hace 12 s ya no se está cantando)
  final previas = orden.where((l) => l.$1 <= desde && desde - l.$1 < 8000).toList();
  if (previas.isNotEmpty) res.add((0, previas.last.$2));
  for (final l in orden) {
    if (l.$1 > desde && l.$1 < hasta) res.add((l.$1 - desde, l.$2));
  }
  return [
    for (final l in res.take(PaletaHistorias.maxLineas))
      (l.$1, l.$2.length <= 120 ? l.$2 : l.$2.substring(0, 120).trimRight())
  ];
}

/// La línea que toca a los [ms] del fragmento (-1 si todavía no empieza ninguna).
int lineaActiva(List<(int, String)> letra, int ms) {
  var i = -1;
  for (var k = 0; k < letra.length; k++) {
    if (letra[k].$1 <= ms) {
      i = k;
    } else {
      break;
    }
  }
  return i;
}

/// Dónde empezar por defecto: cerca del estribillo (un tercio de la canción), pegado a una línea de
/// la letra si hay una cerca, y sin pasarse del final ni de los 10 minutos.
int inicioSugerido(int duracionSegundos, List<(int, String)> lineas, {int largo = 15}) {
  if (duracionSegundos <= largo + 5) return 0;
  final tope = (duracionSegundos - largo).clamp(0, PaletaHistorias.maxInicio);
  var objetivo = (duracionSegundos / 3).round();
  final cercanas = [for (final l in lineas) if ((l.$1 ~/ 1000 - objetivo).abs() <= 12) l.$1 ~/ 1000];
  if (cercanas.isNotEmpty) {
    cercanas.sort((a, b) => (a - objetivo).abs().compareTo((b - objetivo).abs()));
    objetivo = cercanas.first;
  }
  return objetivo.clamp(0, tope);
}

// ============================================================ modelos

/// Una historia musical.
class Historia {
  const Historia({
    required this.id,
    required this.cancion,
    this.inicio = 0,
    this.largo = PaletaHistorias.largo,
    this.texto = '',
    this.emoji,
    this.estilo = 'portada',
    this.letra = const [],
    this.creado,
    this.vence,
    this.esMia = false,
    this.vista = false,
    this.vistas,
    this.etiquetas = const [],
    this.original = 0,
    this.destacada = false,
  });

  final int id;

  /// Solo en las destacadas (supabase/historias_destacadas.sql): [id] es el de la historia destacada y
  /// [original] el de la historia de 24 h de la que salió (que puede ya no existir).
  final int original;

  /// Una historia guardada en una destacada: no caduca y no lleva vistas, me gusta ni respuestas.
  final bool destacada;
  final CancionFav cancion;

  /// Amigos etiquetados (solo los que quien mira puede ver).
  final List<PersonaBreve> etiquetas;

  /// Segundo de la canción donde empieza el fragmento.
  final int inicio;
  final Duration largo;
  final String texto;
  final String? emoji;
  final String estilo;

  /// La letra del tramo, con el tiempo contado desde el inicio del fragmento.
  final List<(int, String)> letra;
  final DateTime? creado;
  final DateTime? vence;
  final bool esMia;

  /// Ya la vi (las mías siempre cuentan como vistas).
  final bool vista;

  /// Solo en las mías: cuántas personas la vieron.
  final int? vistas;

  /// La canción lista para sonar.
  Json get pista => cancion.comoPista();

  /// Las horas que le quedan (0 si ya caducó o no se sabe).
  int horasRestantes([DateTime? ahora]) {
    final v = vence;
    if (v == null) return 0;
    final d = v.difference(ahora ?? DateTime.now());
    return d.isNegative ? 0 : (d.inMinutes / 60).ceil();
  }

  bool caducada([DateTime? ahora]) => vence != null && !vence!.isAfter(ahora ?? DateTime.now());

  static Historia? desde(Object? v) {
    final m = _mapa(v);
    if (m == null || _i(m['id']) <= 0) return null;
    final c = CancionFav.desde(m['cancion']);
    if (c == null || c.videoId.isEmpty) return null;
    final largo = _i(m['largo'], 15).clamp(5, 60);
    return Historia(
      id: _i(m['id']),
      cancion: c,
      inicio: _i(m['inicio']).clamp(0, PaletaHistorias.maxInicio),
      largo: Duration(seconds: largo),
      texto: _s(m['texto']),
      emoji: PaletaHistorias.emojiValido(m['emoji']),
      estilo: PaletaHistorias.estiloValido(m['estilo']),
      letra: [
        for (final x in (m['letra'] is List ? m['letra'] as List : const []))
          if (x is List && x.length >= 2 && '${x[1]}'.trim().isNotEmpty)
            (_i(x[0]).clamp(0, largo * 1000), '${x[1]}'.trim())
      ]..sort((a, b) => a.$1.compareTo(b.$1)),
      creado: _f(m['creado']),
      vence: _f(m['vence']),
      esMia: _b(m['es_mia']),
      vista: _b(m['vista']) || _b(m['es_mia']),
      vistas: m.containsKey('vistas') ? _i(m['vistas']) : null,
      etiquetas: PersonaBreve.lista(m['etiquetas']),
      original: _i(m['historia']),
      destacada: _b(m['destacada']),
    );
  }

  Historia conVista() => vista
      ? this
      : Historia(
          id: id, cancion: cancion, inicio: inicio, largo: largo, texto: texto, emoji: emoji, estilo: estilo,
          letra: letra, creado: creado, vence: vence, esMia: esMia, vista: true, vistas: vistas,
          etiquetas: etiquetas, original: original, destacada: destacada);
}

/// Las historias vigentes de una persona (en el orden en que las publicó).
class GrupoHistorias {
  const GrupoHistorias(
      {required this.persona, this.userId = '', this.esMio = false, this.historias = const [], this.titulo = '', this.clave = 0});

  final PersonaBreve persona;
  final String userId;
  final bool esMio;
  final List<Historia> historias;

  /// En las destacadas: el nombre de la colección (sale en el visor en lugar de «Tu historia») y su id.
  final String titulo;
  final int clave;

  String get usuario => persona.usuario;
  bool get vacio => historias.isEmpty;
  int get sinVer => historias.where((h) => !h.vista).length;

  /// ¿Hay alguna sin ver? (el aro de color; si no, gris)
  bool get haySinVer => sinVer > 0;

  /// Por dónde empezar: la primera sin ver o, si ya se vieron todas, la primera.
  int get primeraSinVer {
    final i = historias.indexWhere((h) => !h.vista);
    return i < 0 ? 0 : i;
  }

  static GrupoHistorias? desde(Object? v) {
    final m = _mapa(v);
    final p = PersonaBreve.desde(m);
    if (m == null || p == null) return null;
    return GrupoHistorias(
      persona: p,
      userId: _s(m['user_id']),
      esMio: _b(m['es_mio']),
      historias: [
        for (final x in (m['historias'] is List ? m['historias'] as List : const []))
          if (Historia.desde(x) case final h? when !h.caducada()) h
      ],
    );
  }

  GrupoHistorias conVista(int id) => GrupoHistorias(
      persona: persona, userId: userId, esMio: esMio, titulo: titulo, clave: clave,
      historias: [for (final h in historias) h.id == id ? h.conVista() : h]);

  GrupoHistorias sin(int id) => GrupoHistorias(
      persona: persona, userId: userId, esMio: esMio, titulo: titulo, clave: clave,
      historias: [for (final h in historias) if (h.id != id) h]);
}

/// Quién vio una historia mía (`vistas_historia`).
class VistasHistoria {
  const VistasHistoria({this.total = 0, this.personas = const [], this.sinNombre = 0});
  final int total;
  final List<(PersonaBreve, DateTime?)> personas;

  /// Los que la vieron pero no salen con nombre (no son amigos o esconden sus visitas).
  final int sinNombre;

  static VistasHistoria? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return VistasHistoria(
      total: _i(m['total']),
      sinNombre: _i(m['sin_nombre']),
      personas: [
        for (final x in (m['personas'] is List ? m['personas'] as List : const []))
          if (PersonaBreve.desde(x) case final p?) (p, _f((x as Map)['creado'])),
      ],
    );
  }

  /// «Nadie la ha visto todavía», «La vio 1 persona», «La vieron 5 personas».
  String get resumen => total == 0
      ? 'Nadie la ha visto todavía'
      : (total == 1 ? 'La vio 1 persona' : 'La vieron $total personas');

  /// «y 2 personas más que no salen con nombre».
  String get notaSinNombre => sinNombre <= 0
      ? ''
      : (sinNombre == 1
          ? 'Y 1 persona más que no sale con nombre (no es tu amiga o esconde sus visitas).'
          : 'Y $sinNombre personas más que no salen con nombre (no son tus amigos o esconden sus visitas).');
}

/// Los me gusta de una historia como los ve quien pregunta (`likes_historia`): si le di me gusta y,
/// solo en las mías, cuántos hay y quién los dio.
class MeGustaHistoria {
  const MeGustaHistoria({this.id = 0, this.esMia = false, this.meGusta = false, this.total, this.personas = const []});
  final int id;
  final bool esMia;
  final bool meGusta;

  /// Solo en las mías (null en las de otros: no se enseña).
  final int? total;
  final List<(PersonaBreve, DateTime?)> personas;

  static MeGustaHistoria? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return MeGustaHistoria(
      id: _i(m['id']),
      esMia: _b(m['es_mia']),
      meGusta: _b(m['me_gusta']),
      total: m.containsKey('total') ? _i(m['total']).clamp(0, 1 << 30) : null,
      personas: [
        for (final x in (m['personas'] is List ? m['personas'] as List : const []))
          if (PersonaBreve.desde(x) case final p?) (p, _f((x as Map)['creado'])),
      ],
    );
  }

  /// Con mi me gusta cambiado (antes de que conteste el servidor).
  MeGustaHistoria con(bool si) => MeGustaHistoria(id: id, esMia: esMia, meGusta: si, total: total, personas: personas);

  /// «A nadie le gustó todavía», «Le gustó a 1 persona», «Le gustó a 5 personas».
  String get resumen {
    final n = total ?? 0;
    return n == 0 ? 'A nadie le gustó todavía' : (n == 1 ? 'Le gustó a 1 persona' : 'Le gustó a $n personas');
  }
}

/// Una respuesta a una historia que llegó por el chat: la tarjeta de la canción lleva dentro la
/// clave `historia` (el texto va en el mensaje siguiente).
class RespuestaHistoria {
  RespuestaHistoria._();
  static const clave = 'historia';

  static bool es(Json? pista) => pista?[clave] is Map;

  /// El fragmento al que respondió (segundo de inicio), o 0.
  static int inicio(Json pista) => _i((pista[clave] as Map?)?['inicio']).clamp(0, PaletaHistorias.maxInicio);

  /// El texto que tenía la historia (puede estar vacío).
  static String texto(Json pista) => _s((pista[clave] as Map?)?['texto']);

  /// La misma canción sin la marca: lo que suena o se guarda.
  static Json pistaLimpia(Json pista) => {for (final e in pista.entries) if (e.key != clave) e.key: e.value};
}

// ============================================================ el orden en que se ven

/// Por dónde va el visor: qué persona ([grupo]) y qué historia de esa persona ([indice]). Al acabar
/// las de una persona pasa a la siguiente; al acabar todas, [siguiente] devuelve false (se cierra).
class SecuenciaHistorias {
  SecuenciaHistorias(List<GrupoHistorias> grupos, {int grupo = 0, int? indice})
      : grupos = [for (final g in grupos) if (!g.vacio) g] {
    if (this.grupos.isEmpty) return;
    var gi = grupo.clamp(0, grupos.length - 1);
    // el índice pedido es de la lista original; si ese grupo venía vacío, se busca el siguiente
    final pedido = grupos[gi];
    gi = this.grupos.indexOf(pedido);
    if (gi < 0) gi = 0;
    this.grupo = gi;
    this.indice = (indice ?? this.grupos[gi].primeraSinVer).clamp(0, this.grupos[gi].historias.length - 1);
  }

  final List<GrupoHistorias> grupos;
  int grupo = 0;
  int indice = 0;

  bool get vacia => grupos.isEmpty;
  GrupoHistorias get actualGrupo => grupos[grupo];
  Historia get actual => actualGrupo.historias[indice];

  /// Pasar a la siguiente. False si ya no hay más (el visor se cierra).
  bool siguiente() {
    if (vacia) return false;
    if (indice + 1 < actualGrupo.historias.length) {
      indice++;
      return true;
    }
    if (grupo + 1 < grupos.length) {
      grupo++;
      indice = actualGrupo.primeraSinVer;
      return true;
    }
    return false;
  }

  /// Volver a la anterior (en la primera de todas se queda donde está y devuelve false).
  bool anterior() {
    if (vacia) return false;
    if (indice > 0) {
      indice--;
      return true;
    }
    if (grupo > 0) {
      grupo--;
      indice = actualGrupo.historias.length - 1;
      return true;
    }
    return false;
  }

  /// Saltar a la persona siguiente (deslizar a un lado).
  bool siguientePersona() {
    if (grupo + 1 >= grupos.length) return false;
    grupo++;
    indice = actualGrupo.primeraSinVer;
    return true;
  }

  bool anteriorPersona() {
    if (grupo <= 0) return false;
    grupo--;
    indice = actualGrupo.primeraSinVer;
    return true;
  }

  /// Marca la actual como vista (para el aro de la fila).
  void marcarVista() {
    if (vacia) return;
    grupos[grupo] = actualGrupo.conVista(actual.id);
  }

  /// Quita la actual (al borrarla). False si ya no queda nada que ver.
  bool quitarActual() {
    if (vacia) return false;
    final g = actualGrupo.sin(actual.id);
    if (g.vacio) {
      grupos.removeAt(grupo);
      if (grupos.isEmpty) return false;
      if (grupo >= grupos.length) grupo = grupos.length - 1;
      indice = actualGrupo.primeraSinVer;
      return true;
    }
    grupos[grupo] = g;
    if (indice >= g.historias.length) indice = g.historias.length - 1;
    return true;
  }
}

// ============================================================ la API

/// Llama a las funciones de supabase/historias.sql. Si el servidor aún no tiene el archivo aplicado,
/// las lecturas devuelven nulo o vacío y la pantalla sigue como siempre (nada se rompe).
class HistoriasApi {
  HistoriasApi(this._llamar);
  factory HistoriasApi.de(Sesion sesion) => HistoriasApi(sesion.rpc);

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  Future<dynamic> _rpc(String nombre, [Map<String, dynamic> p = const {}]) => _llamar(nombre, p);

  Future<dynamic> _leer(String nombre, [Map<String, dynamic> p = const {}]) async {
    try {
      return await _rpc(nombre, p);
    } on SinConexion {
      rethrow;
    } on ErrorNube {
      return null;
    }
  }

  static String _u(String usuario) => usuario.trim().replaceFirst('@', '').toLowerCase();

  /// Las de una persona (null si no se pueden ver).
  Future<GrupoHistorias?> de(String usuario) async => GrupoHistorias.desde(await _leer('historias_de', {'p_usuario': _u(usuario)}));

  /// Las mías primero y luego las de mis amigos (solo personas con alguna vigente).
  Future<List<GrupoHistorias>> amigos() async {
    final r = await _leer('historias_amigos');
    return [for (final x in (r is List ? r : const [])) if (GrupoHistorias.desde(x) case final g? when !g.vacio) g];
  }

  Future<Historia?> publicar({
    required CancionFav cancion,
    required int inicio,
    String texto = '',
    String? emoji,
    String estilo = 'portada',
    List<(int, String)> letra = const [],
    List<String> etiquetas = const [],
    int largo = 15,
  }) async {
    // Solo se manda p_etiquetas si hay alguna: así sigue funcionando contra un servidor viejo.
    final et = Etiquetas.limpiar(etiquetas, Etiquetas.maxHistoria);
    return Historia.desde(await _rpc('publicar_historia', {
        'p_cancion': cancion.toJson(),
        'p_inicio': inicio.clamp(0, PaletaHistorias.maxInicio),
        'p_texto': PaletaHistorias.limpiarTexto(texto),
        'p_emoji': PaletaHistorias.emojiValido(emoji),
        'p_estilo': PaletaHistorias.estiloValido(estilo),
        'p_letra': [for (final l in letra.take(PaletaHistorias.maxLineas)) [l.$1, l.$2]],
        if (et.isNotEmpty) 'p_etiquetas': et,
        // solo si no es la de siempre: así un servidor viejo (sin p_largo) sigue aceptándola
        if (largo != 15) 'p_largo': PaletaHistorias.largoValido(largo),
      }));
  }

  Future<bool> borrar(int id) async => await _rpc('borrar_historia', {'p_id': id}) == true;

  /// Anotar que la vi: nunca lanza (no debe estorbar a nadie).
  Future<void> ver(int id) async {
    try {
      await _rpc('ver_historia', {'p_id': id});
    } catch (_) {}
  }

  Future<VistasHistoria?> vistas(int id) async => VistasHistoria.desde(await _leer('vistas_historia', {'p_id': id}));

  /// Los me gusta de una historia (likes_respuestas.sql). Null si no se puede ver o si el servidor
  /// aún no tiene la función: entonces el corazón no se enseña. Nunca lanza.
  Future<MeGustaHistoria?> likes(int id) async {
    try {
      return MeGustaHistoria.desde(await _rpc('likes_historia', {'p_id': id}));
    } catch (_) {
      return null;
    }
  }

  /// Dar ([si]) o quitar el me gusta. Lanza si no se pudo (la pantalla lo deja como estaba).
  Future<MeGustaHistoria?> meGusta(int id, bool si) async =>
      MeGustaHistoria.desde(await _rpc('me_gusta_historia', {'p_id': id, 'p_si': si}));

  /// Responder con un mensaje: llega por el chat. Devuelve el id del chat.
  Future<String> responder(int id, String texto) async {
    final r = _mapa(await _rpc('responder_historia', {'p_id': id, 'p_texto': PaletaHistorias.limpiarRespuesta(texto)}));
    return _s(r?['chat']);
  }
}

// ============================================================ el sonido del fragmento

/// Lo que hace falta del reproductor para sonar una historia sin pisar lo que suena. Además de lo de
/// las dedicatorias ([ControlFragmento]): reanudar, saber si algo suena o carga, y guardar/devolver la
/// cola como estaba.
class ControlHistoria {
  const ControlHistoria({
    required this.fragmento,
    required this.ocupado,
    required this.reanudar,
    required this.tomarCola,
    required this.devolverCola,
    this.disponible,
  });

  final ControlFragmento fragmento;

  /// ¿Suena o está cargando algo?
  final bool Function() ocupado;
  final Future<void> Function() reanudar;

  /// Una foto de la cola (lo que sonaba, dónde iba y lo que venía). Null si no había nada.
  final Object? Function() tomarCola;

  /// Deja la cola como en la foto; si [seguir], vuelve a sonar desde donde iba.
  final Future<void> Function(Object foto, bool seguir) devolverCola;

  /// ¿Se puede sonar aquí? (p. ej. no mientras suena en la tele). Null = siempre.
  final bool Function()? disponible;
}

/// Suena los fragmentos de las historias con el reproductor de la app. Al abrir el visor guarda lo que
/// sonaba (y lo pausa); al cerrar lo devuelve tal cual y, si sonaba, sigue sonando desde donde iba.
/// Si la persona pone otra cosa mientras ve historias, ya no se mete. Nunca lanza.
class SonidoHistorias {
  SonidoHistorias(this.control,
      {this.paso = const Duration(milliseconds: 200), this.esperaMaxima = const Duration(seconds: 12)});

  final ControlHistoria control;
  final Duration paso;
  final Duration esperaMaxima;

  Object? _foto;
  bool _sonaba = false;
  bool _abierto = false;
  bool _tocamos = false;
  int _gen = 0;
  final Set<String> _nuestras = {};

  bool get abierto => _abierto;

  /// ¿Sonaba algo al abrir? (lo que se devuelve al cerrar)
  bool get sonaba => _sonaba;

  String _clave(Json? p) => '${p?['clave'] ?? p?['video_id'] ?? ''}';
  bool get _esNuestra => _nuestras.contains(_clave(control.fragmento.actual()));
  bool get _puede => control.disponible?.call() ?? true;

  /// Al abrir el visor (o el creador): foto de la cola y pausa de lo que suene.
  Future<void> abrir() async {
    if (_abierto) return;
    _abierto = true;
    _tocamos = false;
    try {
      _foto = control.tomarCola();
      _sonaba = control.ocupado();
      if (_sonaba && _puede) await control.fragmento.pausar();
    } catch (_) {}
  }

  /// Suena el fragmento de [h]. Devuelve true cuando de verdad suena (ya en su segundo de inicio);
  /// false si no se pudo (sin red, otra cosa sonando, se pasó a otra historia, en la tele).
  Future<bool> sonar(Historia h) => sonarPista(h.pista, h.inicio);

  /// Lo mismo con una canción cualquiera desde su segundo [inicio] (el modo «Descubrir» lo usa con sus
  /// fragmentos de 15 s).
  Future<bool> sonarPista(Json pista, int inicio) async {
    if (!_abierto || !_puede) return false;
    final gen = ++_gen;
    try {
      final mia = _clave(pista);
      _nuestras.add(mia);
      _tocamos = true;
      final f = control.fragmento;
      // si ya suena esa misma canción (otra historia con la misma), solo se mueve al inicio
      if (!(_clave(f.actual()) == mia && f.sonando())) await f.reproducir(pista);
      var esperado = Duration.zero;
      while (!(f.sonando() && _clave(f.actual()) == mia)) {
        if (gen != _gen || esperado >= esperaMaxima) return false;
        await Future<void>.delayed(paso);
        esperado += paso;
      }
      if (gen != _gen) return false;
      await _irAlInicio(f, inicio, gen);
      return gen == _gen;
    } catch (_) {
      return false;
    }
  }

  /// Salta al segundo [inicio] y comprueba que de verdad quedó ahí. Una canción recién puesta a veces
  /// aún no admite saltos (o sigue con la duración de la anterior): el salto se perdía y la historia
  /// sonaba desde el principio. Se repite hasta que la posición cuadra (unos 3 s como mucho).
  Future<void> _irAlInicio(ControlFragmento f, int inicio, int gen) async {
    if (inicio <= 0) return;
    final objetivo = Duration(seconds: inicio);
    var esperas = 0;
    for (var intento = 0; intento < 8;) {
      if (gen != _gen) return;
      final dur = f.duracion();
      // pasado el final de la canción no se salta (si la duración aún es la de la anterior, se espera
      // a que llegue la de verdad, unos 3 s como mucho)
      if (dur > Duration.zero && inicio >= dur.inSeconds - 1) {
        if (++esperas > 15) return;
        await Future<void>.delayed(paso);
        continue;
      }
      intento++;
      await f.buscar(objetivo);
      final pos = f.posicion;
      if (pos == null) return; // sin forma de comprobarlo: un salto, como siempre
      await Future<void>.delayed(paso * 2);
      if (gen != _gen) return;
      if ((pos() - objetivo).inMilliseconds.abs() < 2500) return;
    }
  }

  /// Mantener pulsado: pausa (solo si lo que suena es la historia).
  Future<void> pausar() async {
    try {
      if (_esNuestra && control.fragmento.sonando()) await control.fragmento.pausar();
    } catch (_) {}
  }

  Future<void> reanudar() async {
    try {
      if (_esNuestra && !control.fragmento.sonando()) await control.reanudar();
    } catch (_) {}
  }

  /// Corta lo que se esté esperando (al pasar de historia) sin tocar el audio.
  void soltar() => _gen++;

  /// Al cerrar: si lo que suena sigue siendo una historia, se devuelve la cola de antes (y sigue
  /// sonando si sonaba); si no había nada, el fragmento queda en pausa. Si la persona puso otra cosa,
  /// no se toca nada.
  Future<void> cerrar() async {
    if (!_abierto) return;
    _abierto = false;
    _gen++;
    try {
      if (!_tocamos) {
        // no llegó a sonar ninguna historia: lo de antes sigue como estaba (si se pausó, vuelve)
        if (_sonaba && _puede) await control.reanudar();
        return;
      }
      if (!_esNuestra) return;
      final foto = _foto;
      if (foto != null) {
        await control.devolverCola(foto, _sonaba);
      } else if (control.fragmento.sonando()) {
        await control.fragmento.pausar();
      }
    } catch (_) {
    } finally {
      _foto = null;
      _nuestras.clear();
    }
  }
}
