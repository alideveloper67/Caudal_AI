// El set de un DJ: lógica pura (sin motores ni pantallas), igual que escritorio/descargador/set_dj.py en la PC
// (mismos nombres, mismas fórmulas y mismos umbrales):
//
// * «¿Qué sigue?» ([queSigue], [semaforo], [rueda]): de unas candidatas, cuáles encajan detrás de la que suena
//   por tonalidad (rueda de Camelot) y tempo, con semáforo verde / amarillo / rojo.
// * Energía del set ([curvaEnergia], [problemasEnergia], [sugerirSubidas]): dónde se estanca o cae de golpe y qué
//   canción la levantaría sin chocar.
// * Rotación ([yaSono], [avisosRotacion], [espaciarArtistas]): no repetir canción ni artista seguido en el set.
// * Plantillas de transición ([plantillasDj], [pasoDePlantilla]): «Subida de fiesta», «Corte seco», «Filtro lento»
//   y «Fundido largo». El «Eco largo» de la PC no existe aquí: el motor del teléfono no tiene eco (solo
//   `equalizer`, volumen y velocidad).
// * Cambios grabados ([firmaPareja], [CambiosGrabados]): un cambio afinado a mano en el Mezclador se guarda con la
//   firma de la pareja y el DJ en vivo lo repite en parejas parecidas.

import 'dart:math';

import 'armonia.dart' as armonia;
import 'coleccion.dart';
import 'mezcla_dj.dart';
import 'ritmo.dart';

// ============================================================ semáforo y «¿Qué sigue?»

enum ColorSemaforo {
  verde('Encaja'),
  amarillo('Con cuidado'),
  rojo('Choca'),
  gris('Sin escuchar');

  const ColorSemaforo(this.nombre);
  final String nombre;
}

const _nombreRelacion = {
  'misma': 'mismo tono',
  'relativa': 'tono relativo',
  'adyacente': 'tono vecino',
  'impulso': 'sube un punto de tono',
  'diagonal': 'tono cercano',
  'choca': 'los tonos chocan',
};

const _colorRelacion = {
  'misma': ColorSemaforo.verde,
  'relativa': ColorSemaforo.verde,
  'adyacente': ColorSemaforo.verde,
  'impulso': ColorSemaforo.amarillo,
  'diagonal': ColorSemaforo.amarillo,
  'choca': ColorSemaforo.rojo,
};

const double penalYaSono = 6.0, penalArtista = 2.0;

bool _conTempo(AnalisisRitmo? a) => a != null && a.valido;

/// El color y la frase de pasar de [a] a [b] (mismos umbrales que la PC: tempo ≤ 3 % encaja, ≤ 8 % con
/// cuidado; la tonalidad, por la rueda de Camelot; manda el peor de los dos).
(ColorSemaforo, String) semaforo(AnalisisRitmo? a, AnalisisRitmo? b) {
  if (!_conTempo(a) || !_conTempo(b)) return (ColorSemaforo.gris, 'Aún sin escuchar');
  final d = distanciaTempo(a!.bpm, b!.bpm)!;
  final tempo = d <= 0.03 ? 0 : (d <= 0.08 ? 1 : 2);
  final tono = armonia.compatibilidadTono(a.camelot, a.tonoConf, b.camelot, b.tonoConf);
  final nivelTono = switch (tono.nivel) { 'encaja' => 0, 'ajusta' => 1, 'choca' => 2, _ => -1 };
  final peor = max(tempo, nivelTono);
  final color = [ColorSemaforo.verde, ColorSemaforo.amarillo, ColorSemaforo.rojo][peor];
  final partes = <String>[];
  final nombre = _nombreRelacion[tono.relacion];
  if (nombre != null) partes.add('${nombre[0].toUpperCase()}${nombre.substring(1)} (${a.camelotFiable} → ${b.camelotFiable})');
  final bpm = '${a.bpm.round()} → ${b.bpm.round()} BPM';
  partes.add(switch (tempo) { 0 => 'tempo casi igual ($bpm)', 1 => 'tempo cercano ($bpm)', _ => 'tempos muy distintos ($bpm)' });
  final de = b.energia.clamp(0.0, 1.0) - a.energia.clamp(0.0, 1.0);
  if (de >= 0.15) partes.add('más energía');
  if (de <= -0.15) partes.add('más tranquila');
  final t = partes.join(', ');
  return (color, '${t[0].toUpperCase()}${t.substring(1)}');
}

/// Quién canta (minúsculas), para no repetirlo seguido.
String artistaPrincipal(Json? p) => artistaDeLaPista(p);

String _clave(Json? p) => '${p?['clave'] ?? p?['video_id'] ?? ''}';

final _sobra = RegExp(
    r'[\(\[][^\)\]]*\b(official|oficial|video|v[ií]deo|audio|lyrics?|letra|visuali[sz]er|hd|4k|remaster(ed)?)\b[^\)\]]*[\)\]]',
    caseSensitive: false);
const _sinTilde = {'á': 'a', 'é': 'e', 'í': 'i', 'ó': 'o', 'ú': 'u', 'ü': 'u', 'ñ': 'n', 'à': 'a', 'è': 'e',
  'ì': 'i', 'ò': 'o', 'ù': 'u', 'â': 'a', 'ê': 'e', 'î': 'i', 'ô': 'o', 'û': 'u', 'ç': 'c', 'ã': 'a', 'õ': 'o'};

/// El título sin tildes, mayúsculas ni «(Official Video)» (igual que `mix_continuo.titulo_base` de la PC).
String tituloBase(Json? p) {
  var t = '${p?['titulo'] ?? ''}'.replaceAll(_sobra, ' ').toLowerCase();
  t = t.split('').map((c) => _sinTilde[c] ?? c).join();
  return t.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim().replaceAll(RegExp(r' +'), ' ');
}

/// ¿Esta canción (o otra subida suya con el mismo título y artista) ya sonó en [sonadas]?
bool yaSono(Json pista, Iterable<Json> sonadas) {
  final c = _clave(pista), t = tituloBase(pista);
  for (final s in sonadas) {
    if (identical(s, pista)) return true;
    if (c.isNotEmpty && c == _clave(s)) return true;
    if (t.isNotEmpty && t == tituloBase(s) && artistaPrincipal(s) == artistaPrincipal(pista)) return true;
  }
  return false;
}

/// Una candidata de «¿Qué sigue?».
class Sugerencia {
  const Sugerencia({required this.pista, required this.analisis, required this.color, required this.texto,
      required this.costo, required this.yaSono, required this.orden});
  final Json pista;
  final AnalisisRitmo? analisis;
  final ColorSemaforo color;
  final String texto;
  final double costo;
  final bool yaSono;
  final int orden;
}

/// Las candidatas de la que mejor encaja detrás de [actual] a la peor. Lo ya sonado y el mismo artista seguido
/// bajan puestos; las que no tienen análisis van al final.
List<Sugerencia> queSigue(Json actual, AnalisisRitmo? anActual, List<Json> candidatas,
    AnalisisRitmo? Function(Json) analisisDe, {Iterable<Json> sonadas = const [], int? n}) {
  final salida = <Sugerencia>[];
  final artista = artistaPrincipal(actual);
  final vistas = <String>{};
  for (var i = 0; i < candidatas.length; i++) {
    final p = candidatas[i];
    if (identical(p, actual) || (_clave(p).isNotEmpty && _clave(p) == _clave(actual))) continue;
    if (!vistas.add(_clave(p))) continue;
    final an = analisisDe(p);
    var (color, texto) = semaforo(anActual, an);
    var costo = color == ColorSemaforo.gris ? 99.0 : costoUnion(anActual!, an!);
    final sono = yaSono(p, sonadas);
    if (sono) {
      costo += penalYaSono;
      texto = 'Ya sonó en esta sesión · $texto';
    }
    if (artista.isNotEmpty && artistaPrincipal(p) == artista) {
      costo += penalArtista;
      texto += ' · mismo artista';
    }
    salida.add(Sugerencia(pista: p, analisis: an, color: color, texto: texto, costo: costo, yaSono: sono, orden: i));
  }
  int rango(Sugerencia s) => s.color.index + (s.yaSono && s.color != ColorSemaforo.gris ? 1 : 0);
  salida.sort((x, y) {
    final r = rango(x).compareTo(rango(y));
    if (r != 0) return r;
    final c = x.costo.compareTo(y.costo);
    return c != 0 ? c : x.orden.compareTo(y.orden);
  });
  return n == null ? salida : salida.take(n).toList();
}

/// Los 24 códigos de la rueda (primero las mayores, «B», y luego las menores, «A») con su relación y su color
/// vistos desde [codigo].
List<(String, String, ColorSemaforo)> rueda(String codigo) => [
      for (final letra in const ['B', 'A'])
        for (var n = 1; n <= 12; n++)
          () {
            final c = '$n$letra';
            final rel = armonia.leerCamelot(codigo) != null ? armonia.relacionCamelot(codigo, c) : 'desconocido';
            return (c, rel, _colorRelacion[rel] ?? ColorSemaforo.gris);
          }(),
    ];

// ============================================================ energía del set

const double caidaEnergia = 0.2, energiaPlana = 0.06;
const int seguidasPlana = 4;

/// La energía de cada canción (null si aún no se escuchó).
List<double?> curvaEnergia(List<Json> pistas, AnalisisRitmo? Function(Json) analisisDe) => [
      for (final p in pistas)
        () {
          final a = analisisDe(p);
          return _conTempo(a) ? (a!.energia.clamp(0.0, 1.0) * 1000).round() / 1000 : null;
        }(),
    ];

/// Un problema de energía: «cae» (de golpe), «plana» o «baja» (el set pierde fuerza), entre dos canciones.
class ProblemaEnergia {
  const ProblemaEnergia(this.tipo, this.desde, this.hasta, this.texto);
  final String tipo;
  final int desde, hasta;
  final String texto;
}

List<ProblemaEnergia> problemasEnergia(List<double?> energias, [List<String> titulos = const []]) {
  String t(int i) => i < titulos.length && titulos[i].isNotEmpty ? '«${titulos[i]}»' : 'la n.º ${i + 1}';
  final salida = <ProblemaEnergia>[];
  final c = [for (var i = 0; i < energias.length; i++) if (energias[i] != null) (i, energias[i]!)];
  for (var k = 0; k + 1 < c.length; k++) {
    if (c[k].$2 - c[k + 1].$2 > caidaEnergia) {
      salida.add(ProblemaEnergia('cae', c[k].$1, c[k + 1].$1, 'La energía cae de golpe de ${t(c[k].$1)} a ${t(c[k + 1].$1)}'));
    }
  }
  var k = 0;
  while (k < c.length) {
    var m = k;
    var lo = c[k].$2, hi = c[k].$2;
    while (m + 1 < c.length) {
      final e = c[m + 1].$2;
      if (max(hi, e) - min(lo, e) > energiaPlana) break;
      lo = min(lo, e);
      hi = max(hi, e);
      m++;
    }
    if (m - k + 1 >= seguidasPlana) {
      salida.add(ProblemaEnergia('plana', c[k].$1, c[m].$1, 'La energía se queda plana de ${t(c[k].$1)} a ${t(c[m].$1)}'));
      k = m + 1;
    } else {
      k++;
    }
  }
  if (c.length >= 6) {
    final mitad = c.length ~/ 2;
    final primera = c.take(mitad).fold(0.0, (s, x) => s + x.$2) / mitad;
    final segunda = c.skip(mitad).fold(0.0, (s, x) => s + x.$2) / (c.length - mitad);
    if (primera - segunda > 0.15) {
      salida.add(ProblemaEnergia('baja', c[mitad].$1, c.last.$1, 'El set va perdiendo fuerza en la segunda mitad'));
    }
  }
  salida.sort((a, b) {
    final d = a.desde.compareTo(b.desde);
    return d != 0 ? d : a.tipo.compareTo(b.tipo);
  });
  return salida;
}

/// Una idea para levantar la energía: poner [pista] detrás de la canción [despuesDe] (índice en la lista).
class SubidaEnergia {
  const SubidaEnergia({required this.texto, required this.pista, required this.despuesDe, required this.deExtras,
      required this.problema});
  final String texto;
  final Json pista;
  final int despuesDe;
  final bool deExtras;
  final String problema;
}

List<SubidaEnergia> sugerirSubidas(List<Json> pistas, AnalisisRitmo? Function(Json) analisisDe,
    {List<Json> extras = const [], int maximo = 3}) {
  final energias = curvaEnergia(pistas, analisisDe);
  final titulos = [for (final p in pistas) '${p['titulo'] ?? ''}'];
  final usadas = <Json>{};
  final salida = <SubidaEnergia>[];
  for (final prob in problemasEnergia(energias, titulos)) {
    if (salida.length >= maximo) break;
    final i = prob.tipo == 'cae' ? prob.desde : max(prob.desde, prob.hasta - 1);
    final base = i < pistas.length ? analisisDe(pistas[i]) : null;
    if (!_conTempo(base)) continue;
    final objetivo = base!.energia.clamp(0.0, 1.0) + 0.08;
    (double, Json, bool)? mejor;
    final candidatas = [
      for (var j = prob.hasta + 1; j < pistas.length; j++) (pistas[j], false),
      for (final p in extras) (p, true),
    ];
    for (final (p, deExtras) in candidatas) {
      if (usadas.any((u) => identical(u, p)) || pistas.take(prob.hasta + 1).any((q) => identical(q, p))) continue;
      final an = analisisDe(p);
      if (!_conTempo(an) || an!.energia.clamp(0.0, 1.0) < objetivo) continue;
      final (color, _) = semaforo(base, an);
      if (color == ColorSemaforo.rojo || color == ColorSemaforo.gris) continue;
      final costo = costoUnion(base, an) + (deExtras ? 2.0 : 0.0);
      if (mejor == null || costo < mejor.$1) mejor = (costo, p, deExtras);
    }
    if (mejor == null) continue;
    final (_, p, deExtras) = mejor;
    usadas.add(p);
    final ancla = titulos[i].isNotEmpty ? titulos[i] : 'la n.º ${i + 1}';
    salida.add(SubidaEnergia(
      texto: '${deExtras ? 'Añade' : 'Pon'} «${p['titulo'] ?? 'esta'}» después de «$ancla» para levantar la energía sin chocar',
      pista: p, despuesDe: i, deExtras: deExtras, problema: prob.texto,
    ));
  }
  return salida;
}

/// La lista con [pista] justo detrás de la posición [despuesDe] (si ya estaba, se mueve).
List<T> moverDetras<T>(List<T> lista, T pista, int despuesDe) {
  final ancla = despuesDe >= 0 && despuesDe < lista.length ? lista[despuesDe] : null;
  final r = [for (final x in lista) if (!identical(x, pista)) x];
  final i = r.indexWhere((x) => identical(x, ancla));
  r.insert(i < 0 ? r.length : i + 1, pista);
  return r;
}

// ============================================================ rotación

/// (índice, texto) de lo que se repite: una canción que ya sonó y el mismo artista a menos de [ventana].
List<(int, String)> avisosRotacion(List<Json> pistas, {Iterable<Json> sonadas = const [], int ventana = 3}) {
  final salida = <(int, String)>[];
  final vistas = [...sonadas];
  for (var i = 0; i < pistas.length; i++) {
    final p = pistas[i];
    if (yaSono(p, vistas)) {
      salida.add((i, '«${p['titulo'] ?? 'Esta canción'}» ya sonó en esta sesión'));
    } else {
      final a = artistaPrincipal(p);
      final antes = [for (var k = max(0, i - ventana + 1); k < i; k++) artistaPrincipal(pistas[k])];
      if (a.isNotEmpty && antes.contains(a)) salida.add((i, 'Otra vez el mismo artista seguido en «${p['titulo'] ?? 'esta'}»'));
    }
    vistas.add(p);
  }
  return salida;
}

/// El mismo orden, pero sin el mismo artista en las [ventana] anteriores (se adelanta la primera de las
/// [alcance] siguientes que no lo repite). Nada se quita.
List<Json> espaciarArtistas(List<Json> pistas, {int ventana = 2, int alcance = 6}) {
  final resto = List.of(pistas);
  final salida = <Json>[];
  while (resto.isNotEmpty) {
    final recientes = {for (final p in salida.skip(max(0, salida.length - ventana))) artistaPrincipal(p)}..remove('');
    var k = 0;
    for (var j = 0; j < min(alcance, resto.length); j++) {
      if (!recientes.contains(artistaPrincipal(resto[j]))) {
        k = j;
        break;
      }
    }
    salida.add(resto.removeAt(k));
  }
  return salida;
}

// ============================================================ resumen de un orden

/// Cómo cambia un orden: cuántos cambios encajan (verde), chocan (rojo) y cuántos artistas van seguidos.
class ResumenOrden {
  const ResumenOrden(this.verdesAntes, this.verdes, this.rojosAntes, this.rojos, this.artistasAntes, this.artistas,
      this.texto);
  final int verdesAntes, verdes, rojosAntes, rojos, artistasAntes, artistas;
  final String texto;
}

ResumenOrden resumenOrden(List<Json> antes, List<Json> despues, AnalisisRitmo? Function(Json) analisisDe, {Json? ancla}) {
  (int, int, int) contar(List<Json> l) {
    var v = 0, r = 0, s = 0;
    Json? previo = ancla;
    for (final p in l) {
      if (previo != null) {
        final (c, _) = semaforo(analisisDe(previo), analisisDe(p));
        if (c == ColorSemaforo.verde) v++;
        if (c == ColorSemaforo.rojo) r++;
        final ap = artistaPrincipal(previo);
        if (ap.isNotEmpty && ap == artistaPrincipal(p)) s++;
      }
      previo = p;
    }
    return (v, r, s);
  }

  final (va, ra, aa) = contar(antes);
  final (vd, rd, ad) = contar(despues);
  final uniones = max(0, despues.length - (ancla != null ? 0 : 1));
  final partes = ['$vd de $uniones cambios encajan (antes $va)'];
  if (ra > 0 || rd > 0) partes.add('$rd chocan (antes $ra)');
  if (aa > 0 || ad > 0) partes.add('$ad con el mismo artista seguido (antes $aa)');
  return ResumenOrden(va, vd, ra, rd, aa, ad, partes.join('; '));
}

// ============================================================ plantillas de transición

/// Una plantilla: cómo entra la siguiente, aplicable con un toque a un cambio del Mezclador o del DJ en vivo.
class PlantillaDj {
  const PlantillaDj(this.clave, this.nombre, this.ayuda, this.tipo, this.compases, this.curva, this.tempo,
      this.segundosSinTempo);
  final String clave, nombre, ayuda;
  final TipoTransicion tipo;
  final int compases;
  final CurvaFader curva;
  final bool tempo;
  final double segundosSinTempo;
}

/// Las del teléfono (sin «Eco largo»: aquí no hay eco).
const plantillasDj = [
  PlantillaDj('subida', 'Subida de fiesta', 'Cambio de graves de 8 compases al tempo de la que suena: la siguiente '
      'entra con toda su fuerza.', TipoTransicion.graves, 8, CurvaFader.suave, true, 12),
  PlantillaDj('corte', 'Corte seco', 'La siguiente entra de golpe en el primer tiempo de un compás.',
      TipoTransicion.corte, 0, CurvaFader.corte, false, 4),
  PlantillaDj('filtro', 'Filtro lento', 'Barrido de filtro largo: la que se va se cierra poco a poco.',
      TipoTransicion.filtro, 16, CurvaFader.suave, true, 16),
  PlantillaDj('fundido', 'Fundido largo', 'Una baja mientras la otra sube, durante 16 compases.',
      TipoTransicion.fundido, 16, CurvaFader.lineal, true, 16),
];

PlantillaDj? plantillaDj(String? clave) => plantillasDj.where((p) => p.clave == clave).firstOrNull;

/// Segundos de una plantilla al tempo de [ritmo] (o los fijos si no se sabe).
double segundosDePlantilla(PlantillaDj p, AnalisisRitmo? ritmo) =>
    _conTempo(ritmo) && p.compases > 0 ? p.compases * 4 * 60 / ritmo!.bpm : p.segundosSinTempo;

/// El paso del Mezclador de una plantilla para [paso] (la canción que sale). El cambio del Mezclador dura como
/// mucho 16 s ([fundidoMax]); el DJ en vivo usa los compases enteros ([segundosDePlantilla]).
PasoMezcla pasoDePlantilla(PlantillaDj p, PasoMezcla paso, {AnalisisRitmo? ritmo}) {
  final s = segundosDePlantilla(p, ritmo).clamp(fundidoMin, fundidoMax);
  return paso.copiaCon(
    tipo: p.tipo, curva: p.curva, graves: p.tipo == TipoTransicion.graves, igualarTempo: p.tempo, alCompas: true,
    fundido: s, entraAntes: (s + 2).clamp(entraMin, entraMax), quitarSalida: true,
  );
}

// ============================================================ cambios grabados

/// Lo que caracteriza una pareja (para reconocer otras parecidas): tempo de la que sale, salto de tempo, relación
/// de tonos y salto de energía.
class FirmaPareja {
  const FirmaPareja(this.bpm, this.dt, this.rel, this.de);
  final double bpm, dt, de;
  final String rel;

  Map<String, Object> aJson() => {'bpm': bpm, 'dt': dt, 'rel': rel, 'de': de};

  static FirmaPareja? deJson(Object? d) {
    if (d is! Map || d['bpm'] is! num) return null;
    double n(Object? v) => v is num ? v.toDouble() : 0;
    return FirmaPareja(n(d['bpm']), n(d['dt']), '${d['rel'] ?? 'desconocido'}', n(d['de']));
  }
}

double _r(double v, int d) => (v * pow(10, d)).round() / pow(10, d);

FirmaPareja? firmaPareja(AnalisisRitmo? a, AnalisisRitmo? b) {
  if (!_conTempo(a) || !_conTempo(b)) return null;
  var r = b!.bpm / a!.bpm;
  for (final x in [r * 2, r / 2]) {
    if ((x - 1).abs() < (r - 1).abs()) r = x;
  }
  final rel = armonia.compatibilidadTono(a.camelot, a.tonoConf, b.camelot, b.tonoConf).relacion;
  return FirmaPareja(_r(a.bpm, 2), _r(r - 1, 4), rel, _r(b.energia.clamp(0.0, 1.0) - a.energia.clamp(0.0, 1.0), 3));
}

/// 0 = parejas iguales; ~1 = se notan distintas en una cosa.
double distanciaFirma(FirmaPareja? f1, FirmaPareja? f2) {
  if (f1 == null || f2 == null) return double.infinity;
  var d = (log(max(1e-6, f1.bpm) / max(1e-6, f2.bpm))).abs() / 0.08;
  d += (f1.dt - f2.dt).abs() / 0.04;
  if (f1.rel != f2.rel) {
    final n1 = armonia.nivelRelacion[f1.rel] ?? 'desconocido', n2 = armonia.nivelRelacion[f2.rel] ?? 'desconocido';
    d += n1 == n2 ? 0.5 : 1.0;
  }
  d += (f1.de - f2.de).abs() / 0.25;
  return d;
}

/// Un cambio afinado a mano: la firma de la pareja y cómo se hizo (tipo, curva, segundos, tempo y el ecualizador
/// de la que entra).
class CambioGrabado {
  const CambioGrabado({required this.firma, required this.tipo, required this.curva, required this.segundos,
      required this.tempo, this.compases = 0, this.eq = const [0, 0, 0], required this.nombre, required this.fecha});
  final FirmaPareja firma;
  final TipoTransicion tipo;
  final CurvaFader curva;
  final double segundos;
  final bool tempo;
  /// Los compases de la plantilla con la que se hizo (0: los segundos mandan). En el DJ en vivo, al compás.
  final int compases;
  final List<int> eq;
  final String nombre;
  final DateTime fecha;

  /// En el mismo formato que la PC (`set_dj.guardar_grabada`): {firma, paso: {entra, dur, tipo, curva, tempo,
  /// graves}, nombre, fecha (segundos), eq}, para que un cambio guardado se lea igual en los dos lados.
  Map<String, Object> aJson() => {
        'firma': firma.aJson(),
        'paso': {
          'entra': (segundos + 2).round().clamp(entraMin.round(), entraMax.round()), 'dur': segundos.round(),
          'tipo': tipo.name, 'curva': curva.name, 'tempo': tempo, 'graves': tipo == TipoTransicion.graves,
          if (compases > 0) 'compases': compases,
        },
        'nombre': nombre,
        'fecha': fecha.millisecondsSinceEpoch / 1000,
        if (eq.any((x) => x != 0)) 'eq': eq,
      };

  static CambioGrabado? deJson(Object? d) {
    if (d is! Map) return null;
    final f = FirmaPareja.deJson(d['firma']);
    final paso = d['paso'];
    if (f == null || paso is! Map) return null;
    final eq = d['eq'] is List ? d['eq'] as List : const [];
    final dur = paso['dur'] is num ? (paso['dur'] as num).toDouble() : 8.0;
    return CambioGrabado(
      firma: f, tipo: TipoTransicion.deNombre(paso['tipo']), curva: CurvaFader.deNombre(paso['curva']),
      segundos: dur.clamp(fundidoMin, fundidoMax), tempo: paso['tempo'] != false,
      compases: paso['compases'] is num ? (paso['compases'] as num).round().clamp(0, 32) : 0,
      eq: [for (var i = 0; i < 3; i++) i < eq.length && eq[i] is num ? (eq[i] as num).round().clamp(-12, 12) : 0],
      nombre: '${d['nombre'] ?? 'Cambio guardado'}',
      fecha: d['fecha'] is num
          ? DateTime.fromMillisecondsSinceEpoch(((d['fecha'] as num) * 1000).round())
          : DateTime(2026),
    );
  }

  /// Una línea sin jerga.
  String get descripcion {
    final largo = tipo == TipoTransicion.corte
        ? 'al instante'
        : compases > 0 ? '$compases compases' : '${segundos.round()} s';
    var t = '${tipo.nombre}, $largo · ${firma.bpm.round()} BPM';
    if (firma.dt.abs() >= 0.01) t += ' (${firma.dt > 0 ? '+' : ''}${(firma.dt * 100).round()} % la siguiente)';
    if (firma.de >= 0.15) t += ' · sube la energía';
    if (firma.de <= -0.15) t += ' · baja la energía';
    return t;
  }
}

/// Los cambios grabados (en el estado de la colección: viajan con la copia de seguridad del teléfono).
class CambiosGrabados {
  CambiosGrabados._();

  static const clave = 'transiciones_grabadas';
  static const maximo = 40;
  static const parecidoMax = 1.5;

  static Future<List<CambioGrabado>> leer(Coleccion c) async {
    final d = await c.estado(clave);
    return [for (final x in (d is List ? d : const [])) if (CambioGrabado.deJson(x) != null) CambioGrabado.deJson(x)!];
  }

  static Future<void> _escribir(Coleccion c, List<CambioGrabado> l) =>
      c.guardarEstado(clave, [for (final x in l.take(maximo)) x.aJson()]);

  /// Guarda el cambio [paso] (de la canción que sale hacia la siguiente) para esta clase de pareja. Si ya había
  /// uno casi igual, lo reemplaza. FormatException si falta el ritmo de alguna.
  static Future<CambioGrabado> guardar(Coleccion c, AnalisisRitmo? a, AnalisisRitmo? b, PasoMezcla paso,
      {String nombre = 'Cambio guardado', List<int> eqEntra = const [0, 0, 0], int compases = 0,
      DateTime? ahora}) async {
    final f = firmaPareja(a, b);
    if (f == null) throw const FormatException('Para guardar el cambio hace falta saber el ritmo de las dos canciones');
    final g = CambioGrabado(firma: f, tipo: paso.tipo, curva: paso.curva, segundos: paso.fundidoEfectivo,
        tempo: paso.igualarTempo, compases: compases, eq: List.of(eqEntra),
        nombre: nombre.length > 120 ? nombre.substring(0, 120) : nombre, fecha: ahora ?? DateTime.now());
    final viejas = [for (final x in await leer(c)) if (distanciaFirma(x.firma, f) > 0.25) x];
    await _escribir(c, [g, ...viejas]);
    return g;
  }

  static Future<void> borrar(Coleccion c, int i) async {
    final l = await leer(c);
    if (i < 0 || i >= l.length) return;
    l.removeAt(i);
    await _escribir(c, l);
  }

  /// El que mejor le va a esta pareja (o null si ninguno se le parece).
  static CambioGrabado? buscar(List<CambioGrabado> l, AnalisisRitmo? a, AnalisisRitmo? b, {double maximo = parecidoMax}) {
    final f = firmaPareja(a, b);
    if (f == null) return null;
    CambioGrabado? mejor;
    var dm = double.infinity;
    for (final g in l) {
      final d = distanciaFirma(g.firma, f);
      if (d <= maximo && d < dm) {
        dm = d;
        mejor = g;
      }
    }
    return mejor;
  }
}
