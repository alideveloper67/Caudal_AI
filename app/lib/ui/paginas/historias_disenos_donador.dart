part of 'historias_ui.dart';

// ============================================================ los diseños exclusivos de donadores
//
// Doce diseños solo para donadores (supabase/disenos_donador.sql y disenos_donador_2.sql). Tienen colores
// propios (no salen de la carátula): son escenas sobrias, con una sola idea cada una y movimiento lento
// o ninguno. Encima de cada escena va la misma retícula moderna que los demás diseños (_Reticula en
// historias_disenos.dart): una sola familia, carátula de esquinas 22 con sombra amplia, la tarjeta
// translúcida del texto, grano finísimo, velo oscuro abajo y la marca discreta.
//
//   Aurora boreal, Galaxia, Fuego líquido, Disco de oro, Lluvia de neón, Cristal prisma (los primeros)
//   Duotono, Papel, Mármol, Grano de película, Seda, Crepúsculo (los segundos, más quietos)
//
// Rendimiento (gama baja): un solo pintor por capa que se mueve, con pocas piezas y sin desenfoques en
// vivo. Lo quieto (fondos, texturas, la carátula, los títulos) va en su RepaintBoundary con pintores que
// no piden repintarse. Sin animaciones, en las miniaturas o con el ahorro de batería todo queda quieto.

const _tintaPapel = Color(0xFF1D1B18);

/// Los colores de cada diseño exclusivo (el acento tiñe el creador, el botón y las sombras).
ColoresHistoria _coloresExclusivo(String estilo) => switch (estilo) {
      'aurora_boreal' => const ColoresHistoria([Color(0xFF040A17), Color(0xFF0A1A30), Color(0xFF05201A)], Color(0xFF6FE8B8)),
      'cosmos' => const ColoresHistoria([Color(0xFF07041A), Color(0xFF170C33), Color(0xFF07041A)], Color(0xFFC3A6FF)),
      'fuego_liquido' => const ColoresHistoria([Color(0xFF1A0705), Color(0xFF3A0F08), Color(0xFF1A0705)], Color(0xFFFF9A4D)),
      'disco_oro' => const ColoresHistoria([Color(0xFF15110B), Color(0xFF1F180E), Color(0xFF0D0A06)], Color(0xFFD4AF6A)),
      'lluvia_neon' => const ColoresHistoria([Color(0xFF0A0E20), Color(0xFF16133A), Color(0xFF0A0C18)], Color(0xFFFF7EB6)),
      'duotono' => const ColoresHistoria([Color(0xFF1C2A66), Color(0xFF1C2A66)], Color(0xFFFF8F70)),
      'papel' => const ColoresHistoria([Color(0xFFF2F1ED), Color(0xFFF2F1ED)], Color(0xFFB3261E)),
      'marmol' => const ColoresHistoria([Color(0xFF111113), Color(0xFF1B1B1E), Color(0xFF0E0E10)], Color(0xFFC9A55C)),
      'grano' => const ColoresHistoria([Color(0xFF5E4C3C), Color(0xFF3D3125), Color(0xFF1A1511)], Color(0xFFE8B866)),
      'seda' => const ColoresHistoria([Color(0xFF1D0F25), Color(0xFF341634), Color(0xFF170B1C)], Color(0xFFE7A1B0)),
      'crepusculo' => const ColoresHistoria([Color(0xFF2B2350), Color(0xFFB8657A), Color(0xFFEFA683)], Color(0xFFFFC9A3)),
      _ => const ColoresHistoria([Color(0xFF0F1117), Color(0xFF1A1D28), Color(0xFF0F1117)], Color(0xFFB8C7FF)),
    };

/// Dibuja uno de los diseños exclusivos.
class _DisenoExclusivo extends StatelessWidget {
  const _DisenoExclusivo(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final hijo = switch (l.h.estilo) {
      'aurora_boreal' => _Escena(l, vivo: _PintorAurora.new, pieza: _PiezaCuadrada(l)),
      'cosmos' => _Escena(l, vivo: _PintorGalaxia.new, pieza: _PiezaPlaneta(l)),
      'fuego_liquido' => _Escena(l, vivo: _PintorLava.new, pieza: _PiezaCuadrada(l)),
      'disco_oro' => _Escena(l, pieza: _PiezaDiscoOro(l)),
      'lluvia_neon' => _Escena(l, vivo: _PintorLluvia.new, pieza: _PiezaCuadrada(l)),
      'duotono' => _Escena(l, pieza: _PiezaDuotono(l)),
      'papel' => _Escena(l, pieza: _PiezaCuadrada(l, alfaSombra: 0.16), claro: true),
      'marmol' => _Escena(l, pieza: _PiezaCuadrada(l)),
      'grano' => _Escena(l,
          vivo: (t, a, k, an) => _PintorGrano((t * 12).floorToDouble() / 12, a, k, an),
          pieza: _PiezaCuadrada(l, calida: true),
          encima: true),
      'seda' => _Escena(l, vivo: _PintorSeda.new, pieza: _PiezaCuadrada(l)),
      'crepusculo' => _Escena(l, vivo: _PintorCrepusculo.new, pieza: _PiezaCuadrada(l)),
      _ => _Escena(l, vivo: _PintorLuzPrisma.new, pieza: _PiezaPrisma(l)),
    };
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: ClipRect(child: hijo));
  }
}

typedef _Fabrica = CustomPainter Function(double t, Color acento, double k, bool animar);

/// La escena común: el fondo de la escena + lo quieto + lo que se mueve + el grano y el velo, y encima
/// la misma retícula moderna que los demás diseños (tarjeta del texto, la pieza, los títulos, la letra
/// y la marca).
class _Escena extends StatelessWidget {
  const _Escena(this.l, {required this.pieza, this.vivo, this.claro = false, this.encima = false});
  final _Lienzo l;
  final Widget pieza;
  final _Fabrica? vivo;

  /// Fondo claro: textos en tinta.
  final bool claro;

  /// Lo que se mueve va por encima de la carátula (el grano de la película la cubre también).
  final bool encima;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    final tinta = claro ? _tintaPapel : Colors.white;
    final capaViva = vivo == null
        ? null
        : IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: vivo!(l.tm, c.acento, k, l.animar))));
    return Stack(fit: StackFit.expand, children: [
      _Fondo(c.fondo),
      // lo quieto de la escena (estrellas, vetas, papel…): se pinta una vez
      RepaintBoundary(child: CustomPaint(painter: _PintorQuieto(l.h.estilo, c.acento, k))),
      if (!encima) ?capaViva,
      // el grano finísimo y el velo de abajo (más suave sobre lo claro)
      _FondoModerno(l, colores: const [Colors.transparent, Colors.transparent], velo: claro ? 0.3 : 0.9, grano: !claro),
      _Reticula(
        l,
        tinta: tinta,
        etiqueta: DisenosHistoria.nombre(l.h.estilo),
        colorEtiqueta: claro ? c.acento : Color.lerp(c.acento, Colors.white, 0.25),
        acento: c.acento,
        pieza: pieza,
      ),
      if (encima) ?capaViva,
    ]);
  }
}

// ------------------------------------------------------------ las piezas del centro

/// La carátula cuadrada de la retícula común (esquinas de 22, sombra amplia, sin marco).
class _PiezaCuadrada extends StatelessWidget {
  const _PiezaCuadrada(this.l, {this.alfaSombra = 0.35, this.calida = false});
  final _Lienzo l;
  final double alfaSombra;

  /// La carátula en tonos cálidos y apagados, como una copia vieja de película.
  final bool calida;

  static const _matrizCalida = <double>[
    0.50, 0.38, 0.12, 0, 14,
    0.36, 0.46, 0.10, 0, 6,
    0.26, 0.34, 0.26, 0, -4,
    0, 0, 0, 1, 0,
  ];

  @override
  Widget build(BuildContext context) =>
      _cuadrado(maximo: l.ancho * 0.64, hijo: (lado) {
        final c = _Caratula(l, lado: lado, alfaSombra: alfaSombra);
        return calida ? ColorFiltered(colorFilter: const ColorFilter.matrix(_matrizCalida), child: c) : c;
      });
}

/// La carátula en dos tonos (las sombras en el azul del fondo, las luces en coral).
class _PiezaDuotono extends StatelessWidget {
  const _PiezaDuotono(this.l);
  final _Lienzo l;

  static List<double> _matriz(Color oscuro, Color claro) {
    // primero se pasa a grises (luminancia) y luego se reparte entre los dos colores
    List<double> fila(double o, double c) {
      final d = c - o;
      return [d * 0.2126, d * 0.7152, d * 0.0722, 0, o * 255];
    }

    return [
      ...fila(oscuro.r, claro.r),
      ...fila(oscuro.g, claro.g),
      ...fila(oscuro.b, claro.b),
      0, 0, 0, 1, 0,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final oscuro = Color.lerp(l.colores.fondo.first, Colors.black, 0.25)!;
    return _cuadrado(
      maximo: l.ancho * 0.6,
      hijo: (lado) => DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(22 * k), boxShadow: _sombraSuave(k)),
        child: RepaintBoundary(
          child: ColorFiltered(
            colorFilter: ColorFilter.matrix(_matriz(oscuro, l.colores.acento)),
            child: Portada(url: l.url, lado: lado, radio: 22 * k, icono: Icons.music_note_rounded),
          ),
        ),
      ),
    );
  }
}

/// La carátula como un planeta con su anillo (galaxia).
class _PiezaPlaneta extends StatelessWidget {
  const _PiezaPlaneta(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final a = l.colores.acento;
    return _cuadrado(
      maximo: l.ancho * 0.84,
      hijo: (lado) {
        final d = lado * 0.62;
        return Stack(alignment: Alignment.center, children: [
          // la parte de atrás del anillo
          RepaintBoundary(child: CustomPaint(size: Size(lado, lado), painter: _PintorAnillo(a, k, atras: true))),
          RepaintBoundary(child: Portada(url: l.url, lado: d, circulo: true)),
          // la sombra del planeta y la parte de delante del anillo
          IgnorePointer(
            child: Container(
              width: d,
              height: d,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: Alignment(-0.4, -0.45),
                  radius: 1.05,
                  colors: [Colors.transparent, Colors.transparent, Color(0x88000000)],
                  stops: [0, 0.55, 1],
                ),
              ),
            ),
          ),
          RepaintBoundary(child: CustomPaint(size: Size(lado, lado), painter: _PintorAnillo(a, k, atras: false))),
        ]);
      },
    );
  }
}

class _PintorAnillo extends CustomPainter {
  const _PintorAnillo(this.acento, this.k, {required this.atras});
  final Color acento;
  final double k;
  final bool atras;

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    canvas.save();
    canvas.translate(o.dx, o.dy);
    canvas.rotate(-0.32);
    final r = Rect.fromCenter(center: Offset.zero, width: s.width * 0.98, height: s.width * 0.26);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2 * k
      ..shader = LinearGradient(colors: [
        acento.withValues(alpha: 0.05),
        Color.lerp(acento, Colors.white, 0.4)!.withValues(alpha: 0.75),
        acento.withValues(alpha: 0.05),
      ]).createShader(r);
    // atrás: la mitad de arriba; delante: la de abajo (pasa por encima del planeta)
    canvas.drawArc(r, atras ? math.pi : 0, math.pi, false, p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorAnillo old) => old.acento != acento || old.k != k || old.atras != atras;
}

/// El disco: vinilo negro con su filo y la etiqueta en oro mate, girando despacio.
class _PiezaDiscoOro extends StatelessWidget {
  const _PiezaDiscoOro(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final oro = l.colores.acento;
    final giro = l.tm * 2 * math.pi / 8; // una vuelta cada 8 s
    return _cuadrado(
      maximo: l.ancho * 0.6,
      hijo: (lado) => Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 28 * k, offset: Offset(0, 14 * k)),
          ]),
        ),
        Transform.rotate(
          angle: giro,
          child: RepaintBoundary(
            child: Stack(fit: StackFit.expand, children: [
              CustomPaint(painter: _PintorDiscoOro(oro, k)),
              Center(child: Portada(url: l.url, lado: lado * 0.36, circulo: true, icono: Icons.album_rounded)),
              Center(
                child: Container(
                  width: lado * 0.03,
                  height: lado * 0.03,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF0D0A06)),
                ),
              ),
            ]),
          ),
        ),
        // el reflejo no gira con el disco
        const RepaintBoundary(child: CustomPaint(painter: _PintorReflejoDisco())),
      ]),
    );
  }
}

class _PintorDiscoOro extends CustomPainter {
  const _PintorDiscoOro(this.oro, this.k);
  final Color oro;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    final r = s.shortestSide / 2;
    canvas.drawCircle(o, r, Paint()
      ..shader = const RadialGradient(colors: [Color(0xFF1E1D1B), Color(0xFF0C0C0B)])
          .createShader(Rect.fromCircle(center: o, radius: r)));
    // los surcos, finos y casi invisibles
    final surco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.004)
      ..color = Colors.white.withValues(alpha: 0.05);
    for (var f = 0.94; f > 0.46; f -= 0.022) {
      canvas.drawCircle(o, r * f, surco);
    }
    // el filo y el aro de la etiqueta, en oro mate
    final filo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4 * k
      ..color = oro.withValues(alpha: 0.85);
    canvas.drawCircle(o, r - 0.7 * k, filo);
    canvas.drawCircle(o, r * 0.2, filo..strokeWidth = 1.2 * k);
  }

  @override
  bool shouldRepaint(_PintorDiscoOro old) => old.oro != oro || old.k != k;
}

class _PintorReflejoDisco extends CustomPainter {
  const _PintorReflejoDisco();

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    final r = s.shortestSide / 2;
    final rect = Rect.fromCircle(center: o, radius: r);
    canvas.save();
    canvas.clipPath(Path()..addOval(rect));
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.transparent, Colors.white.withValues(alpha: 0.07), Colors.transparent],
            stops: const [0.25, 0.42, 0.6],
          ).createShader(rect));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorReflejoDisco old) => false;
}

/// Cristal prisma: la carátula con un filo de espectro muy fino que gira despacio.
class _PiezaPrisma extends StatelessWidget {
  const _PiezaPrisma(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    return _cuadrado(
      maximo: l.ancho * 0.58,
      hijo: (lado) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(23.5 * k),
          gradient: SweepGradient(colors: _espectro, transform: GradientRotation(l.tm * 0.15)),
          boxShadow: _sombraSuave(k),
        ),
        child: Padding(
          padding: EdgeInsets.all(1.5 * k),
          child: RepaintBoundary(child: Portada(url: l.url, lado: lado - 3 * k, radio: 22 * k, icono: Icons.music_note_rounded)),
        ),
      ),
    );
  }
}

/// El espectro, en tonos suaves (nada de arcoíris saturado).
const _espectro = [
  Color(0xFFF4B6C8), Color(0xFFF6DDB0), Color(0xFFBFE8CF), Color(0xFFB4D8F2), Color(0xFFCDBDF3), Color(0xFFF4B6C8),
];

// ------------------------------------------------------------ lo quieto de cada escena

/// Estrellas, montañas, vetas, el papel: lo que no se mueve, pintado una sola vez.
class _PintorQuieto extends CustomPainter {
  const _PintorQuieto(this.estilo, this.acento, this.k);
  final String estilo;
  final Color acento;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random(estilo.codeUnits.fold<int>(7, (a, b) => (a * 31 + b) & 0xFFFF));
    switch (estilo) {
      case 'aurora_boreal' || 'cosmos':
        final p = Paint();
        final n = (s.width * s.height / (3200 * k * k)).clamp(24, 110).toInt();
        for (var i = 0; i < n; i++) {
          p.color = Colors.white.withValues(alpha: 0.15 + azar.nextDouble() * 0.45);
          canvas.drawCircle(Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height * (estilo == 'cosmos' ? 1 : 0.7)),
              (0.4 + azar.nextDouble() * 0.8) * k, p);
        }
        if (estilo == 'aurora_boreal') {
          // montañas al fondo
          final m = Path()..moveTo(0, s.height);
          var x = 0.0;
          m.lineTo(0, s.height * 0.8);
          while (x < s.width) {
            x += s.width * (0.08 + azar.nextDouble() * 0.1);
            m.lineTo(x, s.height * (0.72 + azar.nextDouble() * 0.1));
          }
          m
            ..lineTo(s.width, s.height)
            ..close();
          canvas.drawPath(m, Paint()..color = const Color(0xFF030710));
        } else {
          // el núcleo de la galaxia, muy tenue
          final o = Offset(s.width / 2, s.height * 0.33);
          final r = Rect.fromCircle(center: o, radius: s.width * 0.75);
          canvas.drawRect(Offset.zero & s, Paint()
            ..shader = RadialGradient(colors: [acento.withValues(alpha: 0.16), Colors.transparent]).createShader(r));
        }
      case 'fuego_liquido':
        final abajo = Rect.fromLTWH(0, s.height * 0.45, s.width, s.height * 0.55);
        canvas.drawRect(abajo, Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.transparent, Color(0x40FF6A1A)]).createShader(abajo));
      case 'disco_oro':
        // una luz cálida y baja detrás del disco
        final foco = Rect.fromCircle(center: Offset(s.width / 2, s.height * 0.32), radius: s.width * 0.75);
        canvas.drawRect(Offset.zero & s, Paint()
          ..shader = RadialGradient(colors: [acento.withValues(alpha: 0.12), Colors.transparent]).createShader(foco));
      case 'lluvia_neon':
        // la luz rosa en el horizonte
        final base = s.height * 0.9;
        final horizonte = Rect.fromCircle(center: Offset(s.width / 2, base), radius: s.width * 0.9);
        canvas.drawRect(Offset.zero & s, Paint()
          ..shader = RadialGradient(colors: [acento.withValues(alpha: 0.2), Colors.transparent]).createShader(horizonte));
        // el reflejo rosa en el suelo mojado
        final suelo = Rect.fromLTWH(0, s.height * 0.72, s.width, s.height * 0.28);
        canvas.drawRect(suelo, Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.transparent, acento.withValues(alpha: 0.28)]).createShader(suelo));
      case 'papel':
        // la fibra del papel: puntitos de tinta casi invisibles
        final p = Paint();
        final n = (s.width * s.height / (90 * k * k)).clamp(600, 4000).toInt();
        for (var i = 0; i < n; i++) {
          p.color = _tintaPapel.withValues(alpha: 0.025 + azar.nextDouble() * 0.035);
          canvas.drawCircle(Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height), (0.3 + azar.nextDouble() * 0.6) * k, p);
        }
      case 'marmol':
        _vetas(canvas, s, azar);
      case 'grano':
        // la viñeta del proyector
        final todo = Offset.zero & s;
        canvas.drawRect(todo, Paint()
          ..shader = RadialGradient(radius: 0.8, colors: [Colors.transparent, Colors.black.withValues(alpha: 0.7)], stops: const [0.45, 1])
              .createShader(todo));
      case 'duotono':
        // un velo muy suave del coral abajo
        final abajo = Rect.fromLTWH(0, s.height * 0.55, s.width, s.height * 0.45);
        canvas.drawRect(abajo, Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.transparent, acento.withValues(alpha: 0.12)]).createShader(abajo));
      default: // prisma, seda, crepúsculo: nada quieto
        break;
    }
  }

  /// Las vetas del mármol negro: grises finas y una de oro.
  void _vetas(Canvas canvas, Size s, math.Random azar) {
    Path veta(double y0, double y1) {
      final p = Path()..moveTo(-10, s.height * y0);
      const tramos = 5;
      for (var i = 1; i <= tramos; i++) {
        final f = i / tramos;
        final y = s.height * (y0 + (y1 - y0) * f) + (azar.nextDouble() - 0.5) * s.height * 0.06;
        final x = s.width * f + 10;
        final cx = s.width * (f - 0.1);
        final cy = y + (azar.nextDouble() - 0.5) * s.height * 0.08;
        p.quadraticBezierTo(cx, cy, x, y);
      }
      return p;
    }

    final gris = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 11; i++) {
      final y0 = azar.nextDouble() * 0.9;
      final camino = veta(y0, y0 + 0.15 + azar.nextDouble() * 0.35);
      gris
        ..strokeWidth = (0.7 + azar.nextDouble() * 1.8) * k
        ..color = const Color(0xFFE8E6E1).withValues(alpha: 0.12 + azar.nextDouble() * 0.16);
      canvas.drawPath(camino, gris);
    }
    final oro = veta(0.18, 0.62);
    canvas.drawPath(oro, gris
      ..strokeWidth = 6 * k
      ..color = acento.withValues(alpha: 0.1));
    canvas.drawPath(oro, gris
      ..strokeWidth = 1.4 * k
      ..color = acento.withValues(alpha: 0.75));
  }

  @override
  bool shouldRepaint(_PintorQuieto old) => old.estilo != estilo || old.acento != acento || old.k != k;
}

// ------------------------------------------------------------ lo que se mueve
// Cada pintor recibe el tiempo en segundos ([t]); con [animar] falso se pinta un cuadro fijo.

abstract class _PintorVivo extends CustomPainter {
  const _PintorVivo(this.t, this.acento, this.k, this.animar);
  final double t;
  final Color acento;
  final double k;
  final bool animar;

  @override
  bool shouldRepaint(_PintorVivo old) => old.t != t || old.acento != acento || old.k != k || old.animar != animar;
}

/// Cortinas de aurora: tres bandas que ondulan despacio, de verde a violeta.
class _PintorAurora extends _PintorVivo {
  const _PintorAurora(super.t, super.acento, super.k, super.animar);

  static const _bandas = [Color(0xFF6FE8B8), Color(0xFF5CC8D6), Color(0xFF9C86E8)];

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final h = s.height;
    for (var b = 0; b < _bandas.length; b++) {
      final base = h * (0.14 + b * 0.08);
      final alto = h * (0.2 - b * 0.03);
      final camino = Path();
      const pasos = 24;
      final arriba = <Offset>[];
      for (var i = 0; i <= pasos; i++) {
        final x = w * i / pasos;
        final y = base +
            math.sin(i * 0.45 + t * (0.35 + b * 0.12) + b * 1.7) * h * 0.03 +
            math.sin(i * 0.17 - t * 0.2 + b) * h * 0.045;
        arriba.add(Offset(x, y));
      }
      camino.moveTo(arriba.first.dx, arriba.first.dy);
      for (final p in arriba.skip(1)) {
        camino.lineTo(p.dx, p.dy);
      }
      for (var i = pasos; i >= 0; i--) {
        final p = arriba[i];
        camino.lineTo(p.dx, p.dy + alto * (0.8 + 0.2 * math.sin(i * 0.6 + t * 0.5 + b)));
      }
      camino.close();
      final r = Rect.fromLTWH(0, base - h * 0.1, w, alto * 1.4);
      final c = _bandas[b];
      canvas.drawPath(
          camino,
          Paint()
            ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
              c.withValues(alpha: 0),
              c.withValues(alpha: 0.22),
              c.withValues(alpha: 0.06),
              c.withValues(alpha: 0),
            ], stops: const [0, 0.25, 0.7, 1]).createShader(r));
    }
  }
}

/// Una galaxia espiral de puntos que gira muy despacio.
class _PintorGalaxia extends _PintorVivo {
  const _PintorGalaxia(super.t, super.acento, super.k, super.animar);

  static const _n = 120;

  @override
  void paint(Canvas canvas, Size s) {
    final o = Offset(s.width / 2, s.height * 0.34);
    final alcance = math.min(s.width, s.height) * 0.62;
    final azar = math.Random(17);
    final p = Paint();
    final giro = t * 0.1;
    for (var i = 0; i < _n; i++) {
      final brazo = i % 2;
      final u = azar.nextDouble();
      final dist = 0.18 + u * 0.82;
      final ang = brazo * math.pi + dist * 4.2 + giro * (1.4 - dist) + (azar.nextDouble() - 0.5) * 0.5;
      final pos = o + Offset(math.cos(ang) * dist * alcance, math.sin(ang) * dist * alcance * 0.55);
      final color = Color.lerp(const Color(0xFFE3C6FF), const Color(0xFFB8D8FF), dist)!;
      p.color = color.withValues(alpha: 0.18 + 0.4 * (1 - dist));
      canvas.drawCircle(pos, (0.6 + (1 - dist) * 1.2 + azar.nextDouble() * 0.4) * k, p);
    }
  }
}

/// Fuego líquido: detrás de todo, un degradado naranja-rojo en capas que ondulan despacio, como metal
/// fundido (tres mantos con el borde en curva, sin desenfoques en vivo).
class _PintorLava extends _PintorVivo {
  const _PintorLava(super.t, super.acento, super.k, super.animar);

  static const _mantos = [
    (Color(0xFFFF8A3D), 0.30, 0.55),
    (Color(0xFFE2471B), 0.48, 0.5),
    (Color(0xFF9E1C12), 0.66, 0.6),
  ];

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final h = s.height;
    for (var m = 0; m < _mantos.length; m++) {
      final (color, base, alfa) = _mantos[m];
      final camino = Path()..moveTo(0, h);
      const pasos = 24;
      for (var i = 0; i <= pasos; i++) {
        final x = w * i / pasos;
        final y = h * base +
            math.sin(x / w * math.pi * 2 + t * (0.25 + m * 0.07) + m * 1.9) * h * 0.035 +
            math.sin(x / w * math.pi * 4.3 - t * 0.18 + m) * h * 0.015;
        camino.lineTo(x, y);
      }
      camino
        ..lineTo(w, h)
        ..close();
      final r = Rect.fromLTWH(0, h * (base - 0.05), w, h * (1.05 - base));
      canvas.drawPath(
          camino,
          Paint()
            ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
              color.withValues(alpha: alfa * 0.55),
              color.withValues(alpha: alfa * 0.25),
              Colors.transparent,
            ], stops: const [0, 0.45, 1]).createShader(r));
    }
  }
}

/// Lluvia de neón: líneas finas de lluvia por todo el fondo, cayendo en diagonal.
class _PintorLluvia extends _PintorVivo {
  const _PintorLluvia(super.t, super.acento, super.k, super.animar);

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random(31);
    final p = Paint()..strokeCap = StrokeCap.round;
    final rosa = Color.lerp(acento, Colors.white, 0.55)!;
    final n = (s.width * s.height / (2600 * k * k)).clamp(60, 160).toInt();
    for (var i = 0; i < n; i++) {
      final x0 = azar.nextDouble() * (s.width + 40 * k);
      final vel = 0.35 + azar.nextDouble() * 0.25;
      final f = (t * vel + azar.nextDouble()) % 1;
      final y = -40 * k + f * (s.height + 60 * k);
      final largo = (18 + azar.nextDouble() * 22) * k;
      final x = x0 - f * 24 * k;
      p
        ..strokeWidth = math.max(0.8, 0.9 * k)
        ..color = (i % 5 == 0 ? rosa : Colors.white).withValues(alpha: 0.14 + azar.nextDouble() * 0.16);
      canvas.drawLine(Offset(x, y), Offset(x + largo * 0.14, y - largo), p);
    }
  }
}

/// Cristal prisma: una franja de luz de espectro, tenue, que cruza la escena muy despacio.
class _PintorLuzPrisma extends _PintorVivo {
  const _PintorLuzPrisma(super.t, super.acento, super.k, super.animar);

  @override
  void paint(Canvas canvas, Size s) {
    final todo = Offset.zero & s;
    final f = 0.35 + 0.2 * math.sin(t * 2 * math.pi / 16);
    final colores = [Colors.transparent, for (final c in _espectro.take(5)) c.withValues(alpha: 0.11), Colors.transparent];
    final paradas = [0.0, for (var i = 0; i < 5; i++) (f - 0.12 + i * 0.06).clamp(0.0, 1.0), 1.0];
    canvas.drawRect(
        todo,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colores, stops: paradas)
              .createShader(todo));
  }
}

/// Seda: tres cintas anchas y casi transparentes que ondulan muy despacio.
class _PintorSeda extends _PintorVivo {
  const _PintorSeda(super.t, super.acento, super.k, super.animar);

  static const _cintas = [Color(0xFFE7A1B0), Color(0xFFB9A3E3), Color(0xFFE9CFA8)];

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final h = s.height;
    for (var b = 0; b < _cintas.length; b++) {
      final centro = h * (0.12 + b * 0.3);
      double y(double x, double desfase) =>
          centro + (x / w - 0.5) * h * (b.isEven ? 0.22 : -0.18) + math.sin(x / w * math.pi * 1.6 + t * 0.22 + b * 1.3 + desfase) * h * 0.06;
      double grosor(double x) => h * (0.11 + 0.04 * math.sin(x / w * math.pi * 2.2 - t * 0.18 + b));
      final camino = Path()..moveTo(0, y(0, 0));
      const pasos = 28;
      for (var i = 1; i <= pasos; i++) {
        final x = w * i / pasos;
        camino.lineTo(x, y(x, 0));
      }
      for (var i = pasos; i >= 0; i--) {
        final x = w * i / pasos;
        camino.lineTo(x, y(x, 0.35) + grosor(x));
      }
      camino.close();
      final r = Rect.fromLTWH(0, centro - h * 0.2, w, h * 0.5);
      final c = _cintas[b];
      canvas.drawPath(
          camino,
          Paint()
            ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
              c.withValues(alpha: 0.06),
              c.withValues(alpha: 0.26),
              c.withValues(alpha: 0.08),
            ]).createShader(r));
    }
  }
}

/// Crepúsculo: el cielo entero va cambiando de tono muy despacio (una vuelta cada 24 s).
class _PintorCrepusculo extends _PintorVivo {
  const _PintorCrepusculo(super.t, super.acento, super.k, super.animar);

  static const _a = [Color(0xFF2B2350), Color(0xFFB8657A), Color(0xFFEFA683)];
  static const _b = [Color(0xFF1F2A55), Color(0xFF9B5C86), Color(0xFFE8927A)];

  @override
  void paint(Canvas canvas, Size s) {
    final f = 0.5 - 0.5 * math.cos(t * 2 * math.pi / 24);
    final todo = Offset.zero & s;
    canvas.drawRect(
        todo,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [for (var i = 0; i < 3; i++) Color.lerp(_a[i], _b[i], f)!],
            stops: [0, 0.55 + 0.05 * f, 1],
          ).createShader(todo));
  }
}

/// El grano de la película: puntitos claros y oscuros que cambian unas 12 veces por segundo.
class _PintorGrano extends _PintorVivo {
  const _PintorGrano(super.t, super.acento, super.k, super.animar);

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random((t * 12).round() + 1);
    final claro = Paint();
    final oscuro = Paint();
    final n = (s.width * s.height / (90 * k * k)).clamp(600, 4500).toInt();
    for (var i = 0; i < n; i++) {
      final o = Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height);
      final r = (0.7 + azar.nextDouble() * 0.7) * k;
      if (i.isEven) {
        claro.color = const Color(0xFFFFF1DC).withValues(alpha: 0.1 + azar.nextDouble() * 0.06);
        canvas.drawCircle(o, r, claro);
      } else {
        oscuro.color = Colors.black.withValues(alpha: 0.08 + azar.nextDouble() * 0.06);
        canvas.drawCircle(o, r, oscuro);
      }
    }
  }
}

// ============================================================ el selector de exclusivos

/// La fila de diseños exclusivos en el creador: dorada, con corona; quien no dona los prueba en la vista
/// previa (con candado) y ve la invitación.
class _SelectorExclusivosHistoria extends StatelessWidget {
  const _SelectorExclusivosHistoria(
      {required this.historia, required this.paleta, required this.elegido, required this.alElegir, required this.desbloqueado});
  final Historia historia;
  final PaletaPortada? paleta;
  final String elegido;
  final ValueChanged<String> alElegir;
  final bool desbloqueado;

  static const _ancho = 78.0;
  static const _alto = _ancho * 16 / 9;

  @override
  Widget build(BuildContext context) {
    final claves = DisenosHistoria.clavesExclusivas;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.workspace_premium_rounded, size: 18, color: Color(0xFFFFCF5A)),
        const SizedBox(width: 6),
        const Flexible(
          child: Text('Exclusivos de donadores',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: C.texto)),
        ),
        const SizedBox(width: 6),
        if (!desbloqueado) const Icon(Icons.lock_rounded, size: 14, color: C.texto3),
      ]),
      const SizedBox(height: 2),
      Text(desbloqueado ? 'Solo tuyos: nadie sin beneficios los puede usar.' : 'Pruébalos en la vista previa.',
          style: estiloDetalle),
      SizedBox(
        height: _alto + 34,
        child: ListView.builder(
          key: const ValueKey('selector_disenos_exclusivos'),
          scrollDirection: Axis.horizontal,
          itemCount: claves.length,
          itemExtent: _ancho + 14,
          padding: const EdgeInsets.only(top: 8),
          itemBuilder: (_, i) {
            final e = claves[i];
            final si = e == elegido;
            final acento = _coloresExclusivo(e).acento;
            return Semantics(
              button: true,
              selected: si,
              label: 'Diseño ${DisenosHistoria.nombre(e)}, exclusivo de donadores${desbloqueado ? '' : ', con candado'}',
              excludeSemantics: true,
              child: GestureDetector(
                onTap: () => alElegir(e),
                child: Column(children: [
                  AnimatedScale(
                    duration: Mov.rapido,
                    scale: si ? 1 : 0.92,
                    child: AnimatedContainer(
                      duration: Mov.rapido,
                      width: _ancho,
                      height: _alto,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: si ? const Color(0xFFFFE08A) : const Color(0xFFFFCF5A).withValues(alpha: 0.35), width: si ? 2.5 : 1.2),
                        boxShadow: [if (si) BoxShadow(color: acento.withValues(alpha: 0.35), blurRadius: 12)],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Stack(fit: StackFit.expand, children: [
                          RepaintBoundary(
                            child: IgnorePointer(
                              child: FittedBox(
                                fit: BoxFit.cover,
                                child: SizedBox(
                                  width: 300,
                                  height: 300 * 16 / 9,
                                  child: LienzoHistoria(
                                    historia: _conEstilo(historia, e),
                                    ms: 2600,
                                    paleta: paleta,
                                    animar: false,
                                    ligero: true,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 4,
                            top: 4,
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.black.withValues(alpha: 0.55),
                                border: Border.all(color: const Color(0xFFFFCF5A).withValues(alpha: 0.7)),
                              ),
                              child: Icon(desbloqueado ? Icons.workspace_premium_rounded : Icons.lock_rounded,
                                  size: 11, color: const Color(0xFFFFE08A)),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(DisenosHistoria.nombre(e),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: si ? FontWeight.w900 : FontWeight.w600, color: si ? C.texto : C.texto2)),
                ]),
              ),
            );
          },
        ),
      ),
    ]);
  }
}
