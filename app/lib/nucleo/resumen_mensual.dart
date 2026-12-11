/// «Tu mes en Caudal» (donadores): el resumen de un mes de música, con sus gráficos.
///
/// Todo sale de las escuchas guardadas en el teléfono (las que se traen de la nube también
/// acaban ahí), sin red. La cuenta es pura: recibe el historial y devuelve el modelo, para poder
/// probarla con un historial falso. La pantalla está en ui/premium/tu_mes_pagina.dart.
library;

import 'dart:math';

import 'coleccion.dart';
import 'generos.dart';
import 'mixes.dart' show Escucha;
import 'resumen_anual.dart' show PuestoAnual;

/// Un género con su parte del mes.
class GeneroDelMes {
  const GeneroDelMes({required this.clave, required this.nombre, required this.escuchas, required this.porcentaje});
  final String clave;
  final String nombre;
  final int escuchas;

  /// 0..100, sobre las escuchas a las que se les pudo deducir el género.
  final int porcentaje;
}

/// Un mes del calendario (1..12) de un año.
class MesCalendario implements Comparable<MesCalendario> {
  const MesCalendario(this.anio, this.mes);
  final int anio;
  final int mes;

  DateTime get inicio => DateTime(anio, mes);
  DateTime get fin => DateTime(anio, mes + 1);
  MesCalendario get anterior => mes == 1 ? MesCalendario(anio - 1, 12) : MesCalendario(anio, mes - 1);

  /// «2026-11».
  String get clave => '$anio-${mes.toString().padLeft(2, '0')}';
  String get nombre => ResumenMensual.nombreMes(mes);
  String get nombreCorto => ResumenMensual.nombreMes(mes).substring(0, 3);

  static MesCalendario de(DateTime f) => MesCalendario(f.year, f.month);

  /// El mes que se resume en [ahora]: siempre el anterior al actual.
  static MesCalendario delResumen(DateTime ahora) => MesCalendario.de(ahora).anterior;

  bool contiene(DateTime f) => !f.isBefore(inicio) && f.isBefore(fin);

  @override
  int compareTo(MesCalendario o) => anio != o.anio ? anio - o.anio : mes - o.mes;

  @override
  bool operator ==(Object other) => other is MesCalendario && other.anio == anio && other.mes == mes;

  @override
  int get hashCode => anio * 13 + mes;

  @override
  String toString() => clave;
}

class ResumenMensual {
  const ResumenMensual({
    required this.mes,
    required this.escuchas,
    required this.minutos,
    this.diasConMusica = 0,
    this.rachaMasLarga = 0,
    this.topCanciones = const [],
    this.topPistas = const [],
    this.topArtistas = const [],
    this.generos = const [],
    this.minutosPorHora = const [],
    this.minutosPorDia = const [],
    this.cancionesNuevas = 0,
    this.artistasNuevos = 0,
    this.artistasDescubiertos = const [],
    this.minutosMesAnterior = 0,
    this.primerMes = false,
    this.cancionesDistintas = 0,
    this.artistasDistintos = 0,
    this.frase = '',
  });

  /// Con menos que esto no hay un mes que contar.
  static const escuchasMinimas = 10;

  final MesCalendario mes;
  final int escuchas;
  final int minutos;
  final int diasConMusica;

  /// Días seguidos con música (la racha más larga dentro del mes).
  final int rachaMasLarga;

  /// Las 5 canciones más escuchadas y sus pistas (para escucharlas o publicarlas).
  final List<PuestoAnual> topCanciones;
  final List<Json> topPistas;
  final List<PuestoAnual> topArtistas;

  /// Los géneros, de más a menos (como mucho 5; el resto va en «Otros»).
  final List<GeneroDelMes> generos;

  /// Minutos por hora del día (0..23).
  final List<int> minutosPorHora;

  /// Minutos de lunes (0) a domingo (6).
  final List<int> minutosPorDia;

  /// Canciones y artistas que sonaron por primera vez este mes.
  final int cancionesNuevas;
  final int artistasNuevos;
  final List<String> artistasDescubiertos;

  final int minutosMesAnterior;

  /// No hay nada guardado de antes de este mes: «nuevo» no dice nada.
  final bool primerMes;
  final int cancionesDistintas;
  final int artistasDistintos;

  /// Una frase con personalidad que resume el mes.
  final String frase;

  bool get suficiente => escuchas >= escuchasMinimas;
  PuestoAnual? get cancionTop => topCanciones.isEmpty ? null : topCanciones.first;
  PuestoAnual? get artistaTop => topArtistas.isEmpty ? null : topArtistas.first;

  /// +18 (más que el mes anterior), -12 (menos) o null si el mes anterior no tuvo música.
  int? get variacion => minutosMesAnterior <= 0 ? null : ((minutos - minutosMesAnterior) * 100 / minutosMesAnterior).round();

  /// La hora con más música (0..23) o null.
  int? get horaTop => _maximo(minutosPorHora);

  /// El día de la semana con más música (0 = lunes) o null.
  int? get diaTop => _maximo(minutosPorDia);

  static int? _maximo(List<int> l) {
    var mejor = -1, valor = 0;
    for (var i = 0; i < l.length; i++) {
      if (l[i] > valor) {
        valor = l[i];
        mejor = i;
      }
    }
    return mejor < 0 ? null : mejor;
  }

  static const _meses = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre',
    'diciembre'
  ];
  static const nombresDia = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

  static String nombreMes(int m) => _meses[(m - 1).clamp(0, 11)];

  /// «22:00».
  static String hora(int h) => '${h.toString().padLeft(2, '0')}:00';

  /// Calcula el resumen de [mes]. El historial puede (y debe, para «nuevo» y la comparación) traer
  /// escuchas de antes del mes: solo sirven para eso.
  static ResumenMensual calcular(List<Escucha> historial, MesCalendario mes) {
    final previo = mes.anterior;
    final del = <Escucha>[];
    var segundosAntes = 0;
    final cancionesAntes = <String>{};
    final artistasAntes = <String>{};
    var huboAntes = false;
    for (final e in historial) {
      if (e.clave.isEmpty) continue;
      if (mes.contiene(e.fecha)) {
        del.add(e);
      } else if (e.fecha.isBefore(mes.inicio)) {
        huboAntes = true;
        cancionesAntes.add(e.clave);
        for (final a in e.artistas) {
          artistasAntes.add(a.clave);
        }
        if (previo.contiene(e.fecha)) segundosAntes += e.segundos;
      }
    }
    final minutosAntes = (segundosAntes / 60).round();
    if (del.isEmpty) {
      return ResumenMensual(mes: mes, escuchas: 0, minutos: 0, minutosMesAnterior: minutosAntes, primerMes: !huboAntes);
    }
    del.sort((a, b) => a.fecha.compareTo(b.fecha));

    var segundos = 0;
    final porCancion = <String, _Cuenta>{};
    final porArtista = <String, _Cuenta>{};
    final segHora = List<int>.filled(24, 0);
    final segDia = List<int>.filled(7, 0);
    final dias = <int>{};
    final porGenero = <String, int>{};
    final generoDeClave = <String, String?>{};
    final nuevasCanciones = <String>{};
    final nuevosArtistas = <String, _Cuenta>{};
    for (final e in del) {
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
      for (final a in arts) {
        if (!artistasAntes.contains(a.clave)) {
          nuevosArtistas.putIfAbsent(a.clave, () => _Cuenta(e.pista, nombre: a.nombre)).escuchas++;
        }
      }
      if (!cancionesAntes.contains(e.clave)) nuevasCanciones.add(e.clave);
      segHora[e.fecha.hour] += s;
      segDia[e.fecha.weekday - 1] += s;
      dias.add(e.fecha.day);
      final g = generoDeClave.putIfAbsent(e.clave, () => generoDe(e.pista));
      if (g != null) porGenero[g] = (porGenero[g] ?? 0) + 1;
    }

    // la racha: días seguidos con música dentro del mes
    var racha = 0, actual = 0;
    final enMes = DateTime(mes.anio, mes.mes + 1, 0).day;
    for (var d = 1; d <= enMes; d++) {
      if (dias.contains(d)) {
        actual++;
        racha = max(racha, actual);
      } else {
        actual = 0;
      }
    }

    int orden(_Cuenta a, _Cuenta b) {
      if (a.escuchas != b.escuchas) return b.escuchas - a.escuchas;
      if (a.segundos != b.segundos) return b.segundos - a.segundos;
      return a.titulo.toLowerCase().compareTo(b.titulo.toLowerCase());
    }

    final canciones = porCancion.values.toList()..sort(orden);
    final artistas = porArtista.values.toList()
      ..sort((a, b) => a.escuchas != b.escuchas ? b.escuchas - a.escuchas : a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()));

    final conGenero = porGenero.values.fold<int>(0, (a, b) => a + b);
    final ordenGeneros = porGenero.entries.toList()
      ..sort((a, b) => a.value != b.value ? b.value - a.value : a.key.compareTo(b.key));
    final generos = <GeneroDelMes>[];
    if (conGenero > 0) {
      final principales = ordenGeneros.take(ordenGeneros.length > 5 ? 4 : 5).toList();
      for (final g in principales) {
        generos.add(GeneroDelMes(
            clave: g.key, nombre: nombresGeneroMes[g.key] ?? g.key, escuchas: g.value,
            porcentaje: (g.value * 100 / conGenero).round()));
      }
      final resto = conGenero - principales.fold<int>(0, (a, g) => a + g.value);
      if (resto > 0) {
        generos.add(GeneroDelMes(clave: 'otros', nombre: 'Otros', escuchas: resto, porcentaje: (resto * 100 / conGenero).round()));
      }
    }

    final descubiertos = nuevosArtistas.values.toList()..sort((a, b) => b.escuchas - a.escuchas);
    final topC = canciones.take(5).toList();
    final r = ResumenMensual(
      mes: mes,
      escuchas: del.length,
      minutos: (segundos / 60).round(),
      diasConMusica: dias.length,
      rachaMasLarga: racha,
      topCanciones: [
        for (final c in topC)
          PuestoAnual(
              nombre: c.titulo.isEmpty ? 'Sin título' : c.titulo,
              detalle: '${c.pista['artista'] ?? ''}'.trim(),
              miniatura: '${c.pista['miniatura'] ?? ''}',
              escuchas: c.escuchas,
              minutos: (c.segundos / 60).round(),
              clave: '${c.pista['clave'] ?? ''}'),
      ],
      topPistas: [for (final c in topC) c.pista],
      topArtistas: [
        for (final a in artistas.take(5))
          PuestoAnual(nombre: a.nombre, miniatura: '${a.pista['miniatura'] ?? ''}', escuchas: a.escuchas, minutos: (a.segundos / 60).round()),
      ],
      generos: generos,
      minutosPorHora: [for (final s in segHora) (s / 60).round()],
      minutosPorDia: [for (final s in segDia) (s / 60).round()],
      cancionesNuevas: huboAntes ? nuevasCanciones.length : 0,
      artistasNuevos: huboAntes ? nuevosArtistas.length : 0,
      artistasDescubiertos: huboAntes ? [for (final a in descubiertos.take(3)) a.nombre] : const [],
      minutosMesAnterior: minutosAntes,
      primerMes: !huboAntes,
      cancionesDistintas: porCancion.length,
      artistasDistintos: porArtista.length,
    );
    return r._conFrase(artistas.isEmpty ? 0 : artistas.first.escuchas);
  }

  ResumenMensual _conFrase(int escuchasArtistaTop) => ResumenMensual(
        mes: mes, escuchas: escuchas, minutos: minutos, diasConMusica: diasConMusica, rachaMasLarga: rachaMasLarga,
        topCanciones: topCanciones, topPistas: topPistas, topArtistas: topArtistas, generos: generos,
        minutosPorHora: minutosPorHora, minutosPorDia: minutosPorDia, cancionesNuevas: cancionesNuevas,
        artistasNuevos: artistasNuevos, artistasDescubiertos: artistasDescubiertos, minutosMesAnterior: minutosMesAnterior,
        primerMes: primerMes, cancionesDistintas: cancionesDistintas, artistasDistintos: artistasDistintos,
        frase: fraseDe(this, escuchasArtistaTop: escuchasArtistaTop),
      );

  /// La frase del mes: la primera señal fuerte que se encuentre, en este orden. Determinista.
  static String fraseDe(ResumenMensual r, {int escuchasArtistaTop = 0}) {
    final m = r.mes.nombre;
    final mesMayus = '${m[0].toUpperCase()}${m.substring(1)}';
    final v = r.variacion;
    final h = r.horaTop;
    final dias = DateTime(r.mes.anio, r.mes.mes + 1, 0).day;
    final c = r.cancionTop;
    final a = r.artistaTop;
    if (r.escuchas == 0) return '$mesMayus fue un mes en silencio.';
    if (r.rachaMasLarga >= dias) return 'No soltaste la música ni un solo día de $m. Constancia de verdad.';
    if (v != null && v >= 50) return '$mesMayus subió el volumen: $v % más música que ${r.mes.anterior.nombre}.';
    if (a != null && r.escuchas >= 10 && escuchasArtistaTop * 100 >= r.escuchas * 45) {
      return '$mesMayus tuvo nombre propio: ${a.nombre} sonó en casi la mitad de tus escuchas.';
    }
    if (c != null && c.escuchas >= 15) return '«${c.nombre}» fue tu canción de cabecera: ${c.escuchas} veces en $m.';
    if (!r.primerMes && r.artistasNuevos >= 10) {
      return 'Modo explorador: ${r.artistasNuevos} artistas nuevos en $m. Tus oídos no se quedan quietos.';
    }
    if (h != null && (h >= 23 || h < 5)) return 'Lo tuyo es la madrugada: tu mejor hora en $m fue a las ${hora(h)}.';
    if (h != null && h >= 5 && h < 9) return 'Madrugador musical: en $m tu música empezaba a las ${hora(h)}.';
    if (v != null && v <= -40) return '$mesMayus fue más tranquilo que ${r.mes.anterior.nombre}. A veces el silencio también suena bien.';
    if (r.rachaMasLarga >= 14) return '${r.rachaMasLarga} días seguidos con música. $mesMayus no conoció el silencio.';
    if (r.generos.length >= 4) return 'Sin etiquetas: en $m pasaste por ${r.generos.length} géneros distintos.';
    if (c != null) return '$mesMayus sonó a «${c.nombre}».';
    return 'Así sonó tu $m.';
  }

  /// Los meses con música suficiente para un resumen, del más reciente al más antiguo, sin contar el mes en curso.
  static List<MesCalendario> mesesConResumen(List<Escucha> historial, {required DateTime ahora}) {
    final esteMes = MesCalendario.de(ahora);
    final cuenta = <MesCalendario, int>{};
    for (final e in historial) {
      final m = MesCalendario.de(e.fecha);
      if (m.compareTo(esteMes) >= 0) continue;
      cuenta[m] = (cuenta[m] ?? 0) + 1;
    }
    return [for (final e in cuenta.entries) if (e.value >= escuchasMinimas) e.key]..sort((a, b) => b.compareTo(a));
  }

  // ---------------------------------------------------------------- el aviso del día 1

  static const _clave = 'resumen_mensual';

  /// Días al principio del mes en que se puede ver el aviso (si no se abrió la app el día 1).
  static const diasDelAviso = 7;

  /// ¿Toca el aviso «Tu mes en Caudal ya está listo»? Desde el día 1 (y hasta el [diasDelAviso]) y una sola vez por mes.
  static Future<bool> tocaAviso(Coleccion c, {DateTime? ahora}) async {
    final hoy = ahora ?? DateTime.now();
    if (hoy.day > diasDelAviso) return false;
    try {
      final g = await c.estado(_clave);
      if (g is Map && g['visto'] == MesCalendario.delResumen(hoy).clave) return false;
    } catch (_) {}
    return true;
  }

  /// El aviso de este mes ya se vio (se abrió o se cerró): no vuelve hasta el mes que viene.
  static Future<void> marcarAviso(Coleccion c, {DateTime? ahora}) async {
    try {
      await c.guardarEstado(_clave, {'visto': MesCalendario.delResumen(ahora ?? DateTime.now()).clave});
    } catch (_) {}
  }
}

/// Los nombres de los géneros que se ven en pantalla.
const nombresGeneroMes = <String, String>{
  'cumbia': 'Cumbia', 'salsa': 'Salsa', 'bachata': 'Bachata y merengue', 'urbano': 'Urbano',
  'hiphop': 'Hip hop', 'rock': 'Rock', 'pop': 'Pop', 'balada': 'Baladas', 'regional': 'Regional mexicano',
  'electronica': 'Electrónica', 'folclore': 'Folclore', 'clasica': 'Clásica y jazz', 'kpop': 'K-pop',
  'vallenato': 'Vallenato',
};

class _Cuenta {
  _Cuenta(this.pista, {this.nombre = ''});
  final Json pista;
  final String nombre;
  int escuchas = 0;
  int segundos = 0;
  String get titulo => '${pista['titulo'] ?? ''}'.trim();
}
