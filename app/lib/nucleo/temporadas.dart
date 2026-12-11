// Temporadas del perfil: insignias y marcos que solo existen en ciertas fechas (Navidad, Año Nuevo,
// verano, San Valentín, Fiestas Patrias, Halloween y el Día de la Canción Criolla), para que la gente
// vuelva cada temporada. Igual que escritorio/descargador/temporadas.py (mismo calendario, mismas
// palabras, mismas metas: la prueba test_temporadas.py lo comprueba) y supabase/temporadas.sql.
//
//   · Las fechas se miran en hora de Lima (como el servidor y cumpleanos.sql).
//   · Cada temporada tiene una INSIGNIA que se gana haciendo algo en esas fechas. La app cuenta lo
//     que suena (como los logros) y la reclama al servidor, que comprueba que la temporada esté activa;
//     la de San Valentín la comprueba entera el servidor (una canción dedicada en el mural de un amigo).
//   · Quien gana la insignia puede ponerse el MARCO de esa temporada, pero solo mientras dura. Luego
//     se queda en su colección como recuerdo y vuelve a poder usarse el año siguiente.
//   · Prioridad de marcos: el de temporada solo sale si la persona lo elige; mientras su temporada
//     dura va en lugar del marco de donador y del Aro Caudal, que vuelven solos al terminar.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'nube.dart';
import 'vida_app.dart';

/// Cómo se gana la insignia de cada temporada.
enum CriterioTemporada {
  /// Canciones navideñas distintas.
  navidenas,

  /// Canciones distintas el 31 de diciembre o el 1 de enero.
  finDeAnio,

  /// Días distintos con música.
  dias,

  /// Una canción dedicada en el mural de un amigo (lo comprueba el servidor).
  dedicar,

  /// Canciones peruanas distintas.
  peruanas,

  /// Canciones escuchadas de noche (de 9 p. m. a 3 a.).
  noche,

  /// Canciones criollas distintas el 31 de octubre.
  criollas31,
}

class Temporada {
  const Temporada({
    required this.id,
    required this.desde,
    required this.hasta,
    required this.meta,
    required this.nombre,
    required this.insignia,
    required this.como,
    required this.marco,
    required this.llegada,
    required this.colores,
    required this.criterio,
    required this.prioridad,
  });

  final String id;

  /// (mes, día) en que empieza y en que termina (los dos cuentan).
  final (int, int) desde;
  final (int, int) hasta;

  /// Cuánto hay que juntar para la insignia.
  final int meta;

  /// «Navidad».
  final String nombre;

  /// El nombre de la insignia: «Espíritu navideño».
  final String insignia;

  /// Cómo se gana, en una frase.
  final String como;

  /// El nombre del marco: «Marco de nieve».
  final String marco;

  /// El titular del aviso en Inicio: «¡Llegó Navidad!».
  final String llegada;

  /// Colores (0xAARRGGBB): principal, secundario y brillo.
  final List<int> colores;

  final CriterioTemporada criterio;

  /// Si hay dos a la vez, la de número menor es la que decora (la fecha más especial).
  final int prioridad;

  bool get cruzaElAnio => desde.$1 * 100 + desde.$2 > hasta.$1 * 100 + hasta.$2;
}

/// El calendario, en el mismo orden que supabase/temporadas.sql.
const calendarioTemporadas = <Temporada>[
  Temporada(id: 'navidad', desde: (12, 1), hasta: (12, 26), meta: 10,
      nombre: 'Navidad', insignia: 'Espíritu navideño',
      como: 'Escucha 10 canciones navideñas distintas del 1 al 26 de diciembre.',
      marco: 'Marco de nieve', llegada: '¡Llegó Navidad!',
      colores: [0xFFE53950, 0xFF2BB673, 0xFFEAF6FF], criterio: CriterioTemporada.navidenas, prioridad: 5),
  Temporada(id: 'anio_nuevo', desde: (12, 27), hasta: (1, 2), meta: 10,
      nombre: 'Año Nuevo', insignia: 'Brindis musical',
      como: 'Escucha 10 canciones distintas el 31 de diciembre o el 1 de enero.',
      marco: 'Marco de fuegos artificiales', llegada: '¡Se viene el Año Nuevo!',
      colores: [0xFFFFC857, 0xFF7C5CFF, 0xFFFFF4D6], criterio: CriterioTemporada.finDeAnio, prioridad: 4),
  Temporada(id: 'verano', desde: (1, 3), hasta: (3, 20), meta: 15,
      nombre: 'Verano', insignia: 'Verano con ritmo',
      como: 'Escucha música 15 días distintos del 3 de enero al 20 de marzo.',
      marco: 'Marco de sol', llegada: '¡Llegó el verano!',
      colores: [0xFFFF9F1C, 0xFF22D3EE, 0xFFFFF1A8], criterio: CriterioTemporada.dias, prioridad: 6),
  Temporada(id: 'san_valentin', desde: (2, 7), hasta: (2, 15), meta: 1,
      nombre: 'San Valentín', insignia: 'Flechazo',
      como: 'Dedica una canción en el mural de un amigo del 7 al 15 de febrero.',
      marco: 'Marco de corazones', llegada: '¡Llegó San Valentín!',
      colores: [0xFFFF4F8B, 0xFFB5179E, 0xFFFFD6E5], criterio: CriterioTemporada.dedicar, prioridad: 0),
  Temporada(id: 'fiestas_patrias', desde: (7, 20), hasta: (7, 31), meta: 10,
      nombre: 'Fiestas Patrias', insignia: 'Contigo Perú',
      como: 'Escucha 10 canciones peruanas distintas del 20 al 31 de julio.',
      marco: 'Marco bicolor', llegada: '¡Felices Fiestas Patrias!',
      colores: [0xFFD91023, 0xFFFFFFFF, 0xFFFFD1D6], criterio: CriterioTemporada.peruanas, prioridad: 3),
  Temporada(id: 'halloween', desde: (10, 24), hasta: (10, 31), meta: 13,
      nombre: 'Halloween', insignia: 'Noche de miedo',
      como: 'Escucha 13 canciones entre las 9 de la noche y las 3 de la madrugada, del 24 al 31 de octubre.',
      marco: 'Marco de calabazas', llegada: '¡Llegó Halloween!',
      colores: [0xFFFF7A1A, 0xFF7C3AED, 0xFFFFD08A], criterio: CriterioTemporada.noche, prioridad: 2),
  Temporada(id: 'cancion_criolla', desde: (10, 28), hasta: (11, 1), meta: 5,
      nombre: 'Día de la Canción Criolla', insignia: 'Corazón criollo',
      como: 'Escucha 5 canciones criollas distintas el 31 de octubre.',
      marco: 'Marco flor de la canela', llegada: '¡Se viene el Día de la Canción Criolla!',
      colores: [0xFFB5651D, 0xFFF4C430, 0xFFFFE8C7], criterio: CriterioTemporada.criollas31, prioridad: 1),
];

final Map<String, Temporada> temporadaPorId = {for (final t in calendarioTemporadas) t.id: t};

/// Días de gracia para reclamar una insignia al terminar su temporada (por si no había internet).
const diasGraciaTemporada = 2;

// ------------------------------------------------------------ fechas

/// La hora de Lima (Perú no cambia la hora): una fecha «de pared» cuyos campos son los de Lima.
DateTime horaLima(DateTime t) => t.toUtc().subtract(const Duration(hours: 5));

int _md(int m, int d) => m * 100 + d;

/// La edición (año en que empieza) de la temporada que incluye ese día (de Lima), o null.
int? edicionDe(Temporada t, DateTime dia) {
  final x = _md(dia.month, dia.day);
  final a = _md(t.desde.$1, t.desde.$2), b = _md(t.hasta.$1, t.hasta.$2);
  if (a <= b) return x >= a && x <= b ? dia.year : null;
  if (x >= a) return dia.year;
  if (x <= b) return dia.year - 1;
  return null;
}

/// La edición que todavía se puede reclamar ese día (la activa o la que terminó hace poco).
int? edicionReclamable(Temporada t, DateTime dia) {
  for (var k = 0; k <= diasGraciaTemporada; k++) {
    final e = edicionDe(t, DateTime.utc(dia.year, dia.month, dia.day - k));
    if (e != null) return e;
  }
  return null;
}

/// Las temporadas activas ese día de Lima, de la más especial a la menos.
List<Temporada> temporadasActivasEl(DateTime diaLima) =>
    [for (final t in calendarioTemporadas) if (edicionDe(t, diaLima) != null) t]
      ..sort((a, b) => a.prioridad.compareTo(b.prioridad));

/// Las activas ahora mismo.
List<Temporada> temporadasActivas([DateTime? ahora]) => temporadasActivasEl(horaLima(ahora ?? DateTime.now()));

const _meses = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre',
  'octubre', 'noviembre', 'diciembre'];

/// «del 1 al 26 de diciembre», «del 27 de diciembre al 2 de enero».
String fechasDeTemporada(Temporada t) {
  final (dm, dd) = t.desde;
  final (hm, hd) = t.hasta;
  if (dm == hm) return 'del $dd al $hd de ${_meses[hm - 1]}';
  return 'del $dd de ${_meses[dm - 1]} al $hd de ${_meses[hm - 1]}';
}

String _fecha(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// ------------------------------------------------------------ qué canción es de qué temporada
// Palabras que se buscan en el título, el artista y el álbum (sin tildes ni mayúsculas). Una palabra
// que termina en «*» vale como comienzo («navide*» encuentra «navideño» y «navideña»).

const palabrasNavidad = <String>[
  'navidad', 'navide*', 'christmas', 'xmas', 'villancico*', 'noche de paz', 'silent night', 'jingle bell*',
  'santa claus', 'papa noel', 'nochebuena', 'tamborilero', 'little drummer boy', 'rudolph', 'rodolfo el reno',
  'let it snow', 'mistletoe', 'holly jolly', 'sleigh ride', 'burrito sabanero', 'los peces en el rio',
  'campana sobre campana', 'adeste fideles', 'o holy night', 'santa baby', 'winter wonderland', 'frosty',
  'feliz navidad', 'blanca navidad', 'arbolito', 'mi burrito', 'noel', 'nino dios', 'belen', 'reyes magos',
  'el nino del tambor', 'ven a mi casa esta navidad', 'snowman',
];

const palabrasCriollas = <String>[
  'criollo', 'criolla', 'criollos', 'criollas', 'vals peruano', 'marinera*', 'festejo', 'zamacueca',
  'resbalosa', 'lando', 'tondero', 'polka criolla', 'jarana', 'flor de la canela', 'fina estampa',
  'que somos amantes', 'carino bonito', 'el plebeyo', 'alma corazon y vida', 'mal paso', 'todos vuelven',
  'jose antonio', 'la contamanina', 'chabuca granda', 'eva ayllon', 'arturo cavero', 'zambo cavero',
  'oscar aviles', 'lucha reyes', 'los morochucos', 'jesus vasquez', 'cecilia barraza', 'felipe pinglo',
  'augusto polo campos', 'los embajadores criollos', 'los troveros criollos', 'pepe vasquez', 'susana baca',
  'manuel donayre', 'bartola', 'peru negro', 'nicomedes santa cruz', 'victoria santa cruz', 'la valentina',
];

const palabrasPeruanas = <String>[
  'peru', 'peruano', 'peruana', 'peruanos', 'peruanas', 'huayno', 'huaylas', 'chicha', 'cumbia peruana',
  'contigo peru', 'y se llama peru', 'el condor pasa', 'valicha', 'ojos azules', 'gian marco',
  'pedro suarez vertiz', 'libido', 'mar de copas', 'bareto', 'los mirlos', 'grupo 5', 'agua marina',
  'corazon serrano', 'hermanos yaipen', 'armonia 10', 'daniela darcourt', 'amaranta', 'jaime cuadra', 'uchpa',
  'william luna', 'dina paucar', 'los destellos', 'juaneco', 'los shapis', 'chacalon', 'tongo', 'rossy war',
  'explosion de iquitos', 'yma sumac', 'juan diego florez', 'renata flores', 'la sarita', 'tony succar',
  'christian meier', 'los pasteles verdes', 'grupo nectar', 'bryan arambulo', 'josimar', 'novalima',
  'los saicos', 'we the lion', 'kanaku y el tigre', 'pelo madueno', 'nosequien y los nosecuantos', 'zen',
  'los ecos', 'eva ayllon', 'chabuca granda',
];

final _sinTildes = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e', 'í': 'i', 'ì': 'i',
  'ï': 'i', 'î': 'i', 'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u', 'ñ': 'n',
  'ç': 'c',
};

/// En minúsculas, sin tildes y solo letras y números separados por un espacio.
String normalizarTexto(String t) {
  final b = StringBuffer();
  for (final ch in t.toLowerCase().split('')) {
    final c = _sinTildes[ch] ?? ch;
    b.write(RegExp(r'[a-z0-9]').hasMatch(c) ? c : ' ');
  }
  return b.toString().trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).join(' ');
}

/// ¿El texto (ya normalizado) tiene alguna de las palabras?
bool tienePalabra(String normalizado, List<String> palabras) {
  final t = ' $normalizado ';
  for (final p in palabras) {
    if (p.endsWith('*')) {
      if (t.contains(' ${p.substring(0, p.length - 1)}')) return true;
    } else if (t.contains(' $p ')) {
      return true;
    }
  }
  return false;
}

/// El texto de una pista para buscar palabras: título, artistas y álbum.
String textoDePista(Map? pista) {
  if (pista == null) return '';
  final partes = <String>['${pista['titulo'] ?? pista['title'] ?? ''}', '${pista['artista'] ?? ''}',
    '${pista['album'] ?? ''}'];
  final a = pista['artistas'];
  if (a is List) {
    for (final x in a) {
      partes.add('${x is Map ? x['nombre'] ?? '' : x}');
    }
  }
  return normalizarTexto(partes.join(' '));
}

bool esNavidena(Map? pista) => tienePalabra(textoDePista(pista), palabrasNavidad);
bool esCriolla(Map? pista) => tienePalabra(textoDePista(pista), palabrasCriollas);
bool esPeruana(Map? pista) {
  final t = textoDePista(pista);
  return tienePalabra(t, palabrasPeruanas) || tienePalabra(t, palabrasCriollas);
}

/// ¿Esta canción, a esta hora de Lima, suma para la insignia de [t]?
bool cuentaPara(Temporada t, Map? pista, DateTime lima) {
  switch (t.criterio) {
    case CriterioTemporada.navidenas:
      return esNavidena(pista);
    case CriterioTemporada.finDeAnio:
      return (lima.month == 12 && lima.day == 31) || (lima.month == 1 && lima.day == 1);
    case CriterioTemporada.dias:
      return true;
    case CriterioTemporada.dedicar:
      return false;
    case CriterioTemporada.peruanas:
      return esPeruana(pista);
    case CriterioTemporada.noche:
      return lima.hour >= 21 || lima.hour < 3;
    case CriterioTemporada.criollas31:
      return lima.month == 10 && lima.day == 31 && esCriolla(pista);
  }
}

// ------------------------------------------------------------ lo ganado

class PremioTemporada {
  const PremioTemporada(this.temporada, this.edicion, this.ganada);
  final String temporada;
  final int edicion;

  /// Segundos desde 1970.
  final int ganada;

  String get clave => '$temporada@$edicion';
  Temporada? get datos => temporadaPorId[temporada];

  /// «Navidad 2026».
  String get titulo => '${datos?.nombre ?? temporada} $edicion';

  static List<PremioTemporada> lista(Object? v) {
    final salida = <PremioTemporada>[];
    if (v is! List) return salida;
    for (final x in v) {
      if (x is! Map) continue;
      final t = '${x['temporada'] ?? ''}';
      final e = x['edicion'];
      final g = x['ganada'];
      if (!temporadaPorId.containsKey(t) || e is! num) continue;
      salida.add(PremioTemporada(t, e.toInt(), g is num ? g.toInt() : 0));
    }
    return salida;
  }

  Map<String, Object> aJson() => {'temporada': temporada, 'edicion': edicion, 'ganada': ganada};
}

/// Lo de otra persona (o lo mío visto desde la nube).
class TemporadaDe {
  const TemporadaDe({this.marco, this.premios = const []});
  final String? marco;
  final List<PremioTemporada> premios;

  static TemporadaDe? desde(Object? v) {
    if (v is! Map) return null;
    final m = '${v['marco'] ?? ''}';
    return TemporadaDe(marco: temporadaPorId.containsKey(m) ? m : null, premios: PremioTemporada.lista(v['premios']));
  }
}

/// Lo que se cuenta en el dispositivo (una entrada por cuenta): qué sumó cada edición, lo ganado aquí
/// y lo que dijo la nube. Sin red ni pantallas, para probarlo con cualquier fecha.
class ProgresoTemporadas {
  /// «navidad@2026» -> claves de canciones (o días) que ya sumaron.
  final Map<String, Set<String>> cuentas = {};

  /// Ganadas en este dispositivo («navidad@2026» -> segundos).
  final Map<String, int> ganadasAqui = {};

  /// Lo que confirmó la nube.
  List<PremioTemporada> premiosNube = [];

  /// El marco de temporada que eligió la persona (puede no verse si su temporada no está activa).
  String? marcoElegido;

  /// Avisos de Inicio ya cerrados («navidad@2026»).
  final Set<String> bannersCerrados = {};

  /// Las que la nube rechazó (para no insistir).
  final Set<String> rechazadas = {};

  int valor(Temporada t, int edicion) => cuentas['${t.id}@$edicion']?.length ?? 0;

  /// Suma una canción que sonó (20 s o más). Devuelve las insignias recién ganadas.
  List<Temporada> anotar(Map? pista, DateTime cuando) {
    final lima = horaLima(cuando);
    final clave = '${pista?['clave'] ?? ''}';
    final nuevas = <Temporada>[];
    for (final t in calendarioTemporadas) {
      final ed = edicionDe(t, lima);
      if (ed == null || !cuentaPara(t, pista, lima)) continue;
      final k = '${t.id}@$ed';
      final que = t.criterio == CriterioTemporada.dias
          ? _fecha(lima)
          : t.criterio == CriterioTemporada.noche
              // de noche cuentan las escuchas (una canción por noche como mucho)
              ? '${_fecha(lima.hour < 3 ? lima.subtract(const Duration(days: 1)) : lima)}|$clave'
              : clave;
      if (que.isEmpty || que.endsWith('|')) continue;
      final s = cuentas.putIfAbsent(k, () => <String>{});
      if (s.length >= 400) continue;
      s.add(que);
      if (s.length >= t.meta && !ganadasAqui.containsKey(k) && !tieneEdicion(t.id, ed)) {
        ganadasAqui[k] = cuando.millisecondsSinceEpoch ~/ 1000;
        nuevas.add(t);
      }
    }
    return nuevas;
  }

  bool tieneEdicion(String temporada, int edicion) =>
      ganadasAqui.containsKey('$temporada@$edicion') ||
      premiosNube.any((p) => p.temporada == temporada && p.edicion == edicion);

  /// ¿Tiene la insignia de esa temporada (de cualquier año)?
  bool tiene(String temporada) =>
      ganadasAqui.keys.any((k) => k.startsWith('$temporada@')) || premiosNube.any((p) => p.temporada == temporada);

  /// Todas, de la más nueva a la más vieja (la nube y lo ganado aquí, sin repetir).
  List<PremioTemporada> get todas {
    final m = <String, PremioTemporada>{for (final p in premiosNube) p.clave: p};
    for (final e in ganadasAqui.entries) {
      final i = e.key.indexOf('@');
      final t = e.key.substring(0, i);
      final ed = int.tryParse(e.key.substring(i + 1));
      if (ed != null && temporadaPorId.containsKey(t)) m.putIfAbsent(e.key, () => PremioTemporada(t, ed, e.value));
    }
    return m.values.toList()..sort((a, b) => b.ganada != a.ganada ? b.ganada.compareTo(a.ganada) : a.clave.compareTo(b.clave));
  }

  /// Las ganadas aquí que la nube aún no tiene.
  List<String> get porReclamar => [
        for (final k in ganadasAqui.keys)
          if (!premiosNube.any((p) => p.clave == k) && !rechazadas.contains(k)) k,
      ];

  /// El marco que se ve en mi perfil ahora: el elegido, si su temporada está activa y lo tengo.
  String? marcoVisible(DateTime ahora) {
    final m = marcoElegido;
    final t = m == null ? null : temporadaPorId[m];
    if (t == null || !tiene(m!)) return null;
    return edicionDe(t, horaLima(ahora)) != null ? m : null;
  }

  void mezclarNube(Object? r) {
    if (r is! Map) return;
    premiosNube = PremioTemporada.lista(r['premios']);
    final e = '${r['elegido'] ?? ''}';
    marcoElegido = temporadaPorId.containsKey(e) ? e : null;
  }

  Map<String, Object?> aJson() => {
        'version': 1,
        'cuentas': {for (final e in cuentas.entries) e.key: (e.value.toList()..sort())},
        'ganadas': Map.of(ganadasAqui),
        'nube': [for (final p in premiosNube) p.aJson()],
        'marco': marcoElegido,
        'banners': bannersCerrados.toList()..sort(),
        'rechazadas': rechazadas.toList()..sort(),
      };

  void cargar(Object? d) {
    if (d is! Map) return;
    final c = d['cuentas'];
    if (c is Map) {
      for (final e in c.entries) {
        final v = e.value;
        if (v is List) cuentas['${e.key}'] = {for (final x in v) '$x'};
      }
    }
    final g = d['ganadas'];
    if (g is Map) {
      for (final e in g.entries) {
        if (e.value is num) ganadasAqui['${e.key}'] = (e.value as num).toInt();
      }
    }
    premiosNube = PremioTemporada.lista(d['nube']);
    final m = '${d['marco'] ?? ''}';
    marcoElegido = temporadaPorId.containsKey(m) ? m : null;
    final b = d['banners'];
    if (b is List) bannersCerrados.addAll([for (final x in b) '$x']);
    final r = d['rechazadas'];
    if (r is List) rechazadas.addAll([for (final x in r) '$x']);
    // lo de ediciones viejas ya no hace falta contarlo (las ganadas sí se quedan)
    final ahora = DateTime.now().year;
    cuentas.removeWhere((k, _) => (int.tryParse(k.split('@').last) ?? 0) < ahora - 1);
  }
}

// ------------------------------------------------------------ el servicio de la cuenta abierta

/// Las temporadas de la cuenta abierta: cuenta lo que suena (sin tocar el reproductor: solo lo
/// escucha, como el vigía de los logros), guarda en el dispositivo y habla con la nube.
class Temporadas extends ChangeNotifier {
  Temporadas._();
  static final Temporadas i = Temporadas._();

  /// Para las pruebas.
  @visibleForTesting
  factory Temporadas.prueba() => Temporadas._();

  /// El reloj (las pruebas lo cambian).
  DateTime Function() reloj = DateTime.now;

  ProgresoTemporadas progreso = ProgresoTemporadas();

  /// Al ganar una insignia (para el aviso).
  void Function(Temporada t)? alGanar;

  String _cuenta = '';
  Future<dynamic> Function(String nombre, Map<String, dynamic> parametros)? _llamar;
  Listenable? _repro;
  bool Function()? _suena;
  Map<String, dynamic>? Function()? _actual;
  Timer? _tic;
  Timer? _nube;
  Timer? _pronto;
  DateTime? _marca;
  String? _claveActual;
  Map<String, dynamic>? _pendiente;
  double _sonada = 0;
  bool _sincronizando = false;

  /// Una canción suma si sonó al menos esto (igual que los logros).
  static const segundosParaContar = 20;

  bool get conNube => _llamar != null;
  List<Temporada> get activas => temporadasActivas(reloj());

  /// La temporada que decora (la más especial de las activas).
  Temporada? get principal {
    final a = activas;
    return a.isEmpty ? null : a.first;
  }

  int? edicionActiva(Temporada t) => edicionDe(t, horaLima(reloj()));

  /// Mi marco de temporada visible ahora (o null).
  String? get marcoMio => progreso.marcoVisible(reloj());

  Future<void> iniciar(String cuentaId, Sesion? sesion,
      {Listenable? reproductor,
      bool Function()? suena,
      Map<String, dynamic>? Function()? actual,
      Future<dynamic> Function(String, Map<String, dynamic>)? llamar,
      bool leerDisco = true}) async {
    reiniciar();
    _cuenta = cuentaId;
    _llamar = llamar ?? (sesion != null && sesion.acceso.isNotEmpty ? sesion.rpc : null);
    if (leerDisco) {
      try {
        final t = (await SharedPreferences.getInstance()).getString('temporadas_$cuentaId');
        if (t != null) progreso.cargar(jsonDecode(t));
      } catch (_) {}
    }
    _repro = reproductor;
    _suena = suena;
    _actual = actual;
    _marca = reloj();
    reproductor?.addListener(_alReproductor);
    if (reproductor != null) _tic = Timer.periodic(const Duration(seconds: 5), (_) => contar());
    if (_llamar != null) {
      // con Caudal fuera de la vista no se pregunta (nadie lo ve); al ganar una insignia se sube igual
      _nube = Timer.periodic(const Duration(minutes: 10), (_) {
        if (VidaApp.primerPlano.value) unawaited(sincronizar());
      });
      unawaited(Future<void>.delayed(const Duration(seconds: 6), sincronizar));
    }
    notifyListeners();
  }

  void reiniciar() {
    _guardarYa();
    _repro?.removeListener(_alReproductor);
    _tic?.cancel();
    _nube?.cancel();
    _pronto?.cancel();
    _repro = null;
    _suena = _actual = null;
    _llamar = null;
    _cuenta = '';
    _claveActual = null;
    _pendiente = null;
    _sonada = 0;
    progreso = ProgresoTemporadas();
    notifyListeners();
  }

  // ---------------------------------------------------------- lo que suena

  void _alReproductor() {
    final p = _actual?.call();
    final clave = p?['clave'] as String?;
    if (clave != _claveActual) {
      contar();
      _claveActual = clave;
      _pendiente = p;
      _sonada = 0;
    }
  }

  /// Suma el tiempo que sonó desde la última vez (lo llama el temporizador).
  @visibleForTesting
  void contar() {
    final ahora = reloj();
    final antes = _marca ?? ahora;
    _marca = ahora;
    var paso = ahora.difference(antes).inMilliseconds / 1000;
    if (paso > 15) paso = 15; // un salto largo (teléfono dormido) no suma de más
    if (paso <= 0 || !(_suena?.call() ?? false) || _pendiente == null) return;
    _sonada += paso;
    if (_sonada >= segundosParaContar) {
      final p = _pendiente;
      _pendiente = null;
      anotarPista(p, cuando: ahora);
    }
  }

  /// Una canción que sonó: suma para las temporadas activas y avisa de lo ganado.
  List<Temporada> anotarPista(Map? pista, {DateTime? cuando}) {
    if (activas.isEmpty && cuando == null) return const [];
    final nuevas = progreso.anotar(pista, cuando ?? reloj());
    _guardar();
    if (nuevas.isNotEmpty) {
      for (final t in nuevas) {
        alGanar?.call(t);
      }
      notifyListeners();
      _pronto?.cancel();
      _pronto = Timer(const Duration(seconds: 3), () => unawaited(sincronizar()));
    }
    return nuevas;
  }

  // ---------------------------------------------------------- guardado

  Timer? _guardando;
  void _guardar() {
    if (_cuenta.isEmpty) return;
    _guardando?.cancel();
    _guardando = Timer(const Duration(seconds: 2), _guardarYa);
  }

  void _guardarYa() {
    _guardando?.cancel();
    final cuenta = _cuenta;
    if (cuenta.isEmpty) return;
    final datos = jsonEncode(progreso.aJson());
    unawaited(() async {
      try {
        await (await SharedPreferences.getInstance()).setString('temporadas_$cuenta', datos);
      } catch (_) {}
    }());
  }

  // ---------------------------------------------------------- Inicio

  /// La temporada cuyo aviso toca enseñar en Inicio (o null): una vez por temporada y año, hasta
  /// que se cierre.
  Temporada? get bannerPendiente {
    for (final t in activas) {
      final ed = edicionActiva(t);
      if (ed != null && !progreso.bannersCerrados.contains('${t.id}@$ed')) return t;
    }
    return null;
  }

  void cerrarBanner(Temporada t) {
    final ed = edicionActiva(t);
    if (ed == null) return;
    progreso.bannersCerrados.add('${t.id}@$ed');
    _guardar();
    notifyListeners();
  }

  // ---------------------------------------------------------- la nube

  /// Lee lo de la nube y reclama lo ganado aquí. Sin red no pasa nada (se intenta más tarde).
  Future<void> sincronizar() async {
    final llamar = _llamar;
    if (llamar == null || _sincronizando) return;
    _sincronizando = true;
    var cambio = false;
    try {
      try {
        final r = await llamar('temporada_mias', {});
        if (r is Map) {
          progreso.mezclarNube(r);
          cambio = true;
        }
      } on SinConexion {
        return;
      } catch (_) {
        // la nube aún no tiene temporadas.sql: todo sigue en el dispositivo
        return;
      }
      final hoy = horaLima(reloj());
      for (final k in progreso.porReclamar) {
        final i = k.indexOf('@');
        final t = temporadaPorId[k.substring(0, i)];
        final ed = int.tryParse(k.substring(i + 1));
        if (t == null || ed == null) continue;
        if (edicionReclamable(t, hoy) != ed) {
          progreso.rechazadas.add(k); // ya pasó: se queda como recuerdo solo en este equipo
          continue;
        }
        try {
          final r = await llamar('temporada_reclamar', {'p_temporada': t.id, 'p_progreso': progreso.valor(t, ed)});
          progreso.mezclarNube(r);
        } on SinConexion {
          break;
        } on ErrorNube {
          progreso.rechazadas.add(k);
        }
      }
      // San Valentín lo comprueba el servidor: mientras dura, se pregunta si ya hay una dedicatoria
      final sv = temporadaPorId['san_valentin']!;
      final ed = edicionReclamable(sv, hoy);
      if (ed != null && !progreso.tieneEdicion(sv.id, ed)) {
        try {
          final r = await llamar('temporada_reclamar', {'p_temporada': sv.id, 'p_progreso': 1});
          progreso.mezclarNube(r);
          if (progreso.tieneEdicion(sv.id, ed)) alGanar?.call(sv);
        } catch (_) {}
      }
    } finally {
      _sincronizando = false;
      if (cambio) {
        _guardar();
        notifyListeners();
      }
    }
  }

  /// Pone (o quita, con null) mi marco de temporada. Devuelve el error para enseñarlo, o null.
  Future<String?> elegirMarco(String? temporada) async {
    final llamar = _llamar;
    if (llamar == null) return 'Necesitas iniciar sesión con internet para ponerte un marco.';
    if (temporada != null) {
      final t = temporadaPorId[temporada];
      if (t == null) return 'Ese marco no existe.';
      if (edicionActiva(t) == null) return 'Este marco solo se puede poner durante ${t.nombre}.';
      if (!progreso.tiene(temporada)) return 'Primero gana la insignia «${t.insignia}».';
      // si se ganó aquí y la nube aún no lo sabe, primero se reclama
      if (!progreso.premiosNube.any((p) => p.temporada == temporada)) await sincronizar();
    }
    try {
      progreso.mezclarNube(await llamar('temporada_elegir_marco', {'p_marco': temporada}));
      _guardar();
      notifyListeners();
      return null;
    } on SinConexion {
      return 'Sin internet. Prueba de nuevo en un momento.';
    } on ErrorNube catch (e) {
      // el servidor explica qué pasa («Este marco solo se puede poner durante su temporada.»)
      return e.mensaje.trim().isNotEmpty ? e.mensaje : 'No se pudo poner el marco. Prueba de nuevo en un momento.';
    } catch (_) {
      return 'No se pudo poner el marco. Prueba de nuevo en un momento.';
    }
  }

  /// El marco puesto y las insignias de otra persona (null si no se puede ver o sin red).
  Future<TemporadaDe?> de(String usuario) async {
    final llamar = _llamar;
    if (llamar == null || usuario.trim().isEmpty) return null;
    try {
      return TemporadaDe.desde(await llamar('temporada_de', {'p_usuario': usuario.trim().replaceFirst('@', '').toLowerCase()}));
    } catch (_) {
      return null;
    }
  }
}
