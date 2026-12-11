import 'dart:ui' show Color;

import 'package:shared_preferences/shared_preferences.dart';

import 'cosmeticos.dart';
import 'disenos.dart';
import 'nube.dart';
import 'social.dart';

/// Lo social del perfil que es para TODOS (supabase/perfil_social.sql): notas musicales de 24 horas,
/// canción de presentación, racha, vitrina musical, estado de ánimo, mural de canciones dedicadas,
/// visitas y «quién te escuchó», el perfil completo (Aro Caudal) y el cumpleaños.
///
/// El servidor manda (privacidad, bloqueos, menores, topes); aquí solo se pregunta, se convierte en
/// objetos tolerantes (un campo raro no rompe nada) y se guardan un par de preferencias del teléfono.

String _s(Object? v, [String defecto = '']) => v == null ? defecto : '$v';
int _i(Object? v, [int defecto = 0]) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? defecto;
bool _b(Object? v, [bool defecto = false]) => v is bool ? v : (v == null ? defecto : '$v' == 'true');
DateTime? _f(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
Map<String, dynamic>? _mapa(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

// ============================================================ paletas curadas

/// Las mismas listas que el servidor (perfil_animo_emojis, perfil_animo_colores, nota_emojis).
/// Un solo punto de código por emoji: así la comparación es exacta en todas las plataformas.
class PaletaPerfil {
  PaletaPerfil._();

  static const emojisAnimo = ['😊', '😌', '🥰', '🔥', '😴', '😢', '🤩', '😎', '🥳', '🎧', '💭', '🌙', '💪', '🫶', '🤘', '🌈'];

  /// Cómo se lee cada ánimo (para lectores de pantalla y la tarjeta).
  static const nombresAnimo = {
    '😊': 'Contento', '😌': 'Tranquilo', '🥰': 'Enamorado', '🔥': 'Con todo', '😴': 'Con sueño',
    '😢': 'Nostálgico', '🤩': 'Emocionado', '😎': 'Relajado', '🥳': 'De fiesta', '🎧': 'En mi mundo',
    '💭': 'Pensativo', '🌙': 'Noche tranquila', '💪': 'Motivado', '🫶': 'Agradecido', '🤘': 'Rockero',
    '🌈': 'Feliz',
  };

  static const coloresAnimo = <(String, String)>[
    ('Rosa', '#FF5C8A'), ('Coral', '#FF7A45'), ('Oro', '#FFC857'), ('Menta', '#7CFFB2'),
    ('Cian', '#22D3EE'), ('Azul', '#4DA8FF'), ('Lila', '#A78BFA'), ('Fucsia', '#FF4DD2'),
  ];

  static const emojisNota = ['💖', '🔥', '😍', '😂', '😮', '😢', '🙌', '🎶'];

  /// Cómo se guarda un me gusta a una nota (la tabla de reacciones de siempre).
  static const emojiMeGusta = '💖';

  /// Letras que admite el texto de una nota (el servidor corta igual).
  static const maxTextoNota = 60;

  /// Letras del mensaje de una canción en el mural.
  static const maxMensajeMural = 140;

  /// Cuánto suena el fragmento de la canción de presentación.
  static const duracionPresentacion = Duration(seconds: 15);

  static String? colorAnimo(Object? v) {
    final t = '${v ?? ''}'.trim().toUpperCase();
    for (final c in coloresAnimo) {
      if (c.$2 == t) return t;
    }
    return null;
  }

  static Color colorDe(String hex) =>
      Social.colorDe(hex) ?? Color(int.parse('FF${coloresAnimo.first.$2.substring(1)}', radix: 16));
}

// ============================================================ modelos

/// Alguien que aparece en una lista (quién reaccionó, quién visitó, quién escribió en el mural).
class PersonaBreve {
  const PersonaBreve({required this.usuario, this.nombre = '', this.fotoUrl = '', this.marco = Cosmeticos.ninguno});
  final String usuario;
  final String nombre;
  final String fotoUrl;
  final String marco;

  String get visible => nombre.trim().isNotEmpty ? nombre.trim() : usuario;

  static PersonaBreve? desde(Object? v) {
    final m = _mapa(v);
    if (m == null || _s(m['usuario']).isEmpty) return null;
    return PersonaBreve(
      usuario: _s(m['usuario']),
      nombre: _s(m['nombre']),
      fotoUrl: _s(m['foto_url']),
      marco: Cosmeticos.marco(m['marco']),
    );
  }

  /// Una lista de personas ([{usuario, nombre, foto_url}]), tolerante: lo que no sea una persona se
  /// salta, sin repetidos; si no viene nada, vacía. Así llegan las etiquetas de historias y notas.
  static List<PersonaBreve> lista(Object? v) {
    final vistos = <String>{};
    return [
      for (final x in (v is List ? v : const []))
        if (PersonaBreve.desde(x) case final p? when vistos.add(p.usuario.toLowerCase())) p,
    ];
  }
}

/// Etiquetar amigos en historias y notas (supabase/etiquetas_y_respuestas.sql). El servidor solo guarda
/// amigos sin bloqueo y hasta el tope; aquí se limpia la lista antes de mandarla.
class Etiquetas {
  Etiquetas._();

  /// Tope de etiquetas por historia y por nota (los mismos que el servidor).
  static const maxHistoria = 10;
  static const maxNota = 5;

  /// Nombres de usuario sin «@», en minúsculas, sin vacíos ni repetidos y hasta [tope].
  static List<String> limpiar(Iterable<String> usuarios, int tope) {
    final salida = <String>[];
    for (final u in usuarios) {
      final x = u.trim().replaceFirst('@', '').toLowerCase();
      if (x.isEmpty || salida.contains(x)) continue;
      salida.add(x);
      if (salida.length >= tope) break;
    }
    return salida;
  }

  /// «con @beto, @caro y @dani» (vacío si no hay nadie).
  static String frase(List<PersonaBreve> personas) {
    if (personas.isEmpty) return '';
    final u = [for (final p in personas) '@${p.usuario}'];
    final lista = u.length == 1 ? u.first : '${u.sublist(0, u.length - 1).join(', ')} y ${u.last}';
    return 'con $lista';
  }
}

class ReaccionNota {
  const ReaccionNota({required this.persona, required this.emoji});
  final PersonaBreve persona;
  final String emoji;
}

/// Una nota musical: una canción y un texto corto que duran 24 horas.
class NotaMusical {
  const NotaMusical({
    required this.id,
    required this.cancion,
    this.texto = '',
    this.creado,
    this.vence,
    this.esMia = false,
    this.miReaccion,
    this.totalReacciones = 0,
    this.reacciones = const [],
    this.autor,
    this.autorId = '',
    this.etiquetas = const [],
    this.estilo = DisenosNota.porDefecto,
  });

  final int id;
  final CancionFav cancion;
  final String texto;

  /// El diseño de la burbuja (ver [DisenosNota]); uno desconocido cae a «clasica».
  final String estilo;

  /// Amigos etiquetados (solo los que quien mira puede ver).
  final List<PersonaBreve> etiquetas;
  final DateTime? creado;
  final DateTime? vence;
  final bool esMia;
  final String? miReaccion;
  final int totalReacciones;

  /// Solo en la mía: quién reaccionó y con qué.
  final List<ReaccionNota> reacciones;

  /// En la fila de notas de amigos: de quién es.
  final PersonaBreve? autor;
  final String autorId;

  /// Las horas que le quedan (0 si ya venció o no se sabe).
  int horasRestantes([DateTime? ahora]) {
    final v = vence;
    if (v == null) return 0;
    final d = v.difference(ahora ?? DateTime.now());
    return d.isNegative ? 0 : (d.inMinutes / 60).ceil();
  }

  static NotaMusical? desde(Object? v) {
    final m = _mapa(v);
    if (m == null || _i(m['id']) <= 0) return null;
    final c = CancionFav.desde(m['cancion']);
    if (c == null || c.videoId.isEmpty) return null;
    final mi = _s(m['mi_reaccion']);
    return NotaMusical(
      id: _i(m['id']),
      cancion: c,
      texto: _s(m['texto']),
      creado: _f(m['creado']),
      vence: _f(m['vence']),
      esMia: _b(m['es_mia']),
      miReaccion: mi.isEmpty ? null : mi,
      totalReacciones: _i(m['total_reacciones']),
      reacciones: [
        for (final x in (m['reacciones'] is List ? m['reacciones'] as List : const []))
          if (PersonaBreve.desde(x) case final p?) ReaccionNota(persona: p, emoji: _s((x as Map)['emoji'])),
      ],
      autor: PersonaBreve.desde(m),
      autorId: _s(m['user_id']),
      etiquetas: PersonaBreve.lista(m['etiquetas']),
      estilo: DisenosNota.valido(m['estilo']),
    );
  }

  NotaMusical conReaccion(String? emoji, int total) => NotaMusical(
        id: id, cancion: cancion, texto: texto, creado: creado, vence: vence, esMia: esMia,
        miReaccion: emoji, totalReacciones: total, reacciones: reacciones, autor: autor, autorId: autorId,
        etiquetas: etiquetas, estilo: estilo,
      );

  /// ¿Le di me gusta? (una reacción vieja con cualquier emoji también cuenta).
  bool get meGusta => miReaccion != null;

  /// Cuántos me gusta tiene (lo ve su dueño).
  int get totalMeGusta => totalReacciones;

  /// La nota con mi me gusta puesto o quitado (para pintarlo antes de que conteste el servidor).
  NotaMusical conMeGusta(bool si) => si == meGusta
      ? this
      : conReaccion(si ? PaletaPerfil.emojiMeGusta : null, (totalReacciones + (si ? 1 : -1)).clamp(0, 1 << 20));
}

/// La respuesta a una nota que llegó por el chat: la tarjeta de la canción lleva dentro la clave
/// `nota` (el texto va en el mensaje siguiente). Igual que [RespuestaHistoria] en las historias.
class RespuestaNota {
  RespuestaNota._();
  static const clave = 'nota';

  static bool es(Map<String, dynamic>? pista) => pista?[clave] is Map;

  /// El texto que tenía la nota (puede estar vacío).
  static String texto(Map<String, dynamic> pista) => _s((pista[clave] as Map?)?['texto']);

  /// La misma canción sin la marca: lo que suena o se guarda.
  static Map<String, dynamic> pistaLimpia(Map<String, dynamic> pista) =>
      {for (final e in pista.entries) if (e.key != clave) e.key: e.value};

  /// La tarjeta que se manda por el chat (la usa el camino de reserva, sin responder_nota).
  static Map<String, dynamic> tarjeta(NotaMusical n) => {
        'tipo': 'pista',
        'clave': 'yt:${n.cancion.videoId}',
        'video_id': n.cancion.videoId,
        'titulo': n.cancion.titulo,
        'artista': n.cancion.artista,
        'miniatura': n.cancion.miniatura,
        clave: {'id': n.id, 'texto': n.texto},
      };

  /// Limpia lo que se escribe (como mucho 300 letras, sin saltos de más).
  static String limpiar(String t) {
    final l = t.replaceAll('\r', '').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return l.length <= 300 ? l : l.substring(0, 300).trimRight();
  }
}

/// ¿El error dice que esa función todavía no está en el servidor? (PostgREST responde 404 cuando falta
/// una RPC: el SQL nuevo aún no se aplicó).
bool faltaEnServidor(Object e) =>
    e is ErrorNube && e is! SinConexion && (e.mensaje.contains('(404)') || e.mensaje.toLowerCase().contains('could not find'));

/// La canción que suena (un fragmento) al abrir el perfil.
class Presentacion {
  const Presentacion({required this.cancion, this.inicio = 0, this.dePortada = false});
  final CancionFav cancion;

  /// Segundo donde empieza el fragmento (0 a 600).
  final int inicio;

  /// No la eligió: es la canción de su portada de donador.
  final bool dePortada;

  static const maxInicio = 600;

  static Presentacion? desde(Object? v) {
    final m = _mapa(v);
    final c = CancionFav.desde(m);
    if (m == null || c == null || c.videoId.isEmpty) return null;
    return Presentacion(cancion: c, inicio: _i(m['inicio']).clamp(0, maxInicio), dePortada: _b(m['de_portada']));
  }

  Map<String, Object?> aJson() => {...cancion.toJson(), 'inicio': inicio.clamp(0, maxInicio)};
}

class Racha {
  const Racha({this.actual = 0, this.record = 0});
  final int actual;
  final int record;

  static Racha? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    final a = _i(m['actual']).clamp(0, 100000);
    return Racha(actual: a, record: _i(m['record']).clamp(a, 100000));
  }

  /// «1 día seguido», «12 días seguidos».
  String get texto => actual == 1 ? '1 día seguido' : '$actual días seguidos';
}

class Animo {
  const Animo({required this.emoji, required this.color});
  final String emoji;

  /// «#RRGGBB» de la paleta.
  final String color;

  Color get tono => PaletaPerfil.colorDe(color);
  String get nombre => PaletaPerfil.nombresAnimo[emoji] ?? 'Mi ánimo';

  static Animo? desde(Object? v) {
    final m = _mapa(v);
    final e = _s(m?['emoji']);
    if (m == null || !PaletaPerfil.emojisAnimo.contains(e)) return null;
    return Animo(emoji: e, color: PaletaPerfil.colorAnimo(m['color']) ?? PaletaPerfil.coloresAnimo.first.$2);
  }
}

/// Una pieza de la vitrina musical: una canción fija o una lista propia.
class PiezaVitrina {
  const PiezaVitrina.cancion(CancionFav this.cancion)
      : esLista = false, listaId = '', nombre = '', total = 0, miniatura = '', publica = true;
  const PiezaVitrina.lista({required this.listaId, this.nombre = '', this.total = 0, this.miniatura = '', this.publica = true})
      : esLista = true, cancion = null;

  final bool esLista;
  final CancionFav? cancion;
  final String listaId;
  final String nombre;
  final int total;
  final String miniatura;
  final bool publica;

  String get titulo => esLista ? (nombre.isEmpty ? 'Lista' : nombre) : cancion!.titulo;
  String get detalle => esLista ? (total == 1 ? '1 canción' : '$total canciones') : cancion!.artista;
  String get imagen => esLista ? miniatura : cancion!.miniatura;
  String get clave => esLista ? 'l:$listaId' : 'c:${cancion!.videoId}';

  static PiezaVitrina? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    if (m['tipo'] == 'lista') {
      final id = _s(m['id']);
      if (id.isEmpty) return null;
      return PiezaVitrina.lista(
          listaId: id, nombre: _s(m['nombre']), total: _i(m['total']), miniatura: _s(m['miniatura']),
          publica: _b(m['publica'], true));
    }
    final c = CancionFav.desde(m);
    return c == null || c.videoId.isEmpty ? null : PiezaVitrina.cancion(c);
  }

  /// Lo que se manda a `guardar_perfil_social` (el servidor completa el resto).
  Map<String, Object?> aJson() =>
      esLista ? {'tipo': 'lista', 'id': listaId} : {'tipo': 'cancion', ...cancion!.toJson()};
}

/// Los pasos de «completa tu perfil», en el orden en que se enseñan.
class PasosPerfil {
  const PasosPerfil(this.hechos);
  final Map<String, bool> hechos;

  static const orden = ['foto', 'descripcion', 'nota', 'vitrina', 'presentacion', 'animo'];
  static const nombres = {
    'foto': 'Foto de perfil',
    'descripcion': 'Descripción',
    'nota': 'Una nota musical',
    'vitrina': 'Tu vitrina',
    'presentacion': 'Canción de presentación',
    'animo': 'Tu ánimo',
  };

  static PasosPerfil? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return PasosPerfil({for (final k in orden) k: _b(m[k])});
  }

  bool hecho(String paso) => hechos[paso] ?? false;
  int get listos => orden.where(hecho).length;

  /// 0 a 100, redondeado.
  int get porcentaje => (listos * 100 / orden.length).round();
  bool get completo => listos == orden.length;
  String? get siguiente => orden.where((p) => !hecho(p)).firstOrNull;

  PasosPerfil con(String paso, [bool listo = true]) => PasosPerfil({...hechos, paso: listo});
}

/// Todo lo social de un perfil (`perfil_social`).
class PerfilSocial {
  const PerfilSocial({
    this.esMio = false,
    this.nota,
    this.presentacion,
    this.racha,
    this.animo,
    this.vitrina = const [],
    this.muralAbierto = true,
    this.puedoEscribirMural = false,
    this.cumpleHoy = false,
    this.completo = false,
    this.aro = false,
    this.pasos,
    this.ocultarVisitas = false,
    this.usarAroCompleto = true,
    this.suenaSola = false,
    this.duenoPremium = false,
    this.amigos,
  });

  final bool esMio;
  final NotaMusical? nota;
  final Presentacion? presentacion;
  final Racha? racha;
  final Animo? animo;
  final List<PiezaVitrina> vitrina;
  final bool muralAbierto;
  final bool puedoEscribirMural;
  final bool cumpleHoy;

  /// Completó el perfil alguna vez (el Aro Caudal es suyo para siempre).
  final bool completo;

  /// Lleva puesto el Aro Caudal.
  final bool aro;

  /// Solo en el mío.
  final PasosPerfil? pasos;
  final bool ocultarVisitas;
  final bool usarAroCompleto;

  /// ¿Puede sonar sola la presentación al abrir el perfil? Solo si el DUEÑO tiene beneficios de donador y no es
  /// el mío (lo decide el servidor: supabase/perfil_v2.sql). Sin esa clave (base sin actualizar), nunca suena sola.
  final bool suenaSola;

  /// El dueño del perfil tiene beneficios de donador ahora.
  final bool duenoPremium;

  /// Cuántos amigos tiene (null si la base aún no lo cuenta).
  final int? amigos;

  static const vacio = PerfilSocial();

  static PerfilSocial? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return PerfilSocial(
      esMio: _b(m['es_mio']),
      nota: NotaMusical.desde(m['nota']),
      presentacion: Presentacion.desde(m['presentacion']),
      racha: Racha.desde(m['racha']),
      animo: Animo.desde(m['animo']),
      vitrina: [for (final x in (m['vitrina'] is List ? m['vitrina'] as List : const [])) ?PiezaVitrina.desde(x)]
          .take(3)
          .toList(),
      muralAbierto: _b(m['mural_abierto'], true),
      puedoEscribirMural: _b(m['puedo_escribir_mural']),
      cumpleHoy: _b(m['cumple_hoy']),
      completo: _b(m['completo']),
      aro: _b(m['aro']),
      pasos: PasosPerfil.desde(m['pasos']),
      ocultarVisitas: _b(m['ocultar_visitas']),
      usarAroCompleto: _b(m['usar_aro_completo'], true),
      suenaSola: _b(m['suena_sola']),
      duenoPremium: _b(m['dueno_premium']),
      amigos: m['amigos'] is num ? (m['amigos'] as num).toInt().clamp(0, 1 << 30) : null,
    );
  }

  PerfilSocial copiar({Object? nota = _igual, PasosPerfil? pasos}) => PerfilSocial(
        esMio: esMio,
        nota: identical(nota, _igual) ? this.nota : nota as NotaMusical?,
        presentacion: presentacion, racha: racha, animo: animo, vitrina: vitrina, muralAbierto: muralAbierto,
        puedoEscribirMural: puedoEscribirMural, cumpleHoy: cumpleHoy, completo: completo, aro: aro,
        pasos: pasos ?? this.pasos, ocultarVisitas: ocultarVisitas, usarAroCompleto: usarAroCompleto,
        suenaSola: suenaSola, duenoPremium: duenoPremium, amigos: amigos,
      );

  static const Object _igual = Object();
}

/// Una canción dedicada en el mural.
class EntradaMural {
  const EntradaMural({
    required this.id,
    required this.cancion,
    required this.autor,
    this.mensaje = '',
    this.deCumple = false,
    this.creado,
    this.esMia = false,
    this.puedoBorrar = false,
  });

  final int id;
  final CancionFav cancion;
  final PersonaBreve autor;
  final String mensaje;
  final bool deCumple;
  final DateTime? creado;
  final bool esMia;
  final bool puedoBorrar;

  static EntradaMural? desde(Object? v) {
    final m = _mapa(v);
    if (m == null || _i(m['id']) <= 0) return null;
    final c = CancionFav.desde(m['cancion']);
    final a = PersonaBreve.desde(m['autor']);
    if (c == null || c.videoId.isEmpty || a == null) return null;
    return EntradaMural(
      id: _i(m['id']),
      cancion: c,
      autor: a,
      mensaje: _s(m['mensaje']),
      deCumple: _b(m['de_cumple']),
      creado: _f(m['creado']),
      esMia: _b(m['es_mia']),
      puedoBorrar: _b(m['puedo_borrar']),
    );
  }
}

class Mural {
  const Mural({this.abierto = true, this.puedoEscribir = false, this.cumpleHoy = false, this.entradas = const []});
  final bool abierto;
  final bool puedoEscribir;
  final bool cumpleHoy;
  final List<EntradaMural> entradas;

  static Mural? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return Mural(
      abierto: _b(m['abierto'], true),
      puedoEscribir: _b(m['puedo_escribir']),
      cumpleHoy: _b(m['cumple_hoy']),
      entradas: [for (final x in (m['entradas'] is List ? m['entradas'] as List : const [])) ?EntradaMural.desde(x)],
    );
  }

  Mural sin(int id) => Mural(
      abierto: abierto, puedoEscribir: puedoEscribir, cumpleHoy: cumpleHoy,
      entradas: [for (final e in entradas) if (e.id != id) e]);
}

/// Alguien (amigo) que pasó por mi perfil y qué hizo.
class VisitaAmigo {
  const VisitaAmigo({required this.persona, this.tipos = const {}, this.ultimo});
  final PersonaBreve persona;
  final Set<String> tipos;
  final DateTime? ultimo;

  bool get escucho => tipos.contains('play_nota') || tipos.contains('play_presentacion');
  bool get reacciono => tipos.contains('reaccion_nota');

  String get resumen {
    final partes = <String>[
      if (tipos.contains('visita')) 'vio tu perfil',
      if (escucho) 'escuchó tu música',
      if (reacciono) 'reaccionó a tu nota',
    ];
    if (partes.isEmpty) return 'pasó por tu perfil';
    if (partes.length == 1) return partes.first;
    return '${partes.sublist(0, partes.length - 1).join(', ')} y ${partes.last}';
  }
}

/// Lo que pasó en mi perfil en los últimos días (`actividad_mi_perfil`).
class ActividadPerfil {
  const ActividadPerfil({this.dias = 7, this.visitas = 0, this.escuchas = 0, this.reacciones = 0, this.personas = const []});
  final int dias;
  final int visitas;
  final int escuchas;
  final int reacciones;
  final List<VisitaAmigo> personas;

  bool get hayAlgo => visitas > 0 || escuchas > 0 || reacciones > 0;

  static ActividadPerfil? desde(Object? v) {
    final m = _mapa(v);
    if (m == null) return null;
    return ActividadPerfil(
      dias: _i(m['dias'], 7),
      visitas: _i(m['visitas']),
      escuchas: _i(m['escuchas']),
      reacciones: _i(m['reacciones']),
      personas: [
        for (final x in (m['personas'] is List ? m['personas'] as List : const []))
          if (PersonaBreve.desde(x) case final p?)
            VisitaAmigo(
              persona: p,
              tipos: {for (final t in ((x as Map)['tipos'] is List ? x['tipos'] as List : const [])) '$t'},
              ultimo: _f(x['ultimo']),
            ),
      ],
    );
  }

  /// «Esta semana 3 personas vieron tu perfil y a 2 les gustó tu nota.» Vacío si no pasó nada.
  String get frase {
    String personas(int n) => n == 1 ? '1 persona' : '$n personas';
    final partes = <String>[
      if (visitas > 0) '${personas(visitas)} ${visitas == 1 ? 'vio' : 'vieron'} tu perfil',
      if (escuchas > 0) '${personas(escuchas)} ${escuchas == 1 ? 'escuchó' : 'escucharon'} tu música',
      if (reacciones > 0) reacciones == 1 ? 'a 1 le gustó tu nota' : 'a $reacciones les gustó tu nota',
    ];
    if (partes.isEmpty) return '';
    final texto = partes.length == 1
        ? partes.first
        : '${partes.sublist(0, partes.length - 1).join(', ')} y ${partes.last}';
    return 'Esta semana $texto.';
  }
}

// ============================================================ la capa de datos

/// Llama a las funciones de supabase/perfil_social.sql. Si el servidor aún no tiene el archivo
/// aplicado, las lecturas devuelven nulo o vacío y la pantalla sigue como siempre (nada se rompe).
class PerfilSocialApi {
  PerfilSocialApi(this._llamar);
  factory PerfilSocialApi.de(Sesion sesion) => PerfilSocialApi(sesion.rpc);

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  Future<dynamic> _rpc(String nombre, [Map<String, dynamic> p = const {}]) => _llamar(nombre, p);

  /// Lecturas: un fallo del servidor (función sin aplicar, permisos) da nulo; sin red se lanza.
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

  Future<PerfilSocial?> de(String usuario) async => PerfilSocial.desde(await _leer('perfil_social', {'p_usuario': _u(usuario)}));

  Future<List<NotaMusical>> notasAmigos() async {
    final r = await _leer('notas_amigos');
    return [for (final x in (r is List ? r : const [])) ?NotaMusical.desde(x)];
  }

  /// [etiquetas]: usuarios de amigos. Solo se manda `p_etiquetas` si hay alguna (así sigue
  /// funcionando contra un servidor sin etiquetas_y_respuestas.sql). Igual con [estilo]: `p_estilo`
  /// solo va si no es el clásico (disenos_historias_notas.sql).
  Future<NotaMusical?> publicarNota(CancionFav cancion, String texto,
      {List<String> etiquetas = const [], String estilo = DisenosNota.porDefecto}) async {
    final limpio = texto.replaceAll(RegExp(r'\s+'), ' ').trim();
    final et = Etiquetas.limpiar(etiquetas, Etiquetas.maxNota);
    final est = DisenosNota.valido(estilo);
    return NotaMusical.desde(await _rpc('publicar_nota', {
      'p_cancion': cancion.toJson(),
      'p_texto': limpio.length <= PaletaPerfil.maxTextoNota ? limpio : limpio.substring(0, PaletaPerfil.maxTextoNota),
      if (et.isNotEmpty) 'p_etiquetas': et,
      if (est != DisenosNota.porDefecto) 'p_estilo': est,
    }));
  }

  Future<void> borrarNota() => _rpc('borrar_nota');

  /// Emoji nulo o vacío = quitar la reacción.
  Future<NotaMusical?> reaccionar(int nota, String? emoji) async =>
      NotaMusical.desde(await _rpc('reaccionar_nota', {'p_nota': nota, 'p_emoji': emoji ?? ''}));

  /// Me gusta a una nota ([si] = dar, falso = quitar) con me_gusta_nota (likes_respuestas.sql). Si el
  /// servidor todavía no la tiene, usa la reacción de siempre con 💖 (que cuenta igual).
  Future<NotaMusical?> meGustaNota(int nota, bool si) async {
    try {
      return NotaMusical.desde(await _rpc('me_gusta_nota', {'p_nota': nota, 'p_si': si}));
    } on SinConexion {
      rethrow;
    } on ErrorNube catch (e) {
      if (!faltaEnServidor(e)) rethrow;
      return reaccionar(nota, si ? PaletaPerfil.emojiMeGusta : null);
    }
  }

  /// Responder a una nota: llega como mensaje al chat con su autor (responder_nota). Devuelve el id
  /// del chat. Si el servidor aún no tiene la función, lanza un [ErrorNube] con «(404)» (ver
  /// [faltaEnServidor]) y la pantalla lo manda por el chat de siempre.
  Future<String> responderNota(int nota, String texto) async {
    final r = _mapa(await _rpc('responder_nota', {'p_nota': nota, 'p_texto': RespuestaNota.limpiar(texto)}));
    return _s(r?['chat']);
  }

  /// Guarda solo lo que se pase; devuelve cómo quedó el perfil social.
  Future<PerfilSocial?> guardar(Map<String, Object?> cambios) async =>
      PerfilSocial.desde(await _rpc('guardar_perfil_social', {'p_cambios': cambios}));

  Future<PerfilSocial?> guardarPresentacion(Presentacion? p) => guardar({'presentacion': p?.aJson()});
  Future<PerfilSocial?> guardarAnimo(Animo? a) => guardar({'animo_emoji': a?.emoji, 'animo_color': a?.color});
  Future<PerfilSocial?> guardarVitrina(List<PiezaVitrina> v) =>
      guardar({'vitrina': [for (final x in v.take(3)) x.aJson()]});

  /// Visitas y escuchas: nunca lanzan (no deben estorbar a nadie).
  Future<void> registrarVisita(String usuario) async {
    try {
      await _rpc('registrar_visita_perfil', {'p_usuario': _u(usuario)});
    } catch (_) {}
  }

  /// [que]: 'nota' o 'presentacion'.
  Future<void> registrarEscucha(String usuario, String que) async {
    try {
      await _rpc('registrar_escucha_perfil', {'p_usuario': _u(usuario), 'p_que': que});
    } catch (_) {}
  }

  Future<ActividadPerfil?> actividad({int dias = 7}) async =>
      ActividadPerfil.desde(await _leer('actividad_mi_perfil', {'p_dias': dias}));

  Future<Mural?> mural(String usuario, {int limite = 30, int? antes}) async => Mural.desde(
      await _leer('mural_de', {'p_usuario': _u(usuario), 'p_limite': limite, 'p_antes': antes}));

  Future<void> dejarEnMural(String usuario, CancionFav cancion, String mensaje) async {
    final m = mensaje.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    await _rpc('dejar_en_mural', {
      'p_usuario': _u(usuario),
      'p_cancion': cancion.toJson(),
      'p_mensaje': m.length <= PaletaPerfil.maxMensajeMural ? m : m.substring(0, PaletaPerfil.maxMensajeMural),
    });
  }

  Future<bool> borrarDeMural(int id) async => await _rpc('borrar_de_mural', {'p_id': id}) == true;
  Future<void> reportarMural(int id, String motivo) => _rpc('reportar_mural', {'p_id': id, 'p_motivo': motivo.trim()});

  /// Por si el perfil se completó con un cambio hecho en «Editar perfil» (foto, descripción).
  Future<({bool completo, PasosPerfil? pasos})?> revisarCompleto() async {
    final r = _mapa(await _leer('revisar_perfil_completo'));
    if (r == null) return null;
    return (completo: _b(r['completo']), pasos: PasosPerfil.desde(r['pasos']));
  }
}

// ============================================================ preferencias del teléfono

/// Lo que se recuerda en este teléfono: si las canciones de presentación suenan solas y en qué
/// semana se enseñó el resumen de visitas (una vez por semana).
class PreferenciasPerfilSocial {
  PreferenciasPerfilSocial._();

  static const _sonarSolas = 'presentaciones_suenan_solas';
  static const _semanaResumen = 'resumen_perfil_semana';

  static Future<bool> presentacionesSuenan() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_sonarSolas) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> ponerPresentacionesSuenan(bool si) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_sonarSolas, si);
    } catch (_) {}
  }

  /// La semana (lunes a domingo) como texto: «2026-W49». Con la fecha LOCAL del teléfono.
  static String claveSemana(DateTime d) {
    final dia = DateTime(d.year, d.month, d.day);
    final jueves = dia.add(Duration(days: 4 - dia.weekday)); // la semana es del año de su jueves
    final primero = DateTime(jueves.year, 1, 1);
    final semana = ((jueves.difference(primero).inDays) ~/ 7) + 1;
    return '${jueves.year}-W${semana.toString().padLeft(2, '0')}';
  }

  /// ¿Toca enseñar el resumen esta semana? (y si toca, lo marca como enseñado)
  static Future<bool> tocaResumen(String cuenta, DateTime ahora, [SharedPreferences? prefs]) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final k = '$_semanaResumen.$cuenta';
      final semana = claveSemana(ahora);
      if (p.getString(k) == semana) return false;
      await p.setString(k, semana);
      return true;
    } catch (_) {
      return false;
    }
  }
}

