part of 'historias_ui.dart';

// ============================================================ los diseños exclusivos de donadores
//
// Seis diseños animados (supabase/disenos_donador.sql): Aurora boreal, Galaxia, Fuego líquido, Disco de
// oro, Lluvia de neón y Cristal prisma. Tienen colores propios (no salen de la carátula): son escenas.
//
// Rendimiento (gama baja): un solo pintor por capa que se mueve, con pocas piezas (≤ 150 puntos) y sin
// desenfoques: los brillos son degradados radiales y la mezcla «plus». Lo quieto (fondos, estrellas,
// montañas, la carátula, los títulos) va en su RepaintBoundary con pintores que no piden repintarse.
// Sin animaciones, en las miniaturas o con el ahorro de batería todo queda quieto en un buen cuadro.

/// Los colores de cada diseño exclusivo (el acento tiñe el creador, el botón y las sombras).
ColoresHistoria _coloresExclusivo(String estilo) => switch (estilo) {
      'aurora_boreal' => const ColoresHistoria([Color(0xFF020617), Color(0xFF0B1F3A), Color(0xFF04261C)], Color(0xFF3DFFB0)),
      'cosmos' => const ColoresHistoria([Color(0xFF05010F), Color(0xFF1A0838), Color(0xFF05010F)], Color(0xFFC77DFF)),
      'fuego_liquido' => const ColoresHistoria([Color(0xFF1F0202), Color(0xFF7A1204), Color(0xFF2A0603)], Color(0xFFFF8A1F)),
      'disco_oro' => const ColoresHistoria([Color(0xFF0E0802), Color(0xFF2A1A06), Color(0xFF0E0802)], Color(0xFFFFCF5A)),
      'lluvia_neon' => const ColoresHistoria([Color(0xFF04020A), Color(0xFF120726), Color(0xFF04020A)], Color(0xFFFF3DDB)),
      _ => const ColoresHistoria([Color(0xFF070B1C), Color(0xFF16123A), Color(0xFF070B1C)], Color(0xFF9BE7FF)),
    };

/// Dibuja uno de los diseños exclusivos.
class _DisenoExclusivo extends StatelessWidget {
  const _DisenoExclusivo(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final hijo = switch (l.h.estilo) {
      'aurora_boreal' => _Escena(l, fondo: _PintorAurora.new, pieza: _PiezaCuadrada(l, radio: 20)),
      'cosmos' => _Escena(l, fondo: _PintorGalaxia.new, pieza: _PiezaPlaneta(l)),
      'fuego_liquido' => _Escena(l, fondo: _PintorLava.new, pieza: _PiezaCuadrada(l, radio: 26, inclinar: true)),
      'disco_oro' => _Escena(l, fondo: _PintorChispas.new, pieza: _PiezaDiscoOro(l), titulo: 'DISCO DE ORO'),
      'lluvia_neon' => _Escena(l, fondo: _PintorLluvia.new, pieza: _PiezaNeon(l)),
      _ => _Escena(l, fondo: _PintorPrisma.new, pieza: _PiezaPrisma(l)),
    };
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: ClipRect(child: hijo));
  }
}

typedef _Fabrica = CustomPainter Function(double t, Color acento, double k, bool animar);

/// La escena común: fondo quieto + capa que se mueve + la pieza central + título + letra.
class _Escena extends StatelessWidget {
  const _Escena(this.l, {required this.fondo, required this.pieza, this.titulo});
  final _Lienzo l;
  final _Fabrica fondo;
  final Widget pieza;

  /// Una línea pequeña encima del título (la placa del disco de oro).
  final String? titulo;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    return Stack(fit: StackFit.expand, children: [
      _Fondo(c.fondo),
      // lo quieto de la escena (estrellas, montañas…): se pinta una vez
      RepaintBoundary(child: CustomPaint(painter: _PintorQuieto(l.h.estilo, c.acento, k))),
      // lo que se mueve
      RepaintBoundary(child: CustomPaint(painter: fondo(l.tm, c.acento, k, l.animar))),
      _VeloLectura(arriba: l.arriba, abajo: l.abajo, fuerza: 0.8),
      Padding(
        padding: EdgeInsets.fromLTRB(24 * k, l.arriba, 24 * k, l.abajo),
        child: Column(children: [
          if (l.conTexto)
            Padding(
              padding: EdgeInsets.only(bottom: 10 * k),
              child: _Rotulo(
                l: l,
                estilo: _blanca(15 * k, peso: FontWeight.w700),
                decoracion: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.38),
                  borderRadius: BorderRadius.circular(30 * k),
                  border: Border.all(color: c.acento.withValues(alpha: 0.6), width: 1.2 * k),
                ),
              ),
            ),
          Expanded(flex: 6, child: pieza),
          SizedBox(height: 14 * k),
          RepaintBoundary(
            child: Column(children: [
              if (titulo != null)
                Text(titulo!,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 10.5 * k, fontWeight: FontWeight.w900, letterSpacing: 4 * k, color: c.acento)),
              Text(l.h.cancion.titulo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: _blanca(22 * k, peso: FontWeight.w900, espacio: -0.3,
                      sombras: [Shadow(color: c.acento.withValues(alpha: 0.55), blurRadius: 14 * k)])),
              Text(l.h.cancion.artista,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: _blanca(14 * k, peso: FontWeight.w600, alfa: 0.74)),
            ]),
          ),
          SizedBox(height: 10 * k),
          Expanded(flex: 5, child: _letra(l, brillo: c.acento)),
        ]),
      ),
    ]);
  }
}

// ------------------------------------------------------------ las piezas del centro

/// La carátula cuadrada con un halo del acento (aurora y fuego).
class _PiezaCuadrada extends StatelessWidget {
  const _PiezaCuadrada(this.l, {required this.radio, this.inclinar = false});
  final _Lienzo l;
  final double radio;
  final bool inclinar;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final a = l.colores.acento;
    final flota = l.animar ? math.sin(l.tm * 1.3) * 4 * k : 0.0;
    final giro = inclinar ? -0.05 + (l.animar ? 0.02 * math.sin(l.tm * 0.9) : 0) : 0.0;
    return _cuadrado(
      maximo: 280 * k,
      hijo: (lado) => Transform.translate(
        offset: Offset(0, flota),
        child: Transform.rotate(
          angle: giro,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radio * k),
              border: Border.all(color: Color.lerp(a, Colors.white, 0.4)!.withValues(alpha: 0.85), width: 2 * k),
              boxShadow: [
                BoxShadow(color: a.withValues(alpha: 0.55), blurRadius: 42 * k, spreadRadius: 3 * k),
                BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 20 * k, offset: Offset(0, 10 * k)),
              ],
            ),
            child: RepaintBoundary(child: Portada(url: l.url, lado: lado, radio: radio * k, icono: Icons.music_note_rounded)),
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
      maximo: 300 * k,
      hijo: (lado) {
        final d = lado * 0.62;
        return Stack(alignment: Alignment.center, children: [
          // la parte de atrás del anillo
          RepaintBoundary(child: CustomPaint(size: Size(lado, lado), painter: _PintorAnillo(a, k, atras: true))),
          Container(
            width: d,
            height: d,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: a.withValues(alpha: 0.6), blurRadius: 46 * k, spreadRadius: 4 * k)],
            ),
            child: RepaintBoundary(child: Portada(url: l.url, lado: d, circulo: true)),
          ),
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
                  colors: [Colors.transparent, Colors.transparent, Color(0x99000000)],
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
      ..strokeWidth = 5 * k
      ..shader = LinearGradient(colors: [
        acento.withValues(alpha: 0.1),
        Color.lerp(acento, Colors.white, 0.5)!.withValues(alpha: 0.9),
        acento.withValues(alpha: 0.1),
      ]).createShader(r);
    // atrás: la mitad de arriba; delante: la de abajo (pasa por encima del planeta)
    canvas.drawArc(r, atras ? math.pi : 0, math.pi, false, p);
    p
      ..strokeWidth = 1.4 * k
      ..shader = null
      ..color = Colors.white.withValues(alpha: 0.45);
    canvas.drawArc(r.inflate(6 * k), atras ? math.pi : 0, math.pi, false, p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorAnillo old) => old.acento != acento || old.k != k || old.atras != atras;
}

/// El disco de oro que gira con la carátula de etiqueta.
class _PiezaDiscoOro extends StatelessWidget {
  const _PiezaDiscoOro(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final giro = l.tm * 2 * math.pi * 6 / 15; // entero cada 15 s
    return _cuadrado(
      maximo: 300 * k,
      hijo: (lado) => Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
            BoxShadow(color: const Color(0xFFFFB800).withValues(alpha: 0.35), blurRadius: 50 * k, spreadRadius: 4 * k),
            BoxShadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 24 * k, offset: Offset(0, 12 * k)),
          ]),
        ),
        Transform.rotate(
          angle: giro,
          child: RepaintBoundary(
            child: Stack(fit: StackFit.expand, children: [
              const CustomPaint(painter: _PintorDiscoOro()),
              Center(child: Portada(url: l.url, lado: lado * 0.36, circulo: true, icono: Icons.album_rounded)),
              Center(
                child: Container(
                  width: lado * 0.035,
                  height: lado * 0.035,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF1A1003)),
                ),
              ),
            ]),
          ),
        ),
        // el reflejo no gira con el disco
        const RepaintBoundary(child: CustomPaint(painter: _PintorReflejoOro())),
      ]),
    );
  }
}

class _PintorDiscoOro extends CustomPainter {
  const _PintorDiscoOro();

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    final r = s.shortestSide / 2;
    final rect = Rect.fromCircle(center: o, radius: r);
    canvas.drawCircle(
        o,
        r,
        Paint()
          ..shader = const SweepGradient(colors: [
            Color(0xFF8A5A0B), Color(0xFFFFE08A), Color(0xFFB07A12), Color(0xFFFFF1C2), Color(0xFF8A5A0B),
            Color(0xFFE8B23A), Color(0xFF8A5A0B),
          ]).createShader(rect));
    final surco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.008)
      ..color = const Color(0xFF3A2504).withValues(alpha: 0.35);
    for (var f = 0.96; f > 0.42; f -= 0.035) {
      canvas.drawCircle(o, r * f, surco);
    }
    canvas.drawCircle(o, r * 0.97, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.03
      ..color = const Color(0xFFFFF1C2).withValues(alpha: 0.5));
  }

  @override
  bool shouldRepaint(_PintorDiscoOro old) => false;
}

class _PintorReflejoOro extends CustomPainter {
  const _PintorReflejoOro();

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
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.transparent, Colors.white.withValues(alpha: 0.22), Colors.transparent],
            stops: const [0.3, 0.45, 0.6],
          ).createShader(rect));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorReflejoOro old) => false;
}

/// La carátula enmarcada en un tubo de neón (lluvia de neón).
class _PiezaNeon extends StatelessWidget {
  const _PiezaNeon(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final a = l.colores.acento;
    const cian = Color(0xFF3DF5FF);
    // el tubo parpadea muy de vez en cuando (como un letrero de verdad)
    final ciclo = l.tm % 6;
    final parpadeo = l.animar && ciclo > 5.55 && ciclo < 5.7 ? 0.35 : 1.0;
    return _cuadrado(
      maximo: 270 * k,
      hijo: (lado) => Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
        Padding(
          padding: EdgeInsets.all(14 * k),
          child: RepaintBoundary(child: Portada(url: l.url, lado: lado - 28 * k, radio: 10 * k, icono: Icons.music_note_rounded)),
        ),
        Opacity(
          opacity: parpadeo,
          child: CustomPaint(painter: _PintorTubo(a, cian, k)),
        ),
      ]),
    );
  }
}

class _PintorTubo extends CustomPainter {
  const _PintorTubo(this.a, this.b, this.k);
  final Color a;
  final Color b;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final r = RRect.fromRectAndRadius((Offset.zero & s).deflate(4 * k), Radius.circular(18 * k));
    final shader = LinearGradient(colors: [a, b], begin: Alignment.topLeft, end: Alignment.bottomRight).createShader(Offset.zero & s);
    // el resplandor: trazos anchos y transparentes (más barato que un desenfoque)
    for (final (ancho, alfa) in [(22.0, 0.07), (13.0, 0.14), (7.0, 0.3)]) {
      canvas.drawRRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = ancho * k
            ..shader = shader
            ..color = Colors.white.withValues(alpha: alfa));
    }
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2 * k
      ..shader = shader);
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1 * k
      ..color = Colors.white.withValues(alpha: 0.85));
  }

  @override
  bool shouldRepaint(_PintorTubo old) => old.a != a || old.b != b || old.k != k;
}

/// La carátula dentro de un marco de cristal tallado (prisma).
class _PiezaPrisma extends StatelessWidget {
  const _PiezaPrisma(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final flota = l.animar ? math.sin(l.tm * 1.1) * 3 * k : 0.0;
    return _cuadrado(
      maximo: 290 * k,
      hijo: (lado) => Transform.translate(
        offset: Offset(0, flota),
        child: Stack(fit: StackFit.expand, children: [
          RepaintBoundary(child: CustomPaint(painter: _PintorFacetas(k))),
          Center(
            child: ClipPath(
              clipper: const _Octogono(),
              child: RepaintBoundary(child: Portada(url: l.url, lado: lado * 0.74, radio: 0, icono: Icons.music_note_rounded)),
            ),
          ),
        ]),
      ),
    );
  }
}

Path _octogono(Rect r) {
  final c = r.width * 0.29;
  return Path()
    ..moveTo(r.left + c, r.top)
    ..lineTo(r.right - c, r.top)
    ..lineTo(r.right, r.top + c)
    ..lineTo(r.right, r.bottom - c)
    ..lineTo(r.right - c, r.bottom)
    ..lineTo(r.left + c, r.bottom)
    ..lineTo(r.left, r.bottom - c)
    ..lineTo(r.left, r.top + c)
    ..close();
}

class _Octogono extends CustomClipper<Path> {
  const _Octogono();
  @override
  Path getClip(Size s) => _octogono(Offset.zero & s);
  @override
  bool shouldReclip(_Octogono old) => false;
}

const _arcoirisPrisma = [
  Color(0xFFFF5C8A), Color(0xFFFFC857), Color(0xFF7CFFB2), Color(0xFF3DF5FF), Color(0xFF7C5CFF), Color(0xFFFF5C8A),
];

class _PintorFacetas extends CustomPainter {
  const _PintorFacetas(this.k);
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final fuera = Offset.zero & s;
    final dentro = Rect.fromCenter(center: fuera.center, width: s.width * 0.74, height: s.height * 0.74);
    final pf = _octogono(fuera.deflate(2 * k));
    final pd = _octogono(dentro);
    // el cristal: un relleno lechoso con el arcoíris muy suave
    canvas.drawPath(pf, Paint()
      ..shader = SweepGradient(colors: [for (final c in _arcoirisPrisma) c.withValues(alpha: 0.28)]).createShader(fuera));
    canvas.drawPath(pf, Paint()..color = Colors.white.withValues(alpha: 0.08));
    // las aristas de las facetas (de cada esquina de fuera a la de dentro)
    final arista = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1 * k
      ..color = Colors.white.withValues(alpha: 0.35);
    final mf = pf.computeMetrics().first;
    final md = pd.computeMetrics().first;
    for (var i = 0; i < 8; i++) {
      final f = mf.getTangentForOffset(mf.length * i / 8)!.position;
      final d = md.getTangentForOffset(md.length * i / 8)!.position;
      canvas.drawLine(f, d, arista);
    }
    canvas.drawPath(pf, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * k
      ..shader = const SweepGradient(colors: _arcoirisPrisma).createShader(fuera));
    canvas.drawPath(pd, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 * k
      ..color = Colors.white.withValues(alpha: 0.7));
  }

  @override
  bool shouldRepaint(_PintorFacetas old) => old.k != k;
}

// ------------------------------------------------------------ lo quieto de cada escena

/// Estrellas, montañas, reflejos: lo que no se mueve, pintado una sola vez.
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
        final n = (s.width * s.height / (2600 * k * k)).clamp(30, 130).toInt();
        for (var i = 0; i < n; i++) {
          p.color = Colors.white.withValues(alpha: 0.25 + azar.nextDouble() * 0.6);
          canvas.drawCircle(Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height * (estilo == 'cosmos' ? 1 : 0.7)),
              (0.4 + azar.nextDouble()) * k, p);
        }
        if (estilo == 'aurora_boreal') {
          // montañas al fondo y un lago que refleja un poco de luz
          final m = Path()..moveTo(0, s.height);
          var x = 0.0;
          m.lineTo(0, s.height * 0.8);
          while (x < s.width) {
            x += s.width * (0.08 + azar.nextDouble() * 0.1);
            m.lineTo(x, s.height * (0.7 + azar.nextDouble() * 0.12));
          }
          m
            ..lineTo(s.width, s.height)
            ..close();
          canvas.drawPath(m, Paint()..color = const Color(0xFF02060D));
          final lago = Rect.fromLTWH(0, s.height * 0.86, s.width, s.height * 0.14);
          canvas.drawRect(lago, Paint()
            ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                colors: [acento.withValues(alpha: 0.16), Colors.transparent]).createShader(lago));
        } else {
          // el núcleo de la galaxia
          final o = Offset(s.width / 2, s.height * 0.33);
          final r = Rect.fromCircle(center: o, radius: s.width * 0.7);
          canvas.drawRect(Offset.zero & s, Paint()
            ..shader = RadialGradient(colors: [acento.withValues(alpha: 0.28), const Color(0x22FF5CA8), Colors.transparent],
                stops: const [0, 0.35, 1]).createShader(r));
        }
      case 'fuego_liquido':
        final abajo = Rect.fromLTWH(0, s.height * 0.5, s.width, s.height * 0.5);
        canvas.drawRect(abajo, Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.transparent, Color(0x66FF6A00)]).createShader(abajo));
      case 'disco_oro':
        // terciopelo: rayas diagonales muy suaves y un foco
        final raya = Paint()
          ..color = Colors.white.withValues(alpha: 0.025)
          ..strokeWidth = 10 * k;
        for (var x = -s.height; x < s.width; x += 26 * k) {
          canvas.drawLine(Offset(x, s.height), Offset(x + s.height, 0), raya);
        }
        final foco = Rect.fromCircle(center: Offset(s.width / 2, s.height * 0.3), radius: s.width * 0.8);
        canvas.drawRect(Offset.zero & s, Paint()
          ..shader = RadialGradient(colors: [acento.withValues(alpha: 0.22), Colors.transparent]).createShader(foco));
      case 'lluvia_neon':
        // la ciudad: edificios oscuros con ventanas y el suelo mojado
        final base = s.height * 0.78;
        var x = 0.0;
        final edificio = Paint()..color = const Color(0xFF0A0616);
        final ventana = Paint();
        while (x < s.width) {
          final w = s.width * (0.09 + azar.nextDouble() * 0.12);
          final h = s.height * (0.18 + azar.nextDouble() * 0.3);
          canvas.drawRect(Rect.fromLTWH(x, base - h, w - 2 * k, h), edificio);
          for (var y = base - h + 8 * k; y < base - 6 * k; y += 11 * k) {
            for (var vx = x + 5 * k; vx < x + w - 8 * k; vx += 9 * k) {
              if (azar.nextDouble() < 0.22) {
                ventana.color = (azar.nextBool() ? acento : const Color(0xFF3DF5FF)).withValues(alpha: 0.35);
                canvas.drawRect(Rect.fromLTWH(vx, y, 3.5 * k, 5 * k), ventana);
              }
            }
          }
          x += w;
        }
        final suelo = Rect.fromLTWH(0, base, s.width, s.height - base);
        canvas.drawRect(suelo, Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [acento.withValues(alpha: 0.2), const Color(0x223DF5FF), Colors.transparent]).createShader(suelo));
      default: // prisma
        final p = Paint()..color = Colors.white.withValues(alpha: 0.5);
        for (var i = 0; i < 40; i++) {
          final o = Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height);
          final r = (0.6 + azar.nextDouble()) * k;
          canvas.drawCircle(o, r, p);
        }
    }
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

/// Cortinas de aurora: tres bandas que ondulan, de verde a violeta, sumando luz.
class _PintorAurora extends _PintorVivo {
  const _PintorAurora(super.t, super.acento, super.k, super.animar);

  static const _bandas = [Color(0xFF3DFFB0), Color(0xFF2DE2E6), Color(0xFFA56BFF)];

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final h = s.height;
    for (var b = 0; b < _bandas.length; b++) {
      final base = h * (0.16 + b * 0.09);
      final alto = h * (0.22 - b * 0.03);
      final camino = Path();
      const pasos = 24;
      final arriba = <Offset>[];
      for (var i = 0; i <= pasos; i++) {
        final x = w * i / pasos;
        final y = base +
            math.sin(i * 0.45 + t * (0.6 + b * 0.25) + b * 1.7) * h * 0.035 +
            math.sin(i * 0.17 - t * 0.35 + b) * h * 0.05;
        arriba.add(Offset(x, y));
      }
      camino.moveTo(arriba.first.dx, arriba.first.dy);
      for (final p in arriba.skip(1)) {
        camino.lineTo(p.dx, p.dy);
      }
      for (var i = pasos; i >= 0; i--) {
        final p = arriba[i];
        // el pie de la cortina se estira y se encoge
        camino.lineTo(p.dx, p.dy + alto * (0.75 + 0.25 * math.sin(i * 0.6 + t * 0.9 + b)));
      }
      camino.close();
      final r = Rect.fromLTWH(0, base - h * 0.1, w, alto * 1.4);
      final c = _bandas[b];
      final brillo = 0.55 + 0.25 * math.sin(t * 0.8 + b * 2);
      canvas.drawPath(
          camino,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
              c.withValues(alpha: 0),
              c.withValues(alpha: 0.42 * brillo),
              c.withValues(alpha: 0.12 * brillo),
              c.withValues(alpha: 0),
            ], stops: const [0, 0.25, 0.7, 1]).createShader(r));
    }
  }
}

/// Una galaxia espiral de puntos que gira despacio alrededor del planeta.
class _PintorGalaxia extends _PintorVivo {
  const _PintorGalaxia(super.t, super.acento, super.k, super.animar);

  static const _n = 150;

  @override
  void paint(Canvas canvas, Size s) {
    final o = Offset(s.width / 2, s.height * 0.34);
    final alcance = math.min(s.width, s.height) * 0.62;
    final azar = math.Random(17);
    final p = Paint()..blendMode = BlendMode.plus;
    final giro = t * 0.18;
    for (var i = 0; i < _n; i++) {
      final brazo = i % 2;
      final u = azar.nextDouble();
      final dist = 0.18 + u * 0.82;
      final ang = brazo * math.pi + dist * 4.2 + giro * (1.4 - dist) + (azar.nextDouble() - 0.5) * 0.5;
      final pos = o + Offset(math.cos(ang) * dist * alcance, math.sin(ang) * dist * alcance * 0.55);
      final titila = 0.55 + 0.45 * math.sin(t * (1.5 + azar.nextDouble() * 2) + i);
      final color = Color.lerp(const Color(0xFFFF7AD9), const Color(0xFF7DF3FF), dist)!;
      p.color = color.withValues(alpha: (0.25 + 0.6 * (1 - dist)) * titila);
      canvas.drawCircle(pos, (0.7 + (1 - dist) * 1.8 + azar.nextDouble() * 0.6) * k, p);
    }
  }
}

/// Lava: gotas grandes que suben y bajan, sumando luz (parece líquido sin desenfocar nada), y brasas.
class _PintorLava extends _PintorVivo {
  const _PintorLava(super.t, super.acento, super.k, super.animar);

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random(5);
    final p = Paint()..blendMode = BlendMode.plus;
    for (var i = 0; i < 9; i++) {
      final x = s.width * (0.08 + azar.nextDouble() * 0.84);
      final vel = 0.12 + azar.nextDouble() * 0.14;
      final fase = azar.nextDouble() * math.pi * 2;
      final y = s.height * (0.55 + 0.38 * math.sin(t * vel * 2 * math.pi / 3 + fase));
      final r = s.width * (0.16 + azar.nextDouble() * 0.14) * (1 + 0.08 * math.sin(t * 1.3 + i));
      final c = Offset(x + math.sin(t * 0.5 + i) * 12 * k, y);
      p.shader = RadialGradient(colors: [
        const Color(0xFFFFD25A).withValues(alpha: 0.55),
        const Color(0xFFFF5A1F).withValues(alpha: 0.35),
        Colors.transparent,
      ], stops: const [0, 0.45, 1]).createShader(Rect.fromCircle(center: c, radius: r));
      canvas.drawCircle(c, r, p);
    }
    // brasas que suben
    final b = Paint();
    for (var i = 0; i < 26; i++) {
      final x0 = azar.nextDouble() * s.width;
      final fase = (t * (0.12 + azar.nextDouble() * 0.18) + azar.nextDouble()) % 1;
      final y = s.height * (1.02 - fase * 1.1);
      b.color = Color.lerp(const Color(0xFFFFF1B8), const Color(0xFFFF7A1A), fase)!.withValues(alpha: (1 - fase) * 0.85);
      canvas.drawCircle(Offset(x0 + math.sin(fase * 7 + i) * 6 * k, y), (1 + azar.nextDouble() * 1.6) * k * (1 - fase * 0.5), b);
    }
  }
}

/// Destellos de cuatro puntas que aparecen y se apagan alrededor del disco de oro.
class _PintorChispas extends _PintorVivo {
  const _PintorChispas(super.t, super.acento, super.k, super.animar);

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random(23);
    final p = Paint()..blendMode = BlendMode.plus;
    for (var i = 0; i < 22; i++) {
      final o = Offset(azar.nextDouble() * s.width, s.height * (0.08 + azar.nextDouble() * 0.6));
      final periodo = 1.8 + azar.nextDouble() * 2.4;
      final f = ((t + azar.nextDouble() * periodo) % periodo) / periodo;
      final vida = math.sin(f * math.pi);
      if (vida < 0.05) continue;
      final r = (3 + azar.nextDouble() * 6) * k * vida;
      p.color = Color.lerp(acento, Colors.white, 0.5)!.withValues(alpha: 0.85 * vida);
      final estrella = Path()
        ..moveTo(o.dx, o.dy - r)
        ..quadraticBezierTo(o.dx, o.dy, o.dx + r, o.dy)
        ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy + r)
        ..quadraticBezierTo(o.dx, o.dy, o.dx - r, o.dy)
        ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy - r)
        ..close();
      canvas.drawPath(estrella, p);
      canvas.drawCircle(o, r * 0.18, p..color = Colors.white.withValues(alpha: vida));
    }
  }
}

/// Lluvia de neón: gotas inclinadas en magenta y cian que caen, y salpicaduras abajo.
class _PintorLluvia extends _PintorVivo {
  const _PintorLluvia(super.t, super.acento, super.k, super.animar);

  static const _cian = Color(0xFF3DF5FF);

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random(31);
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    final suelo = s.height * 0.8;
    for (var i = 0; i < 70; i++) {
      final x0 = azar.nextDouble() * (s.width + 60 * k);
      final vel = 0.6 + azar.nextDouble() * 0.7;
      final f = (t * vel + azar.nextDouble()) % 1;
      final y = -40 * k + f * (suelo + 40 * k);
      final largo = (14 + azar.nextDouble() * 22) * k;
      final x = x0 - f * 40 * k;
      final c = i.isEven ? acento : _cian;
      p
        ..strokeWidth = (0.8 + azar.nextDouble() * 1.2) * k
        ..color = c.withValues(alpha: 0.35 + azar.nextDouble() * 0.45);
      canvas.drawLine(Offset(x, y), Offset(x + largo * 0.25, y - largo), p);
      // la salpicadura al llegar al suelo
      if (f > 0.93) {
        final v = (f - 0.93) / 0.07;
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 * k
          ..color = c.withValues(alpha: 0.5 * (1 - v));
        canvas.drawOval(Rect.fromCenter(center: Offset(x, suelo + 4 * k), width: 18 * k * v, height: 5 * k * v), p);
        p.style = PaintingStyle.fill;
      }
    }
  }
}

/// Prisma: rayos del arcoíris que giran detrás del cristal y un barrido de luz que lo cruza.
class _PintorPrisma extends _PintorVivo {
  const _PintorPrisma(super.t, super.acento, super.k, super.animar);

  @override
  void paint(Canvas canvas, Size s) {
    final o = Offset(s.width / 2, s.height * 0.34);
    final alcance = math.max(s.width, s.height);
    final rect = Rect.fromCircle(center: o, radius: alcance);
    canvas.save();
    canvas.translate(o.dx, o.dy);
    canvas.rotate(t * 0.12);
    canvas.translate(-o.dx, -o.dy);
    final rayos = Path();
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi * 2 / 12;
      rayos
        ..moveTo(o.dx, o.dy)
        ..lineTo(o.dx + math.cos(a - 0.07) * alcance, o.dy + math.sin(a - 0.07) * alcance)
        ..lineTo(o.dx + math.cos(a + 0.07) * alcance, o.dy + math.sin(a + 0.07) * alcance)
        ..close();
    }
    canvas.drawPath(
        rayos,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = SweepGradient(center: Alignment.center, colors: [for (final c in _arcoirisPrisma) c.withValues(alpha: 0.16)])
              .createShader(rect));
    canvas.restore();
    // que los rayos se apaguen hacia los bordes
    canvas.drawRect(Offset.zero & s, Paint()
      ..shader = RadialGradient(colors: [Colors.transparent, const Color(0xFF070B1C).withValues(alpha: 0.85)], stops: const [0.25, 1])
          .createShader(Rect.fromCircle(center: o, radius: alcance * 0.7)));
    // el barrido diagonal (cada 5 s)
    final f = ((t / 5) % 1) * 2.4 - 0.7;
    final todo = Offset.zero & s;
    canvas.drawRect(
        todo,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.transparent, Colors.white.withValues(alpha: 0.12), Colors.transparent],
            stops: [(f - 0.08).clamp(0.0, 1.0), f.clamp(0.0, 1.0), (f + 0.08).clamp(0.0, 1.0)],
          ).createShader(todo));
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
      Text(desbloqueado ? 'Animados y solo tuyos: nadie sin beneficios los puede usar.' : 'Pruébalos en la vista previa.',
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
                        boxShadow: [if (si) BoxShadow(color: acento.withValues(alpha: 0.6), blurRadius: 16)],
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
