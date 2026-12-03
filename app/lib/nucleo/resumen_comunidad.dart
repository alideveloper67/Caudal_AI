import 'package:shared_preferences/shared_preferences.dart';

import 'mixes.dart';
import 'nube.dart';
import 'resumen_anual.dart';

/// «El año de Caudal»: lo que más sonó entre todos y en qué puesto estás tú entre los oyentes
/// de un artista.
///
/// Solo si tú lo eliges («Sumar mi año»), se manda a la nube un resumen anónimo de tu año: tus
/// minutos, tus 50 artistas con sus minutos y tus 25 canciones más escuchadas. Nada de tu
/// historial ni de tus horas, y nunca archivos del teléfono. La nube
/// (supabase/resumen_comunidad.sql) solo devuelve totales de 20 personas o más.
///
/// Si la nube todavía no tiene estas funciones, o no hay red ni sesión, todo devuelve null y el
/// capítulo no sale: nunca un error en pantalla. Igual que escritorio/descargador/resumen_comunidad.py.

const maxArtistasComunidad = 50;
const maxCancionesComunidad = 25;

const textoPermisoComunidad =
    'Si sumas tu año, Caudal manda a la comunidad un resumen sin tu nombre: tus minutos del año, '
    'tus 50 artistas con sus minutos y tus 25 canciones más escuchadas. Nada de tu historial ni de '
    'tus horas. Nadie puede ver lo tuyo: solo se muestran totales de 20 personas o más. Puedes '
    'dejar de compartirlo cuando quieras.';

const _claveEleccion = 'resumen_comunidad.compartir';

/// Lo que la nube puede contestar con una llamada (para poder probarlo sin red).
typedef LlamadaNube = Future<dynamic> Function(String funcion, Map<String, dynamic> parametros);

/// Un artista o canción del top de todos.
class PuestoComunidad {
  const PuestoComunidad({required this.nombre, this.detalle = '', this.oyentes = 0});
  final String nombre;
  final String detalle;
  final int oyentes;
}

/// «Estás en el 5 % que más escuchó a …».
class PuestoPropio {
  const PuestoPropio({required this.artista, required this.top, this.oyentes = 0});
  final String artista;
  final int top;
  final int oyentes;

  String get frase => 'Estás en el $top % que más escuchó a $artista';
}

class ComunidadAnual {
  const ComunidadAnual({this.oyentes = 0, this.artistas = const [], this.canciones = const [], this.puestos = const []});
  final int oyentes;
  final List<PuestoComunidad> artistas;
  final List<PuestoComunidad> canciones;
  final List<PuestoPropio> puestos;

  ComunidadAnual conPuestos(List<PuestoPropio> p) =>
      ComunidadAnual(oyentes: oyentes, artistas: artistas, canciones: canciones, puestos: p);
}

/// true si dijo que sí, false si dijo que no, null si aún no se le preguntó.
Future<bool?> eligioCompartir() async {
  try {
    return (await SharedPreferences.getInstance()).getBool(_claveEleccion);
  } catch (_) {
    return null;
  }
}

Future<void> guardarEleccion(bool si) async {
  try {
    await (await SharedPreferences.getInstance()).setBool(_claveEleccion, si);
  } catch (_) {}
}

/// Lo que se manda (puro): nada que identifique a la persona ni archivos locales.
Map<String, dynamic> aporteDe(ResumenAnual r) {
  final artistas = [
    for (final a in r.artistasMinutos)
      if (a.nombre.trim().isNotEmpty && a.minutos >= 1)
        {'nombre': a.nombre.length > 120 ? a.nombre.substring(0, 120) : a.nombre, 'minutos': a.minutos}
  ].take(maxArtistasComunidad).toList();
  String corta(String s, int n) => s.length > n ? s.substring(0, n) : s;
  final canciones = <Map<String, dynamic>>[];
  for (var i = 0; i < r.topPistas.length; i++) {
    final p = r.topPistas[i];
    final clave = '${p['clave'] ?? ''}';
    // los archivos del teléfono nunca salen (su clave puede llevar la ruta)
    if (clave.isEmpty || clave.startsWith('local') || !clave.contains(':')) continue;
    final arts = artistasDe(p);
    final titulo = '${p['titulo'] ?? ''}'.trim();
    canciones.add({
      'clave': corta(clave, 120),
      'titulo': corta(titulo.isEmpty ? 'Sin título' : titulo, 200),
      'artista': corta(arts.isNotEmpty ? arts.first.nombre : '${p['artista'] ?? ''}', 200),
      'escuchas': i < r.topPistasVeces.length ? (r.topPistasVeces[i] < 1 ? 1 : r.topPistasVeces[i]) : 1,
    });
  }
  return {
    'p_anio': r.anio,
    'p_minutos': r.minutos,
    'p_artistas': artistas,
    'p_canciones': canciones.take(maxCancionesComunidad).toList(),
  };
}

int _entero(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

ComunidadAnual? _limpioTop(Object? d) {
  if (d is! Map || d['suficiente'] != true) return null;
  final artistas = [
    for (final a in (d['artistas'] is List ? d['artistas'] as List : const []))
      if (a is Map && '${a['nombre'] ?? ''}'.isNotEmpty) PuestoComunidad(nombre: '${a['nombre']}', oyentes: _entero(a['oyentes']))
  ];
  final canciones = [
    for (final c in (d['canciones'] is List ? d['canciones'] as List : const []))
      if (c is Map && '${c['titulo'] ?? ''}'.isNotEmpty)
        PuestoComunidad(nombre: '${c['titulo']}', detalle: '${c['artista'] ?? ''}', oyentes: _entero(c['oyentes']))
  ];
  if (artistas.isEmpty && canciones.isEmpty) return null;
  return ComunidadAnual(oyentes: _entero(d['oyentes']), artistas: artistas.take(5).toList(), canciones: canciones.take(5).toList());
}

List<PuestoPropio> _limpioPuestos(Object? d) {
  if (d is! List) return const [];
  return [
    for (final x in d)
      if (x is Map && '${x['artista'] ?? ''}'.isNotEmpty && x['top'] is num)
        PuestoPropio(artista: '${x['artista']}', top: (x['top'] as num).toInt(), oyentes: _entero(x['oyentes']))
  ].take(3).toList();
}

/// La llamada de verdad con la sesión de la cuenta (null sin sesión).
LlamadaNube? llamadaDeSesion(Sesion? sesion) {
  if (sesion == null || sesion.acceso.isEmpty) return null;
  return (f, p) => sesion.rpc(f, p);
}

/// El top de todos y, con [compartir], tu año sumado y tus puestos. null si no hay nada que
/// mostrar (sin sesión, sin red, la nube aún sin estas funciones o menos de 20 personas).
Future<ComunidadAnual?> leerComunidad(LlamadaNube? llamar, ResumenAnual r, {required bool compartir}) async {
  if (llamar == null || !r.suficiente) return null;
  ComunidadAnual? top;
  try {
    top = _limpioTop(await llamar('resumen_comunidad_top', {'p_anio': r.anio}));
  } catch (_) {
    return null;
  }
  if (top == null) return null;
  if (!compartir) return top;
  try {
    await llamar('resumen_comunidad_aportar', aporteDe(r));
    return top.conPuestos(_limpioPuestos(await llamar('resumen_comunidad_mis_puestos', {'p_anio': r.anio})));
  } catch (_) {
    return top;
  }
}

/// Deja de compartir: lo recuerda en el teléfono y borra tu aporte de la nube.
Future<bool> dejarDeCompartir(LlamadaNube? llamar, {int? anio}) async {
  await guardarEleccion(false);
  if (llamar == null) return false;
  try {
    return await llamar('resumen_comunidad_borrar', {'p_anio': anio}) == true;
  } catch (_) {
    return false;
  }
}
