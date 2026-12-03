/// Buscar por ánimo: «noche lluviosa, triste pero no lenta» -> qué tempo, energía y ánimo
/// buscar, y tus canciones ordenadas por lo bien que encajan. Mismas reglas que Caudal Escritorio
/// (escritorio/descargador/busqueda_animo.py).
///
/// 1. [entender] lee la frase en español: ánimos, momento del día, clima, actividades, géneros,
///    palabras de tempo y energía, intensidad («muy», «un poco») y negaciones («pero no lenta»,
///    «sin reguetón», «nada movida»). Devuelve un [Objetivo] con rangos de BPM y energía y los
///    ánimos y géneros buscados o evitados.
/// 2. [puntuar] da 0..1 a una canción (rasgos de rasgos_biblioteca); [buscarPorAnimo] ordena tu
///    biblioteca. Lo que no se sabe de una canción (tempo sin medir) puntúa neutro.
///
/// Lo explícito («no lenta», «rápida») manda sobre lo que se deduce del contexto (noche, lluvia).
library;

import 'dart:math';

import 'generos.dart' show generoDe;
import 'huella_acustica.dart' show plano;
import 'recomendador.dart' show Rasgos;

typedef _Json = Map<String, dynamic>;
typedef Rango = (double, double);

const bpmMin = 50.0, bpmMax = 200.0;

// peso de cada clase de palabra: lo explícito manda sobre lo deducido
const explicito = 3, animo = 2, contexto = 1;

/// Lo que hace una entrada del vocabulario.
class _Efecto {
  const _Efecto({
    this.animo,
    this.bpm,
    this.energia,
    this.clase = contexto,
    this.etiqueta,
    this.tempo,
    this.debil = false,
    this.evitarAnimo,
  });
  final String? animo;
  final Rango? bpm;
  final Rango? energia;
  final int clase;
  final String? etiqueta;
  final String? tempo;
  final bool debil;
  final String? evitarAnimo;
}

// ---------------------------------------------------------------- vocabulario
// Las raíces casan al inicio de palabra («lluv» casa «lluvia», «lluviosa»).

const _vocab = <(List<String>, _Efecto)>[
  // --- ánimos
  (['triste', 'tristeza', 'melancol', 'nostalgi', 'bajon', 'deprim', 'desamor', 'despecho', 'llorar',
    'lloron', 'dolid', 'corazon roto', 'despedida', 'extran', 'solitari', 'soledad'],
   _Efecto(animo: 'triste', bpm: (60, 115), energia: (0.1, 0.55), clase: animo, etiqueta: 'triste')),
  (['alegr', 'feliz', 'contento', 'animad', 'positiv', 'optimist', 'buena vibra', 'buen rollo', 'buen humor',
    'happy'],
   _Efecto(animo: 'alegre', bpm: (100, 135), energia: (0.5, 0.9), clase: animo, etiqueta: 'alegre')),
  (['fiesta', 'fiester', 'perreo', 'perrear', 'bailar', 'bailab', 'baile', 'rumba', 'discoteca', 'joda',
    'jarana', 'previa', 'party', 'antro', 'parrand'],
   _Efecto(animo: 'fiesta', bpm: (95, 132), energia: (0.65, 1.0), clase: animo, etiqueta: 'fiesta')),
  (['romant', 'amor', 'enamorad', 'pareja', 'cita', 'cena romantica', 'besos', 'sensual', 'cariñ', 'carin'],
   _Efecto(animo: 'romantica', bpm: (60, 110), energia: (0.2, 0.6), clase: animo, etiqueta: 'romántica')),
  (['tranquil', 'calma', 'calmad', 'relaj', 'suave', 'chill', 'paz', 'zen', 'sereno', 'serena', 'ligera',
    'ligero', 'apacible', 'lofi', 'lo fi'],
   _Efecto(bpm: (60, 105), energia: (0.0, 0.45), clase: animo, etiqueta: 'tranquila')),
  (['intens', 'energ', 'potente', 'fuerte', 'explosiv', 'motivac', 'motivad', 'power', 'a tope', 'epic',
    'agresiv', 'furi', 'rabia', 'enojad', 'eufori'],
   _Efecto(bpm: (110, 175), energia: (0.7, 1.0), clase: animo, etiqueta: 'intensa')),
  (['oscur', 'sombri', 'misterios', 'dark'],
   _Efecto(animo: 'triste', energia: (0.2, 0.7), clase: animo, etiqueta: 'oscura')),
  // --- tempo y energía dichos tal cual (explícito)
  (['lenta', 'lento', 'lentas', 'lentos', 'despacio', 'pausad', 'balada'],
   _Efecto(bpm: (55, 95), clase: explicito, tempo: 'lento')),
  (['rapida', 'rapido', 'rapidas', 'rapidos', 'veloz', 'acelerad', 'movid', 'ritmic', 'ritmo alto'],
   _Efecto(bpm: (120, 180), clase: explicito, tempo: 'rapido')),
  (['tempo medio', 'ritmo medio', 'medio tempo', 'moderad'],
   _Efecto(bpm: (95, 120), clase: explicito, tempo: 'medio')),
  (['energia alta', 'mucha energia', 'con energia', 'enérgica'],
   _Efecto(energia: (0.7, 1.0), clase: explicito)),
  (['energia baja', 'poca energia', 'sin energia', 'bajita'],
   _Efecto(energia: (0.0, 0.4), clase: explicito)),
  (['energia media'],
   _Efecto(energia: (0.35, 0.65), clase: explicito)),
  // --- momento del día
  (['madrugada', '3am', 'insomnio', 'desvelo', 'trasnoch'],
   _Efecto(bpm: (60, 110), energia: (0.0, 0.5), clase: contexto, etiqueta: 'madrugada')),
  (['noche', 'nocturn', 'anochec'],
   _Efecto(energia: (0.1, 0.65), clase: contexto, etiqueta: 'de noche')),
  (['atardecer', 'ocaso', 'puesta de sol'],
   _Efecto(bpm: (70, 115), energia: (0.2, 0.6), clase: contexto, etiqueta: 'atardecer')),
  (['manana', 'amanec', 'desayun', 'despertar'],
   _Efecto(bpm: (85, 125), energia: (0.35, 0.75), clase: contexto, etiqueta: 'mañana')),
  (['domingo'],
   _Efecto(energia: (0.1, 0.6), clase: contexto, etiqueta: 'domingo')),
  // --- clima
  (['lluv', 'llovi', 'llueve', 'nublad', 'gris', 'tormenta', 'garua', 'llovizna'],
   _Efecto(animo: 'triste', bpm: (60, 115), energia: (0.1, 0.55), clase: contexto, etiqueta: 'lluviosa',
       debil: true)),
  (['sol', 'soleado', 'verano', 'playa', 'calor', 'piscina', 'tropical'],
   _Efecto(animo: 'alegre', bpm: (95, 130), energia: (0.5, 0.95), clase: contexto, etiqueta: 'soleada',
       debil: true)),
  (['frio', 'invierno', 'otono', 'nieve'],
   _Efecto(bpm: (60, 110), energia: (0.1, 0.55), clase: contexto, etiqueta: 'fría')),
  // --- actividades
  (['correr', 'corriendo', 'running', 'trotar', 'cardio'],
   _Efecto(bpm: (140, 180), energia: (0.7, 1.0), clase: contexto, etiqueta: 'para correr')),
  (['gym', 'gimnasio', 'entrenar', 'entreno', 'pesas', 'ejercicio', 'crossfit'],
   _Efecto(bpm: (118, 150), energia: (0.7, 1.0), clase: contexto, etiqueta: 'para entrenar')),
  (['estudi', 'concentr', 'trabaj', 'leer', 'lectura', 'programar', 'enfoque', 'foco'],
   _Efecto(bpm: (65, 110), energia: (0.05, 0.5), evitarAnimo: 'fiesta', clase: contexto,
       etiqueta: 'para concentrarte')),
  (['dormir', 'sueno', 'descansar', 'meditar', 'meditacion', 'siesta', 'relajarme'],
   _Efecto(bpm: (50, 85), energia: (0.0, 0.3), evitarAnimo: 'fiesta', clase: contexto,
       etiqueta: 'para descansar')),
  (['cocinar', 'limpiar', 'ordenar la casa', 'quehaceres'],
   _Efecto(bpm: (95, 125), energia: (0.45, 0.8), clase: contexto, etiqueta: 'en casa')),
  (['manejar', 'conducir', 'carretera', 'viaje', 'viajar', 'ruta', 'road trip'],
   _Efecto(bpm: (95, 130), energia: (0.45, 0.85), clase: contexto, etiqueta: 'de viaje')),
  (['cena', 'cenar', 'velas', 'vino'],
   _Efecto(animo: 'romantica', bpm: (65, 110), energia: (0.15, 0.55), clase: contexto, etiqueta: 'cena',
       debil: true)),
];

const generosPalabras = <String, String>{
  'cumbia': 'cumbia', 'chicha': 'cumbia', 'salsa': 'salsa', 'bachata': 'bachata', 'merengue': 'bachata',
  'reggaeton': 'urbano', 'regueton': 'urbano', 'reguetón': 'urbano', 'reguet': 'urbano', 'urbano': 'urbano',
  'trap': 'hiphop', 'rap': 'hiphop', 'hip hop': 'hiphop', 'hiphop': 'hiphop', 'rock': 'rock', 'metal': 'rock',
  'punk': 'rock', 'pop': 'pop', 'balada': 'balada', 'bolero': 'balada', 'corrido': 'regional',
  'regional': 'regional', 'ranchera': 'regional', 'mariachi': 'regional', 'electronica': 'electronica',
  'edm': 'electronica', 'house': 'electronica', 'techno': 'electronica', 'huayno': 'folclore',
  'folclor': 'folclore', 'criolla': 'folclore', 'jazz': 'clasica', 'clasica': 'clasica', 'piano': 'clasica',
  'kpop': 'kpop', 'k-pop': 'kpop', 'vallenato': 'vallenato',
};
const nombreGenero = {
  'urbano': 'reguetón', 'hiphop': 'rap', 'clasica': 'clásica/jazz', 'kpop': 'k-pop',
  'folclore': 'folclore', 'electronica': 'electrónica', 'regional': 'regional mexicano',
};

const _negaciones = {'no', 'ni', 'sin', 'nada', 'nunca', 'evitar', 'evita', 'menos', 'excepto', 'salvo'};
const _mucho = {'muy', 'super', 're', 'bien', 'bastante', 'demasiado', 'full', 'mega', 'requete', 'tan'};
const _poco = {'poco', 'algo', 'ligeramente', 'medio', 'apenas', 'levemente', 'toque'};
final _separadores = RegExp(r'\s*(?:,|;|\.|\bpero\b|\baunque\b|\by\b|\bcon\b)\s*');

/// Lo que se busca: rangos de BPM y energía, ánimos y géneros (buscados y evitados).
class Objetivo {
  Rango? bpm; // (min, max) o null
  Rango? energia; // (min, max) de 0 a 1 o null
  final Map<String, double> animos = {}; // ánimo -> peso (positivo busca)
  final Set<String> evitarAnimos = {};
  final Set<String> generos = {};
  final Set<String> evitarGeneros = {};
  final List<String> etiquetas = []; // lo que se entendió, para enseñar

  bool get vacio =>
      bpm == null && energia == null && animos.isEmpty && evitarAnimos.isEmpty && generos.isEmpty &&
      evitarGeneros.isEmpty;

  Map<String, dynamic> comoMapa() => {
        'bpm': bpm == null ? null : [bpm!.$1, bpm!.$2],
        'energia': energia == null ? null : [energia!.$1, energia!.$2],
        'animos': Map.of(animos),
        'evitar_animos': evitarAnimos.toList()..sort(),
        'generos': generos.toList()..sort(),
        'evitar_generos': evitarGeneros.toList()..sort(),
        'etiquetas': List.of(etiquetas),
      };

  /// «triste · energía media · 95–115 BPM».
  String explicacion() {
    final partes = <String>[];
    final porPeso = animos.entries.toList();
    _ordenEstable(porPeso, (a, b) => b.value.compareTo(a.value));
    const nombres = {'triste': 'triste', 'alegre': 'alegre', 'fiesta': 'fiesta', 'romantica': 'romántica'};
    for (final e in porPeso) {
      partes.add(nombres[e.key] ?? e.key);
    }
    const sin = {'triste': 'tristeza', 'fiesta': 'fiesta', 'romantica': 'romance', 'alegre': 'euforia'};
    for (final a in evitarAnimos.toList()..sort()) {
      partes.add('sin ${sin[a] ?? a}');
    }
    for (final g in generos.toList()..sort()) {
      partes.add(nombreGenero[g] ?? g);
    }
    for (final g in evitarGeneros.toList()..sort()) {
      partes.add('sin ${nombreGenero[g] ?? g}');
    }
    if (energia != null) partes.add(textoEnergia(energia!));
    if (bpm != null) {
      final (a, b) = bpm!;
      if (a <= bpmMin + 1) {
        partes.add('hasta ${b.truncate()} BPM');
      } else if (b >= bpmMax - 1) {
        partes.add('desde ${a.truncate()} BPM');
      } else {
        partes.add('${a.truncate()}–${b.truncate()} BPM');
      }
    }
    return partes.join(' · ');
  }
}

void _ordenEstable<T>(List<T> l, int Function(T, T) cmp) {
  final conIndice = [for (var i = 0; i < l.length; i++) (i, l[i])];
  conIndice.sort((a, b) {
    final c = cmp(a.$2, b.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  for (var i = 0; i < l.length; i++) {
    l[i] = conIndice[i].$2;
  }
}

String textoEnergia(Rango r) {
  final (a, b) = r;
  if (b <= 0.42) return 'energía baja';
  if (a >= 0.62) return 'energía alta';
  if (a >= 0.28 && b <= 0.72) return 'energía media';
  if (b <= 0.62) return 'energía media-baja';
  if (a >= 0.38) return 'energía media-alta';
  return 'energía variada';
}

// ---------------------------------------------------------------- entender

const _cortasEnteras = {
  'sol', 'gris', 'paz', 'cita', 'frio', 'vino', 'rap', 'pop', 'edm', 'rock', 'ruta', 'cena', 'baile', 'tan', 're', 'e',
};

final _patrones = <String, RegExp>{};

/// Casa la raíz (o expresión) al inicio de una palabra; las cortas, solo enteras
/// («sol» no es «soledad», «rap» no es «rapida»).
RegExp _patron(String raiz) => _patrones.putIfAbsent(raiz, () {
      var p = '(?<![a-z0-9])${RegExp.escape(raiz)}';
      if (raiz.length <= 3 || _cortasEnteras.contains(raiz)) p += '(?![a-z0-9])';
      return RegExp(p);
    });

/// [(posición, índice en el vocabulario)] de lo que dice el trozo. Gana la expresión más larga
/// («energía baja» antes que «energ»), y cada entrada cuenta una vez por trozo.
List<(int, int)> _hallazgos(String trozo) {
  final todos = <(int, int, int)>[]; // (largo, posición, k)
  for (var k = 0; k < _vocab.length; k++) {
    for (final r in _vocab[k].$1) {
      for (final m in _patron(r).allMatches(trozo)) {
        todos.add((r.length, m.start, k));
      }
    }
  }
  _ordenEstable(todos, (a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
  final usados = <(int, int)>[];
  final vistos = <int>{};
  final elegidos = <(int, int)>[];
  for (final (largo, p, k) in todos) {
    if (vistos.contains(k) || usados.any((u) => p < u.$2 && p + largo > u.$1)) continue;
    usados.add((p, p + largo));
    vistos.add(k);
    elegidos.add((p, k));
  }
  elegidos.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  return elegidos;
}

final _palabra = RegExp(r'[a-z0-9]+');

/// ¿Hay una negación en las 3 palabras antes de [pos]? Solo mira desde [desde] (el final de lo
/// anterior que se entendió): en «nada movido para dormir» el «nada» es de «movido», no de «dormir».
bool _negada(String trozo, int pos, [int desde = 0]) {
  if (desde >= pos) return false;
  final antes = _palabra.allMatches(trozo.substring(desde, pos)).map((m) => m.group(0)!).toList();
  final ultimas = antes.length > 3 ? antes.sublist(antes.length - 3) : antes;
  return ultimas.any(_negaciones.contains);
}

/// «muy triste» 1,5; «un poco triste» 0,5. Solo cuenta la palabra justo antes («algo para
/// correr» no es «un poco»).
double _intensidad(String trozo, int pos) {
  final antes = _palabra.allMatches(trozo.substring(0, pos)).map((m) => m.group(0)!).toList();
  final previa = antes.isEmpty ? '' : antes.last;
  if (_poco.contains(previa)) return 0.5;
  if (_mucho.contains(previa)) return 1.5;
  return 1.0;
}

/// «no lenta» -> desde el tope de lenta; «no rápida» -> hasta el inicio de rápida.
Rango? _invertirBpm(Rango r) {
  final (a, b) = r;
  if (a <= 60) return (b, bpmMax);
  if (b >= 170) return (bpmMin, a);
  return null; // «no a tempo medio»: no dice mucho
}

Rango? _invertirEnergia(Rango r) {
  final (a, b) = r;
  if (a <= 0.05) return (max(0.0, b - 0.05), 1.0);
  if (b >= 0.95) return (0.0, min(1.0, a + 0.05));
  return null;
}

double _r3(double v) => (v * 1000).round() / 1000;

/// Con «muy» el rango se va al extremo; con «un poco» se abre hacia el centro.
Rango _acercar(Rango r, double factor, Rango limites) {
  var (a, b) = r;
  final (lo, hi) = limites;
  final centro = (lo + hi) / 2;
  if (factor > 1) {
    if (b >= hi - 1e-6 || (b > centro && a > centro)) {
      a = a + (b - a) * 0.35;
    } else if (a <= lo + 1e-6 || (a < centro && b < centro)) {
      b = b - (b - a) * 0.35;
    }
  } else if (factor < 1) {
    a = a > lo ? a - (a - lo) * 0.25 : a;
    b = b < hi ? b + (hi - b) * 0.25 : b;
  }
  return (_r3(a), _r3(b));
}

const _nombreTempo = {'lento': 'lenta', 'rapido': 'rápida', 'medio': 'tempo medio'};

/// El [Objetivo] de una frase en español.
Objetivo entender(String frase) {
  final obj = Objetivo();
  var texto = plano(frase);
  texto = texto.replaceAll(RegExp('[¡!¿?"\'()]'), ' ');
  final trozos = [for (final t in texto.split(_separadores)) if (t.trim().isNotEmpty) t.trim()];
  final restricciones = <String, List<(Rango, double, bool)>>{'bpm': [], 'energia': []}; // (rango, peso, explícito)

  for (final trozo in trozos) {
    var finAnterior = 0;
    for (final (pos, k) in _hallazgos(trozo)) {
      final ef = _vocab[k].$2;
      final negada = _negada(trozo, pos, finAnterior);
      finAnterior = pos + 1;
      final fuerza = _intensidad(trozo, pos);
      final clase = ef.clase;
      final peso = clase * fuerza;
      if (negada) {
        if (ef.animo != null) {
          obj.evitarAnimos.add(ef.animo!);
          obj.animos.remove(ef.animo);
        }
        if (ef.bpm != null && (clase == explicito || ef.tempo != null)) {
          final inv = _invertirBpm(ef.bpm!);
          if (inv != null) restricciones['bpm']!.add((inv, explicito.toDouble(), true));
          if (ef.tempo == 'lento') {
            // «no lenta»: tampoco apagada (empuja la energía un poco hacia arriba)
            restricciones['energia']!.add(((0.3, 1.0), animo.toDouble(), false));
          } else if (ef.tempo == 'rapido') {
            restricciones['energia']!.add(((0.0, 0.75), animo.toDouble(), false));
          }
        } else if (ef.bpm != null && clase == animo && ef.animo == null) {
          final inv = _invertirBpm(ef.bpm!);
          if (inv != null) restricciones['bpm']!.add((inv, animo.toDouble(), false));
        }
        if (ef.energia != null && ef.animo == null) {
          final inv = _invertirEnergia(ef.energia!);
          if (inv != null) restricciones['energia']!.add((inv, clase.toDouble(), clase == explicito));
        }
        final etiqueta = ef.etiqueta ?? _nombreTempo[ef.tempo] ?? '';
        if (etiqueta.isNotEmpty) obj.etiquetas.add('no $etiqueta');
        continue;
      }
      if (ef.animo != null) {
        final p = peso * (ef.debil ? 0.6 : 1.0);
        if (!obj.evitarAnimos.contains(ef.animo)) {
          obj.animos[ef.animo!] = max(obj.animos[ef.animo] ?? 0, p);
        }
      }
      if (ef.evitarAnimo != null) {
        obj.evitarAnimos.add(ef.evitarAnimo!);
        obj.animos.remove(ef.evitarAnimo);
      }
      if (ef.bpm != null) {
        restricciones['bpm']!.add((_acercar(ef.bpm!, fuerza, (bpmMin, bpmMax)), peso, clase == explicito));
      }
      if (ef.energia != null) {
        restricciones['energia']!.add((_acercar(ef.energia!, fuerza, (0.0, 1.0)), peso, clase == explicito));
      }
      if (ef.etiqueta != null) {
        obj.etiquetas.add(ef.etiqueta!);
      } else if (ef.tempo != null) {
        obj.etiquetas.add(_nombreTempo[ef.tempo]!);
      }
    }
    // géneros
    for (final e in generosPalabras.entries) {
      final m = _patron(plano(e.key)).firstMatch(trozo);
      if (m == null) continue;
      if (_negada(trozo, m.start)) {
        obj.evitarGeneros.add(e.value);
        obj.generos.remove(e.value);
      } else if (!obj.evitarGeneros.contains(e.value)) {
        obj.generos.add(e.value);
      }
    }
  }

  obj.bpm = _combinar(restricciones['bpm']!, (bpmMin, bpmMax));
  obj.energia = _combinar(restricciones['energia']!, (0.0, 1.0));
  return obj;
}

/// Junta rangos: primero los explícitos (se cortan entre sí), luego los demás de mayor a
/// menor peso, solo si dejan algo en común. Si dos explícitos chocan, gana el último dicho.
Rango? _combinar(List<(Rango, double, bool)> lista, Rango limites) {
  if (lista.isEmpty) return null;
  final (lo, hi) = limites;
  var actual = (lo, hi);
  final explicitos = [for (final x in lista) if (x.$3) x];
  final otros = [for (final x in lista) if (!x.$3) x];
  _ordenEstable(otros, (a, b) => b.$2.compareTo(a.$2));
  for (final ((a, b), _, _) in explicitos) {
    final n = (max(actual.$1, a), min(actual.$2, b));
    actual = n.$1 <= n.$2 ? n : (a, b);
  }
  for (final ((a, b), _, _) in otros) {
    final n = (max(actual.$1, a), min(actual.$2, b));
    if (n.$2 - n.$1 >= (hi - lo) * 0.06) actual = n; // que quede un margen útil
  }
  if (actual.$1 == lo && actual.$2 == hi) return null;
  return (_r3(actual.$1), _r3(actual.$2));
}

// ---------------------------------------------------------------- puntuar y buscar

/// 1 dentro del rango; baja suave fuera (a [ancho] de distancia vale 0).
double _encaje(double x, Rango rango, double ancho) {
  final (a, b) = rango;
  if (a <= x && x <= b) return 1.0;
  final d = x < a ? a - x : x - b;
  return max(0.0, 1.0 - d / ancho);
}

/// (0..1, [motivos]) de una canción para ese objetivo. Lo que no se sabe vale 0,5.
(double, List<String>) puntuar(Objetivo obj, Map<String, dynamic> r) {
  var total = 0.0, pesos = 0.0;
  final motivos = <String>[];
  if (obj.bpm != null) {
    final bpm = (r['bpm'] as num?)?.toDouble();
    double e;
    if (bpm != null && bpm != 0) {
      // el tempo medido a veces sale al doble o la mitad: se mira también así (con algo de castigo)
      e = [
        _encaje(bpm, obj.bpm!, 25),
        0.85 * _encaje(bpm / 2, obj.bpm!, 25),
        0.85 * _encaje(bpm * 2, obj.bpm!, 25),
      ].reduce(max);
      if (e >= 0.99) motivos.add('${bpm.round()} BPM');
    } else {
      e = 0.5;
    }
    total += 2.0 * e;
    pesos += 2.0;
  }
  if (obj.energia != null) {
    final en = (r['energia'] as num?)?.toDouble();
    final e = en != null ? _encaje(en, obj.energia!, 0.3) : 0.5;
    total += 2.0 * e;
    pesos += 2.0;
  }
  if (obj.animos.isNotEmpty) {
    final a = '${r['animo'] ?? ''}';
    final buscado = obj.animos.values.reduce(max);
    double e;
    if (obj.animos.containsKey(a)) {
      e = 1.0;
      motivos.add(const {'triste': 'triste', 'fiesta': 'de fiesta', 'romantica': 'romántica'}[a] ?? a);
    } else if (a.isEmpty || (a == 'fiesta' && obj.animos.containsKey('alegre'))) {
      e = a.isEmpty ? 0.45 : 0.8;
    } else {
      e = 0.1;
    }
    final peso = 1.0 + buscado / 2;
    total += peso * e;
    pesos += peso;
  }
  final evitada = obj.evitarAnimos.contains('${r['animo'] ?? ''}') ||
      obj.evitarGeneros.contains('${r['genero'] ?? ''}');
  if (obj.generos.isNotEmpty) {
    final g = '${r['genero'] ?? ''}';
    final dentro = obj.generos.contains(g);
    final e = dentro ? 1.0 : (g.isEmpty ? 0.4 : 0.05);
    if (dentro) motivos.add(nombreGenero[g] ?? g);
    total += 1.5 * e;
    pesos += 1.5;
  }
  if (pesos == 0) return (evitada ? 0.0 : 0.6, motivos);
  final puntos = (total / pesos).clamp(0.0, 1.0).toDouble();
  return (evitada ? puntos * 0.3 : puntos, motivos); // lo que se pidió evitar casi no entra
}

/// Una canción encontrada: la pista, cuánto encaja (0..1) y por qué.
typedef ResultadoAnimo = ({_Json pista, double puntos, List<String> motivos});

/// (objetivo, resultados) de tu biblioteca, de mejor a peor encaje. [pares]: (pista, rasgos).
(Objetivo, List<ResultadoAnimo>) buscarPorAnimo(String frase, List<(_Json, _Json)> pares,
    {double minimo = 0.55, int limite = 60}) {
  final obj = entender(frase);
  if (obj.vacio) return (obj, const []);
  final salida = <(ResultadoAnimo, double)>[];
  for (final (p, r) in pares) {
    final (puntos, motivos) = puntuar(obj, r);
    if (puntos >= minimo) {
      // a igual encaje, mejor lo que sabemos (medido) y lo que te gusta
      final extra = (r['bpm'] != null ? 0.02 : 0) + (r['me_gusta'] == true ? 0.01 : 0);
      salida.add(((pista: p, puntos: _r3(puntos), motivos: motivos), puntos + extra));
    }
  }
  _ordenEstable(salida, (a, b) => b.$2.compareTo(a.$2));
  return (obj, [for (final x in salida.take(limite)) x.$1]);
}

/// Para filtrar recomendaciones de internet (sin tempo medido): solo ánimo y género del texto.
bool encajaPistaNueva(Objetivo obj, Map<String, dynamic> pista) {
  final a = Rasgos.animoDe('${pista['titulo'] ?? ''} ${pista['artista'] ?? ''}');
  if (a.isNotEmpty && obj.evitarAnimos.contains(a)) return false;
  final g = generoDe(pista);
  if (g != null && obj.evitarGeneros.contains(g)) return false;
  if (obj.generos.isNotEmpty && g != null && !obj.generos.contains(g)) return false;
  return true;
}

/// Frases de ejemplo para los chips de «Por ánimo».
const ejemplosAnimo = [
  'noche lluviosa, triste pero no lenta',
  'para correr, muy intensa',
  'tranquila para estudiar',
  'fiesta sin reguetón',
  'domingo en la mañana',
  'romántica para una cena',
];
