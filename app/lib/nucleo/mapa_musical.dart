import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:http/http.dart' as http;

import 'coleccion.dart' show Json;
import 'juegos_musicales.dart' show CancionJuego;
import 'lista_tu_dia.dart' show ClimaRed, LugarClima;
import 'nube.dart';

/// «Mapa musical» (supabase/mapa_musical.sql): lo más escuchado esta semana en tu ciudad y en tu país.
///
/// Solo suma quien lo activa («Sumar mis escuchas al mapa de mi ciudad», apagado por defecto). La ciudad
/// es la de «Tu día» (la que la persona escribió o la capital de su país), nunca el GPS: aquí se busca su
/// país con Open-Meteo y se mandan las coordenadas de la CIUDAD redondeadas a 0,1°. El servidor solo
/// enseña una ciudad con 5 personas o más y nunca dice quién escuchó qué.

int _n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
double _d(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String _t(Object? v) => v == null ? '' : '$v';
List _l(Object? v) => v is List ? v : const [];

/// Redondea una coordenada a 0,1° (unos 11 km): lo que sale del teléfono nunca es más fino que eso.
double redondearCoordenada(double v) => (v * 10).roundToDouble() / 10;

// ============================================================ modelos

/// Mi ciudad tal como se manda al servidor.
class LugarMapa {
  const LugarMapa({required this.nombre, required this.pais, this.paisNombre = '', required this.latitud,
      required this.longitud});
  final String nombre;

  /// Código de 2 letras (PE, MX...).
  final String pais;
  final String paisNombre;
  final double latitud, longitud;

  Map<String, Object?> aJson() => {
        'nombre': nombre,
        'pais': pais,
        'pais_nombre': paisNombre,
        'lat': redondearCoordenada(latitud),
        'lon': redondearCoordenada(longitud),
      };

  /// ¿Es (más o menos) la misma ciudad que la guardada en el servidor?
  bool mismaQue(CiudadGuardada? c) =>
      c != null &&
      c.pais == pais &&
      c.nombre.trim().toLowerCase() == nombre.trim().toLowerCase() &&
      (c.latitud - latitud).abs() <= 0.5 &&
      (c.longitud - longitud).abs() <= 0.5;
}

/// La ciudad que tengo guardada en el mapa.
class CiudadGuardada {
  const CiudadGuardada({required this.id, required this.nombre, required this.pais, this.paisNombre = '',
      this.latitud = 0, this.longitud = 0});
  final int id;
  final String nombre, pais, paisNombre;
  final double latitud, longitud;

  static CiudadGuardada? desde(Object? d) => d is Map && d['id'] != null
      ? CiudadGuardada(id: _n(d['id']), nombre: _t(d['nombre']), pais: _t(d['pais']), paisNombre: _t(d['pais_nombre']),
          latitud: _d(d['lat']), longitud: _d(d['lon']))
      : null;
}

/// ¿Sumo al mapa? (respuesta de mapa_mi_ciudad)
class EstadoMapa {
  const EstadoMapa({this.activo = false, this.ciudad});
  final bool activo;
  final CiudadGuardada? ciudad;

  static EstadoMapa desde(Object? d) => d is Map
      ? EstadoMapa(activo: d['activo'] == true, ciudad: CiudadGuardada.desde(d['ciudad']))
      : const EstadoMapa();
}

class ArtistaMapa {
  const ArtistaMapa({required this.nombre, this.cancion});
  final String nombre;

  /// Su canción más escuchada en ese lugar (para el botón de reproducir).
  final CancionJuego? cancion;

  static ArtistaMapa? desde(Object? d) =>
      d is Map && _t(d['nombre']).trim().isNotEmpty ? ArtistaMapa(nombre: _t(d['nombre']).trim(), cancion: CancionJuego.desde(d['cancion'])) : null;
}

/// Una ciudad en el mapa de un país (solo llegan las que tienen 5 personas o más).
class CiudadMapa {
  const CiudadMapa({required this.id, required this.nombre, required this.latitud, required this.longitud,
      required this.oyentes, this.cancion, this.artista, this.mia = false});
  final int id;
  final String nombre;
  final double latitud, longitud;

  /// Redondeado hacia abajo por el servidor (de 5 en 5).
  final int oyentes;
  final CancionJuego? cancion;
  final ArtistaMapa? artista;
  final bool mia;

  static CiudadMapa? desde(Object? d) => d is Map && d['id'] != null && _t(d['nombre']).isNotEmpty
      ? CiudadMapa(id: _n(d['id']), nombre: _t(d['nombre']), latitud: _d(d['lat']), longitud: _d(d['lon']),
          oyentes: _n(d['oyentes']), cancion: CancionJuego.desde(d['cancion']), artista: ArtistaMapa.desde(d['artista']),
          mia: d['mia'] == true)
      : null;
}

class PaisMapa {
  const PaisMapa({required this.pais, required this.nombre, required this.oyentes});
  final String pais, nombre;
  final int oyentes;

  static PaisMapa? desde(Object? d) => d is Map && RegExp(r'^[A-Z]{2}$').hasMatch(_t(d['pais']))
      ? PaisMapa(pais: _t(d['pais']), nombre: _t(d['nombre']).isEmpty ? _t(d['pais']) : _t(d['nombre']), oyentes: _n(d['oyentes']))
      : null;
}

/// Mi ciudad en la vista de un país (aunque todavía no se enseñe a los demás).
class MiCiudadMapa {
  const MiCiudadMapa({required this.id, required this.nombre, required this.pais, required this.visible});
  final int id;
  final String nombre, pais;
  final bool visible;

  static MiCiudadMapa? desde(Object? d) => d is Map && d['id'] != null
      ? MiCiudadMapa(id: _n(d['id']), nombre: _t(d['nombre']), pais: _t(d['pais']), visible: d['visible'] == true)
      : null;
}

/// Lo que devuelve mapa_ciudades: el país con su top, sus ciudades y los países que hay.
class VistaPais {
  const VistaPais({this.pais, this.paisNombre = '', this.oyentes = 0, this.canciones = const [], this.artistas = const [],
      this.ciudades = const [], this.paises = const [], this.miCiudad});
  final String? pais;
  final String paisNombre;
  final int oyentes;
  final List<CancionJuego> canciones;
  final List<ArtistaMapa> artistas;
  final List<CiudadMapa> ciudades;
  final List<PaisMapa> paises;
  final MiCiudadMapa? miCiudad;

  bool get vacio => ciudades.isEmpty && canciones.isEmpty;

  static VistaPais desde(Object? d) {
    if (d is! Map) return const VistaPais();
    return VistaPais(
      pais: _t(d['pais']).isEmpty ? null : _t(d['pais']),
      paisNombre: _t(d['pais_nombre']),
      oyentes: _n(d['oyentes']),
      canciones: [for (final c in _l(d['canciones'])) ?CancionJuego.desde(c)],
      artistas: [for (final a in _l(d['artistas'])) ?ArtistaMapa.desde(a)],
      ciudades: [for (final c in _l(d['ciudades'])) ?CiudadMapa.desde(c)],
      paises: [for (final p in _l(d['paises'])) ?PaisMapa.desde(p)],
      miCiudad: MiCiudadMapa.desde(d['mi_ciudad']),
    );
  }
}

/// El top de una ciudad (mapa_ciudad). [visible] false: todavía no llega a 5 personas.
class DetalleCiudad {
  const DetalleCiudad({required this.id, this.nombre = '', this.paisNombre = '', this.visible = false, this.mia = false,
      this.oyentes = 0, this.canciones = const [], this.artistas = const []});
  final int id;
  final String nombre, paisNombre;
  final bool visible, mia;
  final int oyentes;
  final List<CancionJuego> canciones;
  final List<ArtistaMapa> artistas;

  static DetalleCiudad? desde(Object? d) => d is Map && d['id'] != null
      ? DetalleCiudad(
          id: _n(d['id']),
          nombre: _t(d['nombre']),
          paisNombre: _t(d['pais_nombre']),
          visible: d['visible'] == true,
          mia: d['mia'] == true,
          oyentes: _n(d['oyentes']),
          canciones: [for (final c in _l(d['canciones'])) ?CancionJuego.desde(c)],
          artistas: [for (final a in _l(d['artistas'])) ?ArtistaMapa.desde(a)],
        )
      : null;
}

/// «5 o más oyentes», «15 o más oyentes»: el servidor redondea hacia abajo, así que la cifra es un piso.
String textoOyentes(int n) => n < 5 ? 'Menos de 5 oyentes' : '$n o más oyentes';

// ============================================================ dibujo del mapa

/// Pone cada ciudad (latitud y longitud) dentro de [lienzo] con una proyección equirectangular corregida
/// por la latitud media (así el país no sale estirado), centrada y con [margen] alrededor.
/// Con una sola ciudad (o todas en el mismo punto) queda en el centro.
List<Offset> proyectarCiudades(List<({double lat, double lon})> puntos, Size lienzo, {double margen = 36}) {
  if (puntos.isEmpty) return const [];
  final latMedia = puntos.map((p) => p.lat).reduce((a, b) => a + b) / puntos.length;
  final k = math.cos(latMedia * math.pi / 180).abs().clamp(0.2, 1.0);
  final xs = [for (final p in puntos) p.lon * k];
  final ys = [for (final p in puntos) -p.lat];
  var caja = Rect.fromLTRB(xs.reduce(math.min), ys.reduce(math.min), xs.reduce(math.max), ys.reduce(math.max));
  // nunca menos de ~2° de lado: dos ciudades vecinas no se van a las esquinas
  const minimo = 2.0;
  if (caja.width < minimo || caja.height < minimo) {
    caja = Rect.fromCenter(center: caja.center, width: math.max(caja.width, minimo), height: math.max(caja.height, minimo));
  }
  final ancho = math.max(1.0, lienzo.width - 2 * margen);
  final alto = math.max(1.0, lienzo.height - 2 * margen);
  final escala = math.min(ancho / caja.width, alto / caja.height);
  final dx = margen + (ancho - caja.width * escala) / 2;
  final dy = margen + (alto - caja.height * escala) / 2;
  return [
    for (var i = 0; i < puntos.length; i++) Offset(dx + (xs[i] - caja.left) * escala, dy + (ys[i] - caja.top) * escala)
  ];
}

/// Radio de la burbuja de una ciudad según sus oyentes (raíz: el área crece con la gente).
double radioBurbuja(int oyentes, int maximo, {double minimo = 7, double tope = 26}) {
  if (maximo <= 0) return minimo;
  return minimo + (tope - minimo) * math.sqrt(oyentes.clamp(0, maximo) / maximo);
}

/// Cada cuánto late la burbuja: más gente, más rápido (de 2,6 s a 1,2 s).
Duration latidoDe(int oyentes, int maximo) {
  final f = maximo <= 0 ? 0.0 : (oyentes / maximo).clamp(0.0, 1.0);
  return Duration(milliseconds: (2600 - 1400 * f).round());
}

// ============================================================ ubicar mi ciudad

/// Busca el país de la ciudad de «Tu día» con la geocodificación de Open-Meteo (la misma de la lista
/// según tu día). Toma el resultado más cercano a sus coordenadas. Null si no se pudo.
class UbicarCiudad {
  UbicarCiudad._();

  static Future<LugarMapa?> desde(LugarClima l) async {
    final n = l.nombre.trim();
    if (n.length < 2) return null;
    try {
      final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search',
          {'name': n, 'count': '10', 'language': 'es', 'format': 'json'});
      final cuerpo = await ClimaRed.pedir(uri);
      if (cuerpo == null) return null;
      return elegir(jsonDecode(cuerpo), l);
    } catch (_) {
      return null;
    }
  }

  /// De la respuesta de Open-Meteo, el resultado con país más cercano a [l] (a menos de 0,6°).
  static LugarMapa? elegir(Object? j, LugarClima l) {
    final res = j is Map && j['results'] is List ? j['results'] as List : const [];
    LugarMapa? mejor;
    var distancia = double.infinity;
    for (final r in res) {
      if (r is! Map || r['latitude'] is! num || r['longitude'] is! num) continue;
      final pais = _t(r['country_code']).toUpperCase();
      if (!RegExp(r'^[A-Z]{2}$').hasMatch(pais)) continue;
      final lat = (r['latitude'] as num).toDouble(), lon = (r['longitude'] as num).toDouble();
      final dist = (lat - l.latitud).abs() + (lon - l.longitud).abs();
      if (dist > 1.2 || dist >= distancia) continue;
      distancia = dist;
      mejor = LugarMapa(
        nombre: l.nombre.trim(),
        pais: pais,
        paisNombre: _t(r['country']),
        // las de la ciudad, no las de la persona
        latitud: redondearCoordenada(lat),
        longitud: redondearCoordenada(lon),
      );
    }
    return mejor;
  }
}

// ============================================================ servidor

class ErrorMapa implements Exception {
  const ErrorMapa(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

/// Frases para la pantalla (sin jerga): la del servidor si la puso él, o una según el fallo.
String mensajeErrorMapa(int estado, String cuerpo) {
  Object? d;
  try {
    d = jsonDecode(cuerpo);
  } catch (_) {}
  final m = d is Map ? '${d['message'] ?? ''}' : '';
  final codigo = d is Map ? '${d['code'] ?? ''}' : '';
  if (codigo == 'P0001' && m.isNotEmpty) return m;
  if (codigo == 'PGRST202' || m.toLowerCase().contains('could not find the function')) {
    return 'El mapa musical todavía no está activo en Caudal. Pronto estará listo.';
  }
  if (estado == 401 || codigo == '42501') return 'Entra con tu cuenta para ver el mapa musical.';
  if (estado >= 500 || estado == 0) return 'No pudimos hablar con Caudal. Revisa tu internet y vuelve a probar.';
  return 'Algo falló. Vuelve a intentarlo.';
}

typedef LlamadaMapa = Future<dynamic> Function(String nombre, Map<String, dynamic> parametros);

LlamadaMapa llamadaMapa(Sesion sesion, {http.Client? cliente}) => (nombre, parametros) async {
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
        if (r.statusCode >= 400) throw ErrorMapa(mensajeErrorMapa(r.statusCode, cuerpo));
        return cuerpo.trim().isEmpty ? null : jsonDecode(cuerpo);
      } on ErrorMapa {
        rethrow;
      } catch (_) {
        throw ErrorMapa(mensajeErrorMapa(0, ''));
      } finally {
        if (cliente == null) c.close();
      }
    };

class MapaApi {
  MapaApi(this._llamar);
  factory MapaApi.de(Sesion sesion) => MapaApi(llamadaMapa(sesion));

  final LlamadaMapa _llamar;

  Future<EstadoMapa> estado() async => EstadoMapa.desde(await _llamar('mapa_mi_ciudad', const {}));

  /// «Sumar mis escuchas al mapa de mi ciudad» (o cambiar de ciudad).
  Future<EstadoMapa> sumar(LugarMapa l) async =>
      EstadoMapa.desde(await _llamar('mapa_mi_ciudad', {'p_ciudad': l.aJson(), 'p_quitar': false}));

  /// Deja de sumar: borra la ciudad del servidor.
  Future<EstadoMapa> quitar() async =>
      EstadoMapa.desde(await _llamar('mapa_mi_ciudad', {'p_ciudad': null, 'p_quitar': true}));

  Future<VistaPais> pais([String? pais]) async => VistaPais.desde(await _llamar('mapa_ciudades', {'p_pais': pais}));

  Future<DetalleCiudad?> ciudad(int id) async => DetalleCiudad.desde(await _llamar('mapa_ciudad', {'p_ciudad_id': id}));
}

/// Las canciones como pistas de Caudal, para el reproductor.
List<Json> pistasDe(List<CancionJuego> canciones) => [for (final c in canciones) c.comoPista()];
