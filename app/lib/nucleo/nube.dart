import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'json_aparte.dart';

/// Conexion con Supabase: las cuentas y la biblioteca compartidas con Caudal
/// para Windows (misma base de datos y mismas reglas que nube.py).
///
/// La clave de aqui es la PUBLICA del proyecto: esta hecha para ir dentro de
/// las apps. La seguridad la ponen las reglas de la base de datos (cada usuario
/// solo ve y toca lo suyo).
class Nube {
  static const url = 'https://nztirmwqykbxadidpzzt.supabase.co';
  static const clavePublica = 'sb_publishable_ga4gKRk0czj044G-xPptSQ_BZ_sTZLl';
  static const dominio = 'usuarios.caudal.app';
  static const _espera = Duration(seconds: 15);

  static String correoDe(String usuario) => '${usuario.trim().toLowerCase()}@$dominio';

  static Future<http.Response> _peticion(String metodo, String ruta,
      {String? token, Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    final cab = {
      'apikey': clavePublica,
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      ...cabeceras,
    };
    final req = http.Request(metodo, Uri.parse(url + ruta))..headers.addAll(cab);
    if (cuerpo != null) req.body = jsonEncode(cuerpo);
    try {
      final resp = await http.Response.fromStream(await req.send().timeout(_espera))
          .timeout(_espera);
      return resp;
    } on SocketException {
      throw const SinConexion();
    } on TimeoutException {
      throw const SinConexion();
    } on http.ClientException {
      throw const SinConexion();
    } on TlsException {
      // wifi de un hotel o aeropuerto que intercepta la conexión: es como no tener internet
      throw const SinConexion();
    } on HttpException {
      throw const SinConexion();
    }
  }

  /// ¿La respuesta dice que la sesión guardada ya no vale? (la única razón para cerrarla)
  /// Solo cuenta lo que contesta Supabase de verdad (un JSON): la página HTML de un portal wifi o de un
  /// proxy que diga «invalid» o «refresh» nunca cierra la sesión.
  static bool sesionInvalida(int estado, String cuerpo) {
    if (estado != 400 && estado != 401 && estado != 403) return false;
    Object? d;
    try {
      d = jsonDecode(cuerpo);
    } catch (_) {
      return false;
    }
    if (d is! Map) return false;
    final m = d;
    final t = ['error', 'error_code', 'code', 'error_description', 'msg', 'message']
        .map((k) => '${m[k] ?? ''}')
        .join(' ')
        .toLowerCase();
    return t.contains('invalid_grant') || t.contains('refresh_token_not_found') ||
        t.contains('session_not_found') || t.contains('user_not_found') ||
        (t.contains('refresh') && (t.contains('not found') || t.contains('invalid') ||
            t.contains('revoked') || t.contains('already used')));
  }

  static ErrorNube _traducir(http.Response r) {
    var texto = '';
    try {
      final d = jsonDecode(r.body);
      if (d is Map) {
        texto = ['msg', 'message', 'error_description', 'error', 'code']
            .map((k) => '${d[k] ?? ''}')
            .join(' ')
            .toLowerCase();
      }
    } catch (_) {}
    if (texto.contains('invalid login') || texto.contains('invalid_grant') ||
        texto.contains('invalid_credentials')) {
      return const ErrorNube('Usuario o contraseña incorrectos.');
    }
    if (texto.contains('already registered') || texto.contains('already exists') ||
        texto.contains('user_already_exists')) {
      return const ErrorNube('Ese usuario ya existe. Inicia sesión o elige otro.');
    }
    if (texto.contains('password') && (texto.contains('short') || texto.contains('least'))) {
      return const ErrorNube('La contraseña es demasiado corta (mínimo 6 caracteres).');
    }
    if (r.statusCode == 429 || texto.contains('rate limit')) {
      return const ErrorNube('Demasiados intentos seguidos. Espera un minuto.');
    }
    if (texto.contains('refresh') && (texto.contains('not found') || texto.contains('invalid'))) {
      return const ErrorNube('La sesión guardada caducó. Vuelve a iniciar sesión.');
    }
    final directo = mensajeDirecto(r.body);
    if (directo != null) return ErrorNube(directo);
    final social = _traducirSocial(texto);
    if (social != null) return ErrorNube(social);
    return ErrorNube('El servidor de cuentas respondió un error (${r.statusCode}).');
  }

  /// Avisos del servidor que ya vienen escritos para personas (el panel «Moderadores»: «No existe la
  /// cuenta @x.», «Solo los dueños de Caudal…») y se dicen tal cual. Se deja visible para probarlo.
  static String? mensajeDirecto(String cuerpo) {
    try {
      final d = jsonDecode(cuerpo);
      final m = d is Map ? '${d['message'] ?? ''}'.trim() : '';
      if (m.startsWith('No existe la cuenta @') || m.startsWith('Solo los dueños de Caudal')) return m;
    } catch (_) {}
    return null;
  }

  /// Los avisos de la parte social (amigos, perfiles, música) en lenguaje normal.
  /// Se deja visible para poder probarlo.
  static String? traducirSocial(String texto) => _traducirSocial(texto.toLowerCase());

  static String? _traducirSocial(String t) {
    const casos = <String, String>{
      'primero deben ser amigos': 'Para escribirse primero tienen que ser amigos. Envía una solicitud de amistad.',
      'espera unos dias': 'Esa persona rechazó tu solicitud hace poco. Podrás volver a enviarla pasados 30 días.',
      'demasiadas solicitudes': 'Tienes demasiadas solicitudes pendientes. Espera a que respondan o cancela alguna.',
      'no se puede enviar': 'No se puede enviar la solicitud a esta persona.',
      'esa persona no existe': 'Esa persona ya no existe en Caudal.',
      'solicitud no encontrada': 'Esa solicitud ya no está disponible. Actualiza la lista.',
      'ese perfil no es publico': 'Ese perfil es privado, así que no se le puede dar me gusta.',
      'la cancion necesita una portada': 'Para subir una canción necesitas elegir su carátula.',
      'ya subiste 30 canciones': 'Ya subiste 30 canciones, que es el máximo. Borra alguna para subir otra.',
      'ya subiste 10 canciones': 'Hoy ya subiste 10 canciones, que es el máximo por día. Sigue mañana.',
      'ruta no valida': 'No se pudo registrar el archivo. Vuelve a intentarlo.',
      'sin sesion': 'Tu sesión terminó. Vuelve a iniciar sesión.',
      'no tienes permiso para revisar': 'Esta cuenta no puede revisar música.',
      'ya no esta pendiente': 'Esa canción ya fue revisada por otra persona.',
      // listas compartidas (supabase/listas.sql)
      'ese código no existe o la lista': 'Ese código no existe o la lista ya no se comparte. Revisa que esté bien escrito.',
      'no te puedes unir': 'No puedes unirte a esta lista.',
      'ya tiene 20 personas': 'Esta lista ya está llena (20 personas). Pídele a su dueño que haga lugar.',
      // listas_colaboradores.sql subió el tope a 50 personas
      'ya tiene 50 personas': 'Esta lista ya está llena (50 personas). Pídele a su dueño que haga lugar.',
      'esa lista no existe o no es tuya': 'Esa lista ya no existe o no es tuya. Si la acabas de crear, espera unos segundos a que se envíe y vuelve a probar.',
      'no tienes acceso a esa lista': 'Ya no tienes acceso a esa lista. Puede que su dueño haya dejado de compartirla.',
      'solo puedes escuchar': 'En esta lista solo puedes escuchar: no puedes añadir ni quitar canciones.',
      'solo puedes quitar las canciones que añadiste': 'Solo puedes quitar las canciones que añadiste tú.',
      'admite hasta 200000': 'Esta lista ya llegó al máximo de 200000 canciones.',
      'no estás en esa lista': 'Ya no estás en esa lista.',
      'esa persona no está en la lista': 'Esa persona ya no está en la lista.',
      'solo el dueño de la lista': 'Solo el dueño de la lista puede quitar a alguien.',
      'necesitas iniciar sesión': 'Tu sesión terminó. Vuelve a iniciar sesión.',
      // grupos (supabase/grupos.sql)
      'entra con tu cuenta': 'Entra con tu cuenta para usar los grupos.',
      'al menos 3 letras': 'El nombre del grupo necesita al menos 3 letras.',
      'ya creaste 3 grupos hoy': 'Ya creaste 3 grupos hoy. Podrás crear otro mañana.',
      'ya tienes 20 grupos': 'Ya tienes 20 grupos. Borra alguno para crear otro.',
      'es privado (pide su código)': 'Ese grupo es privado: pide su código a alguien que esté dentro.',
      'ningún grupo con ese código': 'No hay ningún grupo con ese código. Revisa que esté bien escrito.',
      'no puedes volver a entrar': 'Te sacaron de este grupo y no puedes volver a entrar.',
      'el grupo está lleno': 'El grupo está lleno.',
      'ya estás en 100 grupos': 'Ya estás en 100 grupos. Sal de alguno para entrar a otro.',
      'este grupo está cerrado': 'La moderación de Caudal cerró este grupo.',
      'no estás en este grupo': 'Ya no estás en este grupo.',
      'te silenció un rato': 'Quien modera el grupo te silenció un rato. Podrás volver a escribir más tarde.',
      'vas muy rápido': 'Vas muy rápido. Espera unos segundos.',
      'la nota de voz no llegó': 'La nota de voz no llegó. Vuelve a grabarla.',
      'dura como mucho 3 minutos': 'La nota de voz dura como mucho 3 minutos.',
      'el mensaje está vacío': 'El mensaje está vacío.',
      'esa canción no se puede compartir': 'Esa canción no se puede compartir.',
      'no puedes reportar tu propio': 'No puedes reportar tu propio mensaje.',
      'ese mensaje no existe': 'Ese mensaje ya no existe.',
      'solo quien lo escribió': 'Solo quien lo escribió o quien modera puede borrarlo.',
      'solo lo puede hacer quien modera': 'Eso solo lo puede hacer quien modera el grupo.',
      'ya hay 5 mensajes fijados': 'Ya hay 5 mensajes fijados. Quita alguno.',
      'no puedes hacerle eso': 'No puedes hacerle eso a esa persona.',
      'esa persona no está en el grupo': 'Esa persona ya no está en el grupo.',
      'no puedes cambiar tu propio rol': 'No puedes cambiar tu propio rol.',
      'se silencia como mucho': 'Se puede silenciar como mucho una semana.',
      // encuestas de los grupos (supabase/grupos_encuestas.sql)
      'ya hiciste 10 encuestas hoy': 'Ya hiciste 10 encuestas hoy. Podrás hacer otra mañana.',
      'la pregunta es muy corta': 'Escribe una pregunta un poco más larga (al menos 3 letras).',
      'de 2 a 6 opciones': 'Una encuesta lleva de 2 a 6 opciones.',
      'hay dos opciones iguales': 'Hay dos opciones iguales. Cambia una.',
      'canción o un texto': 'Cada opción necesita una canción o un texto.',
      'cierra en 1 hora': 'Elige cuándo cierra: 1 hora, 24 horas, 3 días o sin cierre.',
      'esa encuesta no existe': 'Esa encuesta ya no está disponible.',
      'encuesta está oculta': 'Esa encuesta está oculta por reportes. No se puede votar.',
      'encuesta ya cerró': 'Esta encuesta ya cerró. Mira cómo quedó.',
      'esa opción no existe': 'Esa opción ya no existe. Vuelve a abrir la encuesta.',
      'se elige una sola opción': 'En esta encuesta se elige una sola opción.',
      'quien hizo la encuesta o quien modera': 'Solo quien hizo la encuesta o quien modera el grupo puede cerrarla.',
      'moderación de caudal': 'Eso solo lo puede hacer la moderación de Caudal.',
      'no se puede': 'No se puede hacer eso con esta persona.',
    };
    for (final e in casos.entries) {
      if (t.contains(e.key)) return e.value;
    }
    if (t.contains('row-level security') || t.contains('policy')) {
      return 'No tienes permiso para hacer eso.';
    }
    if (t.contains('payload too large') || t.contains('too large') || t.contains('exceeded the maximum')) {
      return 'El archivo es demasiado grande.';
    }
    if (t.contains('mime') || t.contains('not supported') || t.contains('invalid_mime')) {
      return 'Ese tipo de archivo no es válido.';
    }
    return null;
  }

  /// Una función pública de la base, sin sesión (la pared de agradecimiento, por ejemplo).
  static Future<dynamic> rpcPublico(String nombre, [Map<String, dynamic> parametros = const {}]) async {
    final r = await _peticion('POST', '/rest/v1/rpc/$nombre', cuerpo: parametros);
    if (r.statusCode >= 300) throw _traducir(r);
    return r.body.trim().isEmpty ? null : jsonDecode(r.body);
  }

  static Future<bool> usuarioLibre(String usuario) async {
    final r = await _peticion('POST', '/rest/v1/rpc/usuario_libre', cuerpo: {'p_usuario': usuario});
    if (r.statusCode != 200) throw _traducir(r);
    return jsonDecode(r.body) == true;
  }

  /// [extra]: aceptación de los términos y datos básicos (fecha de
  /// nacimiento, país, género); el perfil los guarda al crearse.
  static Future<Sesion> registrar(String usuario, String clave, String nombre,
      {Map<String, dynamic> extra = const {}}) async {
    final r = await _peticion('POST', '/auth/v1/signup', cuerpo: {
      'email': correoDe(usuario),
      'password': clave,
      'data': {...extra, 'usuario': usuario.trim().toLowerCase(), 'nombre': nombre},
    });
    if (r.statusCode >= 300) throw _traducir(r);
    final d = jsonDecode(r.body) as Map<String, dynamic>;
    if (d['access_token'] == null) {
      throw const ErrorNube('La cuenta se creó pero no se pudo entrar. Inicia sesión.');
    }
    return Sesion.desde(d);
  }

  static Future<Sesion> entrar(String usuario, String clave) async {
    final r = await _peticion('POST', '/auth/v1/token?grant_type=password',
        cuerpo: {'email': correoDe(usuario), 'password': clave});
    if (r.statusCode >= 300) throw _traducir(r);
    return Sesion.desde(jsonDecode(r.body) as Map<String, dynamic>);
  }

  // ------------------------------------------------------------ Google

  /// ¿Tiene Supabase activado el acceso con Google? El boton solo aparece si si:
  /// asi no hay un boton roto mientras el proveedor no este configurado.
  static Future<bool> googleActivo() async {
    try {
      final r = await _peticion('GET', '/auth/v1/settings');
      if (r.statusCode != 200) return false;
      final d = jsonDecode(r.body);
      return d is Map && d['external'] is Map && (d['external'] as Map)['google'] == true;
    } catch (_) {
      return false;
    }
  }

  /// A donde vuelve el navegador despues de elegir la cuenta de Google.
  static const vueltaGoogle = 'caudal://acceso';

  /// Codigo secreto de un solo uso (PKCE): el navegador se lleva su huella y
  /// la app lo presenta al canjear; asi nadie mas puede usar el codigo.
  static String nuevoVerificador() {
    final r = Random.secure();
    const letras = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    return List.generate(64, (_) => letras[r.nextInt(letras.length)]).join();
  }

  static Uri urlGoogle(String verificador) {
    final huella = base64Url.encode(sha256.convert(ascii.encode(verificador)).bytes).replaceAll('=', '');
    return Uri.parse('$url/auth/v1/authorize').replace(queryParameters: {
      'provider': 'google',
      'redirect_to': vueltaGoogle,
      'code_challenge': huella,
      'code_challenge_method': 's256',
      'prompt': 'select_account',
    });
  }

  /// Cambia el codigo que trae caudal://acceso?code=... por una sesion.
  static Future<Sesion> canjearGoogle(String codigo, String verificador) async {
    final r = await _peticion('POST', '/auth/v1/token?grant_type=pkce',
        cuerpo: {'auth_code': codigo, 'code_verifier': verificador});
    if (r.statusCode >= 300) {
      final e = _traducir(r);
      if (e.mensaje.contains('(4')) {
        throw const ErrorNube('No se pudo terminar de entrar con Google. Vuelve a intentarlo.');
      }
      throw e;
    }
    return Sesion.desde(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// Renueva la sesión con su token de renovación. TODAS las renovaciones de la app pasan por
  /// [renovador]: una a la vez y compartida (ver [Renovador]).
  static Future<Sesion> renovar(String refresh) => renovador.renovar(refresh);

  /// El único que renueva tokens en este proceso.
  static Renovador renovador = Renovador(_renovarEnLaNube);

  static Future<Sesion> _renovarEnLaNube(String refresh) async {
    final r = await _peticion('POST', '/auth/v1/token?grant_type=refresh_token',
        cuerpo: {'refresh_token': refresh});
    if (r.statusCode >= 300) {
      // Solo «esta sesión ya no vale» la cierra. Supabase caído (5xx), demasiadas peticiones
      // (429) o un wifi que contesta su propia página: se sigue sin conexión, nunca se echa a nadie
      if (sesionInvalida(r.statusCode, r.body)) throw _traducir(r);
      throw const SinConexion();
    }
    return sesionDeRespuesta(r.body);
  }

  /// La sesión de una respuesta 200 de Supabase. Si no trae los dos tokens (un portal wifi que contesta
  /// 200 con su página, un proxy…) es como no tener red: guardar un token vacío o «null» haría que la
  /// próxima renovación fallara y Caudal pidiera iniciar sesión.
  static Sesion sesionDeRespuesta(String cuerpo) {
    try {
      final d = jsonDecode(cuerpo);
      if (d is! Map) throw const SinConexion();
      final acceso = d['access_token'];
      final refresh = d['refresh_token'];
      if (acceso is! String || acceso.isEmpty || refresh is! String || refresh.isEmpty) {
        throw const SinConexion();
      }
      return Sesion.desde(Map<String, dynamic>.from(d));
    } on SinConexion {
      rethrow;
    } catch (_) {
      throw const SinConexion();
    }
  }
}

/// Renueva la sesión de forma segura. Supabase cambia el token de renovación cada vez que se usa
/// y el viejo deja de valer; si alguien presenta un token viejo (de dos cambios atrás, o el mismo dos
/// veces separadas por más de unos segundos) Supabase lo toma como un robo y BORRA la sesión entera:
/// Caudal pedía iniciar sesión «solo». Aquí se garantiza que eso no lo provoque esta app:
///
/// * una renovación a la vez: quien llega con el mismo token se suma a la que está en marcha, y
///   quien llega con otro espera a que termine;
/// * lo ya renovado se recuerda: si alguna parte de la app (otra copia de la sesión) aún tiene un token
///   que ESTA app ya cambió, recibe el nuevo sin volver a presentar el viejo al servidor.
class Renovador {
  Renovador(this._pedir, {DateTime Function()? reloj}) : _reloj = reloj ?? DateTime.now;

  final Future<Sesion> Function(String refresh) _pedir;
  final DateTime Function() _reloj;

  Future<Sesion>? _enCurso;
  String? _enCursoDe;

  /// token viejo -> la sesión que lo reemplazó (copias: nadie las cambia por fuera).
  final Map<String, Sesion> _reemplazos = {};
  static const _maxRecordados = 32;

  /// Cuántas veces se fue de verdad al servidor (para las pruebas).
  int pedidos = 0;

  Future<Sesion> renovar(String refresh) {
    // 1) ¿este token ya lo cambió esta app? Se sigue la cadena hasta el más nuevo
    var vigente = refresh;
    Sesion? ultima;
    for (var i = 0; i < _maxRecordados; i++) {
      final r = _reemplazos[vigente];
      if (r == null || r.refresh == vigente) break;
      ultima = r;
      vigente = r.refresh;
    }
    if (ultima != null && ultima.expira.isAfter(_reloj().add(const Duration(minutes: 2)))) {
      return Future<Sesion>.value(ultima.copia());
    }
    // 2) una a la vez
    final enCurso = _enCurso;
    if (enCurso != null) {
      if (_enCursoDe == vigente) return enCurso.then((s) => s.copia());
      return enCurso.then<void>((_) {}, onError: (Object _) {}).then((_) => renovar(refresh));
    }
    pedidos++;
    final pedido = _pedir(vigente).then((nueva) {
      _anotar(vigente, nueva);
      return nueva.copia();
    });
    _enCurso = pedido;
    _enCursoDe = vigente;
    unawaited(pedido.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_enCurso, pedido)) {
        _enCurso = null;
        _enCursoDe = null;
      }
    }));
    return pedido;
  }

  void _anotar(String viejo, Sesion nueva) {
    if (nueva.refresh.isEmpty || nueva.refresh == viejo) return;
    _reemplazos.remove(viejo);
    _reemplazos[viejo] = nueva.copia();
    while (_reemplazos.length > _maxRecordados) {
      _reemplazos.remove(_reemplazos.keys.first);
    }
  }
}

class Sesion {
  Sesion(this.userId, this.acceso, this.refresh, this.expira, [this.metadatos = const {}]);

  final String userId;
  String acceso;
  String refresh;
  DateTime expira;
  final Map<String, dynamic> metadatos;
  Future<void>? _renovando;

  /// Guardar el token nuevo en cuanto se renueva (lo pone [Cuenta]). El viejo deja de valer: si la app se
  /// cierra antes de guardarlo, la próxima vez pediría iniciar sesión.
  Future<void> Function()? alRenovar;

  /// Una copia independiente (los campos de una sesión cambian al renovarse).
  Sesion copia() => Sesion(userId, acceso, refresh, expira, metadatos);

  factory Sesion.desde(Map<String, dynamic> d) {
    final u = (d['user'] as Map?) ?? {};
    return Sesion(
      '${u['id']}',
      '${d['access_token']}',
      '${d['refresh_token']}',
      DateTime.now().add(Duration(seconds: (d['expires_in'] as num?)?.toInt() ?? 3600)),
      Map<String, dynamic>.from((u['user_metadata'] as Map?) ?? {}),
    );
  }

  /// El token vigente; se renueva solo cuando esta por caducar.
  Future<String> token() async {
    if (DateTime.now().isAfter(expira.subtract(const Duration(minutes: 2)))) {
      _renovando ??= () async {
        try {
          final nueva = await Nube.renovar(refresh);
          acceso = nueva.acceso;
          refresh = nueva.refresh;
          expira = nueva.expira;
          // el token nuevo se guarda ANTES de seguir: el viejo ya no vale
          try {
            await alRenovar?.call();
          } catch (_) {}
        } finally {
          _renovando = null;
        }
      }();
      await _renovando;
    }
    return acceso;
  }

  /// ¿El servidor dice que el token de acceso venció? (p. ej. el reloj del teléfono iba adelantado
  /// o atrasado y se creyó vigente): se renueva y se reintenta una vez.
  static bool accesoVencido(int estado, String cuerpo) {
    if (estado != 401) return false;
    final t = cuerpo.toLowerCase();
    return t.contains('jwt expired') || t.contains('token is expired') || t.contains('pgrst303');
  }

  /// Peticion a la API de datos (PostgREST).
  Future<dynamic> pedir(String metodo, String ruta,
      {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    var r = await Nube._peticion(metodo, '/rest/v1/$ruta',
        token: await token(), cuerpo: cuerpo, cabeceras: cabeceras);
    if (accesoVencido(r.statusCode, r.body)) {
      expira = DateTime(2000);
      r = await Nube._peticion(metodo, '/rest/v1/$ruta',
          token: await token(), cuerpo: cuerpo, cabeceras: cabeceras);
    }
    if (r.statusCode >= 300) throw Nube._traducir(r);
    // las descargas completas al sincronizar pesan: se decodifican aparte
    return r.body.trim().isEmpty ? null : jsonDecodeAparte(r.body);
  }

  /// Llama a una función de la base (`/rest/v1/rpc/<nombre>`).
  Future<dynamic> rpc(String nombre, [Map<String, dynamic> parametros = const {}]) =>
      pedir('POST', 'rpc/$nombre', cuerpo: parametros);

  /// Dirección de subida de un archivo del almacén.
  static String urlSubida(String bucket, String ruta) => '${Nube.url}/storage/v1/object/$bucket/$ruta';

  /// Cabeceras de una subida al almacén (se dejan visibles para probarlas).
  static Map<String, String> cabecerasSubida(String token, String tipo, bool reemplazar) => {
        'apikey': Nube.clavePublica,
        'Authorization': 'Bearer $token',
        'Content-Type': tipo,
        'x-upsert': reemplazar ? 'true' : 'false',
      };

  /// Sube un archivo al almacén ([bucket]/[ruta]). [alAvanzar] recibe 0..1.
  Future<void> subir(String bucket, String ruta, List<int> bytes, String tipo,
      {bool reemplazar = false, void Function(double)? alAvanzar}) async {
    final req = http.StreamedRequest('POST', Uri.parse(urlSubida(bucket, ruta)));
    req.headers.addAll(cabecerasSubida(await token(), tipo, reemplazar));
    req.contentLength = bytes.length;
    try {
      final envio = req.send();
      const trozo = 32 * 1024;
      for (var i = 0; i < bytes.length; i += trozo) {
        final fin = min(i + trozo, bytes.length);
        req.sink.add(bytes.sublist(i, fin));
        alAvanzar?.call(fin / bytes.length);
        await Future<void>.delayed(Duration.zero);
      }
      await req.sink.close();
      final r = await http.Response.fromStream(await envio.timeout(const Duration(minutes: 5)));
      if (r.statusCode >= 300) throw Nube._traducir(r);
      alAvanzar?.call(1);
    } on SocketException {
      throw const SinConexion();
    } on TimeoutException {
      throw const SinConexion();
    } on http.ClientException {
      throw const SinConexion();
    } on TlsException {
      // wifi de un hotel o aeropuerto que intercepta la conexión: es como no tener internet
      throw const SinConexion();
    } on HttpException {
      throw const SinConexion();
    }
  }

  /// Dirección temporal para oír/ver un archivo de un almacén PRIVADO (p. ej. las notas de voz de
  /// los grupos): el servidor comprueba con sus políticas que esta cuenta lo pueda leer.
  Future<String> urlFirmada(String bucket, String ruta, {int segundos = 3600}) async {
    final r = await Nube._peticion('POST', '/storage/v1/object/sign/$bucket/$ruta',
        token: await token(), cuerpo: {'expiresIn': segundos});
    if (r.statusCode >= 300) throw Nube._traducir(r);
    final d = jsonDecode(r.body);
    final firmada = d is Map ? '${d['signedURL'] ?? d['signedUrl'] ?? ''}' : '';
    if (firmada.isEmpty) throw const ErrorNube('No se pudo abrir el audio.');
    return firmada.startsWith('http') ? firmada : '${Nube.url}/storage/v1$firmada';
  }

  /// Borra archivos propios del almacén (no falla si no se puede: es limpieza).
  Future<void> borrarArchivos(String bucket, List<String> rutas) async {
    try {
      await Nube._peticion('DELETE', '/storage/v1/object/$bucket',
          token: await token(), cuerpo: {'prefixes': rutas});
    } catch (_) {}
  }

  Future<Map<String, dynamic>> perfil() async {
    final filas = await pedir('GET', 'perfiles?select=usuario,nombre&id=eq.$userId') as List;
    if (filas.isNotEmpty) return Map<String, dynamic>.from(filas.first as Map);
    return {'usuario': metadatos['usuario'] ?? '', 'nombre': metadatos['nombre'] ?? ''};
  }

  Future<void> cambiarContrasena(String nueva) async {
    final r = await Nube._peticion('PUT', '/auth/v1/user',
        token: await token(), cuerpo: {'password': nueva});
    if (r.statusCode >= 300) throw Nube._traducir(r);
  }

  Future<void> salir() async {
    try {
      // solo este equipo: sin «scope=local», Supabase cierra la cuenta en todos (la PC incluida)
      await Nube._peticion('POST', '/auth/v1/logout?scope=local', token: acceso);
    } catch (_) {}
  }
}

class ErrorNube implements Exception {
  const ErrorNube(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

class SinConexion extends ErrorNube {
  const SinConexion() : super('No hay conexión. Revisa tu internet y vuelve a probar.');
}
