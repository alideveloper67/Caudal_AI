import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../nucleo/temporadas.dart';

// Adornos de temporada para la foto de perfil: gorro de Papá Noel en Navidad,
// sombrero de copa en Año Nuevo, sombrero de paja en verano, vincha de corazones
// en San Valentín, escarapela en Fiestas Patrias, sombrero de bruja en Halloween
// y flor de la canela en el Día de la Canción Criolla.
//
// Se pintan sobre el avatar redondo sin cambiar su tamaño (sobresalen por
// arriba o por el borde). El gorrito de cumpleaños manda sobre estos.

/// Qué adorno toca hoy (null si no hay temporada o están apagados).
String? adornoDeHoy() => AdornosTemporada.activos ? Temporadas.i.principal?.id : null;

/// Interruptor global (Ajustes › Aspecto lo puede apagar).
class AdornosTemporada {
  AdornosTemporada._();
  static bool activos = true;

  /// Los que sabemos pintar.
  static const conocidos = {
    'navidad', 'anio_nuevo', 'verano', 'san_valentin', 'fiestas_patrias', 'halloween', 'cancion_criolla',
  };
}

/// Pinta el adorno [id] sobre un avatar de [radio]. Va en un Stack con Clip.none.
class AdornoTemporada extends StatelessWidget {
  const AdornoTemporada({super.key, required this.id, required this.radio});
  final String id;
  final double radio;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ExcludeSemantics(
          child: SizedBox(width: radio * 2, height: radio * 2, child: CustomPaint(painter: PintorAdorno(id))),
        ),
      );
}

class PintorAdorno extends CustomPainter {
  const PintorAdorno(this.id);
  final String id;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    canvas.save();
    // todo se dibuja en unidades del radio, con el centro del avatar en (0, 0)
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(r);
    switch (id) {
      case 'navidad':
        _gorroNavidad(canvas);
      case 'anio_nuevo':
        _sombreroCopa(canvas);
      case 'verano':
        _sombreroPaja(canvas);
      case 'san_valentin':
        _vinchaCorazones(canvas);
      case 'fiestas_patrias':
        _escarapela(canvas);
      case 'halloween':
        _sombreroBruja(canvas);
      case 'cancion_criolla':
        _florCanela(canvas);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PintorAdorno old) => old.id != id;
}

Paint _relleno(Color c) => Paint()..color = c..isAntiAlias = true;
Paint _trazo(Color c, double ancho) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = ancho
  ..strokeCap = StrokeCap.round
  ..isAntiAlias = true;

/// Una sombra suave bajo el adorno, para que se despegue de cualquier foto.
void _sombra(Canvas c, Path p) => c.drawShadow(p, Colors.black, 0.06, false);

// ------------------------------------------------------------ Navidad
void _gorroNavidad(Canvas c) {
  c.save();
  c.translate(0, -0.78);
  c.rotate(-0.22);
  // el cuerpo rojo, caído hacia la derecha
  final cuerpo = Path()
    ..moveTo(-0.70, 0.02)
    ..cubicTo(-0.62, -0.55, -0.10, -0.92, 0.42, -0.88)
    ..cubicTo(0.78, -0.86, 0.98, -0.62, 1.02, -0.30)
    ..cubicTo(0.86, -0.50, 0.64, -0.52, 0.48, -0.40)
    ..cubicTo(0.62, -0.25, 0.68, -0.10, 0.70, 0.02)
    ..close();
  _sombra(c, cuerpo);
  c.drawPath(
    cuerpo,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFF4D5E), Color(0xFFC8102E), Color(0xFF8E0B20)],
      ).createShader(const Rect.fromLTWH(-0.7, -0.9, 1.75, 0.95)),
  );
  // brillo
  c.drawPath(
    Path()
      ..moveTo(-0.45, -0.18)
      ..quadraticBezierTo(-0.30, -0.60, 0.20, -0.75),
    _trazo(const Color(0x66FFFFFF), 0.06),
  );
  // ribete blanco de piel
  final ribete = RRect.fromRectAndRadius(const Rect.fromLTRB(-0.80, -0.08, 0.80, 0.20), const Radius.circular(0.14));
  _sombra(c, Path()..addRRect(ribete));
  c.drawRRect(ribete, _relleno(const Color(0xFFF7FBFF)));
  for (var i = 0; i < 7; i++) {
    c.drawCircle(Offset(-0.66 + i * 0.22, 0.06 + (i.isEven ? -0.03 : 0.02)), 0.07, _relleno(const Color(0xFFE3EDF7)));
  }
  // pompón
  c.drawCircle(const Offset(1.02, -0.27), 0.19, _relleno(const Color(0xFFF7FBFF)));
  c.drawCircle(const Offset(0.97, -0.32), 0.07, _relleno(Colors.white));
  c.restore();
}

// ------------------------------------------------------------ Año Nuevo
void _sombreroCopa(Canvas c) {
  c.save();
  c.translate(0.08, -0.80);
  c.rotate(0.18);
  final copa = Path()
    ..moveTo(-0.40, 0.0)
    ..lineTo(-0.36, -0.72)
    ..quadraticBezierTo(0, -0.80, 0.36, -0.72)
    ..lineTo(0.40, 0.0)
    ..close();
  _sombra(c, copa);
  c.drawPath(
    copa,
    Paint()
      ..shader = const LinearGradient(colors: [Color(0xFF2A2340), Color(0xFF0E0B18), Color(0xFF3A3258)])
          .createShader(const Rect.fromLTWH(-0.4, -0.8, 0.8, 0.8)),
  );
  // cinta dorada
  c.drawRect(const Rect.fromLTRB(-0.395, -0.22, 0.395, -0.08), _relleno(const Color(0xFFFFC857)));
  // ala
  c.drawOval(const Rect.fromLTRB(-0.72, -0.10, 0.72, 0.12), _relleno(const Color(0xFF1A1528)));
  c.drawOval(const Rect.fromLTRB(-0.72, -0.10, 0.72, 0.12), _trazo(const Color(0x55FFC857), 0.03));
  c.restore();
  // destellos
  _estrella(c, const Offset(-0.62, -1.20), 0.12, const Color(0xFFFFE08A));
  _estrella(c, const Offset(0.78, -1.40), 0.09, const Color(0xFFFFF4D6));
  _estrella(c, const Offset(-0.32, -1.52), 0.07, const Color(0xFFB9A6FF));
}

void _estrella(Canvas c, Offset o, double t, Color color) {
  final p = Path();
  for (var i = 0; i < 8; i++) {
    final a = i * math.pi / 4 - math.pi / 2;
    final rr = i.isEven ? t : t * 0.32;
    final pt = o + Offset(math.cos(a) * rr, math.sin(a) * rr);
    i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
  }
  p.close();
  c.drawPath(p, _relleno(color));
}

// ------------------------------------------------------------ Verano
void _sombreroPaja(Canvas c) {
  c.save();
  c.translate(0, -0.78);
  c.rotate(-0.14);
  const paja = Color(0xFFF2CF7A), pajaOscura = Color(0xFFC99A3E);
  final ala = Path()..addOval(const Rect.fromLTRB(-1.05, -0.16, 1.05, 0.18));
  _sombra(c, ala);
  c.drawPath(
    ala,
    Paint()
      ..shader = const RadialGradient(colors: [paja, pajaOscura], radius: 0.8)
          .createShader(const Rect.fromLTRB(-1.05, -0.16, 1.05, 0.18)),
  );
  final copa = Path()
    ..moveTo(-0.50, 0.0)
    ..cubicTo(-0.50, -0.62, 0.50, -0.62, 0.50, 0.0)
    ..close();
  c.drawPath(copa, _relleno(paja));
  // tejido
  for (var i = 1; i < 4; i++) {
    c.drawArc(Rect.fromCenter(center: Offset.zero, width: 1.0 - i * 0.18, height: 0.9 - i * 0.18), math.pi, math.pi,
        false, _trazo(const Color(0x33A0702A), 0.025));
  }
  // cinta
  c.drawPath(
    Path()
      ..moveTo(-0.50, -0.06)
      ..quadraticBezierTo(0, -0.16, 0.50, -0.06)
      ..lineTo(0.50, -0.18)
      ..quadraticBezierTo(0, -0.28, -0.50, -0.18)
      ..close(),
    _relleno(const Color(0xFFFF7A3D)),
  );
  // flor de la cinta
  c.drawCircle(const Offset(0.34, -0.17), 0.09, _relleno(const Color(0xFF22D3EE)));
  c.drawCircle(const Offset(0.34, -0.17), 0.035, _relleno(const Color(0xFFFFF1A8)));
  c.restore();
}

// ------------------------------------------------------------ San Valentín
Path _corazon(Offset o, double t) => Path()
  ..moveTo(o.dx, o.dy + t * 0.85)
  ..cubicTo(o.dx - t * 1.25, o.dy + t * 0.05, o.dx - t * 0.75, o.dy - t * 0.95, o.dx, o.dy - t * 0.35)
  ..cubicTo(o.dx + t * 0.75, o.dy - t * 0.95, o.dx + t * 1.25, o.dy + t * 0.05, o.dx, o.dy + t * 0.85)
  ..close();

void _vinchaCorazones(Canvas c) {
  // la vincha
  c.drawArc(const Rect.fromLTRB(-0.96, -0.98, 0.96, 0.94), math.pi * 1.08, math.pi * 0.84, false,
      _trazo(const Color(0xFFB5179E), 0.10));
  // los corazones sobre muelles
  void conMuelle(Offset base, Offset punta, double t) {
    c.drawLine(base, punta, _trazo(const Color(0xFFB5179E), 0.04));
    final h = _corazon(punta, t);
    _sombra(c, h);
    c.drawPath(
      h,
      Paint()
        ..shader = const LinearGradient(colors: [Color(0xFFFF8FB5), Color(0xFFFF4F8B), Color(0xFFD61F69)])
            .createShader(Rect.fromCircle(center: punta, radius: t)),
    );
    c.drawCircle(punta + Offset(-t * 0.35, -t * 0.25), t * 0.13, _relleno(const Color(0x99FFFFFF)));
  }

  conMuelle(const Offset(-0.52, -0.78), const Offset(-0.70, -1.30), 0.27);
  conMuelle(const Offset(0.52, -0.78), const Offset(0.70, -1.30), 0.27);
  conMuelle(const Offset(0, -0.95), const Offset(0, -1.42), 0.20);
}

// ------------------------------------------------------------ Fiestas Patrias
void _escarapela(Canvas c) {
  const o = Offset(0.66, 0.62);
  const rojo = Color(0xFFD91023);
  // cintas
  for (final (dx, giro) in const [(-0.10, 0.25), (0.10, -0.25)]) {
    c.save();
    c.translate(o.dx + dx, o.dy + 0.10);
    c.rotate(giro);
    final cinta = Path()
      ..moveTo(-0.08, 0)
      ..lineTo(0.08, 0)
      ..lineTo(0.08, 0.48)
      ..lineTo(0, 0.40)
      ..lineTo(-0.08, 0.48)
      ..close();
    c.drawPath(cinta, _relleno(rojo));
    c.drawRect(const Rect.fromLTRB(-0.027, 0, 0.027, 0.42), _relleno(Colors.white));
    c.restore();
  }
  // la roseta: plisado rojo, blanco, rojo
  final plisado = Path();
  for (var i = 0; i <= 24; i++) {
    final a = i * math.pi * 2 / 24;
    final rr = i.isEven ? 0.36 : 0.31;
    final pt = o + Offset(math.cos(a) * rr, math.sin(a) * rr);
    i == 0 ? plisado.moveTo(pt.dx, pt.dy) : plisado.lineTo(pt.dx, pt.dy);
  }
  plisado.close();
  _sombra(c, plisado);
  c.drawPath(plisado, _relleno(rojo));
  c.drawCircle(o, 0.24, _relleno(Colors.white));
  c.drawCircle(o, 0.13, _relleno(rojo));
  c.drawCircle(o + const Offset(-0.04, -0.04), 0.04, _relleno(const Color(0x88FFFFFF)));
}

// ------------------------------------------------------------ Halloween
void _sombreroBruja(Canvas c) {
  c.save();
  c.translate(0, -0.80);
  c.rotate(-0.16);
  final ala = Path()..addOval(const Rect.fromLTRB(-0.95, -0.14, 0.95, 0.16));
  _sombra(c, ala);
  c.drawPath(ala, _relleno(const Color(0xFF2B1747)));
  final cono = Path()
    ..moveTo(-0.52, 0.0)
    ..cubicTo(-0.36, -0.55, -0.12, -0.95, 0.10, -1.12)
    ..quadraticBezierTo(0.30, -1.22, 0.52, -1.00)
    ..quadraticBezierTo(0.30, -1.02, 0.22, -0.88)
    ..cubicTo(0.30, -0.55, 0.42, -0.25, 0.52, 0.0)
    ..close();
  c.drawPath(
    cono,
    Paint()
      ..shader = const LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFF3B1A70), Color(0xFF22103F)])
          .createShader(const Rect.fromLTRB(-0.52, -1.22, 0.52, 0)),
  );
  // cinta naranja con hebilla
  c.drawPath(
    Path()
      ..moveTo(-0.49, -0.04)
      ..lineTo(0.49, -0.04)
      ..lineTo(0.45, -0.20)
      ..lineTo(-0.44, -0.20)
      ..close(),
    _relleno(const Color(0xFFFF7A1A)),
  );
  c.drawRect(const Rect.fromLTRB(-0.10, -0.22, 0.10, -0.02), _trazo(const Color(0xFFFFD08A), 0.04));
  c.restore();
  // estrellita
  _estrella(c, const Offset(0.80, -1.30), 0.09, const Color(0xFFFFD08A));
}

// ------------------------------------------------------------ Canción Criolla
void _florCanela(Canvas c) {
  const o = Offset(-0.70, -0.66);
  // hojas
  for (final a in const [2.3, 3.5]) {
    c.save();
    c.translate(o.dx, o.dy);
    c.rotate(a);
    final hoja = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(0.20, -0.12, 0.46, 0)
      ..quadraticBezierTo(0.20, 0.12, 0, 0)
      ..close();
    c.drawPath(hoja, _relleno(const Color(0xFF3F8F3A)));
    c.restore();
  }
  // pétalos
  for (var i = 0; i < 6; i++) {
    c.save();
    c.translate(o.dx, o.dy);
    c.rotate(i * math.pi / 3 + 0.3);
    final petalo = Path()..addOval(const Rect.fromLTRB(0.04, -0.11, 0.38, 0.11));
    if (i == 0) _sombra(c, petalo);
    c.drawPath(
      petalo,
      Paint()
        ..shader = const LinearGradient(colors: [Color(0xFFF4C430), Color(0xFFFFE8C7)])
            .createShader(const Rect.fromLTRB(0.04, -0.11, 0.38, 0.11)),
    );
    c.restore();
  }
  c.drawCircle(o, 0.12, _relleno(const Color(0xFFB5651D)));
  c.drawCircle(o + const Offset(-0.03, -0.03), 0.04, _relleno(const Color(0xFFE0A060)));
}
