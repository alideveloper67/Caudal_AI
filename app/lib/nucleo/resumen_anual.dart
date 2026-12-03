import 'dart:math';

import 'coleccion.dart';
import 'mixes.dart';
import 'recomendador.dart';

/// «Tu año en Caudal»: todo sale de las escuchas guardadas en el teléfono, sin red.
/// La cuenta es pura (recibe la lista y devuelve un modelo) para poder probarla.
///
/// Es la misma cuenta que la versión de escritorio (escritorio/descargador/resumen_anual.py):
/// mismos umbrales, mismos tipos de oyente, mismas estaciones y mismos capítulos.

/// Un puesto del resumen: una canción o un artista con lo que sonó.
class PuestoAnual {
  const PuestoAnual({
    required this.nombre,
    this.detalle = '',
    this.miniatura = '',
    this.escuchas = 0,
    this.minutos = 0,
    this.clave = '',
  });

  final String nombre;

  /// El artista, si el puesto es una canción.
  final String detalle;
  final String miniatura;
  final int escuchas;
  final int minutos;

  /// La clave de la canción (vacía en los artistas).
  final String clave;
}

/// Una canción en un momento: tu primera escucha o la que más repetiste en un día.
class MomentoAnual {
  const MomentoAnual({required this.cancion, required this.fecha, this.hora = ''});
  final PuestoAnual cancion;
  final DateTime fecha;

  /// «09:05» (solo en la primera escucha).
  final String hora;

  String get texto => textoFecha(fecha);
}

/// Una estación del año con la canción que más sonó en ella.
class EstacionAnual {
  const EstacionAnual({required this.clave, required this.nombre, required this.meses, required this.escuchas, required this.cancion});
  final String clave;
  final String nombre;
  final List<int> meses;
  final int escuchas;
  final PuestoAnual cancion;
}

/// Los artistas nuevos del año. En el primer año con Caudal todos lo son.
class DescubiertosAnual {
  const DescubiertosAnual({this.total = 0, this.primerAnio = true, this.artistas = const []});
  final int total;
  final bool primerAnio;
  final List<PuestoAnual> artistas;
}

/// Los conteos crudos que deciden el tipo de oyente.
class CrudoAnual {
  const CrudoAnual({
    this.escuchas = 0,
    this.cancionesDistintas = 0,
    this.artistasDistintos = 0,
    this.escuchasArtistaTop = 0,
    this.escuchasNoche = 0,
    this.escuchasManana = 0,
    this.artistasNuevos = 0,
    this.huboAntes = false,
    this.diasConMusica = 0,
    this.diasSpan = 0,
    this.clasificadas = 0,
    this.animoTriste = 0,
    this.animoFiesta = 0,
    this.animoRomantica = 0,
  });

  final int escuchas;
  final int cancionesDistintas;
  final int artistasDistintos;
  final int escuchasArtistaTop;
  final int escuchasNoche;
  final int escuchasManana;
  final int artistasNuevos;
  final bool huboAntes;
  final int diasConMusica;
  final int diasSpan;
  final int clasificadas;
  final int animoTriste;
  final int animoFiesta;
  final int animoRomantica;
}

/// Tu tipo de oyente del año.
class TipoOyente {
  const TipoOyente({required this.clave, required this.nombre, required this.descripcion, this.puntaje = 0, this.senales = const []});
  final String clave;
  final String nombre;
  final String descripcion;
  final double puntaje;

  /// Hasta tres cifras que lo explican («62 % de noche»).
  final List<String> senales;
}

class ResumenAnual {
  const ResumenAnual({
    required this.anio,
    required this.escuchas,
    required this.minutos,
    required this.diasConMusica,
    required this.rachaMasLarga,
    this.cancionTop,
    this.artistaTop,
    this.topArtistas = const [],
    this.animos = const {},
    this.animoDominante = '',
    this.animoPorcentaje = 0,
    this.diaTop,
    this.minutosDiaTop = 0,
    this.escuchasDiaTop = 0,
    this.artistasDistintos = 0,
    this.cancionesDistintas = 0,
    this.region = regionPorDefecto,
    this.porMes = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.mesTop = 0,
    this.topCanciones = const [],
    this.topPistas = const [],
    this.topPistasVeces = const [],
    this.estaciones = const [],
    this.tipo = tipoPorDefecto,
    this.crudo = const CrudoAnual(),
    this.primera,
    this.repetidaDia,
    this.descubiertos = const DescubiertosAnual(),
    this.horasSemana = const [],
    this.animosMes = const [],
    this.animoEvolucion = false,
    this.artistasMinutos = const [],
  });

  /// Con menos que esto el resumen no dice nada interesante: se avisa con cariño.
  static const escuchasMinimas = 20;
  static const diasMinimos = 3;

  final int anio;
  final int escuchas;
  final int minutos;
  final int diasConMusica;
  final int rachaMasLarga;
  final PuestoAnual? cancionTop;
  final PuestoAnual? artistaTop;
  final List<PuestoAnual> topArtistas;

  /// Escuchas por ánimo (`triste`, `fiesta`, `romantica`).
  final Map<String, int> animos;

  /// El ánimo que más se repite ('' si el título casi nunca lo dice).
  final String animoDominante;
  final int animoPorcentaje;
  final DateTime? diaTop;
  final int minutosDiaTop;
  final int escuchasDiaTop;
  final int artistasDistintos;
  final int cancionesDistintas;

  /// El país del catálogo (de él sale el hemisferio de las estaciones).
  final String region;

  /// Minutos de cada mes (enero = 0).
  final List<int> porMes;

  /// El mes con más escuchas (1-12; 0 si no hay).
  final int mesTop;
  final List<PuestoAnual> topCanciones;

  /// Las 25 canciones más escuchadas tal cual (para «Tu año mezclado») y cuántas veces sonó cada una.
  final List<Json> topPistas;
  final List<int> topPistasVeces;
  final List<EstacionAnual> estaciones;
  final TipoOyente tipo;
  final CrudoAnual crudo;

  // edición de donadores
  final MomentoAnual? primera;
  final MomentoAnual? repetidaDia;
  final DescubiertosAnual descubiertos;

  /// Minutos por día de la semana (lunes = 0) y hora (0-23).
  final List<List<int>> horasSemana;

  /// Por mes: escuchas de cada ánimo.
  final List<Map<String, int>> animosMes;
  final bool animoEvolucion;

  /// Para «El año de Caudal» (solo si eliges compartirlo): tus 50 artistas con sus minutos.
  final List<PuestoAnual> artistasMinutos;

  bool get vacio => escuchas == 0;
  bool get suficiente => escuchas >= escuchasMinimas && diasConMusica >= diasMinimos;
  String get hemisferioTexto => hemisferio(region);

  int get horas => (minutos / 60).floor();

  /// El ánimo en palabras.
  String get animoTexto => switch (animoDominante) {
        'triste' => 'melancólico',
        'fiesta' => 'fiestero',
        'romantica' => 'romántico',
        _ => '',
      };

  /// Una frase para la tarjeta del ánimo.
  String get animoFrase => switch (animoDominante) {
        'triste' => 'Este año le diste mucho espacio a las canciones tristes. A veces la música acompaña más que nadie.',
        'fiesta' => 'Tu año sonó a fiesta: ritmo, baile y buena energía.',
        'romantica' => 'Tu año fue de canciones de amor y corazón.',
        _ => 'Tu música de este año no se deja encasillar: escuchaste de todo.',
      };

  /// Calcula el resumen del año [anio] (por defecto el de [ahora]). El historial puede traer
  /// escuchas de antes del año: solo sirven para saber qué artistas son nuevos.
  static ResumenAnual calcular(List<Escucha> historial, {int? anio, DateTime? ahora, String region = regionPorDefecto}) {
    final hoy = ahora ?? DateTime.now();
    final y = anio ?? anioDelResumen(hoy);
    final reg = region.trim().isEmpty ? regionPorDefecto : region.trim().toUpperCase();
    final validas = [for (final e in historial) if (e.clave.isNotEmpty) e];
    final antes = [for (final e in validas) if (e.fecha.year < y) e];
    final del = [for (final e in validas) if (e.fecha.year == y) e]..sort((a, b) => a.fecha.compareTo(b.fecha));
    if (del.isEmpty) {
      return ResumenAnual(anio: y, escuchas: 0, minutos: 0, diasConMusica: 0, rachaMasLarga: 0, region: reg,
          descubiertos: DescubiertosAnual(primerAnio: antes.isEmpty));
    }
    final artistasAntes = <String>{for (final e in antes) for (final a in e.artistas) a.clave};

    var segundos = 0;
    final porCancion = <String, _Cuenta>{};
    final porArtista = <String, _Cuenta>{};
    final porDia = <int, int>{}; // escuchas por día
    final segDia = <int, int>{};
    final porMesN = <int, int>{};
    final segMes = List<int>.filled(12, 0);
    final animos = <String, int>{};
    final animosMes = [for (var i = 0; i < 12; i++) <String, int>{'triste': 0, 'fiesta': 0, 'romantica': 0}];
    final horas = [for (var i = 0; i < 7; i++) List<int>.filled(24, 0)];
    final porDiaCancion = <(int, String), int>{};
    var noche = 0, manana = 0;
    for (final e in del) {
      final f = e.fecha;
      final s = e.segundos;
      segundos += s;
      final c = porCancion.putIfAbsent(e.clave, () => _Cuenta(e.pista));
      c.escuchas++;
      c.segundos += s;
      final arts = e.artistas;
      if (arts.isNotEmpty) {
        final a = arts.first;
        final x = porArtista.putIfAbsent(a.clave, () => _Cuenta(e.pista, nombre: a.nombre));
        x.escuchas++;
        x.segundos += s;
      }
      final dia = _numeroDeDia(f);
      porDia[dia] = (porDia[dia] ?? 0) + 1;
      segDia[dia] = (segDia[dia] ?? 0) + s;
      porMesN[f.month] = (porMesN[f.month] ?? 0) + 1;
      segMes[f.month - 1] += s;
      horas[f.weekday - 1][f.hour] += s;
      porDiaCancion[(dia, e.clave)] = (porDiaCancion[(dia, e.clave)] ?? 0) + 1;
      if (f.hour >= 22 || f.hour < 5) {
        noche++;
      } else if (f.hour >= 5 && f.hour < 11) {
        manana++;
      }
      final animo = Rasgos.animoDe('${_titulo(e.pista)} ${_artistaVisible(e.pista)}');
      if (animo.isNotEmpty) {
        animos[animo] = (animos[animo] ?? 0) + 1;
        animosMes[f.month - 1][animo] = (animosMes[f.month - 1][animo] ?? 0) + 1;
      }
    }

    int ordenCancion(_Cuenta a, _Cuenta b) {
      if (a.escuchas != b.escuchas) return b.escuchas - a.escuchas;
      if (a.segundos != b.segundos) return b.segundos - a.segundos;
      return _titulo(a.pista).toLowerCase().compareTo(_titulo(b.pista).toLowerCase());
    }

    int ordenArtista(_Cuenta a, _Cuenta b) {
      if (a.escuchas != b.escuchas) return b.escuchas - a.escuchas;
      return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
    }

    final canciones = porCancion.values.toList()..sort(ordenCancion);
    final artistas = porArtista.values.toList()..sort(ordenArtista);

    PuestoAnual artistaPuesto(_Cuenta c) =>
        PuestoAnual(nombre: c.nombre, miniatura: '${c.pista['miniatura'] ?? ''}', escuchas: c.escuchas, minutos: (c.segundos / 60).round());

    // el día con más escuchas (empate: el primero)
    var diaMax = -1, nMax = -1;
    porDia.forEach((d, n) {
      if (n > nMax || (n == nMax && d < diaMax)) {
        diaMax = d;
        nMax = n;
      }
    });
    var mesTop = 0, mesN = -1;
    porMesN.forEach((m, n) {
      if (n > mesN || (n == mesN && m < mesTop)) {
        mesTop = m;
        mesN = n;
      }
    });

    // el ánimo dominante, si hay suficientes títulos que lo digan
    final conAnimo = animos.values.fold<int>(0, (a, b) => a + b);
    var dominante = '';
    var pct = 0;
    // misma regla que la PC: 3 títulos con ánimo y 5 escuchas; los empates, por nombre
    if (conAnimo >= 3 && del.length >= 5) {
      final mejor = animos.entries.reduce((a, b) => b.value > a.value || (b.value == a.value && b.key.compareTo(a.key) < 0) ? b : a);
      dominante = mejor.key;
      pct = (mejor.value * 100 / conAnimo).round();
    }

    // estaciones: la canción que más sonó en cada una (según el hemisferio)
    final estaciones = <EstacionAnual>[];
    for (final (clave, nombre, meses) in estacionesDe(reg)) {
      final cuenta = <String, _Cuenta>{};
      var n = 0;
      for (final e in del) {
        if (!meses.contains(e.fecha.month)) continue;
        final c = cuenta.putIfAbsent(e.clave, () => _Cuenta(porCancion[e.clave]!.pista));
        c.escuchas++;
        c.segundos += e.segundos;
        n++;
      }
      if (n == 0) continue;
      final mejor = (cuenta.values.toList()..sort(ordenCancion)).first;
      estaciones.add(EstacionAnual(clave: clave, nombre: nombre, meses: meses, escuchas: n, cancion: _cancion(mejor.pista, mejor.escuchas, mejor.segundos)));
    }

    // la canción que más repetiste en un solo día (desde 3 veces)
    MomentoAnual? repetida;
    if (porDiaCancion.isNotEmpty) {
      final lista = porDiaCancion.entries.toList()
        ..sort((a, b) {
          if (a.value != b.value) return b.value - a.value;
          if (a.key.$1 != b.key.$1) return a.key.$1 - b.key.$1;
          return _titulo(porCancion[a.key.$2]!.pista).toLowerCase().compareTo(_titulo(porCancion[b.key.$2]!.pista).toLowerCase());
        });
      final m = lista.first;
      if (m.value >= 3) {
        repetida = MomentoAnual(cancion: _cancion(porCancion[m.key.$2]!.pista, m.value, 0), fecha: _deNumero(m.key.$1));
      }
    }

    final e0 = del.first;
    final primera = MomentoAnual(
      cancion: _cancion(e0.pista, porCancion[e0.clave]!.escuchas, 0),
      fecha: e0.fecha,
      hora: '${e0.fecha.hour.toString().padLeft(2, '0')}:${e0.fecha.minute.toString().padLeft(2, '0')}',
    );

    final huboAntes = antes.isNotEmpty;
    final nuevos = [
      for (final e in porArtista.entries)
        if (!huboAntes || !artistasAntes.contains(e.key)) e.value
    ]..sort(ordenArtista);
    final descubiertos = DescubiertosAnual(
        total: nuevos.length, primerAnio: !huboAntes, artistas: [for (final a in nuevos.take(6)) artistaPuesto(a)]);

    final diasConMusica = porDia.length;
    final primerDia = porDia.keys.reduce(min);
    final ultimoDia = porDia.keys.reduce(max);
    var fin = hoy.year == y ? min(_numeroDeDia(hoy), _numeroDeDia(DateTime(y, 12, 31))) : _numeroDeDia(DateTime(y, 12, 31));
    fin = max(fin, ultimoDia);
    final diasSpan = fin - primerDia + 1;

    final crudo = CrudoAnual(
      escuchas: del.length,
      cancionesDistintas: porCancion.length,
      artistasDistintos: porArtista.length,
      escuchasArtistaTop: artistas.isEmpty ? 0 : artistas.first.escuchas,
      escuchasNoche: noche,
      escuchasManana: manana,
      artistasNuevos: nuevos.length,
      huboAntes: huboAntes,
      diasConMusica: diasConMusica,
      diasSpan: diasSpan,
      clasificadas: conAnimo,
      animoTriste: animos['triste'] ?? 0,
      animoFiesta: animos['fiesta'] ?? 0,
      animoRomantica: animos['romantica'] ?? 0,
    );
    final mesesConAnimo = animosMes.where((m) => m.values.fold<int>(0, (a, b) => a + b) > 0).length;
    final porMinutos = porArtista.values.toList()
      ..sort((a, b) {
        if (a.segundos != b.segundos) return b.segundos - a.segundos;
        return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
      });

    return ResumenAnual(
      anio: y,
      escuchas: del.length,
      minutos: (segundos / 60).round(),
      diasConMusica: diasConMusica,
      rachaMasLarga: _rachaMasLarga(porDia.keys),
      cancionTop: canciones.isEmpty ? null : _cancion(canciones.first.pista, canciones.first.escuchas, canciones.first.segundos),
      artistaTop: artistas.isEmpty ? null : artistaPuesto(artistas.first),
      topArtistas: [for (final a in artistas.take(5)) artistaPuesto(a)],
      animos: animos,
      animoDominante: dominante,
      animoPorcentaje: pct,
      diaTop: diaMax < 0 ? null : _deNumero(diaMax),
      minutosDiaTop: diaMax < 0 ? 0 : ((segDia[diaMax] ?? 0) / 60).round(),
      escuchasDiaTop: max(0, nMax),
      artistasDistintos: porArtista.length,
      cancionesDistintas: porCancion.length,
      region: reg,
      porMes: [for (final s in segMes) (s / 60).round()],
      mesTop: mesTop,
      topCanciones: [for (final c in canciones.take(5)) _cancion(c.pista, c.escuchas, c.segundos)],
      topPistas: [for (final c in canciones.take(25)) c.pista],
      topPistasVeces: [for (final c in canciones.take(25)) c.escuchas],
      estaciones: estaciones,
      tipo: tipoDeOyente(crudo, artistaTop: artistas.isEmpty ? '' : artistas.first.nombre),
      crudo: crudo,
      primera: primera,
      repetidaDia: repetida,
      descubiertos: descubiertos,
      horasSemana: [for (final fila in horas) [for (final s in fila) (s / 60).round()]],
      animosMes: animosMes,
      animoEvolucion: conAnimo >= 8 && mesesConAnimo >= 2,
      artistasMinutos: [
        for (final a in porMinutos.take(50))
          if ((a.segundos / 60).round() >= 1) PuestoAnual(nombre: a.nombre, minutos: (a.segundos / 60).round())
      ],
    );
  }

  // Los días se cuentan con el calendario local (no con 24 h) para que el cambio de
  // hora no parta una racha.
  static int _numeroDeDia(DateTime f) => DateTime.utc(f.year, f.month, f.day).millisecondsSinceEpoch ~/ 86400000;

  static DateTime _deNumero(int n) {
    final d = DateTime.fromMillisecondsSinceEpoch(n * 86400000, isUtc: true);
    return DateTime(d.year, d.month, d.day);
  }

  static int _rachaMasLarga(Iterable<int> dias) {
    final orden = dias.toList()..sort();
    var mejor = 0, actual = 0;
    int? previo;
    for (final d in orden) {
      actual = previo != null && d == previo + 1 ? actual + 1 : 1;
      mejor = max(mejor, actual);
      previo = d;
    }
    return mejor;
  }
}

class _Cuenta {
  _Cuenta(this.pista, {this.nombre = ''});
  final Json pista;
  final String nombre;
  int escuchas = 0;
  int segundos = 0;
}

String _titulo(Json p) => '${p['titulo'] ?? ''}'.trim();

String _artistaVisible(Json p) {
  final a = artistasDe(p);
  return a.isNotEmpty ? a.first.nombre : '${p['artista'] ?? ''}'.trim();
}

PuestoAnual _cancion(Json p, int veces, int segundos) => PuestoAnual(
      nombre: _titulo(p).isEmpty ? 'Sin título' : _titulo(p),
      detalle: _artistaVisible(p),
      miniatura: '${p['miniatura'] ?? ''}',
      escuchas: veces,
      minutos: (segundos / 60).round(),
      clave: '${p['clave'] ?? ''}',
    );

const mesesAnual = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const mesesCortosAnual = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
const diasSemanaAnual = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

String textoFecha(DateTime d) => '${d.day} de ${mesesAnual[d.month - 1]}';

// ---------------------------------------------------------------- estaciones

/// Países del hemisferio sur (o casi en la línea, como Ecuador, que se cuenta con el sur). El resto, norte.
const hemisferioSur = {'PE', 'AR', 'CL', 'UY', 'PY', 'BO', 'BR', 'EC', 'AU', 'NZ', 'ZA'};
const regionPorDefecto = 'PE';

/// (clave, nombre, meses) en el orden del año: la primera es la que incluye enero.
const estacionesSur = <(String, String, List<int>)>[
  ('verano', 'Verano', [12, 1, 2]),
  ('otono', 'Otoño', [3, 4, 5]),
  ('invierno', 'Invierno', [6, 7, 8]),
  ('primavera', 'Primavera', [9, 10, 11]),
];
const estacionesNorte = <(String, String, List<int>)>[
  ('invierno', 'Invierno', [12, 1, 2]),
  ('primavera', 'Primavera', [3, 4, 5]),
  ('verano', 'Verano', [6, 7, 8]),
  ('otono', 'Otoño', [9, 10, 11]),
];

/// 'sur' o 'norte' según el país del catálogo (sin país: Perú, sur).
String hemisferio(String? region) {
  var r = (region ?? '').trim().toUpperCase();
  if (r.isEmpty) r = regionPorDefecto;
  return hemisferioSur.contains(r) ? 'sur' : 'norte';
}

List<(String, String, List<int>)> estacionesDe(String? region) => hemisferio(region) == 'sur' ? estacionesSur : estacionesNorte;

/// (clave, nombre) de la estación de un mes.
(String, String) estacionDelMes(int mes, String? region) {
  for (final (clave, nombre, m) in estacionesDe(region)) {
    if (m.contains(mes)) return (clave, nombre);
  }
  return ('', '');
}

// ---------------------------------------------------------------- tipos de oyente

/// El orden también desempata: si dos tipos sacan el mismo puntaje gana el de más arriba.
const tiposOyente = <(String, String, String)>[
  ('explorador', 'Explorador', 'Siempre buscando lo que sigue: este año llegaron muchos artistas nuevos a tu vida.'),
  ('fiel', 'Fiel', 'Cuando un artista te gusta, te quedas. Tu favorito sonó como ningún otro.'),
  ('en_bucle', 'En bucle', 'Si una canción te atrapa, la pones una y otra vez hasta sabértela entera.'),
  ('nocturno', 'Alma nocturna', 'Tu música suena cuando la ciudad duerme.'),
  ('madrugador', 'Madrugador', 'Arrancas el día con música: tus mañanas tienen banda sonora.'),
  ('constante', 'Constante', 'Casi no hubo día sin música. La escuchas como quien respira.'),
  ('sentimental', 'Corazón sensible', 'Canciones de amor y de despedida: escuchas con el corazón.'),
  ('fiestero', 'Alma de la fiesta', 'Ritmo, baile y buena energía: tu año tuvo ganas de celebrar.'),
];
const tipoPorDefecto = TipoOyente(
    clave: 'ecletico', nombre: 'Ecléctico', descripcion: 'Un poco de todo, sin etiquetas: tu música no se deja encasillar.');

/// Porcentaje entero redondeado hacia arriba en el medio (igual en Python y en Dart).
int porcentajeAnual(double x) => (x * 100 + 0.5).floor();

/// «1,8»: un decimal con coma.
String unDecimalAnual(double x) => ((x * 10 + 0.5).floor() / 10).toStringAsFixed(1).replaceAll('.', ',');

/// Las cifras del año que deciden el tipo de oyente (descubrimiento es null sin escuchas de antes).
Map<String, double?> senalesDe(CrudoAnual s) {
  final e = max(1, s.escuchas);
  final clasif = s.clasificadas;
  final span = max(1, s.diasSpan);
  return {
    'variedad': s.artistasDistintos / e,
    'lealtad': s.escuchasArtistaTop / e,
    'repeticion': e / max(1, s.cancionesDistintas),
    'noche': s.escuchasNoche / e,
    'manana': s.escuchasManana / e,
    'descubrimiento': s.huboAntes ? s.artistasNuevos / max(1, s.artistasDistintos) : null,
    'constancia': s.diasConMusica / span,
    'sentimiento': clasif > 0 ? (s.animoTriste + s.animoRomantica) / clasif : 0.0,
    'fiesta': clasif > 0 ? s.animoFiesta / clasif : 0.0,
  };
}

/// Un puntaje por tipo: 1 o más significa «lo es». Reglas fijas, iguales en escritorio.
Map<String, double> puntajesTipo(CrudoAnual s) {
  final x = senalesDe(s);
  final e = s.escuchas;
  final clasif = s.clasificadas;
  final animoOk = clasif >= 8 && clasif >= 0.1 * e;
  final desc = x['descubrimiento'];
  final explorador = s.artistasDistintos >= 15 ? (desc != null ? desc / 0.55 : x['variedad']! / 0.35) : 0.0;
  return {
    'explorador': explorador,
    'fiel': e >= 20 ? x['lealtad']! / 0.30 : 0.0,
    'en_bucle': s.cancionesDistintas >= 5 ? x['repeticion']! / 5.0 : 0.0,
    'nocturno': x['noche']! / 0.40,
    'madrugador': x['manana']! / 0.40,
    'constante': s.diasSpan >= 30 ? x['constancia']! / 0.75 : 0.0,
    'sentimental': animoOk ? x['sentimiento']! / 0.6 : 0.0,
    'fiestero': animoOk ? x['fiesta']! / 0.5 : 0.0,
  };
}

/// El tipo de oyente del año, con sus tres cifras más llamativas.
TipoOyente tipoDeOyente(CrudoAnual s, {String artistaTop = ''}) {
  final p = puntajesTipo(s);
  var mejor = tipoPorDefecto.clave;
  var mejorP = 0.0;
  for (final (clave, _, _) in tiposOyente) {
    if (p[clave]! > mejorP) {
      mejor = clave;
      mejorP = p[clave]!;
    }
  }
  if (mejorP < 1.0) mejor = tipoPorDefecto.clave;
  final x = senalesDe(s);
  final desc = x['descubrimiento'];
  final frases = <String, String>{
    'explorador': desc != null ? '${porcentajeAnual(desc)} % de artistas nuevos' : '${s.artistasDistintos} artistas distintos',
    'fiel': artistaTop.isNotEmpty ? '${porcentajeAnual(x['lealtad']!)} % fue $artistaTop' : '',
    'en_bucle': 'Cada canción, ${unDecimalAnual(x['repeticion']!)} veces de media',
    'nocturno': '${porcentajeAnual(x['noche']!)} % de noche',
    'madrugador': '${porcentajeAnual(x['manana']!)} % de mañana',
    'constante': 'Música ${min(10, (x['constancia']! * 10 + 0.5).floor())} de cada 10 días',
    'sentimental': '${porcentajeAnual(x['sentimiento']!)} % de amor o despedida',
    'fiestero': '${porcentajeAnual(x['fiesta']!)} % de fiesta',
  };
  final orden = [for (var i = 0; i < tiposOyente.length; i++) i]..sort((a, b) {
      final d = p[tiposOyente[b].$1]!.compareTo(p[tiposOyente[a].$1]!);
      return d != 0 ? d : a - b;
    });
  final senales = [
    for (final i in orden)
      if (p[tiposOyente[i].$1]! > 0 && frases[tiposOyente[i].$1]!.isNotEmpty) frases[tiposOyente[i].$1]!
  ].take(3).toList();
  final t = mejor == tipoPorDefecto.clave ? (tipoPorDefecto.clave, tipoPorDefecto.nombre, tipoPorDefecto.descripcion) : tiposOyente.firstWhere((t) => t.$1 == mejor);
  return TipoOyente(clave: t.$1, nombre: t.$2, descripcion: t.$3, puntaje: (mejorP * 1000).round() / 1000, senales: senales);
}

// ---------------------------------------------------------------- capítulos

const capitulosDonador = {'primera', 'horas', 'repetida', 'descubiertos', 'animos', 'mezcla'};
const capitulosVideoClaves = ['portada', 'minutos', 'meses', 'canciones', 'artistas', 'tipo', 'cierre'];

const nombresCapitulo = {
  'portada': 'Tu año', 'minutos': 'Minutos', 'primera': 'Tu primera escucha', 'meses': 'Mes a mes',
  'horas': 'Tus horas', 'canciones': 'Tus canciones', 'repetida': 'En repetición', 'artistas': 'Tus artistas',
  'descubiertos': 'Descubrimientos', 'estaciones': 'Tus estaciones', 'animos': 'Tu ánimo', 'racha': 'Tu racha',
  'tipo': 'Tu tipo de oyente', 'comunidad': 'El año de Caudal', 'mezcla': 'Tu año mezclado', 'cierre': 'Tu año',
};

/// Los capítulos de la historia, en orden. Todos ven la edición completa; los donadores, además,
/// los capítulos extra. Los que no tienen nada que contar no salen.
List<String> capitulosDe(ResumenAnual? r, {bool donador = false, bool comunidad = false}) {
  if (r == null || !r.suficiente) return const [];
  final c = ['portada', 'minutos'];
  if (donador && r.primera != null) c.add('primera');
  c.add('meses');
  if (donador) c.add('horas');
  if (r.topCanciones.isNotEmpty) c.add('canciones');
  if (donador && r.repetidaDia != null) c.add('repetida');
  if (r.topArtistas.isNotEmpty) c.add('artistas');
  if (donador && r.descubiertos.artistas.isNotEmpty) c.add('descubiertos');
  if (r.estaciones.isNotEmpty) c.add('estaciones');
  if (donador && r.animoEvolucion) c.add('animos');
  c.addAll(['racha', 'tipo']);
  if (comunidad) c.add('comunidad');
  if (donador && r.topPistas.length >= 2) c.add('mezcla');
  c.add('cierre');
  return c;
}

/// Los capítulos que van en el video (los que se entienden en 2-3 segundos).
List<String> capitulosVideo(List<String> capitulos) => [for (final c in capitulos) if (capitulosVideoClaves.contains(c)) c];

/// Las canciones de «Tu año mezclado»: tu top 25 (lo que el DJ recibe).
List<Json> pistasParaMezcla(ResumenAnual r, {int n = 25}) =>
    [for (final p in r.topPistas.take(n)) if ('${p['clave'] ?? ''}'.isNotEmpty) p];

/// «12.345».
String milesAnual(int n) {
  final s = '${n.abs()}';
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return b.toString();
}

/// El año que se resume: el de hoy, salvo en la primera quincena de enero, que todavía
/// es el resumen del año que acaba de terminar.
int anioDelResumen(DateTime ahora) => ahora.month == 1 && ahora.day <= 15 ? ahora.year - 1 : ahora.year;

/// ¿Es la época del resumen (diciembre y la primera quincena de enero)? Entonces
/// se destaca el acceso; el resto del año sigue disponible, sin avisos.
bool esTemporadaDelResumen(DateTime ahora) => ahora.month == 12 || (ahora.month == 1 && ahora.day <= 15);
