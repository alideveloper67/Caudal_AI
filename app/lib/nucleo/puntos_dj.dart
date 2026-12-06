// Los puntos rápidos (pads) de DJ de cada canción, guardados y sincronizados con la PC.
//
// Formato compartido «puntos_dj» (el mismo en Caudal para PC, `escritorio/descargador`):
// * 8 pads por canción, cada uno en segundos de la canción (float) o null (vacío);
// * el mapa {clave_de_la_canción: [s0..s7]}, con la misma `clave` que usa la colección ('yt:…', …).
//
// Cómo viaja: con la tabla `guardados` que ya sincronizan las dos apps (como las listas inteligentes),
// UNA FILA POR CANCIÓN: tipo = 'puntos_dj', id = la clave de la canción, datos = {
//   "tipo": "puntos_dj", "id": "<clave>", "puntos": [s0..s7], "colores": [argb|null × 8] (opcional) }.
// Una fila por canción y no un mapa entero en una sola fila: si el teléfono y la PC tocan canciones
// distintas a la vez no se pisan (en la nube gana el último por fila). Una canción sin ningún pad se
// borra (`olvidar`). Sin sesión se queda en el teléfono y sube con la primera sincronización.
// Además, como en la PC (escritorio/descargador/puntos_dj.py), el mapa entero se guarda en el estado
// local «puntos_dj»; al leer manda la fila de `guardados` (lo último que llegó por la sincronización) y,
// si una canción solo está en el mapa local, se vuelve a anotar para que suba.
// En la nube hace falta que `guardados` acepte el tipo: supabase/puntos_dj.sql. La PC no conoce
// «colores»: si edita los pads de una canción, esa canción vuelve a los colores de siempre.
//
// Antes (hasta la 2.11) los Platos guardaban 4 puntos en el estado local 'platos_cues' (sin
// sincronizar); al abrir una canción que solo los tiene ahí se pasan a «puntos_dj».

import 'dart:async';

import 'coleccion.dart';
import 'platos.dart' show cuantosCues;

/// El tipo de la fila en `guardados`.
const tipoPuntosDj = 'puntos_dj';

/// Los pads de una canción: [puntos] (8, segundos o null) y [colores] (8, ARGB o null = el de siempre).
class PuntosCancion {
  PuntosCancion({List<double?>? puntos, List<int?>? colores})
      : puntos = _ocho<double>(puntos),
        colores = _ocho<int>(colores);

  final List<double?> puntos;
  final List<int?> colores;

  static List<T?> _ocho<T>(List<T?>? l) => [for (var i = 0; i < cuantosCues; i++) l != null && i < l.length ? l[i] : null];

  bool get vacio => puntos.every((p) => p == null);

  /// Los datos de la fila de `guardados` de la canción [clave].
  Json aGuardado(String clave) => {
        'tipo': tipoPuntosDj,
        'id': clave,
        'puntos': [for (final p in puntos) p == null ? null : double.parse(p.toStringAsFixed(4))],
        if (colores.any((c) => c != null)) 'colores': colores,
      };

  /// Lee los datos de una fila (tolerante: lo que no se entiende queda vacío).
  static PuntosCancion deGuardado(Object? d) {
    if (d is! Map) return PuntosCancion();
    double? s(Object? v) => v is num && v.isFinite && v >= 0 ? v.toDouble() : null;
    int? c(Object? v) => v is num ? v.toInt() & 0xFFFFFFFF : null;
    final p = d['puntos'], k = d['colores'];
    return PuntosCancion(
      puntos: p is List ? [for (final x in p) s(x)] : null,
      colores: k is List ? [for (final x in k) c(x)] : null,
    );
  }
}

/// Guarda y lee los «puntos_dj» en la colección (y con ella, en la nube).
class PuntosDj {
  PuntosDj(this.coleccion);
  final Coleccion coleccion;

  final Map<String, PuntosCancion> _datos = {};
  Map<String, Object?> _viejos = {};
  Map<String, Object?> _local = {};

  /// El estado local con el mapa entero (el mismo nombre que en la PC).
  static const claveLocal = 'puntos_dj';

  /// Canciones que se recuerdan en el mapa local.
  static const maximoLocal = 2000;

  /// El mapa del formato compartido: {clave: [s0..s7]}.
  Map<String, List<double?>> get mapa => {for (final e in _datos.entries) e.key: List.of(e.value.puntos)};

  /// Lee todo de la colección (lo sincronizado incluido) y los puntos viejos de 'platos_cues'.
  Future<void> cargar() async {
    try {
      final v = await coleccion.estado(claveLocal);
      if (v is Map) _local = Map<String, Object?>.from(v);
    } catch (_) {}
    try {
      final filas = await coleccion.guardados(tipoPuntosDj);
      _datos.clear();
      for (final f in filas) {
        final clave = '${f['id'] ?? ''}';
        if (clave.isNotEmpty) _datos[clave] = PuntosCancion.deGuardado(f);
      }
    } catch (_) {}
    // lo que solo está en el mapa local (sin sesión, o la nube aún no lo tiene) se vuelve a anotar
    for (final e in [..._local.entries]) {
      if (_datos.containsKey(e.key)) continue;
      final p = PuntosCancion.deGuardado({'puntos': e.value});
      if (p.vacio) continue;
      _datos[e.key] = p;
      unawaited(guardar(e.key, p).catchError((_) {}));
    }
    try {
      final v = await coleccion.estado('platos_cues');
      if (v is Map) _viejos = Map<String, Object?>.from(v);
    } catch (_) {}
  }

  /// Los pads de la canción [clave] (vacíos si no tiene); si solo tiene los 4 viejos, los pasa al
  /// formato nuevo (y los guarda para que viajen).
  PuntosCancion de(String clave) {
    final d = _datos[clave];
    if (d != null) return d;
    final v = _viejos[clave];
    if (v is Map && v['cues'] is List) {
      final l = [for (final x in v['cues'] as List) x is num ? x.toDouble() : null];
      final p = PuntosCancion(puntos: l);
      if (!p.vacio) {
        _datos[clave] = p;
        unawaited(guardar(clave, p).catchError((_) {}));
        return p;
      }
    }
    return PuntosCancion();
  }

  /// Guarda los pads de [clave] (sin ninguno, borra la fila).
  Future<void> guardar(String clave, PuntosCancion p) async {
    if (clave.isEmpty) return;
    _datos[clave] = p;
    _local.remove(clave);
    if (!p.vacio) _local[clave] = p.aGuardado(clave)['puntos']; // al final: el más reciente
    while (_local.length > maximoLocal) {
      _local.remove(_local.keys.first);
    }
    try {
      await coleccion.guardarEstado(claveLocal, _local);
    } catch (_) {}
    try {
      if (p.vacio) {
        if (coleccion.guardado(tipoPuntosDj, clave)) await coleccion.olvidar(tipoPuntosDj, clave);
      } else {
        await coleccion.guardar(p.aGuardado(clave));
      }
    } catch (_) {}
  }
}
