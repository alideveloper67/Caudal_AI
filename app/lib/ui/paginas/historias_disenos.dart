part of 'historias_ui.dart';

// ============================================================ los diseños con dibujo propio
//
// Los 10 diseños nuevos de las historias (vinilo, neón, cristal, polaroid, ecualizador, cassette,
// minimal, holograma, revista y ondas). Cada uno conserva su idea (el disco, la cinta, la foto, el
// trazo de luz…) pero todos comparten la misma retícula moderna:
//
//   · una sola familia (la de la app): título grande y apretado, artista más fino, etiquetas
//     pequeñas en mayúsculas;
//   · la carátula con esquinas de 22 y una sombra amplia y suave, sin marcos;
//   · el fondo, un degradado de los tonos de la carátula con un velo oscuro abajo y grano finísimo;
//   · lo que escribió la persona, en una tarjeta translúcida; la marca «Caudal», pequeña, abajo.
//
// Rendimiento (60 fps también en teléfonos sencillos): todo lo quieto (fondos, grano, la carátula,
// los textos) va dentro de un RepaintBoundary y sus pintores no piden repintarse; solo se repinta lo
// que se mueve (el disco, las barras, las ondas). Sin animaciones (o en las miniaturas del selector)
// todo queda quieto y sin desenfoques.

/// Ya no hay tipografías aparte: todos los diseños usan la letra de la app. Se conserva la llamada
/// (el lienzo y el creador la piden) para no tocar a quien la usa.
Future<void> cargarFuentesDisenos() async {}

const _tinta = Color(0xFF15161A);

Color _vivo(Color c, {double s = 0.7, double v = 1}) {
  final h = HSVColor.fromColor(c);
  return h.withSaturation(math.max(h.saturation, s)).withValue(math.max(h.value, v)).toColor();
}

/// El mismo tono con el brillo como mucho en [v] (para que el blanco siempre se lea encima).
Color _tope(Color c, double v) {
  final h = HSVColor.fromColor(c);
  return h.withValue(math.min(h.value, v)).toColor();
}

/// Un acento que se lee sobre papel claro.
Color _acentoSobreClaro(Color c) {
  final h = HSVColor.fromColor(c);
  return h.withSaturation(math.max(h.saturation, 0.55)).withValue(math.min(h.value, 0.62)).toColor();
}

Color _papelMinimal(PaletaPortada p) => Color.lerp(const Color(0xFFF6F5F2), p.fondo, 0.06)!;

/// El degradado de la carátula: tres tonos de su color dominante, de más claro arriba a casi negro
/// abajo (el título y la letra se leen siempre en blanco).
List<Color> _tonosCaratula(PaletaPortada p, {double luz = 1}) => [
      _tope(Color.lerp(p.fondo, p.acento, 0.24)!, 0.5 * luz),
      _tope(Color.lerp(p.fondo, p.contraste, 0.25)!, 0.32 * luz),
      _tope(Color.lerp(p.fondo, p.contraste, 0.6)!, 0.14),
    ];

/// Los colores de cada diseño nuevo (el acento tiñe el creador, el botón y las sombras).
ColoresHistoria _coloresDiseno(String estilo, PaletaPortada p) {
  const noche = Color(0xFF08070D);
  switch (estilo) {
    case 'neon':
      final n = _vivo(p.acento, s: 0.75);
      return ColoresHistoria([Color.lerp(noche, p.fondo, 0.38)!, Color.lerp(noche, p.fondo, 0.18)!, noche], n);
    case 'cristal':
      return ColoresHistoria(_tonosCaratula(p, luz: 1.15), p.acento);
    case 'polaroid':
      return ColoresHistoria(_tonosCaratula(p), _vivo(p.acento, s: 0.5, v: 0.9));
    case 'ecualizador':
      return ColoresHistoria(_tonosCaratula(p, luz: 0.8), _vivo(p.acento));
    case 'cassette':
      return ColoresHistoria(_tonosCaratula(p, luz: 0.9), _vivo(p.acento, s: 0.6));
    case 'minimal':
      final papel = _papelMinimal(p);
      return ColoresHistoria([papel, papel, papel], _acentoSobreClaro(p.acento));
    case 'holograma':
      const indigo = Color(0xFF241A4E);
      return ColoresHistoria([for (final c in _tonosCaratula(p)) Color.lerp(c, indigo, 0.45)!],
          Color.lerp(p.acento, const Color(0xFFB8A4FF), 0.5)!);
    case 'revista':
      return ColoresHistoria([_tope(p.fondo, 0.3), _tope(Color.lerp(p.fondo, Colors.black, 0.6)!, 0.14)], p.acento);
    case 'vinilo':
    case 'ondas':
    default:
      return ColoresHistoria(_tonosCaratula(p), p.acento);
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
  late final ColoresHistoria colores = ColoresHistoria.de(h.estilo, p);

  /// Lienzos diminutos (menos de 300 de alto): sin tarjeta, sin marca y el título en una línea.
  bool get compacto => alto < 300;

  /// El tiempo de lo que es solo adorno (sin animaciones se queda quieto).
  double get tm => animar ? ms / 1000.0 : 2.2;

  /// Cuánto va del fragmento (0..1).
  double get avance => (ms / math.max(1, h.largo.inMilliseconds)).clamp(0.0, 1.0);

  /// Arriba: las barras de progreso y quién es. Abajo: responder / «Visto por» y las etiquetas.
  double get arriba => 76 * k;
  double get abajo => (100 + (h.etiquetas.isNotEmpty ? 36 : 0)) * k;

  /// Golpe del bombo simulado (125 pulsaciones por minuto), de 1 a 0.
  double get golpe => animar ? math.pow(1 - ((ms / 480.0) % 1), 3).toDouble() : 0;

  /// «0:05 / 0:15».
  String get tiempo {
    final s = (ms / 1000).floor().clamp(0, 5999);
    String mmss(int x) => '${x ~/ 60}:${(x % 60).toString().padLeft(2, '0')}';
    return '${mmss(s)} / ${mmss(h.largo.inSeconds)}';
  }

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

// ============================================================ el estilo común

const _meses = ['ENE', 'FEB', 'MAR', 'ABR', 'MAY', 'JUN', 'JUL', 'AGO', 'SEP', 'OCT', 'NOV', 'DIC'];

String _fechaCorta(DateTime f) => '${f.day} ${_meses[f.month - 1]} ${f.year}';

TextStyle _estiloTitulo(double k, Color tinta, {double tam = 36}) =>
    TextStyle(fontSize: tam * k, fontWeight: FontWeight.w800, height: 1.05, letterSpacing: -0.5 * k, color: tinta);

TextStyle _estiloArtista(double k, Color tinta) =>
    TextStyle(fontSize: 17 * k, fontWeight: FontWeight.w500, height: 1.25, color: tinta.withValues(alpha: 0.75));

TextStyle _estiloEtiqueta(double k, Color tinta, {double alfa = 0.6}) => TextStyle(
    fontSize: 11 * k,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.2 * k,
    height: 1.2,
    color: tinta.withValues(alpha: alfa),
    fontFeatures: const [FontFeature.tabularFigures()]);

/// La sombra de todas las piezas: amplia, baja y suave.
List<BoxShadow> _sombraSuave(double k, {double alfa = 0.35}) =>
    [BoxShadow(color: Colors.black.withValues(alpha: alfa), blurRadius: 40 * k, offset: Offset(0, 18 * k))];

/// La letra viva con los colores de un diseño: sin resplandores, peso firme.
Widget _letra(_Lienzo l, {Color tinta = Colors.white, bool izquierda = false, double escala = 0.92, Color? acento}) =>
    _LetraViva(
      letra: l.h.letra,
      indice: lineaActiva(l.h.letra, l.ms),
      ms: l.ms,
      k: l.k,
      acento: acento ?? l.colores.acento,
      animar: l.animar,
      tinta: tinta,
      brillo: Colors.transparent,
      peso: FontWeight.w800,
      izquierda: izquierda,
      escala: escala,
    );

/// Un cuadrado lo más grande posible dentro de lo que quede (nunca desborda).
Widget _cuadrado({double maximo = double.infinity, Alignment alinear = Alignment.center, required Widget Function(double lado) hijo}) =>
    LayoutBuilder(
      builder: (_, c) {
        final lado = math.max(0.0, math.min(math.min(c.maxWidth, c.maxHeight), maximo));
        return Align(alignment: alinear, heightFactor: 1, child: SizedBox(width: lado, height: lado, child: lado < 4 ? null : hijo(lado)));
      },
    );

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

/// El fondo moderno: el degradado, el grano finísimo y el velo oscuro abajo (y arriba, apenas, para
/// las barras de progreso).
class _FondoModerno extends StatelessWidget {
  const _FondoModerno(this.l, {this.colores, this.velo = 1, this.grano = true});
  final _Lienzo l;
  final List<Color>? colores;
  final double velo;
  final bool grano;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        _Fondo(colores ?? l.colores.fondo),
        if (grano && !l.ligero) const RepaintBoundary(child: CustomPaint(painter: _PintorGranoFino())),
        if (velo > 0) _VeloLectura(arriba: l.arriba * 1.3, abajo: l.alto * 0.5, fuerza: velo),
      ]);
}

/// Grano de película finísimo (3,5 %): puntitos claros y oscuros, pintados una sola vez.
class _PintorGranoFino extends CustomPainter {
  const _PintorGranoFino();
  static const alfa = 0.035;

  @override
  void paint(Canvas canvas, Size s) {
    final azar = math.Random(11);
    final claros = Path();
    final oscuros = Path();
    final n = (s.width * s.height / 60).clamp(400, 40000).toInt();
    for (var i = 0; i < n; i++) {
      final r = Rect.fromLTWH(azar.nextDouble() * s.width, azar.nextDouble() * s.height, 1.1, 1.1);
      (i.isEven ? claros : oscuros).addRect(r);
    }
    canvas.drawPath(claros, Paint()..color = Colors.white.withValues(alpha: alfa));
    canvas.drawPath(oscuros, Paint()..color = Colors.black.withValues(alpha: alfa * 1.6));
  }

  @override
  bool shouldRepaint(_PintorGranoFino old) => false;
}

/// Sombra arriba y abajo para que las barras, los nombres, el pie y la letra se lean.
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
                        colors: [Colors.black.withValues(alpha: 0.28 * fuerza), Colors.transparent]),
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

/// La carátula: esquinas de 22 y la sombra amplia. Nada de marcos.
class _Caratula extends StatelessWidget {
  const _Caratula(this.l, {required this.lado, this.alfaSombra = 0.35});
  final _Lienzo l;
  final double lado;
  final double alfaSombra;
  static const radio = 22.0;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radio * l.k), boxShadow: _sombraSuave(l.k, alfa: alfaSombra)),
        child: RepaintBoundary(child: Portada(url: l.url, lado: lado, radio: radio * l.k, icono: Icons.music_note_rounded)),
      );
}

/// La etiqueta pequeña, el título grande y el artista.
class _Titulos extends StatelessWidget {
  const _Titulos(this.l, {this.etiqueta, this.tinta = Colors.white, this.izquierda = false, this.colorEtiqueta, this.tam = 36});
  final _Lienzo l;
  final String? etiqueta;
  final Color tinta;
  final bool izquierda;
  final Color? colorEtiqueta;
  final double tam;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final alinear = izquierda ? TextAlign.left : TextAlign.center;
    return RepaintBoundary(
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: izquierda ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            if (etiqueta != null && !l.compacto) ...[
              Text(etiqueta!.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: alinear,
                  style: _estiloEtiqueta(k, colorEtiqueta ?? tinta, alfa: colorEtiqueta != null ? 1 : 0.6)),
              SizedBox(height: 10 * k),
            ],
            Text(l.h.cancion.titulo,
                maxLines: l.compacto ? 1 : 2, overflow: TextOverflow.ellipsis, textAlign: alinear, style: _estiloTitulo(k, tinta, tam: tam)),
            SizedBox(height: 6 * k),
            Text(l.h.cancion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: alinear, style: _estiloArtista(k, tinta)),
          ],
        ),
      ),
    );
  }
}

/// Lo que escribió la persona: una tarjeta translúcida (blanco 10 %, desenfoque 20, esquinas 18).
class _TarjetaTexto extends StatelessWidget {
  const _TarjetaTexto(this.l, {this.tinta = Colors.white});
  final _Lienzo l;
  final Color tinta;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final h = l.h;
    final sobreClaro = tinta.computeLuminance() < 0.4;
    final radio = BorderRadius.circular(18 * k);
    final caja = Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 18 * k, vertical: 14 * k),
      decoration: BoxDecoration(
        color: sobreClaro ? tinta.withValues(alpha: 0.05) : Colors.white.withValues(alpha: 0.1),
        borderRadius: radio,
        border: Border.all(color: (sobreClaro ? tinta : Colors.white).withValues(alpha: 0.08), width: 1),
      ),
      child: Row(children: [
        if (h.emoji != null) Text(h.emoji!, style: TextStyle(fontSize: 24 * k, height: 1.1)),
        if (h.emoji != null && h.texto.isNotEmpty) SizedBox(width: 12 * k),
        if (h.texto.isNotEmpty)
          Expanded(
            child: Text(h.texto,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 21 * k, fontWeight: FontWeight.w700, height: 1.2, letterSpacing: -0.2 * k, color: tinta)),
          ),
      ]),
    );
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: radio,
        child: l.ligero || sobreClaro ? caja : BackdropFilter(filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20), child: caja),
      ),
    );
  }
}

/// La marca, pequeña y discreta.
Widget _marca(_Lienzo l, {Color tinta = Colors.white}) => l.compacto
    ? const SizedBox.shrink()
    : Padding(
        padding: EdgeInsets.only(top: 12 * l.k),
        child: Text('Caudal',
            maxLines: 1,
            style: TextStyle(fontSize: 12 * l.k, fontWeight: FontWeight.w800, letterSpacing: 0.2 * l.k, color: tinta.withValues(alpha: 0.42))),
      );

/// La retícula de todos: márgenes de 28, la tarjeta del texto arriba, la pieza del diseño, los
/// títulos, la letra y la marca.
class _Reticula extends StatelessWidget {
  const _Reticula(this.l,
      {required this.pieza,
      this.etiqueta,
      this.colorEtiqueta,
      this.tinta = Colors.white,
      this.izquierda = false,
      this.bajoPieza,
      this.acento});
  final _Lienzo l;
  final Widget pieza;
  final String? etiqueta;
  final Color? colorEtiqueta;
  final Color tinta;
  final bool izquierda;

  /// Algo fino entre la pieza y los títulos (las barras, la línea del fragmento).
  final Widget? bajoPieza;
  final Color? acento;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    return Padding(
      padding: EdgeInsets.fromLTRB(28 * k, l.arriba, 28 * k, l.abajo),
      // el bloque entero va centrado en el alto que dejan el visor arriba y abajo: la pieza y la letra
      // toman lo que necesitan (Flexible suelto) y lo que sobra se reparte arriba y abajo por igual
      child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: izquierda ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            if (l.conTexto && !l.compacto) Padding(padding: EdgeInsets.only(bottom: 24 * k), child: _TarjetaTexto(l, tinta: tinta)),
            Flexible(flex: 3, child: pieza),
            SizedBox(height: 26 * k),
            if (bajoPieza != null) ...[bajoPieza!, SizedBox(height: 18 * k)],
            _Titulos(l, etiqueta: etiqueta, tinta: tinta, izquierda: izquierda, colorEtiqueta: colorEtiqueta),
            SizedBox(height: 16 * k),
            Flexible(
              flex: 2,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: (l.h.letra.isEmpty ? 70 : 180) * k),
                child: _letra(l, tinta: tinta, izquierda: izquierda, acento: acento),
              ),
            ),
            _marca(l, tinta: tinta),
          ]),
    );
  }
}

// ============================================================ la carátula y los degradados de siempre

/// «Carátula» y los degradados (aurora, atardecer, sakura, océano, bosque, medianoche): su degradado
/// propio en diagonal, la carátula muy desenfocada detrás, y la retícula común encima.
class _DisenoClasico extends StatelessWidget {
  const _DisenoClasico(this.l, this.colores);
  final _Lienzo l;
  final ColoresHistoria colores;

  @override
  Widget build(BuildContext context) {
    final portada = l.h.estilo == 'portada';
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          _Fondo(colores.fondo, vertical: false),
          if (!l.ligero && l.url.isNotEmpty)
            RepaintBoundary(
              child: Opacity(
                opacity: portada ? 0.4 : 0.16,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                  child: Transform.scale(scale: 1.5, child: Portada(url: l.url, lado: l.ancho, alto: l.alto, radio: 0)),
                ),
              ),
            ),
          _FondoModerno(l, colores: const [Colors.transparent, Colors.transparent]),
          _Reticula(
            l,
            etiqueta: portada ? 'Ahora suena' : DisenosHistoria.nombre(l.h.estilo),
            colorEtiqueta: Color.lerp(colores.acento, Colors.white, 0.3),
            acento: colores.acento,
            pieza: _cuadrado(maximo: l.ancho * 0.64, hijo: (lado) => _Caratula(l, lado: lado)),
          ),
        ]),
      ),
    );
  }
}
// ============================================================ vinilo

/// La funda (la carátula) y el disco asomando por la derecha, girando despacio.
class _DisenoVinilo extends StatelessWidget {
  const _DisenoVinilo(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final c = l.colores;
    final etiquetaDisco = _tope(Color.lerp(c.acento, l.p.fondo, 0.25)!, 0.85);
    return Stack(fit: StackFit.expand, children: [
      _FondoModerno(l),
      _Reticula(
        l,
        etiqueta: 'Lado A · 33 RPM',
        pieza: LayoutBuilder(builder: (_, caja) {
          final lado = math.max(0.0, math.min(math.min(caja.maxWidth / 1.48, caja.maxHeight), l.ancho * 0.6));
          if (lado < 8) return const SizedBox.shrink();
          final d = lado * 0.94;
          final asoma = lado * 0.48;
          final giro = l.tm * 2 * math.pi * 8 / 15; // 32 vueltas por minuto, entero cada 15 s
          return Align(
            heightFactor: 1,
            child: SizedBox(
              width: lado + asoma,
              height: lado,
              child: Stack(children: [
                Positioned(
                  left: asoma + lado - d,
                  top: (lado - d) / 2,
                  width: d,
                  height: d,
                  child: Stack(fit: StackFit.expand, children: [
                    DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: _sombraSuave(l.k, alfa: 0.4)),
                    ),
                    Transform.rotate(
                      angle: giro,
                      child: RepaintBoundary(child: CustomPaint(painter: _PintorVinilo(etiquetaDisco))),
                    ),
                    // el brillo de los surcos no gira con el disco
                    const RepaintBoundary(child: CustomPaint(painter: _PintorBrilloVinilo())),
                  ]),
                ),
                Positioned(left: 0, top: 0, child: _Caratula(l, lado: lado)),
              ]),
            ),
          );
        }),
      ),
    ]);
  }
}

class _PintorVinilo extends CustomPainter {
  const _PintorVinilo(this.etiqueta);
  final Color etiqueta;

  @override
  void paint(Canvas canvas, Size s) {
    final r = s.shortestSide / 2;
    final o = s.center(Offset.zero);
    canvas.drawCircle(
        o,
        r,
        Paint()
          ..shader = const RadialGradient(colors: [Color(0xFF1C1C20), Color(0xFF0F0F11), Color(0xFF060607)], stops: [0.2, 0.7, 1])
              .createShader(Rect.fromCircle(center: o, radius: r)));
    final surco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.003)
      ..color = Colors.white.withValues(alpha: 0.035);
    for (var x = 0.4; x < 0.97; x += 0.022) {
      canvas.drawCircle(o, r * x, surco);
    }
    // la etiqueta, de un solo color, con una marca para que se note el giro
    canvas.drawCircle(o, r * 0.34, Paint()..color = etiqueta);
    canvas.drawArc(Rect.fromCircle(center: o, radius: r * 0.26), -0.5, 1.0, false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.012
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.55));
    canvas.drawCircle(o, r * 0.03, Paint()..color = const Color(0xFF0B0B0D));
  }

  @override
  bool shouldRepaint(_PintorVinilo old) => old.etiqueta != etiqueta;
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
      ..addOval(Rect.fromCircle(center: o, radius: r * 0.36))
      ..fillType = PathFillType.evenOdd);
    canvas.drawRect(
        rect,
        Paint()
          ..shader = SweepGradient(
            center: Alignment.center,
            colors: [
              Colors.transparent,
              Colors.white.withValues(alpha: 0.07),
              Colors.transparent,
              Colors.transparent,
              Colors.white.withValues(alpha: 0.05),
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

// ============================================================ neón

/// La sala en penumbra del color de la carátula y un solo trazo de luz fino alrededor de la
/// carátula, que respira despacio. Sin resplandores grandes ni letras de cartel.
class _DisenoNeon extends StatelessWidget {
  const _DisenoNeon(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final n1 = l.colores.acento;
    final respira = l.animar ? 0.85 + 0.15 * math.sin(l.tm * 1.2) : 1.0;
    return Stack(fit: StackFit.expand, children: [
      _FondoModerno(l, velo: 0.6),
      _Reticula(
        l,
        etiqueta: 'En vivo',
        colorEtiqueta: Color.lerp(n1, Colors.white, 0.35),
        pieza: LayoutBuilder(builder: (_, caja) {
          final aire = 14 * k;
          final lado = math.max(0.0, math.min(math.min(caja.maxWidth, caja.maxHeight) - 2 * aire, l.ancho * 0.56));
          if (lado < 8) return const SizedBox.shrink();
          return Align(
            heightFactor: 1,
            child: SizedBox(
              width: lado + 2 * aire,
              height: lado + 2 * aire,
              child: Stack(children: [
                Positioned.fill(
                  child: Opacity(
                    opacity: respira,
                    child: RepaintBoundary(child: CustomPaint(painter: _PintorTuboNeon(n1, k, radio: 22 * k + aire))),
                  ),
                ),
                Positioned(left: aire, top: aire, child: _Caratula(l, lado: lado)),
              ]),
            ),
          );
        }),
      ),
    ]);
  }
}

/// Un solo tubo fino con un halo corto.
class _PintorTuboNeon extends CustomPainter {
  const _PintorTuboNeon(this.color, this.k, {required this.radio});
  final Color color;
  final double k;
  final double radio;

  @override
  void paint(Canvas canvas, Size s) {
    final r = RRect.fromRectAndRadius((Offset.zero & s).deflate(1.5 * k), Radius.circular(radio));
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4 * k
      ..color = color.withValues(alpha: 0.3)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 * k));
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 * k
      ..color = Color.lerp(color, Colors.white, 0.5)!);
  }

  @override
  bool shouldRepaint(_PintorTuboNeon old) => old.color != color || old.k != k || old.radio != radio;
}

// ============================================================ cristal

/// Vidrio: la carátula muy desenfocada de fondo y una sola tarjeta translúcida con un filo finísimo;
/// dentro, la carátula y la barra del fragmento, como un reproductor.
class _DisenoCristal extends StatelessWidget {
  const _DisenoCristal(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final tiempo = TextStyle(
        fontSize: 11 * k,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4 * k,
        color: Colors.white.withValues(alpha: 0.7),
        fontFeatures: const [FontFeature.tabularFigures()]);
    final segundos = (l.ms / 1000).floor();
    return Stack(fit: StackFit.expand, children: [
      _Fondo(l.colores.fondo, vertical: false),
      if (!l.ligero && l.url.isNotEmpty)
        RepaintBoundary(
          child: Opacity(
            opacity: 0.38,
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
              child: Transform.scale(scale: 1.5, child: Portada(url: l.url, lado: l.ancho, alto: l.alto, radio: 0)),
            ),
          ),
        ),
      ColoredBox(color: Colors.black.withValues(alpha: 0.16)),
      _FondoModerno(l, colores: const [Colors.transparent, Colors.transparent], velo: 1.15),
      _Reticula(
        l,
        pieza: LayoutBuilder(builder: (_, caja) {
          // la carátula ocupa lo que dejen el filo de la tarjeta y la barra
          final lado = math.max(0.0, math.min(math.min(caja.maxWidth - 36 * k, caja.maxHeight - 92 * k), l.ancho * 0.58));
          if (lado < 8) return const SizedBox.shrink();
          return Align(
            heightFactor: 1,
            child: Container(
              width: lado + 36 * k,
              padding: EdgeInsets.fromLTRB(18 * k, 18 * k, 18 * k, 14 * k),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(30 * k),
                border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 1),
                boxShadow: _sombraSuave(k, alfa: 0.22),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                RepaintBoundary(child: Portada(url: l.url, lado: lado, radio: 18 * k, icono: Icons.music_note_rounded)),
                SizedBox(height: 16 * k),
                SizedBox(
                  height: 3 * k,
                  child: LayoutBuilder(
                    builder: (_, b) => Stack(children: [
                      Container(
                          decoration:
                              BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(2 * k))),
                      Container(
                        width: b.maxWidth * l.avance,
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2 * k)),
                      ),
                    ]),
                  ),
                ),
                SizedBox(height: 8 * k),
                // los tiempos se encogen si la tarjeta es muy angosta (miniaturas, pantallas chicas)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: math.max(lado, 140 * k),
                    child: Row(children: [
                      Text('0:${segundos.toString().padLeft(2, '0')}', style: tiempo),
                      const Spacer(),
                      Text('0:${l.h.largo.inSeconds.toString().padLeft(2, '0')}', style: tiempo),
                    ]),
                  ),
                ),
              ]),
            ),
          );
        }),
      ),
    ]);
  }
}

// ============================================================ polaroid

/// La foto instantánea: marco blanco fino, apenas inclinada, con la fecha escrita abajo.
class _DisenoPolaroid extends StatelessWidget {
  const _DisenoPolaroid(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final fecha = l.h.creado ?? DateTime.now();
    return Stack(fit: StackFit.expand, children: [
      _FondoModerno(l),
      _Reticula(
        l,
        etiqueta: 'Instantánea',
        pieza: LayoutBuilder(builder: (_, caja) {
          final w = math.max(0.0, math.min(math.min(caja.maxWidth * 0.78, caja.maxHeight / 1.2), l.ancho * 0.6));
          if (w < 12) return const SizedBox.shrink();
          final borde = w * 0.055;
          final foto = w - 2 * borde;
          return Align(
            heightFactor: 1,
            child: Transform.rotate(
              angle: -0.035 + (l.animar ? 0.006 * math.sin(l.tm * 0.9) : 0),
              child: RepaintBoundary(
                child: Container(
                  width: w,
                  padding: EdgeInsets.fromLTRB(borde, borde, borde, 0),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFAF9F6),
                    borderRadius: BorderRadius.circular(6 * k),
                    boxShadow: _sombraSuave(k),
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Portada(url: l.url, lado: foto, radio: 2 * k, icono: Icons.music_note_rounded),
                    SizedBox(
                      height: w * 0.16,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(_fechaCorta(fecha),
                            maxLines: 1, overflow: TextOverflow.clip, style: _estiloEtiqueta(w / 260, _tinta, alfa: 0.55)),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          );
        }),
      ),
    ]);
  }
}

// ============================================================ ecualizador

class _DisenoEcualizador extends StatelessWidget {
  const _DisenoEcualizador(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    return Stack(fit: StackFit.expand, children: [
      _FondoModerno(l),
      _Reticula(
        l,
        etiqueta: l.tiempo,
        pieza: _cuadrado(maximo: l.ancho * 0.64, hijo: (lado) => _Caratula(l, lado: lado)),
        bajoPieza: SizedBox(
          height: (l.compacto ? 18 : 38) * k,
          width: double.infinity,
          child: CustomPaint(painter: _PintorEcualizador(t: l.tm, color: c.acento, k: k)),
        ),
      ),
    ]);
  }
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

/// Las barras del ecualizador: finas, de un solo color, centradas en su línea.
class _PintorEcualizador extends CustomPainter {
  const _PintorEcualizador({required this.t, required this.color, required this.k});
  final double t;
  final Color color;
  final double k;

  static const _n = 32;

  @override
  void paint(Canvas canvas, Size s) {
    final medio = s.height / 2;
    final paso = s.width / _n;
    final ancho = math.max(1.0, paso * 0.34);
    final barra = Paint()..color = Color.lerp(color, Colors.white, 0.35)!.withValues(alpha: 0.85);
    for (var i = 0; i < _n; i++) {
      final v = nivelEcualizador(i, _n, t);
      final x = i * paso + (paso - ancho) / 2;
      final alto = math.max(ancho, v * s.height);
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, medio - alto / 2, ancho, alto), Radius.circular(ancho / 2)), barra);
    }
  }

  @override
  bool shouldRepaint(_PintorEcualizador old) => old.t != t || old.color != color || old.k != k;
}

// ============================================================ cassette

/// Una cinta dibujada con trazo fino: la carátula hace de etiqueta y por la ventana giran los carretes.
class _DisenoCassette extends StatelessWidget {
  const _DisenoCassette(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    return Stack(fit: StackFit.expand, children: [
      _FondoModerno(l),
      _Reticula(
        l,
        etiqueta: 'Lado A · 60 min',
        pieza: LayoutBuilder(builder: (_, caja) {
          final w = math.max(0.0, math.min(math.min(caja.maxWidth, caja.maxHeight / 0.64), l.ancho * 0.84));
          if (w < 20) return const SizedBox.shrink();
          final h = w * 0.64;
          final g = _GeometriaCassette(w, h);
          return Align(
            heightFactor: 1,
            child: Container(
              width: w,
              height: h,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(w * 0.05), boxShadow: _sombraSuave(k, alfa: 0.3)),
              child: Stack(children: [
                RepaintBoundary(child: CustomPaint(size: Size(w, h), painter: const _PintorCassette())),
                // la etiqueta es la carátula
                Positioned.fromRect(
                  rect: g.etiqueta,
                  child: RepaintBoundary(
                    child: Portada(url: l.url, lado: g.etiqueta.width, alto: g.etiqueta.height, radio: w * 0.028),
                  ),
                ),
                Positioned.fromRect(
                  rect: g.ventana,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(g.ventana.height * 0.5),
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.62),
                      child: CustomPaint(painter: _PintorCarretes(giro: l.tm * 2 * math.pi * 0.8, avance: l.avance, k: k)),
                    ),
                  ),
                ),
              ]),
            ),
          );
        }),
      ),
    ]);
  }
}

/// Dónde va cada parte del cassette (las comparten el dibujo quieto y lo que se mueve).
class _GeometriaCassette {
  _GeometriaCassette(this.w, this.h)
      : etiqueta = Rect.fromLTWH(w * 0.07, h * 0.08, w * 0.86, h * 0.6),
        ventana = Rect.fromLTWH(w * 0.24, h * 0.42, w * 0.52, h * 0.19);
  final double w;
  final double h;
  final Rect etiqueta;
  final Rect ventana;
}

/// El cuerpo: vidrio oscuro con un filo finísimo y la base trapezoidal en trazo.
class _PintorCassette extends CustomPainter {
  const _PintorCassette();

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final h = s.height;
    final cuerpo = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(w * 0.05));
    canvas.drawRRect(cuerpo, Paint()..color = const Color(0xFF101014).withValues(alpha: 0.82));
    canvas.drawRRect(cuerpo.deflate(0.5), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.16));
    final trazo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.18);
    final base = Path()
      ..moveTo(w * 0.22, h)
      ..lineTo(w * 0.27, h * 0.78)
      ..lineTo(w * 0.73, h * 0.78)
      ..lineTo(w * 0.78, h);
    canvas.drawPath(base, trazo);
    for (final x in [0.36, 0.64]) {
      canvas.drawCircle(Offset(w * x, h * 0.89), w * 0.014, trazo);
    }
  }

  @override
  bool shouldRepaint(_PintorCassette old) => false;
}

class _PintorCarretes extends CustomPainter {
  const _PintorCarretes({required this.giro, required this.avance, required this.k});
  final double giro;
  final double avance;
  final double k;

  @override
  void paint(Canvas canvas, Size s) {
    final r = s.height * 0.26;
    final cinta = 0.2 + 0.6 * avance;
    final centros = [Offset(s.width * 0.2, s.height / 2), Offset(s.width * 0.8, s.height / 2)];
    final rollo = [r * (1.15 + 1.2 * (1 - cinta)), r * (1.15 + 1.2 * cinta)];
    final cubo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, 1.4 * k)
      ..color = Colors.white.withValues(alpha: 0.85);
    final rayo = Paint()
      ..strokeWidth = math.max(1, 1.4 * k)
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.85);
    for (var i = 0; i < 2; i++) {
      final o = centros[i];
      canvas.drawCircle(o, rollo[i], Paint()..color = const Color(0xFF3A2B22).withValues(alpha: 0.85));
      canvas.drawCircle(o, r, cubo);
      for (var d = 0; d < 3; d++) {
        final a = giro * (i == 0 ? 1.0 : 1.35) + d * 2 * math.pi / 3;
        canvas.drawLine(o + Offset(math.cos(a), math.sin(a)) * r * 0.35, o + Offset(math.cos(a), math.sin(a)) * r * 0.85, rayo);
      }
    }
  }

  @override
  bool shouldRepaint(_PintorCarretes old) => old.giro != giro || old.avance != avance || old.k != k;
}

// ============================================================ minimal

/// Papel claro, todo alineado a la izquierda, un solo color (la línea del fragmento).
class _DisenoMinimal extends StatelessWidget {
  const _DisenoMinimal(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final acento = l.colores.acento;
    return Stack(fit: StackFit.expand, children: [
      ColoredBox(color: l.colores.fondo.first),
      // un velo muy suave para que las barras de arriba y el pie (blancos) se lean sobre el papel
      _VeloLectura(arriba: l.arriba * 1.1, abajo: l.abajo * 0.9, fuerza: 0.4),
      _Reticula(
        l,
        tinta: _tinta,
        izquierda: true,
        etiqueta: 'Ahora suena',
        colorEtiqueta: acento,
        acento: acento,
        pieza: _cuadrado(
          maximo: l.ancho * 0.66,
          alinear: Alignment.bottomLeft,
          hijo: (lado) => _Caratula(l, lado: lado, alfaSombra: 0.18),
        ),
        bajoPieza: SizedBox(
          height: 2 * k,
          child: LayoutBuilder(
            builder: (_, b) => Stack(children: [
              Container(color: _tinta.withValues(alpha: 0.1)),
              Container(width: b.maxWidth * l.avance, color: acento),
            ]),
          ),
        ),
      ),
    ]);
  }
}

// ============================================================ holograma

/// Lámina tornasol, con medida: fondo de la carátula teñido de índigo, un velo nacarado muy tenue y
/// la carátula con un filo iridiscente finísimo que gira despacio.
class _DisenoHolograma extends StatelessWidget {
  const _DisenoHolograma(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final t = l.tm;
    return Stack(fit: StackFit.expand, children: [
      _Fondo(l.colores.fondo, vertical: false),
      RepaintBoundary(child: CustomPaint(painter: _PintorTornasol(t: l.animar ? t : 0))),
      _FondoModerno(l, colores: const [Colors.transparent, Colors.transparent]),
      _Reticula(
        l,
        etiqueta: 'Edición holográfica',
        pieza: _cuadrado(
          maximo: l.ancho * 0.64,
          hijo: (lado) => DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(23.5 * k),
              gradient: SweepGradient(colors: _laminaHolograma, transform: GradientRotation(t * 0.25)),
              boxShadow: _sombraSuave(k),
            ),
            child: Padding(
              padding: EdgeInsets.all(1.5 * k),
              child: RepaintBoundary(child: Portada(url: l.url, lado: lado - 3 * k, radio: 22 * k, icono: Icons.music_note_rounded)),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// La lámina: nácar suave, sin arcoíris saturado.
const _laminaHolograma = [
  Color(0xFFF2B8E4), Color(0xFFB8D8F6), Color(0xFFC6F0DA), Color(0xFFF3E9B8), Color(0xFFD3C2F6), Color(0xFFF2B8E4),
];

/// El velo nacarado del fondo: un degradado del tornasol muy tenue que gira despacio.
class _PintorTornasol extends CustomPainter {
  const _PintorTornasol({required this.t});
  final double t;

  @override
  void paint(Canvas canvas, Size s) {
    final rect = Offset.zero & s;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [for (final c in _laminaHolograma) c.withValues(alpha: 0.08)],
            transform: GradientRotation(t * 0.08),
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_PintorTornasol old) => old.t != t;
}

// ============================================================ revista

/// La portada de una revista: la foto a sangre, la cabecera, y abajo el titular grande.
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
    final meta = _estiloEtiqueta(k, Colors.white, alfa: 0.85);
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
                Colors.black.withValues(alpha: 0.45),
                Colors.transparent,
                banda.withValues(alpha: 0.4),
                banda,
              ], stops: const [0, 0.28, 0.6, 0.88]),
            ),
          ),
        ),
      ),
      if (!l.ligero) const RepaintBoundary(child: CustomPaint(painter: _PintorGranoFino())),
      // la cabecera
      Positioned(
        top: l.arriba - 4 * k,
        left: 28 * k,
        right: 28 * k,
        child: RepaintBoundary(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Caudal',
                maxLines: 1,
                style: TextStyle(fontSize: 46 * k, fontWeight: FontWeight.w800, letterSpacing: -1.6 * k, color: Colors.white, height: 1.0)),
            Container(height: 1, color: Colors.white.withValues(alpha: 0.6), margin: EdgeInsets.only(top: 8 * k, bottom: 8 * k)),
            Row(children: [
              Flexible(child: Text('Nº $numero', maxLines: 1, overflow: TextOverflow.clip, style: meta)),
              Expanded(
                flex: 3,
                child: Text(_fechaCorta(fecha), maxLines: 1, overflow: TextOverflow.clip, textAlign: TextAlign.center, style: meta),
              ),
              Flexible(child: Text('24 H', maxLines: 1, overflow: TextOverflow.clip, textAlign: TextAlign.right, style: meta)),
            ]),
          ]),
        ),
      ),
      // titular, lo que escribió y la letra
      Positioned(
        left: 28 * k,
        right: 28 * k,
        top: altoFoto * 0.78,
        bottom: l.abajo,
        // la tarjeta del texto solo si queda sitio para ella y para la letra (pantallas muy bajas)
        child: LayoutBuilder(
          builder: (_, caja) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Titulos(l, etiqueta: 'En portada', izquierda: true, colorEtiqueta: _vivo(c.acento, s: 0.45), tam: 38),
            if (l.conTexto && !l.compacto && caja.maxHeight > 300 * k)
              Padding(padding: EdgeInsets.only(top: 16 * k), child: _TarjetaTexto(l)),
            SizedBox(height: 12 * k),
            Expanded(child: _letra(l, izquierda: true, escala: 0.85)),
          ]),
        ),
      ),
    ]);
  }
}

// ============================================================ ondas

/// La carátula late con el bombo y de ella salen ondas finas que se apagan al alejarse.
class _DisenoOndas extends StatelessWidget {
  const _DisenoOndas(this.l);
  final _Lienzo l;

  @override
  Widget build(BuildContext context) {
    final k = l.k;
    final c = l.colores;
    return Stack(fit: StackFit.expand, children: [
      _FondoModerno(l),
      _Reticula(
        l,
        etiqueta: 'Ahora suena',
        pieza: LayoutBuilder(builder: (_, caja) {
          final lado = math.max(0.0, math.min(math.min(caja.maxWidth * 0.8, caja.maxHeight * 0.84), l.ancho * 0.6));
          if (lado < 8) return const SizedBox.shrink();
          return Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _PintorOndas(t: l.tm, lado: lado, radio: 22 * k, color: c.acento, k: k, animar: l.animar),
              ),
            ),
            Transform.scale(scale: 1 + 0.015 * l.golpe, child: _Caratula(l, lado: lado)),
          ]);
        }),
      ),
    ]);
  }
}

/// Ondas con la forma de la carátula, de trazo fino, que crecen y se apagan.
class _PintorOndas extends CustomPainter {
  const _PintorOndas({required this.t, required this.lado, required this.radio, required this.color, required this.k,
      required this.animar});
  final double t;
  final double lado;
  final double radio;
  final Color color;
  final double k;
  final bool animar;

  static const _n = 4;

  @override
  void paint(Canvas canvas, Size s) {
    final o = s.center(Offset.zero);
    final p = Paint()..style = PaintingStyle.stroke;
    final tono = Color.lerp(color, Colors.white, 0.4)!;
    for (var i = 0; i < _n; i++) {
      final fase = ((animar ? t * 0.25 : 0.12) + i / _n) % 1;
      final m = lado * (1.06 + fase * 0.36);
      final vida = math.pow(1 - fase, 1.4).toDouble();
      p
        ..strokeWidth = 1.2 * k
        ..color = tono.withValues(alpha: 0.3 * vida);
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: o, width: m, height: m), Radius.circular(radio * m / lado)), p);
    }
  }

  @override
  bool shouldRepaint(_PintorOndas old) =>
      old.t != t || old.lado != lado || old.radio != radio || old.color != color || old.k != k || old.animar != animar;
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
