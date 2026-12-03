/// Canciones repetidas por su sonido, no por su nombre (mismas cuentas que Caudal Escritorio:
/// escritorio/descargador/huella_acustica.py).
///
/// Cada canción se resume en una «huella»: del audio en mono a 5512 Hz se toman cuadros de 0,37 s
/// cada 23 ms, se mide la energía de 33 bandas entre 300 y 2000 Hz y se guardan 32 bits por cuadro:
/// el signo de cómo cambia la diferencia entre bandas vecinas en ~90 ms (Haitsma y Kalker). Ese
/// signo no cambia al recomprimir ni al subir o bajar el volumen; sí con otra interpretación.
///
/// Dos huellas se comparan deslizando una sobre la otra (hasta ±20 s) y contando los bits que
/// difieren (BER). Antes se mira el «contorno» (energía cada medio segundo en 4 bandas): si no se
/// parece en ningún desfase, no se compara fino. La decisión siempre es acústica.
///
/// Lógica pura (sin ffmpeg ni pantallas): se prueba con audio sintético.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

class HuellaAcustica {
  static const hz = 5512;
  static const ventana = 2048; // 0,37 s
  static const salto = 128; // 23 ms
  static const pasoT = 4; // los bits miran cómo cambia en 4 cuadros (~93 ms)
  static const segundos = 90; // lo que se escucha de cada canción (desde el principio)
  static const fMin = 300.0, fMax = 2000.0;
  static const bandas = 33; // 33 bandas -> 32 bits por cuadro
  static const piso = 1e-2; // piso de energía relativo: las bandas casi vacías no deciden
  static const grupos = [(0, 8), (8, 16), (16, 24), (24, 33)];
  static const contornoCuadros = 22; // cuadros por bloque del contorno (~0,51 s)
  static const contornoS = contornoCuadros * salto / hz;
  static const version = 1;
  static const maxDesfaseS = 20.0;
  static const solapeMinS = 20.0;
  static const contornoMin = 0.45;

  // BER -> parecido: 0,10 o menos es 100 %, 0,42 o más es 0 %
  static const berIgual = 0.10, berNada = 0.42;
  static const mismaGrabacion = 0.62; // desde aquí es la misma grabación (BER <= ~0,22)
  static const parecida = 0.28; // desde aquí se enseña como «parecida», sin proponer borrar

  static double get cps => hz / salto;
}

/// Lo que se guarda de una canción.
class DatosHuella {
  const DatosHuella(this.huella, this.contorno);

  final Uint32List huella;
  final List<List<double>> contorno;
}

/// Resultado de comparar dos huellas.
class Comparacion {
  const Comparacion({required this.parecido, required this.ber, required this.desfaseS, required this.solapeS});

  static const nada = Comparacion(parecido: 0, ber: 0.5, desfaseS: 0, solapeS: 0);

  final double parecido; // 0..1
  final double ber;
  final double desfaseS; // cuánto empieza después la segunda
  final double solapeS;

  Map<String, dynamic> aJson() => {'parecido': parecido, 'ber': ber, 'desfase_s': desfaseS, 'solape_s': solapeS};
}

double _redondear(double v, int decimales) {
  final f = pow(10, decimales);
  return (v * f).round() / f;
}

/// Transformada rápida de Fourier (tamaño potencia de dos), en el sitio.
class _Fft {
  _Fft(this.n)
      : _cos = Float64List(n ~/ 2),
        _sen = Float64List(n ~/ 2) {
    for (var i = 0; i < n ~/ 2; i++) {
      _cos[i] = cos(2 * pi * i / n);
      _sen[i] = -sin(2 * pi * i / n);
    }
  }

  final int n;
  final Float64List _cos, _sen;

  void directa(Float64List re, Float64List im) {
    for (var i = 1, j = 0; i < n; i++) {
      var bit = n >> 1;
      for (; j & bit != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        final tr = re[i], ti = im[i];
        re[i] = re[j];
        im[i] = im[j];
        re[j] = tr;
        im[j] = ti;
      }
    }
    for (var largo = 2; largo <= n; largo <<= 1) {
      final mitad = largo >> 1, paso = n ~/ largo;
      for (var i = 0; i < n; i += largo) {
        for (var k = 0, t = 0; k < mitad; k++, t += paso) {
          final a = i + k, b = a + mitad;
          final xr = re[b] * _cos[t] - im[b] * _sen[t], xi = re[b] * _sen[t] + im[b] * _cos[t];
          re[b] = re[a] - xr;
          im[b] = im[a] - xi;
          re[a] += xr;
          im[a] += xi;
        }
      }
    }
  }
}

/// Energía (log, con piso) de las 33 bandas en cada cuadro.
List<Float64List> _energias(Float64List x) {
  const v = HuellaAcustica.ventana, s = HuellaAcustica.salto, nb = HuellaAcustica.bandas;
  final n = 1 + (x.length - v) ~/ s;
  final w = Float64List(v);
  for (var i = 0; i < v; i++) {
    w[i] = 0.5 - 0.5 * cos(2 * pi * i / (v - 1));
  }
  final bordes = List<int>.generate(nb + 1, (k) {
    final f = HuellaAcustica.fMin * pow(HuellaAcustica.fMax / HuellaAcustica.fMin, k / nb);
    return (f / (HuellaAcustica.hz / v)).round();
  });
  final fft = _Fft(v);
  final re = Float64List(v), im = Float64List(v);
  final e = List<Float64List>.generate(n, (_) => Float64List(nb));
  var suma = 0.0;
  for (var c = 0; c < n; c++) {
    final ini = c * s;
    for (var i = 0; i < v; i++) {
      re[i] = x[ini + i] * w[i];
      im[i] = 0;
    }
    fft.directa(re, im);
    final fila = e[c];
    for (var b = 0; b < nb; b++) {
      final hasta = max(bordes[b] + 1, bordes[b + 1]);
      var t = 0.0;
      for (var k = bordes[b]; k < hasta; k++) {
        t += re[k] * re[k] + im[k] * im[k];
      }
      fila[b] = t;
      suma += t;
    }
  }
  final media = n == 0 ? 0.0 : suma / (n * nb);
  final sumar = HuellaAcustica.piso * media + 1e-12;
  for (final fila in e) {
    for (var b = 0; b < nb; b++) {
      fila[b] = log(fila[b] + sumar) / ln10;
    }
  }
  return e;
}

List<List<double>> _contorno(List<Float64List> e) {
  const porBloque = HuellaAcustica.contornoCuadros;
  final nb = e.length ~/ porBloque;
  final salida = <List<double>>[];
  for (final (a, b) in HuellaAcustica.grupos) {
    final g = Float64List(nb);
    for (var k = 0; k < nb; k++) {
      var t = 0.0;
      for (var c = k * porBloque; c < (k + 1) * porBloque; c++) {
        var m = 0.0;
        for (var j = a; j < b; j++) {
          m += e[c][j];
        }
        t += m / (b - a);
      }
      g[k] = t / porBloque;
    }
    final media = nb == 0 ? 0.0 : g.fold<double>(0, (s, v) => s + v) / nb;
    var var2 = 0.0;
    for (var k = 0; k < nb; k++) {
      g[k] -= media;
      var2 += g[k] * g[k];
    }
    var sd = nb == 0 ? 0.0 : sqrt(var2 / nb);
    if (sd == 0) sd = 1;
    salida.add([for (final v in g) _redondear(v / sd, 3)]);
  }
  return salida;
}

/// Huella y contorno de audio mono a 5512 Hz (de -1 a 1, o enteros de 16 bits), o null si dura
/// menos de ~5 s.
DatosHuella? analizarMuestras(List<double> muestras) {
  final x = Float64List.fromList(muestras);
  var mx = 0.0;
  for (final v in x) {
    if (v.abs() > mx) mx = v.abs();
  }
  if (mx > 2.0) {
    for (var i = 0; i < x.length; i++) {
      x[i] /= 32768.0;
    }
  }
  if (1 + (x.length - HuellaAcustica.ventana) ~/ HuellaAcustica.salto < 200) return null;
  final e = _energias(x);
  const p = HuellaAcustica.pasoT;
  final n = e.length - p;
  final huella = Uint32List(max(0, n));
  for (var c = 0; c < n; c++) {
    var valor = 0;
    for (var b = 0; b < 32; b++) {
      final d1 = e[c + p][b] - e[c + p][b + 1];
      final d0 = e[c][b] - e[c][b + 1];
      if (d1 - d0 > 0) valor |= 1 << b;
    }
    huella[c] = valor;
  }
  return DatosHuella(huella, _contorno(e));
}

int _popcount32(int v) {
  v = v - ((v >> 1) & 0x55555555);
  v = (v & 0x33333333) + ((v >> 2) & 0x33333333);
  v = (v + (v >> 4)) & 0x0F0F0F0F;
  return ((v * 0x01010101) & 0xFFFFFFFF) >> 24;
}

/// BER de `a[i]` contra `b[i - d]` en lo que se solapan, y cuántos cuadros.
(double, int) _berEn(Uint32List a, Uint32List b, int d, [int paso = 1]) {
  final i0 = max(0, d), i1 = min(a.length, b.length + d);
  if (i1 - i0 <= 0) return (1.0, 0);
  var bits = 0, cuenta = 0;
  for (var i = i0; i < i1; i += paso) {
    bits += _popcount32(a[i] ^ b[i - d]);
    cuenta++;
  }
  return (bits / (32.0 * cuenta), i1 - i0);
}

double parecidoDeBer(double ber) =>
    ((HuellaAcustica.berNada - ber) / (HuellaAcustica.berNada - HuellaAcustica.berIgual)).clamp(0.0, 1.0);

/// Compara dos huellas. Con [desfasesS] (lo que sugiere el contorno) solo se busca a ±0,75 s de
/// esos; si no, en todo ±[maxDesfaseS], primero a saltos (1 de cada 4 cuadros) y luego fino.
Comparacion comparar(Uint32List h1, Uint32List h2,
    {double maxDesfaseS = HuellaAcustica.maxDesfaseS, List<double>? desfasesS}) {
  if (h1.isEmpty || h2.isEmpty) return Comparacion.nada;
  final cps = HuellaAcustica.cps;
  final tope = (maxDesfaseS * cps).floor();
  final minimo = min(HuellaAcustica.solapeMinS * cps, 0.6 * min(h1.length, h2.length)).floor();
  Iterable<int> probar;
  if (desfasesS != null && desfasesS.isNotEmpty) {
    final radio = (0.75 * cps).floor();
    final centros = {for (final s in desfasesS) (-s * cps).round()};
    probar = ({
      for (final c in centros)
        for (var d = c - radio; d <= c + radio; d++)
          if (d >= -tope && d <= tope) d
    }.toList()
      ..sort());
  } else {
    probar = [for (var d = -tope; d <= tope; d++) d];
  }
  var mejor = (1.0, 0, 0);
  for (final d in probar) {
    final (ber, n) = _berEn(h1, h2, d, 4);
    if (n >= minimo && ber < mejor.$1) mejor = (ber, d, n);
  }
  if (mejor.$3 == 0) return Comparacion.nada;
  (double, int, int)? fino;
  for (var d = mejor.$2 - 4; d <= mejor.$2 + 4; d++) {
    final (ber, n) = _berEn(h1, h2, d);
    if (n < minimo) continue;
    if (fino == null || ber < fino.$1 || (ber == fino.$1 && d < fino.$2)) fino = (ber, d, n);
  }
  final (ber, d, n) = fino ?? mejor;
  return Comparacion(
      parecido: _redondear(parecidoDeBer(ber), 3),
      ber: _redondear(ber, 4),
      desfaseS: _redondear(-d / cps, 2),
      solapeS: _redondear(n / cps, 1));
}

/// Los [n] mejores desfases del contorno: [(parecido -1..1, desfase en s)].
List<(double, double)> desfasesPorContorno(List<List<double>>? c1, List<List<double>>? c2,
    {double maxDesfaseS = HuellaAcustica.maxDesfaseS, int n = 2}) {
  if (c1 == null || c2 == null || c1.isEmpty || c1.length != c2.length) return [];
  final la = c1[0].length, lb = c2[0].length;
  final tope = (maxDesfaseS / HuellaAcustica.contornoS).floor();
  final minimo = min(HuellaAcustica.solapeMinS / HuellaAcustica.contornoS, 0.6 * min(la, lb)).floor();
  if (minimo <= 0) return [];
  final salida = <(double, double)>[];
  for (var d = -tope; d <= tope; d++) {
    final solape = min(la, lb + d) - max(0, d);
    if (solape < minimo) continue;
    var t = 0.0;
    for (var k = 0; k < c1.length; k++) {
      final a = c1[k], b = c2[k];
      // a[m + d] contra b[m]
      for (var m = max(0, -d); m < min(lb, la - d); m++) {
        t += a[m + d] * b[m];
      }
    }
    salida.add((t / (c1.length * solape), -d * HuellaAcustica.contornoS));
  }
  salida.sort((x, y) => x.$1 != y.$1 ? y.$1.compareTo(x.$1) : y.$2.compareTo(x.$2));
  final elegidos = <(double, double)>[];
  for (final (p, s) in salida) {
    if (elegidos.every((e) => (s - e.$2).abs() > 2.0)) elegidos.add((_redondear(p, 3), s));
    if (elegidos.length >= n) break;
  }
  return elegidos;
}

// ================================================================ empaquetar

/// La huella en base64 (4 bytes por cuadro, little endian), igual que en escritorio.
String huellaATexto(Uint32List h) {
  final b = ByteData(h.length * 4);
  for (var i = 0; i < h.length; i++) {
    b.setUint32(i * 4, h[i], Endian.little);
  }
  return base64Encode(b.buffer.asUint8List());
}

Uint32List huellaDeTexto(String t) {
  final datos = base64Decode(t);
  final n = datos.length ~/ 4;
  final b = ByteData.sublistView(datos);
  return Uint32List.fromList([for (var i = 0; i < n; i++) b.getUint32(i * 4, Endian.little)]);
}

// ================================================================ quién se compara con quién

final _adornos = RegExp(
    r'[\(\[][^\)\]]*(official|oficial|video|vídeo|lyrics?|letra|audio|hd|hq|4k|mv|visualizer|remaster(ed)?|en vivo|live|directo|version|versión)[^\)\]]*[\)\]]',
    caseSensitive: false);

const _tildes = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a', 'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i', 'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u', 'ñ': 'n', 'ç': 'c',
};

/// Minúsculas sin tildes (la «ñ» pasa a «n», como el NFD de escritorio).
String plano(String t) {
  final b = StringBuffer();
  for (final c in t.toLowerCase().split('')) {
    b.write(_tildes[c] ?? c);
  }
  return b.toString();
}

String _soloLetras(String t) => plano(t).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// Título comparable: sin «(Official Video)», tildes ni «Artista - » delante.
String tituloNormal(Map<String, dynamic> p) {
  var t = _soloLetras('${p['titulo'] ?? ''}'.replaceAll(_adornos, ''));
  final artista = _soloLetras('${p['artista'] ?? ''}');
  if (artista.isNotEmpty && t.startsWith('$artista ') && t.length > artista.length + 2) {
    t = t.substring(artista.length).trim();
  }
  return t;
}

/// Duraciones que podrían ser la misma grabación (±10 % o ±15 s; sin dato, sí).
bool duracionCercana(num? d1, num? d2) {
  if (d1 == null || d2 == null || d1 == 0 || d2 == 0) return true;
  return (d1 - d2).abs() <= max(15.0, 0.10 * max(d1, d2));
}

/// Lo que hace falta de cada canción para agruparlas.
class ItemHuella {
  ItemHuella({required this.clave, required this.huella, required this.contorno, this.duracion = 0,
      this.tituloN = '', this.pista = const {}});

  final String clave;
  final Uint32List huella;
  final List<List<double>> contorno;
  final double duracion;
  final String tituloN;
  final Map<String, dynamic> pista;
}

/// Pares (i, j, desfases) que merece la pena escuchar (desfases null: mismo título, contorno distinto).
List<(int, int, List<double>?)> paresCandidatos(List<ItemHuella> items,
    {double contornoMin = HuellaAcustica.contornoMin}) {
  final pares = <(int, int, List<double>?)>[];
  for (var i = 0; i < items.length; i++) {
    for (var j = i + 1; j < items.length; j++) {
      final ti = items[i].tituloN, tj = items[j].tituloN;
      final mismoTitulo = ti.isNotEmpty && ti == tj;
      if (!mismoTitulo && !duracionCercana(items[i].duracion, items[j].duracion)) continue;
      final lags = desfasesPorContorno(items[i].contorno, items[j].contorno);
      final buenos = [for (final (p, s) in lags) if (p >= contornoMin) s];
      if (buenos.isNotEmpty) {
        pares.add((i, j, buenos));
      } else if (mismoTitulo) {
        pares.add((i, j, null));
      }
    }
  }
  return pares;
}

/// Un grupo de canciones que suenan igual (o parecido).
class GrupoDuplicados {
  GrupoDuplicados(this.miembros, this.parecidos);

  final List<int> miembros;
  final Map<(int, int), Comparacion> parecidos;

  double get mejorParecido => parecidos.values.fold(0.0, (m, r) => max(m, r.parecido));

  /// El parecido medido entre dos miembros (null si no se comparó directo).
  double? entre(int i, int j) => parecidos[(min(i, j), max(i, j))]?.parecido;
}

typedef CompararPar = Comparacion Function(ItemHuella a, ItemHuella b, List<double>? desfases);

/// Grupos de 2 o más, del más seguro al menos.
List<GrupoDuplicados> agrupar(List<ItemHuella> items,
    {CompararPar? compararPar, double contornoMin = HuellaAcustica.contornoMin,
    void Function(int hecho, int total)? alAvanzar}) {
  compararPar ??= (a, b, desfases) => comparar(a.huella, b.huella, desfasesS: desfases);
  final pares = paresCandidatos(items, contornoMin: contornoMin);
  final padre = List<int>.generate(items.length, (i) => i);
  int raiz(int i) {
    while (padre[i] != i) {
      padre[i] = padre[padre[i]];
      i = padre[i];
    }
    return i;
  }

  final resultados = <(int, int), Comparacion>{};
  for (var k = 0; k < pares.length; k++) {
    final (i, j, desfases) = pares[k];
    alAvanzar?.call(k + 1, pares.length);
    final r = compararPar(items[i], items[j], desfases);
    if (r.parecido >= HuellaAcustica.parecida) {
      resultados[(i, j)] = r;
      padre[raiz(i)] = raiz(j);
    }
  }
  final grupos = <int, List<int>>{};
  for (var i = 0; i < items.length; i++) {
    grupos.putIfAbsent(raiz(i), () => []).add(i);
  }
  final salida = <GrupoDuplicados>[];
  for (final miembros in grupos.values) {
    if (miembros.length < 2) continue;
    miembros.sort();
    salida.add(GrupoDuplicados(miembros, {
      for (final e in resultados.entries)
        if (miembros.contains(e.key.$1)) e.key: e.value
    }));
  }
  salida.sort((a, b) => b.mejorParecido.compareTo(a.mejorParecido));
  return salida;
}

// ================================================================ con cuál quedarse

/// Cuál conviene conservar: el archivo descargado, de más calidad, el que te gusta y el que más escuchas.
double puntosParaQuedarse(Map<String, dynamic> p, {bool meGusta = false, int escuchas = 0}) {
  var puntos = 0.0;
  if ('${p['archivo'] ?? ''}'.isNotEmpty) puntos += 100;
  final calidad = '${p['calidad'] ?? ''}'.toLowerCase();
  final m = RegExp(r'(\d{2,4})\s*k').firstMatch(calidad);
  if (m != null) {
    puntos += min(40, int.parse(m.group(1)!) / 8);
  } else if (calidad.contains('flac') || calidad.contains('wav')) {
    puntos += 45;
  }
  final tam = p['tamano'];
  puntos += min(20, (tam is num ? tam : 0) / 1e6);
  if (meGusta) puntos += 15;
  puntos += min(15, escuchas);
  return puntos;
}

/// Qué hacer con cada miembro: 'conservar', 'quitar' (misma grabación que la elegida) u
/// 'otra_version' (parecida pero no igual: decide la persona).
(int, List<(int, String)>) proponer(GrupoDuplicados grupo, List<ItemHuella> items,
    {bool Function(String clave)? meGusta, int Function(String clave)? escuchas}) {
  double puntos(int i) => puntosParaQuedarse(items[i].pista,
      meGusta: meGusta?.call(items[i].clave) ?? false, escuchas: escuchas?.call(items[i].clave) ?? 0);
  var mejor = grupo.miembros.first;
  for (final i in grupo.miembros) {
    if (puntos(i) > puntos(mejor)) mejor = i;
  }
  final salida = <(int, String)>[];
  for (final i in grupo.miembros) {
    if (i == mejor) {
      salida.add((i, 'conservar'));
      continue;
    }
    var par = grupo.entre(i, mejor);
    par ??= [
      for (final e in grupo.parecidos.entries)
        if (e.key.$1 == i || e.key.$2 == i) e.value.parecido
    ].fold<double>(1.0, (a, b) => min(a, b));
    salida.add((i, par >= HuellaAcustica.mismaGrabacion ? 'quitar' : 'otra_version'));
  }
  return (mejor, salida);
}
