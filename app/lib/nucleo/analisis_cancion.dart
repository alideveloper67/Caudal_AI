import 'dart:math';
import 'dart:typed_data';

import 'armonia.dart';
import 'ritmo.dart';

/// Analisis de una cancion para mezclarla como un DJ: tempo, rejilla de pulsos,
/// compas, frases, secciones, energia por bandas y tonalidad (Camelot).
///
/// Es el mismo algoritmo que `escritorio/descargador/analisis_audio.py` (mismas
/// constantes, mismos pasos y mismos campos), escrito en Dart sin paquetes: una FFT
/// radix-2 propia. Se le pasa la cancion entera en mono a 11 025 Hz y corre en un
/// isolate (ver `AnalizadorRitmo`). El formato del resultado esta en [AnalisisRitmo].

const int srAnalisis = 11025;
const int nRitmo = 512; // ventana del espectro del ritmo (46 ms)
const int saltoRitmo = 128; // 11,6 ms entre cuadros
const double fpsRitmo = srAnalisis / saltoRitmo;
const int nTono = 4096; // ventana del espectro de la tonalidad (2,7 Hz por banda)
const int saltoTono = 2048;
const double bpmMinAnalisis = 70, bpmMaxAnalisis = 180, bpmCentro = 122;
const double _gamma = 10; // compresion logaritmica del espectro
const double _alfa = 100; // lo que cuesta, al seguir los pulsos, apartarse del periodo
const double toleranciaRejilla = 0.02; // s
const int _minTramo = 16;
const double claridadMin = 0.04; // por debajo, no hay pulso (ruido): bpm 0
const double desfaseAtaque = 0.0105; // s: medido con golpes sinteticos
const int columnasAnalisis = 64;
const int compasesFrase = 8;
const int versionAnalisis = 3;
const double _hzGraves = 200, _hzAgudos = 2000, _hzCromaMin = 55, _hzCromaMax = 2000;

double _limitar(double v, [double a = 0, double b = 1]) => v < a ? a : (v > b ? b : v);
int _redondear(double x) => (x + 0.5).floor();
double _log10(double x) => log(x) / ln10;
double _log2(double x) => log(x) / ln2;
double _r(double x, int dec) {
  final f = pow(10, dec).toDouble();
  return (x * f).round() / f;
}

/// Percentil q (0..100) con interpolacion lineal (igual que en Python).
double percentil(Iterable<double> valores, double q) {
  final v = valores.toList()..sort();
  if (v.isEmpty) return 0;
  final pos = (v.length - 1) * q / 100;
  final i = pos.floor();
  final f = pos - i;
  if (i + 1 >= v.length) return v.last;
  return v[i] * (1 - f) + v[i + 1] * f;
}

// ================================================================ FFT

/// FFT real de [n] puntos (potencia de 2) con una compleja de n/2.
class FftReal {
  FftReal(this.n)
      : m = n ~/ 2,
        _re = Float64List(n ~/ 2),
        _im = Float64List(n ~/ 2),
        _rev = Int32List(n ~/ 2),
        _cosM = Float64List(n ~/ 4 + 1),
        _sinM = Float64List(n ~/ 4 + 1),
        _cosN = Float64List(n ~/ 2 + 1),
        _sinN = Float64List(n ~/ 2 + 1) {
    assert(n >= 4 && (n & (n - 1)) == 0);
    var bits = 0;
    while ((1 << bits) < m) {
      bits++;
    }
    for (var i = 0; i < m; i++) {
      var r = 0;
      for (var b = 0; b < bits; b++) {
        if ((i >> b) & 1 == 1) r |= 1 << (bits - 1 - b);
      }
      _rev[i] = r;
    }
    for (var k = 0; k <= m ~/ 2; k++) {
      _cosM[k] = cos(2 * pi * k / m);
      _sinM[k] = sin(2 * pi * k / m);
    }
    for (var k = 0; k <= m; k++) {
      _cosN[k] = cos(2 * pi * k / n);
      _sinN[k] = sin(2 * pi * k / n);
    }
  }

  final int n, m;
  final Float64List _re, _im, _cosM, _sinM, _cosN, _sinN;
  final Int32List _rev;

  /// Modulos de las bandas 0..n/2 de `x[inicio .. inicio+n) * ventana` en [salida].
  void modulos(List<double> x, int inicio, Float64List ventana, Float64List salida) {
    final re = _re, im = _im;
    for (var i = 0; i < m; i++) {
      final j = _rev[i];
      re[j] = x[inicio + 2 * i] * ventana[2 * i];
      im[j] = x[inicio + 2 * i + 1] * ventana[2 * i + 1];
    }
    for (var tam = 2; tam <= m; tam <<= 1) {
      final mitad = tam >> 1;
      final paso = m ~/ tam;
      for (var ini = 0; ini < m; ini += tam) {
        for (var k = 0; k < mitad; k++) {
          final wr = _cosM[k * paso], wi = -_sinM[k * paso];
          final a = ini + k, b = a + mitad;
          final tr = re[b] * wr - im[b] * wi;
          final ti = re[b] * wi + im[b] * wr;
          re[b] = re[a] - tr;
          im[b] = im[a] - ti;
          re[a] += tr;
          im[a] += ti;
        }
      }
    }
    for (var k = 0; k <= m; k++) {
      final k1 = k % m, k2 = (m - k) % m;
      final zr = re[k1], zi = im[k1], zr2 = re[k2], zi2 = im[k2];
      final er = (zr + zr2) / 2, ei = (zi - zi2) / 2;
      final or = (zi + zi2) / 2, oi = -(zr - zr2) / 2;
      final c = _cosN[k], s = _sinN[k];
      final xr = er + c * or + s * oi;
      final xi = ei + c * oi - s * or;
      salida[k] = sqrt(xr * xr + xi * xi);
    }
  }
}

Float64List _hann(int n) {
  final w = Float64List(n);
  for (var i = 0; i < n; i++) {
    w[i] = 0.5 - 0.5 * cos(2 * pi * i / n);
  }
  return w;
}

// ================================================================ senal y espectros

/// Muestras de -1 a 1 a [hz] Hz llevadas a 11 025 Hz (interpolacion lineal).
List<double> aSrAnalisis(List<double> x, int hz) {
  if (hz == srAnalisis || x.length < 2) return x;
  final n = (x.length * srAnalisis / hz).floor();
  final salida = Float32List(n);
  final paso = hz / srAnalisis;
  for (var i = 0; i < n; i++) {
    final pos = i * paso;
    final k = pos.floor();
    if (k + 1 >= x.length) {
      salida[i] = x.last;
    } else {
      final f = pos - k;
      salida[i] = x[k] * (1 - f) + x[k + 1] * f;
    }
  }
  return salida;
}

class EspectroRitmo {
  EspectroRitmo(this.flujo, this.flujoBajo, this.pot, this.ms);
  final Float64List flujo, flujoBajo, ms;
  final List<Float64List> pot; // graves, medios, agudos
  int get cuadros => flujo.length;
}

/// Por cuadro (512 muestras cada 128): flujo espectral (cada banda pesa lo mismo) y
/// solo de graves, potencia de graves/medios/agudos y potencia media de la senal.
EspectroRitmo espectroRitmo(List<double> x) {
  final F = x.length >= nRitmo ? 1 + (x.length - nRitmo) ~/ saltoRitmo : 0;
  final w = _hann(nRitmo);
  final hz = srAnalisis / nRitmo;
  final kg = (_hzGraves / hz).floor(), km = (_hzAgudos / hz).floor();
  final nb = nRitmo ~/ 2;
  final flujo = Float64List(F), flujoBajo = Float64List(F);
  final pot = [Float64List(F), Float64List(F), Float64List(F)];
  final fft = FftReal(nRitmo);
  final mag = Float64List(nb + 1);
  var lg = Float64List(nb + 1), ant = Float64List(nb + 1);
  for (var t = 0; t < F; t++) {
    fft.modulos(x, t * saltoRitmo, w, mag);
    var pg = 0.0, pm = 0.0, pa = 0.0;
    for (var k = 0; k <= nb; k++) {
      lg[k] = log(1 + _gamma * mag[k]);
      final p2 = mag[k] * mag[k];
      if (k >= 1 && k <= kg) {
        pg += p2;
      } else if (k > kg && k <= km) {
        pm += p2;
      } else if (k > km) {
        pa += p2;
      }
    }
    pot[0][t] = pg;
    pot[1][t] = pm;
    pot[2][t] = pa;
    if (t > 0) {
      var g = 0.0, md = 0.0, ag = 0.0;
      for (var k = 1; k <= nb; k++) {
        final d = lg[k] - ant[k];
        if (d <= 0) continue;
        if (k <= kg) {
          g += d;
        } else if (k <= km) {
          md += d;
        } else {
          ag += d;
        }
      }
      g /= kg;
      flujo[t] = g + md / (km - kg) + ag / (nb - km);
      flujoBajo[t] = g;
    }
    final tmp = ant;
    ant = lg;
    lg = tmp;
  }
  // potencia media de cada cuadro con sumas de bloques de 128
  final ms = Float64List(F);
  final nbloques = F + nRitmo ~/ saltoRitmo;
  final bloques = Float64List(nbloques);
  for (var j = 0; j < nbloques; j++) {
    var s = 0.0;
    final fin = min(x.length, (j + 1) * saltoRitmo);
    for (var i = j * saltoRitmo; i < fin; i++) {
      s += x[i] * x[i];
    }
    bloques[j] = s;
  }
  for (var t = 0; t < F; t++) {
    ms[t] = (bloques[t] + bloques[t + 1] + bloques[t + 2] + bloques[t + 3]) / nRitmo;
  }
  return EspectroRitmo(flujo, flujoBajo, pot, ms);
}

/// Media de v[i-radio .. i+radio] (en los bordes, de lo que hay).
Float64List mediaMovil(List<double> v, int radio) {
  final n = v.length;
  final acum = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    acum[i + 1] = acum[i] + v[i];
  }
  final salida = Float64List(n);
  for (var i = 0; i < n; i++) {
    final a = max(0, i - radio), b = min(n, i + radio + 1);
    salida[i] = (acum[b] - acum[a]) / (b - a);
  }
  return salida;
}

/// Envolvente de ataques: el flujo menos su media de ±0,4 s, sin negativos.
Float64List realzar(List<double> flujo) {
  final m = mediaMovil(flujo, _redondear(0.4 * fpsRitmo));
  final s = Float64List(flujo.length);
  for (var i = 0; i < flujo.length; i++) {
    s[i] = max(0.0, flujo[i] - m[i]);
  }
  return s;
}

class CromaCuadros {
  CromaCuadros(this.croma, this.pesos, this.afinacion);
  final List<Float64List> croma; // por cuadro, 12 valores (suma 1, o ceros)
  final Float64List pesos;
  final double afinacion;
}

/// Croma por cuadro (4096 muestras cada 2048) de 55 Hz a 2 kHz, con la afinacion
/// estimada por los picos del espectro.
CromaCuadros cromaDe(List<double> x) {
  final cuadros2 = x.length >= nTono ? 1 + (x.length - nTono) ~/ saltoTono : 0;
  if (cuadros2 == 0) return CromaCuadros([], Float64List(0), 0);
  final hz = srAnalisis / nTono;
  final k0 = (_hzCromaMin / hz).ceil(), k1 = (_hzCromaMax / hz).floor();
  final w = _hann(nTono);
  final fft = FftReal(nTono);
  final todo = Float64List(nTono ~/ 2 + 1);
  final anchoK = k1 - k0 + 1;
  final mag = List<Float64List>.generate(cuadros2, (_) => Float64List(anchoK));
  final pot = Float64List(cuadros2);
  var s = 0.0, c = 0.0;
  for (var f = 0; f < cuadros2; f++) {
    fft.modulos(x, f * saltoTono, w, todo);
    var p = 0.0;
    for (var k = 1; k <= nTono ~/ 2; k++) {
      p += todo[k] * todo[k];
    }
    pot[f] = p;
    var tope = 0.0;
    for (var k = k0; k <= k1; k++) {
      mag[f][k - k0] = todo[k];
      if (todo[k] > tope) tope = todo[k];
    }
    if (tope <= 0) continue;
    for (var k = k0; k <= k1; k++) {
      final centro = todo[k], izq = todo[k - 1], der = todo[k + 1];
      if (!(centro > izq && centro >= der && centro > 0.1 * tope)) continue;
      final den = izq - 2 * centro + der;
      final delta = den != 0 ? _limitar(0.5 * (izq - der) / den, -0.5, 0.5) : 0.0;
      final pt = 12 * _log2(max((k + delta) * hz, 1e-9) / 440) + 69;
      final ang = 2 * pi * (pt - (pt + 0.5).floor());
      s += centro * sin(ang);
      c += centro * cos(ang);
    }
  }
  final afinacion = (s != 0 || c != 0) ? atan2(s, c) / (2 * pi) : 0.0;
  final clase = Int32List(anchoK);
  final peso = Float64List(anchoK);
  for (var k = k0; k <= k1; k++) {
    final p = 12 * _log2(k * hz / 440) + 69 - afinacion;
    final nota = (p + 0.5).floor();
    peso[k - k0] = max(0.0, 1 - 2 * (p - nota).abs());
    clase[k - k0] = nota % 12;
  }
  final tope = pot.reduce(max);
  final croma = <Float64List>[];
  final pesos = Float64List(cuadros2);
  for (var f = 0; f < cuadros2; f++) {
    final v = Float64List(12);
    var suma = 0.0;
    for (var i = 0; i < anchoK; i++) {
      v[clase[i]] += mag[f][i] * peso[i];
    }
    for (final q in v) {
      suma += q;
    }
    final vivo = tope > 0 && pot[f] >= 1e-5 * tope && suma > 0;
    if (vivo) {
      for (var i = 0; i < 12; i++) {
        v[i] /= suma;
      }
      pesos[f] = sqrt(pot[f] / tope);
    } else {
      v.fillRange(0, 12, 0);
    }
    croma.add(v);
  }
  return CromaCuadros(croma, pesos, afinacion);
}

// ================================================================ tempo y pulsos

double _prior(double bpm) {
  final x = _log2(bpm / bpmCentro);
  return exp(-0.5 * x * x);
}

/// Autocorrelacion (media por par) de 0 a [tope] cuadros, suavizada con [1,4,6,4,1]/16.
List<double> autocorrelacion(List<double> o, int tope) {
  final F = o.length;
  final ac = Float64List(tope + 3);
  for (var lag = 0; lag < tope + 3; lag++) {
    var s = 0.0;
    for (var i = 0; i + lag < F; i++) {
      s += o[i] * o[i + lag];
    }
    ac[lag] = s / (F - lag);
  }
  final suave = <double>[ac[0]];
  for (var i = 1; i <= tope; i++) {
    final a = ac[(i - 2).abs()], b = ac[(i - 1).abs()];
    suave.add((a + 4 * b + 6 * ac[i] + 4 * ac[i + 1] + ac[i + 2]) / 16);
  }
  return suave;
}

double _interp(List<double> v, double l) {
  final i = l.floor();
  final f = l - i;
  return v[i] * (1 - f) + v[i + 1] * f;
}

List<int> _lags(double bMin, double bMax) =>
    [for (var l = (fpsRitmo * 60 / bMax).ceil(); l <= (fpsRitmo * 60 / bMin).floor(); l++) l];

double _claridad(List<double> ac, double l, List<int> lags) {
  final base = percentil([for (final k in lags) ac[k]], 50);
  if (ac[0] <= base) return 0;
  return (_interp(ac, l) - base) / (ac[0] - base);
}

/// La claridad (sin escalar) del periodo [periodo] (cuadros) en la envolvente [o].
double claridadEn(List<double> o, double periodo, {double bMin = bpmMinAnalisis, double bMax = bpmMaxAnalisis}) {
  final tope = (2 * fpsRitmo * 60 / bMin).ceil() + 2;
  if (o.length < tope * 3 || periodo + 1 > tope) return 0;
  return _claridad(autocorrelacion(o, tope), periodo, _lags(bMin, bMax));
}

/// (periodo en cuadros, claridad 0..1, manda el bombo) o null si no hay ataques.
(double, double, bool)? estimarTempo(List<double> o, List<double>? oBajo,
    {double bMin = bpmMinAnalisis, double bMax = bpmMaxAnalisis}) {
  final F = o.length;
  final lagMin = fpsRitmo * 60 / bMax, lagMax = fpsRitmo * 60 / bMin;
  final tope = (2 * lagMax).ceil() + 2;
  if (F < tope * 3) return null;
  final ac = autocorrelacion(o, tope);
  if (ac[0] <= 0) return null;
  double puntos(double l) => (_interp(ac, l) + 0.5 * _interp(ac, 2 * l)) * _prior(60 * fpsRitmo / l);
  final lags = _lags(bMin, bMax);
  final orden = List.of(lags)
    ..sort((a, b) {
      final c = puntos(b.toDouble()).compareTo(puntos(a.toDouble()));
      return c != 0 ? c : a.compareTo(b);
    });
  double? mejor;
  var mejorP = -1.0;
  for (final l0 in orden.take(4)) {
    for (var k = -20; k <= 20; k++) {
      final l = l0 + k * 0.05;
      if (l < lagMin || l > lagMax) continue;
      final p = puntos(l);
      if (p > mejorP) {
        mejor = l;
        mejorP = p;
      }
    }
  }
  if (mejor == null) return null;
  var v = ac;
  if (oBajo != null && oBajo.length == F) {
    final ab = autocorrelacion(oBajo, tope);
    if (_claridad(ab, mejor, lags) >= 0.3) v = ab;
  }
  double afinar(double l0) {
    var m = l0, mv = -1.0;
    for (var k = -10; k <= 10; k++) {
      final l = l0 + k * 0.05;
      if (l >= lagMin && l <= lagMax && _interp(v, l) > mv) {
        m = l;
        mv = _interp(v, l);
      }
    }
    return m;
  }

  if (mejor / 2 >= lagMin) {
    final rapido = afinar(mejor / 2);
    if (_interp(v, rapido) >= 0.6 * _interp(v, mejor)) mejor = rapido;
  } else if (mejor * 2 <= lagMax) {
    final lento = afinar(mejor * 2);
    if (_interp(v, mejor) < 0.6 * _interp(v, lento)) mejor = lento;
  }
  return (mejor, _limitar(_claridad(ac, mejor, lags) * 1.3), !identical(v, ac));
}

/// Pulsos (cuadros) por programacion dinamica: cada pulso suma su ataque y paga por
/// apartarse del periodo.
List<int> seguirPulsos(List<double> on, double periodo) {
  final F = on.length;
  if (F == 0) return [];
  final lo = max(1, _redondear(periodo / 2));
  final hi = max(lo + 1, _redondear(2 * periodo));
  final pen = Float64List(hi + 1);
  for (var d = lo; d <= hi; d++) {
    final x = log(d / periodo);
    pen[d] = _alfa * x * x;
  }
  final C = Float64List.fromList(on);
  final atras = Int32List(F)..fillRange(0, F, -1);
  for (var t = lo; t < F; t++) {
    final a = max(0, t - hi);
    var mejorJ = -1;
    var mejorV = double.negativeInfinity;
    for (var tau = a; tau <= t - lo; tau++) {
      final v = C[tau] - pen[t - tau];
      if (v > mejorV) {
        mejorV = v;
        mejorJ = tau;
      }
    }
    if (mejorJ >= 0 && mejorV > 0) {
      C[t] += mejorV;
      atras[t] = mejorJ;
    }
  }
  final ultimo = max(0, F - _redondear(periodo));
  var t = ultimo;
  for (var i = ultimo; i < F; i++) {
    if (C[i] > C[t]) t = i;
  }
  final salida = <int>[];
  while (t >= 0) {
    salida.add(t);
    t = atras[t];
  }
  return salida.reversed.toList();
}

double tiempoDeCuadro(double f) => (f * saltoRitmo + nRitmo / 2) / srAnalisis;
double cuadroDeTiempo(double t) => (t * srAnalisis - nRitmo / 2) / saltoRitmo;

(double, double) _recta(List<int> K, List<double> T, List<int> idx, [double? pendiente]) {
  final n = idx.length;
  var mk = 0.0, mt = 0.0;
  for (final i in idx) {
    mk += K[i];
    mt += T[i];
  }
  mk /= n;
  mt /= n;
  var p = pendiente;
  if (p == null) {
    var den = 0.0, num = 0.0;
    for (final i in idx) {
      den += (K[i] - mk) * (K[i] - mk);
    }
    for (final i in idx) {
      num += (K[i] - mk) * (T[i] - mt);
    }
    p = den > 0 ? num / den : 0.0;
  }
  return (p, mt - p * mk);
}

(double, double, double) _ajuste(List<int> K, List<double> T, int a, int b, [double? pendiente]) {
  var idx = [for (var i = a; i < b; i++) i];
  var (p, o) = _recta(K, T, idx, pendiente);
  for (var it = 0; it < 3; it++) {
    final buenos = [for (var i = a; i < b; i++) if ((T[i] - (o + p * K[i])).abs() < 0.2 * p.abs()) i];
    if (buenos.length < 4 || buenos.length == idx.length) break;
    idx = buenos;
    (p, o) = _recta(K, T, idx, pendiente);
  }
  return (p, o, percentil([for (final i in idx) (T[i] - (o + p * K[i])).abs()], 90));
}

/// El numero de pulso de cada golpe fuerte, con el periodo afinado con los 32 ultimos.
List<int> numerarPulsos(List<double> T, double periodo, {bool fijo = false}) {
  final K = <int>[0];
  final hist = <int>[0];
  var p = periodo, o = T[0];
  for (var i = 1; i < T.length; i++) {
    final u = hist.last;
    final int k = K[u] + max<int>(1, _redondear((T[i] - T[u]) / p));
    K.add(k);
    if (hist.length >= 8 && (T[i] - (o + p * k)).abs() >= 0.2 * p) continue;
    hist.add(i);
    if (!fijo && hist.length >= 8) {
      (p, o) = _recta(K, T, hist.sublist(max(0, hist.length - 32)));
    } else {
      o = T[i] - p * k;
    }
  }
  return K;
}

/// La rejilla desde los pulsos seguidos, o [] si hay muy pocos pulsos claros.
List<TramoRejilla> rejillaDePulsos(List<double> on, List<int> cuadros, double periodo, double duracion,
    {double? bpmFijo}) {
  final F = on.length;
  final tiempos = <double>[], fuerzas = <double>[];
  for (final b in cuadros) {
    final a0 = max(0, b - 2), b0 = min(F, b + 3);
    var m = a0;
    for (var i = a0; i < b0; i++) {
      if (on[i] > on[m]) m = i;
    }
    final s = on[m];
    var pos = b.toDouble();
    if (s > 0) {
      pos = m.toDouble();
      if (m > 0 && m < F - 1) {
        final izq = on[m - 1], der = on[m + 1];
        final den = izq - 2 * s + der;
        if (den < 0) pos = m + _limitar(0.5 * (izq - der) / den, -0.5, 0.5);
      }
    }
    tiempos.add(tiempoDeCuadro(pos) + desfaseAtaque);
    fuerzas.add(s);
  }
  final umbral = 0.3 * percentil(fuerzas, 90);
  final T = <double>[
    for (var i = 0; i < tiempos.length; i++)
      if (fuerzas[i] > 0 && fuerzas[i] >= umbral) tiempos[i]
  ];
  if (T.length < 8) return [];
  final perS = bpmFijo != null ? 60 / bpmFijo : periodo / fpsRitmo;
  final K = numerarPulsos(T, perS, fijo: bpmFijo != null);
  final tramos = <(int, double, double)>[];
  void partir(int a, int b, (double, double)? padre) {
    if (bpmFijo != null) {
      final (p, o, _) = _ajuste(K, T, a, b, perS);
      tramos.add((K[a], p, o));
      return;
    }
    final (p, o, m) = _ajuste(K, T, a, b);
    if (m <= toleranciaRejilla) {
      tramos.add((K[a], p, o));
      return;
    }
    if (b - a < 2 * _minTramo) {
      final (pp, oo) = padre ?? (p, o);
      tramos.add((K[a], pp, oo));
      return;
    }
    final mitad = (a + b) ~/ 2;
    partir(a, mitad, (p, o));
    partir(mitad, b, (p, o));
  }

  partir(0, T.length, null);
  final juntos = <(int, double, double)>[];
  for (final t in tramos) {
    if (juntos.isNotEmpty && (juntos.last.$2 - t.$2).abs() < 1e-9 && (juntos.last.$3 - t.$3).abs() < 1e-9) continue;
    juntos.add(t);
  }
  final rejilla = <TramoRejilla>[];
  double? ultimo;
  for (var i = 0; i < juntos.length; i++) {
    final (k0, p, o) = juntos[i];
    if (p <= 0) continue;
    var ka = rejilla.isEmpty ? (-o / p - 1e-9).ceil() : k0;
    final kb = i + 1 < juntos.length ? juntos[i + 1].$1 : ((duracion - 1e-6 - o) / p).floor() + 1;
    while (ultimo != null && ka < kb && o + p * ka <= ultimo + 0.5 * p) {
      ka++;
    }
    if (kb <= ka) continue;
    final t0 = o + p * ka;
    rejilla.add(TramoRejilla(_r(t0, 4), _r(p, 6), kb - ka));
    ultimo = t0 + p * (kb - ka - 1);
  }
  return rejilla;
}

// ================================================================ rangos y medias

class _Acumulado {
  _Acumulado(List<double> v) : acum = Float64List(v.length + 1) {
    for (var i = 0; i < v.length; i++) {
      acum[i + 1] = acum[i] + v[i];
    }
  }
  final Float64List acum;
  double suma(int a, int b) => acum[b] - acum[a];
  double media(int a, int b) => suma(a, b) / max(1, b - a);
}

(int, int) _rango(double ta, double tb, int nVentana, int salto, int total) {
  var a = ((ta * srAnalisis - nVentana / 2) / salto - 1e-9).ceil();
  var b = ((tb * srAnalisis - nVentana / 2) / salto - 1e-9).ceil();
  a = max(0, min(total - 1, a));
  b = max(a + 1, min(total, b));
  return (a, b);
}

double _db(double potencia) => 10 * _log10(potencia + 1e-12);

/// 0 a 1: volumen (dB de la media cuadratica), ataques por segundo y brillo.
double energiaDe(double db, double tasa, double brillo) {
  final vol = _limitar((db + 42) / 30);
  if (vol <= 0) return 0;
  return 0.6 * vol + 0.25 * _limitar(tasa / 8) + 0.15 * _limitar(brillo / 0.25);
}

class _Rasgos {
  _Rasgos(this.db, this.graves, this.medios, this.agudos, this.potencias, this.brillo, this.tasa,
      this.densidad, this.croma)
      : energia = energiaDe(db, tasa, brillo);
  final double db, graves, medios, agudos, brillo, tasa, densidad, energia;
  final List<double> potencias, croma;
}

class _Medidas {
  _Medidas(EspectroRitmo esp, List<double> o, CromaCuadros cc)
      : F = o.length,
        cuadros2 = cc.croma.length,
        ms = _Acumulado(esp.ms),
        pot = [for (final p in esp.pot) _Acumulado(p)],
        oAc = _Acumulado(o) {
    final positivos = [for (final v in o) if (v > 0) v];
    final umbral = positivos.isEmpty ? 0.0 : 0.3 * percentil(positivos, 95);
    final picos = Float64List(F);
    if (umbral > 0) {
      for (var t = 0; t < F; t++) {
        final ant = t > 0 ? o[t - 1] : 0.0, sig = t + 1 < F ? o[t + 1] : 0.0;
        if (o[t] > 0 && o[t] >= ant && o[t] > sig && o[t] >= umbral) picos[t] = 1;
      }
    }
    this.picos = _Acumulado(picos);
    croma = List.generate(12, (_) => Float64List(cuadros2 + 1));
    for (var f = 0; f < cuadros2; f++) {
      for (var i = 0; i < 12; i++) {
        croma[i][f + 1] = croma[i][f] + cc.croma[f][i] * cc.pesos[f];
      }
    }
    var s = 0.0;
    for (final v in o) {
      s += v;
    }
    mediaO = F > 0 ? s / F : 0;
  }

  final int F, cuadros2;
  final _Acumulado ms, oAc;
  final List<_Acumulado> pot;
  late final _Acumulado picos;
  late final List<Float64List> croma;
  late final double mediaO;

  _Rasgos tramo(double ta, double tb) {
    final (a, b) = _rango(ta, tb, nRitmo, saltoRitmo, F);
    final bandas = [for (final p in pot) p.media(a, b)];
    final total = bandas[0] + bandas[1] + bandas[2];
    final dur = max(1e-6, (b - a) / fpsRitmo);
    var cr = List<double>.filled(12, 0);
    if (cuadros2 > 0) {
      final (a2, b2) = _rango(ta, tb, nTono, saltoTono, cuadros2);
      final c = [for (var i = 0; i < 12; i++) croma[i][b2] - croma[i][a2]];
      final s = c.reduce((x, y) => x + y);
      if (s > 0) cr = [for (final v in c) v / s];
    }
    return _Rasgos(_db(ms.media(a, b)), _db(bandas[0]), _db(bandas[1]), _db(bandas[2]), bandas,
        total > 0 ? bandas[2] / total : 0.0, picos.suma(a, b) / dur, mediaO > 0 ? oAc.media(a, b) / mediaO : 0.0, cr);
  }
}

double _coseno(List<double> a, List<double> b) {
  var na = 0.0, nb = 0.0, ab = 0.0;
  for (var i = 0; i < a.length; i++) {
    na += a[i] * a[i];
    nb += b[i] * b[i];
    ab += a[i] * b[i];
  }
  if (na <= 0 || nb <= 0) return 0;
  return ab / (sqrt(na) * sqrt(nb));
}

/// Lo distintos que suenan dos tramos: >= 1 es un cambio de seccion.
double _distancia(_Rasgos a, _Rasgos b) {
  final da = (_log2(max(a.densidad, 0.05)) - _log2(max(b.densidad, 0.05))).abs();
  return [
    (a.db - b.db).abs() / 3,
    (a.graves - b.graves).abs() / 6,
    (a.agudos - b.agudos).abs() / 6,
    da,
    (1 - _coseno(a.croma, b.croma)) / 0.25,
  ].reduce(max);
}

// ================================================================ compas, frases y secciones

/// (indice 0..3 del primer «uno», confianza).
(int, double) _elegirUno(List<double> tiempos, List<double> on, List<double> onBajo, _Medidas medidas) {
  final M = tiempos.length;
  if (M < 8) return (0, 0);
  final F = on.length;
  final golpes = <double>[], bajos = <double>[], cambios = <double>[], acordes = <double>[];
  for (var j = 0; j < M; j++) {
    final f = _redondear(cuadroDeTiempo(tiempos[j] - desfaseAtaque));
    final a = max(0, f - 2), b = min(F, f + 3);
    var g = 0.0, gb = 0.0;
    for (var i = a; i < b; i++) {
      g = i == a ? on[i] : max(g, on[i]);
      gb = i == a ? onBajo[i] : max(gb, onBajo[i]);
    }
    golpes.add(b > a ? g : 0);
    bajos.add(b > a ? gb : 0);
    if (j >= 4 && j + 4 < M) {
      final antes = medidas.tramo(tiempos[j - 4], tiempos[j]);
      final despues = medidas.tramo(tiempos[j], tiempos[j + 4]);
      cambios.add((antes.db - despues.db).abs());
      acordes.add(1 - _coseno(antes.croma, despues.croma));
    } else {
      cambios.add(0);
      acordes.add(0);
    }
  }
  List<double> norm(List<double> v, double peso) {
    final m = v.reduce((a, b) => a + b) / v.length;
    return m > 0 ? [for (final x in v) peso * x / m] : List.filled(v.length, 0.0);
  }

  final g = norm(golpes, 1), bj = norm(bajos, 1), c = norm(cambios, 1), ac = norm(acordes, 2);
  final puntos = <double>[];
  for (var fase = 0; fase < 4; fase++) {
    var s = 0.0;
    var n = 0;
    for (var j = fase; j < M; j += 4) {
      s += g[j] + bj[j] + c[j] + ac[j];
      n++;
    }
    puntos.add(n > 0 ? s / n : 0);
  }
  final orden = [0, 1, 2, 3]
    ..sort((a, b) {
      final x = puntos[b].compareTo(puntos[a]);
      return x != 0 ? x : a.compareTo(b);
    });
  final mejor = puntos[orden[0]], segundo = puntos[orden[1]];
  return (orden[0], mejor > 0 ? _limitar((mejor - segundo) / mejor) : 0.0);
}

double _inicioCompas(List<double> tiempos, int j0, int k) {
  final i = j0 + 4 * k;
  if (i < tiempos.length) return tiempos[i];
  final p = tiempos.length >= 2 ? tiempos.last - tiempos[tiempos.length - 2] : 0.5;
  return tiempos.last + (i - tiempos.length + 1) * p;
}

class _Estructura {
  _Estructura(this.compases, this.frases, this.desfase, this.secciones, this.introFin, this.salidaInicio);
  final int compases, desfase;
  final List<double> frases;
  final List<SeccionCancion> secciones;
  final double introFin, salidaInicio;
}

_Estructura? _estructura(List<double> tiempos, int j0, double duracion, _Medidas medidas, double finMusica) {
  final largo = tiempos.length >= 2 ? 4 * (tiempos.last - tiempos[tiempos.length - 2]) : 2.0;
  final tope = min(duracion, finMusica) - 0.25 * largo;
  var K = 0;
  while (_inicioCompas(tiempos, j0, K) < tope) {
    K++;
  }
  if (K == 0) return null;
  final compas = [for (var k = 0; k <= K; k++) _inicioCompas(tiempos, j0, k)];
  _Rasgos media(int a, int b) => medidas.tramo(compas[a], min(compas[b], duracion));
  final rasgos = [for (var k = 0; k < K; k++) media(k, k + 1)];
  var desfase = 0;
  if (K >= 16) {
    final novedad = <int, double>{for (var k = 4; k < K - 3; k++) k: _distancia(media(k - 4, k), media(k, k + 4))};
    final puntos = <double>[];
    for (var o = 0; o < compasesFrase; o++) {
      final v = [for (final e in novedad.entries) if ((e.key - o) % compasesFrase == 0) e.value];
      puntos.add(v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length);
    }
    var mejor = 0;
    for (var o = 1; o < compasesFrase; o++) {
      if (puntos[o] > puntos[mejor]) mejor = o;
    }
    desfase = puntos[mejor] > puntos[0] * 1.25 ? mejor : 0;
  }
  final inicios = [for (var k = 0; k < K; k++) if ((k - desfase) % compasesFrase == 0) k];
  final frases = [for (final k in inicios) _r(compas[k], 3)];
  final cortes = [0, ...inicios.where((k) => k > 0), K];
  final bloques = <List<int>>[
    for (var i = 0; i < cortes.length - 1; i++)
      if (cortes[i + 1] > cortes[i]) [cortes[i], cortes[i + 1]]
  ];
  final rb = [for (final b in bloques) media(b[0], b[1])];
  while (bloques.length > 1) {
    final dist = [for (var i = 0; i < bloques.length - 1; i++) _distancia(rb[i], rb[i + 1])];
    var i = 0;
    for (var q = 1; q < dist.length; q++) {
      if (dist[q] < dist[i]) i = q;
    }
    if (dist[i] >= 1) break;
    bloques[i] = [bloques[i][0], bloques[i + 1][1]];
    rb[i] = media(bloques[i][0], bloques[i][1]);
    bloques.removeAt(i + 1);
    rb.removeAt(i + 1);
  }
  final refDb = percentil([for (final r in rasgos) r.db], 80);
  final refG = percentil([for (final r in rasgos) r.graves], 80);
  bool bajo(_Rasgos r) => r.db < refDb - 3 || r.graves < refG - 8;
  final tipos = List.filled(bloques.length, 'cuerpo');
  if (bloques.length >= 2) {
    if (bajo(rb[0]) && bloques[0][1] - bloques[0][0] <= 0.4 * K) tipos[0] = 'intro';
    if (bajo(rb.last) && bloques.last[1] - bloques.last[0] <= 0.4 * K) tipos[tipos.length - 1] = 'outro';
  }
  for (var i = 1; i < bloques.length - 1; i++) {
    if (bajo(rb[i])) tipos[i] = 'break';
  }
  for (var i = 1; i < bloques.length; i++) {
    if (tipos[i] == 'cuerpo' && tipos[i - 1] == 'break' && rb[i].db >= refDb - 1.5) tipos[i] = 'drop';
  }
  final secciones = <SeccionCancion>[];
  for (var i = 0; i < bloques.length; i++) {
    final ini = compas[bloques[i][0]], fin = min(compas[bloques[i][1]], duracion);
    secciones.add(SeccionCancion(
      inicio: _r(ini, 3), fin: _r(fin, 3), compas: bloques[i][0], compases: bloques[i][1] - bloques[i][0],
      tipo: tipos[i], energia: _r(medidas.tramo(ini, fin).energia, 3),
    ));
  }
  int kf;
  if (tipos[0] == 'intro') {
    kf = bloques[0][1];
    if (kf > 32) {
      final c = inicios.where((k) => k >= 8 && k <= 32);
      if (c.isNotEmpty) kf = c.reduce(max);
    }
  } else {
    final c = inicios.where((k) => k >= 8);
    kf = c.isEmpty ? 0 : c.reduce(min);
  }
  final hasta = [for (var k = 0; k < K; k++) if (compas[k] <= finMusica) k];
  final kfm = hasta.isEmpty ? K - 1 : hasta.reduce(max);
  int ks;
  if (tipos.last == 'outro' && bloques.length >= 2) {
    ks = bloques.last[0];
    if (kfm + 1 - ks > 32) {
      final c = inicios.where((k) => kfm + 1 - k <= 32);
      if (c.isNotEmpty) ks = c.reduce(min);
    }
  } else {
    var c = inicios.where((k) => kfm + 1 - k >= 16 && k >= kf);
    if (c.isEmpty) c = inicios.where((k) => kfm + 1 - k >= 8 && k >= kf);
    ks = c.isEmpty ? kf : c.reduce(max);
  }
  ks = max(ks, kf);
  return _Estructura(K, frases, desfase, secciones, _r(compas[kf], 3), _r(compas[min(ks, K)], 3));
}

(double, double) _bordesDeMusica(List<double> ms, double duracion) {
  if (ms.isEmpty) return (0, duracion);
  final suave = mediaMovil(ms, _redondear(0.25 * fpsRitmo));
  final db = [for (final v in suave) 10 * _log10(v + 1e-12)];
  final ref = percentil(db, 95);
  var primero = -1, ultimo = -1;
  for (var i = 0; i < db.length; i++) {
    if (db[i] >= ref - 30) {
      if (primero < 0) primero = i;
      ultimo = i;
    }
  }
  if (primero < 0) return (0, duracion);
  final mitad = nRitmo / 2 / srAnalisis;
  return (
    _r(max(0.0, tiempoDeCuadro(primero.toDouble()) - mitad), 3),
    _r(min(duracion, tiempoDeCuadro(ultimo.toDouble()) + mitad), 3),
  );
}

/// Lista de pulsos (segundos) de una rejilla.
List<double> pulsosDeRejilla(List<TramoRejilla> rejilla) =>
    [for (final t in rejilla) for (var i = 0; i < t.n; i++) t.inicio + t.periodo * i];

// ================================================================ todo junto

/// Analiza la cancion [x] (mono, -1 a 1, a [hz] Hz). [bpmFijo]: el tempo escrito a
/// mano (se respeta y solo se busca donde cae). [inicio]: segundo de la cancion en que
/// empieza [x] (todos los tiempos se dan en segundos de la cancion). [barrasN]: cuantas
/// barras tiene la silueta `barras` de siempre. Null si dura menos de 8 s.
AnalisisRitmo? analizarCancion(List<double> entrada, int hz,
    {double? bpmFijo, double inicio = 0, int barrasN = 48, double bMin = bpmMinAnalisis, double bMax = bpmMaxAnalisis}) {
  final x = aSrAnalisis(entrada, hz);
  final duracion = x.length / srAnalisis;
  if (duracion < 8) return null;
  final esp = espectroRitmo(x);
  var maxMs = 0.0;
  for (final v in esp.ms) {
    if (v > maxMs) maxMs = v;
  }
  if (esp.cuadros == 0 || maxMs < 1e-10) {
    return AnalisisRitmo(bpm: 0, energia: 0, barras: List.filled(barrasN, 0.0), version: versionAnalisis,
        inicioAnalizado: inicio, duracionAnalizada: duracion, finMusica: inicio + _r(duracion, 3),
        inicioMusica: inicio);
  }
  final o = realzar(esp.flujo);
  final oBajo = realzar(esp.flujoBajo);
  final cc = cromaDe(x);
  final medidas = _Medidas(esp, o, cc);
  final (iniM, finM) = _bordesDeMusica(esp.ms, duracion);

  // columnas para dibujar: volumen, energia y bandas
  final curva = <double>[], bandas = [<double>[], <double>[], <double>[]];
  for (var c = 0; c < columnasAnalisis; c++) {
    final r = medidas.tramo(c * duracion / columnasAnalisis, (c + 1) * duracion / columnasAnalisis);
    curva.add(_r(r.energia, 2));
    for (var i = 0; i < 3; i++) {
      bandas[i].add(sqrt(r.potencias[i]));
    }
  }
  final bandasN = [
    for (final b in bandas)
      () {
        final m = b.reduce(max);
        return [for (final v in b) _r(m > 0 ? v / m : 0.0, 2)];
      }()
  ];
  // la silueta de siempre (volumen normalizado), con [barrasN] barras
  final barras = <double>[];
  for (var c = 0; c < barrasN; c++) {
    final r = medidas.tramo(c * duracion / barrasN, (c + 1) * duracion / barrasN);
    barras.add(sqrt(pow(10, r.db / 10)));
  }
  final mb = barras.reduce(max);
  final barrasNorm = [for (final b in barras) _r(mb > 0 ? b / mb : 0.0, 3)];

  // tonalidad
  final cromaG = List<double>.filled(12, 0);
  for (var f = 0; f < cc.croma.length; f++) {
    for (var i = 0; i < 12; i++) {
      cromaG[i] += cc.croma[f][i] * cc.pesos[f];
    }
  }
  final topeC = cromaG.reduce(max);
  final croma = [for (final v in cromaG) _r(topeC > 0 ? v / topeC : 0.0, 3)];
  final (tonica, modo, tonoConf) = estimarTono(croma);

  // tempo y pulsos
  double? periodo;
  double claridad;
  bool bajo;
  if (bpmFijo != null) {
    periodo = fpsRitmo * 60 / bpmFijo;
    claridad = 1;
    bajo = claridadEn(oBajo, periodo, bMin: bMin, bMax: bMax) >= 0.3;
  } else {
    final est = estimarTempo(o, oBajo, bMin: bMin, bMax: bMax);
    periodo = est?.$1;
    claridad = est?.$2 ?? 0;
    bajo = est?.$3 ?? false;
    if (claridad < claridadMin) periodo = null; // ruido o algo sin pulso: no se inventa un tempo
  }
  double desv(List<double> v) {
    if (v.isEmpty) return 0;
    var m = 0.0;
    for (final q in v) {
      m += q;
    }
    m /= v.length;
    var s = 0.0;
    for (final q in v) {
      s += (q - m) * (q - m);
    }
    return sqrt(s / v.length);
  }

  var rejilla = <TramoRejilla>[];
  final dO = desv(o);
  if (periodo != null && dO > 0) {
    final env = Float64List(o.length);
    final dB = desv(oBajo);
    for (var i = 0; i < o.length; i++) {
      env[i] = o[i] / dO + (bajo && dB > 0 ? 2 * oBajo[i] / dB : 0);
    }
    final cuadros = seguirPulsos(env, periodo);
    rejilla = rejillaDePulsos(env, cuadros, periodo, duracion, bpmFijo: bpmFijo);
  }
  final toda = medidas.tramo(iniM, max(finM, iniM + 1));
  var bpm = 0.0, ritmoE = 0.0, uno = 0.0, unoConf = 0.0;
  _Estructura? est;
  if (rejilla.isNotEmpty) {
    var nTotal = 0, suma = 0.0;
    for (final t in rejilla) {
      nTotal += t.n;
      suma += t.periodo * t.n;
    }
    bpm = bpmFijo ?? 60 / (suma / nTotal);
    if (bpmFijo == null) {
      while (bpm > bMax * 1.02) {
        bpm /= 2;
      }
      while (bpm < bMin / 1.02) {
        bpm *= 2;
      }
    }
    ritmoE = _limitar((bpm - 70) / 110);
    final tiempos = pulsosDeRejilla(rejilla);
    final (j0, conf) = _elegirUno(tiempos, o, oBajo, medidas);
    uno = tiempos[j0];
    unoConf = conf;
    est = _estructura(tiempos, j0, duracion, medidas, finM);
  } else if (bpmFijo != null) {
    bpm = bpmFijo;
  }
  final e = toda.energia;
  double t(double s) => inicio + s; // a segundos de la cancion
  return AnalisisRitmo(
    bpm: _r(bpm, 2),
    primerTiempo: t(_r(uno, 3)),
    energia: e > 0 ? _r(0.8 * e + 0.2 * ritmoE, 3) : 0,
    barras: barrasNorm,
    confianza: rejilla.isEmpty && bpmFijo == null ? 0 : _r(claridad, 3),
    manual: bpmFijo != null,
    inicioAnalizado: inicio,
    duracionAnalizada: duracion,
    version: versionAnalisis,
    unoConf: _r(unoConf, 3),
    sinFase: bpmFijo != null && rejilla.isEmpty,
    rejilla: [for (final r in rejilla) TramoRejilla(t(r.inicio), r.periodo, r.n)],
    compases: est?.compases ?? 0,
    frases: [for (final f in est?.frases ?? const <double>[]) t(f)],
    fraseDesfase: est?.desfase ?? 0,
    secciones: [
      for (final s in est?.secciones ?? const <SeccionCancion>[])
        SeccionCancion(inicio: t(s.inicio), fin: t(s.fin), compas: s.compas, compases: s.compases, tipo: s.tipo,
            energia: s.energia)
    ],
    introFin: est == null ? null : t(est.introFin),
    salidaInicio: est == null ? null : t(est.salidaInicio),
    inicioMusica: t(iniM),
    finMusica: t(finM),
    curvaEnergia: curva,
    bandas: BandasEnergia(bandasN[0], bandasN[1], bandasN[2]),
    tonica: tonica,
    modo: modo,
    camelot: camelot(tonica, modo),
    tono: nombreTono(tonica, modo),
    tonoConf: tonoConf,
    croma: croma,
  );
}
