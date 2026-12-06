/// Compatibilidad musical con un amigo (supabase/compatibilidad.sql): un porcentaje con su explicación
/// (artistas, canciones, géneros y energía en común). La lista mezclada de los dos es la «mezcla» de
/// siempre (Chat.mezclaCon). Mismas cuentas y textos que Caudal Escritorio
/// (escritorio/descargador/compatibilidad.py).
///
/// La «huella musical» (energía media y géneros que más escuchas) se calcula en el equipo con lo que ya
/// midió el analizador del DJ y se sube como mucho una vez cada 12 horas; nadie la lee directo: la base
/// solo devuelve lo que dos amigos tienen EN COMÚN.
library;

import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'coleccion.dart';
import 'nube.dart';
import 'rasgos_biblioteca.dart' show biblioteca;

/// Una parte del porcentaje.
class ParteCompat {
  const ParteCompat(this.clave, this.valor);
  final String clave;
  final int valor;

  String get nombre => switch (clave) {
        'artistas' => 'Artistas',
        'canciones' => 'Canciones',
        'generos' => 'Géneros',
        'energia' => 'Energía',
        _ => clave,
      };
}

class Compatibilidad {
  const Compatibilidad({
    required this.permitido,
    this.motivo,
    this.porcentaje,
    this.nivel,
    this.partes = const [],
    this.artistasComunes = const [],
    this.generosComunes = const [],
    this.cancionesComunes = 0,
    this.canciones = const [],
    this.energiaMia,
    this.energiaSuya,
  });

  final bool permitido;

  /// no_disponible · solo_amigos · ocultas (null si se puede).
  final String? motivo;

  /// 0..100, o null si aún no hay música suficiente de los dos.
  final int? porcentaje;

  /// almas · muy · bien · distintos · opuestos
  final String? nivel;
  final List<ParteCompat> partes;
  final List<String> artistasComunes;
  final List<String> generosComunes;
  final int cancionesComunes;

  /// Hasta 5 canciones que aman los dos (como «Lo que los dos aman»).
  final List<Json> canciones;
  final int? energiaMia;
  final int? energiaSuya;

  static int _entero(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;

  static Compatibilidad desde(Object? r) {
    if (r is! Map) return const Compatibilidad(permitido: false, motivo: 'no_disponible');
    List<String> textos(Object? x) => [for (final e in (x is List ? x : const [])) if ('$e'.trim().isNotEmpty) '$e'];
    final e = r['energia'];
    return Compatibilidad(
      permitido: r['permitido'] == true,
      motivo: r['motivo'] == null ? null : '${r['motivo']}',
      porcentaje: r['porcentaje'] is num ? (r['porcentaje'] as num).round().clamp(0, 100) : null,
      nivel: r['nivel'] == null ? null : '${r['nivel']}',
      partes: [
        for (final p in (r['partes'] is List ? r['partes'] as List : const []))
          if (p is Map && p['clave'] != null) ParteCompat('${p['clave']}', _entero(p['valor']).clamp(0, 100)),
      ],
      artistasComunes: textos(r['artistas_comunes']).take(5).toList(),
      generosComunes: textos(r['generos_comunes']),
      cancionesComunes: _entero(r['canciones_comunes']),
      canciones: [
        for (final c in (r['canciones'] is List ? r['canciones'] as List : const []))
          if (c is Map) Map<String, dynamic>.from(c),
      ].take(5).toList(),
      energiaMia: e is Map && e['mia'] is num ? (e['mia'] as num).round() : null,
      energiaSuya: e is Map && e['suya'] is num ? (e['suya'] as num).round() : null,
    );
  }

  /// La frase grande según el nivel.
  String frase(String nombre) => switch (nivel) {
        'almas' => '¡Almas gemelas musicales!',
        'muy' => 'Muy compatibles: tienen mucho en común.',
        'bien' => 'Se entienden bien: comparten bastante.',
        'distintos' => 'Gustos distintos: mucho por descubrir juntos.',
        'opuestos' => 'Polos opuestos: $nombre puede abrirte un mundo nuevo.',
        _ => 'Aún no hay suficiente música de los dos para comparar.',
      };

  /// Por qué no se puede comparar, sin jerga.
  String explicacionMotivo(String nombre) => switch (motivo) {
        'solo_amigos' => 'La compatibilidad solo se ve entre amigos. Agrega a $nombre para conocerla.',
        'ocultas' => '$nombre prefiere no mostrar lo que escucha, así que no se puede comparar.',
        _ => 'Ahora no se puede comparar con $nombre.',
      };

  /// Las razones, una por línea, con lo que de verdad tienen en común.
  List<String> razones(String nombre) {
    final r = <String>[];
    for (final p in partes) {
      switch (p.clave) {
        case 'artistas':
          r.add(artistasComunes.isEmpty
              ? 'Todavía no escuchan a los mismos artistas.'
              : 'Escuchan a los mismos artistas: ${artistasComunes.take(3).join(', ')}.');
        case 'canciones':
          r.add(cancionesComunes == 0
              ? 'Aún no tienen canciones en común.'
              : cancionesComunes == 1
                  ? 'Tienen una canción en común.'
                  : 'Tienen $cancionesComunes canciones en común.');
        case 'generos':
          r.add(generosComunes.isEmpty
              ? 'Les gustan géneros distintos.'
              : 'Les gusta lo mismo: ${generosComunes.join(', ')}.');
        case 'energia':
          r.add(_energiaTexto(nombre));
      }
    }
    return r;
  }

  String _energiaTexto(String nombre) {
    final a = energiaMia, b = energiaSuya;
    if (a == null || b == null) return '';
    final d = a - b;
    if (d.abs() <= 10) return 'Su música tiene una energía parecida.';
    return d > 0 ? 'Tu música es más movida que la de $nombre.' : 'La música de $nombre es más movida que la tuya.';
  }
}

/// Las llamadas a la nube.
class ApiCompatibilidad {
  ApiCompatibilidad(this.sesion);
  final Sesion sesion;

  Future<Compatibilidad> con(String otro) async =>
      Compatibilidad.desde(await sesion.rpc('compatibilidad_con', {'p_otro': otro}));

  Future<bool> ponerHuella(Json huella) async =>
      await sesion.rpc('poner_huella_musical', {'p_energia': huella['energia'], 'p_generos': huella['generos']}) == true;
}

/// La huella musical de tu biblioteca (rasgos de rasgos_biblioteca): {energia: 0..100 o null, generos: [≤5]}.
///
/// - Energía: la media de la energía medida por el analizador del DJ, pesando cada canción por cuántas
///   veces la escuchaste (+1, y +2 si te gusta). Con menos de 3 canciones medidas, null (no se inventa).
/// - Géneros: los que más pesan con la misma cuenta, con al menos 2 canciones cada uno; hasta 5.
Json huellaDeRasgos(Iterable<Json> rasgos) {
  var suma = 0.0, pesos = 0.0, medidas = 0;
  final pesoGenero = <String, double>{};
  final cuantas = <String, int>{};
  for (final r in rasgos) {
    final n = r['reproducciones'];
    final peso = 1.0 + (n is num ? math.max(0, n.toDouble()) : 0) + (r['me_gusta'] == true ? 2 : 0);
    final e = r['energia'];
    if (e is num && e.isFinite && e >= 0 && e <= 1) {
      suma += e * peso;
      pesos += peso;
      medidas++;
    }
    final g = '${r['genero'] ?? ''}'.trim();
    if (g.isNotEmpty) {
      pesoGenero[g] = (pesoGenero[g] ?? 0) + peso;
      cuantas[g] = (cuantas[g] ?? 0) + 1;
    }
  }
  final generos = pesoGenero.keys.where((g) => (cuantas[g] ?? 0) >= 2).toList()
    ..sort((a, b) {
      final c = pesoGenero[b]!.compareTo(pesoGenero[a]!);
      return c != 0 ? c : a.compareTo(b);
    });
  return {
    'energia': medidas >= 3 && pesos > 0 ? (suma / pesos * 100).round().clamp(0, 100) : null,
    'generos': generos.take(5).toList(),
  };
}

/// Sube tu huella como mucho una vez cada [cada] (por cuenta). Sin red no pasa nada: se intenta más tarde.
class HuellaMusical {
  static const cada = Duration(hours: 12);
  static bool _enCamino = false;

  static Future<bool> actualizar(Sesion? sesion, Coleccion? col, {DateTime? ahora, bool forzar = false}) async {
    if (sesion == null || sesion.acceso.isEmpty || col == null || _enCamino) return false;
    final t = ahora ?? DateTime.now();
    final clave = 'huella_musical_${sesion.userId}';
    _enCamino = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ultima = prefs.getInt(clave);
      if (!forzar && ultima != null && t.millisecondsSinceEpoch - ultima < cada.inMilliseconds) return false;
      final huella = huellaDeRasgos([for (final (_, r) in await biblioteca(col)) r]);
      final ok = await ApiCompatibilidad(sesion).ponerHuella(huella);
      if (ok) await prefs.setInt(clave, t.millisecondsSinceEpoch);
      return ok;
    } catch (_) {
      return false; // sin red o con una base sin compatibilidad.sql
    } finally {
      _enCamino = false;
    }
  }
}
