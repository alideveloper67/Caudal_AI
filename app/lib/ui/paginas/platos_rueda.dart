// Las ruedas jog de los Platos (una por plato, en el centro de la mesa). Parte de platos_pagina.dart.
//
// * Sonando: girarla empuja el tempo un momento (más rápido al girar a la derecha, más lento a la
//   izquierda, según lo rápido que se gire), como tocar el borde del plato; al soltar vuelve a su tempo.
// * En pausa: girarla mueve la canción (una vuelta ≈ 1,8 s, como un CDJ), con un toque cada pulso.
// * Scratch: no. Para que suene hacia atrás bajo el dedo el motor tendría que reproducir al revés, y el
//   libmpv del teléfono no puede; además cada cambio de velocidad tarda decenas de milisegundos en oírse,
//   así que un «scratch» solo hacia delante sonaría a trompicones. Se explica en la ayuda.

part of 'platos_pagina.dart';

/// Segundos de canción por vuelta de la rueda en pausa.
const _segundosPorVuelta = 1.8;

/// Cuánto empuja girar una vuelta por segundo (8 %).
const _empujePorVuelta = 0.08;

class _Ruedas extends StatelessWidget {
  const _Ruedas({required this.mesa, required this.cuadro, required this.horizontal});
  final MesaPlatos mesa;
  final Listenable cuadro;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final maximo = horizontal ? 96.0 : 124.0;
    return LayoutBuilder(builder: (context, c) {
      // dos ruedas con un respiro entre ellas; en una columna estrecha se achican
      final lado = c.maxWidth.isFinite ? min(maximo, (c.maxWidth - 12) / 2) : maximo;
      return SizedBox(
        height: maximo + 6,
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          for (final p in mesa.platos)
            SizedBox(width: lado, height: lado, child: _RuedaJog(mesa: mesa, plato: p, cuadro: cuadro)),
        ]),
      );
    });
  }
}

class _RuedaJog extends StatefulWidget {
  const _RuedaJog({required this.mesa, required this.plato, required this.cuadro});
  final MesaPlatos mesa;
  final Plato plato;
  final Listenable cuadro;

  @override
  State<_RuedaJog> createState() => _RuedaJogState();
}

class _RuedaJogState extends State<_RuedaJog> {
  double? _angulo;
  int? _cuando;
  double _vel = 0; // vueltas por segundo (suavizado)
  double _giroPausa = 0; // ángulo acumulado para el toque de cada pulso
  bool _tocando = false;

  double _anguloDe(Offset local, Size s) => atan2(local.dy - s.height / 2, local.dx - s.width / 2);

  void _empezar(DragStartDetails d, Size s) {
    if (!widget.plato.cargado) return;
    HapticFeedback.selectionClick();
    setState(() => _tocando = true);
    _angulo = _anguloDe(d.localPosition, s);
    _cuando = DateTime.now().microsecondsSinceEpoch;
    _vel = 0;
    _giroPausa = 0;
  }

  void _mover(DragUpdateDetails d, Size s) {
    final p = widget.plato;
    final antes = _angulo;
    if (!p.cargado || antes == null) return;
    final a = _anguloDe(d.localPosition, s);
    var da = a - antes;
    if (da > pi) da -= 2 * pi;
    if (da < -pi) da += 2 * pi;
    _angulo = a;
    final ahora = DateTime.now().microsecondsSinceEpoch;
    final dt = max(0.004, (ahora - (_cuando ?? ahora)) / 1e6);
    _cuando = ahora;
    final vueltas = da / (2 * pi);
    if (p.sonando) {
      _vel = _vel * 0.6 + vueltas / dt * 0.4;
      unawaited(widget.mesa.empujar(p.id, 1 + (_vel * _empujePorVuelta).clamp(-0.15, 0.15)));
    } else {
      unawaited(widget.mesa.arrastrar(p.id, vueltas * _segundosPorVuelta));
      // un toque suave cada pulso que pasa (o cada 30° sin ritmo)
      final paso = p.rejilla.valida ? p.rejilla.periodoEn(widget.mesa.posicion(p)) / _segundosPorVuelta * 2 * pi : pi / 6;
      _giroPausa += da;
      if (_giroPausa.abs() >= paso) {
        _giroPausa = 0;
        HapticFeedback.selectionClick();
      }
    }
  }

  void _soltar() {
    _angulo = null;
    _cuando = null;
    _vel = 0;
    if (mounted) setState(() => _tocando = false);
    if (widget.plato.empuje != 1) unawaited(widget.mesa.empujar(widget.plato.id, 1));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plato;
    return Semantics(
      label: 'Rueda del plato ${p.id.toUpperCase()}. ${p.sonando ? 'Gírala para empujar el tempo un momento.' : 'Gírala para moverte por la canción.'}',
      child: LayoutBuilder(builder: (context, c) {
        final s = Size(c.maxWidth, c.maxHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _empezar(d, s),
          onPanUpdate: (d) => _mover(d, s),
          onPanEnd: (_) => _soltar(),
          onPanCancel: _soltar,
          child: CustomPaint(size: s, painter: _PintorRueda(widget.mesa, p, widget.cuadro, _tocando)),
        );
      }),
    );
  }
}

class _PintorRueda extends CustomPainter {
  _PintorRueda(this.mesa, this.plato, Listenable cuadro, this.tocando) : super(repaint: cuadro);
  final MesaPlatos mesa;
  final Plato plato;
  final bool tocando;

  @override
  void paint(Canvas c, Size s) {
    final color = _colorPlato(plato.id);
    final centro = s.center(Offset.zero);
    final r = s.shortestSide / 2 - 2;
    final pos = plato.cargado ? mesa.posicion(plato) : 0.0;
    // 33⅓ vueltas por minuto, como un vinilo
    final giro = pos * 2 * pi * (100 / 3) / 60;

    // el progreso de la canción alrededor
    final dur = plato.duracion;
    final aro = Rect.fromCircle(center: centro, radius: r);
    c.drawArc(aro, 0, 2 * pi, false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = C.superficie3);
    if (dur > 0) {
      c.drawArc(aro, -pi / 2, 2 * pi * (pos / dur).clamp(0.0, 1.0), false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = color);
    }
    // el plato: borde estriado que gira
    final rp = r - 6;
    c.drawCircle(centro, rp, Paint()
      ..shader = RadialGradient(colors: [const Color(0xFF2A2F3A), const Color(0xFF14171D)], stops: const [0.55, 1])
          .createShader(Rect.fromCircle(center: centro, radius: rp)));
    if (tocando) {
      c.drawCircle(centro, rp, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: 0.9));
    }
    final estria = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..strokeWidth = 1.2;
    const n = 48;
    for (var i = 0; i < n; i++) {
      final a = giro + i * 2 * pi / n;
      final d = Offset(cos(a), sin(a));
      c.drawLine(centro + d * (rp - 7), centro + d * (rp - 2), estria);
    }
    // surcos
    final surco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.05);
    for (var k = 0.45; k < 0.85; k += 0.08) {
      c.drawCircle(centro, rp * k, surco);
    }
    // la etiqueta del centro con la letra del plato
    final re = rp * 0.36;
    c.drawCircle(centro, re, Paint()..color = plato.cargado ? color : C.superficie3);
    _texto(c, plato.id.toUpperCase(), centro - Offset(re * 0.32, re * 0.5), plato.cargado ? C.acentoTexto : C.texto3, re * 0.95);
    // la marca que gira (como la pegatina de un disco)
    final m = Offset(cos(giro - pi / 2), sin(giro - pi / 2));
    c.drawLine(centro + m * (re + 3), centro + m * (rp - 9), Paint()
      ..color = Colors.white.withValues(alpha: plato.cargado ? 0.9 : 0.25)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round);
    // empujando: una flecha que dice hacia dónde
    if (plato.empuje != 1 && plato.sonando) {
      final mas = plato.empuje > 1;
      final a0 = -pi / 2;
      c.drawArc(Rect.fromCircle(center: centro, radius: r + 0.5), a0, (mas ? 1 : -1) * pi / 3, false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_PintorRueda o) => true;
}
