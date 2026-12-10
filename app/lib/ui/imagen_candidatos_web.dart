// De dónde sacar una imagen en la versión web, en orden (sin nada del navegador,
// para poder probarlo): imagen_red_web.dart las va probando hasta que una sale.
//
// Por qué hace falta (medido con Chromium, diciembre 2026):
// * Los nodos de Audius que guardan las carátulas se caen o sirven un
//   certificado que no es suyo (v.monophonic.digital, cn0.mainnet.audiusindex.org):
//   la misma carátula está en sus espejos.
// * Las fotos de Google (yt3.googleusercontent.com, lh3..., yt3.ggpht.com)
//   contestan 429 «demasiadas peticiones» según la conexión y la web que las
//   pide; la misma foto pedida desde /api/imagen (sin esa web delante) sale.
// * El motor de dibujo de Flutter web (CanvasKit) baja las imágenes con fetch: una
//   web que no manda CORS o una dirección http:// (contenido mixto) no se ve.
//   /api/imagen la sirve desde el mismo sitio.
// * Las miniaturas grandes de YouTube (maxresdefault) no existen en todos los
//   videos: hqdefault sí.

/// Las alternativas conocidas de una imagen (p. ej. los espejos de Audius de esa
/// carátula), que se apuntan al recibir la canción.
class AlternativasImagen {
  AlternativasImagen._();

  static final Map<String, List<String>> _de = {};

  static void apuntar(String url, Iterable<String> otras) {
    final l = [for (final o in otras) if (o.isNotEmpty && o != url) o];
    if (l.isEmpty) return;
    if (_de.length > 2000) _de.clear();
    _de[url] = l;
  }

  static List<String> de(String url) => _de[url] ?? const [];
}

/// Espejos de Audius de reserva (los de la respuesta de la API van primero).
const espejosAudius = [
  'https://audius-content-13.figment.io',
  'https://val015.open-audio-validator.com',
  'https://val010.open-audio-validator.com',
];

final _contenidoAudius = RegExp(r'^/content/[A-Za-z0-9]+/(150x150|480x480|1000x1000)\.jpg$');
final _miniaturaYoutube = RegExp(r'^/(vi|vi_webp)/([\w-]{11})/([a-z0-9_]+)\.(jpg|webp)$');

/// Las direcciones de los espejos de Audius para una carátula de un nodo de Audius.
List<String> espejosDe(String url, {List<String> espejos = espejosAudius}) {
  final u = Uri.tryParse(url);
  if (u == null || !_contenidoAudius.hasMatch(u.path)) return const [];
  return [
    for (final e in espejos)
      if (Uri.tryParse(e)?.host != u.host) '$e${u.path}',
  ];
}

/// Otras miniaturas del mismo video de YouTube (de la más parecida a la que siempre existe).
List<String> miniaturasYoutube(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.host.endsWith('ytimg.com')) return const [];
  final m = _miniaturaYoutube.firstMatch(u.path);
  if (m == null) return const [];
  final id = m.group(2)!;
  final nombre = m.group(3)!;
  final base = 'https://i.ytimg.com/vi/$id';
  return [
    if (m.group(1) == 'vi_webp') '$base/$nombre.jpg',
    if (nombre != 'hqdefault') '$base/hqdefault.jpg',
    if (nombre != 'mqdefault') '$base/mqdefault.jpg',
  ];
}

/// La imagen pedida desde el propio sitio (netlify/functions/imagen.mjs).
String porServidor(String url) => '/api/imagen?u=${Uri.encodeQueryComponent(url)}';

/// ¿Se puede pedir por /api/imagen? (solo https a nombres, sin IPs ni el propio sitio)
bool sirvePorServidor(String url) {
  final u = Uri.tryParse(url);
  if (u == null || (u.scheme != 'https' && u.scheme != 'http') || u.host.isEmpty) return false;
  if (RegExp(r'^[\d.]+$').hasMatch(u.host) || u.host.contains(':') || u.host == 'localhost') return false;
  return true;
}

/// Todas las direcciones a probar para [url], en orden y sin repetir.
///
/// [hostDificil]: el sitio de esa imagen ya falló antes (429, CORS, certificado):
/// se va directo por el servidor y se ahorra la espera.
List<String> candidatosImagen(String url, {bool hostDificil = false}) {
  if (!url.startsWith('http')) return [url];
  // en una página https el navegador no baja nada por http://
  final segura = url.startsWith('http://') ? 'https://${url.substring(7)}' : url;
  final alternativas = [
    ...AlternativasImagen.de(url),
    ...miniaturasYoutube(segura),
    ...espejosDe(segura),
  ];
  final servidor = sirvePorServidor(segura) ? porServidor(segura) : null;
  final orden = <String>[
    if (hostDificil && servidor != null) servidor,
    segura,
    if (!hostDificil && servidor != null) servidor,
    for (final a in alternativas) a,
    for (final a in alternativas)
      if (sirvePorServidor(a)) porServidor(a),
  ];
  final vistos = <String>{};
  return [for (final o in orden) if (vistos.add(o)) o];
}

/// El sitio de una dirección (para recordar los que fallan).
String hostDe(String url) => Uri.tryParse(url)?.host ?? '';
