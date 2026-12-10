import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

/// Convierte una imagen cualquiera (un dibujo, un sticker, una foto con fondo liso) en una
/// mascotita de Caudal: le quita el fondo, la recorta, y arma la hoja de animación de 4 cuadros
/// (de pie, salto, de pie, aplastada) con la que camina por la barra del reproductor y baila en el
/// widget, más una versión grande para el personaje del fondo.
///
/// Todo es cálculo puro (sin pantallas ni red) para probarlo y para correrlo fuera del hilo de la
/// interfaz con [hacerMascotaAparte].
class MascotaHecha {
  const MascotaHecha({
    required this.hoja,
    required this.grande,
    required this.ancho,
    required this.alto,
    required this.cuadros,
    required this.densidad,
    required this.sinFondo,
  });

  /// PNG con los [cuadros] lado a lado; cada cuadro mide (ancho*densidad)x(alto*densidad).
  final Uint8List hoja;

  /// PNG del personaje solo, grande (lado mayor 512), para el fondo de la app.
  final Uint8List grande;

  /// Tamaño lógico de un cuadro (como en el catálogo).
  final int ancho, alto, cuadros, densidad;

  /// ¿Se le pudo quitar el fondo? (con una foto de fondo revuelto se queda con su recuadro)
  final bool sinFondo;
}

/// Opciones de [hacerMascota].
class PedidoMascota {
  const PedidoMascota(this.bytes, {this.pixel = false});
  final Uint8List bytes;

  /// Estilo pixel art (como las del catálogo) en vez de la imagen suave tal cual.
  final bool pixel;
}

/// Alto lógico de las mascotas hechas (las del catálogo miden entre 40 y 50).
const altoMascotaHecha = 46;

/// Ancho lógico máximo (las muy anchas se achican para que quepan en la barra).
const anchoMaximoMascota = 84;

Future<MascotaHecha> hacerMascotaAparte(PedidoMascota p) => compute(hacerMascota, p);

MascotaHecha hacerMascota(PedidoMascota p) {
  img.Image? leida;
  try {
    leida = img.decodeImage(p.bytes);
  } catch (_) {}
  if (leida == null) throw const FormatException('No se pudo leer esa imagen. Prueba con un PNG o JPG.');
  var im = img.bakeOrientation(leida);
  // trabajar con una copia razonable: rápido y suficiente para 512 px
  if (math.max(im.width, im.height) > 900) {
    im = im.width >= im.height ? img.copyResize(im, width: 900) : img.copyResize(im, height: 900);
  }
  im = im.convert(numChannels: 4);

  var sinFondo = tieneTransparencia(im);
  if (!sinFondo) sinFondo = quitarFondo(im);
  if (!sinFondo) _redondearEsquinas(im);

  final caja = cajaVisible(im);
  if (caja == null) throw const FormatException('La imagen quedó vacía. Prueba con otra.');
  im = img.copyCrop(im, x: caja.$1, y: caja.$2, width: caja.$3, height: caja.$4);

  // el personaje grande para el fondo
  final grande = math.max(im.width, im.height) > 512
      ? (im.width >= im.height ? img.copyResize(im, width: 512, interpolation: img.Interpolation.average)
          : img.copyResize(im, height: 512, interpolation: img.Interpolation.average))
      : im;

  // el tamaño lógico: alto fijo, ancho según la forma (acotado)
  var alto = altoMascotaHecha;
  var ancho = (im.width * alto / im.height).round();
  if (ancho > anchoMaximoMascota) {
    ancho = anchoMaximoMascota;
    alto = math.max(12, (im.height * ancho / im.width).round());
  }
  ancho = math.max(ancho, 12);

  // espacio para el salto y el aplastón: el cuadro es un poco más alto y ancho que el dibujo
  final densidad = p.pixel ? 2 : 4;
  final margenArriba = (alto * 0.12).round().clamp(3, 8);
  final cuadroAncho = ancho + 4;
  final cuadroAlto = alto + margenArriba;

  // el dibujo al tamaño final (en pixel: se reduce y vuelve a crecer sin suavizar)
  img.Image dibujo;
  if (p.pixel) {
    final chico = img.copyResize(im, width: ancho, height: alto, interpolation: img.Interpolation.average);
    _alfaDuro(chico);
    dibujo = img.copyResize(chico, width: ancho * densidad, height: alto * densidad,
        interpolation: img.Interpolation.nearest);
  } else {
    dibujo = img.copyResize(im, width: ancho * densidad, height: alto * densidad,
        interpolation: img.Interpolation.cubic);
  }

  const n = 4;
  final hoja = img.Image(width: cuadroAncho * densidad * n, height: cuadroAlto * densidad, numChannels: 4);
  // (desplazamiento hacia arriba en px lógicos, ancho y alto relativos)
  final poses = <(double, double, double)>[
    (0, 1, 1), // de pie
    (margenArriba * 0.8, 1, 1), // en el aire
    (0, 1, 1), // de pie
    (0, 1.06, 0.93), // aterriza: se aplasta un poquito
  ];
  for (var i = 0; i < n; i++) {
    final (sube, sx, sy) = poses[i];
    var pieza = dibujo;
    if (sx != 1 || sy != 1) {
      pieza = img.copyResize(dibujo,
          width: (dibujo.width * sx).round(),
          height: (dibujo.height * sy).round(),
          interpolation: p.pixel ? img.Interpolation.nearest : img.Interpolation.cubic);
    }
    final x0 = i * cuadroAncho * densidad + ((cuadroAncho * densidad - pieza.width) / 2).round();
    final y0 = cuadroAlto * densidad - pieza.height - (sube * densidad).round();
    img.compositeImage(hoja, pieza, dstX: x0, dstY: y0);
  }

  return MascotaHecha(
    hoja: Uint8List.fromList(img.encodePng(hoja, level: 6)),
    grande: Uint8List.fromList(img.encodePng(grande, level: 6)),
    ancho: cuadroAncho,
    alto: cuadroAlto,
    cuadros: n,
    densidad: densidad,
    sinFondo: sinFondo,
  );
}

/// ¿Ya trae transparencia de verdad? (un PNG recortado o un sticker): entonces no se toca el fondo.
bool tieneTransparencia(img.Image im) {
  if (im.numChannels < 4) return false;
  var transparentes = 0, total = 0;
  for (final px in _borde(im)) {
    total++;
    if (px.a < 200) transparentes++;
  }
  return total > 0 && transparentes / total > 0.3;
}

/// Quita el fondo liso: toma el color del borde y borra, desde los bordes hacia dentro, todo lo
/// que se le parezca (sin tocar lo del mismo color que quede dentro del personaje). Devuelve false
/// (y no toca nada) si el borde no es de un color parejo, como en una foto.
bool quitarFondo(img.Image im, {double tolerancia = 42}) {
  final borde = _borde(im).toList();
  if (borde.isEmpty) return false;
  // el color del fondo: la mediana del borde (aguanta alguna mancha)
  int mediana(num Function(img.Pixel) f) {
    final l = [for (final p in borde) f(p).toInt()]..sort();
    return l[l.length ~/ 2];
  }

  final fr = mediana((p) => p.r), fg = mediana((p) => p.g), fb = mediana((p) => p.b);
  double dist(num r, num g, num b) =>
      math.sqrt(math.pow(r - fr, 2) + math.pow(g - fg, 2) + math.pow(b - fb, 2));
  final parecidos = borde.where((p) => dist(p.r, p.g, p.b) < tolerancia).length;
  if (parecidos / borde.length < 0.7) return false;

  final w = im.width, h = im.height;
  final visto = Uint8List(w * h);
  final pila = <int>[];
  void empujar(int x, int y) {
    final i = y * w + x;
    if (visto[i] != 0) return;
    final p = im.getPixel(x, y);
    if (dist(p.r, p.g, p.b) >= tolerancia) return;
    visto[i] = 1;
    pila.add(i);
  }

  for (var x = 0; x < w; x++) {
    empujar(x, 0);
    empujar(x, h - 1);
  }
  for (var y = 0; y < h; y++) {
    empujar(0, y);
    empujar(w - 1, y);
  }
  var borrados = 0;
  while (pila.isNotEmpty) {
    final i = pila.removeLast();
    final x = i % w, y = i ~/ w;
    im.getPixel(x, y).a = 0;
    borrados++;
    if (x > 0) empujar(x - 1, y);
    if (x < w - 1) empujar(x + 1, y);
    if (y > 0) empujar(x, y - 1);
    if (y < h - 1) empujar(x, y + 1);
  }
  if (borrados < w * h * 0.03) return false;

  // el borde del personaje: lo que toca el fondo borrado y se le parece se vuelve semitransparente
  // (sin esto queda un halo del color del fondo alrededor)
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (visto[i] != 0) continue;
      final tocaFondo = (x > 0 && visto[i - 1] != 0) ||
          (x < w - 1 && visto[i + 1] != 0) ||
          (y > 0 && visto[i - w] != 0) ||
          (y < h - 1 && visto[i + w] != 0);
      if (!tocaFondo) continue;
      final p = im.getPixel(x, y);
      final d = dist(p.r, p.g, p.b);
      if (d < tolerancia * 2.2) p.a = (p.a * (d / (tolerancia * 2.2))).clamp(0, 255).toInt();
    }
  }
  return true;
}

/// La caja (x, y, ancho, alto) de lo que se ve (alfa > 16); null si no se ve nada.
(int, int, int, int)? cajaVisible(img.Image im) {
  var x0 = im.width, y0 = im.height, x1 = -1, y1 = -1;
  for (final p in im) {
    if (p.a <= 16) continue;
    if (p.x < x0) x0 = p.x;
    if (p.y < y0) y0 = p.y;
    if (p.x > x1) x1 = p.x;
    if (p.y > y1) y1 = p.y;
  }
  if (x1 < 0) return null;
  return (x0, y0, x1 - x0 + 1, y1 - y0 + 1);
}

Iterable<img.Pixel> _borde(img.Image im) sync* {
  final w = im.width, h = im.height;
  final paso = math.max(1, (w + h) ~/ 400);
  for (var x = 0; x < w; x += paso) {
    yield im.getPixel(x, 0);
    yield im.getPixel(x, h - 1);
  }
  for (var y = 0; y < h; y += paso) {
    yield im.getPixel(0, y);
    yield im.getPixel(w - 1, y);
  }
}

/// Sin fondo que quitar (una foto): se le redondean las esquinas para que parezca una pegatina.
void _redondearEsquinas(img.Image im) {
  final r = math.min(im.width, im.height) * 0.18;
  for (final p in im) {
    final dx = p.x < r ? r - p.x : (p.x > im.width - 1 - r ? p.x - (im.width - 1 - r) : 0.0);
    final dy = p.y < r ? r - p.y : (p.y > im.height - 1 - r ? p.y - (im.height - 1 - r) : 0.0);
    if (dx > 0 && dy > 0 && dx * dx + dy * dy > r * r) p.a = 0;
  }
}

/// Pixel art: cada píxel o se ve entero o no se ve (sin bordes a medias).
void _alfaDuro(img.Image im) {
  for (final p in im) {
    p.a = p.a >= 110 ? 255 : 0;
  }
}
