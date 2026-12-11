// Los fondos animados del perfil de los donadores: Aurora, Polvo de luz, Ondas, Cielo estrellado,
// Lluvia de notas y Prisma (dibujados aquí, por código) o el GIF propio de la persona.
//
// Pensados para teléfonos sencillos: un solo reloj por fondo que pinta con [CustomPainter] sin
// reconstruir widgets (la animación es el `repaint` del pintor), todo dentro de un [RepaintBoundary],
// sin desenfoques (los brillos son degradados) y con pocas piezas. Cada animación da la vuelta entera
// en [FondoAnimado.vuelta]: todo lo que se mueve usa múltiplos enteros de la vuelta, así el bucle no
// salta. Con «reducir movimiento» del sistema se queda quieto.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../nucleo/beneficios_donador.dart';
import '../imagen_red.dart';

/// Un fondo animado. [clave] es una de [BeneficiosDonador.fondos]; con «propio» se muestra el GIF de
/// [url] (o de [bytes], la vista previa antes de subirlo).
class FondoAnimado extends StatefulWidget {
  const FondoAnimado({super.key, required this.clave, required this.color, this.url = '', this.bytes, this.animar = true});

  final String clave;

  /// El color del perfil: cada fondo arma su paleta a partir de él.
  final Color color;
  final String url;
  final Uint8List? bytes;

  /// Sin animar se dibuja un cuadro quieto (las miniaturas que no están elegidas).
  final bool animar;

  /// Lo que dura una vuelta completa.
  static const vuelta = Duration(seconds: 24);

  @override
  State<FondoAnimado> createState() => _FondoAnimadoState();
}

class _FondoAnimadoState extends State<FondoAnimado> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: FondoAnimado.vuelta, value: 0.18);

  bool get _dibujado => BeneficiosDonador.fondosDeLaApp.contains(widget.clave);

  void _ajustar() {
    final mover = widget.animar && _dibujado && !MediaQuery.disableAnimationsOf(context);
    if (mover) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ajustar();
  }

  @override
  void didUpdateWidget(covariant FondoAnimado old) {
    super.didUpdateWidget(old);
    if (old.animar != widget.animar || old.clave != widget.clave) _ajustar();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = _Paleta(widget.color);
    Widget hijo;
    if (widget.clave == BeneficiosDonador.fondoPropio) {
      hijo = _Gif(url: widget.url, bytes: widget.bytes, paleta: base);
    } else if (_dibujado) {
      hijo = CustomPaint(painter: _pintor(widget.clave, _c, base), size: Size.infinite, isComplex: true, willChange: widget.animar);
    } else {
      hijo = DecoratedBox(decoration: BoxDecoration(gradient: base.degradado));
    }
    return Semantics(
      label: 'Fondo animado: ${BeneficiosDonador.nombresFondo[widget.clave] ?? 'sin fondo'}',
      image: true,
      child: RepaintBoundary(child: ClipRect(child: hijo)),
    );
  }
}

CustomPainter _pintor(String clave, Animation<double> t, _Paleta p) => switch (clave) {
      'aurora' => _Aurora(t, p),
      'particulas' => _Polvo(t, p),
      'ondas' => _Ondas(t, p),
      'estrellas' => _Estrellas(t, p),
      'notas' => _Notas(t, p),
      _ => _Prisma(t, p),
    };

/// Los colores de un fondo, sacados del color del perfil: un fondo nocturno teñido y dos vecinos de tono.
class _Paleta {
  _Paleta(Color color)
      : principal = _vivo(color),
        calido = _vivo(_girar(color, 38)),
        frio = _vivo(_girar(color, -46)),
        hondo = Color.lerp(const Color(0xFF07080D), color, 0.16)!,
        medio = Color.lerp(const Color(0xFF0E1220), color, 0.30)!;

  final Color principal, calido, frio, hondo, medio;

  LinearGradient get degradado =>
      LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [medio, hondo]);

  static Color _girar(Color c, double grados) {
    final h = HSLColor.fromColor(c);
    return h.withHue((h.hue + grados) % 360).toColor();
  }

  /// Que el color brille aunque el del perfil sea apagado.
  static Color _vivo(Color c) {
    final h = HSLColor.fromColor(c);
    return h.withSaturation(math.max(h.saturation, 0.55)).withLightness(h.lightness.clamp(0.52, 0.7)).toColor();
  }
}

/// La base de todos: el degradado nocturno del color del perfil.
abstract class _PintorFondo extends CustomPainter {
  _PintorFondo(this.t, this.p) : super(repaint: t);
  final Animation<double> t;
  final _Paleta p;

  static const _dosPi = math.pi * 2;

  /// La fase de la vuelta (0..2π) multiplicada por [veces] (entero, para que el bucle no salte).
  double fase([int veces = 1]) => t.value * _dosPi * veces;

  void fondo(Canvas c, Size s) => c.drawRect(Offset.zero & s, Paint()..shader = p.degradado.createShader(Offset.zero & s));

  @override
  bool shouldRepaint(covariant _PintorFondo old) => old.p.principal != p.principal || old.t != t;
}

/// Piezas fijas (posición, tamaño, ritmo) a partir de una semilla: siempre las mismas.
List<List<double>> _piezas(int n, int semilla) {
  final r = math.Random(semilla);
  return List.generate(n, (_) => List.generate(6, (_) => r.nextDouble()), growable: false);
}

// ------------------------------------------------------------ Aurora
class _Aurora extends _PintorFondo {
  _Aurora(super.t, super.p);

  @override
  void paint(Canvas c, Size s) {
    fondo(c, s);
    final cintas = [(p.principal, 0.34, 1, 0.0), (p.calido, 0.5, 2, 1.7), (p.frio, 0.62, 1, 3.4)];
    for (final (color, y, veces, desfase) in cintas) {
      final camino = Path();
      final alto = s.height * 0.42;
      final base = s.height * y;
      camino.moveTo(0, s.height);
      const pasos = 24;
      for (var i = 0; i <= pasos; i++) {
        final x = s.width * i / pasos;
        final u = i / pasos;
        final ola = math.sin(u * 5.2 + fase(veces) + desfase) * 0.5 + math.sin(u * 2.3 - fase(1) + desfase) * 0.5;
        camino.lineTo(x, base + ola * s.height * 0.12);
      }
      camino.lineTo(s.width, s.height);
      camino.close();
      final r = Rect.fromLTWH(0, base - alto * 0.35, s.width, alto);
      c.drawPath(
        camino,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.42), color.withValues(alpha: 0.08), Colors.transparent],
            stops: const [0, 0.22, 0.62, 1],
          ).createShader(r),
      );
    }
  }
}

// ------------------------------------------------------------ Polvo de luz
class _Polvo extends _PintorFondo {
  _Polvo(super.t, super.p);
  static final _datos = _piezas(42, 7);

  @override
  void paint(Canvas c, Size s) {
    fondo(c, s);
    final punto = Paint();
    final halo = Paint();
    for (var i = 0; i < _datos.length; i++) {
      final d = _datos[i];
      final veces = 1 + (d[2] * 3).floor(); // sube 1, 2 o 3 veces por vuelta
      final avance = (d[1] + t.value * veces) % 1.0;
      final y = s.height * (1.08 - avance * 1.16);
      final x = s.width * d[0] + math.sin(fase(veces) + d[3] * 6) * 10;
      final r = 0.8 + d[4] * 2.2;
      final luz = math.sin(avance * math.pi); // nace y se apaga
      final color = i % 3 == 0 ? p.calido : (i % 3 == 1 ? p.principal : Colors.white);
      halo.color = color.withValues(alpha: 0.10 * luz);
      c.drawCircle(Offset(x, y), r * 4, halo);
      punto.color = color.withValues(alpha: 0.85 * luz);
      c.drawCircle(Offset(x, y), r, punto);
    }
  }
}

// ------------------------------------------------------------ Ondas
class _Ondas extends _PintorFondo {
  _Ondas(super.t, super.p);

  @override
  void paint(Canvas c, Size s) {
    fondo(c, s);
    const lineas = 6;
    final trazo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var k = 0; k < lineas; k++) {
      final u = k / (lineas - 1);
      final color = Color.lerp(p.frio, p.calido, u)!;
      trazo
        ..color = color.withValues(alpha: 0.18 + 0.5 * (1 - (u - 0.5).abs() * 2))
        ..strokeWidth = 1.2 + (k == lineas ~/ 2 ? 1.4 : 0);
      final camino = Path();
      const pasos = 48;
      final centro = s.height * (0.5 + (u - 0.5) * 0.5);
      for (var i = 0; i <= pasos; i++) {
        final v = i / pasos;
        // la amplitud crece en el centro, como una onda de sonido
        final env = math.sin(v * math.pi);
        final a = s.height * 0.16 * env * (0.6 + 0.4 * math.sin(fase(2) + k));
        final y = centro + math.sin(v * math.pi * (3 + k % 3) + fase(k.isEven ? 2 : 3) + k * 0.8) * a;
        final x = s.width * v;
        i == 0 ? camino.moveTo(x, y) : camino.lineTo(x, y);
      }
      c.drawPath(camino, trazo);
    }
  }
}

// ------------------------------------------------------------ Cielo estrellado
class _Estrellas extends _PintorFondo {
  _Estrellas(super.t, super.p);
  static final _datos = _piezas(70, 21);

  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [p.hondo, Color.lerp(p.hondo, p.frio, 0.28)!],
          ).createShader(r));
    final punto = Paint();
    for (final d in _datos) {
      final brillo = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(fase(1 + (d[2] * 4).floor()) + d[3] * 6));
      punto.color = Color.lerp(Colors.white, p.calido, d[5] * 0.5)!.withValues(alpha: brillo * (0.4 + d[4] * 0.6));
      c.drawCircle(Offset(s.width * d[0], s.height * d[1]), 0.6 + d[4] * 1.3, punto);
    }
    // dos estrellas fugaces por vuelta, cada una cruza en un 8 % del tiempo
    for (final (inicio, x0, y0) in [(0.12, 0.15, 0.12), (0.62, 0.55, 0.06)]) {
      final u = (t.value - inicio) / 0.08;
      if (u < 0 || u > 1) continue;
      final cabeza = Offset(s.width * (x0 + 0.38 * u), s.height * (y0 + 0.34 * u));
      final cola = cabeza - Offset(s.width * 0.12, s.height * 0.11);
      c.drawLine(
        cola,
        cabeza,
        Paint()
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: 0.9 * math.sin(u * math.pi))])
              .createShader(Rect.fromPoints(cola, cabeza)),
      );
    }
  }
}

// ------------------------------------------------------------ Lluvia de notas
class _Notas extends _PintorFondo {
  _Notas(super.t, super.p);
  static final _datos = _piezas(16, 33);

  @override
  void paint(Canvas c, Size s) {
    fondo(c, s);
    final relleno = Paint();
    final palo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < _datos.length; i++) {
      final d = _datos[i];
      final veces = 1 + (d[2] * 2).floor();
      final avance = (d[1] + t.value * veces) % 1.0;
      final y = -30 + (s.height + 60) * avance;
      final x = s.width * d[0] + math.sin(fase(veces * 2) + d[3] * 6) * 14;
      final lado = 9 + d[4] * 9;
      final color = (i.isEven ? p.principal : p.calido).withValues(alpha: 0.35 + 0.4 * d[5]);
      relleno.color = color;
      palo
        ..color = color
        ..strokeWidth = lado * 0.16;
      c.save();
      c.translate(x, y);
      c.rotate(math.sin(fase(veces) + i) * 0.35);
      _nota(c, lado, doble: i % 3 == 0, relleno: relleno, palo: palo);
      c.restore();
    }
  }

  /// Una corchea (o dos unidas) con su cabeza inclinada, su palito y su banderita.
  static void _nota(Canvas c, double l, {required bool doble, required Paint relleno, required Paint palo}) {
    void cabeza(double dx) {
      c.save();
      c.translate(dx, 0);
      c.rotate(-0.45);
      c.drawOval(Rect.fromCenter(center: Offset.zero, width: l * 0.95, height: l * 0.66), relleno);
      c.restore();
    }

    final alto = l * 2.1;
    cabeza(0);
    c.drawLine(Offset(l * 0.42, -l * 0.12), Offset(l * 0.42, -alto), palo);
    if (doble) {
      final dx = l * 1.4;
      cabeza(dx);
      c.drawLine(Offset(dx + l * 0.42, -l * 0.12), Offset(dx + l * 0.42, -alto), palo);
      c.drawLine(Offset(l * 0.42, -alto), Offset(dx + l * 0.42, -alto), palo..strokeWidth = l * 0.3);
    } else {
      final bandera = Path()
        ..moveTo(l * 0.42, -alto)
        ..quadraticBezierTo(l * 1.2, -alto + l * 0.5, l * 0.9, -alto + l * 1.2);
      c.drawPath(bandera, palo);
    }
  }
}

// ------------------------------------------------------------ Prisma
class _Prisma extends _PintorFondo {
  _Prisma(super.t, super.p);

  @override
  void paint(Canvas c, Size s) {
    fondo(c, s);
    final r = Offset.zero & s;
    final centro = Alignment(math.sin(fase()) * 0.35, -1.1);
    c.drawRect(
      r,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = SweepGradient(
          center: centro,
          transform: GradientRotation(fase()),
          colors: [
            p.principal.withValues(alpha: 0.0), p.principal.withValues(alpha: 0.32), p.calido.withValues(alpha: 0.0),
            p.frio.withValues(alpha: 0.28), p.principal.withValues(alpha: 0.0), p.calido.withValues(alpha: 0.26),
            p.principal.withValues(alpha: 0.0),
          ],
        ).createShader(r),
    );
    // un velo para que los haces se apaguen hacia abajo
    c.drawRect(
      r,
      Paint()
        ..shader = RadialGradient(
          center: centro,
          radius: 1.5,
          colors: [Colors.transparent, p.hondo.withValues(alpha: 0.75)],
        ).createShader(r),
    );
  }
}

// ------------------------------------------------------------ el GIF propio
class _Gif extends StatelessWidget {
  const _Gif({required this.url, required this.bytes, required this.paleta});
  final String url;
  final Uint8List? bytes;
  final _Paleta paleta;

  @override
  Widget build(BuildContext context) {
    final relleno = DecoratedBox(decoration: BoxDecoration(gradient: paleta.degradado));
    final b = bytes;
    if (b != null && b.isNotEmpty) {
      return Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true,
          errorBuilder: (_, _, _) => relleno);
    }
    if (url.isEmpty) return relleno;
    final ancho = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round().clamp(200, 1280);
    if (kIsWeb) {
      return ImagenRedWeb(url: url, fit: BoxFit.cover, anchoCache: ancho, cargando: (_) => relleno);
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      memCacheWidth: ancho,
      fadeInDuration: const Duration(milliseconds: 220),
      placeholder: (_, _) => relleno,
      errorWidget: (_, _, _) => relleno,
    );
  }
}
