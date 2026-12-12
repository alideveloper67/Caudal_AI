// Las temporadas en pantalla (ver lib/nucleo/temporadas.dart): los marcos animados de la foto, las
// insignias, la decoración suave del perfil (nieve, corazones, calabazas...), el aviso de Inicio y la
// hoja con el calendario. Todo dibujado con código (CustomPainter), sin imágenes, y quieto con
// «reducir movimiento». Las piezas que solo dibujan reciben todo por parámetro (se prueban sin red).
// Igual que escritorio/descargador/ui/temporadas_ui.py.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../nucleo/temporadas.dart';
import 'paginas/perfil_social_ui.dart' show animacionesActivas;
import 'tema.dart';

Color _c(Temporada t, int i) => Color(t.colores[i]);

/// Un bucle de 0 a 1 que se queda quieto (en [quieto]) con «reducir movimiento» o si no hay que animar.
mixin _Fase<T extends StatefulWidget> on State<T>, SingleTickerProviderStateMixin<T> {
  late final AnimationController fase = AnimationController(vsync: this, duration: duracion);
  Duration get duracion;
  bool get debeAnimar;
  double get quieto => 0.35;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ajustar();
  }

  void ajustar() {
    if (debeAnimar && animacionesActivas(context)) {
      if (!fase.isAnimating) fase.repeat();
    } else {
      fase.stop();
      fase.value = quieto;
    }
  }

  @override
  void dispose() {
    fase.dispose();
    super.dispose();
  }
}

// ============================================================ figuritas

Path _corazon(Offset c, double s) {
  final w = s, h = s * 0.92;
  return Path()
    ..moveTo(c.dx, c.dy + h * 0.42)
    ..cubicTo(c.dx - w * 0.62, c.dy - h * 0.02, c.dx - w * 0.38, c.dy - h * 0.62, c.dx, c.dy - h * 0.2)
    ..cubicTo(c.dx + w * 0.38, c.dy - h * 0.62, c.dx + w * 0.62, c.dy - h * 0.02, c.dx, c.dy + h * 0.42)
    ..close();
}

void _copo(Canvas cv, Offset c, double r, Color color, double giro) {
  final p = Paint()
    ..color = color
    ..strokeWidth = math.max(1, r * 0.2)
    ..strokeCap = StrokeCap.round;
  for (var i = 0; i < 6; i++) {
    final a = giro + i * math.pi / 3;
    final d = Offset(math.cos(a), math.sin(a));
    cv.drawLine(c, c + d * r, p);
    final m = c + d * (r * 0.58);
    for (final s in [-1.0, 1.0]) {
      final b = a + s * 0.75;
      cv.drawLine(m, m + Offset(math.cos(b), math.sin(b)) * (r * 0.36), p);
    }
  }
}

void _chispa(Canvas cv, Offset c, double r, Color color) {
  final p = Path()
    ..moveTo(c.dx, c.dy - r)
    ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
    ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
    ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
    ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
    ..close();
  cv.drawPath(p, Paint()..color = color);
}

void _calabaza(Canvas cv, Offset c, double r, {bool cara = true}) {
  final naranja = Paint()..color = const Color(0xFFFF7A1A);
  final sombra = Paint()..color = const Color(0xFFD9530B);
  cv.drawOval(Rect.fromCenter(center: c + Offset(-r * 0.42, 0), width: r * 1.1, height: r * 1.55), sombra);
  cv.drawOval(Rect.fromCenter(center: c + Offset(r * 0.42, 0), width: r * 1.1, height: r * 1.55), sombra);
  cv.drawOval(Rect.fromCenter(center: c, width: r * 1.25, height: r * 1.65), naranja);
  cv.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: c + Offset(r * 0.06, -r * 0.88), width: r * 0.28, height: r * 0.42),
          Radius.circular(r * 0.1)),
      Paint()..color = const Color(0xFF2E8B3A));
  if (!cara) return;
  final luz = Paint()..color = const Color(0xFFFFE066);
  for (final s in [-1.0, 1.0]) {
    cv.drawPath(
        Path()
          ..moveTo(c.dx + s * r * 0.42, c.dy - r * 0.05)
          ..lineTo(c.dx + s * r * 0.16, c.dy - r * 0.05)
          ..lineTo(c.dx + s * r * 0.29, c.dy - r * 0.32)
          ..close(),
        luz);
  }
  final boca = Path()..moveTo(c.dx - r * 0.45, c.dy + r * 0.2);
  for (var i = 1; i <= 6; i++) {
    boca.lineTo(c.dx - r * 0.45 + i * r * 0.15, c.dy + r * (i.isOdd ? 0.42 : 0.24));
  }
  boca
    ..lineTo(c.dx + r * 0.3, c.dy + r * 0.5)
    ..lineTo(c.dx - r * 0.3, c.dy + r * 0.5)
    ..close();
  cv.drawPath(boca, luz);
}

void _murcielago(Canvas cv, Offset c, double r, double aleteo, Color color) {
  final y = r * (0.25 + 0.55 * aleteo);
  final p = Path()..moveTo(c.dx, c.dy - r * 0.15);
  for (final s in [1.0, -1.0]) {
    p
      ..moveTo(c.dx, c.dy)
      ..quadraticBezierTo(c.dx + s * r * 0.6, c.dy - y * 1.4, c.dx + s * r * 1.4, c.dy - y)
      ..quadraticBezierTo(c.dx + s * r * 1.1, c.dy - y * 0.2, c.dx + s * r * 0.95, c.dy + r * 0.1)
      ..quadraticBezierTo(c.dx + s * r * 0.7, c.dy - r * 0.05, c.dx + s * r * 0.5, c.dy + r * 0.2)
      ..quadraticBezierTo(c.dx + s * r * 0.3, c.dy, c.dx, c.dy + r * 0.25)
      ..close();
  }
  final pincel = Paint()..color = color;
  cv.drawPath(p, pincel);
  cv.drawOval(Rect.fromCenter(center: c, width: r * 0.5, height: r * 0.7), pincel);
}

void _flor(Canvas cv, Offset c, double r, double giro, Color petalo, Color centro) {
  final p = Paint()..color = petalo;
  for (var i = 0; i < 5; i++) {
    final a = giro + i * 2 * math.pi / 5;
    cv.save();
    cv.translate(c.dx + math.cos(a) * r * 0.5, c.dy + math.sin(a) * r * 0.5);
    cv.rotate(a);
    cv.drawOval(Rect.fromCenter(center: Offset.zero, width: r * 0.95, height: r * 0.62), p);
    cv.restore();
  }
  cv.drawCircle(c, r * 0.3, Paint()..color = centro);
}

void _nota(Canvas cv, Offset c, double r, Color color) {
  final p = Paint()..color = color;
  cv.save();
  cv.translate(c.dx, c.dy);
  cv.rotate(-0.35);
  cv.drawOval(Rect.fromCenter(center: Offset.zero, width: r * 1.1, height: r * 0.78), p);
  cv.restore();
  final tallo = Paint()
    ..color = color
    ..strokeWidth = math.max(1, r * 0.18);
  cv.drawLine(c + Offset(r * 0.48, -r * 0.1), c + Offset(r * 0.48, -r * 1.7), tallo);
  cv.drawPath(
      Path()
        ..moveTo(c.dx + r * 0.48, c.dy - r * 1.7)
        ..quadraticBezierTo(c.dx + r * 1.2, c.dy - r * 1.3, c.dx + r * 1.0, c.dy - r * 0.75),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, r * 0.18));
}

void _escarapela(Canvas cv, Offset c, double r) {
  const rojo = Color(0xFFD91023);
  for (final s in [-1.0, 1.0]) {
    cv.save();
    cv.translate(c.dx + s * r * 0.3, c.dy + r * 0.6);
    cv.rotate(s * 0.28);
    cv.drawPath(
        Path()
          ..moveTo(-r * 0.22, 0)
          ..lineTo(r * 0.22, 0)
          ..lineTo(r * 0.22, r * 1.05)
          ..lineTo(0, r * 0.82)
          ..lineTo(-r * 0.22, r * 1.05)
          ..close(),
        Paint()..color = s < 0 ? rojo : Colors.white);
    cv.restore();
  }
  for (var i = 0; i < 14; i++) {
    final a = i * 2 * math.pi / 14;
    cv.drawCircle(c + Offset(math.cos(a), math.sin(a)) * r * 0.82, r * 0.26, Paint()..color = rojo);
  }
  cv.drawCircle(c, r * 0.86, Paint()..color = rojo);
  cv.drawCircle(c, r * 0.6, Paint()..color = Colors.white);
  cv.drawCircle(c, r * 0.32, Paint()..color = rojo);
}

void _bandera(Canvas cv, Offset c, double w, double ondea) {
  final h = w * 0.66;
  final ancho = w / 3;
  for (var i = 0; i < 3; i++) {
    final x0 = c.dx - w / 2 + i * ancho;
    final y0 = c.dy - h / 2 + math.sin(ondea + i) * w * 0.06;
    cv.drawRect(Rect.fromLTWH(x0, y0, ancho + 0.5, h),
        Paint()..color = i == 1 ? Colors.white : const Color(0xFFD91023));
  }
  cv.drawLine(Offset(c.dx - w / 2, c.dy - h / 2 - 1), Offset(c.dx - w / 2, c.dy + h), Paint()
    ..color = const Color(0xFF6B4A2E)
    ..strokeWidth = math.max(1, w * 0.08));
}

void _sol(Canvas cv, Offset c, double r, double giro, Color color) {
  final rayo = Paint()..color = color;
  for (var i = 0; i < 10; i++) {
    final a = giro + i * 2 * math.pi / 10;
    final d = Offset(math.cos(a), math.sin(a));
    final n = Offset(-d.dy, d.dx);
    cv.drawPath(
        Path()
          ..moveTo(c.dx + d.dx * r * 1.15 + n.dx * r * 0.2, c.dy + d.dy * r * 1.15 + n.dy * r * 0.2)
          ..lineTo(c.dx + d.dx * r * 1.65, c.dy + d.dy * r * 1.65)
          ..lineTo(c.dx + d.dx * r * 1.15 - n.dx * r * 0.2, c.dy + d.dy * r * 1.15 - n.dy * r * 0.2)
          ..close(),
        rayo);
  }
  cv.drawCircle(c, r, Paint()
    ..shader = RadialGradient(colors: [const Color(0xFFFFF1A8), color]).createShader(Rect.fromCircle(center: c, radius: r)));
}

// ============================================================ marco de la foto

/// El marco animado de temporada: va por fuera de la foto (mismo tamaño total que el Aro Caudal) y
/// sus adornos (copos, corazones, calabazas...) asoman un poco por fuera.
class MarcoTemporada extends StatefulWidget {
  const MarcoTemporada({super.key, required this.temporada, required this.radio, required this.child,
      this.animar = true, this.grosor = 4});

  final String temporada;
  final double radio;
  final Widget child;
  final bool animar;
  final double grosor;

  @override
  State<MarcoTemporada> createState() => _MarcoTemporadaState();
}

class _MarcoTemporadaState extends State<MarcoTemporada> with SingleTickerProviderStateMixin, _Fase {
  @override
  Duration get duracion => const Duration(seconds: 12);
  @override
  bool get debeAnimar => widget.animar;

  @override
  void didUpdateWidget(MarcoTemporada old) {
    super.didUpdateWidget(old);
    ajustar();
  }

  @override
  Widget build(BuildContext context) {
    final t = temporadaPorId[widget.temporada];
    if (t == null) return widget.child;
    final lado = widget.radio * 2 + widget.grosor * 2 + 6;
    return Semantics(
      label: t.marco,
      child: SizedBox(
        width: lado,
        height: lado,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: fase,
            builder: (_, hijo) => CustomPaint(
              painter: PintorMarcoTemporada(t, fase.value, widget.grosor, adornos: false),
              foregroundPainter: PintorMarcoTemporada(t, fase.value, widget.grosor, adornos: true),
              child: hijo,
            ),
            child: Center(child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// Dibuja el aro ([adornos] falso: va detrás de la foto) o los adornos (delante).
class PintorMarcoTemporada extends CustomPainter {
  PintorMarcoTemporada(this.t, this.fase, this.grosor, {required this.adornos});
  final Temporada t;
  final double fase;
  final double grosor;
  final bool adornos;

  @override
  void paint(Canvas cv, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - grosor / 2 - 1;
    final giro = fase * 2 * math.pi;
    if (!adornos) {
      _aro(cv, c, r, giro);
      return;
    }
    final s = r / 60; // los adornos se ven igual a cualquier tamaño
    switch (t.id) {
      case 'navidad':
        for (var i = 0; i < 6; i++) {
          final a = giro * 0.5 + i * math.pi / 3;
          final p = c + Offset(math.cos(a), math.sin(a)) * (r + 2 * s);
          cv.drawCircle(p, 7 * s, Paint()
            ..color = const Color(0x66BFE6FF)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
          _copo(cv, p, (i.isEven ? 7 : 5) * s, Colors.white, giro * 2 + i);
        }
        // una ramita de acebo abajo a la derecha
        final h = c + Offset(math.cos(math.pi * 0.3), math.sin(math.pi * 0.3)) * r;
        for (final a in [-0.5, 0.7]) {
          cv.save();
          cv.translate(h.dx, h.dy);
          cv.rotate(a);
          cv.drawOval(Rect.fromCenter(center: Offset(9 * s, 0), width: 16 * s, height: 7 * s),
              Paint()..color = const Color(0xFF2BB673));
          cv.restore();
        }
        for (final o in [const Offset(-2, -2), const Offset(3, -1), const Offset(0, 3)]) {
          cv.drawCircle(h + o * s, 3 * s, Paint()..color = const Color(0xFFE53950));
        }
      case 'anio_nuevo':
        for (var i = 0; i < 4; i++) {
          final k = (fase * 3 + i / 4) % 1.0;
          final a = i * math.pi / 2 + math.pi / 4;
          final centro = c + Offset(math.cos(a), math.sin(a)) * (r + 4 * s);
          final color = [_c(t, 0), const Color(0xFFFF4FA3), _c(t, 2), const Color(0xFF7CFFB2)][i];
          final alfa = (1 - k).clamp(0.0, 1.0);
          for (var j = 0; j < 8; j++) {
            final b = j * math.pi / 4 + i;
            final p = centro + Offset(math.cos(b), math.sin(b)) * (3 + k * 11) * s;
            cv.drawCircle(p, (1.8 - k) * s + 0.4, Paint()..color = color.withValues(alpha: alfa));
          }
        }
        for (var i = 0; i < 5; i++) {
          final a = -giro + i * 2 * math.pi / 5;
          final brillo = (math.sin(giro * 3 + i * 1.7) + 1) / 2;
          _chispa(cv, c + Offset(math.cos(a), math.sin(a)) * r, (2.5 + 3 * brillo) * s,
              Colors.white.withValues(alpha: 0.5 + 0.5 * brillo));
        }
      case 'verano':
        for (var i = 0; i < 12; i++) {
          final a = giro * 0.25 + i * math.pi / 6;
          final d = Offset(math.cos(a), math.sin(a));
          final n = Offset(-d.dy, d.dx);
          final base = c + d * (r + 3 * s);
          cv.drawPath(
              Path()
                ..moveTo(base.dx + n.dx * 3 * s, base.dy + n.dy * 3 * s)
                ..lineTo(base.dx + d.dx * (i.isEven ? 9 : 6) * s, base.dy + d.dy * (i.isEven ? 9 : 6) * s)
                ..lineTo(base.dx - n.dx * 3 * s, base.dy - n.dy * 3 * s)
                ..close(),
              Paint()..color = _c(t, 0).withValues(alpha: 0.9));
        }
        _sol(cv, c + Offset(r * 0.72, -r * 0.72), 7 * s, giro, const Color(0xFFFFB627));
      case 'san_valentin':
        for (var i = 0; i < 5; i++) {
          final a = giro * 0.6 + i * 2 * math.pi / 5;
          final pulso = 1 + 0.18 * math.sin(giro * 4 + i);
          final p = c + Offset(math.cos(a), math.sin(a)) * (r + 1 * s);
          final color = i.isEven ? _c(t, 0) : const Color(0xFFFF8FB8);
          cv.drawPath(_corazon(p, 15 * s * pulso), Paint()
            ..color = color.withValues(alpha: 0.45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
          cv.drawPath(_corazon(p, 11 * s * pulso), Paint()..color = color);
          cv.drawCircle(p + Offset(-2.5 * s, -2 * s), 1.4 * s, Paint()..color = Colors.white.withValues(alpha: 0.8));
        }
      case 'fiestas_patrias':
        _escarapela(cv, c + Offset(0, r), 10 * s);
        _bandera(cv, c + Offset(-r * 0.92, -r * 0.5), 16 * s, giro * 3);
        _bandera(cv, c + Offset(r * 0.92, -r * 0.5), 16 * s, giro * 3 + 1);
      case 'halloween':
        for (var i = 0; i < 3; i++) {
          final a = giro * 0.35 + i * 2 * math.pi / 3 + math.pi / 2;
          _calabaza(cv, c + Offset(math.cos(a), math.sin(a)) * (r + 1 * s), 8 * s);
        }
        for (var i = 0; i < 2; i++) {
          final a = -giro * 0.5 + i * math.pi + 0.4;
          _murcielago(cv, c + Offset(math.cos(a), math.sin(a)) * (r + 10 * s), 6 * s,
              (math.sin(giro * 10 + i * 2) + 1) / 2, const Color(0xFF2A1840));
        }
      case 'cancion_criolla':
        for (var i = 0; i < 4; i++) {
          final a = giro * 0.3 + i * math.pi / 2;
          _flor(cv, c + Offset(math.cos(a), math.sin(a)) * (r + 1 * s), 9 * s, giro + i, const Color(0xFFFFD6E0),
              _c(t, 1));
        }
        for (var i = 0; i < 2; i++) {
          final sube = math.sin(giro * 2 + i * math.pi) * 4 * s;
          _nota(cv, c + Offset(i == 0 ? -r * 0.95 : r * 0.95, -r * 0.55 + sube), 5 * s, _c(t, 1));
        }
    }
  }

  void _aro(Canvas cv, Offset c, double r, double giro) {
    final rect = Rect.fromCircle(center: c, radius: r);
    final List<Color> colores;
    switch (t.id) {
      case 'navidad':
        colores = const [Color(0xFFEAF6FF), Color(0xFF8FD3FF), Color(0xFFFFFFFF), Color(0xFFE53950), Color(0xFFEAF6FF)];
      case 'fiestas_patrias':
        // bicolor: franjas rojas y blancas que giran despacio
        final n = 12;
        for (var i = 0; i < n; i++) {
          cv.drawArc(rect, giro * 0.3 + i * 2 * math.pi / n, 2 * math.pi / n + 0.01, false, Paint()
            ..color = i.isEven ? const Color(0xFFD91023) : Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = grosor + 1);
        }
        cv.drawCircle(c, r, Paint()
          ..color = const Color(0x55D91023)
          ..style = PaintingStyle.stroke
          ..strokeWidth = grosor + 6
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
        return;
      default:
        colores = [_c(t, 0), _c(t, 1), _c(t, 2), _c(t, 1), _c(t, 0)];
    }
    final degradado = SweepGradient(colors: colores, transform: GradientRotation(giro));
    cv.drawCircle(c, r, Paint()
      ..shader = degradado.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor + 5
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
    cv.drawCircle(c, r, Paint()
      ..shader = degradado.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor);
  }

  @override
  bool shouldRepaint(PintorMarcoTemporada old) => old.fase != fase || old.t.id != t.id || old.grosor != grosor;
}

// ============================================================ insignias

const _grises = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 0.6, 0,
]);

/// La insignia de una temporada: una medalla con su dibujo. En grises mientras no se gana.
class InsigniaTemporada extends StatelessWidget {
  const InsigniaTemporada({super.key, required this.temporada, this.lado = 56, this.conseguida = true});
  final String temporada;
  final double lado;
  final bool conseguida;

  @override
  Widget build(BuildContext context) {
    final t = temporadaPorId[temporada];
    if (t == null) return SizedBox.square(dimension: lado);
    final dibujo = CustomPaint(size: Size.square(lado), painter: PintorInsigniaTemporada(t));
    return Semantics(
      label: conseguida ? 'Insignia ${t.insignia}' : 'Insignia ${t.insignia}, aún no conseguida',
      image: true,
      child: conseguida ? dibujo : ColorFiltered(colorFilter: _grises, child: dibujo),
    );
  }
}

class PintorInsigniaTemporada extends CustomPainter {
  PintorInsigniaTemporada(this.t);
  final Temporada t;

  @override
  void paint(Canvas cv, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final s = r / 30;
    // la medalla: fondo con los colores de la temporada, borde dorado y un brillo arriba
    cv.drawCircle(c, r * 0.98, Paint()
      ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [const Color(0xFFFFE9A8), const Color(0xFFC8912E)])
          .createShader(Rect.fromCircle(center: c, radius: r)));
    cv.drawCircle(c, r * 0.86, Paint()
      ..shader = RadialGradient(center: const Alignment(-0.3, -0.4), colors: [
        Color.lerp(_c(t, 0), Colors.white, 0.25)!,
        Color.lerp(_c(t, 0), Colors.black, 0.35)!,
      ]).createShader(Rect.fromCircle(center: c, radius: r * 0.86)));
    cv.drawCircle(c, r * 0.86, Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 * s);
    switch (t.id) {
      case 'navidad':
        final verde = Paint()..color = const Color(0xFF1F9D5C);
        for (var i = 0; i < 3; i++) {
          final y = c.dy - 10 * s + i * 7 * s;
          final w = (8 + i * 4) * s;
          cv.drawPath(
              Path()
                ..moveTo(c.dx, y - 6 * s)
                ..lineTo(c.dx + w, y + 6 * s)
                ..lineTo(c.dx - w, y + 6 * s)
                ..close(),
              verde);
        }
        cv.drawRect(Rect.fromCenter(center: c + Offset(0, 16 * s), width: 5 * s, height: 5 * s),
            Paint()..color = const Color(0xFF7A4B2A));
        _chispa(cv, c + Offset(0, -17 * s), 5 * s, const Color(0xFFFFD84D));
        for (final o in [const Offset(-5, -3), const Offset(6, 3), const Offset(-8, 9), const Offset(3, 11)]) {
          cv.drawCircle(c + o * s, 1.8 * s, Paint()..color = o.dx < 0 ? const Color(0xFFFFD84D) : const Color(0xFFE53950));
        }
      case 'anio_nuevo':
        for (final lado in [-1.0, 1.0]) {
          cv.save();
          cv.translate(c.dx + lado * 6 * s, c.dy + 2 * s);
          cv.rotate(-lado * 0.22);
          final copa = Path()
            ..moveTo(-5 * s, -14 * s)
            ..lineTo(5 * s, -14 * s)
            ..quadraticBezierTo(5 * s, -1 * s, 0, 1 * s)
            ..quadraticBezierTo(-5 * s, -1 * s, -5 * s, -14 * s)
            ..close();
          cv.drawPath(copa, Paint()..color = Colors.white.withValues(alpha: 0.9));
          cv.drawPath(
              Path()
                ..moveTo(-4.3 * s, -9 * s)
                ..lineTo(4.3 * s, -9 * s)
                ..quadraticBezierTo(4.3 * s, -1.5 * s, 0, 0)
                ..quadraticBezierTo(-4.3 * s, -1.5 * s, -4.3 * s, -9 * s),
              Paint()..color = const Color(0xFFFFC857));
          cv.drawLine(Offset(0, 1 * s), Offset(0, 11 * s), Paint()
            ..color = Colors.white
            ..strokeWidth = 1.4 * s);
          cv.drawLine(Offset(-4 * s, 11 * s), Offset(4 * s, 11 * s), Paint()
            ..color = Colors.white
            ..strokeWidth = 1.6 * s
            ..strokeCap = StrokeCap.round);
          cv.restore();
        }
        _chispa(cv, c + Offset(0, -17 * s), 5 * s, Colors.white);
        _chispa(cv, c + Offset(-14 * s, -12 * s), 3 * s, const Color(0xFFFFE08A));
        _chispa(cv, c + Offset(14 * s, -10 * s), 3 * s, const Color(0xFFFFE08A));
      case 'verano':
        _sol(cv, c + Offset(0, -4 * s), 8 * s, 0.2, const Color(0xFFFFB627));
        for (var i = 0; i < 2; i++) {
          final y = c.dy + (12 + i * 6) * s;
          final ola = Path()..moveTo(c.dx - 20 * s, y);
          for (var x = -20; x < 20; x += 8) {
            ola.quadraticBezierTo(c.dx + (x + 2) * s, y - 4 * s, c.dx + (x + 4) * s, y);
            ola.quadraticBezierTo(c.dx + (x + 6) * s, y + 4 * s, c.dx + (x + 8) * s, y);
          }
          cv.drawPath(ola, Paint()
            ..color = i == 0 ? const Color(0xFF22D3EE) : const Color(0xFF7CE7FF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6 * s
            ..strokeCap = StrokeCap.round);
        }
      case 'san_valentin':
        cv.drawPath(_corazon(c + Offset(0, 1 * s), 30 * s), Paint()..color = const Color(0xFFFF4F8B));
        cv.drawPath(_corazon(c + Offset(-3 * s, -2 * s), 12 * s), Paint()..color = Colors.white.withValues(alpha: 0.25));
        final flecha = Paint()
          ..color = const Color(0xFFFFE08A)
          ..strokeWidth = 2 * s
          ..strokeCap = StrokeCap.round;
        final a = c + Offset(-18 * s, 12 * s), b = c + Offset(18 * s, -12 * s);
        cv.drawLine(a, b, flecha);
        cv.drawPath(
            Path()
              ..moveTo(b.dx + 2 * s, b.dy - 1.5 * s)
              ..lineTo(b.dx - 5 * s, b.dy - 1 * s)
              ..lineTo(b.dx - 1 * s, b.dy + 5 * s)
              ..close(),
            Paint()..color = const Color(0xFFFFE08A));
        for (final k in [0.0, 3.5]) {
          cv.drawLine(a + Offset(k * s, -k * 0.66 * s), a + Offset((k - 3) * s, (-k * 0.66 - 4) * s), flecha);
        }
      case 'fiestas_patrias':
        _escarapela(cv, c + Offset(0, -4 * s), 13 * s);
      case 'halloween':
        _calabaza(cv, c + Offset(0, 3 * s), 15 * s);
        _murcielago(cv, c + Offset(13 * s, -15 * s), 5 * s, 0.6, const Color(0xFF1B0F2B));
      case 'cancion_criolla':
        cv.save();
        cv.translate(c.dx, c.dy);
        cv.rotate(-0.55);
        final madera = Paint()..color = const Color(0xFFD08A3C);
        cv.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-2 * s, -24 * s, 4 * s, 22 * s), Radius.circular(1 * s)),
            Paint()..color = const Color(0xFF5A3418));
        cv.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-3.2 * s, -27 * s, 6.4 * s, 6 * s), Radius.circular(1.5 * s)),
            Paint()..color = const Color(0xFF3E2410));
        cv.drawCircle(Offset(0, 1 * s), 8 * s, madera);
        cv.drawCircle(Offset(0, 11 * s), 10.5 * s, madera);
        cv.drawCircle(Offset(0, 5 * s), 3.4 * s, Paint()..color = const Color(0xFF3E2410));
        cv.drawRect(Rect.fromLTWH(-4 * s, 14 * s, 8 * s, 2 * s), Paint()..color = const Color(0xFF3E2410));
        for (final x in [-1.0, 0.0, 1.0]) {
          cv.drawLine(Offset(x * s, -26 * s), Offset(x * s, 15 * s), Paint()
            ..color = Colors.white.withValues(alpha: 0.6)
            ..strokeWidth = 0.5 * s);
        }
        cv.restore();
        _flor(cv, c + Offset(12 * s, 10 * s), 7 * s, 0.3, const Color(0xFFFFD6E0), const Color(0xFFF4C430));
    }
  }

  @override
  bool shouldRepaint(PintorInsigniaTemporada old) => old.t.id != t.id;
}

// ============================================================ decoración del perfil

/// La decoración suave de la cabecera durante la temporada: nieve, chispas de Año Nuevo, brillos de
/// verano, corazones, papelitos rojiblancos, murciélagos o pétalos y notas. No tapa los toques.
class DecoracionTemporada extends StatefulWidget {
  const DecoracionTemporada({super.key, required this.temporada, this.animar = true, this.cantidad = 22});
  final String temporada;
  final bool animar;
  final int cantidad;

  @override
  State<DecoracionTemporada> createState() => _DecoracionTemporadaState();
}

class _DecoracionTemporadaState extends State<DecoracionTemporada> with SingleTickerProviderStateMixin, _Fase {
  @override
  Duration get duracion => const Duration(seconds: 14);
  @override
  bool get debeAnimar => widget.animar;

  late final List<(double, double, double)> _piezas = () {
    final r = math.Random(widget.temporada.hashCode);
    return [for (var i = 0; i < widget.cantidad; i++) (r.nextDouble(), r.nextDouble(), r.nextDouble())];
  }();

  @override
  Widget build(BuildContext context) {
    final t = temporadaPorId[widget.temporada];
    if (t == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: fase,
          builder: (_, _) => CustomPaint(painter: PintorDecoracion(t, fase.value, _piezas), size: Size.infinite),
        ),
      ),
    );
  }
}

class PintorDecoracion extends CustomPainter {
  PintorDecoracion(this.t, this.fase, this.piezas);
  final Temporada t;
  final double fase;
  final List<(double, double, double)> piezas;

  @override
  void paint(Canvas cv, Size size) {
    if (size.isEmpty) return;
    cv.save();
    cv.clipRect(Offset.zero & size);
    final w = size.width, h = size.height;
    for (final (i, (x, f, v)) in piezas.indexed) {
      final av = (fase * (0.6 + v * 0.8) * (i.isEven ? 1 : 1.3) + f) % 1.0;
      final vaiven = math.sin((av * 2 + f) * 2 * math.pi);
      switch (t.id) {
        case 'navidad':
          final p = Offset(x * w + vaiven * 10, av * (h + 12) - 6);
          final r = 1.4 + v * 2.4;
          if (i % 5 == 0) {
            _copo(cv, p, r * 2.2, Colors.white.withValues(alpha: 0.55), av * 6);
          } else {
            cv.drawCircle(p, r, Paint()..color = Colors.white.withValues(alpha: 0.35 + v * 0.35));
          }
        case 'anio_nuevo':
          final brillo = (math.sin((fase * 6 + f) * 2 * math.pi) + 1) / 2;
          final p = Offset(x * w, (f * 0.85 + 0.05) * h + vaiven * 4);
          _chispa(cv, p, 2 + 4 * brillo * v, [_c(t, 0), _c(t, 2), const Color(0xFFFF8FD0)][i % 3]
              .withValues(alpha: 0.25 + 0.55 * brillo));
        case 'verano':
          final p = Offset((x + fase * 0.1 * (v + 0.3)) % 1.0 * w, (f * 0.9 + 0.05) * h + vaiven * 6);
          final r = 4 + v * 10;
          cv.drawCircle(p, r, Paint()
            ..color = (i.isEven ? const Color(0xFFFFE08A) : const Color(0xFF7CE7FF)).withValues(alpha: 0.10 + v * 0.12)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
        case 'san_valentin':
          final p = Offset(x * w + vaiven * 9, h + 10 - av * (h + 24));
          final alfa = (math.sin(av * math.pi)).clamp(0.0, 1.0) * 0.6;
          cv.drawPath(_corazon(p, 7 + v * 8), Paint()
            ..color = (i.isEven ? _c(t, 0) : const Color(0xFFFF9EC4)).withValues(alpha: alfa));
        case 'fiestas_patrias':
          final p = Offset(x * w + vaiven * 8, av * (h + 12) - 6);
          cv.save();
          cv.translate(p.dx, p.dy);
          cv.rotate((av * 5 + f) * math.pi);
          cv.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 7, height: 3.5),
                  const Radius.circular(1)),
              Paint()..color = (i.isEven ? const Color(0xFFD91023) : Colors.white).withValues(alpha: 0.7));
          cv.restore();
        case 'halloween':
          if (i % 6 == 0) {
            final p = Offset((x + fase * (0.5 + v)) % 1.0 * (w + 40) - 20, (f * 0.6 + 0.08) * h + vaiven * 8);
            _murcielago(cv, p, 6 + v * 4, (math.sin(fase * 60 * (0.6 + v) + i) + 1) / 2,
                const Color(0xFF1B0F2B).withValues(alpha: 0.75));
          } else {
            final brillo = (math.sin((fase * 5 + f) * 2 * math.pi) + 1) / 2;
            cv.drawCircle(Offset(x * w + vaiven * 6, (f * 0.9 + 0.05) * h), 1.5 + v * 1.5, Paint()
              ..color = (i.isEven ? _c(t, 0) : _c(t, 2)).withValues(alpha: 0.2 + 0.5 * brillo)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5));
          }
        case 'cancion_criolla':
          if (i % 4 == 0) {
            _nota(cv, Offset(x * w + vaiven * 6, h + 8 - av * (h + 20)), 3.5 + v * 2,
                _c(t, 1).withValues(alpha: (math.sin(av * math.pi)).clamp(0.0, 1.0) * 0.7));
          } else {
            final p = Offset(x * w + vaiven * 10, av * (h + 12) - 6);
            cv.save();
            cv.translate(p.dx, p.dy);
            cv.rotate((av * 3 + f) * math.pi);
            cv.drawOval(Rect.fromCenter(center: Offset.zero, width: 7 + v * 4, height: 4 + v * 2),
                Paint()..color = const Color(0xFFFFD6E0).withValues(alpha: 0.6));
            cv.restore();
          }
      }
    }
    cv.restore();
  }

  @override
  bool shouldRepaint(PintorDecoracion old) => old.fase != fase || old.t.id != t.id;
}

// ============================================================ aviso en Inicio

/// «¡Llegó Navidad! Gana el marco de nieve»: sale una vez por temporada en Inicio hasta que se cierra.
class TemporadaInicio extends StatelessWidget {
  const TemporadaInicio({super.key, this.servicio});

  /// Para las pruebas (por defecto, el de la cuenta abierta).
  final Temporadas? servicio;

  @override
  Widget build(BuildContext context) {
    final s = servicio ?? Temporadas.i;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final t = s.bannerPendiente;
        if (t == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.s),
          child: BannerTemporada(
            temporada: t,
            ganada: s.progreso.tieneEdicion(t.id, s.edicionActiva(t) ?? 0),
            alAbrir: () => HojaTemporadas.abrir(context, servicio: s),
            alCerrar: () => s.cerrarBanner(t),
          ),
        );
      },
    );
  }
}

class BannerTemporada extends StatelessWidget {
  const BannerTemporada({super.key, required this.temporada, this.ganada = false, this.alAbrir, this.alCerrar});
  final Temporada temporada;
  final bool ganada;
  final VoidCallback? alAbrir;
  final VoidCallback? alCerrar;

  @override
  Widget build(BuildContext context) {
    final t = temporada;
    final marco = t.marco.replaceFirst('Marco', 'marco');
    final titulo = ganada ? '¡Ya tienes el $marco!' : '${t.llegada} Gana el $marco';
    final texto = ganada ? 'Póntelo en tu perfil mientras dure ${t.nombre}.' : t.como;
    final oscuro = Color.lerp(_c(t, 0), Colors.black, 0.45)!;
    return Semantics(
      button: true,
      label: '$titulo. $texto',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: alAbrir,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [oscuro, Color.lerp(_c(t, 1), Colors.black, 0.4)!]),
              border: Border.all(color: _c(t, 2).withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Stack(children: [
              Positioned.fill(child: DecoracionTemporada(temporada: t.id, cantidad: 14)),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
                child: Row(children: [
                  InsigniaTemporada(temporada: t.id, lado: 46),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(titulo,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: Colors.white, height: 1.2)),
                      const SizedBox(height: 3),
                      Text(texto,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.85), height: 1.3)),
                    ]),
                  ),
                  if (alCerrar != null)
                    IconButton(
                      tooltip: 'Cerrar',
                      onPressed: alCerrar,
                      icon: Icon(Icons.close_rounded, color: Colors.white.withValues(alpha: 0.8), size: 20),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ============================================================ en el perfil

/// Las temporadas en el perfil: en el mío, la temporada activa con su progreso y el botón del marco,
/// y mis insignias; en el de otra persona, sus insignias (si no tiene, no ocupa lugar).
class SeccionTemporadas extends StatelessWidget {
  const SeccionTemporadas({super.key, required this.propio, this.datos, this.servicio});
  final bool propio;

  /// Lo de otra persona (temporada_de).
  final TemporadaDe? datos;
  final Temporadas? servicio;

  @override
  Widget build(BuildContext context) {
    final s = servicio ?? Temporadas.i;
    if (!propio) {
      final premios = datos?.premios ?? const <PremioTemporada>[];
      if (premios.isEmpty) return const SizedBox.shrink();
      return _caja(context, s, premios, null);
    }
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => _caja(context, s, s.progreso.todas, s.principal),
    );
  }

  Widget _caja(BuildContext context, Temporadas s, List<PremioTemporada> premios, Temporada? activa) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.entreSecciones - 4, Esp.lado, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Temporadas', style: estiloTituloSeccion)),
          if (propio)
            TextButton(onPressed: () => HojaTemporadas.abrir(context, servicio: s), child: Text('Calendario', style: TextStyle(fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily))),
        ]),
        if (propio && activa != null) ...[
          const SizedBox(height: 8),
          TarjetaTemporadaActiva(temporada: activa, servicio: s),
        ] else if (propio) ...[
          const SizedBox(height: 4),
          Text(_proxima(s.reloj()), style: estiloSecundario),
        ],
        if (premios.isNotEmpty) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 104,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: premios.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) {
                final p = premios[i];
                return Tooltip(
                  message: p.datos?.como ?? '',
                  child: SizedBox(
                    width: 84,
                    child: Column(children: [
                      InsigniaTemporada(temporada: p.temporada, lado: 58),
                      const SizedBox(height: 6),
                      Text(p.titulo, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, height: 1.15)),
                    ]),
                  ),
                );
              },
            ),
          ),
        ],
      ]),
    );
  }
}

/// «La próxima temporada es Año Nuevo, del 27 de diciembre al 2 de enero.»
String _proxima(DateTime ahora) {
  final lima = horaLima(ahora);
  for (var k = 1; k <= 366; k++) {
    final d = DateTime.utc(lima.year, lima.month, lima.day + k);
    final a = temporadasActivasEl(d);
    if (a.isNotEmpty) {
      final t = a.first;
      return 'La próxima temporada es ${t.nombre}, ${fechasDeTemporada(t)}. Ese día podrás ganar su insignia y su marco.';
    }
  }
  return '';
}

/// La temporada activa en mi perfil: su insignia, cómo se gana (con la barra) y el marco.
class TarjetaTemporadaActiva extends StatefulWidget {
  const TarjetaTemporadaActiva({super.key, required this.temporada, required this.servicio});
  final Temporada temporada;
  final Temporadas servicio;

  @override
  State<TarjetaTemporadaActiva> createState() => _TarjetaTemporadaActivaState();
}

class _TarjetaTemporadaActivaState extends State<TarjetaTemporadaActiva> {
  bool _ocupado = false;

  Future<void> _marco(bool poner) async {
    setState(() => _ocupado = true);
    final error = await widget.servicio.elegirMarco(poner ? widget.temporada.id : null);
    if (!mounted) return;
    setState(() => _ocupado = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(error ?? (poner ? 'Listo: tu foto lleva el ${widget.temporada.marco.toLowerCase()}.' : 'Quitaste el marco de temporada.'))));
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.temporada;
    final s = widget.servicio;
    final ed = s.edicionActiva(t) ?? 0;
    final ganada = s.progreso.tieneEdicion(t.id, ed) || s.progreso.tiene(t.id);
    final puesto = s.marcoMio == t.id;
    final valor = s.progreso.valor(t, ed).clamp(0, t.meta);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(colors: [
          Color.lerp(_c(t, 0), C.superficie2, 0.78)!,
          Color.lerp(_c(t, 1), C.superficie2, 0.82)!,
        ]),
        border: Border.all(color: _c(t, 0).withValues(alpha: 0.45)),
      ),
      child: Row(children: [
        MarcoTemporada(
          temporada: t.id,
          radio: 26,
          grosor: 3,
          child: InsigniaTemporada(temporada: t.id, lado: 46, conseguida: ganada),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t.nombre} · ${t.insignia}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
            const SizedBox(height: 3),
            Text(ganada ? '¡La ganaste! Ya puedes ponerte el ${t.marco.toLowerCase()} hasta que termine la temporada.' : t.como,
                style: estiloSecundario),
            if (!ganada && t.criterio != CriterioTemporada.dedicar) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: t.meta == 0 ? 1 : valor / t.meta,
                  minHeight: 7,
                  backgroundColor: C.borde,
                  valueColor: AlwaysStoppedAnimation(_c(t, 0)),
                ),
              ),
              const SizedBox(height: 4),
              Text('$valor de ${t.meta}', style: estiloDetalle),
            ],
            if (ganada) ...[
              const SizedBox(height: 8),
              FilledButton.tonal(
                onPressed: _ocupado ? null : () => _marco(!puesto),
                child: Text(puesto ? 'Quitar el marco' : 'Ponerme el marco'),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

// ============================================================ el calendario

/// La hoja con todas las temporadas: fechas, cómo se gana cada insignia y cómo se ve cada marco.
class HojaTemporadas extends StatelessWidget {
  const HojaTemporadas({super.key, required this.servicio});
  final Temporadas servicio;

  static Future<void> abrir(BuildContext context, {Temporadas? servicio}) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: C.panel,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
        builder: (_) => HojaTemporadas(servicio: servicio ?? Temporadas.i),
      );

  @override
  Widget build(BuildContext context) {
    final s = servicio;
    final activas = {for (final t in s.activas) t.id};
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      maxChildSize: 0.95,
      builder: (context, ctrl) => ListenableBuilder(
        listenable: s,
        builder: (context, _) => ListView(
          controller: ctrl,
          padding: const EdgeInsets.fromLTRB(Esp.lado, 10, Esp.lado, 28),
          children: [
            Center(
              child: Container(width: 38, height: 4,
                  decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 14),
            const Text('Temporadas de Caudal', style: estiloTituloSeccion),
            const SizedBox(height: 4),
            const Text(
                'En cada fecha especial hay una insignia que se gana escuchando música y un marco animado para tu '
                'foto. El marco solo se puede usar mientras dura su temporada; la insignia se queda para siempre.',
                style: estiloSecundario),
            const SizedBox(height: 14),
            for (final t in [...calendarioTemporadas]..sort((a, b) => activas.contains(b.id) == activas.contains(a.id)
                ? 0
                : activas.contains(a.id) ? -1 : 1))
              _FilaTemporada(temporada: t, activa: activas.contains(t.id), ganada: s.progreso.tiene(t.id),
                  servicio: s),
          ],
        ),
      ),
    );
  }
}

class _FilaTemporada extends StatelessWidget {
  const _FilaTemporada({required this.temporada, required this.activa, required this.ganada, required this.servicio});
  final Temporada temporada;
  final bool activa;
  final bool ganada;
  final Temporadas servicio;

  @override
  Widget build(BuildContext context) {
    final t = temporada;
    final anios = [for (final p in servicio.progreso.todas) if (p.temporada == t.id) p.edicion]..sort();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: activa ? Color.lerp(_c(t, 0), C.superficie2, 0.82) : C.superficie2,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: activa ? _c(t, 0).withValues(alpha: 0.6) : C.borde),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InsigniaTemporada(temporada: t.id, lado: 52, conseguida: ganada),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(t.nombre, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900))),
              if (activa)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: _c(t, 0), borderRadius: BorderRadius.circular(10)),
                  child: const Text('Ahora', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                ),
            ]),
            Text(fechasDeTemporada(t), style: estiloDetalle),
            const SizedBox(height: 4),
            Text('Insignia «${t.insignia}»: ${t.como}', style: estiloSecundario),
            Text('Premio: ${t.marco.toLowerCase()} para tu foto.', style: estiloSecundario),
            if (anios.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('La ganaste en ${anios.join(', ')}.', style: TextStyle(fontSize: 12, color: _c(t, 2), fontWeight: FontWeight.w700)),
            ],
          ]),
        ),
        const SizedBox(width: 8),
        MarcoTemporada(
          temporada: t.id,
          radio: 20,
          grosor: 3,
          animar: activa,
          child: CircleAvatar(radius: 18, backgroundColor: C.fondo, child: Icon(Icons.person_rounded, color: C.texto3)),
        ),
      ]),
    );
  }
}
