// Separar golpes (batería) de lo que se sostiene (voz, acordes, bajo) en el teléfono: HPSS por filtro de
// mediana del espectrograma (FitzGerald), con máscaras suaves. Es la misma idea que la segunda pasada de
// `escritorio/descargador/separacion.py`, en una sola pasada y en Dart puro (sin nada nativo).
//
// Estado: el cálculo funciona y está medido (prueba `separacion_test.dart`: tiempo en una mezcla sintética
// de 4 minutos y calidad en una mezcla de bombo + acorde). En el teléfono NO se ofrece todavía en la
// pantalla de ensayo: el libmpv de Android/iPhone no trae los filtros para mezclar partes al momento
// (`pan`, `amix`, `volume`), así que quitar la batería exigiría volver a escribir la canción entera en cada
// cambio. La separación de 4 partes con su mezclador vive en Caudal para PC.
//
// API (mismos nombres que en la PC): `separarGolpes(izq, der, hz, progreso:, cancelar:)` -> golpes + resto,
// que suman la señal original.

import 'dart:math';
import 'dart:typed_data';

/// Se pidió parar.
class SeparacionCancelada implements Exception {
  @override
  String toString() => 'Separación cancelada';
}

/// Lo que devuelve [separarGolpes]: dos señales estéreo que suman la original.
class PartesGolpes {
  PartesGolpes(this.golpesIzq, this.golpesDer, this.restoIzq, this.restoDer);
  final Float32List golpesIzq, golpesDer, restoIzq, restoDer;
}

const int _n = 1024;
const int _salto = 256;
const int _kt = 17; // cuadros (~0,1 s a 44,1 kHz)
const int _kf = 17; // frecuencias (~730 Hz a 44,1 kHz)

/// Ventana de Hann periódica.
Float64List _hann(int n) {
  final w = Float64List(n);
  for (var i = 0; i < n; i++) {
    w[i] = 0.5 - 0.5 * cos(2 * pi * i / n);
  }
  return w;
}

/// FFT compleja en el sitio (tamaño potencia de dos).
class Fft {
  Fft(this.n)
      : _cos = Float64List(n ~/ 2),
        _sen = Float64List(n ~/ 2) {
    for (var i = 0; i < n ~/ 2; i++) {
      _cos[i] = cos(2 * pi * i / n);
      _sen[i] = -sin(2 * pi * i / n);
    }
  }

  final int n;
  final Float64List _cos, _sen;

  void directa(Float64List re, Float64List im, {bool inversa = false}) {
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
    final s = inversa ? -1.0 : 1.0;
    for (var largo = 2; largo <= n; largo <<= 1) {
      final mitad = largo >> 1, paso = n ~/ largo;
      for (var i = 0; i < n; i += largo) {
        for (var k = 0, t = 0; k < mitad; k++, t += paso) {
          final a = i + k, b = a + mitad;
          final c = _cos[t], sn = s * _sen[t];
          final xr = re[b] * c - im[b] * sn, xi = re[b] * sn + im[b] * c;
          re[b] = re[a] - xr;
          im[b] = im[a] - xi;
          re[a] += xr;
          im[a] += xi;
        }
      }
    }
    if (inversa) {
      for (var i = 0; i < n; i++) {
        re[i] /= n;
        im[i] /= n;
      }
    }
  }
}

/// El valor del medio de [v] (se desordena; largo impar).
double _medio(Float64List v) {
  var izq = 0, der = v.length - 1;
  final k = v.length >> 1;
  while (izq < der) {
    final piv = v[(izq + der) >> 1];
    var i = izq, j = der;
    while (i <= j) {
      while (v[i] < piv) {
        i++;
      }
      while (v[j] > piv) {
        j--;
      }
      if (i <= j) {
        final t = v[i];
        v[i] = v[j];
        v[j] = t;
        i++;
        j--;
      }
    }
    if (k <= j) {
      der = j;
    } else if (k >= i) {
      izq = i;
    } else {
      break;
    }
  }
  return v[k];
}

/// Filtro de mediana de una matriz [cuadros][bins] guardada por filas, a lo largo del tiempo (eje 0) o de la
/// frecuencia (eje 1). Bordes por reflejo.
Float32List mediana(Float32List m, int cuadros, int bins, int k, int eje) {
  final salida = Float32List(m.length);
  final v = Float64List(k);
  final r = k >> 1;
  int refleja(int i, int n) => i < 0 ? (-i).clamp(0, n - 1) : (i >= n ? (2 * n - 2 - i).clamp(0, n - 1) : i);
  for (var c = 0; c < cuadros; c++) {
    for (var b = 0; b < bins; b++) {
      for (var j = -r; j <= r; j++) {
        v[j + r] = eje == 0 ? m[refleja(c + j, cuadros) * bins + b] : m[c * bins + refleja(b + j, bins)];
      }
      salida[c * bins + b] = _medio(v);
    }
  }
  return salida;
}

const int _binsGraves = 5; // < ~200 Hz con ventanas de 1024 a 44,1 kHz
const int _ktGraves = 173; // ~1 s
const double _cuantilGraves = 0.3;

/// En los primeros bins, lo sostenido es el percentil bajo de ~1 s, y el bajo se queda como mucho con ese nivel.
void _pisoGraves(Float32List mag, Float32List h, int cuadros, int bins) {
  final r = _ktGraves >> 1;
  final v = Float64List(_ktGraves);
  final q = (_cuantilGraves * (_ktGraves - 1)).round();
  for (var b = 0; b < _binsGraves && b < bins; b++) {
    for (var c = 0; c < cuadros; c++) {
      for (var j = -r; j <= r; j++) {
        var i = c + j;
        if (i < 0) i = -i;
        if (i >= cuadros) i = 2 * cuadros - 2 - i;
        v[j + r] = mag[i.clamp(0, cuadros - 1) * bins + b];
      }
      v.sort();
      final piso = v[q];
      final m = mag[c * bins + b];
      // solo el nivel de fondo cuenta como sostenido: lo que sobra de un golpe encima, es golpe
      h[c * bins + b] = min(h[c * bins + b], piso * 1.25) * (m > piso * 1.25 ? piso * 1.25 / m : 1.0);
    }
  }
}

/// Separa golpes y resto de audio estéreo. Las dos partes suman la entrada (reconstrucción exacta).
PartesGolpes separarGolpes(Float32List izq, Float32List der,
    {void Function(double)? progreso, bool Function()? cancelar}) {
  final largo = izq.length;
  final bins = _n ~/ 2 + 1;
  final cuadros = ((largo + _n) / _salto).ceil();
  final w = _hann(_n);
  final fft = Fft(_n);
  final reL = List.generate(cuadros, (_) => Float32List(bins));
  final imL = List.generate(cuadros, (_) => Float32List(bins));
  final reR = List.generate(cuadros, (_) => Float32List(bins));
  final imR = List.generate(cuadros, (_) => Float32List(bins));
  final mag = Float32List(cuadros * bins);
  final re = Float64List(_n), im = Float64List(_n);
  void parar() {
    if (cancelar != null && cancelar()) throw SeparacionCancelada();
  }

  for (var c = 0; c < cuadros; c++) {
    for (var canal = 0; canal < 2; canal++) {
      final x = canal == 0 ? izq : der;
      for (var i = 0; i < _n; i++) {
        final s = c * _salto + i - _n ~/ 2;
        re[i] = (s >= 0 && s < largo) ? x[s] * w[i] : 0.0;
        im[i] = 0.0;
      }
      fft.directa(re, im);
      final rr = canal == 0 ? reL[c] : reR[c], ii = canal == 0 ? imL[c] : imR[c];
      for (var b = 0; b < bins; b++) {
        rr[b] = re[b];
        ii[b] = im[b];
        mag[c * bins + b] += sqrt(re[b] * re[b] + im[b] * im[b]);
      }
    }
    if (c % 2000 == 0) {
      parar();
      progreso?.call(0.25 * c / cuadros);
    }
  }
  parar();
  final h = mediana(mag, cuadros, bins, _kt, 0);
  // en los graves el bombo dura casi lo que la ventana: ahí «sostenido» es lo que está en casi todo un segundo
  // (el bajo sí; el bombo deja huecos entre golpe y golpe)
  _pisoGraves(mag, h, cuadros, bins);
  progreso?.call(0.5);
  parar();
  final p = mediana(mag, cuadros, bins, _kf, 1);
  progreso?.call(0.75);
  parar();
  // golpes = máscara de golpe por la señal; el resto se saca por resta (suma exacta)
  final gL = Float32List(largo), gR = Float32List(largo);
  final peso = Float64List(largo + _n);
  for (var c = 0; c < cuadros; c++) {
    for (var canal = 0; canal < 2; canal++) {
      final rr = canal == 0 ? reL[c] : reR[c], ii = canal == 0 ? imL[c] : imR[c];
      for (var b = 0; b < bins; b++) {
        final hv = h[c * bins + b], pv = p[c * bins + b];
        final mk = (pv * pv) / (hv * hv + pv * pv + 1e-12);
        re[b] = rr[b] * mk;
        im[b] = ii[b] * mk;
        if (b > 0 && b < bins - 1) {
          re[_n - b] = re[b];
          im[_n - b] = -im[b];
        }
      }
      fft.directa(re, im, inversa: true);
      final g = canal == 0 ? gL : gR;
      for (var i = 0; i < _n; i++) {
        final s = c * _salto + i - _n ~/ 2;
        if (s >= 0 && s < largo) {
          g[s] += re[i] * w[i];
          if (canal == 0) peso[s] += w[i] * w[i];
        }
      }
    }
    if (c % 2000 == 0) {
      parar();
      progreso?.call(0.75 + 0.25 * c / cuadros);
    }
  }
  final rL = Float32List(largo), rR = Float32List(largo);
  for (var s = 0; s < largo; s++) {
    final q = peso[s] > 1e-6 ? peso[s] : 1.0;
    gL[s] = gL[s] / q;
    gR[s] = gR[s] / q;
    rL[s] = izq[s] - gL[s];
    rR[s] = der[s] - gR[s];
  }
  progreso?.call(1.0);
  return PartesGolpes(gL, gR, rL, rR);
}
