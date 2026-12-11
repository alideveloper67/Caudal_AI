import 'nube.dart';

/// Redes sociales en el perfil (supabase/redes_perfil.sql): Instagram, TikTok, X, Facebook, YouTube,
/// Spotify, SoundCloud y una web propia. Pensado para artistas y DJs, pero sirve a cualquiera.
///
/// La normalización es LA MISMA que hace el servidor (red_normalizar): la app avisa antes de enviar y el
/// servidor vuelve a comprobarlo y guarda solo enlaces limpios de los dominios de cada red. Los casos de
/// prueba son compartidos: supabase/pruebas/redes_perfil_casos.json.

/// Una red de la lista.
enum RedSocial {
  instagram('instagram', 'Instagram', '@usuario o enlace de tu perfil'),
  tiktok('tiktok', 'TikTok', '@usuario o enlace de tu perfil'),
  x('x', 'X (Twitter)', '@usuario o enlace de tu perfil'),
  facebook('facebook', 'Facebook', 'Usuario o enlace de tu página'),
  youtube('youtube', 'YouTube', '@canal o enlace de tu canal'),
  spotify('spotify', 'Spotify', 'Enlace de tu perfil de artista'),
  soundcloud('soundcloud', 'SoundCloud', 'Usuario o enlace de tu perfil'),
  web('web', 'Web', 'Tu página, por ejemplo tumusica.com');

  const RedSocial(this.clave, this.nombre, this.pista);

  /// Como la guarda el servidor.
  final String clave;

  /// Como se le enseña a la persona.
  final String nombre;

  /// Texto de ayuda del campo.
  final String pista;

  static RedSocial? de(String clave) {
    for (final r in values) {
      if (r.clave == clave) return r;
    }
    return null;
  }
}

/// Una red ya guardada: siempre un enlace normalizado.
class RedPerfil {
  const RedPerfil(this.red, this.url);
  final RedSocial red;
  final String url;

  /// Lo que se lee en voz alta / en la etiqueta: «@dj.alex», «tumusica.com».
  String get visible => RedesPerfil.visible(red, url);

  @override
  bool operator ==(Object other) => other is RedPerfil && other.red == red && other.url == url;

  @override
  int get hashCode => Object.hash(red, url);
}

/// El valor no corresponde a la red: [mensaje] es para la persona.
class RedNoValida implements Exception {
  const RedNoValida(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

class RedesPerfil {
  RedesPerfil._();

  static const maximo = 8;

  // ------------------------------------------------------------ leer lo que manda el servidor

  /// Tolerante: lo que no se entiende o no se puede volver a normalizar se descarta (nunca se abre).
  static List<RedPerfil> desde(Object? v) {
    if (v is! List) return const [];
    final vistos = <RedSocial, String>{};
    for (final x in v) {
      if (x is! Map) continue;
      final red = RedSocial.de('${x['red'] ?? ''}');
      final url = x['url'];
      if (red == null || url is! String || vistos.containsKey(red)) continue;
      final limpia = probar(red, url);
      if (limpia != null) vistos[red] = limpia;
    }
    return [
      for (final r in RedSocial.values)
        if (vistos[r] != null) RedPerfil(r, vistos[r]!),
    ].take(maximo).toList();
  }

  /// Normaliza sin lanzar: null si no vale o está vacío.
  static String? probar(RedSocial red, String valor) {
    try {
      return normalizar(red, valor);
    } on RedNoValida {
      return null;
    }
  }

  /// «@usuario» para las redes, el dominio y la ruta para la web.
  static String visible(RedSocial red, String url) {
    final u = Uri.tryParse(url);
    if (u == null) return url;
    final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
    switch (red) {
      case RedSocial.web:
        final ruta = u.path == '/' ? '' : u.path;
        return '${u.host.replaceFirst(RegExp(r'^www\.'), '')}$ruta';
      case RedSocial.facebook:
        if (segs.isNotEmpty && segs.first == 'profile.php') return 'Facebook';
        return segs.isEmpty ? 'Facebook' : segs.first;
      case RedSocial.spotify:
        return segs.isNotEmpty && segs.first == 'artist' ? 'Spotify' : (segs.length > 1 ? segs[1] : 'Spotify');
      case RedSocial.youtube:
        if (segs.isEmpty) return 'YouTube';
        if (segs.first.startsWith('@')) return segs.first;
        return segs.first == 'channel' ? 'YouTube' : segs.last;
      case RedSocial.tiktok:
        return segs.isEmpty ? 'TikTok' : segs.first;
      case RedSocial.instagram:
      case RedSocial.x:
      case RedSocial.soundcloud:
        return segs.isEmpty ? red.nombre : '@${segs.first}';
    }
  }

  // ------------------------------------------------------------ normalizar (igual que red_normalizar)

  static final _malos = RegExp('[\\s\\x00-\\x1F\\x7F<>"\'`\\\\{}|^]');
  static final _esquema = RegExp(r'^([A-Za-z][A-Za-z0-9+.\-]*)://(.*)$', dotAll: true);
  static final _esquemaSuelto = RegExp(r'^[a-z][a-z0-9+.\-]*:', caseSensitive: false);
  static final _dominio = RegExp(r'^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}|xn--[a-z0-9-]{1,59})$');

  static const _hosts = <RedSocial, List<String>>{
    RedSocial.instagram: ['instagram.com', 'instagr.am'],
    RedSocial.tiktok: ['tiktok.com'],
    RedSocial.x: ['x.com', 'twitter.com'],
    RedSocial.facebook: ['facebook.com', 'fb.com'],
    RedSocial.youtube: ['youtube.com', 'music.youtube.com'],
    RedSocial.spotify: ['open.spotify.com', 'play.spotify.com'],
    RedSocial.soundcloud: ['soundcloud.com'],
  };
  static const _familia = <RedSocial, String>{
    RedSocial.instagram: r'instagram\.com|instagr\.am',
    RedSocial.tiktok: r'tiktok\.com',
    RedSocial.x: r'x\.com|twitter\.com|t\.co',
    RedSocial.facebook: r'facebook\.com|fb\.com|fb\.me|fb\.watch',
    RedSocial.youtube: r'youtube\.com|youtu\.be',
    RedSocial.spotify: r'spotify\.com|spotify\.link',
    RedSocial.soundcloud: r'soundcloud\.com|snd\.sc',
  };
  static const _ejemplo = <RedSocial, String>{
    RedSocial.instagram: 'instagram.com/tu_usuario',
    RedSocial.tiktok: 'tiktok.com/@tu_usuario',
    RedSocial.x: 'x.com/tu_usuario',
    RedSocial.facebook: 'facebook.com/tu_usuario',
    RedSocial.youtube: 'youtube.com/@tu_canal',
    RedSocial.spotify: 'open.spotify.com/artist/…',
    RedSocial.soundcloud: 'soundcloud.com/tu_usuario',
  };
  static const _reservadas = <RedSocial, List<String>>{
    RedSocial.instagram: ['p', 'reel', 'reels', 'stories', 'explore', 'accounts', 'direct', 'tv', 's', 'about', 'legal'],
    RedSocial.x: ['home', 'i', 'intent', 'share', 'search', 'explore', 'hashtag', 'settings', 'messages',
      'notifications', 'compose', 'login', 'signup', 'tos', 'privacy'],
    RedSocial.facebook: ['groups', 'events', 'watch', 'share', 'sharer', 'sharer.php', 'photo.php', 'photo', 'photos',
      'story.php', 'permalink.php', 'login', 'login.php', 'marketplace', 'reel', 'reels', 'gaming', 'pages', 'hashtag',
      'home.php', 'friends', 'search', 'help', 'stories'],
    RedSocial.soundcloud: ['discover', 'search', 'stream', 'upload', 'you', 'settings', 'charts', 'pages',
      'terms-of-use', 'messages', 'notifications', 'feed', 'signin', 'people', 'tags'],
  };

  static String _nombre(RedSocial r) => r == RedSocial.web ? 'tu web' : r.nombre;

  /// El enlace limpio de [red] para lo que escribió la persona («@usuario», «usuario» o el enlace pegado).
  /// Null si está vacío. Lanza [RedNoValida] con un mensaje claro si no corresponde a la red.
  static String? normalizar(RedSocial red, String valor) {
    var v = valor.trim();
    final nombre = _nombre(red);
    if (v.isEmpty) return null;
    if (v.length > 300) throw RedNoValida('El enlace de $nombre es demasiado largo.');
    if (_malos.hasMatch(v)) throw RedNoValida('El enlace de $nombre tiene espacios o caracteres que no van.');
    if (red == RedSocial.web) return _web(v);

    final perfilMsg =
        'Pega el enlace de tu perfil de $nombre (por ejemplo ${_ejemplo[red]}) o escribe tu @usuario.';
    final familia = RegExp('(^|\\.)(${_familia[red]})\$');
    final reservadas = _reservadas[red] ?? const <String>[];

    if (red == RedSocial.spotify) {
      final m = RegExp(r'^spotify:(artist|user):([A-Za-z0-9._\-]{1,64})$', caseSensitive: false).firstMatch(v);
      if (m != null) v = 'https://open.spotify.com/${m[1]!.toLowerCase()}/${m[2]}';
    }

    final sinConsulta = v.split('?').first.split('#').first.toLowerCase();
    final esUrl = !v.startsWith('@') &&
        (_esquemaSuelto.hasMatch(v) || v.contains('/') || familia.hasMatch(sinConsulta) || sinConsulta.endsWith('.com'));

    var u = '';
    var segs = <String>[];
    var consulta = '';
    if (esUrl) {
      String resto;
      final m = _esquema.firstMatch(v);
      if (m != null) {
        if (!['http', 'https'].contains(m[1]!.toLowerCase())) throw RedNoValida(perfilMsg);
        resto = m[2]!;
      } else if (_esquemaSuelto.hasMatch(v) && !RegExp(r'^[a-z0-9.\-]+:[0-9]', caseSensitive: false).hasMatch(v)) {
        throw RedNoValida(perfilMsg);
      } else {
        resto = v;
      }
      final p = RegExp(r'^([^/?#]*)([^?#]*)(\?[^#]*)?').firstMatch(resto)!;
      var host = p[1]!.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
      final ruta = p[2] ?? '';
      consulta = p[3] == null ? '' : p[3]!.substring(1);
      host = host.replaceFirst(RegExp(r'^(www\.|m\.|mobile\.|web\.)'), '');
      if (!familia.hasMatch(host)) throw RedNoValida('Ese enlace no es de $nombre. $perfilMsg');
      if (!_hosts[red]!.contains(host)) throw RedNoValida(perfilMsg);
      segs = ruta.split('/').where((s) => s.isNotEmpty).toList();
      if (segs.isEmpty) throw RedNoValida(perfilMsg);
    } else {
      u = v.replaceFirst(RegExp(r'^@'), '');
      if (u.isEmpty || u.contains('@') || u.contains('/') || u.contains('?')) throw RedNoValida(perfilMsg);
    }

    bool reservada(String s) => reservadas.contains(s.toLowerCase());
    bool vale(String patron, String s) => RegExp(patron).hasMatch(s);

    switch (red) {
      case RedSocial.instagram:
        if (esUrl) {
          if (reservada(segs[0])) throw RedNoValida(perfilMsg);
          u = segs[0];
        }
        if (!vale(r'^[A-Za-z0-9._]{1,30}$', u)) {
          throw const RedNoValida(
              'Ese usuario de Instagram no vale: solo letras, números, puntos y guiones bajos (hasta 30).');
        }
        return 'https://www.instagram.com/${u.toLowerCase()}';

      case RedSocial.tiktok:
        if (esUrl) {
          if (!segs[0].startsWith('@')) throw RedNoValida(perfilMsg);
          u = segs[0].substring(1);
        }
        if (!vale(r'^[A-Za-z0-9._]{2,24}$', u)) {
          throw const RedNoValida(
              'Ese usuario de TikTok no vale: solo letras, números, puntos y guiones bajos (de 2 a 24).');
        }
        return 'https://www.tiktok.com/@${u.toLowerCase()}';

      case RedSocial.x:
        if (esUrl) {
          if (reservada(segs[0])) throw RedNoValida(perfilMsg);
          u = segs[0];
        }
        if (!vale(r'^[A-Za-z0-9_]{1,15}$', u)) {
          throw const RedNoValida('Ese usuario de X no vale: solo letras, números y guiones bajos (hasta 15).');
        }
        return 'https://x.com/${u.toLowerCase()}';

      case RedSocial.facebook:
        if (esUrl) {
          if (segs[0].toLowerCase() == 'profile.php') {
            final m = RegExp(r'(^|&)id=([0-9]{5,20})(&|$)').firstMatch(consulta);
            if (m == null) throw RedNoValida(perfilMsg);
            return 'https://www.facebook.com/profile.php?id=${m[2]}';
          }
          if (segs[0].toLowerCase() == 'people' && segs.length >= 3 && vale(r'^[0-9]{5,20}$', segs[2])) {
            return 'https://www.facebook.com/profile.php?id=${segs[2]}';
          }
          if (reservada(segs[0])) throw RedNoValida(perfilMsg);
          u = segs[0];
        } else if (vale(r'^[0-9]{5,20}$', u)) {
          return 'https://www.facebook.com/profile.php?id=$u';
        }
        if (!vale(r'^[A-Za-z0-9.\-]{5,50}$', u)) {
          throw const RedNoValida('Ese usuario de Facebook no vale: solo letras, números y puntos (al menos 5).');
        }
        return 'https://www.facebook.com/${u.toLowerCase()}';

      case RedSocial.youtube:
        if (esUrl) {
          if (segs[0].startsWith('@')) {
            u = segs[0].substring(1);
          } else if (segs[0].toLowerCase() == 'channel' && segs.length >= 2 && vale(r'^UC[A-Za-z0-9_\-]{22}$', segs[1])) {
            return 'https://www.youtube.com/channel/${segs[1]}';
          } else if (['c', 'user'].contains(segs[0].toLowerCase()) &&
              segs.length >= 2 &&
              vale(r'^[A-Za-z0-9._\-]{1,100}$', segs[1])) {
            return 'https://www.youtube.com/${segs[0].toLowerCase()}/${segs[1]}';
          } else {
            throw const RedNoValida(
                'Pega el enlace de tu canal de YouTube (por ejemplo youtube.com/@tu_canal), no el de un video.');
          }
        } else if (vale(r'^UC[A-Za-z0-9_\-]{22}$', u)) {
          return 'https://www.youtube.com/channel/$u';
        }
        if (!vale(r'^[A-Za-z0-9._\-]{3,30}$', u)) {
          throw const RedNoValida('Ese canal de YouTube no vale: solo letras, números, puntos, guiones (de 3 a 30).');
        }
        return 'https://www.youtube.com/@${u.toLowerCase()}';

      case RedSocial.spotify:
        if (esUrl) {
          if (RegExp(r'^intl-[a-z]{2}(-[a-z]{2})?$', caseSensitive: false).hasMatch(segs[0])) segs = segs.sublist(1);
          if (segs.length >= 2) {
            if (segs[0].toLowerCase() == 'artist' && vale(r'^[A-Za-z0-9]{22}$', segs[1])) {
              return 'https://open.spotify.com/artist/${segs[1]}';
            }
            if (segs[0].toLowerCase() == 'user' && vale(r'^[A-Za-z0-9._\-]{1,64}$', segs[1])) {
              return 'https://open.spotify.com/user/${segs[1]}';
            }
          }
          throw const RedNoValida('Pega el enlace de tu perfil de artista o de usuario de Spotify '
              '(open.spotify.com/artist/… o /user/…), no el de una canción o lista.');
        }
        if (vale(r'^[A-Za-z0-9]{22}$', u)) return 'https://open.spotify.com/artist/$u';
        if (vale(r'^[A-Za-z0-9._\-]{1,64}$', u)) return 'https://open.spotify.com/user/$u';
        throw const RedNoValida(
            'Ese usuario de Spotify no vale. Mejor pega el enlace de tu perfil (open.spotify.com/artist/…).');

      case RedSocial.soundcloud:
        if (esUrl) {
          if (reservada(segs[0])) throw RedNoValida(perfilMsg);
          u = segs[0];
        }
        if (!vale(r'^[A-Za-z0-9_\-]{3,25}$', u)) {
          throw const RedNoValida(
              'Ese usuario de SoundCloud no vale: solo letras, números, guiones y guiones bajos (de 3 a 25).');
        }
        return 'https://soundcloud.com/${u.toLowerCase()}';

      case RedSocial.web:
        return _web(v);
    }
  }

  static String _web(String v) {
    String esquema;
    String resto;
    final m = _esquema.firstMatch(v);
    if (m != null) {
      esquema = m[1]!.toLowerCase();
      resto = m[2]!;
    } else if (RegExp(r'^(javascript|data|vbscript|file|mailto|tel|blob|about|intent|content):', caseSensitive: false)
        .hasMatch(v)) {
      throw const RedNoValida('Tu web debe empezar con https:// o http://.');
    } else {
      esquema = 'https';
      resto = v;
    }
    if (esquema != 'http' && esquema != 'https') throw const RedNoValida('Tu web debe empezar con https:// o http://.');
    final p = RegExp(r'^([^/?#]*)(.*)$', dotAll: true).firstMatch(resto)!;
    var host = p[1]!.toLowerCase();
    var ruta = p[2]!;
    if (host.contains('@') || host.contains(':')) {
      throw const RedNoValida('Escribe solo la dirección de tu web (por ejemplo https://tumusica.com).');
    }
    host = host.replaceFirst(RegExp(r'\.$'), '');
    if (host.length > 253 || !_dominio.hasMatch(host)) {
      throw const RedNoValida('Esa web no parece una dirección válida (por ejemplo https://tumusica.com).');
    }
    ruta = ruta.replaceFirst(RegExp(r'#.*$', dotAll: true), '');
    if (!RegExp(r"^[-A-Za-z0-9._~:/?@!$&()*+,;=%]*$").hasMatch(ruta)) {
      throw const RedNoValida('El enlace de tu web tiene caracteres que no van.');
    }
    if (ruta == '/') ruta = '';
    return '$esquema://$host$ruta';
  }

  /// Revisa todo lo que escribió la persona antes de enviarlo: el primer error con el nombre de la red,
  /// o null si todo vale.
  static String? revisar(Map<RedSocial, String> valores) {
    var n = 0;
    for (final r in RedSocial.values) {
      final v = valores[r] ?? '';
      try {
        if (normalizar(r, v) != null) n++;
      } on RedNoValida catch (e) {
        return r == RedSocial.web ? e.mensaje : '${r.nombre}: ${e.mensaje}';
      }
    }
    if (n > maximo) return 'Puedes dejar hasta $maximo redes.';
    return null;
  }
}

/// Llama a las funciones de supabase/redes_perfil.sql. Si el servidor aún no tiene el archivo aplicado,
/// leer devuelve null (la pantalla no enseña la sección) y nada se rompe.
class RedesPerfilApi {
  RedesPerfilApi(this._llamar);
  factory RedesPerfilApi.de(Sesion sesion) => RedesPerfilApi(sesion.rpc);

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  static String _u(String usuario) => usuario.trim().replaceFirst('@', '').toLowerCase();

  /// Las redes que puedo ver de [usuario]: null si no puedo ver su perfil o el servidor no lo sabe aún.
  Future<List<RedPerfil>?> de(String usuario) async {
    try {
      final r = await _llamar('redes_perfil', {'p_usuario': _u(usuario)});
      return r == null ? null : RedesPerfil.desde(r);
    } on SinConexion {
      rethrow;
    } on ErrorNube {
      return null;
    }
  }

  /// Guarda TODAS mis redes (lo vacío se borra). Devuelve cómo quedaron. Los errores del servidor
  /// llegan como [ErrorNube] con el mensaje para la persona.
  Future<List<RedPerfil>> guardar(Map<RedSocial, String> valores) async {
    final r = await _llamar('guardar_redes_perfil', {
      'p_redes': {for (final e in valores.entries) e.key.clave: e.value.trim()},
    });
    return RedesPerfil.desde(r);
  }
}
