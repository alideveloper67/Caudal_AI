/// «Lista según tu día»: una lista que se arma sola con la hora (la franja del día), el clima de donde
/// estás y lo que sueles escuchar a esa hora.
///
/// No hace nada nuevo para recomendar: se engancha en lo que ya hay.
///  * La hora y el clima se vuelven una frase («tarde, lluvia, frio») que entiende la búsqueda por ánimo
///    ([entender] de busqueda_animo.dart) y da un [Objetivo] de tempo, energía y ánimo.
///  * Tu biblioteca, con sus rasgos ([biblioteca] de rasgos_biblioteca.dart), se puntúa con [puntuar].
///  * La costumbre sale del historial local de escuchas ([Historial] de mixes.dart): lo que sonó en esta
///    misma franja, lo reciente pesa más.
///  * Se añaden algunas de «Descubre para ti» que encajen ([encajaPistaNueva]), sin lo que saltas ([Gusto]) y
///    se reparte por artista como «Canciones para ti» ([Recomendador.diversificar] e [intercalar]).
///
/// Sin internet: hora y costumbre, solo con lo que suena sin red. Sin ubicación: hora y costumbre.
/// La lógica que decide (franjas, clima → ánimo, la mezcla) es pura y se prueba con datos falsos.
library;

import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'busqueda_animo.dart';
import 'coleccion.dart';
import 'mixes.dart';
import 'rasgos_biblioteca.dart';
import 'recomendador.dart';

// ============================================================ franjas

enum Franja { madrugada, manana, mediodia, tarde, noche }

extension FranjaTexto on Franja {
  /// «madrugada», «mañana», «mediodía», «tarde», «noche».
  String get nombre => const ['madrugada', 'mañana', 'mediodía', 'tarde', 'noche'][index];

  /// Para concordar el adjetivo: «tu tarde lluviosa», «tu mediodía lluvioso».
  bool get femenina => this != Franja.mediodia;

  /// La hora en que empieza.
  int get desde => const [0, 6, 12, 15, 20][index];

  /// Cómo la entiende la búsqueda por ánimo (sin tildes, como su vocabulario).
  String get frase => const ['madrugada', 'manana', 'energia media', 'atardecer', 'noche'][index];
}

/// La franja de [t]: madrugada 0–6, mañana 6–12, mediodía 12–15, tarde 15–20, noche 20–24.
Franja franjaDe(DateTime t) {
  final h = t.hour;
  if (h < 6) return Franja.madrugada;
  if (h < 12) return Franja.manana;
  if (h < 15) return Franja.mediodia;
  if (h < 20) return Franja.tarde;
  return Franja.noche;
}

/// Cuándo empieza la franja siguiente (para rehacer la lista justo entonces).
DateTime siguienteFranja(DateTime t) {
  final f = franjaDe(t);
  if (f == Franja.noche) return DateTime(t.year, t.month, t.day + 1);
  return DateTime(t.year, t.month, t.day, Franja.values[f.index + 1].desde);
}

// ============================================================ clima

enum Cielo { despejado, nublado, niebla, llovizna, lluvia, tormenta, nieve }

/// El clima de ahora, ya reducido a lo que importa para la música.
class Clima {
  const Clima({required this.cielo, this.temperatura, this.deDia = true, this.lugar = ''});

  final Cielo cielo;
  final double? temperatura;
  final bool deDia;

  /// Dónde («Lima»), para enseñarlo.
  final String lugar;

  bool get frio => temperatura != null && temperatura! < 10;
  bool get calor => temperatura != null && temperatura! >= 28;

  /// Qué cielo es un código WMO de Open-Meteo (weather_code).
  static Cielo cieloDeCodigo(int codigo) {
    if (codigo <= 1) return Cielo.despejado;
    if (codigo <= 3) return Cielo.nublado;
    if (codigo == 45 || codigo == 48) return Cielo.niebla;
    if (codigo >= 51 && codigo <= 57) return Cielo.llovizna;
    if ((codigo >= 61 && codigo <= 67) || (codigo >= 80 && codigo <= 82)) return Cielo.lluvia;
    if ((codigo >= 71 && codigo <= 77) || codigo == 85 || codigo == 86) return Cielo.nieve;
    if (codigo >= 95) return Cielo.tormenta;
    return Cielo.nublado;
  }

  /// Desde la respuesta de Open-Meteo (`current` con temperature_2m, weather_code e is_day).
  static Clima? deOpenMeteo(Object? json, {String lugar = ''}) {
    if (json is! Map) return null;
    final c = json['current'];
    if (c is! Map || c['weather_code'] is! num) return null;
    return Clima(
      cielo: cieloDeCodigo((c['weather_code'] as num).toInt()),
      temperatura: (c['temperature_2m'] as num?)?.toDouble(),
      deDia: c['is_day'] != 0,
      lugar: lugar,
    );
  }

  /// «llovizna», «despejado»... para la línea pequeña de la tarjeta.
  String get descripcion => switch (cielo) {
        Cielo.despejado => deDia ? 'soleado' : 'despejado',
        Cielo.nublado => 'nublado',
        Cielo.niebla => 'neblina',
        Cielo.llovizna => 'llovizna',
        Cielo.lluvia => 'lluvia',
        Cielo.tormenta => 'tormenta',
        Cielo.nieve => 'nieve',
      };

  /// Clave corta para saber si cambió el clima (no se rehace por un grado más o menos).
  String get clave => '${cielo.name}${frio ? '-frio' : calor ? '-calor' : ''}';
}

/// Lo que el clima le dice a la búsqueda por ánimo (sin tildes, como su vocabulario). Vacío si no dice nada.
String fraseClima(Clima? c) {
  if (c == null) return '';
  final partes = <String>[
    switch (c.cielo) {
      Cielo.despejado => c.deDia ? 'soleado' : '',
      Cielo.nublado || Cielo.niebla => 'nublado',
      Cielo.llovizna || Cielo.lluvia => 'lluvia',
      Cielo.tormenta => 'tormenta',
      Cielo.nieve => 'nieve',
    },
    if (c.frio && c.cielo != Cielo.nieve) 'frio',
    if (c.calor && c.deDia) 'calor',
  ];
  return partes.where((x) => x.isNotEmpty).join(', ');
}

/// El [Objetivo] (tempo, energía, ánimo) de esta franja con este clima.
Objetivo objetivoDe(Franja f, Clima? c) {
  final frase = [f.frase, fraseClima(c)].where((x) => x.isNotEmpty).join(', ');
  return entender(frase);
}

/// «Tu tarde lluviosa», «Tu mediodía soleado», «Tu noche» (sin clima).
String tituloDe(Franja f, Clima? c) {
  final base = 'Tu ${f.nombre}';
  if (c == null) return base;
  final fem = f.femenina;
  final adjetivo = switch (c.cielo) {
    Cielo.despejado when c.deDia => fem ? 'soleada' : 'soleado',
    Cielo.despejado => fem ? 'despejada' : 'despejado',
    Cielo.nublado => fem ? 'nublada' : 'nublado',
    Cielo.niebla => 'con neblina',
    Cielo.llovizna => 'de llovizna',
    Cielo.lluvia => fem ? 'lluviosa' : 'lluvioso',
    Cielo.tormenta => 'de tormenta',
    Cielo.nieve => 'con nieve',
  };
  // el frío y el calor mandan sobre un cielo sin nada especial
  if (c.cielo == Cielo.despejado || c.cielo == Cielo.nublado) {
    if (c.frio) return '$base ${fem ? 'fría' : 'frío'}';
    if (c.calor && c.deDia) return '$base de calor';
  }
  return '$base $adjetivo';
}

// ============================================================ costumbre

/// (pista, peso 0..1) de lo que sueles escuchar en [franja], de más a menos. Pesa más lo reciente
/// (media vida de [mediaVida]) y cuenta un poco la franja de al lado (lo de las 11:50 vale para el mediodía).
List<(Json, double)> costumbreEn(List<Escucha> historial, Franja franja,
    {required DateTime ahora, Duration mediaVida = const Duration(days: 21), int dias = 120}) {
  final desde = ahora.subtract(Duration(days: dias));
  final puntos = <String, double>{};
  final pistas = <String, Json>{};
  for (final e in historial) {
    if (e.fecha.isBefore(desde) || e.fecha.isAfter(ahora)) continue;
    final f = franjaDe(e.fecha);
    final cerca = f == franja ? 1.0 : ((f.index - franja.index).abs() == 1 ? 0.25 : 0.0);
    if (cerca == 0) continue;
    final id = _id(e.pista);
    if (id.isEmpty) continue;
    final edad = ahora.difference(e.fecha).inHours / 24;
    final peso = cerca * pow(0.5, edad / mediaVida.inDays).toDouble();
    puntos[id] = (puntos[id] ?? 0) + peso;
    pistas[id] = e.pista;
  }
  if (puntos.isEmpty) return const [];
  final tope = puntos.values.reduce(max);
  final orden = puntos.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  return [for (final e in orden) (pistas[e.key]!, e.value / tope)];
}

String _id(Json p) {
  final v = '${p['video_id'] ?? ''}';
  return v.isNotEmpty ? v : '${p['clave'] ?? ''}';
}

// ============================================================ mezcla

class ListaTuDia {
  ListaTuDia._();

  static const largo = 25;

  /// Con menos canciones no se enseña la tarjeta.
  static const minimo = 6;

  /// El id de contexto con el que suena (para no rehacerla mientras suena).
  static const idContexto = 'lista_tu_dia';

  /// Arma la lista. Puro (determinista con [variante]):
  ///  * cada candidata vale 55 % costumbre (0..1) y 45 % encaje con la hora y el clima ([puntuar]);
  ///    sin [objetivo] (o vacío) manda la costumbre;
  ///  * entran tus costumbres de la franja y lo de tu [biblioteca] que encaja bien (≥ 0,6);
  ///  * de cada 5, una es nueva ([nuevas], de «Descubre para ti») si encaja; sin red no hay nuevas;
  ///  * con [disponible] solo entra lo que suena ahora (sin red: lo descargado);
  ///  * fuera lo saltado y lo descartado ([gusto]); como mucho 3 por artista y nunca dos seguidas.
  static List<Json> armar({
    required List<(Json, double)> costumbre,
    List<(Json, Json)> biblioteca = const [],
    List<Json> nuevas = const [],
    Objetivo? objetivo,
    Gusto? gusto,
    bool Function(Json)? disponible,
    int variante = 0,
    int largo = ListaTuDia.largo,
  }) {
    final obj = objetivo == null || objetivo.vacio ? null : objetivo;
    bool fuera(Json p) {
      if ('${p['titulo'] ?? ''}'.trim().isEmpty || _id(p).isEmpty) return true;
      if (disponible != null && !disponible(p)) return true;
      if (gusto == null) return false;
      return gusto.saltadasHoy.contains('${p['video_id'] ?? ''}') || gusto.descartada(p);
    }

    final rasgos = <String, Json>{for (final (p, r) in biblioteca) _id(p): r};
    double encaje(Json p) => obj == null ? 0.6 : puntuar(obj, rasgos[_id(p)] ?? rasgosDe(p)).$1;

    final puntos = <String, double>{};
    final pistas = <String, Json>{};
    void poner(Json p, double costumbre) {
      if (fuera(p)) return;
      final id = _id(p);
      final v = 0.55 * costumbre + 0.45 * encaje(p);
      if (v > (puntos[id] ?? -1)) {
        puntos[id] = v;
        pistas[id] = p;
      }
    }

    for (final (p, peso) in costumbre.take(80)) {
      poner(p, peso);
    }
    if (obj != null) {
      for (final (p, _) in biblioteca) {
        if (puntos.containsKey(_id(p))) continue;
        if (encaje(p) >= 0.6) poner(p, 0);
      }
    }

    final rnd = Random(variante);
    final orden = puntos.keys.toList()..sort((a, b) => puntos[b]!.compareTo(puntos[a]!));
    // las de arriba se barajan entre ellas en grupos de 8 (fresca cada franja, sin perder el orden general)
    final mias = <Json>[];
    for (var i = 0; i < orden.length; i += 8) {
      mias.addAll([for (final id in orden.skip(i).take(8)) pistas[id]!]..shuffle(rnd));
    }

    final vistas = {...puntos.keys};
    final otras = <Json>[
      for (final p in nuevas)
        if (!fuera(p) && vistas.add(_id(p)) && (obj == null || encajaPistaNueva(obj, p)) &&
            !(gusto?.oidas.contains('${p['video_id']}') ?? false))
          p
    ]..shuffle(rnd);

    final mezcla = <Json>[];
    var i = 0, j = 0;
    while (i < mias.length || j < otras.length) {
      final tocaNueva = mezcla.length % 5 == 2;
      if ((tocaNueva && j < otras.length) || i >= mias.length) {
        mezcla.add(otras[j++]);
      } else {
        mezcla.add(mias[i++]);
      }
    }
    final variada = Recomendador.diversificar(mezcla, porArtista: 3, largo: largo + 10);
    return Recomendador.intercalar(variada, maxSeguidas: 1, largo: largo);
  }

  /// La llave de una lista: se rehace al cambiar el día, la franja o el clima.
  static String llave(DateTime t, Clima? c) => '${claveDia(t)}|${franjaDe(t).name}|${c?.clave ?? '-'}';

  /// Una semilla estable para esa llave (misma franja, misma lista; otra franja, otro orden).
  static int variante(String llave) {
    var h = 2166136261;
    for (final c in llave.codeUnits) {
      h = ((h ^ c) * 16777619) & 0x7FFFFFFF;
    }
    return h;
  }
}

// ============================================================ lugar y clima (red)

/// Un lugar aproximado para el clima (una ciudad, nunca el GPS).
class LugarClima {
  const LugarClima(this.nombre, this.latitud, this.longitud, {this.detalle = ''});
  final String nombre;
  final double latitud;
  final double longitud;

  /// «Lima, Perú» para elegir entre ciudades con el mismo nombre.
  final String detalle;

  Map<String, Object?> aJson() => {'nombre': nombre, 'lat': latitud, 'lon': longitud, 'detalle': detalle};

  static LugarClima? deJson(Object? j) {
    if (j is! Map || j['lat'] is! num || j['lon'] is! num) return null;
    return LugarClima('${j['nombre'] ?? ''}', (j['lat'] as num).toDouble(), (j['lon'] as num).toDouble(),
        detalle: '${j['detalle'] ?? ''}');
  }

  /// La capital del país del catálogo (ajuste «region»): lo único que la app ya sabe de dónde estás.
  /// Países muy grandes (Estados Unidos, Brasil) no tienen una ciudad que sirva: sin clima.
  static LugarClima? deRegion(String region) => switch (region.toUpperCase()) {
        'PE' => const LugarClima('Lima', -12.0464, -77.0428),
        'MX' => const LugarClima('Ciudad de México', 19.4326, -99.1332),
        'AR' => const LugarClima('Buenos Aires', -34.6037, -58.3816),
        'CO' => const LugarClima('Bogotá', 4.711, -74.0721),
        'CL' => const LugarClima('Santiago', -33.4489, -70.6693),
        'ES' => const LugarClima('Madrid', 40.4168, -3.7038),
        _ => null,
      };
}

/// Clima y geocodificación con Open-Meteo (gratis y sin clave). Ante cualquier fallo: null o vacío.
class ClimaRed {
  ClimaRed._();

  static const _espera = Duration(seconds: 7);

  /// Se cambia en las pruebas.
  static Future<String?> Function(Uri) pedir = (uri) async {
    final r = await http.get(uri).timeout(_espera);
    return r.statusCode == 200 ? utf8.decode(r.bodyBytes) : null;
  };

  static Future<Clima?> ahora(LugarClima l) async {
    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': l.latitud.toStringAsFixed(3),
        'longitude': l.longitud.toStringAsFixed(3),
        'current': 'temperature_2m,weather_code,is_day',
        'timezone': 'auto',
      });
      final cuerpo = await pedir(uri);
      return cuerpo == null ? null : Clima.deOpenMeteo(jsonDecode(cuerpo), lugar: l.nombre);
    } catch (_) {
      return null;
    }
  }

  /// Ciudades que se llaman como [nombre] (hasta 6), para elegir la tuya.
  static Future<List<LugarClima>> buscar(String nombre) async {
    final n = nombre.trim();
    if (n.length < 2) return const [];
    try {
      final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search',
          {'name': n, 'count': '6', 'language': 'es', 'format': 'json'});
      final cuerpo = await pedir(uri);
      if (cuerpo == null) return const [];
      final j = jsonDecode(cuerpo);
      final res = j is Map && j['results'] is List ? j['results'] as List : const [];
      return [
        for (final r in res)
          if (r is Map && r['latitude'] is num && r['longitude'] is num)
            LugarClima('${r['name'] ?? n}', (r['latitude'] as num).toDouble(), (r['longitude'] as num).toDouble(),
                detalle: [r['admin1'], r['country']].where((x) => x != null && '$x'.isNotEmpty).join(', '))
      ];
    } catch (_) {
      return const [];
    }
  }
}

// ============================================================ desde la colección

/// La lista ya hecha, lista para la tarjeta.
class DiaArmado {
  const DiaArmado({required this.llave, required this.titulo, required this.franja, required this.pistas, this.clima,
      this.sinRed = false});
  final String llave;
  final String titulo;
  final Franja franja;
  final Clima? clima;
  final List<Json> pistas;

  /// Se armó sin internet (solo lo que suena sin red).
  final bool sinRed;

  Map<String, Object?> aJson() => {
        'llave': llave,
        'titulo': titulo,
        'franja': franja.name,
        if (clima != null)
          'clima': {'cielo': clima!.cielo.name, 't': clima!.temperatura, 'dia': clima!.deDia, 'lugar': clima!.lugar},
        'pistas': pistas,
        'sin_red': sinRed,
      };

  static DiaArmado? deJson(Object? j) {
    if (j is! Map || j['pistas'] is! List) return null;
    final f = Franja.values.where((x) => x.name == j['franja']).firstOrNull;
    if (f == null) return null;
    final c = j['clima'];
    final cielo = c is Map ? Cielo.values.where((x) => x.name == c['cielo']).firstOrNull : null;
    return DiaArmado(
      llave: '${j['llave'] ?? ''}',
      titulo: '${j['titulo'] ?? ''}',
      franja: f,
      clima: cielo == null
          ? null
          : Clima(cielo: cielo, temperatura: ((c as Map)['t'] as num?)?.toDouble(), deDia: c['dia'] != false,
              lugar: '${c['lugar'] ?? ''}'),
      pistas: [for (final p in j['pistas'] as List) if (p is Map) Map<String, dynamic>.from(p)],
      sinRed: j['sin_red'] == true,
    );
  }
}

/// Lee lo que hace falta de la colección (y el clima de la red) y guarda lo armado.
class DiaColeccion {
  DiaColeccion._();

  static const _claveLista = 'lista_tu_dia';
  static const _claveLugar = 'tu_dia_lugar';
  static const _claveClima = 'tu_dia_clima';
  static const vidaClima = Duration(minutes: 40);

  /// El lugar elegido a mano; si no hay, la capital del país del catálogo. Null = sin clima.
  static Future<LugarClima?> lugar(Coleccion c, String region) async {
    final g = await c.estado(_claveLugar);
    if (g is Map && g['apagado'] == true) return null;
    return LugarClima.deJson(g) ?? LugarClima.deRegion(region);
  }

  /// ¿El lugar lo eligió la persona (o sale del país)?
  static Future<bool> lugarElegido(Coleccion c) async => (await c.estado(_claveLugar)) is Map;

  static Future<void> ponerLugar(Coleccion c, LugarClima? l, {bool apagar = false}) async {
    await c.guardarEstado(_claveLugar, apagar ? {'apagado': true} : l?.aJson());
    await c.guardarEstado(_claveClima, null);
  }

  /// El clima de ahora (guardado [vidaClima]); sin red, el último que se supo si es de hace poco.
  static Future<Clima?> clima(Coleccion c, LugarClima? l, {required bool sinRed, DateTime? ahora}) async {
    if (l == null) return null;
    final t = ahora ?? DateTime.now();
    final g = await c.estado(_claveClima);
    if (g is Map && g['lugar'] == l.nombre && g['cuando'] is num) {
      final edad = t.difference(DateTime.fromMillisecondsSinceEpoch((g['cuando'] as num).toInt()));
      final guardado = Clima.deOpenMeteo(g['json'], lugar: l.nombre);
      if (guardado != null && (edad < vidaClima || (sinRed && edad < const Duration(hours: 3)))) return guardado;
    }
    if (sinRed) return null;
    final nuevo = await ClimaRed.ahora(l);
    if (nuevo != null) {
      await c.guardarEstado(_claveClima, {
        'lugar': l.nombre,
        'cuando': t.millisecondsSinceEpoch,
        'json': {
          'current': {'weather_code': _codigoDe(nuevo.cielo), 'temperature_2m': nuevo.temperatura, 'is_day': nuevo.deDia ? 1 : 0}
        },
      });
    }
    return nuevo;
  }

  static int _codigoDe(Cielo c) => const [0, 3, 45, 51, 61, 95, 71][c.index];

  /// Lo guardado si sigue valiendo para esta llave.
  static Future<DiaArmado?> guardado(Coleccion c) async => DiaArmado.deJson(await c.estado(_claveLista));

  /// Arma la lista de ahora (o devuelve la guardada si la llave no cambió y no se pide [forzar]).
  static Future<DiaArmado?> armar(Coleccion c,
      {required String region, required bool sinRed, bool forzar = false, DateTime? ahora}) async {
    final t = ahora ?? DateTime.now();
    final l = await lugar(c, region);
    final cl = await clima(c, l, sinRed: sinRed, ahora: t);
    final llave = ListaTuDia.llave(t, cl);
    final antes = await guardado(c);
    if (!forzar && antes != null && antes.llave == llave && antes.sinRed == sinRed) return antes;

    final f = franjaDe(t);
    final historial = await Historial.leer(c, desde: t.subtract(const Duration(days: 120)), limite: 12000);
    final costumbre = costumbreEn(historial, f, ahora: t);
    var pares = const <(Json, Json)>[];
    try {
      pares = await biblioteca(c);
    } catch (_) {}
    Gusto? gusto;
    try {
      gusto = await Recomendador.gusto(c, conRasgos: false);
    } catch (_) {}
    var nuevas = const <Json>[];
    if (!sinRed) {
      try {
        final mix = await Recomendador.descubreGuardado(c);
        nuevas = [
          for (final p in (mix?['pistas'] is List ? mix!['pistas'] as List : const []))
            if (p is Map) Map<String, dynamic>.from(p)
        ];
      } catch (_) {}
    }
    final pistas = ListaTuDia.armar(
      costumbre: costumbre,
      biblioteca: pares,
      nuevas: nuevas,
      objetivo: objetivoDe(f, cl),
      gusto: gusto,
      disponible: sinRed ? (p) => '${p['archivo'] ?? ''}'.isNotEmpty || c.estaDescargada(p) : null,
      variante: ListaTuDia.variante(llave),
    );
    if (pistas.length < ListaTuDia.minimo) return null;
    final hecho = DiaArmado(llave: llave, titulo: tituloDe(f, cl), franja: f, clima: cl, pistas: pistas, sinRed: sinRed);
    await c.guardarEstado(_claveLista, hecho.aJson());
    return hecho;
  }

  /// Guarda la lista como una de tus listas («Tu tarde lluviosa · 10 dic»). Devuelve su id.
  static Future<int> guardarComoLista(Coleccion c, DiaArmado d, {DateTime? ahora}) async {
    final t = ahora ?? DateTime.now();
    const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
    final nombre = '${d.titulo} · ${t.day} ${meses[t.month - 1]}';
    final existente = (await c.listas()).where((l) => '${l['nombre']}' == nombre).firstOrNull;
    final id = existente == null
        ? await c.crearLista(nombre, descripcion: 'Armada según tu día: la hora, el clima y lo que sueles escuchar.')
        : (existente['id'] is int ? existente['id'] as int : int.parse('${existente['id']}'));
    await c.agregarALista(id, d.pistas);
    return id;
  }
}