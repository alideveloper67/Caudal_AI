import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'catalogo.dart';
import 'coleccion.dart' show Json;
import 'nube.dart';
import 'set_grabado.dart';
import 'social.dart' show Subida;

/// «Reto de DJ» semanal: 5 canciones obligatorias, la gente sube su set grabado en los Platos (a la
/// Comunidad, como siempre) y lo inscribe; los demás votan (hasta 3) y al final hay ranking e insignias.
///
/// Envuelve las funciones de supabase/retos_dj.sql (las semanas se crean solas en la base).
/// Igual que escritorio/descargador/reto_dj.py.

int _n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
String _t(Object? v) => v == null ? '' : '$v';

class CancionReto {
  const CancionReto({required this.videoId, this.titulo = '', this.artista = '', this.miniatura = '', this.duracion = 0});
  final String videoId, titulo, artista, miniatura;
  final int duracion;

  static CancionReto? desde(Object? d) {
    if (d is! Map) return null;
    final vid = _t(d['video_id']);
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(vid)) return null;
    return CancionReto(videoId: vid, titulo: _t(d['titulo']).isEmpty ? 'Sin título' : _t(d['titulo']),
        artista: _t(d['artista']), miniatura: _t(d['miniatura']), duracion: _n(d['duracion']));
  }

  Json comoPista() => Catalogo.nuevaPista(videoId,
      titulo: titulo, artistas: artista.isEmpty ? const [] : [{'nombre': artista, 'id': ''}],
      duracion: duracion, miniatura: miniatura);
}

class AutorReto {
  const AutorReto({this.usuario = '', this.nombre = '', this.fotoUrl, this.anonimo = false});
  final String usuario, nombre;
  final String? fotoUrl;
  final bool anonimo;

  /// «@usuario» o «Un DJ de la comunidad».
  String get visible => anonimo || usuario.isEmpty ? (nombre.isEmpty ? 'Un DJ de la comunidad' : nombre) : '@$usuario';

  static AutorReto desde(Object? d) => d is Map
      ? AutorReto(usuario: _t(d['usuario']), nombre: _t(d['nombre']),
          fotoUrl: d['foto_url'] is String ? d['foto_url'] as String : null, anonimo: d['anonimo'] == true)
      : const AutorReto(anonimo: true);
}

class SetReto {
  const SetReto({required this.id, this.titulo = '', this.votos = 0, this.puesto, this.mio = false,
      this.vote = false, this.autor = const AutorReto(anonimo: true), this.subida});
  final int id;
  final String titulo;
  final int votos;
  final int? puesto;
  final bool mio, vote;
  final AutorReto autor;
  final Subida? subida;

  bool get enRevision => subida != null && !subida!.publicada;

  static SetReto? desde(Object? d) {
    if (d is! Map || d['id'] == null) return null;
    final s = d['subida'];
    return SetReto(
      id: _n(d['id']), titulo: _t(d['titulo']).isEmpty ? 'Set sin título' : _t(d['titulo']),
      votos: _n(d['votos']), puesto: d['puesto'] == null ? null : _n(d['puesto']),
      mio: d['mio'] == true, vote: d['vote'] == true, autor: AutorReto.desde(d['autor']),
      subida: s is Map ? Subida.desde(s) : null,
    );
  }
}

class InsigniaReto {
  const InsigniaReto({required this.puesto, this.votos = 0, this.titulo = '', this.autor = const AutorReto(anonimo: true)});
  final int puesto, votos;
  final String titulo;
  final AutorReto autor;

  static InsigniaReto? desde(Object? d) => d is Map && _n(d['puesto']) > 0
      ? InsigniaReto(puesto: _n(d['puesto']), votos: _n(d['votos']), titulo: _t(d['titulo']), autor: AutorReto.desde(d['autor']))
      : null;
}

/// Nombre de cada puesto (la insignia).
String nombreInsignia(int puesto) => switch (puesto) { 1 => 'Oro', 2 => 'Plata', 3 => 'Bronce', _ => '' };

class SemanaReto {
  const SemanaReto({required this.semana, this.existe = false, this.abierto = false, this.cerrado = false,
      this.inicio = 0, this.fin = 0, this.ahora = 0, this.canciones = const [], this.votosMax = 3,
      this.misVotos = 0, this.participantes = 0, this.miSet, this.sets = const [], this.insignias = const [], this.ocultos = const []});
  final String semana; // aaaa-mm-dd del lunes
  final bool existe, abierto, cerrado;
  final int inicio, fin, ahora; // ms
  final List<CancionReto> canciones;
  final int votosMax, misVotos, participantes;
  final SetReto? miSet;
  final List<SetReto> sets; // ranking
  final List<InsigniaReto> insignias;

  /// Solo para quien modera retos (módulo «retos»): los sets ocultos de la semana, para devolverlos.
  final List<SetReto> ocultos;

  int get votosLibres => (votosMax - misVotos).clamp(0, votosMax);
  Set<String> get videoIds => {for (final c in canciones) c.videoId};

  /// «Quedan 3 días», «Quedan 5 horas», «Terminó».
  String get textoTiempo {
    if (!abierto || fin <= ahora) return 'Terminó';
    final h = ((fin - ahora) / 3600000).floor();
    if (h >= 48) return 'Quedan ${h ~/ 24} días';
    if (h >= 1) return h == 1 ? 'Queda 1 hora' : 'Quedan $h horas';
    return 'Queda menos de una hora';
  }

  static SemanaReto? desde(Object? d) {
    if (d is! Map) return null;
    return SemanaReto(
      semana: _t(d['semana']), existe: d['existe'] == true, abierto: d['abierto'] == true, cerrado: d['cerrado'] == true,
      inicio: _n(d['desde']), fin: _n(d['hasta']), ahora: _n(d['ahora']),
      canciones: [for (final c in (d['canciones'] is List ? d['canciones'] as List : const [])) ?CancionReto.desde(c)],
      votosMax: d['votos_max'] == null ? 3 : _n(d['votos_max']), misVotos: _n(d['mis_votos']),
      participantes: _n(d['participantes']), miSet: SetReto.desde(d['mi_set']),
      sets: [for (final s in (d['sets'] is List ? d['sets'] as List : const [])) ?SetReto.desde(s)],
      insignias: [for (final i in (d['insignias'] is List ? d['insignias'] as List : const [])) ?InsigniaReto.desde(i)],
      ocultos: [for (final s in (d['ocultos'] is List ? d['ocultos'] as List : const [])) ?SetReto.desde(s)],
    );
  }
}

/// Una semana de la lista de semanas, con su ganador.
class ResumenSemanaReto {
  const ResumenSemanaReto({required this.semana, this.abierto = false, this.participantes = 0, this.ganador});
  final String semana;
  final bool abierto;
  final int participantes;
  final InsigniaReto? ganador;

  static ResumenSemanaReto? desde(Object? d) => d is Map
      ? ResumenSemanaReto(semana: _t(d['semana']), abierto: d['abierto'] == true, participantes: _n(d['participantes']),
          ganador: d['ganador'] is Map ? InsigniaReto.desde({...(d['ganador'] as Map), 'puesto': 1}) : null)
      : null;
}

/// ¿Qué canciones del reto están en un set grabado? (por su video_id)
Set<String> cancionesDelRetoEnSet(SetGrabado set, Set<String> delReto) => {
      for (final p in set.pistas)
        if (delReto.contains('${p.pista['video_id'] ?? ''}')) '${p.pista['video_id']}'
        else if (p.clave.startsWith('yt:') && delReto.contains(p.clave.substring(3))) p.clave.substring(3),
    };

/// Los sets grabados que guarda la app en Documentos/Platos (`*.set_grabado.json`), del más nuevo al más viejo.
Future<List<(String, SetGrabado)>> setsGrabadosEn(Directory carpeta) async {
  final salida = <(String, SetGrabado, DateTime)>[];
  if (!await carpeta.exists()) return const [];
  await for (final f in carpeta.list()) {
    if (f is! File || !f.path.endsWith('.set_grabado.json')) continue;
    try {
      final s = SetGrabado.deJson(jsonDecode(await f.readAsString()));
      if (s != null) salida.add((f.path, s, s.creado));
    } catch (_) {}
  }
  salida.sort((a, b) => b.$3.compareTo(a.$3));
  return [for (final x in salida) (x.$1, x.$2)];
}

/// Error del reto con una frase para la persona.
class ErrorReto implements Exception {
  const ErrorReto(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

/// La frase de una respuesta de error de la base: las de retos_dj.sql tal cual.
String mensajeErrorRetoHttp(int estado, String cuerpo) {
  Object? d;
  try {
    d = jsonDecode(cuerpo);
  } catch (_) {}
  final m = d is Map ? '${d['message'] ?? ''}' : '';
  final codigo = d is Map ? '${d['code'] ?? ''}' : '';
  if (codigo == 'P0001' && m.isNotEmpty) return m;
  if (codigo == 'PGRST202' || m.toLowerCase().contains('could not find the function')) {
    return 'El reto de DJ todavía no está activo en el servidor de Caudal.';
  }
  if (estado == 401 || codigo == '42501') return 'Entra con tu cuenta para usar el reto de DJ.';
  if (estado == 429) return 'Demasiados intentos seguidos. Espera un momento.';
  if (estado >= 500 || estado == 0) return 'No pudimos hablar con Caudal. Revisa tu internet y vuelve a probar.';
  return 'Algo falló. Vuelve a intentarlo.';
}

/// POST `/rest/v1/rpc/<nombre>` con la sesión de la cuenta (conserva las frases de la base).
Future<dynamic> Function(String, Map<String, dynamic>) llamadaReto(Sesion sesion, {http.Client? cliente}) =>
    (nombre, parametros) async {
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
            .timeout(const Duration(seconds: 20));
        final cuerpo = utf8.decode(r.bodyBytes);
        if (r.statusCode >= 400) throw ErrorReto(mensajeErrorRetoHttp(r.statusCode, cuerpo));
        return cuerpo.trim().isEmpty ? null : jsonDecode(cuerpo);
      } on ErrorReto {
        rethrow;
      } catch (_) {
        throw ErrorReto(mensajeErrorRetoHttp(0, ''));
      } finally {
        if (cliente == null) c.close();
      }
    };

class RetoDjApi {
  RetoDjApi(this._llamar);
  factory RetoDjApi.de(Sesion sesion) => RetoDjApi(llamadaReto(sesion));

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  Future<SemanaReto?> actual() async => SemanaReto.desde(await _llamar('reto_dj_actual', const {}));
  Future<SemanaReto?> semana(String lunes) async => SemanaReto.desde(await _llamar('reto_dj_semana', {'p_semana': lunes}));

  Future<List<ResumenSemanaReto>> semanas({int cuantas = 8}) async {
    final r = await _llamar('reto_dj_semanas', {'p_cuantas': cuantas});
    return [for (final x in (r is List ? r : const [])) ?ResumenSemanaReto.desde(x)];
  }

  /// Mis canciones subidas esta semana (las que pueden ser el set).
  Future<List<Subida>> misSets() async {
    final r = await _llamar('reto_dj_mis_sets', const {});
    return [for (final x in (r is List ? r : const [])) if (x is Map) Subida.desde(x)];
  }

  Future<SemanaReto?> participar(String subidaId, Iterable<String> temas, {String titulo = ''}) async =>
      SemanaReto.desde(await _llamar('reto_dj_participar',
          {'p_subida': subidaId, 'p_temas': temas.toList(), 'p_titulo': titulo.trim().isEmpty ? null : titulo.trim()}));

  Future<SemanaReto?> retirar() async => SemanaReto.desde(await _llamar('reto_dj_retirar', const {}));

  Future<SemanaReto?> votar(int setId, bool voto) async =>
      SemanaReto.desde(await _llamar('reto_dj_votar', {'p_set': setId, 'p_voto': voto}));

  /// Moderación (módulo «retos»): saca un set del reto ([oculto] true) o lo devuelve (false).
  /// Devuelve la semana del set como queda (un set oculto ya no sale en su lista).
  Future<SemanaReto?> ocultarSet(int setId, {bool oculto = true}) async =>
      SemanaReto.desde(await _llamar('reto_dj_ocultar', {'p_set': setId, 'p_oculto': oculto}));

  /// Las insignias de alguien: [(semana, puesto)] (null si no se pueden ver).
  Future<List<(String, int)>?> insigniasDe(String usuario) async {
    final r = await _llamar('reto_dj_insignias_de', {'p_usuario': usuario});
    if (r is! List) return null;
    return [for (final x in r) if (x is Map) (_t(x['semana']), _n(x['puesto']))];
  }
}

/// El texto para la persona cuando una función del reto falla.
String mensajeErrorReto(Object e) {
  if (e is ErrorReto) return e.mensaje;
  if (e is ErrorNube) return e.mensaje;
  return 'Algo falló. Vuelve a intentarlo.';
}
