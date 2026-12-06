/// Tu ADN musical: cómo es tu música en una tarjeta.
///
/// Géneros, energía, a qué horas escuchas, tus artistas y tu época, sacados de las escuchas de los últimos
/// [AdnMusical.dias] días guardadas en el teléfono (sin red). La energía es la medida por el análisis de ritmo
/// cuando la hay; si no, se estima por el género y el ánimo del título. La cuenta es pura y es la misma que en
/// Caudal Escritorio (escritorio/descargador/adn_musical.py). La tarjeta está en ui/paginas/adn_musical_pagina.dart.
library;

import 'dart:math';

import 'coleccion.dart';
import 'generos.dart';
import 'mixes.dart' show Escucha, Historial;
import 'rasgos_biblioteca.dart' show leerCacheRitmo;
import 'recomendador.dart' show Rasgos;

const nombresGenero = <String, String>{
  'cumbia': 'Cumbia', 'salsa': 'Salsa', 'bachata': 'Bachata y merengue', 'urbano': 'Urbano',
  'hiphop': 'Hip hop', 'rock': 'Rock', 'pop': 'Pop', 'balada': 'Baladas', 'regional': 'Regional mexicano',
  'electronica': 'Electrónica', 'folclore': 'Folclore', 'clasica': 'Clásica y jazz', 'kpop': 'K-pop',
  'vallenato': 'Vallenato',
};

/// Energía típica de cada género (0..1), para cuando el análisis aún no la midió.
const energiaGenero = <String, double>{
  'electronica': 0.88, 'urbano': 0.82, 'kpop': 0.80, 'rock': 0.78, 'hiphop': 0.76, 'cumbia': 0.74,
  'salsa': 0.72, 'pop': 0.64, 'vallenato': 0.62, 'regional': 0.60, 'bachata': 0.55, 'folclore': 0.50,
  'balada': 0.34, 'clasica': 0.26,
};
const _energiaAnimo = {'fiesta': 0.12, 'triste': -0.15, 'romantica': -0.06};
const _energiaNeutra = 0.55;

const franjas = <String, String>{
  'madrugada': 'de madrugada',
  'mañana': 'por la mañana',
  'tarde': 'por la tarde',
  'noche': 'de noche',
};

String franjaDeHora(int h) => h < 6 ? 'madrugada' : h < 12 ? 'mañana' : h < 19 ? 'tarde' : 'noche';

String nombreEnergia(int e) => e < 35 ? 'Tranquila' : e < 55 ? 'Equilibrada' : e < 72 ? 'Con chispa' : 'A tope';

String nombreVariedad(double r) =>
    r >= 0.45 ? 'Exploras sin parar' : r >= 0.2 ? 'Entre lo tuyo y lo nuevo' : 'Fiel a lo tuyo';

/// 1980 → «Años 80», 2010 → «Años 2010».
String nombreDecada(int d) => d < 2000 ? 'Años ${(d % 100).toString().padLeft(2, '0')}' : 'Años $d';

/// El año de una canción si viene en sus datos (`anio`/`year`, el del álbum o 4 cifras en el título o el
/// álbum); null si no se sabe. Igual que `generos.epoca_de` del escritorio.
int? anioDe(Json p) {
  for (final k in const ['anio', 'year']) {
    final v = int.tryParse('${p[k] ?? ''}'.trim());
    if (v != null && v > 1900 && v < 2100) return v;
  }
  final alb = p['album'];
  if (alb is Map) {
    final v = int.tryParse('${alb['anio'] ?? ''}'.trim());
    if (v != null && v > 1900 && v < 2100) return v;
  }
  final texto = '${p['titulo'] ?? ''} ${alb is Map ? (alb['nombre'] ?? '') : (alb ?? '')}';
  final m = RegExp(r'(?<!\d)(19[5-9]\d|20[0-3]\d)(?!\d)').allMatches(texto).toList();
  return m.isEmpty ? null : int.parse(m.last.group(1)!);
}

/// La energía 0..1 de una canción: la [medida], o la estimada por su género y el ánimo de su título.
double energiaDe(Json p, [double? medida]) {
  if (medida != null && medida >= 0 && medida <= 1) return medida;
  var e = energiaGenero[generoDe(p) ?? ''] ?? _energiaNeutra;
  e += _energiaAnimo[Rasgos.animoDe('${p['titulo'] ?? ''} ${p['artista'] ?? ''}')] ?? 0;
  return e.clamp(0.05, 0.98);
}

class PorcentajeAdn {
  const PorcentajeAdn(this.clave, this.nombre, this.porcentaje);
  final String clave;
  final String nombre;
  final int porcentaje;
}

class ArtistaAdn {
  const ArtistaAdn(this.nombre, this.escuchas);
  final String nombre;
  final int escuchas;
}

class AdnMusical {
  const AdnMusical({
    required this.escuchas,
    required this.minutos,
    this.generos = const [],
    this.generoConocido = 0,
    this.energia = 0,
    this.energiaMedida = 0,
    this.horas = const [],
    this.horaPico = 0,
    this.franja = 'noche',
    this.artistas = const [],
    this.artistasDistintos = 0,
    this.variedad = 0,
    this.variedadNombre = '',
    this.decadas = const [],
    this.titular = '',
  });

  static const dias = 90;
  static const escuchasMinimas = 10;

  final int escuchas;
  final int minutos;

  /// Hasta 5 géneros, con su parte (%) de lo que se sabe de qué género es.
  final List<PorcentajeAdn> generos;

  /// Qué parte (%) de lo escuchado tiene un género conocido.
  final int generoConocido;

  /// 0..100.
  final int energia;

  /// Qué parte (%) de las escuchas tiene la energía medida (el resto es estimada).
  final int energiaMedida;

  /// La parte (%) de las escuchas en cada hora del día (24).
  final List<int> horas;
  final int horaPico;
  final String franja;
  final List<ArtistaAdn> artistas;
  final int artistasDistintos;

  /// 0..100: cuánto exploras.
  final int variedad;
  final String variedadNombre;

  /// Hasta 3 décadas (clave = la década, «2010»); vacío si casi nada trae año.
  final List<PorcentajeAdn> decadas;

  /// «Urbano de noche, con chispa».
  final String titular;

  bool get suficiente => escuchas >= escuchasMinimas;
  String get energiaNombre => nombreEnergia(energia);
  String get franjaTexto => franjas[franja] ?? '';
  PorcentajeAdn? get epoca => decadas.isEmpty ? null : decadas.first;

  static List<(K, int)> _porcentajes<K extends Comparable<Object>>(Map<K, num> cuenta, num total, int tope) {
    if (total <= 0) return const [];
    final pares = cuenta.entries.toList()
      ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
    return [for (final e in pares.take(tope)) (e.key, (100 * e.value / total).round())];
  }

  /// El ADN de las escuchas de los últimos [dias] días. [energias]: clave o video id → energía 0..1 medida.
  static AdnMusical calcular(List<Escucha> historial, {Map<String, double> energias = const {}, DateTime? ahora}) {
    final hoy = ahora ?? DateTime.now();
    final desde = hoy.subtract(const Duration(days: dias));
    final del = [for (final e in historial) if (!e.fecha.isBefore(desde) && !e.fecha.isAfter(hoy)) e];
    var segundos = 0;
    var segConocido = 0;
    final porGenero = <String, int>{};
    final porHora = List<int>.filled(24, 0);
    final porArtista = <String, int>{};
    final nombres = <String, String>{};
    final porDecada = <String, int>{};
    var sumaEnergia = 0.0;
    var medidas = 0;
    for (final e in del) {
      final p = e.pista;
      final s = e.segundos;
      segundos += s;
      final g = generoDe(p);
      if (g != null) {
        porGenero[g] = (porGenero[g] ?? 0) + s;
        segConocido += s;
      }
      porHora[e.fecha.hour]++;
      final arts = e.artistas;
      if (arts.isNotEmpty) {
        final a = arts.first;
        porArtista[a.clave] = (porArtista[a.clave] ?? 0) + 1;
        nombres.putIfAbsent(a.clave, () => a.nombre);
      }
      final medida = energias['${p['clave'] ?? ''}'] ?? energias['${p['video_id'] ?? ''}'];
      if (medida != null) medidas++;
      sumaEnergia += energiaDe(p, medida) * s;
      final anio = anioDe(p);
      if (anio != null) {
        final d = '${anio ~/ 10 * 10}';
        porDecada[d] = (porDecada[d] ?? 0) + 1;
      }
    }
    final n = del.length;
    final energia = segundos > 0 ? (100 * sumaEnergia / segundos).round() : 0;
    var pico = 0;
    for (var h = 1; h < 24; h++) {
      if (porHora[h] > porHora[pico]) pico = h;
    }
    final porFranja = <String, int>{};
    for (var h = 0; h < 24; h++) {
      porFranja[franjaDeHora(h)] = (porFranja[franjaDeHora(h)] ?? 0) + porHora[h];
    }
    var franja = 'noche';
    if (n > 0) {
      var mejor = -1;
      for (final f in franjas.keys) {
        if ((porFranja[f] ?? 0) > mejor) {
          mejor = porFranja[f] ?? 0;
          franja = f;
        }
      }
    }
    final generos = [
      for (final (g, pc) in _porcentajes(porGenero, segConocido, 5)) PorcentajeAdn(g, nombresGenero[g] ?? g, pc)
    ];
    final artistas = porArtista.entries.toList()
      ..sort((a, b) => b.value != a.value
          ? b.value - a.value
          : nombres[a.key]!.toLowerCase().compareTo(nombres[b.key]!.toLowerCase()));
    final conAnio = porDecada.values.fold<int>(0, (a, b) => a + b);
    final decadas = conAnio >= 5 && conAnio >= 0.1 * n
        ? [
            for (final (d, pc) in _porcentajes(porDecada, conAnio, 3))
              PorcentajeAdn(d, nombreDecada(int.parse(d)), pc)
          ]
        : const <PorcentajeAdn>[];
    final r = n > 0 ? porArtista.length / n : 0.0;
    final top = generos.isEmpty ? '' : generos.first.nombre;
    final textoFranja = franjas[franja]!;
    return AdnMusical(
      escuchas: n,
      minutos: (segundos / 60).round(),
      generos: generos,
      generoConocido: segundos > 0 ? (100 * segConocido / segundos).round() : 0,
      energia: energia,
      energiaMedida: n > 0 ? (100 * medidas / n).round() : 0,
      horas: [for (final x in porHora) n > 0 ? (100 * x / n).round() : 0],
      horaPico: pico,
      franja: franja,
      artistas: [for (final e in artistas.take(5)) ArtistaAdn(nombres[e.key]!, e.value)],
      artistasDistintos: porArtista.length,
      variedad: min(100, (r * 200).round()),
      variedadNombre: nombreVariedad(r),
      decadas: decadas,
      titular: top.isNotEmpty
          ? '$top $textoFranja, ${nombreEnergia(energia).toLowerCase()}'
          : 'Tu música $textoFranja, ${nombreEnergia(energia).toLowerCase()}',
    );
  }

  /// Lee el historial y lo medido por el analizador de ritmo, y calcula el ADN.
  static Future<AdnMusical> leer(Coleccion c, {DateTime? ahora}) async {
    final hoy = ahora ?? DateTime.now();
    final historial = await Historial.leer(c, desde: hoy.subtract(const Duration(days: dias)), limite: 40000);
    final energias = <String, double>{};
    try {
      for (final e in (await leerCacheRitmo(c)).entries) {
        final a = e.value;
        if (a.barras.isNotEmpty || !a.manual) energias[e.key] = a.energia;
      }
    } catch (_) {}
    return calcular(historial, energias: energias, ahora: hoy);
  }
}
