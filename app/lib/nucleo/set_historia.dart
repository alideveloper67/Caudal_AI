// Del set grabado a una historia musical.
//
// Una historia de Caudal (`historias.dart`) no lleva audio: guarda una canción del buscador (su
// `video_id`) y el segundo donde empieza su fragmento de 15 s, y cada teléfono la toca en vivo desde
// YouTube Music. Un set es una mezcla propia que solo existe en este teléfono, así que no cabe tal cual:
// subir el audio obligaría a guardar archivos en el servidor (y a repartir mezclas de canciones con
// derechos de autor), cosa que las historias no hacen a propósito.
//
// La decisión: de los 15 s del set que elige el usuario se toma LA CANCIÓN QUE MÁS SE OYE en ese tramo
// (la que suena con volumen más tiempo) y el punto de esa canción donde empieza a oírse dentro del
// tramo. La historia toca ese fragmento de la canción original (sin los efectos ni la otra canción) y
// lleva un texto que dice que viene del set. Si la canción que más se oye es un archivo del teléfono
// (sin `video_id`), se ofrece la siguiente que sí esté en el buscador; si no hay ninguna, se explica.

import 'dart:math';

import 'historias.dart' show PaletaHistorias;
import 'set_grabado.dart';

/// Una canción candidata para la historia: [pista], el segundo de la canción donde empieza
/// ([inicio], entero como en las historias) y cuántos segundos del tramo se oye ([seOye]).
class CandidataHistoria {
  const CandidataHistoria({required this.pista, required this.inicio, required this.seOye, required this.plato});
  final PistaSet pista;
  final int inicio;
  final double seOye;
  final String plato;

  /// ¿Suena en otros teléfonos? (hace falta que sea del buscador).
  bool get enLinea => '${pista.pista['video_id'] ?? ''}'.isNotEmpty;

  /// La pista lista para el creador de historias (con su duración, para limitar el inicio).
  Map<String, dynamic> get pistaHistoria => {
        'tipo': 'pista',
        'clave': pista.clave.isNotEmpty ? pista.clave : 'yt:${pista.pista['video_id']}',
        'video_id': pista.pista['video_id'],
        'titulo': pista.titulo,
        'artista': pista.artista,
        'miniatura': pista.pista['miniatura'] ?? '',
        if (pista.duracion > 0) 'duracion': pista.duracion,
      };
}

/// El largo del tramo que se elige (el de las historias).
double get largoHistoria => PaletaHistorias.largo.inMilliseconds / 1000;

/// Desde dónde proponer el tramo: 3 s antes de que entre la segunda canción (el momento de la mezcla),
/// o 0 si solo hubo una. Siempre dentro del set.
double tramoSugerido(SetGrabado s) {
  final caps = capitulosDe(s);
  final maximo = max(0.0, s.duracion - largoHistoria);
  if (caps.length < 2) return 0;
  return (caps[1].inicio - 3).clamp(0.0, maximo);
}

/// Las canciones que se oyen en el tramo [desde]…[desde]+15 s del set, de la que más se oye a la que
/// menos. Se mira cada 0,1 s qué plato suena con volumen (≥ [umbralCapitulo]).
List<CandidataHistoria> candidatasHistoria(SetGrabado s, double desde) {
  final hasta = desde + largoHistoria;
  final cuentas = <int, ({double seOye, double primero, String plato})>{};
  for (final plato in const ['a', 'b']) {
    final tramos = tramosDe(s, plato);
    final vols = volumenesDe(s, plato);
    double g(double t) {
      var x = 0.0;
      for (final (tv, gv) in vols) {
        if (tv > t + 1e-9) break;
        x = gv;
      }
      return x;
    }

    for (final tr in tramos) {
      final a = max(desde, tr.desde), b = min(hasta, tr.hasta);
      if (b <= a) continue;
      for (var t = a; t < b; t += 0.1) {
        if (g(t) < umbralCapitulo) continue;
        final paso = min(0.1, b - t);
        final pos = tr.pos + (t - tr.desde) * tr.v;
        final c = cuentas[tr.pista];
        cuentas[tr.pista] = c == null
            ? (seOye: paso, primero: pos, plato: plato)
            : (seOye: c.seOye + paso, primero: c.primero, plato: c.plato);
      }
    }
  }
  final salida = <CandidataHistoria>[];
  for (final e in cuentas.entries) {
    final p = s.pista(e.key);
    if (p == null) continue;
    final tope = p.duracion > 0
        ? max(0, (p.duracion - largoHistoria).floor()).clamp(0, PaletaHistorias.maxInicio)
        : PaletaHistorias.maxInicio;
    salida.add(CandidataHistoria(
      pista: p,
      inicio: e.value.primero.floor().clamp(0, tope),
      seOye: e.value.seOye,
      plato: e.value.plato,
    ));
  }
  salida.sort((x, y) => y.seOye.compareTo(x.seOye));
  return salida;
}

/// La que se usa: la que más se oye de las que están en el buscador (null si ninguna).
CandidataHistoria? elegidaHistoria(List<CandidataHistoria> c) {
  for (final x in c) {
    if (x.enLinea) return x;
  }
  return null;
}

/// El texto que lleva la historia (se puede cambiar en el creador).
const textoHistoriaSet = 'De mi set en los Platos 🎧';
