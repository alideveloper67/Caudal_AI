import 'chat.dart' show Chat;
import 'coleccion.dart' show Json;
import 'nube.dart';
import 'duracion_segura.dart';

/// Grupos para hablar (supabase/grupos.sql): abiertos (cualquiera entra) y privados (con código).
/// Dentro se manda texto, canciones y notas de voz; nada de imágenes ni videos (la base no tiene dónde
/// guardarlos). Todas las reglas (quién lee, quién escribe, freno de spam, reportes, moderación) las pone
/// la base: aquí solo se llama a sus funciones.

enum RolGrupo { dueno, moderador, miembro, ninguno }

RolGrupo rolDe(Object? r) => switch ('$r') {
      'dueno' => RolGrupo.dueno,
      'moderador' => RolGrupo.moderador,
      'miembro' => RolGrupo.miembro,
      _ => RolGrupo.ninguno,
    };

class Grupo {
  Grupo({
    required this.id,
    required this.nombre,
    this.descripcion = '',
    this.privado = false,
    this.miembros = 0,
    this.rol = RolGrupo.ninguno,
    this.codigo,
    this.cerrado = false,
    this.sinLeer = 0,
    this.ultimoTexto = '',
    this.ultimo,
  });

  final String id;
  final String nombre;
  final String descripcion;
  final bool privado;
  final int miembros;
  final RolGrupo rol;

  /// El código para invitar (solo los privados y solo si estás dentro).
  final String? codigo;
  final bool cerrado;
  final int sinLeer;

  /// «Ana: hola» / «♪ Una canción» / «🎤 Nota de voz».
  final String ultimoTexto;
  final DateTime? ultimo;

  bool get dentro => rol != RolGrupo.ninguno;
  bool get modero => rol == RolGrupo.dueno || rol == RolGrupo.moderador;
  String get inicial => nombre.isEmpty ? '#' : nombre.substring(0, 1).toUpperCase();

  factory Grupo.desde(Map d) {
    final u = d['ultimo_mensaje'];
    var vista = '';
    if (u is Map) {
      final quien = '${u['nombre'] ?? ''}'.isNotEmpty ? '${u['nombre']}' : '${u['usuario'] ?? ''}';
      final que = u['audio'] == true
          ? '🎤 Nota de voz'
          : u['pista'] == true
              ? '♪ Una canción'
              : '${u['texto'] ?? ''}';
      vista = quien.isEmpty ? que : '$quien: $que';
    }
    return Grupo(
      id: '${d['id']}',
      nombre: '${d['nombre'] ?? ''}',
      descripcion: '${d['descripcion'] ?? ''}',
      privado: d['tipo'] == 'privado',
      miembros: (d['miembros'] as num?)?.toInt() ?? 0,
      rol: rolDe(d['rol']),
      codigo: d['codigo'] == null ? null : '${d['codigo']}',
      cerrado: d['cerrado'] == true,
      sinLeer: (d['sin_leer'] as num?)?.toInt() ?? 0,
      ultimoTexto: vista,
      ultimo: DateTime.tryParse('${d['ultimo'] ?? ''}')?.toLocal(),
    );
  }
}

class Autor {
  const Autor(this.id, this.usuario, this.nombre, {this.fotoUrl = '', this.rol = RolGrupo.ninguno});
  final String id;
  final String usuario;
  final String nombre;
  final String fotoUrl;
  final RolGrupo rol;
  String get visible => nombre.isNotEmpty ? nombre : usuario;

  static Autor desde(Object? a) {
    if (a is! Map) return const Autor('', '', 'Alguien que ya no está');
    return Autor('${a['id']}', '${a['usuario'] ?? ''}', '${a['nombre'] ?? ''}',
        fotoUrl: '${a['foto_url'] ?? ''}', rol: rolDe(a['rol']));
  }
}

class MensajeGrupo {
  MensajeGrupo({
    required this.id,
    required this.autor,
    this.texto = '',
    this.pista,
    this.audio,
    this.audioSeg = 0,
    this.mio = false,
    this.fijado = false,
    this.oculto = false,
    required this.creado,
  });

  final int id;
  final Autor autor;
  final String texto;
  final Json? pista;

  /// Ruta de la nota de voz en el almacén «audios-grupos» (se oye con una dirección firmada).
  final String? audio;
  final int audioSeg;
  final bool mio;
  final bool fijado;

  /// Oculto por reportes: solo lo ven quien modera y quien lo escribió.
  final bool oculto;
  final DateTime creado;

  factory MensajeGrupo.desde(Map d) => MensajeGrupo(
        id: (d['id'] as num).toInt(),
        autor: Autor.desde(d['autor']),
        texto: '${d['texto'] ?? ''}',
        pista: d['pista'] is Map ? Chat.pistaJugable(Map<String, dynamic>.from(d['pista'] as Map)) : null,
        audio: d['audio'] == null ? null : '${d['audio']}',
        audioSeg: (d['audio_seg'] as num?)?.toInt() ?? 0,
        mio: d['mio'] == true,
        fijado: d['fijado'] == true,
        oculto: d['oculto'] == true,
        creado: DateTime.tryParse('${d['creado']}')?.toLocal() ?? DateTime.now(),
      );
}

// ============================================================ encuestas (supabase/grupos_encuestas.sql)

/// Cuándo cierra una encuesta (lo mismo que acepta la base: 1, 24, 72 horas o nunca).
enum CierreEncuesta {
  unaHora(1, '1 hora'),
  unDia(24, '24 horas'),
  tresDias(72, '3 días'),
  nunca(0, 'Sin cierre');

  const CierreEncuesta(this.horas, this.etiqueta);
  final int horas;
  final String etiqueta;
}

/// Una opción al armar la encuesta: una canción o un texto corto.
class OpcionNueva {
  const OpcionNueva.cancion(Json this.pista) : texto = '';
  const OpcionNueva.texto(this.texto) : pista = null;
  final String texto;
  final Json? pista;

  bool get esCancion => pista != null;

  /// Para comparar repetidas: la misma canción o el mismo texto sin importar mayúsculas.
  String get clave => esCancion ? 'v:${pista!['video_id'] ?? ''}' : 't:${texto.trim().toLowerCase()}';

  Json aJson() => esCancion ? {'pista': Grupos.pistaParaGrupo(pista!)} : {'texto': texto.trim()};
}

/// Una opción de una encuesta ya publicada, con sus votos.
class OpcionEncuesta {
  const OpcionEncuesta({
    required this.n,
    this.texto = '',
    this.pista,
    this.votos = 0,
    this.mia = false,
    this.ganadora = false,
    this.votantes = const [],
    this.sinNombre = 0,
  });

  /// El número que se vota (0 a 5).
  final int n;
  final String texto;
  final Json? pista;
  final int votos;
  final bool mia;
  final bool ganadora;

  /// Quién la votó (solo si la encuesta es con nombres; nunca menores ni gente con bloqueo de por medio).
  final List<Autor> votantes;

  /// Votos que cuentan pero no salen con nombre.
  final int sinNombre;

  bool get esCancion => pista != null;
  String get titulo => esCancion ? '${pista!['titulo'] ?? ''}' : texto;
  String get artista => esCancion ? '${pista!['artista'] ?? ''}' : '';
  String get miniatura => esCancion ? '${pista!['miniatura'] ?? ''}' : '';

  factory OpcionEncuesta.desde(Map d) => OpcionEncuesta(
        n: (d['n'] as num?)?.toInt() ?? 0,
        texto: '${d['texto'] ?? ''}',
        pista: d['pista'] is Map ? Chat.pistaJugable(Map<String, dynamic>.from(d['pista'] as Map)) : null,
        votos: (d['votos'] as num?)?.toInt() ?? 0,
        mia: d['mio'] == true,
        ganadora: d['ganadora'] == true,
        votantes: [for (final v in (d['votantes'] as List? ?? const [])) if (v is Map) Autor.desde(v)],
        sinNombre: (d['sin_nombre'] as num?)?.toInt() ?? 0,
      );

  OpcionEncuesta copiar({int? votos, bool? mia}) => OpcionEncuesta(
      n: n, texto: texto, pista: pista, votos: votos ?? this.votos, mia: mia ?? this.mia,
      ganadora: ganadora, votantes: votantes, sinNombre: sinNombre);
}

class Encuesta {
  const Encuesta({
    required this.mensaje,
    required this.pregunta,
    required this.opciones,
    this.grupo = '',
    this.varias = false,
    this.anonima = false,
    this.cierra,
    this.abierta = true,
    this.cerradaEn,
    this.votantes = 0,
    this.heVotado = false,
    this.mia = false,
    this.puedoCerrar = false,
  });

  /// La encuesta viaja como un mensaje del grupo cuyo texto empieza así (las apps viejas lo leen tal cual).
  static const marca = '📊 Encuesta:';
  static const minOpciones = 2;
  static const maxOpciones = 6;
  static const maxPregunta = 200;
  static const maxTextoOpcion = 80;

  /// Cuánto suena el fragmento de una opción.
  static const duracionFragmento = Duration(seconds: 20);

  /// El id del mensaje (también es el id de la encuesta).
  final int mensaje;
  final String grupo;
  final String pregunta;
  final List<OpcionEncuesta> opciones;
  final bool varias;
  final bool anonima;

  /// Nulo: sin cierre.
  final DateTime? cierra;
  final bool abierta;
  final DateTime? cerradaEn;

  /// Personas distintas que votaron.
  final int votantes;
  final bool heVotado;
  final bool mia;
  final bool puedoCerrar;

  /// ¿Este mensaje es una encuesta? (si alguien escribe la marca a mano, la base dirá que no hay nada).
  static bool pareceEncuesta(MensajeGrupo m) => m.pista == null && m.audio == null && m.texto.startsWith(marca);

  factory Encuesta.desde(Map d) => Encuesta(
        mensaje: (d['mensaje'] as num).toInt(),
        grupo: '${d['grupo'] ?? ''}',
        pregunta: '${d['pregunta'] ?? ''}',
        opciones: [for (final o in (d['opciones'] as List? ?? const [])) if (o is Map) OpcionEncuesta.desde(o)],
        varias: d['varias'] == true,
        anonima: d['anonima'] == true,
        cierra: DateTime.tryParse('${d['cierra'] ?? ''}')?.toLocal(),
        abierta: d['abierta'] != false,
        cerradaEn: DateTime.tryParse('${d['cerrada_en'] ?? ''}')?.toLocal(),
        votantes: (d['votantes'] as num?)?.toInt() ?? 0,
        heVotado: d['he_votado'] == true,
        mia: d['mia'] == true,
        puedoCerrar: d['puedo_cerrar'] == true,
      );

  /// Abierta según el reloj (la base manda, pero así se cierra en pantalla sin esperar a preguntar).
  bool abiertaAhora([DateTime? ahora]) => abierta && (cierra == null || cierra!.isAfter(ahora ?? DateTime.now()));

  List<int> get misVotos => [for (final o in opciones) if (o.mia) o.n];

  /// Parte de la gente que eligió esa opción (0 a 1). Con varias respuestas, las partes suman más de 1.
  double parte(OpcionEncuesta o) => votantes <= 0 ? 0 : (o.votos / votantes).clamp(0.0, 1.0);

  int porcentaje(OpcionEncuesta o) => (parte(o) * 100).round();

  List<OpcionEncuesta> get ganadoras => [for (final o in opciones) if (o.ganadora) o];

  /// La canción ganadora (en un empate, la primera canción empatada).
  Json? get cancionGanadora {
    for (final o in ganadoras) {
      if (o.esCancion) return o.pista;
    }
    return null;
  }

  /// Las canciones de las opciones, de la más votada a la menos (para «Hacer lista»).
  List<Json> get canciones {
    final l = [for (final o in opciones) if (o.esCancion) o]..sort((a, b) => b.votos.compareTo(a.votos));
    return [for (final o in l) o.pista!];
  }

  /// Lo que se ve al instante al tocar, antes de que responda la base.
  Encuesta conVoto(List<int> elegidas) {
    final antes = misVotos.toSet();
    final ahora = elegidas.toSet();
    return Encuesta(
      mensaje: mensaje,
      grupo: grupo,
      pregunta: pregunta,
      opciones: [
        for (final o in opciones)
          o.copiar(
            mia: ahora.contains(o.n),
            votos: (o.votos - (antes.contains(o.n) ? 1 : 0) + (ahora.contains(o.n) ? 1 : 0)).clamp(0, 1 << 30),
          )
      ],
      varias: varias,
      anonima: anonima,
      cierra: cierra,
      abierta: abierta,
      cerradaEn: cerradaEn,
      votantes: (votantes - (heVotado ? 1 : 0) + (ahora.isEmpty ? 0 : 1)).clamp(0, 1 << 30),
      heVotado: ahora.isNotEmpty,
      mia: mia,
      puedoCerrar: puedoCerrar,
    );
  }

  /// La elección tras tocar una opción: con una sola respuesta, tocar la elegida la quita.
  List<int> alTocar(int n) {
    final ya = misVotos;
    if (varias) return ya.contains(n) ? [for (final x in ya) if (x != n) x] : ([...ya, n]..sort());
    return ya.contains(n) ? const [] : [n];
  }

  /// «Cierra en 3 h» · «Sin cierre» · «Cerrada».
  String textoCierre([DateTime? ahora]) {
    if (!abiertaAhora(ahora)) return 'Cerrada';
    if (cierra == null) return 'Sin cierre';
    return 'Cierra en ${tiempoRestante(cierra!.difference(ahora ?? DateTime.now()))}';
  }

  static String tiempoRestante(Duration d) {
    if (d.inMinutes < 1) return 'menos de un minuto';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    if (d.inHours < 24) return '${d.inHours} h';
    final dias = (d.inHours / 24).ceil();
    return dias == 1 ? '1 día' : '$dias días';
  }

  /// «Una respuesta · Con nombres» y parecidos.
  String get reglas => [varias ? 'Varias respuestas' : 'Una respuesta', anonima ? 'Anónima' : 'Con nombres'].join(' · ');

  /// Dónde empieza el fragmento: hacia el 30 % de la canción (suele caer cerca del coro).
  static int inicioFragmento(Json? pista) {
    final v = pista?['duracion'];
    final d = v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    if (d < 60) return 0;
    return (d * 0.3).round().clamp(0, 600);
  }

  /// Lo que falta para poder publicarla, o nulo si está lista.
  static String? problema(String pregunta, List<OpcionNueva> opciones) {
    if (pregunta.trim().length < 3) return 'Escribe la pregunta (al menos 3 letras).';
    final llenas = [for (final o in opciones) if (o.esCancion || o.texto.trim().isNotEmpty) o];
    if (llenas.length < minOpciones) return 'Pon al menos $minOpciones opciones.';
    if (llenas.length > maxOpciones) return 'Una encuesta lleva como mucho $maxOpciones opciones.';
    if (llenas.map((o) => o.clave).toSet().length != llenas.length) return 'Hay dos opciones iguales. Cambia una.';
    return null;
  }
}

class MiembroGrupo {
  MiembroGrupo(this.autor, this.silenciadoHasta);
  final Autor autor;
  final DateTime? silenciadoHasta;
  bool get silenciado => silenciadoHasta != null && silenciadoHasta!.isAfter(DateTime.now());
}

class Grupos {
  Grupos(this.sesion);
  final Sesion sesion;

  static const almacenAudios = 'audios-grupos';

  /// Nota de voz: como mucho 3 minutos (lo mismo que acepta la base).
  static const maxSegundosAudio = 180;

  List<Json> _filas(Object? r) => [for (final d in (r as List? ?? const [])) if (d is Map) Map<String, dynamic>.from(d)];

  Future<List<Grupo>> misGrupos() async => [for (final d in _filas(await sesion.rpc('mis_grupos'))) Grupo.desde(d)];

  Future<int> sinLeer() async => (await misGrupos()).fold<int>(0, (s, g) => s + g.sinLeer);

  Future<List<Grupo>> explorar({String busqueda = '', int desde = 0}) async => [
        for (final d in _filas(await sesion.rpc('grupos_explorar', {'p_busqueda': busqueda.trim(), 'p_desde': desde})))
          Grupo.desde(d)
      ];

  Future<Grupo> crear(String nombre, {String descripcion = '', bool privado = false}) async {
    final r = await sesion.rpc('grupo_crear',
        {'p_nombre': nombre.trim(), 'p_descripcion': descripcion.trim(), 'p_tipo': privado ? 'privado' : 'abierto'});
    return Grupo.desde(r as Map);
  }

  Future<Grupo?> ver(String id) async {
    final r = await sesion.rpc('grupo_ver', {'p_grupo': id});
    return r is Map ? Grupo.desde(r) : null;
  }

  Future<Grupo> unirse(String id) async => Grupo.desde(await sesion.rpc('grupo_unirse', {'p_grupo': id}) as Map);

  /// El código se escribe como sea: minúsculas, con espacios o guiones.
  static String limpiarCodigo(String c) => c.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  Future<Grupo> unirseConCodigo(String codigo) async =>
      Grupo.desde(await sesion.rpc('grupo_unirse_codigo', {'p_codigo': limpiarCodigo(codigo)}) as Map);

  Future<void> salir(String id) => sesion.rpc('grupo_salir', {'p_grupo': id});

  /// Los últimos mensajes, del más viejo al más nuevo; con [antes], los anteriores a ese.
  Future<List<MensajeGrupo>> mensajes(String grupo, {int? antes, int limite = 50}) async {
    final l = [
      for (final d in _filas(await sesion.rpc('grupo_mensajes', {'p_grupo': grupo, 'p_antes': antes, 'p_limite': limite})))
        MensajeGrupo.desde(d)
    ];
    return l.reversed.toList();
  }

  Future<List<MensajeGrupo>> nuevos(String grupo, int desde) async => [
        for (final d in _filas(await sesion.rpc('grupo_mensajes_desde', {'p_grupo': grupo, 'p_desde': desde})))
          MensajeGrupo.desde(d)
      ];

  /// Lo que se comparte de una canción: solo lo justo para que suene (la base descarta lo demás).
  static Json pistaParaGrupo(Json p) {
    final artistas = p['artistas'];
    var artista = '${p['artista'] ?? ''}';
    if (artista.isEmpty && artistas is List) {
      artista = artistas.map((a) => a is Map ? '${a['nombre'] ?? ''}' : '$a').where((x) => x.isNotEmpty).join(', ');
    }
    return {
      'video_id': '${p['video_id'] ?? ''}',
      'titulo': '${p['titulo'] ?? ''}',
      'artista': artista,
      'miniatura': '${p['miniatura'] ?? ''}',
      'duracion': '${segundosDe(p['duracion'])}',
    };
  }

  Future<MensajeGrupo> enviar(String grupo, {String texto = '', Json? pista, String? audio, int audioSeg = 0}) async {
    final r = await sesion.rpc('grupo_enviar', {
      'p_grupo': grupo,
      'p_texto': texto.trim(),
      'p_pista': pista == null ? null : pistaParaGrupo(pista),
      'p_audio': audio,
      'p_audio_seg': audio == null ? null : audioSeg.clamp(1, maxSegundosAudio),
    });
    return MensajeGrupo.desde(r as Map);
  }

  /// Sube una nota de voz a la carpeta del grupo y de esta cuenta; devuelve su ruta para [enviar].
  Future<String> subirAudio(String grupo, List<int> bytes, String tipo) async {
    final ext = tipo.contains('webm')
        ? 'webm'
        : tipo.contains('ogg')
            ? 'ogg'
            : tipo.contains('wav')
                ? 'wav'
                : 'm4a';
    final ruta = '$grupo/${sesion.userId}/${DateTime.now().millisecondsSinceEpoch}.$ext';
    await sesion.subir(almacenAudios, ruta, bytes, tipo);
    return ruta;
  }

  Future<String> urlAudio(String ruta) => sesion.urlFirmada(almacenAudios, ruta);

  Future<void> leido(String grupo) async {
    try {
      await sesion.rpc('grupo_leido', {'p_grupo': grupo});
    } catch (_) {}
  }

  Future<void> reportar(int mensaje, {String motivo = ''}) =>
      sesion.rpc('grupo_reportar', {'p_mensaje': mensaje, 'p_motivo': motivo});

  /// borrar · ocultar · mostrar · fijar · desfijar
  Future<void> accion(int mensaje, String accion) =>
      sesion.rpc('grupo_mensaje_accion', {'p_mensaje': mensaje, 'p_accion': accion});

  Future<List<MensajeGrupo>> fijados(String grupo) async =>
      [for (final d in _filas(await sesion.rpc('grupo_fijados', {'p_grupo': grupo}))) MensajeGrupo.desde(d)];

  Future<List<(MensajeGrupo, int, List<String>)>> reportados(String grupo) async => [
        for (final d in _filas(await sesion.rpc('grupo_reportados', {'p_grupo': grupo})))
          (MensajeGrupo.desde(d), (d['reportes'] as num?)?.toInt() ?? 0,
              [for (final m in (d['motivos'] as List? ?? const [])) '$m'])
      ];

  Future<List<MiembroGrupo>> miembros(String grupo) async => [
        for (final d in _filas(await sesion.rpc('grupo_miembros_lista', {'p_grupo': grupo})))
          MiembroGrupo(Autor.desde(d), DateTime.tryParse('${d['silenciado_hasta'] ?? ''}')?.toLocal())
      ];

  Future<void> ponerRol(String grupo, String usuario, {required bool moderador}) =>
      sesion.rpc('grupo_poner_rol', {'p_grupo': grupo, 'p_usuario': usuario, 'p_rol': moderador ? 'moderador' : 'miembro'});

  Future<void> pasarDueno(String grupo, String usuario) =>
      sesion.rpc('grupo_pasar_dueno', {'p_grupo': grupo, 'p_usuario': usuario});

  Future<void> silenciar(String grupo, String usuario, int minutos) =>
      sesion.rpc('grupo_silenciar', {'p_grupo': grupo, 'p_usuario': usuario, 'p_minutos': minutos});

  Future<void> expulsar(String grupo, String usuario) =>
      sesion.rpc('grupo_expulsar', {'p_grupo': grupo, 'p_usuario': usuario});

  Future<Grupo> editar(String grupo, String nombre, String descripcion) async => Grupo.desde(
      await sesion.rpc('grupo_editar', {'p_grupo': grupo, 'p_nombre': nombre.trim(), 'p_descripcion': descripcion.trim()})
          as Map);

  Future<String> cambiarCodigo(String grupo) async =>
      '${await sesion.rpc('grupo_cambiar_codigo', {'p_grupo': grupo})}'.replaceAll('"', '');

  Future<void> borrar(String grupo) => sesion.rpc('grupo_borrar', {'p_grupo': grupo});

  /// Moderación de Caudal (módulo «grupos»): cierra un grupo entero (nadie puede escribir ni crear
  /// encuestas y deja de salir en Explorar) o lo reabre. El dueño del grupo no puede: lo decide la base.
  Future<void> cerrar(String grupo, {bool cerrado = true}) =>
      sesion.rpc('grupo_cerrar', {'p_grupo': grupo, 'p_cerrar': cerrado});

  // ---------------------------------------------------------------- encuestas

  /// Publica una encuesta: vuelve el mensaje (con su texto para apps viejas) y la encuesta.
  Future<(MensajeGrupo, Encuesta)> crearEncuesta(String grupo,
      {required String pregunta,
      required List<OpcionNueva> opciones,
      bool varias = false,
      bool anonima = false,
      CierreEncuesta cierre = CierreEncuesta.unDia}) async {
    final r = await sesion.rpc('grupo_encuesta_crear', {
      'p_grupo': grupo,
      'p_pregunta': pregunta.trim(),
      'p_opciones': [for (final o in opciones) if (o.esCancion || o.texto.trim().isNotEmpty) o.aJson()],
      'p_varias': varias,
      'p_anonima': anonima,
      'p_horas': cierre.horas,
    }) as Map;
    return (MensajeGrupo.desde(r), Encuesta.desde(r['encuesta'] as Map));
  }

  /// Las encuestas de esos mensajes (los que no son encuesta no vuelven).
  Future<Map<int, Encuesta>> encuestas(String grupo, Iterable<int> mensajes) async {
    final ids = mensajes.where((i) => i > 0).toSet().take(100).toList();
    if (ids.isEmpty) return {};
    final l = _filas(await sesion.rpc('grupo_encuestas_ver', {'p_grupo': grupo, 'p_mensajes': ids}));
    return {for (final d in l) (d['mensaje'] as num).toInt(): Encuesta.desde(d)};
  }

  /// Votar (vacío = quitar el voto; votar otra vez cambia el voto).
  Future<Encuesta> votar(int encuesta, List<int> opciones) async =>
      Encuesta.desde(await sesion.rpc('grupo_encuesta_votar', {'p_encuesta': encuesta, 'p_opciones': opciones}) as Map);

  Future<Encuesta> cerrarEncuesta(int encuesta) async =>
      Encuesta.desde(await sesion.rpc('grupo_encuesta_cerrar', {'p_encuesta': encuesta}) as Map);

  // ---------------------------------------------------------------- «visto» (supabase/visto_mensajes.sql)

  /// ¿La base ya tiene el «visto»? Si responde con un error (base vieja), este grupo se ve como siempre.
  bool _conVisto = true;

  /// Cuántos vieron MIS mensajes (por id). Vacío con una base vieja o sin conexión.
  Future<Map<int, VistosGrupo>> vistos(String grupo, Iterable<int> mios) async {
    final ids = mios.where((i) => i > 0).toSet().toList()..sort();
    if (!_conVisto || ids.isEmpty) return {};
    try {
      final l = _filas(await sesion.rpc('grupo_vistos', {'p_grupo': grupo, 'p_ids': ids.reversed.take(100).toList()}));
      return {for (final d in l) (d['id'] as num).toInt(): VistosGrupo.desde(d)};
    } on SinConexion {
      return {};
    } on ErrorNube {
      _conVisto = false;
      return {};
    } catch (_) {
      return {};
    }
  }

  /// «Info del mensaje»: quién lo vio y cuándo, y a quién le falta (solo de mis mensajes).
  Future<InfoMensajeGrupo> infoMensaje(int mensaje) async =>
      InfoMensajeGrupo.desde(await sesion.rpc('grupo_visto_mensaje', {'p_mensaje': mensaje}));
}

/// «Visto por 3»: cuántos lo vieron de cuántos podían verlo (los miembros que ya estaban al mandarlo).
class VistosGrupo {
  const VistosGrupo(this.vistos, this.total);
  final int vistos;
  final int total;

  static VistosGrupo desde(Map d) => VistosGrupo((d['vistos'] as num?)?.toInt() ?? 0, (d['total'] as num?)?.toInt() ?? 0);

  /// El texto bajo el mensaje («» si todavía nadie lo vio).
  String get texto => vistos <= 0
      ? ''
      : total > 1 && vistos >= total
          ? 'Visto por todos'
          : 'Visto por $vistos';

  @override
  bool operator ==(Object other) => other is VistosGrupo && other.vistos == vistos && other.total == total;

  @override
  int get hashCode => Object.hash(vistos, total);
}

class InfoMensajeGrupo {
  const InfoMensajeGrupo({this.total = 0, this.vistos = const [], this.faltan = const []});
  final int total;

  /// Quién lo vio y cuándo (la hora puede faltar en lo muy viejo), lo más reciente primero.
  final List<(Autor, DateTime?)> vistos;
  final List<Autor> faltan;

  static InfoMensajeGrupo desde(Object? r) {
    if (r is! Map) return const InfoMensajeGrupo();
    return InfoMensajeGrupo(
      total: (r['total'] as num?)?.toInt() ?? 0,
      vistos: [
        for (final v in (r['vistos'] as List? ?? const []))
          if (v is Map) (Autor.desde(v), v['cuando'] == null ? null : DateTime.tryParse('${v['cuando']}')?.toLocal())
      ],
      faltan: [for (final v in (r['faltan'] as List? ?? const [])) if (v is Map) Autor.desde(v)],
    );
  }
}
