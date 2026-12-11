import 'dart:async';

import 'coleccion.dart';
import 'cosmeticos.dart';
import 'dedicatorias.dart';
import 'fragmento_chat.dart';
import 'nube.dart';
import 'social.dart' show Relacion;
import 'tarjeta_lista.dart';

/// Mensajes entre dos personas (como los de Spotify): texto y canciones.
/// Todo pasa por Supabase con las reglas de supabase/esquema.sql: cada uno
/// solo ve sus conversaciones.
class ResumenChat {
  ResumenChat({required this.id, required this.otro, required this.usuario, required this.nombre,
      required this.ultimo, this.ultimoTexto = '', this.ultimaPista, this.ultimaLista, this.ultimoMio = false, this.sinLeer = 0,
      this.fotoUrl = '', this.marco = Cosmeticos.ninguno, this.efectoNombre = Cosmeticos.ninguno,
      this.ultimoVisto = false, this.confirmaciones = false});

  /// El último mensaje es mío y la otra persona ya lo vio (supabase/visto_mensajes.sql).
  final bool ultimoVisto;

  /// Los dos comparten las confirmaciones de lectura: tiene sentido dibujar el check. Falso con una base
  /// vieja (sin visto_mensajes.sql): entonces la lista se ve como siempre.
  final bool confirmaciones;

  /// Marco del avatar y efecto del nombre de un donador («ninguno» si no tiene).
  final String marco;
  final String efectoNombre;

  final String id;
  final String otro;
  final String usuario;
  final String nombre;
  final DateTime ultimo;
  final String ultimoTexto;
  final Json? ultimaPista;

  /// La última cosa que se mandó fue una lista (tarjeta).
  final TarjetaLista? ultimaLista;
  final bool ultimoMio;
  final int sinLeer;

  /// Ruta de su foto de perfil (vacía si no tiene).
  final String fotoUrl;

  String get inicial => (nombre.isNotEmpty ? nombre : usuario).substring(0, 1).toUpperCase();
  String get visible => nombre.isNotEmpty ? nombre : usuario;

  /// "Tú: hola" / "🎵 Canción — Artista".
  String get vistaPrevia {
    final quien = ultimoMio ? 'Tú: ' : '';
    if (ultimaPista != null) {
      if (Dedicatoria.esDedicatoria(ultimaPista)) return '$quien${Dedicatoria.vistaPrevia(ultimaPista!)}';
      if (Fragmento.esFragmento(ultimaPista)) return '$quien${Fragmento.vistaPrevia(ultimaPista!)}';
      return '$quien♪ ${ultimaPista!['titulo'] ?? 'Una canción'}';
    }
    if (ultimaLista != null) return '$quien${ultimaLista!.vistaPrevia}';
    if (ultimoTexto.isEmpty) return 'Di hola 👋';
    if (InvitacionJuntos.de(ultimoTexto) != null) return '$quien🎧 Invitación a escuchar juntos';
    return '$quien$ultimoTexto';
  }

  factory ResumenChat.desde(Map d, String yo) => ResumenChat(
        id: '${d['id']}',
        otro: '${d['otro']}',
        usuario: '${d['usuario'] ?? ''}',
        nombre: '${d['nombre'] ?? ''}',
        ultimo: DateTime.tryParse('${d['ultimo']}')?.toLocal() ?? DateTime.now(),
        ultimoTexto: '${d['ultimo_texto'] ?? ''}',
        ultimaPista: d['ultimo_pista'] is Map ? Map<String, dynamic>.from(d['ultimo_pista'] as Map) : null,
        ultimaLista: TarjetaLista.desde(d['ultimo_lista']),
        ultimoMio: '${d['ultimo_autor']}' == yo,
        sinLeer: (d['sin_leer'] as num?)?.toInt() ?? 0,
        fotoUrl: '${d['foto_url'] ?? ''}',
        marco: Cosmeticos.marco(d['marco']),
        efectoNombre: Cosmeticos.efectoNombre(d['efecto_nombre']),
        ultimoVisto: d['ultimo_visto'] == true,
        confirmaciones: d['confirmaciones'] == true,
      );
}

/// El «visto» de un chat como lo ve quien pregunta (supabase/visto_mensajes.sql, chat_visto).
class EstadoVisto {
  const EstadoVisto({this.activo = false, this.mias = true, this.visto, this.ultimoMio, this.ultimoMioVisto = false});

  /// Los dos tienen encendidas las confirmaciones de lectura y no hay bloqueo.
  final bool activo;

  /// Mi propio ajuste (apagado: tampoco veo los de los demás).
  final bool mias;

  /// Hasta cuándo vio la otra persona lo mío (la primera vez que abrió el chat después de mi último
  /// mensaje visto). Null si no hay nada visto o no se puede saber.
  final DateTime? visto;
  final int? ultimoMio;
  final bool ultimoMioVisto;

  /// ¿Ya vio este mensaje mío?
  bool vio(Mensaje m) => activo && visto != null && !visto!.isBefore(m.creado);

  static EstadoVisto? desde(Object? r) {
    if (r is! Map) return null;
    return EstadoVisto(
      activo: r['activo'] == true,
      mias: r['mias'] != false,
      visto: r['visto'] == null ? null : DateTime.tryParse('${r['visto']}')?.toLocal(),
      ultimoMio: (r['ultimo_mio'] as num?)?.toInt(),
      ultimoMioVisto: r['ultimo_mio_visto'] == true,
    );
  }
}

class Mensaje {
  Mensaje({required this.id, required this.autor, required this.texto, this.pista, this.lista, required this.creado});
  final int id;
  final String autor;
  final String texto;
  final Json? pista;

  /// Una lista compartida que viaja en el mensaje (tarjeta con botón «Unirme»).
  final TarjetaLista? lista;
  final DateTime creado;

  factory Mensaje.desde(Map d) => Mensaje(
        id: (d['id'] as num).toInt(),
        autor: '${d['autor']}',
        texto: '${d['texto'] ?? ''}',
        pista: d['pista'] is Map ? Chat.pistaJugable(Map<String, dynamic>.from(d['pista'] as Map)) : null,
        lista: TarjetaLista.desde(d['lista']),
        creado: DateTime.tryParse('${d['creado']}')?.toLocal() ?? DateTime.now(),
      );
}

class Persona {
  Persona(this.id, this.usuario, this.nombre,
      {this.fotoUrl = '', this.relacion = 'ninguna', this.marco = Cosmeticos.ninguno, this.efectoNombre = Cosmeticos.ninguno});
  final String marco;
  final String efectoNombre;
  final String id;
  final String usuario;
  final String nombre;
  final String fotoUrl;

  /// yo, amigo, enviada, recibida, ninguna o bloqueado (ver [Relacion]).
  final String relacion;

  /// Solo a los amigos se les puede escribir.
  bool get esAmigo => relacion == 'amigo';
}

class Chat {
  Chat(this.sesion);
  final Sesion sesion;

  String get yo => sesion.userId;

  /// ¿La base ya tiene el «visto» (supabase/visto_mensajes.sql)? Si no, todo sigue como antes.
  static bool _conVisto = true;

  /// Vuelve a probar el «visto» (tras actualizar la base sin reiniciar la app, y en las pruebas).
  static void volverAProbarVisto() => _conVisto = true;

  Future<List<ResumenChat>> misChats() async {
    Object? r;
    if (_conVisto) {
      try {
        r = await sesion.pedir('POST', 'rpc/mis_chats_v2', cuerpo: {});
      } on SinConexion {
        rethrow;
      } on ErrorNube {
        _conVisto = false;
      }
    }
    if (!_conVisto) r = await sesion.pedir('POST', 'rpc/mis_chats', cuerpo: {});
    return [for (final d in (r as List? ?? const [])) if (d is Map) ResumenChat.desde(d, yo)];
  }

  /// El «visto» de un chat (null con una base vieja o sin conexión: entonces no se dibuja nada).
  Future<EstadoVisto?> visto(String chat) async {
    if (!_conVisto) return null;
    try {
      return EstadoVisto.desde(await sesion.pedir('POST', 'rpc/chat_visto', cuerpo: {'p_chat': chat}));
    } catch (_) {
      return null;
    }
  }

  /// «Confirmaciones de lectura» (encendidas por defecto). Lanza [ErrorNube] con una base vieja.
  Future<bool> ajusteConfirmaciones() async =>
      await sesion.pedir('POST', 'rpc/mi_ajuste_confirmaciones', cuerpo: {}) != false;

  Future<bool> ajustarConfirmaciones(bool activar) async =>
      await sesion.pedir('POST', 'rpc/ajustar_confirmaciones', cuerpo: {'p_activar': activar}) != false;

  Future<int> sinLeer() async {
    final l = await misChats();
    return l.fold<int>(0, (s, c) => s + c.sinLeer);
  }

  Future<Persona?> buscar(String usuario) async {
    final u = usuario.trim().replaceFirst('@', '').toLowerCase();
    if (u.isEmpty) return null;
    final r = await sesion.pedir('POST', 'rpc/buscar_persona', cuerpo: {'p_usuario': u});
    final l = r as List? ?? const [];
    if (l.isEmpty || l.first is! Map) return null;
    final d = l.first as Map;
    return Persona('${d['id']}', '${d['usuario']}', '${d['nombre'] ?? ''}',
        fotoUrl: '${d['foto_url'] ?? ''}', relacion: Relacion.normal(d['relacion']),
        marco: Cosmeticos.marco(d['marco']), efectoNombre: Cosmeticos.efectoNombre(d['efecto_nombre']));
  }

  /// Abre (o crea) el chat con un amigo. Con alguien que no es amigo la base
  /// responde «primero deben ser amigos» y aquí sale como un [ErrorNube] claro.
  Future<String> abrir(String otro) async {
    final r = await sesion.pedir('POST', 'rpc/abrir_chat', cuerpo: {'p_otro': otro});
    return '$r'.replaceAll('"', '');
  }

  /// Los mensajes de un chat; con [desde], solo los nuevos.
  Future<List<Mensaje>> mensajes(String chat, {int desde = 0, int limite = 200}) async {
    final filtro = desde > 0 ? '&id=gt.$desde' : '';
    final orden = desde > 0 ? 'id.asc' : 'id.desc';
    final r = await sesion.pedir('GET',
        'mensajes?chat=eq.$chat$filtro&select=id,autor,texto,pista,lista,creado&order=$orden&limit=$limite');
    final l = [for (final d in (r as List? ?? const [])) if (d is Map) Mensaje.desde(d)];
    return desde > 0 ? l : l.reversed.toList();
  }

  /// Manda texto, una canción o una lista (tarjeta).
  Future<Mensaje> enviar(String chat, {String texto = '', Json? pista, TarjetaLista? lista}) async {
    final r = await sesion.pedir('POST', 'mensajes',
        cuerpo: {
          'chat': chat,
          'texto': texto.trim(),
          if (pista != null) 'pista': Coleccion.paraNube(pista),
          if (lista != null) 'lista': lista.aJson(),
        },
        cabeceras: {'Prefer': 'return=representation'});
    return Mensaje.desde((r as List).first as Map);
  }

  Future<void> marcarLeido(String chat) async {
    try {
      await sesion.pedir('POST', 'rpc/marcar_leido', cuerpo: {'p_chat': chat});
    } catch (_) {}
  }

  /// "Mezcla con un amigo": {afinidad, comunes, mezcla, artistas_comunes}.
  Future<Json> mezcla(String chat) async {
    final r = await sesion.pedir('POST', 'rpc/mezcla', cuerpo: {'p_chat': chat});
    return r is Map ? Map<String, dynamic>.from(r) : {};
  }

  /// «Lo que los dos aman» (supabase/chat_musical.sql): hasta 5 canciones que les gustan a los dos. Solo
  /// llegan las coincidencias. Con el perfil privado o las estadísticas ocultas, [EnComun.permitido] es falso.
  Future<EnComun> loQueLosDosAman(String otro, {int limite = 5}) async {
    final r = await sesion.pedir('POST', 'rpc/lo_que_los_dos_aman', cuerpo: {'p_otro': otro, 'p_limite': limite});
    return EnComun.desde(r);
  }

  /// La mezcla con alguien: {permitido, motivo, afinidad, comunes, mias, suyas, artistas_comunes}. Con una
  /// base vieja (sin chat_musical.sql) y un [chat], usa la «Mezcla» de siempre.
  Future<Json> mezclaCon(String otro, {String? chat}) async {
    try {
      final r = await sesion.pedir('POST', 'rpc/mezcla_con', cuerpo: {'p_otro': otro});
      return r is Map ? Map<String, dynamic>.from(r) : {};
    } on SinConexion {
      rethrow;
    } on ErrorNube {
      if (chat == null) rethrow;
      final m = await mezcla(chat);
      return {...m, 'permitido': true, 'antigua': true};
    }
  }

  /// La cola de «Escuchar nuestra mezcla»: lo común primero y luego alternando lo mío y lo suyo, sin
  /// repetir. Con la respuesta de la mezcla de siempre (sin «mias»/«suyas») usa su orden.
  static List<Json> colaMezcla(Json m) {
    if (m['antigua'] == true || (m['mias'] == null && m['suyas'] == null)) {
      return [for (final p in (mixDeMezcla(m, '', '')['pistas'] as List)) Map<String, dynamic>.from(p as Map)];
    }
    List<Map> lista(String k) => (m[k] as List? ?? const []).whereType<Map>().toList();
    final comunes = lista('comunes'), mias = lista('mias'), suyas = lista('suyas');
    final r = <Json>[];
    final vistas = <String>{};
    void sumar(Map p) {
      final x = pistaJugable(Map<String, dynamic>.from(p));
      if ('${x['video_id']}'.isNotEmpty && vistas.add('${x['video_id']}')) r.add(x);
    }
    comunes.forEach(sumar);
    for (var i = 0; i < mias.length || i < suyas.length; i++) {
      if (i < mias.length) sumar(mias[i]);
      if (i < suyas.length) sumar(suyas[i]);
    }
    return r;
  }

  /// La mezcla como mix (para abrirla como cualquier otro), con la cola de [colaMezcla].
  static Json mixDeMezclaCon(Json m, String nombre, String id) {
    final pistas = colaMezcla(m);
    final afinidad = (m['afinidad'] as num?)?.toInt() ?? 0;
    final artistas = [for (final a in (m['artistas_comunes'] as List? ?? const [])) '$a'];
    return {
      'tipo': 'mix',
      'id': 'mezcla_$id',
      'titulo': 'Nuestra mezcla con $nombre',
      'subtitulo': 'Coinciden en un $afinidad %'
          '${artistas.isEmpty ? '' : ' · Los dos escuchan a ${artistas.take(3).join(', ')}'}',
      'descripcion': 'Primero lo que aman los dos y luego, por turnos, lo que más escucha cada uno.',
      'miniatura': pistas.isEmpty ? '' : '${pistas.first['miniatura'] ?? ''}',
      'afinidad': afinidad,
      'pistas': pistas,
      'total': pistas.length,
    };
  }

  /// Arma el mix de la mezcla para abrirlo como cualquier otro.
  static Json mixDeMezcla(Json m, String nombreAmigo, String chat) {
    final pistas = <Json>[];
    final vistas = <String>{};
    final comunes = (m['comunes'] as List? ?? const []).whereType<Map>().toList();
    final resto = (m['mezcla'] as List? ?? const []).whereType<Map>().toList();
    // primero algo en común, luego alternando lo de cada uno
    var i = 0, j = 0;
    while (i < comunes.length || j < resto.length) {
      for (final p in [if (i < comunes.length) comunes[i++], if (j < resto.length) resto[j++],
        if (j < resto.length) resto[j++]]) {
        final x = pistaJugable(Map<String, dynamic>.from(p));
        if (x['video_id'] != '' && vistas.add('${x['video_id']}')) pistas.add(x);
      }
    }
    final afinidad = (m['afinidad'] as num?)?.toInt() ?? 0;
    final artistas = [for (final a in (m['artistas_comunes'] as List? ?? const [])) '$a'];
    return {
      'tipo': 'mix',
      'id': 'mezcla_$chat',
      'titulo': 'Tu mezcla con $nombreAmigo',
      'subtitulo': 'Coinciden en un $afinidad %'
          '${artistas.isEmpty ? '' : ' · Los dos escuchan a ${artistas.take(3).join(', ')}'}',
      'descripcion': 'Lo que más escuchan los dos, mezclado. Se actualiza con lo que vayan oyendo.',
      'miniatura': pistas.isEmpty ? '' : '${pistas.first['miniatura'] ?? ''}',
      'afinidad': afinidad,
      'pistas': pistas,
      'total': pistas.length,
    };
  }

  /// Una canción guardada en la nube vuelve a poder sonar (video_id y portada).
  static Json pistaJugable(Json p) {
    final clave = '${p['clave'] ?? ''}';
    var vid = '${p['video_id'] ?? ''}';
    if (vid.isEmpty && clave.startsWith('yt:')) vid = clave.substring(3);
    return {
      ...p,
      'tipo': 'pista',
      'clave': clave.isNotEmpty ? clave : 'yt:$vid',
      'video_id': vid,
      if ('${p['miniatura'] ?? ''}'.isEmpty && vid.isNotEmpty) 'miniatura': 'https://i.ytimg.com/vi/$vid/hqdefault.jpg',
    };
  }
}

/// «Lo que los dos aman»: las canciones en común (hasta 5) o por qué no se pueden ver.
class EnComun {
  const EnComun({required this.permitido, this.motivo = '', this.canciones = const []});
  final bool permitido;

  /// no_disponible · privado · ocultas (vacío si está permitido).
  final String motivo;
  final List<Json> canciones;

  static EnComun desde(Object? r) {
    if (r is! Map) return const EnComun(permitido: false, motivo: 'no_disponible');
    return EnComun(
      permitido: r['permitido'] == true,
      motivo: '${r['motivo'] ?? ''}',
      canciones: [
        for (final c in (r['canciones'] as List? ?? const []))
          if (c is Map) Chat.pistaJugable(Map<String, dynamic>.from(c))
      ].where((p) => '${p['video_id']}'.isNotEmpty).take(5).toList(),
    );
  }

  /// La razón contada sin jerga (vacía si está permitido).
  String explicacion(String nombre) => switch (motivo) {
        '' => '',
        'privado' => 'El perfil de $nombre es privado: cuando sean amigos podrán ver lo que tienen en común.',
        'ocultas' => '$nombre prefiere no mostrar lo que escucha, así que no se pueden comparar sus gustos.',
        _ => 'Ahora no se pueden comparar sus gustos.',
      };
}

/// La invitación a «Escuchar juntos» que se manda por el chat. Va como texto normal (las versiones de antes
/// la leen tal cual, con el código a la vista); las nuevas la ven como una tarjeta con «Unirme».
class InvitacionJuntos {
  const InvitacionJuntos(this.codigo, {this.titulo = ''});
  final String codigo;

  /// La canción con la que empieza (puede ir vacía).
  final String titulo;

  static final _enlace = RegExp(r'caudal://juntos\?sala=([A-Z0-9]{6})');
  static final _cancion = RegExp(r'«([^»]{1,150})»');

  /// El texto del mensaje.
  static String texto(String codigo, {String titulo = ''}) {
    final t = titulo.trim();
    return '🎧 ¡Escuchemos juntos${t.isEmpty ? '' : ' «$t»'}! Entra en mi sala con el código $codigo '
        'o con este enlace: caudal://juntos?sala=$codigo';
  }

  /// Nula si el texto no es una invitación.
  static InvitacionJuntos? de(String texto) {
    final m = _enlace.firstMatch(texto);
    if (m == null || !texto.startsWith('🎧')) return null;
    return InvitacionJuntos(m.group(1)!, titulo: _cancion.firstMatch(texto)?.group(1) ?? '');
  }
}