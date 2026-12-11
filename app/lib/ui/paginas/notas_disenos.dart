// Los diseños de las notas musicales (ver lib/nucleo/disenos.dart): la burbuja de cada diseño, el
// escenario de la nota en grande y el selector con vista previa del editor.
//
// «clasica» es la burbuja blanca de siempre y la sigue dibujando BurbujaNota (perfil_social_ui.dart);
// aquí están los demás. Todo lo que se mueve sale de un solo reloj (el bucle de la burbuja,
// de 4 s, o el de la nota en grande, de 8 s) y cada movimiento cierra su ciclo en 4 s: no hay saltos
// al dar la vuelta. Nada de BackdropFilter: el «cristal» es un relleno lechoso con borde de luz.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../nucleo/disenos.dart';
import '../../nucleo/perfil_social.dart';
import '../../nucleo/social.dart' show CancionFav;
import '../comunes.dart';
import '../premium/distintivos_donador_ui.dart' show TextoNotaDonador;
import '../tema.dart';

const _tinta = Color(0xFF15161A);

/// Lo que se mueve (o se dibuja quieto) dentro de la burbuja. Desde «aurora», de los diseños exclusivos
/// de donadores: los cuatro primeros, vistosos; los cuatro últimos (grano del papel, vetas del mármol,
/// brillo de la seda y mancha de tinta), sobrios.
enum CapaNota { nada, estrellas, brasas, destello, aurora, galaxia, chispas, prisma, grano, vetas, satin, tinta }

/// Cómo se ve una nota con un diseño: fondo, letras y lo que se mueve.
class AspectoNota {
  const AspectoNota({
    required this.fondo,
    required this.texto,
    required this.sub,
    required this.etiqueta,
    this.borde,
    this.brillo,
    this.capa = CapaNota.nada,
    this.sombraTexto,
    this.disco = false,
    this.sinCaratula = false,
    this.girarFondo = false,
    this.sombra = true,
    this.latir = false,
    this.fuente,
  });

  /// La letra del texto de la nota (la serif de papel, mármol y tinta); null = la de la app.
  final String? fuente;

  final List<Color> fondo;
  final Color texto;

  /// La línea «♪ título».
  final Color sub;

  /// El «con @x».
  final Color etiqueta;
  final Color? borde;

  /// Resplandor alrededor (neón) o sombra de color.
  final Color? brillo;
  final CapaNota capa;
  final Color? sombraTexto;

  /// La carátula dentro de un vinilo pequeñito.
  final bool disco;
  final bool sinCaratula;

  /// El degradado se mece despacio de un lado a otro (fuego, holograma, degradado, oro).
  final bool girarFondo;
  final bool sombra;

  /// El resplandor late (neón).
  final bool latir;

  /// Nácar: tres tonos pálidos y cercanos (antes era un arcoíris de cinco).
  static const _nacar = [Color(0xFFF1E6FF), Color(0xFFDDEBFF), Color(0xFFE2F7EE), Color(0xFFF6E8F3)];

  static AspectoNota de(String estilo, {Color? tono}) {
    switch (estilo) {
      case 'degradado':
        return const AspectoNota(
          fondo: [Color(0xFFFF7A45), Color(0xFFFF4FA3), Color(0xFF7C5CFF)],
          texto: Colors.white,
          sub: Color(0xE6FFFFFF),
          etiqueta: Color(0xFFFFF1B8),
          brillo: Color(0xFFFF4FA3),
          sombraTexto: Color(0x55000000),
          girarFondo: true,
        );
      case 'neon':
        // un solo tubo de color (antes dos), un brillo que respira bajito y el texto blanco limpio
        final n = tono == null ? const Color(0xFF5CE8F2) : _vivo(tono);
        return AspectoNota(
          fondo: const [Color(0xFF0F0F17), Color(0xFF15141E)],
          texto: const Color(0xFFF4F6FA),
          sub: Color.lerp(n, Colors.white, 0.55)!,
          etiqueta: Color.lerp(n, Colors.white, 0.2)!,
          borde: n.withValues(alpha: 0.8),
          brillo: n,
          sombraTexto: n.withValues(alpha: 0.35),
          latir: true,
        );
      case 'cristal':
        return const AspectoNota(
          fondo: [Color(0x3DFFFFFF), Color(0x1AFFFFFF), Color(0x29FFFFFF)],
          texto: Colors.white,
          sub: Color(0xCCFFFFFF),
          etiqueta: Color(0xFFDDF2FF),
          borde: Color(0x4DFFFFFF),
          sombraTexto: Color(0x59000000),
          capa: CapaNota.destello,
        );
      case 'vinilo':
        return const AspectoNota(
          fondo: [Color(0xFF26262E), Color(0xFF111115)],
          texto: Colors.white,
          sub: Color(0xFFFFC56B),
          etiqueta: Color(0xFFFFC56B),
          borde: Color(0x1FFFFFFF),
          disco: true,
        );
      case 'pastel':
        return const AspectoNota(
          fondo: [Color(0xFFFFD6E8), Color(0xFFE3D9FF), Color(0xFFD4F5EC)],
          texto: Color(0xFF3A2E4F),
          sub: Color(0xB33A2E4F),
          etiqueta: Color(0xFFA23E80),
          brillo: Color(0xFFE3B5FF),
        );
      case 'noche':
        return const AspectoNota(
          fondo: [Color(0xFF0B1033), Color(0xFF1B2366), Color(0xFF2B1B5C)],
          texto: Colors.white,
          sub: Color(0xFFC9D4FF),
          etiqueta: Color(0xFFFFE08A),
          borde: Color(0x268FA2FF),
          brillo: Color(0xFF4B5CFF),
          capa: CapaNota.estrellas,
        );
      case 'fuego':
        return const AspectoNota(
          fondo: [Color(0xFFB3141F), Color(0xFFFF4A1C), Color(0xFFFF9A1F), Color(0xFFFFC23D)],
          texto: Colors.white,
          sub: Color(0xF2FFF3D6),
          etiqueta: Color(0xFFFFF3B0),
          brillo: Color(0xFFFF5A1F),
          sombraTexto: Color(0x99580A00),
          capa: CapaNota.brasas,
          girarFondo: true,
        );
      case 'holograma':
        return const AspectoNota(
          fondo: _nacar,
          texto: Color(0xFF1B1530),
          sub: Color(0xB31B1530),
          etiqueta: Color(0xFF5B2BB5),
          borde: Color(0x80FFFFFF),
          brillo: Color(0xFFB9A6E6),
          capa: CapaNota.destello,
          girarFondo: true,
        );
      case 'minimal':
        final a = tono ?? C.acento;
        final h = HSVColor.fromColor(a);
        final legible = h.withSaturation(math.max(h.saturation, 0.55)).withValue(math.min(h.value, 0.6)).toColor();
        return AspectoNota(
          fondo: const [Color(0xFFF7F7F5), Color(0xFFF7F7F5)],
          texto: _tinta,
          sub: _tinta.withValues(alpha: 0.55),
          etiqueta: legible,
          borde: _tinta.withValues(alpha: 0.12),
          brillo: legible,
          sinCaratula: true,
          sombra: false,
        );
      // ---- exclusivos de donadores (supabase/disenos_donador.sql)
      case 'aurora_boreal':
        return const AspectoNota(
          fondo: [Color(0xFF03101F), Color(0xFF0A2A3A), Color(0xFF0B1530)],
          texto: Colors.white,
          sub: Color(0xFFB8FFE6),
          etiqueta: Color(0xFF7DFFC8),
          borde: Color(0x663DFFB0),
          brillo: Color(0xFF3DFFB0),
          sombraTexto: Color(0x99000000),
          capa: CapaNota.aurora,
        );
      case 'cosmos':
        return const AspectoNota(
          fondo: [Color(0xFF0A0320), Color(0xFF2A0B4F), Color(0xFF0A0320)],
          texto: Colors.white,
          sub: Color(0xFFE3C8FF),
          etiqueta: Color(0xFFFFD1F5),
          borde: Color(0x66C77DFF),
          brillo: Color(0xFF9D4EDD),
          sombraTexto: Color(0x99000000),
          capa: CapaNota.galaxia,
        );
      case 'oro':
        return const AspectoNota(
          fondo: [Color(0xFF2B1A04), Color(0xFF6B450A), Color(0xFF2B1A04)],
          texto: Color(0xFFFFF1C9),
          sub: Color(0xFFF2CD6B),
          etiqueta: Color(0xFFFFD76A),
          borde: Color(0xFFFFCF5A),
          brillo: Color(0xFFFFB800),
          sombraTexto: Color(0xAA1A0F00),
          capa: CapaNota.chispas,
          girarFondo: true,
        );
      case 'prisma':
        return const AspectoNota(
          fondo: [Color(0xFF0E1226), Color(0xFF181634), Color(0xFF0E1226)],
          texto: Colors.white,
          sub: Color(0xFFD2E6F5),
          etiqueta: Color(0xFFF3DDF0),
          borde: Color(0x47FFFFFF),
          brillo: Color(0xFF8FB8E8),
          sombraTexto: Color(0x66000000),
          capa: CapaNota.prisma,
        );
      // ---- exclusivos sobrios (supabase/disenos_donador_notas.sql): color entero, sin brillos
      case 'duotono':
        // dos tonos hondos del color del perfil, en un degradado plano
        final h = HSLColor.fromColor(tono ?? C.acento);
        final s = h.saturation.clamp(0.35, 0.8);
        return AspectoNota(
          fondo: [
            _hondo(h.withSaturation(s).withLightness(0.3).toColor(), 0.06),
            _hondo(h.withHue((h.hue + 32) % 360).withSaturation(s).withLightness(0.44).toColor(), 0.15),
          ],
          texto: Colors.white,
          sub: Colors.white.withValues(alpha: 0.74),
          etiqueta: h.withSaturation(math.min(1, s + 0.15)).withLightness(0.84).toColor(),
          borde: Colors.white.withValues(alpha: 0.08),
        );
      case 'papel':
        return const AspectoNota(
          fondo: [Color(0xFFF5F3EE), Color(0xFFEBE7DF)],
          texto: Color(0xFF221F1B),
          sub: Color(0xA6221F1B),
          etiqueta: Color(0xFF9C3A2C),
          borde: Color(0x1A221F1B),
          capa: CapaNota.grano,
          fuente: 'DMSerifDisplay',
        );
      case 'atardecer':
        return const AspectoNota(
          fondo: [Color(0xFF3F2A63), Color(0xFF8E3F60), Color(0xFFB5573F)],
          texto: Colors.white,
          sub: Color(0xD9FFFFFF),
          etiqueta: Color(0xFFFFD9B8),
          sombraTexto: Color(0x33000000),
        );
      case 'marmol':
        return const AspectoNota(
          fondo: [Color(0xFFF3F3F1), Color(0xFFE3E3E0)],
          texto: Color(0xFF1D1E21),
          sub: Color(0x991D1E21),
          etiqueta: Color(0xFF85642A),
          borde: Color(0x1F1D1E21),
          capa: CapaNota.vetas,
          fuente: 'DMSerifDisplay',
        );
      case 'seda':
        return const AspectoNota(
          fondo: [Color(0xFF3A1020), Color(0xFF5A1A2E), Color(0xFF3A1020)],
          texto: Color(0xFFF7EADF),
          sub: Color(0xC2F7EADF),
          etiqueta: Color(0xFFE8C28E),
          borde: Color(0x1AF7EADF),
          capa: CapaNota.satin,
        );
      case 'tinta':
        return const AspectoNota(
          fondo: [Color(0xFF0D121C), Color(0xFF121A28)],
          texto: Color(0xFFEDEFF5),
          sub: Color(0xB3C9D2E6),
          etiqueta: Color(0xFFA9BAF5),
          borde: Color(0x14EDEFF5),
          capa: CapaNota.tinta,
          fuente: 'DMSerifDisplay',
        );
      default:
        return const AspectoNota(
          fondo: [Color(0xF2FFFFFF), Color(0xF2FFFFFF)],
          texto: _tinta,
          sub: Color(0x99111318),
          etiqueta: Color(0xFF6B4FD8),
        );
    }
  }
}

Color _vivo(Color c) {
  final h = HSVColor.fromColor(c);
  return h.withSaturation(math.max(h.saturation, 0.7)).withValue(1).toColor();
}

/// Oscurece [c] hasta que su luminancia no pase de [maximo] (que el blanco se lea encima: un amarillo
/// o un verde claro del perfil quedan en su versión honda).
Color _hondo(Color c, double maximo) {
  var h = HSLColor.fromColor(c);
  while (h.toColor().computeLuminance() > maximo && h.lightness > 0.08) {
    h = h.withLightness(h.lightness - 0.02);
  }
  return h.toColor();
}

/// El fondo de un diseño (en la burbuja y en el escenario de la nota en grande). [t] en segundos.
class FondoNota extends StatelessWidget {
  const FondoNota({super.key, required this.aspecto, required this.t, required this.radio, required this.k, this.child, this.latido = 0});
  final AspectoNota aspecto;
  final double t;
  final double radio;
  final double k;
  final Widget? child;

  /// 0..1: cuánto brilla el neón en este momento.
  final double latido;

  @override
  Widget build(BuildContext context) {
    final a = aspecto;
    // se mece ±25° en 4 s (antes daba la vuelta entera: mareaba)
    final giro = a.girarFondo ? math.sin(t * 2 * math.pi / 4) * 0.44 : 0.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radio),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: a.fondo,
          transform: giro == 0 ? null : GradientRotation(giro),
        ),
        border: a.borde == null ? null : Border.all(color: a.borde!, width: math.max(1, 1.2 * k)),
        boxShadow: !a.sombra
            ? null
            : [
                if (a.brillo != null)
                  BoxShadow(
                    color: a.brillo!.withValues(alpha: a.latir ? 0.2 + 0.14 * latido : 0.3),
                    blurRadius: 14 * k,
                  ),
                BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 6 * k, offset: Offset(0, 2 * k)),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radio),
        child: CustomPaint(
          painter: a.capa == CapaNota.nada ? null : _PintorCapaNota(a.capa, t, k),
          child: child,
        ),
      ),
    );
  }
}

/// Estrellas que titilan, brasas que suben o un destello que cruza. Cada ciclo dura 4 s exactos.
class _PintorCapaNota extends CustomPainter {
  const _PintorCapaNota(this.capa, this.t, this.k);
  final CapaNota capa;
  final double t;
  final double k;

  static const _w = 2 * math.pi / 4;

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random(9);
    final area = s.width * s.height;
    switch (capa) {
      case CapaNota.estrellas:
        final n = (area / (520 * k * k)).clamp(6, 46).toInt();
        final p = Paint();
        for (var i = 0; i < n; i++) {
          final o = Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height);
          final r = (0.5 + azar.nextDouble() * 1.1) * k;
          final brillo = 0.25 + 0.75 * (0.5 + 0.5 * math.sin(t * _w * (1 + i % 3) + i * 1.9));
          p.color = Colors.white.withValues(alpha: brillo);
          canvas.drawCircle(o, r, p);
          if (i % 7 == 0) {
            p.strokeWidth = 0.6 * k;
            canvas.drawLine(o - Offset(r * 3, 0), o + Offset(r * 3, 0), p);
            canvas.drawLine(o - Offset(0, r * 3), o + Offset(0, r * 3), p);
          }
        }
      case CapaNota.brasas:
        final n = (area / (700 * k * k)).clamp(5, 34).toInt();
        final p = Paint();
        for (var i = 0; i < n; i++) {
          final x0 = azar.nextDouble() * s.width;
          final vel = 0.25 * (1 + azar.nextInt(3)); // vueltas cada 4 s: 1, 2 o 3
          final fase = (t * vel + azar.nextDouble()) % 1;
          final y = s.height * (1.05 - fase * 1.15);
          final x = x0 + math.sin(fase * 6 + i) * 4 * k;
          final r = (0.8 + 1.4 * azar.nextDouble()) * k * (1 - fase * 0.6);
          p.color = Color.lerp(const Color(0xFFFFF1B8), const Color(0xFFFF7A1A), fase)!.withValues(alpha: (1 - fase) * 0.9);
          canvas.drawCircle(Offset(x, y), r, p);
        }
        // calor abajo
        final abajo = Rect.fromLTWH(0, s.height * 0.55, s.width, s.height * 0.45);
        canvas.drawRect(
            abajo,
            Paint()
              ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
                Colors.transparent,
                const Color(0xFFFFD25A).withValues(alpha: 0.18 + 0.1 * math.sin(t * _w * 2)),
              ]).createShader(abajo));
      case CapaNota.destello:
        final f = (t / 4) * 2.4 - 0.7;
        final rect = Offset.zero & s;
        canvas.drawRect(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Colors.transparent, Colors.white.withValues(alpha: 0.22), Colors.transparent],
                stops: [(f - 0.14).clamp(0.0, 1.0), f.clamp(0.0, 1.0), (f + 0.14).clamp(0.0, 1.0)],
              ).createShader(rect));
      case CapaNota.aurora:
        // dos cortinas que ondulan sumando luz
        for (var b = 0; b < 2; b++) {
          final c = b == 0 ? const Color(0xFF3DFFB0) : const Color(0xFFA56BFF);
          final camino = Path()..moveTo(0, s.height);
          for (var i = 0; i <= 12; i++) {
            final x = s.width * i / 12;
            final y = s.height * (0.35 + b * 0.15) + math.sin(i * 0.7 + t * _w + b * 2) * s.height * 0.16;
            camino.lineTo(x, y);
          }
          camino
            ..lineTo(s.width, s.height)
            ..close();
          canvas.drawPath(
              camino,
              Paint()
                ..blendMode = BlendMode.plus
                ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    colors: [c.withValues(alpha: 0.38), c.withValues(alpha: 0)]).createShader(Offset.zero & s));
        }
      case CapaNota.galaxia:
        final o = s.center(Offset.zero);
        final p = Paint()..blendMode = BlendMode.plus;
        final n = (s.width * s.height / (300 * k * k)).clamp(10, 60).toInt();
        for (var i = 0; i < n; i++) {
          final d = 0.15 + azar.nextDouble() * 0.85;
          final a = (i % 2) * math.pi + d * 4 + t * _w * 0.25 * (1.3 - d);
          final pos = o + Offset(math.cos(a) * d * s.width * 0.55, math.sin(a) * d * s.height * 0.6);
          p.color = Color.lerp(const Color(0xFFFF7AD9), const Color(0xFF7DF3FF), d)!
              .withValues(alpha: 0.3 + 0.5 * (0.5 + 0.5 * math.sin(t * _w * 2 + i)));
          canvas.drawCircle(pos, (0.5 + (1 - d) * 1.2) * k, p);
        }
      case CapaNota.chispas:
        final p = Paint()..blendMode = BlendMode.plus;
        for (var i = 0; i < 7; i++) {
          final o = Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height);
          final vida = math.max(0.0, math.sin((t / 4 + i / 7) * 2 * math.pi));
          if (vida < 0.05) continue;
          final r = (2 + azar.nextDouble() * 3) * k * vida;
          p.color = const Color(0xFFFFF1C2).withValues(alpha: 0.9 * vida);
          canvas.drawPath(
              Path()
                ..moveTo(o.dx, o.dy - r)
                ..quadraticBezierTo(o.dx, o.dy, o.dx + r, o.dy)
                ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy + r)
                ..quadraticBezierTo(o.dx, o.dy, o.dx - r, o.dy)
                ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy - r),
              p);
        }
        // el brillo del metal que cruza
        final f = (t / 4) * 2.4 - 0.7;
        final rect = Offset.zero & s;
        canvas.drawRect(
            rect,
            Paint()
              ..blendMode = BlendMode.plus
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Colors.transparent, const Color(0xFFFFE08A).withValues(alpha: 0.35), Colors.transparent],
                stops: [(f - 0.12).clamp(0.0, 1.0), f.clamp(0.0, 1.0), (f + 0.12).clamp(0.0, 1.0)],
              ).createShader(rect));
      case CapaNota.prisma:
        final rect = Offset.zero & s;
        canvas.drawRect(
            rect,
            Paint()
              ..blendMode = BlendMode.plus
              // el espectro dos veces: media vuelta cada 4 s cierra el ciclo sin salto
              ..shader = SweepGradient(
                center: Alignment.center,
                transform: GradientRotation(t * _w * 0.5),
                colors: const [
                  Color(0x1AE88FB0), Color(0x1A9FD8C8), Color(0x1A8FB8E8), Color(0x1AB79BE8),
                  Color(0x1AE88FB0), Color(0x1A9FD8C8), Color(0x1A8FB8E8), Color(0x1AB79BE8), Color(0x1AE88FB0),
                ],
              ).createShader(rect));
        final f = (t / 4) * 2.4 - 0.7;
        canvas.drawRect(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Colors.transparent, Colors.white.withValues(alpha: 0.14), Colors.transparent],
                stops: [(f - 0.12).clamp(0.0, 1.0), f.clamp(0.0, 1.0), (f + 0.12).clamp(0.0, 1.0)],
              ).createShader(rect));
      case CapaNota.grano:
        // las fibras del papel: puntitos quietos, casi invisibles (un solo trazo para todos)
        final n = (area / (14 * k * k)).clamp(60, 1400).toInt();
        final oscuros = <Offset>[], claros = <Offset>[];
        for (var i = 0; i < n; i++) {
          (i % 3 == 0 ? claros : oscuros).add(Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height));
        }
        final p = Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 0.9 * k;
        canvas.drawPoints(ui.PointMode.points, oscuros, p..color = const Color(0x14221F1B));
        canvas.drawPoints(ui.PointMode.points, claros, p..color = const Color(0x66FFFFFF));
        // un poco de luz arriba a la izquierda, como papel bajo una lámpara
        canvas.drawRect(
            Offset.zero & s,
            Paint()
              ..shader = RadialGradient(center: const Alignment(-0.8, -1), radius: 1.2,
                  colors: [Colors.white.withValues(alpha: 0.35), Colors.transparent]).createShader(Offset.zero & s));
      case CapaNota.vetas:
        // dos vetas grises que bajan en diagonal por la piedra, cada una con su sombra suave
        final onda = s.shortestSide * 0.07;
        for (var v = 0; v < 2; v++) {
          final y0 = s.height * (v == 0 ? -0.1 : 0.45) + azar.nextDouble() * s.height * 0.1;
          final caida = s.width * 0.32;
          final camino = Path()..moveTo(-4, y0);
          var x = -4.0;
          while (x < s.width + 4) {
            final paso = s.width * (0.22 + azar.nextDouble() * 0.16);
            final ny = y0 + (x + paso) / s.width * caida + (azar.nextDouble() - 0.5) * onda;
            final y = y0 + x / s.width * caida;
            camino.cubicTo(x + paso * 0.35, y + (azar.nextDouble() - 0.5) * onda, x + paso * 0.65,
                ny + (azar.nextDouble() - 0.5) * onda, x + paso, ny);
            x += paso;
          }
          final ancho = (v == 0 ? 1.0 : 0.6) * k;
          canvas.drawPath(
              camino,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = ancho * 4
                ..color = const Color(0x0F30343A)
                ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2.5 * k));
          canvas.drawPath(
              camino,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = ancho
                ..color = Color(v == 0 ? 0x2830343A : 0x1C30343A));
        }
      case CapaNota.satin:
        // la luz que resbala por la seda, de un lado a otro (vaivén de 4 s: sin saltos)
        final f = 0.5 + 0.32 * math.sin(t * _w);
        final rect = Offset.zero & s;
        canvas.drawRect(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.transparent,
                  const Color(0xFFFFE6EC).withValues(alpha: 0.13),
                  Colors.transparent,
                  const Color(0xFFFFE6EC).withValues(alpha: 0.05),
                  Colors.transparent,
                ],
                stops: [
                  (f - 0.26).clamp(0.0, 1.0), f.clamp(0.0, 1.0), (f + 0.2).clamp(0.0, 1.0),
                  (f + 0.32).clamp(0.0, 1.0), (f + 0.46).clamp(0.0, 1.0),
                ],
              ).createShader(rect));
      case CapaNota.tinta:
        // dos manchas de tinta que respiran despacio
        final m = math.max(s.width, s.height);
        for (final (c, centro, fase, alfa) in const [
          (Color(0xFF3346A8), Offset(0.22, 0.25), 0.0, 0.42),
          (Color(0xFF1E6B78), Offset(0.88, 0.95), 2.1, 0.3),
        ]) {
          final o = Offset(centro.dx * s.width, centro.dy * s.height);
          final r = m * (0.5 + 0.05 * math.sin(t * _w + fase));
          canvas.drawCircle(
              o,
              r,
              Paint()
                ..shader = RadialGradient(colors: [c.withValues(alpha: alfa), c.withValues(alpha: 0)])
                    .createShader(Rect.fromCircle(center: o, radius: r)));
        }
      case CapaNota.nada:
        break;
    }
  }

  @override
  bool shouldRepaint(_PintorCapaNota old) => old.t != t || old.capa != capa || old.k != k;
}

/// La carátula pequeñita que gira: en un aro del color, o dentro de un vinilo.
class _DiscoNota extends StatelessWidget {
  const _DiscoNota({required this.url, required this.lado, required this.giro, required this.aspecto});
  final String url;
  final double lado;
  final double giro;
  final AspectoNota aspecto;

  @override
  Widget build(BuildContext context) {
    final a = aspecto;
    final Widget disco = a.disco
        ? SizedBox(
            width: lado * 1.3,
            height: lado * 1.3,
            child: Stack(alignment: Alignment.center, children: [
              const Positioned.fill(child: CustomPaint(painter: _PintorMiniVinilo())),
              Portada(url: url, lado: lado * 0.62, circulo: true),
              Container(width: lado * 0.1, height: lado * 0.1, decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF0B0B0D))),
            ]),
          )
        : Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: (a.borde ?? a.etiqueta).withValues(alpha: 0.9), width: 1.5),
            ),
            child: Portada(url: url, lado: lado, circulo: true),
          );
    return Transform.rotate(angle: giro * 2 * math.pi, child: RepaintBoundary(child: disco));
  }
}

class _PintorMiniVinilo extends CustomPainter {
  const _PintorMiniVinilo();

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    final r = s.shortestSide / 2;
    canvas.drawCircle(o, r, Paint()..color = const Color(0xFF060607));
    final surco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.4, r * 0.03)
      ..color = Colors.white.withValues(alpha: 0.12);
    for (final f in [0.92, 0.8, 0.68]) {
      canvas.drawCircle(o, r * f, surco);
    }
    // un brillo que cruza los surcos
    canvas.drawArc(Rect.fromCircle(center: o, radius: r * 0.86), -2.4, 0.7, false, surco
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = r * 0.06);
  }

  @override
  bool shouldRepaint(_PintorMiniVinilo old) => false;
}

/// El cuerpo de una burbuja con diseño (todos menos «clasica»), con su colita. [t] en segundos y
/// [giro] en vueltas.
class BurbujaNotaDisenada extends StatelessWidget {
  const BurbujaNotaDisenada({
    super.key,
    required this.nota,
    required this.ancho,
    required this.t,
    required this.giro,
    this.tono,
    this.alEtiqueta,
    this.lineas = 2,
    this.usuario = '',
  });

  final NotaMusical nota;

  /// El autor, cuando la nota no lo trae (la del perfil que se mira): para la fuente de donador.
  final String usuario;
  final double ancho;
  final double t;
  final double giro;
  final Color? tono;
  final ValueChanged<String>? alEtiqueta;
  final int lineas;

  @override
  Widget build(BuildContext context) {
    final n = nota;
    final k = ancho / 150;
    final a = AspectoNota.de(n.estilo, tono: tono);
    final sombra = a.sombraTexto == null ? null : [Shadow(color: a.sombraTexto!, blurRadius: (a.latir ? 6 : 3) * k)];
    final latido = 0.5 + 0.5 * math.sin(t * 2 * math.pi / 2);
    final textos = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      TextoNotaDonador(n.texto.isNotEmpty ? n.texto : n.cancion.titulo,
          nota: n,
          usuario: usuario,
          maxLines: lineas,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontFamily: a.fuente,
              fontSize: (a.fuente == null ? 12 : 13.5) * k,
              fontWeight: a.fuente != null ? FontWeight.w400 : (a.sinCaratula ? FontWeight.w600 : FontWeight.w800),
              height: a.fuente == null ? 1.15 : 1.1,
              color: a.texto,
              letterSpacing: a.sinCaratula ? -0.1 : 0,
              shadows: sombra)),
      Text('♪ ${n.cancion.titulo}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10 * k, fontWeight: FontWeight.w700, color: a.sub, shadows: a.latir ? null : sombra)),
      if (n.etiquetas.isNotEmpty)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: alEtiqueta == null ? null : () => alEtiqueta!(n.etiquetas.first.usuario),
          child: Text('con @${n.etiquetas.first.usuario}${n.etiquetas.length > 1 ? ' +${n.etiquetas.length - 1}' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10 * k, fontWeight: FontWeight.w900, color: a.etiqueta, shadows: sombra)),
        ),
    ]);
    final cuerpo = Row(mainAxisSize: MainAxisSize.min, children: [
      if (a.sinCaratula)
        Container(
          width: 6 * k,
          height: 6 * k,
          margin: EdgeInsets.only(right: 7 * k, left: 1 * k),
          decoration: BoxDecoration(shape: BoxShape.circle, color: a.etiqueta),
        )
      else ...[
        _DiscoNota(url: n.cancion.miniatura, lado: 24 * k, giro: giro, aspecto: a),
        SizedBox(width: 6 * k),
      ],
      Flexible(child: textos),
    ]);
    final colorCola = a.fondo.length > 1 ? a.fondo[a.fondo.length ~/ 2] : a.fondo.first;
    Widget punto(double lado) => Container(
          width: lado,
          height: lado,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colorCola,
            border: a.borde == null ? null : Border.all(color: a.borde!, width: 1),
            boxShadow: a.brillo == null || !a.sombra ? null : [BoxShadow(color: a.brillo!.withValues(alpha: 0.4), blurRadius: 6 * k)],
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ConstrainedBox(
        constraints: BoxConstraints(maxWidth: ancho),
        child: FondoNota(
          aspecto: a,
          t: t,
          radio: (a.sinCaratula ? 12 : 18) * k,
          k: k,
          latido: latido,
          child: Padding(padding: EdgeInsets.symmetric(horizontal: 10 * k, vertical: 7 * k), child: cuerpo),
        ),
      ),
      Padding(
        padding: EdgeInsets.only(right: ancho * 0.28),
        child: Column(children: [
          SizedBox(height: 2 * k),
          punto(9 * k),
          if (!a.sinCaratula) ...[
            SizedBox(height: 2 * k),
            Padding(padding: EdgeInsets.only(left: 8 * k), child: punto(5 * k)),
          ],
        ]),
      ),
    ]);
  }
}

/// El fondo de la nota en grande: el mismo diseño de la burbuja, como escenario del disco.
class EscenarioNota extends StatelessWidget {
  const EscenarioNota({super.key, required this.estilo, required this.t, required this.child, this.tono, this.alto = 300});
  final String estilo;
  final double t;
  final Widget child;
  final Color? tono;
  final double alto;

  @override
  Widget build(BuildContext context) {
    final a = AspectoNota.de(estilo, tono: tono);
    return SizedBox(
      height: alto,
      width: double.infinity,
      child: FondoNota(
        aspecto: a,
        t: t,
        radio: 28,
        k: 2,
        latido: 0.5 + 0.5 * math.sin(t * 2 * math.pi / 2),
        child: Center(child: child),
      ),
    );
  }
}

/// El selector de diseños del editor de la nota: la nota de verdad en pequeño con cada diseño.
/// Solo la elegida se mueve (las demás quedan quietas: nada que repintar mientras se elige). Debajo, la
/// fila de los exclusivos de donadores: con corona si [desbloqueado]; si no, con candado (se pueden
/// probar en la vista previa, pero no publicar).
class SelectorDisenoNota extends StatelessWidget {
  const SelectorDisenoNota(
      {super.key, required this.nota, required this.elegido, required this.alElegir, required this.burbuja, this.desbloqueado = false});

  /// La nota como quedaría (sin canción: una de muestra).
  final NotaMusical? nota;
  final String elegido;
  final ValueChanged<String> alElegir;

  /// Cómo se dibuja cada miniatura (BurbujaNota, que vive en perfil_social_ui.dart).
  final Widget Function(NotaMusical nota, bool animar) burbuja;

  /// ¿Puede usar los exclusivos? (beneficios de donador)
  final bool desbloqueado;

  static const _muestra = NotaMusical(id: 1, cancion: CancionFav(videoId: 'x', titulo: 'Tu canción', artista: ''), texto: 'Así suena hoy');
  static const _oro = Color(0xFFFFCF5A);

  Widget _fila(NotaMusical base, List<DisenoDef> disenos, {required bool exclusivos}) => SizedBox(
        height: 112,
        child: ListView.builder(
          key: exclusivos ? const ValueKey('selector_notas_exclusivas') : null,
          scrollDirection: Axis.horizontal,
          itemCount: disenos.length,
          itemExtent: 118,
          itemBuilder: (_, i) {
            final d = disenos[i];
            final si = d.clave == elegido;
            final n = NotaMusical(
                id: base.id, cancion: base.cancion, texto: base.texto, etiquetas: base.etiquetas, vence: base.vence, estilo: d.clave);
            final marca = exclusivos ? _oro : C.acento;
            return Semantics(
              button: true,
              selected: si,
              label: exclusivos
                  ? 'Diseño ${d.nombre}, exclusivo de donadores${desbloqueado ? '' : ', con candado'}'
                  : 'Diseño ${d.nombre}',
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => alElegir(d.clave),
                child: AnimatedContainer(
                  duration: Mov.rapido,
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
                  decoration: BoxDecoration(
                    color: si ? marca.withValues(alpha: 0.12) : C.superficie,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: si ? marca : (exclusivos ? _oro.withValues(alpha: 0.35) : C.borde), width: si ? 2 : 1),
                  ),
                  child: Stack(children: [
                    Column(children: [
                      Expanded(
                        child: IgnorePointer(
                          child: RepaintBoundary(
                            child: FittedBox(fit: BoxFit.scaleDown, child: burbuja(n, si)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(d.nombre,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: si ? FontWeight.w900 : FontWeight.w600, color: si ? C.texto : C.texto2)),
                    ]),
                    if (exclusivos)
                      Positioned(
                        right: 2,
                        top: -4,
                        child: Icon(desbloqueado ? Icons.workspace_premium_rounded : Icons.lock_rounded,
                            size: 14, color: desbloqueado ? _oro : C.texto3),
                      ),
                  ]),
                ),
              ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final base = nota ?? _muestra;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      _fila(base, DisenosNota.todos, exclusivos: false),
      const SizedBox(height: 10),
      Row(children: [
        const Icon(Icons.workspace_premium_rounded, size: 16, color: _oro),
        const SizedBox(width: 6),
        const Flexible(
          child: Text('Exclusivos de donadores',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
        ),
        if (!desbloqueado) ...[
          const SizedBox(width: 6),
          const Icon(Icons.lock_rounded, size: 13, color: C.texto3),
        ],
      ]),
      const SizedBox(height: 6),
      _fila(base, DisenosNota.exclusivos, exclusivos: true),
    ]);
  }
}
