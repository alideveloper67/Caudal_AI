/// Listas inteligentes: reglas que se actualizan solas («BPM entre 120 y 128, sin escuchar en 30
/// días, que me gusten»). Mismas reglas y mismos nombres que Caudal Escritorio
/// (escritorio/descargador/listas_inteligentes.py).
///
/// Una lista es un mapa:
///     {"id": uuid, "nombre", "modo": "todas"|"alguna", "reglas": [{"campo", "op", "valor"}],
///      "orden": {"campo", "sentido": "asc"|"desc"}, "limite": 0 (sin límite), "creada", "editada"}
///
/// Se guardan en este teléfono (estado «listas_inteligentes» de la colección) y no viajan a la
/// nube: la tabla `guardados` de la nube solo acepta álbum, lista y artista.
library;

import 'dart:math';

import 'coleccion.dart';
import 'generos.dart' show generos;
import 'huella_acustica.dart' show plano;
import 'rasgos_biblioteca.dart';

const claveEstadoListas = 'listas_inteligentes';
const _dia = 86400.0;

/// campo -> (texto, tipo). Tipos: bool, texto, opcion, numero, dias.
const camposListas = <String, (String, String)>{
  'me_gusta': ('Me gusta', 'bool'),
  'descargada': ('Descargada', 'bool'),
  'artista': ('Artista', 'texto'),
  'titulo': ('Título', 'texto'),
  'genero': ('Género', 'opcion'),
  'animo': ('Ánimo', 'opcion'),
  'bpm': ('Tempo (BPM)', 'numero'),
  'tonalidad': ('Tonalidad (Camelot)', 'texto'),
  'energia': ('Energía (%)', 'numero'),
  'reproducciones': ('Veces escuchada', 'numero'),
  'ultima_escucha': ('Última escucha', 'dias'),
  'agregada': ('Añadida', 'dias'),
  'duracion': ('Duración (min)', 'numero'),
  'fuente': ('De dónde viene', 'opcion'),
};

const ordenCampos = [
  'me_gusta', 'descargada', 'artista', 'titulo', 'genero', 'animo', 'bpm', 'tonalidad',
  'energia', 'reproducciones', 'ultima_escucha', 'agregada', 'duracion', 'fuente',
];

/// tipo -> [(op, texto)].
const operadores = <String, List<(String, String)>>{
  'bool': [('es', 'es'), ('no_es', 'no es')],
  'texto': [('contiene', 'contiene'), ('no_contiene', 'no contiene'), ('es', 'es'), ('no_es', 'no es')],
  'opcion': [('es', 'es'), ('no_es', 'no es')],
  'numero': [('entre', 'entre'), ('mayor', 'más de'), ('menor', 'menos de')],
  'dias': [('hace_mas', 'hace más de (días)'), ('hace_menos', 'en los últimos (días)'), ('nunca', 'nunca')],
};

const animosListas = [('triste', 'Triste'), ('fiesta', 'Fiesta'), ('romantica', 'Romántica'), ('', 'Sin ánimo claro')];

const ordenesListas = [
  ('agregada', 'Añadida'), ('titulo', 'Título'), ('artista', 'Artista'), ('bpm', 'Tempo (BPM)'),
  ('energia', 'Energía'), ('reproducciones', 'Veces escuchada'), ('ultima_escucha', 'Última escucha'),
  ('duracion', 'Duración'), ('azar', 'Al azar'),
];

String _capital(String t) => t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);

/// [(valor, texto)] de un campo de tipo opción.
List<(String, String)> opcionesDe(String campo) {
  if (campo == 'genero') {
    const nombres = {
      'urbano': 'Urbano / reguetón', 'hiphop': 'Hip hop / rap', 'electronica': 'Electrónica',
      'folclore': 'Folclore', 'clasica': 'Clásica / jazz', 'kpop': 'K-pop', 'regional': 'Regional mexicano',
    };
    return [for (final g in generos.keys) (g, nombres[g] ?? _capital(g))];
  }
  if (campo == 'animo') return animosListas;
  if (campo == 'fuente') return fuentes;
  return const [];
}

double _ahora() => DateTime.now().millisecondsSinceEpoch / 1000.0;

Json nuevaListaInteligente([String nombre = 'Lista inteligente']) {
  final ahora = _ahora();
  return {
    'id': nuevoUuid(),
    'nombre': nombre,
    'modo': 'todas',
    'reglas': [
      {'campo': 'me_gusta', 'op': 'es', 'valor': true},
    ],
    'orden': {'campo': 'agregada', 'sentido': 'desc'},
    'limite': 0,
    'creada': ahora,
    'editada': ahora,
  };
}

// ================================================================ reglas

String _bajo(Object? t) => plano('${t ?? ''}').trim();

double _aNumero(Object? v) {
  if (v is num) return v.toDouble();
  final d = double.tryParse('${v ?? ''}'.trim().replaceAll(',', '.'));
  if (d == null) throw const FormatException('no es un número');
  return d;
}

/// (mín, máx) de un valor «entre»: [a, b] o «a-b».
(double, double) rangoDe(Object? valor) {
  Object? a, b;
  if (valor is List && valor.length == 2) {
    a = valor[0];
    b = valor[1];
  } else if (valor is String && valor.contains('-')) {
    final i = valor.indexOf('-');
    a = valor.substring(0, i);
    b = valor.substring(i + 1);
  } else {
    a = b = valor;
  }
  final x = _aNumero(a), y = _aNumero(b);
  return x <= y ? (x, y) : (y, x);
}

double? _numeroDe(String campo, Json r) {
  final v = r[campo];
  if (v == null) return null;
  final x = (v as num).toDouble();
  if (campo == 'energia') return x * 100.0; // se escribe en %, se guarda de 0 a 1
  if (campo == 'duracion') return x / 60.0; // se escribe en minutos
  return x;
}

bool reglaValida(Json regla) {
  final campo = regla['campo'], op = regla['op'];
  final def = camposListas[campo];
  if (def == null) return false;
  final tipo = def.$2;
  if (!operadores[tipo]!.any((o) => o.$1 == op)) return false;
  final v = regla['valor'];
  try {
    if (tipo == 'numero') {
      op == 'entre' ? rangoDe(v) : _aNumero(v);
    } else if (tipo == 'dias' && op != 'nunca') {
      _aNumero(v);
    }
  } on FormatException {
    return false;
  }
  return true;
}

bool _verdadero(Object? v) => !(v == false || v == 0 || v == '0' || v == 'no' || v == 'false' || v == null);

/// ¿La canción con rasgos [r] cumple la regla? Lo que no se sabe (sin tempo medido, sin
/// género…) no cumple una regla positiva y sí una negativa («no es», «no contiene»).
bool cumple(Json regla, Json r, {double? ahora}) {
  if (!reglaValida(regla)) return true; // una regla a medio escribir no filtra nada
  final t = ahora ?? _ahora();
  final campo = '${regla['campo']}', op = '${regla['op']}';
  final v = regla['valor'];
  final tipo = camposListas[campo]!.$2;
  if (tipo == 'bool') {
    final quiero = _verdadero(v);
    final actual = r[campo] == true;
    return op == 'es' ? actual == quiero : actual != quiero;
  }
  if (tipo == 'texto' || tipo == 'opcion') {
    final actual = _bajo(r[campo] ?? '');
    final buscado = _bajo(v ?? '');
    if (op == 'contiene') return buscado.isNotEmpty && actual.contains(buscado);
    if (op == 'no_contiene') return buscado.isEmpty || !actual.contains(buscado);
    if (op == 'es') return actual == buscado;
    return actual != buscado;
  }
  if (tipo == 'numero') {
    final x = _numeroDe(campo, r);
    if (x == null) return false;
    if (op == 'entre') {
      final (a, b) = rangoDe(v);
      return a <= x && x <= b;
    }
    if (op == 'mayor') return x > _aNumero(v);
    return x < _aNumero(v);
  }
  // días
  final fecha = r[campo] as num?;
  final hay = fecha != null && fecha != 0;
  if (op == 'nunca') return !hay;
  final dias = _aNumero(v);
  if (op == 'hace_mas') return !hay || (t - fecha) > dias * _dia;
  return hay && (t - fecha) <= dias * _dia;
}

List<Json> _reglas(Json definicion) => [
      for (final x in (definicion['reglas'] as List?) ?? const [])
        if (x is Map) Map<String, dynamic>.from(x),
    ];

bool coincide(Json definicion, Json r, {double? ahora}) {
  final reglas = _reglas(definicion).where(reglaValida).toList();
  if (reglas.isEmpty) return true;
  return definicion['modo'] == 'alguna'
      ? reglas.any((x) => cumple(x, r, ahora: ahora))
      : reglas.every((x) => cumple(x, r, ahora: ahora));
}

(int, Object) _claveOrden(String campo, Json r) {
  final v = r[campo];
  if (campo == 'titulo' || campo == 'artista') return (0, _bajo(v ?? ''));
  if (v == null) return (1, 0); // lo que no se sabe, al final
  if (v is bool) return (0, v ? 1.0 : 0.0);
  return (0, (v as num).toDouble());
}

int _semilla(String t) {
  var h = 0;
  for (final c in t.codeUnits) {
    h = (h * 31 + c) & 0x3fffffff;
  }
  return h;
}

/// Ordena [(pista, rasgos)]. Lo desconocido (sin tempo, sin escuchas) va siempre al final.
List<(Json, Json)> ordenarPares(List<(Json, Json)> pares,
    {String campo = 'agregada', String sentido = 'desc', String? semilla}) {
  if (campo == 'azar') {
    // el orden al azar cambia cada día (antes la semilla era solo el id de la lista: el mismo orden para
    // siempre); el mismo día se mantiene, para que no se reordene mientras la escuchas
    final hoy = DateTime.now();
    final dia = '${hoy.year}${hoy.month}${hoy.day}';
    final rng = Random(_semilla(semilla == null ? dia : '$semilla|$dia'));
    return List.of(pares)..shuffle(rng);
  }
  final conocidos = [for (final x in pares) if (_claveOrden(campo, x.$2).$1 == 0) x];
  final sinDato = [for (final x in pares) if (_claveOrden(campo, x.$2).$1 == 1) x];
  int cmp((Json, Json) a, (Json, Json) b) {
    final va = _claveOrden(campo, a.$2).$2, vb = _claveOrden(campo, b.$2).$2;
    final c = va is String ? va.compareTo(vb as String) : (va as double).compareTo(vb as double);
    return sentido == 'desc' ? -c : c;
  }

  _ordenEstable(conocidos, cmp);
  return [...conocidos, ...sinDato];
}

/// Orden estable (como el sort de Python): a igual clave se conserva el orden de llegada.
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

/// Las canciones de la lista, ya ordenadas y cortadas: [(pista, rasgos)].
List<(Json, Json)> evaluar(Json definicion, List<(Json, Json)> pares, {double? ahora}) {
  final t = ahora ?? _ahora();
  var dentro = [for (final x in pares) if (coincide(definicion, x.$2, ahora: t)) x];
  final orden = definicion['orden'] is Map ? definicion['orden'] as Map : const {};
  dentro = ordenarPares(dentro,
      campo: '${orden['campo'] ?? 'agregada'}',
      sentido: '${orden['sentido'] ?? 'desc'}',
      semilla: definicion['id'] as String?);
  final limite = (definicion['limite'] as num?)?.toInt() ?? 0;
  return limite > 0 && dentro.length > limite ? dentro.sublist(0, limite) : dentro;
}

/// Cuántas entran (sin límite): lo que se enseña mientras se escriben las reglas.
int contar(Json definicion, List<(Json, Json)> pares, {double? ahora}) {
  final t = ahora ?? _ahora();
  return pares.where((x) => coincide(definicion, x.$2, ahora: t)).length;
}

String _n(Object? v) {
  double f;
  try {
    f = _aNumero(v);
  } on FormatException {
    return '$v';
  }
  if (f == f.truncateToDouble()) return '${f.toInt()}';
  return '$f';
}

/// Las reglas en una frase corta («Me gusta: sí · Tempo (BPM) entre 120 y 128»).
String describir(Json definicion) {
  final partes = <String>[];
  for (final x in _reglas(definicion)) {
    if (!reglaValida(x)) continue;
    final (texto, tipo) = camposListas[x['campo']]!;
    final op = operadores[tipo]!.firstWhere((o) => o.$1 == x['op']).$2;
    Object? v = x['valor'];
    if (tipo == 'bool') {
      final si = !(v == false || v == 0 || v == null);
      partes.add(x['op'] == 'es' ? '$texto: ${si ? 'sí' : 'no'}' : '$texto: ${si ? 'no' : 'sí'}');
      continue;
    }
    if (tipo == 'opcion') {
      v = opcionesDe('${x['campo']}').where((o) => o.$1 == v).map((o) => o.$2).firstOrNull ?? v;
    }
    if (tipo == 'numero' && x['op'] == 'entre') {
      final (a, b) = rangoDe(v);
      partes.add('$texto entre ${_n(a)} y ${_n(b)}');
      continue;
    }
    if (tipo == 'dias') {
      if (x['op'] == 'nunca') {
        partes.add('$texto: nunca');
      } else if (x['op'] == 'hace_mas') {
        partes.add('$texto hace más de ${_n(v)} días');
      } else {
        partes.add('$texto en los últimos ${_n(v)} días');
      }
      continue;
    }
    partes.add('$texto $op ${tipo == 'numero' ? _n(v) : v}');
  }
  final union = definicion['modo'] != 'alguna' ? ' · ' : ' o ';
  return partes.isEmpty ? 'Todas tus canciones' : partes.join(union);
}

/// Plantillas para empezar: (nombre, modo, reglas).
List<(String, String, List<Json>)> ejemplosListas() => [
      ('Para entrenar', 'todas', [
        {'campo': 'bpm', 'op': 'entre', 'valor': [120, 128]},
        {'campo': 'ultima_escucha', 'op': 'hace_mas', 'valor': 30},
        {'campo': 'me_gusta', 'op': 'es', 'valor': true},
      ]),
      ('Olvidadas que te gustan', 'todas', [
        {'campo': 'me_gusta', 'op': 'es', 'valor': true},
        {'campo': 'ultima_escucha', 'op': 'hace_mas', 'valor': 90},
      ]),
      ('Nunca escuchadas', 'todas', [
        {'campo': 'reproducciones', 'op': 'menor', 'valor': 1},
      ]),
      ('Calmadas en tu teléfono', 'todas', [
        {'campo': 'descargada', 'op': 'es', 'valor': true},
        {'campo': 'energia', 'op': 'menor', 'valor': 40},
      ]),
    ];

// ================================================================ guardar (viajan con la cuenta)

/// Tipo en la tabla «guardados» (se sincroniza: la lista creada en la PC aparece en el teléfono y al revés).
const tipoListaInteligente = 'lista_inteligente';

/// Guarda y lee las listas inteligentes. Desde el 02/12/2026 viven en «guardados»; las que había solo en
/// este teléfono (estado [claveEstadoListas]) se pasan solas la primera vez. Igual que escritorio.
class ListasInteligentes {
  ListasInteligentes(this.col);
  final Coleccion col;

  Future<void> _migrar() async {
    final viejas = await col.estado(claveEstadoListas);
    if (viejas is! List || viejas.isEmpty) return;
    for (final d in viejas) {
      if (d is Map && '${d['id'] ?? ''}'.isNotEmpty && !col.guardado(tipoListaInteligente, '${d['id']}')) {
        await col.guardar({...Map<String, dynamic>.from(d), 'tipo': tipoListaInteligente});
      }
    }
    await col.guardarEstado(claveEstadoListas, []);
  }

  static Json _limpia(Map d) => {for (final e in d.entries) if (e.key != 'tipo') '${e.key}': e.value};

  static num _orden(Json d) => (d['creada'] ?? d['editada'] ?? 0) is num ? (d['creada'] ?? d['editada'] ?? 0) as num : 0;

  Future<List<Json>> todas() async {
    await _migrar();
    final salida = [
      for (final d in await col.guardados(tipoListaInteligente))
        if ('${d['id'] ?? ''}'.isNotEmpty) _limpia(d),
    ];
    salida.sort((a, b) => _orden(a).compareTo(_orden(b)));
    return salida;
  }

  Future<Json?> una(String id) async => (await todas()).where((d) => d['id'] == id).firstOrNull;

  Future<Json> guardar(Json definicion) async {
    final nombre = '${definicion['nombre'] ?? ''}'.trim();
    if (nombre.isEmpty) throw const FormatException('La lista necesita un nombre.');
    final ahora = _ahora();
    final d = {..._limpia(definicion), 'nombre': nombre, 'editada': ahora};
    d.putIfAbsent('creada', () => ahora);
    await col.guardar({...d, 'tipo': tipoListaInteligente});
    return d;
  }

  Future<void> borrar(String id) => col.olvidar(tipoListaInteligente, id);

  /// Las canciones de una lista inteligente, ahora mismo.
  Future<List<Json>> pistasDe(Json definicion) async =>
      [for (final (p, _) in evaluar(definicion, await biblioteca(col))) p];
}
