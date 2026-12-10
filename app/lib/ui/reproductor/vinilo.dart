import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../comunes.dart';

/// Un tocadiscos: la carátula es la etiqueta del disco, que gira a 33⅓ rpm solo mientras suena
/// (con inercia al arrancar y al frenar), y el brazo baja la aguja sobre los primeros surcos al
/// sonar y vuelve a su apoyo al pausar.
///
/// Lo fijo (la base, el plato, el disco con sus surcos, el brillo de la lámpara y el brazo quieto) se
/// pinta una vez en sus propias capas; a cada cuadro solo se recompone el giro de la etiqueta.
/// Con «quitar animaciones» (o el modo ligero) el disco no gira y el brazo se coloca sin moverse.
class VinilVista extends StatefulWidget {
  const VinilVista({super.key, required this.url, required this.color, required this.sonando, required this.lado});

  /// Carátula (URL o ruta local).
  final String url;

  /// Color dominante de la carátula: da el tono a la base, a la luz y al piloto.
  final Color color;
  final bool sonando;

  /// Ancho del tocadiscos (el alto es [proporcion] veces el ancho).
  final double lado;

  /// Alto / ancho del tocadiscos.
  static const proporcion = 0.86;

  @override
  State<VinilVista> createState() => _VinilVistaState();
}

/// Dónde va cada pieza, en fracciones del ancho (todo se escala con él).
class _Medidas {
  _Medidas(this.w);
  final double w;
  double get h => w * VinilVista.proporcion;

  /// Centro del plato (algo a la izquierda: a la derecha va el brazo).
  Offset get centro => Offset(w * 0.415, h * 0.5);
  double get radioPlato => w * 0.385;
  double get radioDisco => w * 0.372;
  double get radioEtiqueta => radioDisco * 0.35;

  /// El eje del brazo, arriba a la derecha.
  Offset get pivote => Offset(w * 0.872, h * 0.205);
}

class _VinilVistaState extends State<VinilVista> with SingleTickerProviderStateMixin {
  static const _segundosPorVuelta = 1.8; // 33⅓ rpm
  late final Ticker _reloj;
  Duration _antes = Duration.zero;
  bool _quieto = false;

  /// El giro en vueltas: solo lo escucha la etiqueta (sin reconstruir el tocadiscos ni repintar
  /// el disco y el brillo, que son fijos).
  final _angulo = ValueNotifier<double>(0);
  double _vel = 0; // 0 parado · 1 velocidad de reproducción

  @override
  void initState() {
    super.initState();
    _reloj = createTicker(_cuadro);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sincronizar();
  }

  @override
  void didUpdateWidget(covariant VinilVista old) {
    super.didUpdateWidget(old);
    _sincronizar();
  }

  /// El reloj se enciende al sonar y se apaga solo cuando el disco ya se paró: no gasta nada
  /// oculto o pausado. Con «quitar animaciones» no gira.
  void _sincronizar() {
    if (_quieto) {
      _vel = 0;
      if (_reloj.isActive) _reloj.stop();
      return;
    }
    if (widget.sonando && !_reloj.isActive) {
      _antes = Duration.zero;
      _reloj.start();
    }
  }

  void _cuadro(Duration t) {
    final dt = _antes == Duration.zero ? 0.016 : min(0.1, (t - _antes).inMicroseconds / 1e6);
    _antes = t;
    final objetivo = widget.sonando ? 1.0 : 0.0;
    // inercia: arranca en ~1 s y frena en ~1,5 s, como un plato de verdad
    _vel += (objetivo - _vel) * min(1.0, dt * (widget.sonando ? 2.6 : 1.8));
    if (!widget.sonando && _vel < 0.004) {
      _vel = 0;
      _reloj.stop();
      return;
    }
    _angulo.value = (_angulo.value + _vel * dt / _segundosPorVuelta) % 1.0;
  }

  @override
  void dispose() {
    _reloj.dispose();
    _angulo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = _Medidas(widget.lado);
    final rd = m.radioDisco;
    final re = m.radioEtiqueta;
    final c = m.centro;
    return SizedBox(
      width: m.w,
      height: m.h,
      child: Stack(clipBehavior: Clip.none, children: [
        // la base, el plato, el disco con sus surcos y el apoyo del brazo: fijos, se pintan una vez
        Positioned.fill(
          child: RepaintBoundary(child: CustomPaint(painter: _BasePintor(m, widget.color, widget.sonando))),
        ),
        // la etiqueta (la carátula) gira con el disco: solo se recompone su capa
        Positioned(
          left: c.dx - re,
          top: c.dy - re,
          width: re * 2,
          height: re * 2,
          child: RepaintBoundary(
            child: AnimatedBuilder(
              animation: _angulo,
              child: RepaintBoundary(child: _Etiqueta(url: widget.url, lado: re * 2)),
              builder: (_, etiqueta) => Transform.rotate(angle: _angulo.value * 2 * pi, child: etiqueta),
            ),
          ),
        ),
        // el brillo de la lámpara y el eje: no giran con el disco
        Positioned(
          left: c.dx - rd,
          top: c.dy - rd,
          width: rd * 2,
          height: rd * 2,
          child: IgnorePointer(
            child: RepaintBoundary(child: CustomPaint(painter: _BrilloPintor(widget.color))),
          ),
        ),
        // el brazo: baja la aguja al sonar y vuelve a su apoyo al pausar
        Positioned.fill(
          child: IgnorePointer(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: widget.sonando ? 1.0 : 0.0),
              duration: _quieto ? Duration.zero : const Duration(milliseconds: 1100),
              curve: Curves.easeInOutCubic,
              builder: (_, posada, _) => RepaintBoundary(child: CustomPaint(painter: _BrazoPintor(m, posada))),
            ),
          ),
        ),
      ]),
    );
  }
}

/// La etiqueta del disco: la carátula recortada en círculo, con un aro de papel y una sombra
/// suave hacia el centro; y una marquita clara para que se note el giro aunque la carátula sea lisa.
class _Etiqueta extends StatelessWidget {
  const _Etiqueta({required this.url, required this.lado});
  final String url;
  final double lado;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        Portada(url: url, lado: lado, circulo: true),
        const IgnorePointer(child: CustomPaint(painter: _PapelPintor())),
      ]);
}

class _PapelPintor extends CustomPainter {
  const _PapelPintor();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    // un leve sombreado hacia el borde: la etiqueta es papel pegado, no una pantalla
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [Colors.transparent, Colors.transparent, Colors.black.withValues(alpha: 0.28)],
          stops: const [0, 0.72, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    // el filo de la etiqueta
    canvas.drawCircle(
        c, r - 0.6, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = Colors.black.withValues(alpha: 0.45));
    // la marquita que delata el giro
    canvas.drawCircle(c + Offset(0, -r * 0.8), max(1.2, r * 0.045), Paint()..color = Colors.white.withValues(alpha: 0.75));
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// La base de madera oscura teñida con el color de la carátula, el plato de metal, el disco con sus
/// surcos, el apoyo del brazo, el selector de velocidad y el piloto. Todo fijo.
class _BasePintor extends CustomPainter {
  _BasePintor(this.m, this.color, this.encendido);
  final _Medidas m;
  final Color color;
  final bool encendido;

  @override
  void paint(Canvas canvas, Size size) {
    final w = m.w;
    final caja = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(w * 0.045));
    // sombra de la base sobre la pantalla
    canvas.drawRRect(
        caja.shift(Offset(0, w * 0.025)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.5)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.04));
    // la base
    final arriba = Color.lerp(color, const Color(0xFF1C1F26), 0.80)!;
    final abajo = Color.lerp(color, const Color(0xFF07080B), 0.90)!;
    canvas.drawRRect(
        caja,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [arriba, abajo])
              .createShader(Offset.zero & size));
    // bisel: luz arriba, sombra abajo
    canvas.drawRRect(
        caja.deflate(0.75),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0.02), Colors.black.withValues(alpha: 0.35)],
          ).createShader(Offset.zero & size));

    final c = m.centro;
    // el plato de metal (asoma un aro alrededor del disco) con su sombra
    canvas.drawCircle(
        c + Offset(0, w * 0.012),
        m.radioPlato,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.6)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.018));
    canvas.drawCircle(
        c,
        m.radioPlato,
        Paint()
          ..shader = const SweepGradient(colors: [
            Color(0xFF8D939E), Color(0xFF3D424B), Color(0xFFB9BEC7), Color(0xFF454A53), Color(0xFF9DA3AD),
            Color(0xFF3D424B), Color(0xFF8D939E),
          ]).createShader(Rect.fromCircle(center: c, radius: m.radioPlato)));
    // el disco
    _disco(canvas, c, m.radioDisco);
    // el apoyo del brazo (donde descansa al pausar)
    final apoyo = _BrazoPintor.puntoDelTubo(m, 0.86);
    canvas.drawCircle(apoyo + Offset(0, w * 0.006), w * 0.02, Paint()..color = Colors.black.withValues(alpha: 0.45)..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.008));
    canvas.drawCircle(apoyo, w * 0.018, Paint()..color = const Color(0xFF2B2F37));
    canvas.drawCircle(apoyo, w * 0.011, Paint()..color = const Color(0xFF4A505B));
    // el selector de velocidad (33) abajo a la izquierda y el piloto, que se enciende al sonar
    final perilla = Offset(w * 0.075, m.h - w * 0.075);
    final rp = w * 0.032;
    canvas.drawCircle(perilla + Offset(0, rp * 0.2), rp, Paint()..color = Colors.black.withValues(alpha: 0.5)..maskFilter = MaskFilter.blur(BlurStyle.normal, rp * 0.3));
    canvas.drawCircle(
        perilla,
        rp,
        Paint()
          ..shader = const RadialGradient(center: Alignment(-0.35, -0.45), colors: [Color(0xFFD3D7DE), Color(0xFF5B616B)])
              .createShader(Rect.fromCircle(center: perilla, radius: rp)));
    canvas.drawLine(perilla, perilla + Offset(-rp * 0.55, -rp * 0.55),
        Paint()..color = const Color(0xFF1E2128)..strokeWidth = max(1.0, rp * 0.16)..strokeCap = StrokeCap.round);
    final piloto = Offset(w * 0.955, m.h - w * 0.055);
    final luz = Color.lerp(color, Colors.white, 0.35)!;
    if (encendido) {
      canvas.drawCircle(piloto, w * 0.022, Paint()..color = luz.withValues(alpha: 0.35)..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.014));
    }
    canvas.drawCircle(piloto, w * 0.0085, Paint()..color = encendido ? luz : const Color(0xFF30343C));
  }

  /// El vinilo: negro con un leve azul, surcos finos de intensidad irregular (como la música grabada),
  /// las separaciones entre canciones, el borde de entrada y la zona lisa junto a la etiqueta.
  void _disco(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = const RadialGradient(colors: [Color(0xFF16181E), Color(0xFF0C0D11), Color(0xFF111318)], stops: [0, 0.8, 1])
              .createShader(Rect.fromCircle(center: c, radius: r)));
    final azar = Random(33);
    final surco = Paint()..style = PaintingStyle.stroke;
    // zona grabada: del 42 % al 95 % del radio, un surco cada ~1,4 px a tamaño de teléfono
    const desde = 0.42, hasta = 0.95;
    final cuantos = (r * (hasta - desde) / 1.4).clamp(40, 160).round();
    for (var i = 0; i < cuantos; i++) {
      final t = i / (cuantos - 1);
      final rr = r * (desde + (hasta - desde) * t);
      // pasajes fuertes y suaves: los surcos brillan distinto
      final fuerza = 0.018 + 0.05 * azar.nextDouble() * (0.6 + 0.4 * sin(t * 23));
      surco
        ..strokeWidth = max(0.4, r * 0.0032)
        ..color = Colors.white.withValues(alpha: fuerza.clamp(0.008, 0.07));
      canvas.drawCircle(c, rr, surco);
    }
    // las pausas entre canciones: anillos más lisos y oscuros
    final pausa = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(1.2, r * 0.011)
      ..color = const Color(0xFF07080A);
    for (final t in const [0.22, 0.47, 0.71]) {
      canvas.drawCircle(c, r * (desde + (hasta - desde) * t), pausa);
    }
    // la zona lisa (sin grabar) junto a la etiqueta y el borde de entrada
    canvas.drawCircle(c, r * 0.405, Paint()..style = PaintingStyle.stroke..strokeWidth = r * 0.03..color = const Color(0xFF15171C));
    canvas.drawCircle(c, r * 0.975, Paint()..style = PaintingStyle.stroke..strokeWidth = r * 0.04..color = const Color(0xFF181A20));
    canvas.drawCircle(c, r - 0.5, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = Colors.white.withValues(alpha: 0.10));
  }

  @override
  bool shouldRepaint(covariant _BasePintor old) => old.m.w != m.w || old.color != color || old.encendido != encendido;
}

/// El reflejo de una lámpara sobre el vinilo: dos cuñas de luz opuestas (el reflejo anisótropo de
/// los surcos) y un velo suave. No se mueve: la luz está quieta aunque el disco gire.
class _BrilloPintor extends CustomPainter {
  _BrilloPintor(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final luz = Color.lerp(Colors.white, color, 0.22)!;
    const nada = Colors.transparent;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.save();
    canvas.clipPath(Path()
      ..addOval(rect)
      ..addOval(Rect.fromCircle(center: c, radius: r * 0.35))
      ..fillType = PathFillType.evenOdd);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = SweepGradient(
          colors: [nada, luz.withValues(alpha: 0.16), nada, nada, luz.withValues(alpha: 0.12), nada, nada],
          stops: const [0.0, 0.065, 0.14, 0.5, 0.565, 0.64, 1.0],
          transform: const GradientRotation(-pi / 4.2),
        ).createShader(rect),
    );
    // un velo de luz arriba a la izquierda (la lámpara)
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.55, -0.6),
          radius: 0.9,
          colors: [Colors.white.withValues(alpha: 0.07), nada],
        ).createShader(rect),
    );
    canvas.restore();
    // el eje de metal en el centro
    final e = max(2.0, r * 0.028);
    canvas.drawCircle(c + Offset(0, e * 0.35), e * 1.15, Paint()..color = Colors.black.withValues(alpha: 0.55));
    canvas.drawCircle(
        c,
        e,
        Paint()
          ..shader = const RadialGradient(center: Alignment(-0.4, -0.4), colors: [Color(0xFFF1F3F6), Color(0xFF7D838E)])
              .createShader(Rect.fromCircle(center: c, radius: e)));
  }

  @override
  bool shouldRepaint(covariant _BrilloPintor old) => old.color != color;
}

/// El brazo: gira sobre su eje (arriba a la derecha), con su contrapeso detrás, el tubo y el cabezal
/// acodado. [posada] 0 = en su apoyo, fuera del disco; 1 = la aguja sobre los primeros surcos.
class _BrazoPintor extends CustomPainter {
  _BrazoPintor(this.m, this.posada);
  final _Medidas m;
  final double posada;

  /// Largo del tubo y del cabezal, y el codo del cabezal (hacia el centro del disco).
  static double _tubo(_Medidas m) => m.w * 0.47;
  static double _cabezal(_Medidas m) => m.w * 0.085;
  static const _codo = 0.42;

  /// En reposo el brazo cae casi recto, por fuera del plato.
  static const _reposo = 0.035;

  /// La punta de la aguja con el brazo girado [ang] (radianes, desde «hacia abajo»).
  static Offset puntaEn(_Medidas m, double ang) {
    final local = Offset(0, _tubo(m)) + Offset(-sin(_codo), cos(_codo)) * _cabezal(m);
    return m.pivote + _rotar(local, ang + _reposo);
  }

  /// Un punto del tubo (a [fraccion] de su largo) con el brazo en reposo: ahí va su apoyo.
  static Offset puntoDelTubo(_Medidas m, double fraccion) => m.pivote + _rotar(Offset(0, _tubo(m) * fraccion), _reposo);

  static Offset _rotar(Offset p, double a) => Offset(p.dx * cos(a) - p.dy * sin(a), p.dx * sin(a) + p.dy * cos(a));

  /// El giro con el que la aguja cae en los primeros surcos (al 88 % del radio), calculado para que
  /// quede SOBRE el disco a cualquier tamaño.
  static final _apoyos = <double, double>{};
  static double giroPosado(_Medidas m) {
    if (_apoyos.length > 24) _apoyos.clear(); // tamaños de una ventana que se estira: que no crezca sin fin
    return _giro(m);
  }

  static double _giro(_Medidas m) => _apoyos.putIfAbsent(m.w, () {
        final objetivo = m.radioDisco * 0.88;
        for (var a = 0.0; a < 1.4; a += 0.002) {
          if ((puntaEn(m, a) - m.centro).distance <= objetivo) return a;
        }
        return 0.5;
      });

  @override
  void paint(Canvas canvas, Size size) {
    final w = m.w;
    final ang = _reposo + giroPosado(m) * posada;
    // al moverse se levanta un poco: la sombra se separa a mitad del viaje
    final alzado = sin(posada * pi);
    final p = m.pivote;

    // la base del eje
    canvas.drawCircle(p + Offset(0, w * 0.01), w * 0.062, Paint()..color = Colors.black.withValues(alpha: 0.5)..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.015));
    canvas.drawCircle(
        p,
        w * 0.06,
        Paint()
          ..shader = const RadialGradient(center: Alignment(-0.4, -0.5), colors: [Color(0xFF5B616C), Color(0xFF22252C)])
              .createShader(Rect.fromCircle(center: p, radius: w * 0.06)));
    canvas.drawCircle(p, w * 0.06, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = Colors.white.withValues(alpha: 0.12));

    final tubo = _tubo(m);
    final cab = _cabezal(m);
    final grosor = w * 0.016;

    // la sombra de todo el brazo sobre el disco
    canvas.save();
    canvas.translate(p.dx + w * (0.012 + 0.02 * alzado), p.dy + w * (0.02 + 0.03 * alzado));
    canvas.rotate(ang);
    final sombra = Paint()
      ..color = Colors.black.withValues(alpha: 0.38 - 0.1 * alzado)
      ..strokeWidth = grosor * 1.2
      ..strokeCap = StrokeCap.round
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * (0.008 + 0.01 * alzado));
    canvas.drawLine(Offset.zero, Offset(0, tubo), sombra);
    canvas.drawLine(Offset(0, tubo), Offset(0, tubo) + Offset(-sin(_codo), cos(_codo)) * cab, sombra..strokeWidth = w * 0.045);
    canvas.restore();

    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(ang);
    // el contrapeso, detrás del eje
    final peso = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, -w * 0.075), width: w * 0.06, height: w * 0.07), Radius.circular(w * 0.012));
    canvas.drawRRect(
        peso,
        Paint()
          ..shader = const LinearGradient(colors: [Color(0xFF3A3F48), Color(0xFFA9AFB9), Color(0xFF4A4F59)])
              .createShader(peso.outerRect));
    canvas.drawLine(Offset(0, -w * 0.04), Offset.zero, Paint()..color = const Color(0xFF9DA3AD)..strokeWidth = grosor * 0.8);
    // el tubo, metálico (luz por un lado)
    final tuboRect = Rect.fromLTWH(-grosor / 2, 0, grosor, tubo);
    canvas.drawRRect(
        RRect.fromRectAndRadius(tuboRect, Radius.circular(grosor / 2)),
        Paint()
          ..shader = const LinearGradient(colors: [Color(0xFF8E949E), Color(0xFFF2F4F7), Color(0xFF9AA0AA)], stops: [0, 0.45, 1])
              .createShader(tuboRect));
    // la articulación del eje
    canvas.drawCircle(Offset.zero, w * 0.024, Paint()..color = const Color(0xFFC9CED6));
    canvas.drawCircle(Offset.zero, w * 0.011, Paint()..color = const Color(0xFF3A3F48));
    // el cabezal, acodado hacia el centro del disco, con la cápsula y la aguja
    canvas.translate(0, tubo);
    canvas.rotate(_codo);
    final cuerpo = RRect.fromRectAndRadius(
        Rect.fromLTWH(-w * 0.021, -w * 0.006, w * 0.042, cab + w * 0.008), Radius.circular(w * 0.008));
    canvas.drawRRect(
        cuerpo,
        Paint()
          ..shader = const LinearGradient(colors: [Color(0xFF2A2E36), Color(0xFF4B505A), Color(0xFF23262D)])
              .createShader(cuerpo.outerRect));
    canvas.drawRRect(cuerpo, Paint()..style = PaintingStyle.stroke..strokeWidth = 0.8..color = Colors.white.withValues(alpha: 0.22));
    // el dedo para levantarlo
    canvas.drawLine(Offset(w * 0.021, cab * 0.35), Offset(w * 0.045, cab * 0.25),
        Paint()..color = const Color(0xFFB9BEC7)..strokeWidth = max(1.0, w * 0.005)..strokeCap = StrokeCap.round);
    // la aguja: un punto claro en la punta
    canvas.drawCircle(Offset(0, cab), max(1.0, w * 0.005), Paint()..color = const Color(0xFFE8EAEE));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BrazoPintor old) => old.posada != posada || old.m.w != m.w;
}
