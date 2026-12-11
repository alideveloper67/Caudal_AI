part of 'historias_ui.dart';

// ============================================================ los diseños con dibujo propio
//
// Los 10 diseños nuevos de las historias (vinilo, neón, cristal, polaroid, ecualizador, cassette,
// minimal, holograma, revista y ondas). Cada uno es un objeto del mundo de la música, no solo un
// color: el disco que gira, la cinta con sus carretes, la portada de revista…
//
// Rendimiento (60 fps también en teléfonos sencillos): el lienzo se reconstruye en cada cuadro, así
// que todo lo quieto (fondos, texturas, la carátula, los textos) va dentro de un RepaintBoundary y
// sus pintores no piden repintarse; solo se repinta lo que se mueve (el disco gira como una capa ya
// pintada, las barras, los anillos). Nada de BackdropFilter: el «vidrio» va sobre un fondo que ya
// está desenfocado. Sin animaciones (o en las miniaturas del selector) todo queda quieto.

/// Las tipografías de los diseños que no van dentro de la app (se cargan una vez, al usarlas).
const _fuentesDisenos = ['caveat', 'marker', 'abril', 'audiowide'];

Future<void> cargarFuentesDisenos() => Future.wait([for (final f in _fuentesDisenos) LetraAspecto.cargarFuente(f)]);

const _tinta = Color(0xFF15161A);

Color _vivo(Color c, {double s = 0.7, double v = 1}) {
  final h = HSVColor.fromColor(c);
  return h.withSaturation(math.max(h.saturation, s)).withValue(math.max(h.value, v)).toColor();
}

Color _girarTono(Color c, double grados) {
  final h = HSVColor.fromColor(c);
  return h.withHue((h.hue + grados) % 360).toColor();
}

/// Un acento que se lee sobre papel claro.
Color _acentoSobreClaro(Color c) {
  final h = HSVColor.fromColor(c);
  return h.withSaturation(math.max(h.saturation, 0.55)).withValue(math.min(h.value, 0.62)).toColor();
}

Color _papelMinimal(PaletaPortada p) => Color.lerp(const Color(0xFFF6F6F4), p.fondo, 0.07)!;

/// Los colores de cada diseño nuevo (el acento tiñe el creador, el botón y las sombras).
ColoresHistoria _coloresDiseno(String estilo, PaletaPortada p) {
  final negro = Colors.black;
  switch (estilo) {
    case 'vinilo':
      return ColoresHistoria([Color.lerp(p.fondo, negro, 0.62)!, Color.lerp(p.fondo, negro, 0.35)!, Color.lerp(p.contraste, negro, 0.55)!],
          p.acento);
    case 'neon':
      final n = _vivo(p.acento, s: 0.75);
      return ColoresHistoria([const Color(0xFF07060D), Color.lerp(const Color(0xFF07060D), n, 0.16)!, const Color(0xFF07060D)], n);
    case 'cristal':
      return ColoresHistoria([Color.lerp(p.fondo, negro, 0.2)!, p.fondo, p.contraste], p.acento);
    case 'polaroid':
      return ColoresHistoria(const [Color(0xFFB98A5E), Color(0xFF9C6D43), Color(0xFF7D5331)], _vivo(p.acento, s: 0.5, v: 0.9));
    case 'ecualizador':
      return ColoresHistoria([const Color(0xFF05060A), Color.lerp(p.fondo, negro, 0.45)!, const Color(0xFF05060A)], _vivo(p.acento));
    case 'cassette':
      return ColoresHistoria([Color.lerp(p.contraste, const Color(0xFF1E1A2E), 0.6)!, Color.lerp(p.fondo, const Color(0xFF2A1F3D), 0.5)!,
          const Color(0xFF14101C)], _vivo(p.acento, s: 0.6));
    case 'minimal':
      final papel = _papelMinimal(p);
      return ColoresHistoria([papel, papel, papel], _acentoSobreClaro(p.acento));
    case 'holograma':
      return const ColoresHistoria([Color(0xFF120E2A), Color(0xFF2B1E5A), Color(0xFF0E1838)], Color(0xFFB8A4FF));
    case 'revista':
      return ColoresHistoria([Color.lerp(p.fondo, negro, 0.45)!, Color.lerp(p.fondo, negro, 0.7)!], p.acento);
    case 'ondas':
    default:
      return ColoresHistoria([Color.lerp(p.fondo, negro, 0.6)!, p.fondo, Color.lerp(p.fondo, negro, 0.6)!], p.acento);
  }
}

/// La misma historia con otro diseño (las miniaturas del selector).
Historia _conEstilo(Historia h, String estilo) => Historia(
    id: h.id, cancion: h.cancion, inicio: h.inicio, largo: h.largo, texto: h.texto, emoji: h.emoji, estilo: estilo,
    letra: h.letra, creado: h.creado, vence: h.vence, esMia: h.esMia, vista: h.vista, vistas: h.vistas, etiquetas: h.etiquetas,
    original: h.original, destacada: h.destacada);

/// Lo que comparten todos los diseños: la historia, el tiempo y las medidas.
class _Lienzo {
  _Lienzo({required this.h, required this.ms, required this.p, required this.animar, required this.ancho, required this.alto,
      required this.ligero});
  final Historia h;
  final int ms;
  final PaletaPortada p;
  final bool animar;
  final double ancho;
  final double alto;

  /// Miniatura del selector: sin desenfoques caros.
  final bool ligero;

  late final double k = (math.min(ancho / 400, alto / 711)).clamp(0.35, 1.6).toDouble();
  late final ColoresHistoria colores =
      DisenosHistoria.esExclusivo(h.estilo) ? _coloresExclusivo(h.estilo) : _coloresDiseno(h.estilo, p);

  /// El tiempo de lo que es solo adorno (sin animaciones se queda quieto).
  double get tm => animar ? ms / 1000.0 : 2.2;

  /// Cuánto va del fragmento (0..1).
  double get avance => (ms / math.max(1, h.largo.inMilliseconds)).clamp(0.0, 1.0);

  /// Arriba: las barras de progreso y quién es. Abajo: responder / «Visto por» y las etiquetas.
  double get arriba => 86 * k;
  double get abajo => (118 + (h.etiquetas.isNotEmpty ? 40 : 0)) * k;

  /// Golpe del bombo simulado (125 pulsaciones por minuto), de 1 a 0.
  double get golpe => animar ? math.pow(1 - ((ms / 480.0) % 1), 3).toDouble() : 0;

  String get url => h.cancion.miniatura;
  bool get conTexto => h.texto.isNotEmpty || h.emoji != null;
}

/// Dibuja uno de los diseños nuevos.
class _DisenoHistoria extends StatelessWidget {
  const _DisenoHistoria(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final hijo = switch (l.h.estilo) {
      'vinilo' => _DisenoVinilo(l),
      'neon' => _DisenoNeon(l),
      'cristal' => _DisenoCristal(l),
      'polaroid' => _DisenoPolaroid(l),
      'ecualizador' => _DisenoEcualizador(l),
      'cassette' => _DisenoCassette(l),
      'minimal' => _DisenoMinimal(l),
      'holograma' => _DisenoHolograma(l),
      'revista' => _DisenoRevista(l),
      _ => _DisenoOndas(l),
    };
    // un póster: las letras crecen con el lienzo, no con el texto grande del sistema (rompería el dibujo)
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: ClipRect(child: hijo));
  }
}

/// La letra viva con los colores y la tipografía de un diseño.
Widget _letra(_Lienzo l,
        {Color tinta = Colors.white,
        Color? brillo,
        String? fuente,
        FontWeight peso = FontWeight.w900,
        bool izquierda = false,
        double escala = 1,
        Color? acento}) =>
    _LetraViva(
      letra: l.h.letra,
      indice: lineaActiva(l.h.letra, l.ms),
      ms: l.ms,
      k: l.k,
      acento: acento ?? brillo ?? l.colores.acento,
      animar: l.animar,
      tinta: tinta,
      brillo: brillo,
      fuente: fuente,
      peso: peso,
      izquierda: izquierda,
      escala: escala,
    );

/// El texto y el emoji de la historia, con la forma que le dé cada diseño.
class _Rotulo extends StatelessWidget {
  const _Rotulo({required this.l, required this.estilo, this.decoracion, this.padding, this.angulo = 0, this.lineas = 2});
  final _Lienzo l;
  final TextStyle estilo;
  final Decoration? decoracion;
  final EdgeInsets? padding;
  final double angulo;
  final int lineas;

  @override
  Widget build(BuildContext context) {
    final h = l.h;
    final k = l.k;
    final fila = Row(mainAxisSize: MainAxisSize.min, children: [
      if (h.emoji != null) Text(h.emoji!, style: TextStyle(fontSize: (estilo.fontSize ?? 16) * 1.25)),
      if (h.emoji != null && h.texto.isNotEmpty) SizedBox(width: 7 * k),
      if (h.texto.isNotEmpty)
        Flexible(child: Text(h.texto, maxLines: lineas, overflow: TextOverflow.ellipsis, style: estilo)),
    ]);
    final caja = Container(
      padding: padding ?? EdgeInsets.symmetric(horizontal: 14 * k, vertical: 8 * k),
      decoration: decoracion,
      child: fila,
    );
    return RepaintBoundary(child: angulo == 0 ? caja : Transform.rotate(angle: angulo, child: caja));
  }
}

class _Fondo extends StatelessWidget {
  const _Fondo(this.colores, {this.vertical = true});
  final List<Color> colores;
  final bool vertical;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: vertical ? Alignment.topCenter : Alignment.topLeft,
              end: vertical ? Alignment.bottomCenter : Alignment.bottomRight,
              colors: colores,
            ),
          ),
        ),
      );
}

/// Sombra arriba y abajo para que las barras, los nombres y el pie se lean sobre fondos claros.
class _VeloLectura extends StatelessWidget {
  const _VeloLectura({required this.arriba, required this.abajo, this.fuerza = 1});
  final double arriba;
  final double abajo;
  final double fuerza;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: Stack(fit: StackFit.expand, children: [
            Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                height: arriba,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                        colors: [Colors.black.withValues(alpha: 0.34 * fuerza), Colors.transparent]),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: abajo,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black.withValues(alpha: 0.42 * fuerza)]),
                  ),
                ),
              ),
            ),
          ]),
        ),
      );
}

/// Un cuadrado lo más grande posible dentro de lo que quede (nunca desborda).
Widget _cuadrado({double maximo = double.infinity, required Widget Function(double lado) hijo}) => LayoutBuilder(
      builder: (_, c) {
        final lado = math.max(0.0, math.min(math.min(c.maxWidth, c.maxHeight), maximo));
        return Center(child: SizedBox(width: lado, height: lado, child: lado < 4 ? null : hijo(lado)));
      },
    );

TextStyle _blanca(double tam, {FontWeight peso = FontWeight.w800, String? fuente, double alfa = 1, double espacio = 0,
        List<Shadow>? sombras, double? alto}) =>
    TextStyle(
      fontSize: tam,
      fontWeight: peso,
      fontFamily: fuente,
      color: Colors.white.withValues(alpha: alfa),
      letterSpacing: espacio,
      height: alto,
      shadows: sombras,
    );

// ============================================================ vinilo

class _DisenoVinilo extends StatelessWidget {
  const _DisenoVinilo(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    return Stack(fit: StackFit.expand, children: [
      _Fondo(c.fondo),
      // la luz de la sala, de arriba a la izquierda
      RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.7, -0.6),
              radius: 1.1,
              colors: [c.acento.withValues(alpha: 0.2), Colors.transparent],
            ),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(22 * k, l.arriba, 22 * k, l.abajo),
        child: Column(children: [
          if (l.conTexto)
            Padding(
              padding: EdgeInsets.only(bottom: 10 * k),
              child: _Rotulo(
                l: l,
                estilo: _blanca(15 * k, peso: FontWeight.w700),
                decoracion: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(30 * k),
                  border: Border.all(color: c.acento.withValues(alpha: 0.55), width: 1.2 * k),
                ),
              ),
            ),
          Expanded(
            flex: 6,
            child: LayoutBuilder(builder: (_, caja) {
              final d = math.max(0.0, math.min(caja.maxWidth * 0.78, caja.maxHeight));
              if (d < 8) return const SizedBox.shrink();
              final cx = caja.maxWidth / 2 - 0.08 * d;
              final cy = caja.maxHeight / 2;
              final giro = l.tm * 2 * math.pi * 8 / 15; // 32 vueltas por minuto, entero cada 15 s
              return Stack(clipBehavior: Clip.none, children: [
                Positioned(
                  left: cx - d / 2,
                  top: cy - d / 2,
                  width: d,
                  height: d,
                  child: Stack(fit: StackFit.expand, children: [
                    // sombra del disco en el plato
                    DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 30 * k, offset: Offset(0, 14 * k)),
                        BoxShadow(color: c.acento.withValues(alpha: 0.18), blurRadius: 50 * k, spreadRadius: 4 * k),
                      ]),
                    ),
                    Transform.rotate(
                      angle: giro,
                      child: RepaintBoundary(
                        child: Stack(fit: StackFit.expand, children: [
                          CustomPaint(painter: _PintorVinilo(c.acento)),
                          Center(
                            child: Container(
                              width: d * 0.38,
                              height: d * 0.38,
                              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.black, width: d * 0.008)),
                              child: Portada(url: l.url, lado: d * 0.38, circulo: true, icono: Icons.album_rounded),
                            ),
                          ),
                          Center(
                            child: Container(
                              width: d * 0.035,
                              height: d * 0.035,
                              decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF0B0B0D)),
                            ),
                          ),
                        ]),
                      ),
                    ),
                    // el brillo de los surcos no gira con el disco
                    const RepaintBoundary(child: CustomPaint(painter: _PintorBrilloVinilo())),
                  ]),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _PintorBrazo(
                      centro: Offset(cx, cy),
                      d: d,
                      vaiven: l.animar ? 0.006 * math.sin(l.tm * 2.1) : 0,
                    ),
                  ),
                ),
              ]);
            }),
          ),
          SizedBox(height: 16 * k),
          RepaintBoundary(
            child: Column(children: [
              Text(l.h.cancion.titulo,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: _blanca(30 * k, peso: FontWeight.w400, fuente: 'DMSerifDisplay', alto: 1.05)),
              SizedBox(height: 6 * k),
              Text(l.h.cancion.artista.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: _blanca(11.5 * k, peso: FontWeight.w800, alfa: 0.62, espacio: 3 * k)),
            ]),
          ),
          SizedBox(height: 10 * k),
          Expanded(flex: 5, child: _letra(l)),
        ]),
      ),
    ]);
  }
}

class _PintorVinilo extends CustomPainter {
  const _PintorVinilo(this.acento);
  final Color acento;

  @override
  void paint(Canvas canvas, Size s) {
    final r = s.shortestSide / 2;
    final o = s.center(Offset.zero);
    canvas.drawCircle(
        o,
        r,
        Paint()
          ..shader = const RadialGradient(colors: [Color(0xFF222226), Color(0xFF111113), Color(0xFF050506)], stops: [0.2, 0.7, 1])
              .createShader(Rect.fromCircle(center: o, radius: r)));
    final surco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.004);
    var i = 0;
    for (var x = 0.21; x < 0.97; x += 0.017) {
      surco.color = Colors.white.withValues(alpha: i.isEven ? 0.035 : 0.065);
      canvas.drawCircle(o, r * x, surco);
      i++;
    }
    // los silencios entre canciones: anillos más oscuros y lisos
    final pausa = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.012
      ..color = Colors.black.withValues(alpha: 0.7);
    for (final x in [0.5, 0.68, 0.84]) {
      canvas.drawCircle(o, r * x, pausa);
    }
    // un reflejo del color de la carátula en el borde
    canvas.drawCircle(
        o,
        r * 0.985,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.03
          ..color = acento.withValues(alpha: 0.12));
  }

  @override
  bool shouldRepaint(_PintorVinilo old) => old.acento != acento;
}

class _PintorBrilloVinilo extends CustomPainter {
  const _PintorBrilloVinilo();

  @override
  void paint(Canvas canvas, Size s) {
    final r = s.shortestSide / 2;
    final o = s.center(Offset.zero);
    final rect = Rect.fromCircle(center: o, radius: r);
    canvas.save();
    canvas.clipPath(Path()
      ..addOval(rect)
      ..addOval(Rect.fromCircle(center: o, radius: r * 0.2))
      ..fillType = PathFillType.evenOdd);
    canvas.drawRect(
        rect,
        Paint()
          ..shader = SweepGradient(
            center: Alignment.center,
            colors: [
              Colors.transparent,
              Colors.white.withValues(alpha: 0.13),
              Colors.transparent,
              Colors.transparent,
              Colors.white.withValues(alpha: 0.09),
              Colors.transparent,
              Colors.transparent,
            ],
            stops: const [0.0, 0.08, 0.17, 0.5, 0.58, 0.67, 1.0],
            transform: const GradientRotation(-math.pi / 3),
          ).createShader(rect));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorBrilloVinilo old) => false;
}

/// El brazo del tocadiscos: base, contrapeso, el tubo y la cápsula apoyada en el disco.
class _PintorBrazo extends CustomPainter {
  const _PintorBrazo({required this.centro, required this.d, required this.vaiven});
  final Offset centro;
  final double d;
  final double vaiven;

  @override
  void paint(Canvas canvas, Size s) {
    final eje = centro + Offset(0.56 * d, -0.4 * d);
    final aguja = centro + Offset(0.27 * d, -0.2 * d);
    canvas.save();
    canvas.translate(eje.dx, eje.dy);
    canvas.rotate(vaiven);
    canvas.translate(-eje.dx, -eje.dy);
    final dir = (aguja - eje) / (aguja - eje).distance;
    final metal = Paint()
      ..shader = const LinearGradient(colors: [Color(0xFFE9EBEF), Color(0xFF9DA3AD), Color(0xFFD5D8DE)])
          .createShader(Rect.fromPoints(eje, aguja));
    // sombra del brazo sobre el disco
    canvas.drawLine(eje + Offset(0.012 * d, 0.03 * d), aguja + Offset(0.012 * d, 0.03 * d),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.35)
          ..strokeWidth = 0.028 * d
          ..strokeCap = StrokeCap.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 0.012 * d));
    // contrapeso detrás del eje
    final atras = eje - dir * (0.1 * d);
    canvas.drawLine(eje, atras, Paint()
      ..color = const Color(0xFF2A2C31)
      ..strokeWidth = 0.06 * d
      ..strokeCap = StrokeCap.round);
    // el tubo
    final cabeza = Offset.lerp(eje, aguja, 0.84)!;
    canvas.drawLine(eje, cabeza, metal
      ..strokeWidth = 0.022 * d
      ..strokeCap = StrokeCap.round);
    // la cápsula
    canvas.save();
    canvas.translate(cabeza.dx, cabeza.dy);
    canvas.rotate(math.atan2(dir.dy, dir.dx));
    final largo = (aguja - cabeza).distance + 0.03 * d;
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(-0.01 * d, -0.03 * d, largo, 0.06 * d), Radius.circular(0.012 * d)),
        Paint()..color = const Color(0xFF1C1D21));
    canvas.drawRect(Rect.fromLTWH(largo * 0.25, -0.03 * d, largo * 0.12, 0.06 * d), Paint()..color = const Color(0xFFD5D8DE));
    canvas.restore();
    // la base del eje
    canvas.drawCircle(eje, 0.075 * d, Paint()..color = const Color(0xFF16171A));
    canvas.drawCircle(
        eje,
        0.055 * d,
        Paint()
          ..shader = const RadialGradient(colors: [Color(0xFFF2F3F5), Color(0xFF8B919B)], center: Alignment(-0.3, -0.3))
              .createShader(Rect.fromCircle(center: eje, radius: 0.055 * d)));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorBrazo old) => old.centro != centro || old.d != d || old.vaiven != vaiven;
}

// ============================================================ neón

class _DisenoNeon extends StatelessWidget {
  const _DisenoNeon(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final n1 = l.colores.acento;
    final n2 = _vivo(_girarTono(n1, 150), s: 0.7);
    // late despacio y, de vez en cuando, parpadea como un tubo de verdad
    final t = l.tm;
    final parpadeo = l.animar && (t % 6.3 > 3.0 && t % 6.3 < 3.09 || t % 6.3 > 3.16 && t % 6.3 < 3.2);
    final latido = parpadeo ? 0.45 : 0.86 + 0.14 * math.sin(t * 2.4);
    final brilloTitulo = [
      Shadow(color: n2.withValues(alpha: 0.95 * latido), blurRadius: 10 * k),
      Shadow(color: n2.withValues(alpha: 0.6 * latido), blurRadius: 26 * k),
    ];
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(child: CustomPaint(painter: _PintorLadrillos(Color.lerp(const Color(0xFF100E17), n1, 0.06)!))),
      // la sala en penumbra, más clara donde está el cartel
      RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -0.2),
              radius: 1.0,
              colors: [n1.withValues(alpha: 0.12), Colors.black.withValues(alpha: 0.55)],
            ),
          ),
        ),
      ),
      // el marco de tubo de neón
      Positioned.fill(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16 * k, l.arriba - 22 * k, 16 * k, l.abajo - 26 * k),
          child: Opacity(
            opacity: latido.clamp(0.0, 1.0),
            child: RepaintBoundary(child: CustomPaint(painter: _PintorTuboNeon(n1, k))),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(36 * k, l.arriba + 4 * k, 36 * k, l.abajo),
        child: Column(children: [
          if (l.conTexto)
            Padding(
              padding: EdgeInsets.only(bottom: 8 * k),
              child: _Rotulo(
                l: l,
                padding: EdgeInsets.zero,
                estilo: TextStyle(
                    fontFamily: 'Righteous',
                    fontSize: 16 * k,
                    color: Color.lerp(n2, Colors.white, 0.55),
                    shadows: [Shadow(color: n2, blurRadius: 12 * k)]),
              ),
            ),
          Expanded(
            flex: 5,
            child: _cuadrado(
              maximo: l.ancho * 0.5,
              hijo: (lado) => Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10 * k),
                  border: Border.all(color: Color.lerp(n2, Colors.white, 0.5)!, width: 2 * k),
                  boxShadow: [
                    BoxShadow(color: n2.withValues(alpha: 0.75), blurRadius: 18 * k, spreadRadius: 1 * k),
                    BoxShadow(color: n2.withValues(alpha: 0.35), blurRadius: 44 * k, spreadRadius: 4 * k),
                  ],
                ),
                child: Portada(url: l.url, lado: lado, radio: 8 * k),
              ),
            ),
          ),
          SizedBox(height: 18 * k),
          Text(l.h.cancion.titulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontFamily: 'Pacifico',
                  fontSize: 30 * k,
                  height: 1.25,
                  color: Color.lerp(n2, Colors.white, 0.72),
                  shadows: brilloTitulo)),
          SizedBox(height: 2 * k),
          RepaintBoundary(
            child: Text(l.h.cancion.artista.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontFamily: 'Righteous',
                    fontSize: 13 * k,
                    letterSpacing: 3.5 * k,
                    color: Color.lerp(n1, Colors.white, 0.6),
                    shadows: [Shadow(color: n1, blurRadius: 10 * k)])),
          ),
          SizedBox(height: 12 * k),
          Expanded(flex: 5, child: _letra(l, brillo: n1)),
        ]),
      ),
    ]);
  }
}

class _PintorLadrillos extends CustomPainter {
  const _PintorLadrillos(this.base);
  final Color base;

  @override
  void paint(Canvas canvas, Size s) {
    canvas.drawRect(Offset.zero & s, Paint()..color = Color.lerp(base, Colors.black, 0.45)!);
    final alto = math.max(10.0, s.width / 15);
    final ancho = alto * 2.3;
    final azar = math.Random(11);
    final p = Paint();
    var fila = 0;
    for (var y = 0.0; y < s.height; y += alto) {
      final desfase = fila.isOdd ? -ancho / 2 : 0.0;
      for (var x = desfase; x < s.width; x += ancho) {
        p.color = Color.lerp(base, Colors.black, azar.nextDouble() * 0.35)!;
        canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(x + 1.5, y + 1.5, ancho - 3, alto - 3), const Radius.circular(1.5)), p);
      }
      fila++;
    }
  }

  @override
  bool shouldRepaint(_PintorLadrillos old) => old.base != base;
}

class _PintorTuboNeon extends CustomPainter {
  const _PintorTuboNeon(this.color, this.k);
  final Color color;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final r = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(30 * k));
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16 * k
      ..color = color.withValues(alpha: 0.2)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 14 * k));
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6 * k
      ..color = color.withValues(alpha: 0.6)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * k));
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * k
      ..color = Color.lerp(color, Colors.white, 0.7)!);
    // los soportes que sujetan el tubo a la pared
    final soporte = Paint()..color = const Color(0xFF3A3D45);
    for (final f in [0.2, 0.8]) {
      canvas.drawRect(Rect.fromCenter(center: Offset(s.width * f, 0), width: 6 * k, height: 10 * k), soporte);
      canvas.drawRect(Rect.fromCenter(center: Offset(s.width * f, s.height), width: 6 * k, height: 10 * k), soporte);
    }
  }

  @override
  bool shouldRepaint(_PintorTuboNeon old) => old.color != color || old.k != k;
}

// ============================================================ cristal

class _DisenoCristal extends StatelessWidget {
  const _DisenoCristal(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    final t = l.tm;
    Widget mancha(Color color, double x, double y, double lado) => Align(
          alignment: Alignment(x, y),
          child: IgnorePointer(
            child: Container(
              width: lado,
              height: lado,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0)]),
              ),
            ),
          ),
        );
    final segundos = (l.ms / 1000).floor();
    return Stack(fit: StackFit.expand, children: [
      _Fondo(c.fondo, vertical: false),
      if (l.url.isNotEmpty && !l.ligero)
        RepaintBoundary(
          child: Opacity(
            opacity: 0.75,
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
              child: Transform.scale(scale: 1.5, child: Portada(url: l.url, lado: l.ancho, alto: l.alto, radio: 0)),
            ),
          ),
        ),
      // manchas de color que flotan detrás del vidrio
      RepaintBoundary(
        child: Stack(fit: StackFit.expand, children: [
          mancha(c.acento, -0.9 + 0.25 * math.sin(t * 0.35), -0.55 + 0.15 * math.cos(t * 0.3), l.ancho * 0.9),
          mancha(_girarTono(c.acento, 60), 0.95 + 0.2 * math.cos(t * 0.28), 0.35 + 0.2 * math.sin(t * 0.33), l.ancho * 0.8),
        ]),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(24 * k, l.arriba, 24 * k, l.abajo),
        child: Column(children: [
          if (l.conTexto)
            Padding(
              padding: EdgeInsets.only(bottom: 12 * k),
              child: _Rotulo(
                l: l,
                estilo: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w700, fontSize: 14.5 * k, color: Colors.white),
                decoracion: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(30 * k),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.4), width: 1 * k),
                ),
              ),
            ),
          Expanded(
            flex: 7,
            child: LayoutBuilder(builder: (_, caja) {
              // la carátula ocupa lo que dejen los textos y la barra de la tarjeta
              final lado = math.max(0.0, math.min(caja.maxWidth - 32 * k, caja.maxHeight - 150 * k));
              if (lado < 8) return const SizedBox.shrink();
              // la tarjeta nunca más angosta de lo que piden el título y los tiempos
              final anchoTarjeta = math.min(caja.maxWidth, math.max(lado + 32 * k, 170 * k));
              return Center(
                child: SizedBox(
                  width: anchoTarjeta,
                  child: Stack(children: [
                    Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _PintorVidrio(c.acento, k)))),
                    Padding(
                      padding: EdgeInsets.fromLTRB(16 * k, 16 * k, 16 * k, 14 * k),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20 * k),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 22 * k, offset: Offset(0, 10 * k))],
                          ),
                          child: RepaintBoundary(child: Portada(url: l.url, lado: lado, radio: 20 * k)),
                        ),
                        SizedBox(height: 12 * k),
                        RepaintBoundary(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(l.h.cancion.titulo,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w800, fontSize: 19 * k, color: Colors.white)),
                            Text(l.h.cancion.artista,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5 * k, color: Colors.white.withValues(alpha: 0.72))),
                          ]),
                        ),
                        SizedBox(height: 10 * k),
                        // la barra del fragmento, como un reproductor
                        SizedBox(
                          height: 4 * k,
                          child: LayoutBuilder(
                            builder: (_, b) => Stack(children: [
                              Container(
                                decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(2 * k)),
                              ),
                              Container(
                                width: b.maxWidth * l.avance,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(2 * k),
                                  boxShadow: [BoxShadow(color: c.acento.withValues(alpha: 0.8), blurRadius: 8 * k)],
                                ),
                              ),
                            ]),
                          ),
                        ),
                        SizedBox(height: 5 * k),
                        Row(children: [
                          Text('0:${segundos.toString().padLeft(2, '0')}',
                              style: TextStyle(fontSize: 11 * k, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.7))),
                          const Spacer(),
                          Text('0:${l.h.largo.inSeconds.toString().padLeft(2, '0')}',
                              style: TextStyle(fontSize: 11 * k, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.7))),
                        ]),
                      ]),
                    ),
                  ]),
                ),
              );
            }),
          ),
          SizedBox(height: 14 * k),
          Expanded(flex: 4, child: _letra(l)),
        ]),
      ),
    ]);
  }
}

/// La tarjeta de vidrio esmerilado: relleno lechoso, un brillo arriba y el borde que se enciende.
class _PintorVidrio extends CustomPainter {
  const _PintorVidrio(this.acento, this.k);
  final Color acento;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final rect = Offset.zero & s;
    final r = RRect.fromRectAndRadius(rect, Radius.circular(30 * k));
    canvas.drawRRect(r.shift(Offset(0, 14 * k)), Paint()
      ..color = Colors.black.withValues(alpha: 0.22)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 24 * k));
    canvas.drawRRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.white.withValues(alpha: 0.24), Colors.white.withValues(alpha: 0.08), Colors.white.withValues(alpha: 0.14)],
          ).createShader(rect));
    canvas.drawRRect(
        r.deflate(0.6 * k),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3 * k
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.white.withValues(alpha: 0.75), Colors.white.withValues(alpha: 0.08), acento.withValues(alpha: 0.6)],
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_PintorVidrio old) => old.acento != acento || old.k != k;
}

// ============================================================ polaroid

class _DisenoPolaroid extends StatelessWidget {
  const _DisenoPolaroid(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    const tintaPapel = Color(0xFF2B2620);
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(child: CustomPaint(painter: _PintorCorcho(l.colores.fondo))),
      Padding(
        padding: EdgeInsets.fromLTRB(22 * k, l.arriba, 22 * k, l.abajo),
        child: Column(children: [
          Expanded(
            flex: 7,
            child: LayoutBuilder(builder: (_, caja) {
              final w = math.max(0.0, math.min(caja.maxWidth * 0.8, caja.maxHeight / 1.34));
              if (w < 10) return const SizedBox.shrink();
              final foto = w * 0.88;
              return Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                Transform.rotate(
                  angle: -0.06 + (l.animar ? 0.008 * math.sin(l.tm * 0.9) : 0),
                  child: RepaintBoundary(
                    child: Stack(clipBehavior: Clip.none, children: [
                      Container(
                        width: w,
                        padding: EdgeInsets.fromLTRB(w * 0.06, w * 0.06, w * 0.06, w * 0.04),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFBFAF6),
                          borderRadius: BorderRadius.circular(2 * k),
                          boxShadow: [
                            BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 18 * k, offset: Offset(4 * k, 10 * k)),
                          ],
                        ),
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Container(
                            decoration: BoxDecoration(border: Border.all(color: Colors.black.withValues(alpha: 0.12), width: 0.6)),
                            child: Portada(url: l.url, lado: foto, radio: 0),
                          ),
                          SizedBox(height: w * 0.035),
                          Text(l.h.cancion.titulo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontFamily: 'CaveatBrush', fontSize: w * 0.095, color: tintaPapel, height: 1.1)),
                          Text(l.h.cancion.artista,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontFamily: 'CaveatBrush', fontSize: w * 0.065, color: tintaPapel.withValues(alpha: 0.6))),
                        ]),
                      ),
                      // la cinta que la pega al corcho
                      Positioned(
                        top: -w * 0.045,
                        left: w * 0.32,
                        child: Transform.rotate(
                          angle: 0.05,
                          child: Container(
                            width: w * 0.36,
                            height: w * 0.09,
                            decoration: BoxDecoration(
                              color: Color.lerp(l.colores.acento, Colors.white, 0.35)!.withValues(alpha: 0.72),
                              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 3 * k)],
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
                // el texto, en un papelito amarillo en la esquina
                if (l.conTexto)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: caja.maxWidth * 0.5),
                      child: _Rotulo(
                        l: l,
                        angulo: 0.09,
                        lineas: 3,
                        padding: EdgeInsets.fromLTRB(12 * k, 10 * k, 12 * k, 12 * k),
                        estilo: TextStyle(fontFamily: 'CaveatBrush', fontSize: 20 * k, color: tintaPapel, height: 1.05),
                        decoracion: BoxDecoration(
                          color: const Color(0xFFFFE57A),
                          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 8 * k, offset: Offset(2 * k, 5 * k))],
                        ),
                      ),
                    ),
                  ),
              ]);
            }),
          ),
          SizedBox(height: 16 * k),
          // la letra, escrita en una tira de papel
          Expanded(
            flex: 4,
            child: Transform.rotate(
              angle: 0.012,
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(horizontal: 14 * k, vertical: 8 * k),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFDF7),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 10 * k, offset: Offset(0, 4 * k))],
                ),
                child: _letra(l, tinta: tintaPapel, fuente: 'CaveatBrush', peso: FontWeight.w400, escala: 1.12, acento: l.colores.acento),
              ),
            ),
          ),
        ]),
      ),
    ]);
  }
}

class _PintorCorcho extends CustomPainter {
  const _PintorCorcho(this.colores);
  final List<Color> colores;

  @override
  void paint(Canvas canvas, Size s) {
    final rect = Offset.zero & s;
    canvas.drawRect(
        rect, Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colores).createShader(rect));
    final azar = math.Random(5);
    final p = Paint();
    final cuantos = (s.width * s.height / 260).clamp(200, 2600).toInt();
    final base = math.max(0.6, s.width / 330);
    for (var i = 0; i < cuantos; i++) {
      final claro = azar.nextDouble() < 0.4;
      p.color = (claro ? const Color(0xFFE2BA8A) : const Color(0xFF4A2F1A)).withValues(alpha: 0.18 + azar.nextDouble() * 0.3);
      canvas.drawCircle(Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height), base * (0.4 + azar.nextDouble() * 1.3), p);
    }
    // viñeta suave
    canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)], stops: const [0.55, 1])
              .createShader(rect));
  }

  @override
  bool shouldRepaint(_PintorCorcho old) => !listEquals(old.colores, colores);
}

// ============================================================ ecualizador

class _DisenoEcualizador extends StatelessWidget {
  const _DisenoEcualizador(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    final s = (l.ms / 1000).floor();
    return Stack(fit: StackFit.expand, children: [
      _Fondo(c.fondo),
      RepaintBoundary(child: CustomPaint(painter: _PintorRejilla(c.acento, k))),
      Padding(
        padding: EdgeInsets.fromLTRB(26 * k, l.arriba, 26 * k, l.abajo),
        child: Column(children: [
          if (l.conTexto)
            Padding(
              padding: EdgeInsets.only(bottom: 12 * k),
              child: _Rotulo(
                l: l,
                estilo: TextStyle(fontSize: 14 * k, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.2 * k),
                decoracion: BoxDecoration(
                  color: c.acento.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6 * k),
                  border: Border.all(color: c.acento.withValues(alpha: 0.7), width: 1.2 * k),
                ),
              ),
            ),
          Expanded(
            flex: 5,
            child: _cuadrado(
              maximo: l.ancho * 0.58,
              hijo: (lado) => DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14 * k),
                  boxShadow: [BoxShadow(color: c.acento.withValues(alpha: 0.35 + 0.25 * l.golpe), blurRadius: 34 * k, spreadRadius: 2 * k)],
                ),
                child: RepaintBoundary(child: Portada(url: l.url, lado: lado, radio: 14 * k)),
              ),
            ),
          ),
          SizedBox(height: 10 * k),
          SizedBox(
            height: 92 * k,
            width: double.infinity,
            child: CustomPaint(painter: _PintorEcualizador(t: l.tm, color: c.acento, k: k)),
          ),
          SizedBox(height: 6 * k),
          RepaintBoundary(
            child: Text(l.h.cancion.titulo.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: _blanca(40 * k, peso: FontWeight.w400, fuente: 'BebasNeue', espacio: 1.5 * k, alto: 1.0)),
          ),
          Row(children: [
            Expanded(
              child: Text(l.h.cancion.artista,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: _blanca(13 * k, peso: FontWeight.w700, alfa: 0.7)),
            ),
            Text('0:${s.toString().padLeft(2, '0')} / 0:${l.h.largo.inSeconds}',
                style: TextStyle(
                    fontSize: 12 * k,
                    fontWeight: FontWeight.w800,
                    color: c.acento,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
          SizedBox(height: 10 * k),
          Expanded(flex: 4, child: _letra(l)),
        ]),
      ),
    ]);
  }
}

class _PintorRejilla extends CustomPainter {
  const _PintorRejilla(this.color, this.k);
  final Color color;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = color.withValues(alpha: 0.05)
      ..strokeWidth = 1;
    final paso = 26 * k;
    for (var y = paso; y < s.height; y += paso) {
      canvas.drawLine(Offset(0, y), Offset(s.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_PintorRejilla old) => old.color != color || old.k != k;
}

/// Cuánto sube la barra [i] de [n] en el segundo [t]: varias ondas + el golpe del bombo en los graves.
double nivelEcualizador(int i, int n, double t) {
  final x = n <= 1 ? 0.0 : i / (n - 1);
  final golpe = math.pow(1 - ((t * 125 / 60) % 1), 3).toDouble();
  final base = 0.3 + 0.2 * math.sin(t * 3.1 + i * 0.55) + 0.14 * math.sin(t * 5.7 + i * 1.3) + 0.09 * math.sin(t * 9.3 + i * 2.1);
  final graves = golpe * 0.55 * math.pow(1 - x, 1.5);
  final agudos = 0.12 * x * (0.5 + 0.5 * math.sin(t * 13 + i));
  return (base * (0.62 + 0.38 * (1 - x)) + graves + agudos).clamp(0.06, 1.0).toDouble();
}

class _PintorEcualizador extends CustomPainter {
  const _PintorEcualizador({required this.t, required this.color, required this.k});
  final double t;
  final Color color;
  final double k;

  static const _n = 26;

  @override
  void paint(Canvas canvas, Size s) {
    final suelo = s.height * 0.74;
    final paso = s.width / _n;
    final ancho = paso * 0.62;
    final otro = _vivo(_girarTono(color, 55), s: 0.6);
    final barra = Paint();
    final reflejo = Paint();
    final tapa = Paint()..color = Colors.white.withValues(alpha: 0.9);
    for (var i = 0; i < _n; i++) {
      final v = nivelEcualizador(i, _n, t);
      final pico = [v, nivelEcualizador(i, _n, t - 0.12) * 0.96, nivelEcualizador(i, _n, t - 0.24) * 0.9]
          .reduce(math.max);
      final x = i * paso + (paso - ancho) / 2;
      final alto = v * suelo * 0.94;
      final col = Color.lerp(color, otro, i / (_n - 1))!;
      final r = Rect.fromLTWH(x, suelo - alto, ancho, alto);
      barra.shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter,
          colors: [col, Color.lerp(col, Colors.white, 0.45)!]).createShader(r);
      canvas.drawRRect(RRect.fromRectAndCorners(r, topLeft: Radius.circular(ancho / 2), topRight: Radius.circular(ancho / 2)), barra);
      // el reflejo en el suelo brillante
      final rr = Rect.fromLTWH(x, suelo + 2 * k, ancho, math.min(alto * 0.35, s.height - suelo - 2 * k));
      reflejo.shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [col.withValues(alpha: 0.32), col.withValues(alpha: 0)]).createShader(rr);
      canvas.drawRect(rr, reflejo);
      // la tapita que cae despacio
      final yp = suelo - pico * suelo * 0.94 - 4 * k;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, yp, ancho, 2.2 * k), Radius.circular(k)), tapa);
    }
  }

  @override
  bool shouldRepaint(_PintorEcualizador old) => old.t != t || old.color != color || old.k != k;
}

// ============================================================ cassette

class _DisenoCassette extends StatelessWidget {
  const _DisenoCassette(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    return Stack(fit: StackFit.expand, children: [
      _Fondo(c.fondo),
      RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
                center: const Alignment(0, -0.25), radius: 0.85, colors: [c.acento.withValues(alpha: 0.16), Colors.transparent]),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(20 * k, l.arriba, 20 * k, l.abajo),
        child: Column(children: [
          if (l.conTexto)
            Padding(
              padding: EdgeInsets.only(bottom: 14 * k),
              child: _Rotulo(
                l: l,
                angulo: -0.035,
                estilo: TextStyle(fontFamily: 'PermanentMarker', fontSize: 16 * k, color: const Color(0xFF26211B), height: 1.15),
                decoracion: BoxDecoration(
                  color: const Color(0xFFEDE3CB),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 6 * k, offset: Offset(0, 3 * k))],
                ),
              ),
            ),
          Expanded(
            flex: 6,
            child: LayoutBuilder(builder: (_, caja) {
              final w = math.max(0.0, math.min(caja.maxWidth, caja.maxHeight / 0.64));
              if (w < 20) return const SizedBox.shrink();
              final h = w * 0.64;
              final g = _GeometriaCassette(w, h);
              return Center(
                child: SizedBox(
                  width: w,
                  height: h,
                  child: Stack(children: [
                    RepaintBoundary(child: CustomPaint(size: Size(w, h), painter: _PintorCassette(c.acento))),
                    // los carretes giran y la cinta pasa de uno a otro
                    Positioned.fromRect(
                      rect: g.ventana,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(g.ventana.height * 0.5),
                        child: CustomPaint(painter: _PintorCarretes(giro: l.tm * 2 * math.pi * 0.8, avance: l.avance, k: k)),
                      ),
                    ),
                    // lo escrito en la etiqueta
                    Positioned(
                      left: g.etiqueta.left + w * 0.03,
                      right: w - g.etiqueta.right + w * 0.03,
                      top: g.etiqueta.top + h * 0.035,
                      height: g.ventana.top - g.etiqueta.top - h * 0.05,
                      child: RepaintBoundary(
                        child: Row(children: [
                          Container(
                            width: w * 0.055,
                            alignment: Alignment.center,
                            child: Text('A',
                                style: TextStyle(fontSize: w * 0.06, fontWeight: FontWeight.w900, color: const Color(0xFF26211B))),
                          ),
                          SizedBox(width: w * 0.015),
                          AspectRatio(aspectRatio: 1, child: LayoutBuilder(builder: (_, b) => Portada(url: l.url, lado: b.maxWidth, radio: 2))),
                          SizedBox(width: w * 0.025),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(maxWidth: w * 0.62),
                                    child: Text(l.h.cancion.titulo,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontFamily: 'PermanentMarker', fontSize: w * 0.058, color: const Color(0xFF1F3A8A), height: 1.15)),
                                  ),
                                ),
                              ),
                              Text(l.h.cancion.artista,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: w * 0.032, fontWeight: FontWeight.w700, color: const Color(0xFF26211B).withValues(alpha: 0.7))),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                  ]),
                ),
              );
            }),
          ),
          SizedBox(height: 14 * k),
          Expanded(flex: 5, child: _letra(l)),
        ]),
      ),
    ]);
  }
}

/// Dónde va cada parte del cassette (las comparten el dibujo quieto y lo que se mueve).
class _GeometriaCassette {
  _GeometriaCassette(this.w, this.h)
      : etiqueta = Rect.fromLTWH(w * 0.075, h * 0.08, w * 0.85, h * 0.6),
        ventana = Rect.fromLTWH(w * 0.25, h * 0.4, w * 0.5, h * 0.2);
  final double w;
  final double h;
  final Rect etiqueta;
  final Rect ventana;
}

class _PintorCassette extends CustomPainter {
  const _PintorCassette(this.acento);
  final Color acento;

  @override
  void paint(Canvas canvas, Size s) {
    final g = _GeometriaCassette(s.width, s.height);
    final w = s.width;
    final h = s.height;
    final cuerpo = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(w * 0.035));
    canvas.drawRRect(cuerpo.shift(Offset(0, h * 0.04)), Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.03));
    canvas.drawRRect(
        cuerpo,
        Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0xFF3A3742), Color(0xFF24222A), Color(0xFF1A181F)]).createShader(Offset.zero & s));
    canvas.drawRRect(cuerpo.deflate(w * 0.012), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.004
      ..color = Colors.white.withValues(alpha: 0.08));
    // tornillos
    final tornillo = Paint()..color = const Color(0xFF8C8F98);
    final ranura = Paint()
      ..color = const Color(0xFF3A3C42)
      ..strokeWidth = w * 0.004;
    for (final o in [Offset(w * 0.035, h * 0.055), Offset(w * 0.965, h * 0.055), Offset(w * 0.035, h * 0.945), Offset(w * 0.965, h * 0.945),
      Offset(w * 0.5, h * 0.9)]) {
      canvas.drawCircle(o, w * 0.013, tornillo);
      canvas.drawLine(o - Offset(w * 0.008, 0), o + Offset(w * 0.008, 0), ranura);
    }
    // la etiqueta de papel con sus franjas
    final et = RRect.fromRectAndRadius(g.etiqueta, Radius.circular(w * 0.012));
    canvas.drawRRect(et, Paint()..color = const Color(0xFFF2E8D5));
    canvas.save();
    canvas.clipRRect(et);
    final franja = g.etiqueta.top + g.etiqueta.height * 0.5;
    canvas.drawRect(Rect.fromLTWH(g.etiqueta.left, franja, g.etiqueta.width, g.etiqueta.height * 0.13), Paint()..color = acento);
    canvas.drawRect(Rect.fromLTWH(g.etiqueta.left, franja + g.etiqueta.height * 0.13, g.etiqueta.width, g.etiqueta.height * 0.07),
        Paint()..color = _girarTono(acento, 35));
    // renglones para escribir
    final renglon = Paint()
      ..color = const Color(0xFF26211B).withValues(alpha: 0.12)
      ..strokeWidth = w * 0.003;
    canvas.drawLine(Offset(g.etiqueta.left + w * 0.03, franja - h * 0.02), Offset(g.etiqueta.right - w * 0.03, franja - h * 0.02), renglon);
    canvas.restore();
    // la ventana (oscura y algo transparente) por donde se ven los carretes
    final ventana = RRect.fromRectAndRadius(g.ventana.inflate(w * 0.012), Radius.circular(g.ventana.height * 0.6));
    canvas.drawRRect(ventana, Paint()..color = const Color(0xFF15141A));
    // abajo, la parte por donde pasa la cinta
    final base = Path()
      ..moveTo(w * 0.2, h)
      ..lineTo(w * 0.26, h * 0.76)
      ..lineTo(w * 0.74, h * 0.76)
      ..lineTo(w * 0.8, h)
      ..close();
    canvas.drawPath(base, Paint()..color = const Color(0xFF2C2A33));
    final hueco = Paint()..color = const Color(0xFF0D0C10);
    for (final x in [0.33, 0.67]) {
      canvas.drawCircle(Offset(w * x, h * 0.87), w * 0.018, hueco);
    }
    for (final x in [0.44, 0.56]) {
      canvas.drawRect(Rect.fromCenter(center: Offset(w * x, h * 0.88), width: w * 0.03, height: w * 0.03), hueco);
    }
  }

  @override
  bool shouldRepaint(_PintorCassette old) => old.acento != acento;
}

class _PintorCarretes extends CustomPainter {
  const _PintorCarretes({required this.giro, required this.avance, required this.k});
  final double giro;
  final double avance;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final r = s.height * 0.3;
    final cinta = 0.2 + 0.6 * avance;
    final centros = [Offset(s.width * 0.2, s.height / 2), Offset(s.width * 0.8, s.height / 2)];
    final rollo = [r * (1.2 + 1.6 * (1 - cinta)), r * (1.2 + 1.6 * cinta)];
    // la cinta tensa entre los dos rollos
    canvas.drawRect(Rect.fromLTRB(centros[0].dx, s.height * 0.86, centros[1].dx, s.height * 0.92),
        Paint()..color = const Color(0xFF3B2A20));
    for (var i = 0; i < 2; i++) {
      final o = centros[i];
      canvas.drawCircle(
          o,
          rollo[i],
          Paint()
            ..shader = const RadialGradient(colors: [Color(0xFF5A3F2E), Color(0xFF3B2A20), Color(0xFF2A1E17)], stops: [0.3, 0.8, 1])
                .createShader(Rect.fromCircle(center: o, radius: rollo[i])));
      // el cubo blanco con sus dientes
      canvas.drawCircle(o, r, Paint()..color = const Color(0xFFF1F1F3));
      canvas.drawCircle(o, r * 0.55, Paint()..color = const Color(0xFF1B1A20));
      final diente = Paint()..color = const Color(0xFFF1F1F3);
      for (var d = 0; d < 6; d++) {
        final a = giro * (i == 0 ? 1.0 : 1.35) + d * math.pi / 3;
        canvas.save();
        canvas.translate(o.dx, o.dy);
        canvas.rotate(a);
        canvas.drawRect(Rect.fromLTWH(r * 0.3, -r * 0.09, r * 0.3, r * 0.18), diente);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_PintorCarretes old) => old.giro != giro || old.avance != avance || old.k != k;
}

// ============================================================ minimal

class _DisenoMinimal extends StatelessWidget {
  const _DisenoMinimal(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final acento = l.colores.acento;
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(color: l.colores.fondo.first),
      Padding(
        padding: EdgeInsets.fromLTRB(32 * k, l.arriba + 14 * k, 32 * k, l.abajo + 6 * k),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          RepaintBoundary(
            child: Row(children: [
              Portada(url: l.url, lado: 54 * k, radio: 3 * k),
              SizedBox(width: 14 * k),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.h.cancion.titulo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15 * k, fontWeight: FontWeight.w800, color: _tinta, letterSpacing: -0.2)),
                  SizedBox(height: 2 * k),
                  Text(l.h.cancion.artista,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13 * k, fontWeight: FontWeight.w500, color: _tinta.withValues(alpha: 0.55))),
                ]),
              ),
            ]),
          ),
          SizedBox(height: 18 * k),
          // el único color: lo que va del fragmento
          SizedBox(
            height: 2 * k,
            child: LayoutBuilder(
              builder: (_, b) => Stack(children: [
                Container(color: _tinta.withValues(alpha: 0.1)),
                Container(width: b.maxWidth * l.avance, color: acento),
              ]),
            ),
          ),
          Expanded(child: _letra(l, tinta: _tinta, izquierda: true, escala: 1.5, peso: FontWeight.w800, acento: acento)),
          if (l.conTexto)
            RepaintBoundary(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(width: 3 * k, height: 22 * k, margin: EdgeInsets.only(right: 10 * k, top: 2 * k), color: acento),
                Expanded(
                  child: Text('${l.h.emoji ?? ''}${l.h.emoji != null && l.h.texto.isNotEmpty ? '  ' : ''}${l.h.texto}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 17 * k, fontWeight: FontWeight.w500, color: _tinta.withValues(alpha: 0.75), height: 1.3)),
                ),
              ]),
            ),
        ]),
      ),
      _VeloLectura(arriba: 104 * k, abajo: 150 * k + (l.h.etiquetas.isNotEmpty ? 40 * k : 0), fuerza: 0.75),
    ]);
  }
}

// ============================================================ holograma

class _DisenoHolograma extends StatelessWidget {
  const _DisenoHolograma(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final t = l.tm;
    return Stack(fit: StackFit.expand, children: [
      _Fondo(l.colores.fondo, vertical: false),
      CustomPaint(painter: _PintorTornasol(t: t, k: k)),
      Padding(
        padding: EdgeInsets.fromLTRB(26 * k, l.arriba, 26 * k, l.abajo),
        child: Column(children: [
          if (l.conTexto)
            Padding(
              padding: EdgeInsets.only(bottom: 12 * k),
              child: _Rotulo(
                l: l,
                estilo: TextStyle(fontSize: 14.5 * k, fontWeight: FontWeight.w800, color: const Color(0xFF1B1530)),
                decoracion: BoxDecoration(
                  borderRadius: BorderRadius.circular(30 * k),
                  gradient: const LinearGradient(colors: [Color(0xFFFFB8EC), Color(0xFFB8E4FF), Color(0xFFC9FFD8), Color(0xFFFFF4B0)]),
                  boxShadow: [BoxShadow(color: Colors.white.withValues(alpha: 0.35), blurRadius: 14 * k)],
                ),
              ),
            ),
          Expanded(
            flex: 6,
            child: _cuadrado(
              maximo: l.ancho * 0.62,
              hijo: (lado) => Stack(children: [
                // el borde de lámina tornasol que gira
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24 * k),
                      gradient: SweepGradient(
                        colors: const [Color(0xFFFF9AE6), Color(0xFF9AD8FF), Color(0xFFB9FFCF), Color(0xFFFFF59A), Color(0xFFC7A6FF), Color(0xFFFF9AE6)],
                        transform: GradientRotation(t * 0.9),
                      ),
                      boxShadow: [BoxShadow(color: const Color(0xFFB8A4FF).withValues(alpha: 0.5), blurRadius: 30 * k)],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(3.5 * k),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(21 * k),
                    child: Stack(fit: StackFit.expand, children: [
                      RepaintBoundary(child: Portada(url: l.url, lado: lado - 7 * k, radio: 0)),
                      // el destello que cruza la lámina
                      IgnorePointer(
                        child: Transform.translate(
                          offset: Offset(lado * (((t * 0.22) % 1) * 3 - 1.5), 0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: const Alignment(-1, -0.4),
                                end: const Alignment(1, 0.4),
                                colors: [Colors.transparent, Colors.white.withValues(alpha: 0.38), Colors.transparent],
                                stops: const [0.35, 0.5, 0.65],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          SizedBox(height: 18 * k),
          RepaintBoundary(
            child: Column(children: [
              Text(l.h.cancion.titulo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontFamily: 'Audiowide',
                      fontSize: 24 * k,
                      color: Colors.white,
                      shadows: [Shadow(color: const Color(0xFF7C5CFF).withValues(alpha: 0.9), blurRadius: 16 * k)])),
              SizedBox(height: 3 * k),
              Text(l.h.cancion.artista,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: _blanca(14 * k, peso: FontWeight.w700, alfa: 0.78)),
            ]),
          ),
          SizedBox(height: 12 * k),
          Expanded(flex: 5, child: _letra(l)),
        ]),
      ),
    ]);
  }
}

/// La lámina tornasol: un degradado de arcoíris pastel que gira, una franja de luz y destellos.
class _PintorTornasol extends CustomPainter {
  const _PintorTornasol({required this.t, required this.k});
  final double t;
  final double k;

  static const _arcoiris = [
    Color(0xFFFF9AE6), Color(0xFF9AD8FF), Color(0xFFB9FFCF), Color(0xFFFFF59A), Color(0xFFC7A6FF), Color(0xFFFF9AE6),
  ];

  @override
  void paint(Canvas canvas, Size s) {
    final rect = Offset.zero & s;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [for (final c in _arcoiris) c.withValues(alpha: 0.42)],
            transform: GradientRotation(t * 0.25),
          ).createShader(rect));
    // la franja de luz que pasa cada pocos segundos
    final f = ((t * 0.16) % 1) * 2.4 - 0.7;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.transparent, Colors.white.withValues(alpha: 0.22), Colors.transparent],
            stops: [(f - 0.12).clamp(0.0, 1.0), f.clamp(0.0, 1.0), (f + 0.12).clamp(0.0, 1.0)],
          ).createShader(rect));
    // velo oscuro abajo y arriba: la letra y los controles siempre se leen
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
            Colors.black.withValues(alpha: 0.32),
            Colors.transparent,
            Colors.black.withValues(alpha: 0.18),
            Colors.black.withValues(alpha: 0.5),
          ], stops: const [0, 0.25, 0.6, 1]).createShader(rect));
    // destellos de cuatro puntas
    final azar = math.Random(3);
    final p = Paint()..color = Colors.white;
    for (var i = 0; i < 14; i++) {
      final o = Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height);
      final brillo = (0.5 + 0.5 * math.sin(t * 2.2 + i * 1.7));
      final r = (3 + 6 * azar.nextDouble()) * k * brillo;
      if (r < 0.6) continue;
      p.color = Colors.white.withValues(alpha: 0.75 * brillo);
      final estrella = Path()
        ..moveTo(o.dx, o.dy - r)
        ..quadraticBezierTo(o.dx, o.dy, o.dx + r, o.dy)
        ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy + r)
        ..quadraticBezierTo(o.dx, o.dy, o.dx - r, o.dy)
        ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy - r)
        ..close();
      canvas.drawPath(estrella, p);
    }
  }

  @override
  bool shouldRepaint(_PintorTornasol old) => old.t != t || old.k != k;
}

// ============================================================ revista

const _meses = ['ENE', 'FEB', 'MAR', 'ABR', 'MAY', 'JUN', 'JUL', 'AGO', 'SEP', 'OCT', 'NOV', 'DIC'];

class _DisenoRevista extends StatelessWidget {
  const _DisenoRevista(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    final banda = c.fondo.last;
    final fecha = l.h.creado ?? DateTime.now();
    final numero = fecha.difference(DateTime(fecha.year)).inDays + 1;
    final altoFoto = l.alto * 0.62;
    final tieneTexto = l.h.texto.isNotEmpty;
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(color: banda),
      // la foto de portada a sangre, con un acercamiento muy lento
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: altoFoto,
        child: ClipRect(
          child: Transform.scale(
            scale: 1.04 + (l.animar ? 0.03 * math.sin(l.tm * 0.2) : 0),
            child: RepaintBoundary(
              child: l.url.isEmpty
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                            colors: [l.p.contraste, l.p.fondo, Color.lerp(l.p.acento, Colors.black, 0.3)!]),
                      ),
                    )
                  : Portada(url: l.url, lado: l.ancho, alto: altoFoto, radio: 0),
            ),
          ),
        ),
      ),
      // la foto se funde con la banda de abajo; arriba, sombra para la cabecera
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: altoFoto + 2,
        child: RepaintBoundary(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
                Colors.black.withValues(alpha: 0.5),
                Colors.transparent,
                banda.withValues(alpha: 0.35),
                banda,
              ], stops: const [0, 0.32, 0.7, 1]),
            ),
          ),
        ),
      ),
      // la cabecera
      Positioned(
        top: l.arriba - 6 * k,
        left: 20 * k,
        right: 20 * k,
        child: RepaintBoundary(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FittedBox(
              fit: BoxFit.fitWidth,
              child: Text('CAUDAL',
                  style: TextStyle(fontFamily: 'AbrilFatface', fontSize: 80, color: Colors.white, height: 1.0, letterSpacing: -1,
                      shadows: [Shadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 12)])),
            ),
            Container(height: 1.2 * k, color: Colors.white.withValues(alpha: 0.85), margin: EdgeInsets.only(top: 4 * k, bottom: 5 * k)),
            Row(children: [
              Flexible(
                child: Text('Nº $numero',
                    maxLines: 1, overflow: TextOverflow.clip, style: _blanca(10.5 * k, peso: FontWeight.w900, espacio: 1.5 * k)),
              ),
              Expanded(
                flex: 3,
                child: Text('${fecha.day} ${_meses[fecha.month - 1]} ${fecha.year}',
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    textAlign: TextAlign.center,
                    style: _blanca(10.5 * k, peso: FontWeight.w800, espacio: 1.5 * k)),
              ),
              Flexible(
                child: Text('EDICIÓN 24 H',
                    maxLines: 1, overflow: TextOverflow.clip, style: _blanca(10.5 * k, peso: FontWeight.w900, espacio: 1.5 * k)),
              ),
            ]),
          ]),
        ),
      ),
      // la insignia con el emoji, como un «¡nuevo!» de portada
      Positioned(
        right: 18 * k,
        top: altoFoto * 0.58,
        width: 78 * k,
        height: 78 * k,
        child: Transform.rotate(
          angle: l.animar ? l.tm * 0.25 : 0.2,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _PintorEstallido(c.acento),
              child: Center(
                child: Transform.rotate(
                  angle: l.animar ? -l.tm * 0.25 : -0.2,
                  child: Text(l.h.emoji ?? '♪',
                      style: TextStyle(fontSize: 30 * k, fontWeight: FontWeight.w900, color: const Color(0xFF15161A))),
                ),
              ),
            ),
          ),
        ),
      ),
      // titular, entradilla y dos columnas: la letra y lo que escribió
      Positioned(
        left: 22 * k,
        right: 22 * k,
        top: altoFoto * 0.8,
        bottom: l.abajo,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          RepaintBoundary(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.h.cancion.artista.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5 * k, fontWeight: FontWeight.w900, letterSpacing: 2.5 * k, color: _vivo(c.acento, s: 0.5))),
              SizedBox(height: 2 * k),
              Text(l.h.cancion.titulo,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _blanca(36 * k, peso: FontWeight.w400, fuente: 'DMSerifDisplay', alto: 1.0)),
            ]),
          ),
          Container(height: 1 * k, color: Colors.white.withValues(alpha: 0.35), margin: EdgeInsets.symmetric(vertical: 10 * k)),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                flex: tieneTexto ? 6 : 1,
                child: _letra(l, izquierda: true, escala: tieneTexto ? 0.72 : 0.9, fuente: 'DMSerifDisplay', peso: FontWeight.w400),
              ),
              if (tieneTexto) ...[
                Container(width: 1 * k, color: Colors.white.withValues(alpha: 0.3), margin: EdgeInsets.symmetric(horizontal: 12 * k)),
                Expanded(
                  flex: 4,
                  child: RepaintBoundary(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Text('«${l.h.texto}»',
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontFamily: 'DMSerifDisplay',
                              fontSize: 17 * k,
                              fontStyle: FontStyle.italic,
                              height: 1.15,
                              color: Colors.white.withValues(alpha: 0.9))),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ]),
      ),
    ]);
  }
}

class _PintorEstallido extends CustomPainter {
  const _PintorEstallido(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    final r = s.shortestSide / 2;
    const puntas = 14;
    final p = Path();
    for (var i = 0; i < puntas * 2; i++) {
      final a = i * math.pi / puntas;
      final rr = i.isEven ? r : r * 0.8;
      final q = o + Offset(math.cos(a) * rr, math.sin(a) * rr);
      i == 0 ? p.moveTo(q.dx, q.dy) : p.lineTo(q.dx, q.dy);
    }
    p.close();
    canvas.drawShadow(p, Colors.black, 4, false);
    canvas.drawPath(p, Paint()..color = _vivo(color, s: 0.55, v: 1));
  }

  @override
  bool shouldRepaint(_PintorEstallido old) => old.color != color;
}

// ============================================================ ondas

class _DisenoOndas extends StatelessWidget {
  const _DisenoOndas(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(center: const Alignment(0, -0.3), radius: 1.1, colors: [c.fondo[1], c.fondo.first]),
          ),
        ),
      ),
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
                  color: c.acento.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(30 * k),
                ),
              ),
            ),
          Expanded(
            flex: 6,
            child: LayoutBuilder(builder: (_, caja) {
              final d = math.max(0.0, math.min(caja.maxWidth * 0.56, caja.maxHeight * 0.78));
              if (d < 8) return const SizedBox.shrink();
              final escala = 1 + 0.03 * l.golpe;
              return Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _PintorOndas(
                      t: l.tm,
                      radio: d / 2,
                      alcance: math.max(l.ancho, l.alto) * 0.7,
                      color: c.acento,
                      otro: _vivo(_girarTono(c.acento, -40), s: 0.6),
                      k: k,
                      animar: l.animar,
                    ),
                  ),
                ),
                Transform.scale(
                  scale: escala,
                  child: Container(
                    width: d,
                    height: d,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 3 * k),
                      boxShadow: [BoxShadow(color: c.acento.withValues(alpha: 0.55), blurRadius: 40 * k, spreadRadius: 4 * k)],
                    ),
                    child: RepaintBoundary(child: Portada(url: l.url, lado: d, circulo: true)),
                  ),
                ),
              ]);
            }),
          ),
          SizedBox(height: 14 * k),
          RepaintBoundary(
            child: Column(children: [
              Text(l.h.cancion.titulo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: _blanca(22 * k, peso: FontWeight.w900, espacio: -0.3)),
              Text(l.h.cancion.artista,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: _blanca(14 * k, peso: FontWeight.w600, alfa: 0.72)),
            ]),
          ),
          SizedBox(height: 10 * k),
          Expanded(flex: 5, child: _letra(l)),
        ]),
      ),
    ]);
  }
}

class _PintorOndas extends CustomPainter {
  const _PintorOndas({required this.t, required this.radio, required this.alcance, required this.color, required this.otro,
      required this.k, required this.animar});
  final double t;
  final double radio;
  final double alcance;
  final Color color;
  final Color otro;
  final double k;
  final bool animar;

  static const _n = 6;

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    final p = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < _n; i++) {
      final fase = ((animar ? t * 0.3 : 0.15) + i / _n) % 1;
      final r = radio + fase * (alcance - radio);
      final vida = math.pow(1 - fase, 1.6).toDouble();
      p
        ..strokeWidth = (0.8 + 3.2 * vida) * k
        ..color = Color.lerp(color, otro, fase)!.withValues(alpha: 0.6 * vida);
      canvas.drawCircle(o, r, p);
    }
    // un anillo de puntos que gira despacio pegado a la carátula
    final punto = Paint()..color = Colors.white.withValues(alpha: 0.55);
    const puntos = 48;
    for (var i = 0; i < puntos; i++) {
      final a = i * 2 * math.pi / puntos + (animar ? t * 0.2 : 0);
      final rr = radio * 1.14;
      canvas.drawCircle(o + Offset(math.cos(a) * rr, math.sin(a) * rr), (i % 4 == 0 ? 1.8 : 1.0) * k, punto);
    }
  }

  @override
  bool shouldRepaint(_PintorOndas old) =>
      old.t != t || old.radio != radio || old.alcance != alcance || old.color != color || old.k != k || old.animar != animar;
}

// ============================================================ el selector del creador

/// Un carrusel con la historia de verdad dibujada en pequeño con cada diseño (quieta: así no se
/// repinta nada mientras se elige). El elegido se agranda y se enciende.
class _SelectorDisenoHistoria extends StatelessWidget {
  const _SelectorDisenoHistoria({required this.historia, required this.paleta, required this.elegido, required this.alElegir});
  final Historia historia;
  final PaletaPortada? paleta;
  final String elegido;
  final ValueChanged<String> alElegir;

  static const _ancho = 78.0;
  static const _alto = _ancho * 16 / 9;

  @override
  Widget build(BuildContext context) {
    final claves = DisenosHistoria.ordenSelector;
    return SizedBox(
      height: _alto + 34,
      child: ListView.builder(
        key: const ValueKey('selector_disenos_historia'),
        scrollDirection: Axis.horizontal,
        itemCount: claves.length,
        itemExtent: _ancho + 14,
        padding: const EdgeInsets.only(top: 6),
        itemBuilder: (_, i) {
          final e = claves[i];
          final si = e == elegido;
          final acento = ColoresHistoria.de(e, paleta).acento;
          return Semantics(
            button: true,
            selected: si,
            label: 'Diseño ${ColoresHistoria.nombre(e)}',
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
                      border: Border.all(color: si ? Colors.white : Colors.white.withValues(alpha: 0.12), width: si ? 2.5 : 1),
                      boxShadow: [if (si) BoxShadow(color: acento.withValues(alpha: 0.6), blurRadius: 16)],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: RepaintBoundary(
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
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(ColoresHistoria.nombre(e),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, fontWeight: si ? FontWeight.w900 : FontWeight.w600, color: si ? C.texto : C.texto2)),
              ]),
            ),
          );
        },
      ),
    );
  }
}
