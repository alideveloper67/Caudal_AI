/// «Canciones para ti» en Inicio: lo que más escuchas estos días mezclado con canciones nuevas de
/// «Descubre para ti», sin lo que saltas y sin repetir siempre las mismas.
///
/// Antes en ese lugar solo estaba la «Selección rápida» de YouTube Music, que se pide sin cuenta: es la
/// portada estándar de cualquier visitante y no cambia con lo que escuchas aquí. Esta sale de tu historial,
/// tus me gusta y tus saltos, y se rehace cuando cambian (ver [FrescuraGustos]).
library;

import 'dart:math';

import 'coleccion.dart';
import 'frescura_gustos.dart';
import 'recomendador.dart';

class CancionesParaTi {
  CancionesParaTi._();

  static const titulo = 'Canciones para ti';

  /// El contexto con el que suenan (el mismo id que pone la fila al tocar una).
  static const idContexto = titulo;

  static const largo = 20;

  /// Con menos de esto no se enseña (queda la selección de YouTube Music).
  static const minimo = 8;

  static String _id(Json p) {
    final v = '${p['video_id'] ?? ''}';
    return v.isNotEmpty ? v : '${p['clave'] ?? ''}';
  }

  /// Arma la lista. Puro (determinista con [variante]):
  ///
  ///  * [favoritas]: lo que más escuchas ahora (lo reciente pesa más), de más a menos;
  ///  * [nuevas]: canciones que aún no oíste (las de «Descubre para ti»);
  ///  * con [gusto]: fuera lo saltado hoy o dos veces y los artistas que siempre saltas; lo que sonó en tus
  ///    últimas ~50 escuchas va detrás de las demás favoritas (así no se repiten siempre las mismas);
  ///  * de cada 5, 3 son tuyas y 2 nuevas; si falta de un lado se llena con el otro;
  ///  * como mucho 3 por artista y nunca dos seguidas del mismo.
  static List<Json> armar({
    required List<Json> favoritas,
    required List<Json> nuevas,
    Gusto? gusto,
    int variante = 0,
    int largo = CancionesParaTi.largo,
  }) {
    bool fuera(Json p) {
      if (gusto == null) return false;
      return gusto.saltadasHoy.contains('${p['video_id'] ?? ''}') || gusto.descartada(p);
    }

    final vistos = <String>{};
    bool nueva(Json p) {
      final id = _id(p);
      return id.isNotEmpty && '${p['titulo'] ?? ''}'.trim().isNotEmpty && !fuera(p) && vistos.add(id);
    }

    final rnd = Random(variante);
    final tuyas = <Json>[for (final p in favoritas.take(40)) if (nueva(p)) p];
    // las que no sonaron hace nada van primero; las 10 de arriba se barajan entre sí y el resto también
    final frescas = [for (final p in tuyas) if (gusto == null || !gusto.ultimas.contains('${p['video_id']}')) p];
    final oidas = [for (final p in tuyas) if (gusto != null && gusto.ultimas.contains('${p['video_id']}')) p];
    final cabeza = frescas.take(10).toList()..shuffle(rnd);
    final cola = [...frescas.skip(10), ...oidas.take(10)]..shuffle(rnd);
    final mias = [...cabeza, ...cola, ...oidas.skip(10)];
    final otras = <Json>[for (final p in nuevas) if (nueva(p) && !(gusto?.oidas.contains('${p['video_id']}') ?? false)) p];

    final mezcla = <Json>[];
    var i = 0, j = 0;
    while (i < mias.length || j < otras.length) {
      final tocaNueva = mezcla.length % 5 == 1 || mezcla.length % 5 == 3;
      if ((tocaNueva && j < otras.length) || i >= mias.length) {
        mezcla.add(otras[j++]);
      } else {
        mezcla.add(mias[i++]);
      }
    }
    final variada = Recomendador.diversificar(mezcla, porArtista: 3, largo: largo + 10);
    return Recomendador.intercalar(variada, maxSeguidas: 1, largo: largo);
  }

  /// La sección lista para [pintarSecciones] (estilo «filas»), o null si no alcanza.
  static Json? seccion(List<Json> pistas) => pistas.length < minimo
      ? null
      : {'titulo': titulo, 'estribillo': '', 'estilo': 'filas', 'elementos': pistas, 'mas': null};

  /// La lista desde la colección. Lee lo que ya hay (sin red): tus escuchas, tus me gusta, tus saltos y el
  /// último «Descubre para ti» guardado. Ante cualquier fallo devuelve vacío (y la pantalla deja lo de antes).
  static Future<List<Json>> deColeccion(Coleccion c, {Json? descubre}) async {
    try {
      final huella = await HuellaGustos.leer(c);
      final favoritas = await c.masEscuchadasAhora(40);
      Gusto? gusto;
      try {
        gusto = await Recomendador.gusto(c, conRasgos: false);
      } catch (_) {}
      final mix = descubre ?? await Recomendador.descubreGuardado(c);
      final nuevas = [
        for (final p in (mix?['pistas'] is List ? mix!['pistas'] as List : const []))
          if (p is Map) Map<String, dynamic>.from(p)
      ];
      return armar(favoritas: favoritas, nuevas: nuevas, gusto: gusto, variante: huella.variante);
    } catch (_) {
      return const [];
    }
  }

  /// Si dos listas son la misma (mismas canciones en el mismo orden).
  static bool iguales(List<Json> a, List<Json> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (_id(a[i]) != _id(b[i])) return false;
    }
    return true;
  }
}
