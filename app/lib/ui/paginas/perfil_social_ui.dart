// Lo social del perfil que es para todos (ver lib/nucleo/perfil_social.dart): la burbuja de la nota
// sobre la foto, el Aro Caudal, la llamita de la racha, el ánimo, la canción de presentación, la
// vitrina musical, la barra de «completa tu perfil», las visitas de la semana y la fiesta del
// cumpleaños. Las piezas que solo dibujan reciben todo por parámetro (así se prueban sin servidor);
// las hojas que guardan reciben la API.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../nucleo/cancion_perfil.dart' show CancionPerfil;
import '../../nucleo/dedicatorias.dart';
import '../../nucleo/disenos.dart';
import '../../nucleo/nube.dart' show ErrorNube;
import '../../nucleo/perfil_social.dart';
import 'mensajes_pagina.dart' show chatDe;
import '../../nucleo/social.dart';
import '../../reproduccion/reproductor.dart' show EstadoRepro;
import '../comunes.dart';
import '../premium/dedicatoria_ui.dart' show controlDeReproductor;
import '../premium/elegir_cancion.dart';
import '../servicios.dart';
import '../tema.dart';
import 'chat_musical_ui.dart' show InterruptorMostrarEscuchando;
import 'visto_ui.dart' show InterruptorConfirmacionesLectura;
import 'etiquetar_amigos.dart';
import 'notas_disenos.dart';
import 'perfil_comun.dart';
import '../../nucleo/duracion_segura.dart';
import '../premium/distintivos_donador_ui.dart' show TextoNotaDonador;
import '../../nucleo/premium.dart' show Premium;
import 'donar.dart' show AvisoDonar;

/// ¿Se pueden mover las cosas? (no con «reducir movimiento» del sistema)
bool animacionesActivas(BuildContext context) => !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

/// «hace un momento», «hace 5 min», «hace 3 h», «hace 2 días».
String haceCuanto(DateTime? t, [DateTime? ahora]) {
  if (t == null) return '';
  final d = (ahora ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'hace un momento';
  if (d.inMinutes < 60) return 'hace ${d.inMinutes} min';
  if (d.inHours < 24) return 'hace ${d.inHours} h';
  final dias = d.inDays;
  return dias == 1 ? 'hace 1 día' : 'hace $dias días';
}

/// El color del perfil teñido suavemente por el ánimo (si tiene).
Color colorConAnimo(Color base, Animo? animo) => animo == null ? base : Color.lerp(base, animo.tono, 0.45)!;

Future<T?> _hoja<T>(BuildContext context, Widget hijo) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: C.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (_) => hijo,
    );

Widget _asa() => Center(
      child: Container(
        margin: const EdgeInsets.only(top: 10, bottom: 6),
        width: 38,
        height: 4,
        decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2)),
      ),
    );

/// Un bucle de animación que se apaga solo con «reducir movimiento» o si [activo] es falso.
mixin _Bucle<T extends StatefulWidget> on State<T>, SingleTickerProviderStateMixin<T> {
  late final AnimationController bucle = AnimationController(vsync: this, duration: duracionBucle);
  Duration get duracionBucle;
  bool get bucleActivo => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ajustarBucle();
  }

  void _ajustarBucle() {
    if (bucleActivo && animacionesActivas(context)) {
      if (!bucle.isAnimating) bucle.repeat();
    } else {
      bucle.stop();
    }
  }

  @override
  void dispose() {
    bucle.dispose();
    super.dispose();
  }
}

// ============================================================ burbuja de la nota

/// La burbuja de la nota (como las notas de Instagram): carátula que gira, título y el texto. Flota
/// despacito sobre la foto. Sin [nota] y con [invitar], es la burbuja punteada de «+ Tu nota».
class BurbujaNota extends StatefulWidget {
  const BurbujaNota({super.key, this.nota, this.invitar = false, this.alPulsar, this.color, this.ancho = 150, this.animar = true,
      this.alEtiqueta, this.usuario = ''});

  final NotaMusical? nota;

  /// El autor, cuando la nota no lo trae (la del perfil que se mira): para la fuente de donador.
  final String usuario;

  /// Tocar el «con @x» de la nota (si lleva etiquetas). Sin esto, ese toque abre la nota como el resto.
  final ValueChanged<String>? alEtiqueta;
  final bool invitar;
  final VoidCallback? alPulsar;
  final Color? color;
  final double ancho;
  final bool animar;

  @override
  State<BurbujaNota> createState() => _BurbujaNotaState();
}

class _BurbujaNotaState extends State<BurbujaNota> with SingleTickerProviderStateMixin, _Bucle {
  @override
  Duration get duracionBucle => const Duration(seconds: 4);
  @override
  bool get bucleActivo => widget.animar && widget.nota != null;

  @override
  void didUpdateWidget(BurbujaNota old) {
    super.didUpdateWidget(old);
    _ajustarBucle();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.nota;
    if (n == null && !widget.invitar) return const SizedBox.shrink();
    if (n != null && n.estilo != DisenosNota.porDefecto) return _disenada(n);
    final tono = widget.color ?? C.acento;
    final k = widget.ancho / 150;
    final cuerpo = n == null
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.add_rounded, size: 16 * k, color: C.texto2),
            SizedBox(width: 4 * k),
            Flexible(
              child: Text('Tu nota', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5 * k, fontWeight: FontWeight.w700, color: C.texto2)),
            ),
          ])
        : Row(mainAxisSize: MainAxisSize.min, children: [
            AnimatedBuilder(
              animation: bucle,
              builder: (_, hijo) => Transform.rotate(angle: bucle.value * 2 * math.pi, child: hijo),
              child: Container(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: tono.withValues(alpha: 0.8), width: 1.5)),
                child: Portada(url: n.cancion.miniatura, lado: 24 * k, circulo: true),
              ),
            ),
            SizedBox(width: 6 * k),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                TextoNotaDonador(n.texto.isNotEmpty ? n.texto : n.cancion.titulo,
                    nota: n,
                    usuario: widget.usuario,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12 * k, fontWeight: FontWeight.w700, height: 1.15, color: const Color(0xFF111318))),
                Text('♪ ${n.cancion.titulo}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10 * k, fontWeight: FontWeight.w600, color: const Color(0xFF111318).withValues(alpha: 0.6))),
                if (n.etiquetas.isNotEmpty)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.alEtiqueta == null ? null : () => widget.alEtiqueta!(n.etiquetas.first.usuario),
                    child: Text(
                        'con @${n.etiquetas.first.usuario}${n.etiquetas.length > 1 ? ' +${n.etiquetas.length - 1}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10 * k, fontWeight: FontWeight.w800, color: Color.lerp(tono, const Color(0xFF111318), 0.45))),
                  ),
              ]),
            ),
          ]);
    final burbuja = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
      Container(
        constraints: BoxConstraints(maxWidth: widget.ancho),
        padding: EdgeInsets.symmetric(horizontal: 10 * k, vertical: 7 * k),
        decoration: BoxDecoration(
          color: n == null ? C.superficie2.withValues(alpha: 0.92) : Colors.white.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(18 * k),
          border: n == null ? Border.all(color: C.texto3, width: 1.2) : null,
          boxShadow: n == null
              ? null
              : [
                  BoxShadow(color: tono.withValues(alpha: 0.35), blurRadius: 18 * k, offset: Offset(0, 4 * k)),
                  BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 6 * k, offset: Offset(0, 2 * k)),
                ],
        ),
        child: cuerpo,
      ),
      // la colita de burbujas de pensamiento
      Padding(
        padding: EdgeInsets.only(right: widget.ancho * 0.28),
        child: Column(children: [
          SizedBox(height: 2 * k),
          _Punto(lado: 9 * k, vacio: n == null),
          SizedBox(height: 2 * k),
          Padding(padding: EdgeInsets.only(left: 8 * k), child: _Punto(lado: 5 * k, vacio: n == null)),
        ]),
      ),
    ]);
    return Semantics(
      button: widget.alPulsar != null,
      label: n == null
          ? 'Publicar una nota musical'
          : 'Nota: ${n.texto} · ${n.cancion.titulo}${n.etiquetas.isEmpty ? '' : ' · ${Etiquetas.frase(n.etiquetas)}'}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.alPulsar,
        child: AnimatedBuilder(
          animation: bucle,
          builder: (_, hijo) =>
              Transform.translate(offset: Offset(0, math.sin(bucle.value * 2 * math.pi) * 2.5 * k), child: hijo),
          child: burbuja,
        ),
      ),
    );
  }
}

extension on _BurbujaNotaState {
  /// Una nota con diseño (notas_disenos.dart): el mismo reloj de 4 s mueve el disco, el fondo y la
  /// flotación; quieta si no hay animaciones.
  Widget _disenada(NotaMusical n) {
    final k = widget.ancho / 150;
    return Semantics(
      button: widget.alPulsar != null,
      label: 'Nota (${DisenosNota.nombre(n.estilo)}): ${n.texto} · ${n.cancion.titulo}'
          '${n.etiquetas.isEmpty ? '' : ' · ${Etiquetas.frase(n.etiquetas)}'}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.alPulsar,
        child: AnimatedBuilder(
          animation: bucle,
          builder: (_, _) => Transform.translate(
            offset: Offset(0, math.sin(bucle.value * 2 * math.pi) * 2.5 * k),
            child: BurbujaNotaDisenada(
              nota: n,
              ancho: widget.ancho,
              t: bucle.value * 4,
              giro: bucle.value,
              tono: widget.color,
              alEtiqueta: widget.alEtiqueta,
              usuario: widget.usuario,
            ),
          ),
        ),
      ),
    );
  }
}

class _Punto extends StatelessWidget {
  const _Punto({required this.lado, required this.vacio});
  final double lado;
  final bool vacio;

  @override
  Widget build(BuildContext context) => Container(
        width: lado,
        height: lado,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: vacio ? C.superficie2 : Colors.white.withValues(alpha: 0.95),
          border: vacio ? Border.all(color: C.texto3) : null,
        ),
      );
}

// ============================================================ Aro Caudal

/// El aro que se desbloquea al completar el perfil: un degradado de los colores de Caudal que gira
/// despacio y brilla. Envuelve la foto sin cambiar su tamaño total.
class AroCaudal extends StatefulWidget {
  const AroCaudal({super.key, required this.radio, required this.child, this.animar = true, this.grosor = 3.5});
  final double radio;
  final Widget child;
  final bool animar;
  final double grosor;

  static const colores = [Color(0xFF22D3EE), Color(0xFF7C5CFF), Color(0xFFFF4FA3), Color(0xFFFFC857), Color(0xFF22D3EE)];

  @override
  State<AroCaudal> createState() => _AroCaudalState();
}

class _AroCaudalState extends State<AroCaudal> with SingleTickerProviderStateMixin, _Bucle {
  @override
  Duration get duracionBucle => const Duration(seconds: 6);
  @override
  bool get bucleActivo => widget.animar;

  @override
  Widget build(BuildContext context) {
    final lado = widget.radio * 2 + widget.grosor * 2 + 6;
    return Semantics(
      label: 'Aro Caudal: perfil completo',
      child: SizedBox(
        width: lado,
        height: lado,
        child: Stack(alignment: Alignment.center, children: [
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: bucle,
              builder: (_, _) => CustomPaint(
                size: Size.square(lado),
                painter: _PintorAro(giro: bucle.value * 2 * math.pi, grosor: widget.grosor),
              ),
            ),
          ),
          widget.child,
        ]),
      ),
    );
  }
}

class _PintorAro extends CustomPainter {
  _PintorAro({required this.giro, required this.grosor});
  final double giro;
  final double grosor;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - grosor / 2 - 1;
    final rect = Rect.fromCircle(center: c, radius: r);
    final degradado = SweepGradient(colors: AroCaudal.colores, transform: GradientRotation(giro));
    canvas.drawCircle(c, r, Paint()
      ..shader = degradado.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor + 4
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
    canvas.drawCircle(c, r, Paint()
      ..shader = degradado.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor);
    // una chispa que recorre el aro
    final chispa = c + Offset(math.cos(giro * 2 - math.pi / 2), math.sin(giro * 2 - math.pi / 2)) * r;
    canvas.drawCircle(chispa, grosor * 0.9, Paint()..color = Colors.white.withValues(alpha: 0.9));
  }

  @override
  bool shouldRepaint(_PintorAro old) => old.giro != giro || old.grosor != grosor;
}

// ============================================================ racha

/// La llamita de la racha: tiembla y respira; más días, llama más grande y más dorada.
class LlamaRacha extends StatefulWidget {
  const LlamaRacha({super.key, required this.racha, this.compacta = false, this.animar = true, this.tinta});
  final Racha racha;
  final bool compacta;
  final bool animar;
  final Color? tinta;

  @override
  State<LlamaRacha> createState() => _LlamaRachaState();
}

class _LlamaRachaState extends State<LlamaRacha> with SingleTickerProviderStateMixin, _Bucle {
  @override
  Duration get duracionBucle => const Duration(milliseconds: 1400);
  @override
  bool get bucleActivo => widget.animar && widget.racha.actual > 0;

  @override
  Widget build(BuildContext context) {
    final n = widget.racha.actual;
    final viva = n > 0;
    final lado = widget.compacta ? 18.0 : 22.0;
    return Semantics(
      label: viva ? 'Racha: ${widget.racha.texto}' : 'Sin racha ahora',
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: widget.compacta ? 9 : 11, vertical: widget.compacta ? 4 : 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: viva
              ? LinearGradient(colors: [const Color(0xFFFF7A45).withValues(alpha: 0.28), const Color(0xFFFFC857).withValues(alpha: 0.16)])
              : null,
          color: viva ? null : C.superficie2,
          border: Border.all(color: viva ? const Color(0xFFFF9A3C).withValues(alpha: 0.55) : C.borde),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            width: lado,
            height: lado,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: bucle,
                builder: (_, _) => CustomPaint(painter: _PintorLlama(t: bucle.value, viva: viva, fuerza: (n / 30).clamp(0.0, 1.0))),
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(viva ? '$n' : '0',
              style: TextStyle(
                  fontSize: widget.compacta ? 13.5 : 15.5,
                  fontWeight: FontWeight.w900,
                  color: widget.tinta ?? (viva ? const Color(0xFFFFD08A) : C.texto3))),
          if (!widget.compacta) ...[
            const SizedBox(width: 4),
            Text(n == 1 ? 'día' : 'días', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: widget.tinta ?? C.texto2)),
          ],
        ]),
      ),
    );
  }
}

class _PintorLlama extends CustomPainter {
  _PintorLlama({required this.t, required this.viva, required this.fuerza});
  final double t;
  final bool viva;
  final double fuerza;

  Path _llama(Size s, double ancho, double alto, double vaiven) {
    final w = s.width, h = s.height;
    final cx = w / 2 + vaiven;
    final base = h * 0.98;
    final punta = base - h * alto;
    return Path()
      ..moveTo(cx, punta)
      ..cubicTo(cx + w * 0.42 * ancho, base - h * alto * 0.55, cx + w * 0.4 * ancho, base, cx, base)
      ..cubicTo(cx - w * 0.4 * ancho, base, cx - w * 0.42 * ancho, base - h * alto * 0.55, cx, punta)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final a = t * 2 * math.pi;
    final vaiven = math.sin(a) * size.width * 0.05;
    final latido = 0.92 + 0.08 * math.sin(a * 2);
    if (!viva) {
      canvas.drawPath(_llama(size, 0.9, 0.85, 0), Paint()..color = C.texto3);
      return;
    }
    final rect = Offset.zero & size;
    canvas.drawPath(
        _llama(size, 1.0, 0.95 * latido, vaiven),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [const Color(0xFFFF3D2E), Color.lerp(const Color(0xFFFF7A45), const Color(0xFFFFC857), fuerza)!],
          ).createShader(rect));
    canvas.drawPath(
        _llama(size, 0.55, 0.55 * (2 - latido), -vaiven * 0.6),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xFFFFC857), Color(0xFFFFF4C2)],
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_PintorLlama old) => old.t != t || old.viva != viva || old.fuerza != fuerza;
}

// ============================================================ ánimo

/// El ánimo del momento: el emoji con su color. En el mío, sin ánimo, invita a elegirlo.
class ChipAnimo extends StatelessWidget {
  const ChipAnimo({super.key, this.animo, this.alPulsar, this.propio = false});
  final Animo? animo;
  final VoidCallback? alPulsar;
  final bool propio;

  @override
  Widget build(BuildContext context) {
    final a = animo;
    if (a == null && !propio) return const SizedBox.shrink();
    final tono = a?.tono ?? C.texto3;
    return Semantics(
      button: alPulsar != null,
      label: a == null ? 'Elegir mi ánimo' : 'Ánimo: ${a.nombre}',
      excludeSemantics: true,
      child: Pulsable(
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: alPulsar,
          child: AnimatedContainer(
            duration: Mov.color,
            curve: Mov.curva,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: a == null ? C.superficie2 : tono.withValues(alpha: 0.2),
              border: Border.all(color: a == null ? C.borde : tono.withValues(alpha: 0.6)),
              boxShadow: a == null ? null : [BoxShadow(color: tono.withValues(alpha: 0.35), blurRadius: 14)],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(a?.emoji ?? '🙂', style: const TextStyle(fontSize: 16)),
              const SizedBox(width: 6),
              Text(a?.nombre ?? 'Tu ánimo',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: a == null ? C.texto2 : Color.lerp(tono, Colors.white, 0.55))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Elegir el ánimo: emoji + color de la paleta curada. Devuelve el ánimo, o `null` dentro de un
/// registro con `quitar` para borrarlo; nada si se cierra.
Future<({Animo? animo})?> elegirAnimo(BuildContext context, Animo? actual) =>
    _hoja<({Animo? animo})>(context, _HojaAnimo(actual: actual));

class _HojaAnimo extends StatefulWidget {
  const _HojaAnimo({this.actual});
  final Animo? actual;

  @override
  State<_HojaAnimo> createState() => _HojaAnimoState();
}

class _HojaAnimoState extends State<_HojaAnimo> {
  late String _emoji = widget.actual?.emoji ?? PaletaPerfil.emojisAnimo.first;
  late String _color = widget.actual?.color ?? PaletaPerfil.coloresAnimo[6].$2;

  @override
  Widget build(BuildContext context) {
    final tono = PaletaPerfil.colorDe(_color);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _asa(),
          const Text('¿Cómo te sientes?', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          const Text('Tu ánimo tiñe tu perfil con su color. Lo ve quien puede ver tu perfil.', style: estiloSecundario),
          const SizedBox(height: 16),
          // vista previa
          Center(
            child: AnimatedContainer(
              duration: Mov.color,
              curve: Mov.curva,
              width: 96,
              height: 96,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [tono.withValues(alpha: 0.55), tono.withValues(alpha: 0.05)]),
                boxShadow: [BoxShadow(color: tono.withValues(alpha: 0.45), blurRadius: 30)],
              ),
              child: AnimatedSwitcher(
                duration: Mov.normal,
                transitionBuilder: (h, a) => ScaleTransition(scale: a, child: h),
                child: Text(_emoji, key: ValueKey(_emoji), style: const TextStyle(fontSize: 46)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Center(child: Text(PaletaPerfil.nombresAnimo[_emoji] ?? '', style: const TextStyle(fontWeight: FontWeight.w800))),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in PaletaPerfil.emojisAnimo)
              Semantics(
                button: true,
                selected: e == _emoji,
                label: PaletaPerfil.nombresAnimo[e],
                child: InkResponse(
                  onTap: () => setState(() => _emoji = e),
                  radius: 28,
                  child: AnimatedContainer(
                    duration: Mov.rapido,
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: e == _emoji ? tono.withValues(alpha: 0.25) : C.superficie2,
                      border: Border.all(color: e == _emoji ? tono : Colors.transparent, width: 2),
                    ),
                    child: Text(e, style: const TextStyle(fontSize: 24)),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 18),
          const Text('Color', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 12, children: [
            for (final (nombre, hex) in PaletaPerfil.coloresAnimo)
              Semantics(
                button: true,
                selected: hex == _color,
                label: nombre,
                child: InkResponse(
                  onTap: () => setState(() => _color = hex),
                  radius: 24,
                  child: AnimatedContainer(
                    duration: Mov.rapido,
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: PaletaPerfil.colorDe(hex),
                      border: Border.all(color: hex == _color ? Colors.white : Colors.transparent, width: 3),
                      boxShadow: hex == _color ? [BoxShadow(color: PaletaPerfil.colorDe(hex).withValues(alpha: 0.6), blurRadius: 12)] : null,
                    ),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 22),
          Row(children: [
            if (widget.actual != null)
              TextButton(
                onPressed: () => Navigator.of(context).pop((animo: null)),
                child: const Text('Quitar mi ánimo'),
              ),
            const Spacer(),
            FilledButton(
              onPressed: () => Navigator.of(context).pop((animo: Animo(emoji: _emoji, color: _color))),
              style: FilledButton.styleFrom(backgroundColor: tono, foregroundColor: Colors.black, shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12)),
              child: const Text('Listo', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ============================================================ notas: publicar y ver

/// Publicar (o cambiar) mi nota: una canción del buscador y un texto corto opcional.
Future<NotaMusical?> publicarNota(BuildContext context, PerfilSocialApi api, {bool perfilPublico = false, NotaMusical? actual}) =>
    _hoja<NotaMusical>(context, _HojaPublicarNota(api: api, publico: perfilPublico, actual: actual));

class _HojaPublicarNota extends StatefulWidget {
  const _HojaPublicarNota({required this.api, required this.publico, this.actual});
  final PerfilSocialApi api;
  final bool publico;
  final NotaMusical? actual;

  @override
  State<_HojaPublicarNota> createState() => _HojaPublicarNotaState();
}

class _HojaPublicarNotaState extends State<_HojaPublicarNota> {
  late CancionFav? _cancion = widget.actual?.cancion;
  late final _texto = TextEditingController(text: widget.actual?.texto ?? '');

  /// Amigos etiquetados (al cambiar la nota se parte de los que ya tenía).
  late List<PersonaBreve> _etiquetas = [...?widget.actual?.etiquetas.take(Etiquetas.maxNota)];

  /// El diseño de la burbuja (al cambiar la nota se parte del que tenía).
  late String _estilo = widget.actual?.estilo ?? DisenosNota.porDefecto;
  bool _ocupado = false;
  String? _error;

  /// Un diseño exclusivo sin beneficios: se ve en la vista previa, pero no se publica. (Si ya la tenía
  /// publicada así y dejó de donar, puede cambiar el texto o la canción sin perderlo: el servidor solo la
  /// pasaría a su pariente de siempre, así que se avisa igual.)
  bool get _exclusivoBloqueado => DisenosNota.esExclusivo(_estilo) && !Premium.i.activo;

  @override
  void dispose() {
    _texto.dispose();
    super.dispose();
  }

  Future<void> _elegir() async {
    final p = await elegirCancion(context, titulo: 'La canción de tu nota');
    if (p == null || !mounted) return;
    if (!esCancionEnLinea(p)) {
      setState(() => _error = 'Elige una canción del buscador: las de tu teléfono no las pueden escuchar los demás.');
      return;
    }
    setState(() {
      _cancion = CancionFav.dePista(p);
      _error = null;
    });
  }

  Future<void> _publicar() async {
    final c = _cancion;
    if (c == null || _ocupado) return;
    setState(() => _ocupado = true);
    try {
      final n = await widget.api.publicarNota(c, _texto.text, etiquetas: [for (final p in _etiquetas) p.usuario], estilo: _estilo);
      if (mounted) Navigator.of(context).pop(n);
    } catch (e) {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _error = Social.error(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _cancion;
    final vista = c == null
        ? null
        : NotaMusical(id: 1, cancion: c, texto: _texto.text.trim(), vence: DateTime.now().add(const Duration(hours: 24)),
            etiquetas: _etiquetas, estilo: _estilo);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _asa(),
            Text(widget.actual == null ? 'Tu nota musical' : 'Cambiar tu nota',
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(
                widget.publico
                    ? 'Dura 24 horas. La ven tus amigos y cualquiera que abra tu perfil, porque es público.'
                    : 'Dura 24 horas. La ven tus amigos, arriba de tu foto y en su fila de notas.',
                style: estiloSecundario),
            const SizedBox(height: 18),
            Center(
              child: AnimatedSwitcher(
                duration: Mov.normal,
                child: vista == null
                    ? BurbujaNota(key: const ValueKey('vacia'), invitar: true, alPulsar: _elegir, ancho: 170)
                    : BurbujaNota(key: const ValueKey('nota'), nota: vista, alPulsar: _elegir, ancho: 190),
              ),
            ),
            const SizedBox(height: 14),
            Pulsable(
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _ocupado ? null : _elegir,
                child: Container(
                  padding: const EdgeInsets.all(Esp.m),
                  decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.borde)),
                  child: Row(children: [
                    Portada(url: c?.miniatura ?? '', lado: 52, radio: 10, icono: Icons.music_note_rounded),
                    const SizedBox(width: 12),
                    Expanded(
                      child: c == null
                          ? const Text('Elegir una canción', style: TextStyle(fontWeight: FontWeight.w700, color: C.texto2))
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(c.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                              Text(c.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                            ]),
                    ),
                    Icon(c == null ? Icons.search_rounded : Icons.swap_horiz_rounded, color: C.texto2),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _texto,
              maxLength: PaletaPerfil.maxTextoNota,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Algo corto (si quieres)',
                hintText: '¿Qué te hace sentir esta canción?',
                prefixIcon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                filled: true,
                fillColor: C.superficie2,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            EditorEtiquetas(
              etiquetas: _etiquetas,
              tope: Etiquetas.maxNota,
              activo: !_ocupado,
              alCambiar: (l) => setState(() => _etiquetas = l),
            ),
            const SizedBox(height: 10),
            Row(children: [
              const Icon(Icons.auto_awesome_rounded, size: 18, color: C.texto2),
              const SizedBox(width: 8),
              const Text('Diseño', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              const Spacer(),
              Text(DisenosNota.nombre(_estilo), style: const TextStyle(fontWeight: FontWeight.w700, color: C.texto2)),
            ]),
            const SizedBox(height: 8),
            SelectorDisenoNota(
              nota: vista == null ? null : NotaMusical(id: 1, cancion: vista.cancion, texto: vista.texto, etiquetas: vista.etiquetas),
              elegido: _estilo,
              desbloqueado: Premium.i.activo,
              alElegir: _ocupado
                  ? (_) {}
                  : (e) => setState(() {
                        _estilo = e;
                        _error = null;
                      }),
              burbuja: (n, animar) => BurbujaNota(nota: n, ancho: 104, animar: animar),
            ),
            if (_exclusivoBloqueado)
              Container(
                key: const ValueKey('invitacion_nota_exclusiva'),
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFCF5A).withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFFFCF5A).withValues(alpha: 0.35)),
                ),
                child: Column(children: [
                  Text('«${DisenosNota.nombre(_estilo)}» es de donadores: arriba ves cómo quedaría tu nota. '
                      'Para publicarla así, dona o canjea un código de prueba.',
                      textAlign: TextAlign.center, style: estiloDetalle),
                  const AvisoDonar(),
                ]),
              ),
            const SizedBox(height: 8),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 6),
                child: Text(_error!, style: const TextStyle(color: C.error, fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 6),
            FilledButton.icon(
              onPressed: c == null || _ocupado || _exclusivoBloqueado ? null : _publicar,
              icon: _ocupado
                  ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: C.acentoTexto))
                  : const Icon(Icons.send_rounded),
              label: Text(widget.actual == null ? 'Publicar nota' : 'Cambiar nota'),
              style: FilledButton.styleFrom(
                  backgroundColor: C.acento, foregroundColor: C.acentoTexto,
                  minimumSize: const Size.fromHeight(50), shape: const StadiumBorder(),
                  textStyle: const TextStyle(fontWeight: FontWeight.w900)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Ver una nota: la canción en grande, el texto, escucharla y reaccionar (amigos) o ver quién
/// reaccionó y cambiarla o borrarla (la mía). [alCambiar] recibe la nota como quedó (null = borrada).
Future<void> verNota(BuildContext context, PerfilSocialApi api, NotaMusical nota,
        {required String usuario, String nombre = '', bool puedeReaccionar = false, bool perfilPublico = false,
        ValueChanged<NotaMusical?>? alCambiar}) =>
    _hoja<void>(context, _HojaNota(api: api, nota: nota, usuario: usuario, nombre: nombre,
        puedeReaccionar: puedeReaccionar, publico: perfilPublico, alCambiar: alCambiar));

class _HojaNota extends StatefulWidget {
  const _HojaNota({required this.api, required this.nota, required this.usuario, required this.nombre,
      required this.puedeReaccionar, required this.publico, this.alCambiar});
  final PerfilSocialApi api;
  final NotaMusical nota;
  final String usuario;
  final String nombre;
  final bool puedeReaccionar;
  final bool publico;
  final ValueChanged<NotaMusical?>? alCambiar;

  @override
  State<_HojaNota> createState() => _HojaNotaState();
}

class _HojaNotaState extends State<_HojaNota> with SingleTickerProviderStateMixin, _Bucle {
  late NotaMusical _n = widget.nota;
  bool _ocupado = false;

  @override
  Duration get duracionBucle => const Duration(seconds: 8);

  Future<void> _escuchar() async {
    final s = Caudal.leer(context);
    if (!_n.esMia) unawaited(widget.api.registrarEscucha(widget.usuario, 'nota'));
    await s.reproducirPista(context, _n.cancion.comoPista());
  }

  final _campo = TextEditingController();
  bool _enviando = false;

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  /// El corazón: se pinta al momento y, si el servidor no lo acepta, vuelve como estaba sin avisos.
  Future<void> _meGusta() async {
    if (_ocupado) return;
    final antes = _n;
    final si = !_n.meGusta;
    setState(() {
      _ocupado = true;
      _n = _n.conMeGusta(si);
    });
    try {
      final r = await widget.api.meGustaNota(_n.id, si);
      if (r != null && mounted) setState(() => _n = r);
      widget.alCambiar?.call(r ?? _n);
    } catch (_) {
      if (mounted) setState(() => _n = antes);
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  /// Responder: llega como mensaje al chat con su autor, con la nota citada.
  Future<void> _responder() async {
    final t = RespuestaNota.limpiar(_campo.text);
    if (t.isEmpty || _enviando) return;
    final s = Caudal.leer(context);
    final chat = chatDe(context);
    setState(() => _enviando = true);
    try {
      try {
        await widget.api.responderNota(_n.id, t);
      } catch (e) {
        // el servidor aún no tiene responder_nota: se manda por el chat de siempre
        if (!faltaEnServidor(e) || chat == null) rethrow;
        final p = await chat.buscar(widget.usuario);
        if (p == null || !p.esAmigo) throw const ErrorNube('Solo sus amigos pueden responder a su nota.');
        final id = await chat.abrir(p.id);
        await chat.enviar(id, pista: RespuestaNota.tarjeta(_n));
        await chat.enviar(id, texto: t);
      }
      _campo.clear();
      if (mounted) FocusScope.of(context).unfocus();
      s.avisar('Enviado. A ${widget.nombre.isEmpty ? '@${widget.usuario}' : widget.nombre} le llega por el chat.');
    } catch (e) {
      s.avisar(Social.error(e));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  Future<void> _borrar() async {
    final si = await confirmar(context, '¿Borrar tu nota?', 'Dejará de verse en tu perfil y en la fila de tus amigos.');
    if (!si || !mounted) return;
    try {
      await widget.api.borrarNota();
      widget.alCambiar?.call(null);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) Caudal.leer(context).avisar(Social.error(e));
    }
  }

  /// La carátula que gira dentro de un vinilo.
  Widget _discoNota(NotaMusical n, double lado) => SizedBox(
        width: lado,
        height: lado,
        child: AnimatedBuilder(
          animation: bucle,
          builder: (_, hijo) => Transform.rotate(angle: bucle.value * 2 * math.pi, child: hijo),
          child: RepaintBoundary(
            child: Stack(alignment: Alignment.center, children: [
              Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(colors: [Color(0xFF2A2D35), Color(0xFF0B0C10)], stops: [0.3, 1]),
                  boxShadow: [BoxShadow(color: C.acento.withValues(alpha: 0.3), blurRadius: 40 * lado / 190)],
                ),
              ),
              for (final r in [0.92, 0.8, 0.68])
                FractionallySizedBox(
                  widthFactor: r,
                  heightFactor: r,
                  child: DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.06)))),
                ),
              ClipOval(child: Portada(url: n.cancion.miniatura, lado: lado * 104 / 190, circulo: true)),
              Container(width: 12, height: 12, decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF0B0C10))),
            ]),
          ),
        ),
      );

  Future<void> _cambiar() async {
    final n = await publicarNota(context, widget.api, perfilPublico: widget.publico, actual: _n);
    if (n == null) return;
    widget.alCambiar?.call(n);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final n = _n;
    final horas = n.horasRestantes();
    return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(children: [
            _asa(),
            Text(n.esMia ? 'Tu nota' : 'Nota de ${widget.nombre.isEmpty ? '@${widget.usuario}' : widget.nombre}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            if (horas > 0)
              Text(horas == 1 ? 'Queda menos de 1 hora' : 'Quedan $horas horas', style: estiloDetalle),
            const SizedBox(height: 18),
            if (n.estilo == DisenosNota.porDefecto) ...[
              // el disco: carátula que gira dentro de un vinilo
              _discoNota(n, 190),
              const SizedBox(height: 18),
              if (n.texto.isNotEmpty) ...[
                Text('“${n.texto}”', textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, fontStyle: FontStyle.italic, height: 1.25)),
                const SizedBox(height: 10),
              ],
            ] else ...[
              // con diseño: la burbuja en grande sobre su escenario, y el disco debajo
              AnimatedBuilder(
                animation: bucle,
                builder: (_, hijo) => EscenarioNota(
                  estilo: n.estilo,
                  t: bucle.value * 8,
                  alto: 320,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    BurbujaNotaDisenada(nota: n, ancho: 230, t: bucle.value * 8, giro: bucle.value * 2, lineas: 3),
                    const SizedBox(height: 6),
                    hijo!,
                  ]),
                ),
                child: _discoNota(n, 150),
              ),
              const SizedBox(height: 14),
            ],
            Text(n.cancion.titulo, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text(n.cancion.artista, textAlign: TextAlign.center, style: estiloSecundario),
            if (n.etiquetas.isNotEmpty) ...[
              const SizedBox(height: 6),
              LineaEtiquetas(etiquetas: n.etiquetas, alTocar: (u) => abrirPerfil(context, u)),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _escuchar,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Escuchar'),
              style: FilledButton.styleFrom(backgroundColor: C.acento, foregroundColor: C.acentoTexto, shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 12), textStyle: const TextStyle(fontWeight: FontWeight.w900)),
            ),
            if (!n.esMia && widget.puedeReaccionar) ...[
              const SizedBox(height: 16),
              Row(children: [
                BotonMeGusta(activo: n.meGusta, alPulsar: _meGusta, color: C.texto),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _campo,
                    maxLength: 300,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _responder(),
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: 'Responder…',
                      filled: true,
                      fillColor: C.superficie2,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Enviar',
                  onPressed: _enviando ? null : _responder,
                  icon: _enviando
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.send_rounded),
                ),
              ]),
            ],
            if (n.esMia) ...[
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerLeft,
                child: Row(children: [
                  const Icon(Icons.favorite_rounded, size: 18, color: colorMeGusta),
                  const SizedBox(width: 6),
                  Text(n.reacciones.isEmpty
                      ? 'Aún no hay me gusta'
                      : (n.reacciones.length == 1 ? 'Le gustó a 1 persona' : 'Le gustó a ${n.reacciones.length} personas'),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
              ),
              for (final r in n.reacciones)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: AvatarPerfil(nombre: r.persona.visible, fotoUrl: r.persona.fotoUrl, radio: 20),
                  title: Text(r.persona.visible, style: const TextStyle(fontWeight: FontWeight.w700)),
                  trailing: const Icon(Icons.favorite_rounded, size: 18, color: colorMeGusta),
                  onTap: () => abrirPerfil(context, r.persona.usuario),
                ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _borrar,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Borrar'),
                    style: OutlinedButton.styleFrom(shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(vertical: 12)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _cambiar,
                    icon: const Icon(Icons.edit_rounded),
                    label: const Text('Cambiar'),
                    style: FilledButton.styleFrom(shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(vertical: 12)),
                  ),
                ),
              ]),
            ],
          ]),
        ),
    );
  }
}

// ============================================================ canción de presentación

/// La franja de la canción de presentación. En el perfil de otra persona suena sola un fragmento
/// (≈15 s) si no hay música sonando y la persona no lo apagó; un toque la calla. En el mío solo se ve
/// (y se cambia con el lápiz).
class FranjaPresentacion extends StatefulWidget {
  const FranjaPresentacion({
    super.key,
    required this.presentacion,
    required this.usuario,
    required this.color,
    this.api,
    this.propia = false,
    this.alEditar,
    this.sonarSola = true,
    this.textoInvitacion = 'Elige un fragmento que suene cuando alguien abra tu perfil.',
  });

  final Presentacion? presentacion;
  final String usuario;
  final Color color;
  final PerfilSocialApi? api;
  final bool propia;
  final VoidCallback? alEditar;

  /// Para las pruebas: false = nunca intenta sonar sola.
  final bool sonarSola;

  /// Lo que dice la invitación del perfil propio sin presentación.
  final String textoInvitacion;

  @override
  State<FranjaPresentacion> createState() => _FranjaPresentacionState();
}

class _FranjaPresentacionState extends State<FranjaPresentacion> with SingleTickerProviderStateMixin, _Bucle {
  SonarFragmento? _sonador;
  bool _sonando = false;
  bool _ofrecerApagar = false;
  Servicios? _s;

  @override
  Duration get duracionBucle => const Duration(milliseconds: 900);
  @override
  bool get bucleActivo => _sonando;

  @override
  void initState() {
    super.initState();
    if (!widget.propia && widget.sonarSola && widget.presentacion != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _quizasSonar());
    }
  }

  Future<void> _quizasSonar() async {
    if (!mounted) return;
    final p = widget.presentacion;
    if (p == null) return;
    try {
      _s = Caudal.leer(context);
    } catch (_) {
      return;
    }
    final r = _s!.reproductor;
    // si ya hay música, solo se muestra
    if (r.estado == EstadoRepro.sonando || r.estado == EstadoRepro.cargando) return;
    if (!await PreferenciasPerfilSocial.presentacionesSuenan() || !mounted) return;
    // si el perfil tiene canción de donador (cancion_perfil.dart), suena esa y no esta
    final hayDeDonador = CancionPerfil.tieneCancion(widget.usuario);
    if (hayDeDonador != null && (await hayDeDonador || !mounted)) return;
    final sonador = SonarFragmento(controlDeReproductor(r), largo: PaletaPerfil.duracionPresentacion);
    _sonador = sonador;
    setState(() => _sonando = true);
    _ajustarBucle();
    unawaited(widget.api?.registrarEscucha(widget.usuario, 'presentacion'));
    await sonador.iniciar(p.cancion.comoPista(), Dedicatoria(mensaje: '', inicio: p.inicio));
    if (mounted && identical(_sonador, sonador)) {
      setState(() => _sonando = false);
      _ajustarBucle();
    }
  }

  /// Callar el fragmento (sin tocar lo que la persona haya puesto después).
  Future<void> _callar() async {
    final sonador = _sonador;
    final s = _s;
    if (sonador == null) return;
    sonador.cancelar();
    _sonador = null;
    final p = widget.presentacion;
    if (s != null && p != null && '${s.reproductor.actual?['video_id'] ?? ''}' == p.cancion.videoId &&
        s.reproductor.estado == EstadoRepro.sonando) {
      await s.reproductor.pausar();
    }
    if (mounted) {
      setState(() {
        _sonando = false;
        _ofrecerApagar = true;
      });
      _ajustarBucle();
    }
  }

  Future<void> _escucharCompleta() async {
    final p = widget.presentacion;
    if (p == null) return;
    _sonador?.cancelar(); // que no la pause al cumplir los 15 s
    _sonador = null;
    setState(() => _sonando = false);
    _ajustarBucle();
    if (!widget.propia) unawaited(widget.api?.registrarEscucha(widget.usuario, 'presentacion'));
    await Caudal.leer(context).reproducirPista(context, p.cancion.comoPista());
  }

  @override
  void dispose() {
    // al salir del perfil, el fragmento se calla (si lo que suena sigue siendo él)
    final sonador = _sonador;
    final s = _s;
    final p = widget.presentacion;
    if (sonador != null) {
      sonador.cancelar();
      if (s != null && p != null && '${s.reproductor.actual?['video_id'] ?? ''}' == p.cancion.videoId &&
          s.reproductor.estado == EstadoRepro.sonando) {
        unawaited(s.reproductor.pausar());
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.presentacion;
    if (p == null) {
      if (!widget.propia) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
        child: _Invitacion(
          icono: Icons.queue_music_rounded,
          titulo: 'Canción de presentación',
          texto: widget.textoInvitacion,
          color: widget.color,
          alPulsar: widget.alEditar,
        ),
      );
    }
    final tono = widget.color;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Column(children: [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 8, 6, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: LinearGradient(colors: [tono.withValues(alpha: _sonando ? 0.32 : 0.18), C.superficie.withValues(alpha: 0.9)]),
            border: Border.all(color: tono.withValues(alpha: _sonando ? 0.6 : 0.3)),
          ),
          child: Row(children: [
            Portada(url: p.cancion.miniatura, lado: 38, circulo: true),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  if (_sonando) ...[
                    _Ecualizador(animacion: bucle, color: Color.lerp(tono, Colors.white, 0.4)!),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(_sonando ? 'Sonando su presentación' : (widget.propia ? 'Tu presentación' : 'Su presentación'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: Color.lerp(tono, Colors.white, 0.5))),
                  ),
                ]),
                Text('${p.cancion.titulo} · ${p.cancion.artista}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              ]),
            ),
            if (_sonando)
              IconButton(
                tooltip: 'Silenciar',
                icon: const Icon(Icons.volume_off_rounded),
                onPressed: _callar,
              )
            else
              IconButton(
                tooltip: 'Escuchar completa',
                icon: Icon(Icons.play_circle_fill_rounded, color: tono, size: 30),
                onPressed: _escucharCompleta,
              ),
            if (widget.propia && widget.alEditar != null)
              IconButton(tooltip: 'Cambiar mi presentación', icon: const Icon(Icons.edit_rounded, size: 20), onPressed: widget.alEditar),
          ]),
        ),
        AnimatedSize(
          duration: Mov.normal,
          curve: Mov.curva,
          child: !_ofrecerApagar
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    const Expanded(child: Text('¿Prefieres que no suenen solas al abrir perfiles?', style: estiloDetalle)),
                    TextButton(
                      onPressed: () async {
                        await PreferenciasPerfilSocial.ponerPresentacionesSuenan(false);
                        if (!mounted) return;
                        setState(() => _ofrecerApagar = false);
                        Caudal.leer(this.context).avisar('Listo: las presentaciones ya no sonarán solas.');
                      },
                      child: const Text('No volver a sonar'),
                    ),
                  ]),
                ),
        ),
      ]),
    );
  }
}

class _Ecualizador extends StatelessWidget {
  const _Ecualizador({required this.animacion, required this.color});
  final Animation<double> animacion;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: animacion,
        builder: (_, _) => Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 3; i++)
            Container(
              margin: const EdgeInsets.only(right: 1.5),
              width: 2.5,
              height: 4 + 6 * (0.5 + 0.5 * math.sin((animacion.value + i * 0.33) * 2 * math.pi)).abs(),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
            ),
        ]),
      );
}

/// Elegir la canción de presentación y desde qué segundo suena. Devuelve la nueva, o `quitar`.
Future<({Presentacion? presentacion})?> elegirPresentacion(BuildContext context, Presentacion? actual) =>
    _hoja<({Presentacion? presentacion})>(context, _HojaPresentacion(actual: actual));

class _HojaPresentacion extends StatefulWidget {
  const _HojaPresentacion({this.actual});
  final Presentacion? actual;

  @override
  State<_HojaPresentacion> createState() => _HojaPresentacionState();
}

class _HojaPresentacionState extends State<_HojaPresentacion> {
  late CancionFav? _c = widget.actual?.dePortada == true ? null : widget.actual?.cancion;
  late double _inicio = (widget.actual?.inicio ?? 0).toDouble();
  String? _error;

  Future<void> _elegir() async {
    final p = await elegirCancion(context, titulo: 'Tu canción de presentación');
    if (p == null || !mounted) return;
    if (!esCancionEnLinea(p)) {
      setState(() => _error = 'Elige una canción del buscador: las de tu teléfono no suenan en otros teléfonos.');
      return;
    }
    final dur = segundosDe(p['duracion']);
    setState(() {
      _c = CancionFav.dePista(p);
      _error = null;
      // por defecto, cerca del estribillo: un tercio de la canción (si se sabe cuánto dura)
      _inicio = dur > 60 ? (dur / 3).roundToDouble().clamp(0, Presentacion.maxInicio.toDouble()) : 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _asa(),
          const Text('Canción de presentación', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          const Text('Cuando alguien abra tu perfil sonarán unos 15 segundos (si no está escuchando otra cosa). '
              'Puede silenciarla con un toque.', style: estiloSecundario),
          const SizedBox(height: 16),
          Pulsable(
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _elegir,
              child: Container(
                padding: const EdgeInsets.all(Esp.m),
                decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.borde)),
                child: Row(children: [
                  Portada(url: c?.miniatura ?? '', lado: 56, radio: 10, icono: Icons.queue_music_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: c == null
                        ? const Text('Elegir una canción', style: TextStyle(fontWeight: FontWeight.w700, color: C.texto2))
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(c.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                            Text(c.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                          ]),
                  ),
                  Icon(c == null ? Icons.search_rounded : Icons.swap_horiz_rounded, color: C.texto2),
                ]),
              ),
            ),
          ),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: C.error, fontWeight: FontWeight.w600))),
          if (c != null) ...[
            const SizedBox(height: 18),
            Row(children: [
              const Expanded(child: Text('Empieza en', style: TextStyle(fontWeight: FontWeight.w800))),
              Text(Dedicatoria.tiempo(_inicio.round()), style: TextStyle(fontWeight: FontWeight.w900, color: C.acento, fontSize: 16)),
            ]),
            Slider(
              value: _inicio,
              min: 0,
              max: Presentacion.maxInicio.toDouble(),
              divisions: Presentacion.maxInicio ~/ 5,
              label: Dedicatoria.tiempo(_inicio.round()),
              onChanged: (v) => setState(() => _inicio = v),
            ),
            const Text('Consejo: empieza en el estribillo, es lo que más engancha.', style: estiloDetalle),
          ],
          const SizedBox(height: 18),
          Row(children: [
            if (widget.actual != null && widget.actual!.dePortada == false)
              TextButton(onPressed: () => Navigator.of(context).pop((presentacion: null)), child: const Text('Quitar')),
            const Spacer(),
            FilledButton(
              onPressed: c == null
                  ? null
                  : () => Navigator.of(context).pop((presentacion: Presentacion(cancion: c, inicio: _inicio.round()))),
              style: FilledButton.styleFrom(backgroundColor: C.acento, foregroundColor: C.acentoTexto, shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12)),
              child: const Text('Guardar', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ============================================================ vitrina musical

/// Hasta 3 listas o canciones fijas para presumir. Grandes carátulas que se inclinan un poco.
class VitrinaMusical extends StatelessWidget {
  const VitrinaMusical({super.key, required this.piezas, required this.color, this.propia = false, this.alEditar, this.alAbrir});
  final List<PiezaVitrina> piezas;
  final Color color;
  final bool propia;
  final VoidCallback? alEditar;
  final ValueChanged<PiezaVitrina>? alAbrir;

  @override
  Widget build(BuildContext context) {
    if (piezas.isEmpty && !propia) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.entreSecciones - 4, Esp.lado, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(propia ? 'Mi vitrina' : 'Su vitrina', style: estiloTituloSeccion)),
          if (propia && alEditar != null)
            TextButton.icon(onPressed: alEditar, icon: const Icon(Icons.edit_rounded, size: 18), label: Text('Elegir', style: TextStyle(fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily))),
        ]),
        const SizedBox(height: 8),
        if (piezas.isEmpty)
          _Invitacion(
            icono: Icons.auto_awesome_mosaic_rounded,
            titulo: 'Presume tu música',
            texto: 'Fija hasta 3 listas o canciones que te representen.',
            color: color,
            alPulsar: alEditar,
          )
        else
          LayoutBuilder(builder: (context, c) {
            final ancho = ((c.maxWidth - 2 * 12) / 3).clamp(84.0, 150.0);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (i, x) in piezas.indexed) ...[
                if (i > 0) const SizedBox(width: 12),
                SizedBox(width: ancho, child: _PiezaVitrinaVista(pieza: x, color: color, indice: i, alPulsar: alAbrir == null ? null : () => alAbrir!(x))),
              ],
            ]);
          }),
      ]),
    );
  }
}

class _PiezaVitrinaVista extends StatelessWidget {
  const _PiezaVitrinaVista({required this.pieza, required this.color, required this.indice, this.alPulsar});
  final PiezaVitrina pieza;
  final Color color;
  final int indice;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) {
    final giro = (indice - 1) * 0.035;
    return Semantics(
      button: alPulsar != null,
      label: '${pieza.esLista ? 'Lista' : 'Canción'}: ${pieza.titulo}',
      excludeSemantics: true,
      child: Pulsable(
        child: GestureDetector(
          onTap: alPulsar,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Transform.rotate(
              angle: giro,
              child: AspectRatio(
                aspectRatio: 1,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 8))],
                  ),
                  child: Stack(fit: StackFit.expand, children: [
                    LayoutBuilder(builder: (_, c) => Portada(url: pieza.imagen, lado: c.maxWidth, radio: 16,
                        icono: pieza.esLista ? Icons.queue_music_rounded : Icons.music_note_rounded)),
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(999)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(pieza.esLista ? Icons.queue_music_rounded : Icons.push_pin_rounded, size: 12, color: Colors.white),
                          if (pieza.esLista && !pieza.publica) ...[
                            const SizedBox(width: 3),
                            const Icon(Icons.lock_rounded, size: 11, color: Colors.white70),
                          ],
                        ]),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(pieza.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
            Text(pieza.detalle, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloDetalle),
          ]),
        ),
      ),
    );
  }
}

/// Elegir la vitrina: mis listas (las privadas solo las veo yo) y canciones del buscador. Hasta 3.
Future<List<PiezaVitrina>?> elegirVitrina(BuildContext context, List<PiezaVitrina> actual, List<ListaPerfil> misListas) =>
    _hoja<List<PiezaVitrina>>(context, _HojaVitrina(actual: actual, listas: misListas));

class _HojaVitrina extends StatefulWidget {
  const _HojaVitrina({required this.actual, required this.listas});
  final List<PiezaVitrina> actual;
  final List<ListaPerfil> listas;

  @override
  State<_HojaVitrina> createState() => _HojaVitrinaState();
}

class _HojaVitrinaState extends State<_HojaVitrina> {
  late final List<PiezaVitrina> _v = [...widget.actual];

  bool _tiene(String clave) => _v.any((x) => x.clave == clave);

  void _alternarLista(ListaPerfil l) {
    final clave = 'l:${l.id}';
    setState(() {
      if (_tiene(clave)) {
        _v.removeWhere((x) => x.clave == clave);
      } else if (_v.length < 3) {
        _v.add(PiezaVitrina.lista(listaId: l.id, nombre: l.nombre, total: l.total, miniatura: l.miniatura, publica: l.publica));
      }
    });
  }

  Future<void> _agregarCancion() async {
    if (_v.length >= 3) return;
    final p = await elegirCancion(context, titulo: 'Una canción para tu vitrina');
    if (p == null || !mounted || !esCancionEnLinea(p)) return;
    final c = CancionFav.dePista(p);
    if (_tiene('c:${c.videoId}')) return;
    setState(() => _v.add(PiezaVitrina.cancion(c)));
  }

  @override
  Widget build(BuildContext context) {
    final lleno = _v.length >= 3;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (_, scroll) => Column(children: [
        _asa(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Row(children: [
            const Expanded(child: Text('Tu vitrina', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
            Text('${_v.length}/3', style: TextStyle(fontWeight: FontWeight.w900, color: C.acento)),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Elige hasta 3 cosas para presumir. Una lista privada solo la ves tú: hazla pública para que la vean los demás.',
              style: estiloSecundario),
        ),
        Expanded(
          child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
            if (_v.isNotEmpty)
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: (a, b) => setState(() => _v.insert(b, _v.removeAt(a))),
                children: [
                  for (final (i, x) in _v.indexed)
                    ListTile(
                      key: ValueKey(x.clave),
                      leading: Portada(url: x.imagen, lado: 46, radio: 8, icono: x.esLista ? Icons.queue_music_rounded : Icons.music_note_rounded),
                      title: Text(x.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text(x.esLista && !x.publica ? '${x.detalle} · solo tú la ves' : x.detalle, style: estiloSecundario),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: 'Quitar',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(() => _v.removeAt(i)),
                        ),
                        ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded, color: C.texto3)),
                      ]),
                    ),
                ],
              ),
            const SizedBox(height: 6),
            ListTile(
              enabled: !lleno,
              leading: const CircleAvatar(child: Icon(Icons.music_note_rounded)),
              title: const Text('Fijar una canción', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(lleno ? 'Ya tienes 3: quita una para añadir otra.' : 'Del buscador o de tus me gusta', style: estiloSecundario),
              onTap: lleno ? null : _agregarCancion,
            ),
            if (widget.listas.isNotEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Text('Mis listas', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            for (final l in widget.listas)
              CheckboxListTile(
                value: _tiene('l:${l.id}'),
                onChanged: !lleno || _tiene('l:${l.id}') ? (_) => _alternarLista(l) : null,
                secondary: Portada(url: l.miniatura, lado: 46, radio: 8, icono: Icons.queue_music_rounded),
                title: Text(l.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(l.publica ? (l.total == 1 ? '1 canción' : '${l.total} canciones') : 'Privada: solo tú la ves',
                    style: estiloSecundario),
              ),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(_v),
              style: FilledButton.styleFrom(
                  backgroundColor: C.acento, foregroundColor: C.acentoTexto, minimumSize: const Size.fromHeight(50), shape: const StadiumBorder()),
              child: const Text('Guardar vitrina', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
        ),
      ]),
    );
  }
}

// ============================================================ completa tu perfil

/// «Tu perfil al 67 %»: la barra con sus pasos. Al completarlo, el Aro Caudal.
class ProgresoPerfil extends StatelessWidget {
  const ProgresoPerfil({super.key, required this.pasos, required this.completo, required this.alPaso, this.usandoAro = true, this.alCambiarAro});
  final PasosPerfil pasos;
  final bool completo;
  final ValueChanged<String> alPaso;
  final bool usandoAro;
  final ValueChanged<bool>? alCambiarAro;

  static const _iconos = {
    'foto': Icons.photo_camera_rounded,
    'descripcion': Icons.notes_rounded,
    'nota': Icons.chat_bubble_rounded,
    'vitrina': Icons.auto_awesome_mosaic_rounded,
    'presentacion': Icons.queue_music_rounded,
    'animo': Icons.mood_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final pct = pasos.porcentaje;
    if (completo) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
        child: Container(
          padding: const EdgeInsets.all(Esp.m),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(colors: [for (final c in AroCaudal.colores.take(3)) c.withValues(alpha: 0.16)]),
            border: Border.all(color: AroCaudal.colores[1].withValues(alpha: 0.45)),
          ),
          child: Row(children: [
            AroCaudal(radio: 14, grosor: 2.5, child: const Icon(Icons.check_rounded, size: 18, color: Colors.white)),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Perfil completo', style: TextStyle(fontWeight: FontWeight.w900)),
                Text('Desbloqueaste el Aro Caudal para tu foto.', style: estiloSecundario),
              ]),
            ),
            if (alCambiarAro != null)
              Semantics(
                label: 'Usar el Aro Caudal',
                child: Switch(value: usandoAro, onChanged: alCambiarAro),
              ),
          ]),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(Esp.l, Esp.m, Esp.l, Esp.m),
        decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.borde)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Tu perfil al $pct %', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900))),
            AroCaudal(radio: 9, grosor: 2, animar: false, child: const SizedBox(width: 18, height: 18)),
          ]),
          const SizedBox(height: 2),
          const Text('Complétalo y gana el Aro Caudal para tu foto.', style: estiloSecundario),
          const SizedBox(height: 10),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: pct / 100),
            duration: const Duration(milliseconds: 900),
            curve: Mov.curva,
            builder: (_, v, _) => ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Stack(children: [
                Container(height: 8, color: C.superficie3),
                FractionallySizedBox(
                  widthFactor: v,
                  child: Container(
                    height: 8,
                    decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF22D3EE), Color(0xFF7C5CFF), Color(0xFFFF4FA3)])),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final paso in PasosPerfil.orden)
              _ChipPaso(
                icono: _iconos[paso]!,
                texto: PasosPerfil.nombres[paso]!,
                hecho: pasos.hecho(paso),
                alPulsar: pasos.hecho(paso) ? null : () => alPaso(paso),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _ChipPaso extends StatelessWidget {
  const _ChipPaso({required this.icono, required this.texto, required this.hecho, this.alPulsar});
  final IconData icono;
  final String texto;
  final bool hecho;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) => Semantics(
        button: alPulsar != null,
        label: '$texto: ${hecho ? 'listo' : 'pendiente'}',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: alPulsar,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: hecho ? C.exito.withValues(alpha: 0.14) : C.superficie2,
              border: Border.all(color: hecho ? C.exito.withValues(alpha: 0.5) : C.borde),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(hecho ? Icons.check_circle_rounded : icono, size: 15, color: hecho ? C.exito : C.texto2),
              const SizedBox(width: 5),
              Text(texto,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hecho ? C.texto2 : C.texto,
                      decoration: hecho ? TextDecoration.lineThrough : null, decorationColor: C.texto3)),
            ]),
          ),
        ),
      );
}

// ============================================================ visitas de la semana

/// Mi actividad de la semana: visitas, quién escuchó mi música y a quién le gustó mi nota.
class TarjetaVisitas extends StatelessWidget {
  const TarjetaVisitas({super.key, required this.actividad, required this.color, this.alPulsar});
  final ActividadPerfil actividad;
  final Color color;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) {
    final a = actividad;
    Widget numero(int n, String texto, IconData icono) => Expanded(
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icono, size: 16, color: color),
              const SizedBox(width: 4),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: n.toDouble()),
                duration: const Duration(milliseconds: 800),
                curve: Mov.curva,
                builder: (_, v, _) => Text('${v.round()}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              ),
            ]),
            Text(texto, textAlign: TextAlign.center, style: estiloDetalle),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Pulsable(
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: alPulsar,
          child: Container(
            padding: const EdgeInsets.fromLTRB(Esp.m, Esp.m, Esp.m, Esp.m),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: C.superficie,
              border: Border.all(color: color.withValues(alpha: 0.28)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Expanded(child: Text('Tu semana en Caudal', style: TextStyle(fontWeight: FontWeight.w900))),
                if (a.personas.isNotEmpty)
                  SizedBox(
                    height: 26,
                    width: 26.0 + 16 * (math.min(a.personas.length, 4) - 1),
                    child: Stack(children: [
                      for (final (i, v) in a.personas.take(4).indexed)
                        Positioned(
                          left: i * 16.0,
                          child: Container(
                            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.superficie, width: 2)),
                            child: AvatarPerfil(nombre: v.persona.visible, fotoUrl: v.persona.fotoUrl, radio: 11),
                          ),
                        ),
                    ]),
                  ),
                const Icon(Icons.chevron_right_rounded, color: C.texto3),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                numero(a.visitas, a.visitas == 1 ? 'visita' : 'visitas', Icons.visibility_rounded),
                numero(a.escuchas, a.escuchas == 1 ? 'escuchó' : 'escucharon', Icons.headphones_rounded),
                numero(a.reacciones, 'les gustó tu nota', Icons.favorite_rounded),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Quién de mis amigos pasó por mi perfil esta semana.
Future<void> verVisitas(BuildContext context, ActividadPerfil a) => _hoja<void>(
      context,
      DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          _asa(),
          const Text('Quién pasó por tu perfil', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(a.frase.isEmpty ? 'Esta semana todavía no pasó nadie.' : a.frase, style: estiloSecundario),
          const SizedBox(height: 12),
          if (a.personas.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text('Aquí aparecerán tus amigos cuando visiten tu perfil o escuchen tu nota.', style: estiloSecundario),
            ),
          for (final v in a.personas)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: AvatarPerfil(nombre: v.persona.visible, fotoUrl: v.persona.fotoUrl, radio: 22, marco: v.persona.marco),
              title: Text(v.persona.visible, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('${v.resumen} · ${haceCuanto(v.ultimo)}', style: estiloSecundario),
              onTap: () => abrirPerfil(context, v.persona.usuario),
            ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(Esp.m),
            decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(14)),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.shield_outlined, size: 18, color: C.texto2),
              SizedBox(width: 10),
              Expanded(
                child: Text('Solo ves los nombres de tus amigos, y solo de quienes no escondieron sus visitas. '
                    'Tú también puedes esconder las tuyas en Editar perfil › Privacidad.',
                    style: estiloSecundario),
              ),
            ]),
          ),
        ]),
      ),
    );

// ============================================================ cumpleaños

/// Confeti y globos que caen despacio sobre la cabecera el día del cumpleaños. No tapa los toques.
class FiestaCumple extends StatefulWidget {
  const FiestaCumple({super.key, this.animar = true});
  final bool animar;

  static const colores = [Color(0xFFFF4FA3), Color(0xFF7C5CFF), Color(0xFFFFC857), Color(0xFF3DDCFF), Color(0xFF7CFFB2)];

  @override
  State<FiestaCumple> createState() => _FiestaCumpleState();
}

class _FiestaCumpleState extends State<FiestaCumple> with SingleTickerProviderStateMixin, _Bucle {
  @override
  Duration get duracionBucle => const Duration(seconds: 9);
  @override
  bool get bucleActivo => widget.animar;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: bucle,
            builder: (_, _) => CustomPaint(painter: _PintorFiesta(bucle.value), size: Size.infinite),
          ),
        ),
      );
}

class _PintorFiesta extends CustomPainter {
  _PintorFiesta(this.t);
  final double t;

  static final _piezas = () {
    final r = math.Random(21);
    return [for (var i = 0; i < 34; i++) (r.nextDouble(), r.nextDouble(), r.nextDouble(), r.nextInt(FiestaCumple.colores.length))];
  }();

  @override
  void paint(Canvas canvas, Size s) {
    // confeti: cada pieza cae a su ritmo y se mece
    for (final (x, fase, vel, ci) in _piezas) {
      final avance = (t * (0.6 + vel * 0.8) + fase) % 1.0;
      final px = (x * s.width + math.sin((avance + fase) * 2 * math.pi) * 12);
      final py = avance * (s.height + 20) - 10;
      canvas.save();
      canvas.translate(px, py);
      canvas.rotate((avance * 6 + fase * 3) * math.pi);
      final p = Paint()..color = FiestaCumple.colores[ci].withValues(alpha: 0.85 * (1 - avance * 0.5));
      if (ci.isEven) {
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-3, -1.5, 6, 3), const Radius.circular(1)), p);
      } else {
        canvas.drawCircle(Offset.zero, 2.2, p);
      }
      canvas.restore();
    }
    // tres globos que suben a los lados
    for (final (i, lado) in [(0, 0.08), (1, 0.9), (2, 0.82)]) {
      final sube = (t + i * 0.37) % 1.0;
      final c = Offset(lado * s.width + math.sin((sube + i) * 2 * math.pi) * 6, s.height * (1.05 - sube * 1.15));
      final color = FiestaCumple.colores[i];
      final globo = Rect.fromCenter(center: c, width: 22, height: 27);
      canvas.drawLine(c + const Offset(0, 13.5), c + Offset(math.sin(sube * 9) * 3, 34), Paint()
        ..color = Colors.white.withValues(alpha: 0.35)
        ..strokeWidth = 1);
      canvas.drawOval(globo, Paint()..color = color.withValues(alpha: 0.8));
      canvas.drawOval(Rect.fromCenter(center: c + const Offset(-4, -6), width: 5, height: 8),
          Paint()..color = Colors.white.withValues(alpha: 0.45));
    }
  }

  @override
  bool shouldRepaint(_PintorFiesta old) => old.t != t;
}

/// El botón «Dedícale una canción por su cumple» (amigos, el día del cumpleaños).
class BotonCumple extends StatelessWidget {
  const BotonCumple({super.key, required this.nombre, required this.alPulsar});
  final String nombre;
  final VoidCallback alPulsar;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
        child: Pulsable(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: alPulsar,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(colors: [Color(0xFFFF4FA3), Color(0xFF7C5CFF)]),
                boxShadow: [BoxShadow(color: const Color(0xFFFF4FA3).withValues(alpha: 0.35), blurRadius: 18)],
              ),
              child: Row(children: [
                const Text('🎂', style: TextStyle(fontSize: 24)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('¡Hoy cumple $nombre!', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: Colors.white)),
                    const Text('Dedícale una canción en su mural', style: TextStyle(fontSize: 12.5, color: Colors.white70, fontWeight: FontWeight.w600)),
                  ]),
                ),
                const Icon(Icons.card_giftcard_rounded, color: Colors.white),
              ]),
            ),
          ),
        ),
      );
}

// ============================================================ piezas comunes

class _Invitacion extends StatelessWidget {
  const _Invitacion({required this.icono, required this.titulo, required this.texto, required this.color, this.alPulsar});
  final IconData icono;
  final String titulo;
  final String texto;
  final Color color;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) => Pulsable(
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: alPulsar,
          child: CustomPaint(
            painter: _BordePunteado(color: color.withValues(alpha: 0.55)),
            child: Padding(
              padding: const EdgeInsets.all(Esp.m),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.16)),
                  child: Icon(icono, color: color, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800)),
                    Text(texto, style: estiloSecundario),
                  ]),
                ),
                Icon(Icons.add_circle_rounded, color: color),
              ]),
            ),
          ),
        ),
      );
}

class _BordePunteado extends CustomPainter {
  _BordePunteado({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(18));
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final m in (Path()..addRRect(rr)).computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), p);
      }
    }
  }

  @override
  bool shouldRepaint(_BordePunteado old) => old.color != color;
}

/// Para abrir una pieza de la vitrina: una canción suena; una lista se abre (o suena si es ajena).
Future<void> abrirPiezaVitrina(BuildContext context, PiezaVitrina x, {required bool propia, Social? social}) async {
  final s = Caudal.leer(context);
  if (!x.esLista) {
    await s.reproducirPista(context, x.cancion!.comoPista());
    return;
  }
  if (propia) {
    final id = await s.coleccion.idPorUuid(x.listaId);
    if (id != null && context.mounted) {
      s.abrirElemento(context, {'tipo': 'mi_lista', 'id': id, 'titulo': x.nombre});
      return;
    }
  }
  try {
    final d = await social?.verListaPublica(x.listaId);
    final pistas = ListaPerfil.pistasDe(d);
    if (pistas.isEmpty) {
      s.avisar('Esta lista no tiene canciones para escuchar.');
      return;
    }
    await s.reproductor.reproducirLista(pistas, contexto: {'tipo': 'lista_publica', 'id': x.listaId, 'titulo': x.nombre});
  } catch (e) {
    s.avisar(Social.error(e));
  }
}

// ============================================================ privacidad (en «Editar perfil»)

/// Los ajustes de lo social que se guardan al momento: esconder mis visitas, abrir o cerrar mi
/// mural y si las canciones de presentación de otros suenan solas en este teléfono.
class AjustesPerfilSocial extends StatefulWidget {
  const AjustesPerfilSocial({super.key, required this.api, required this.usuario});
  final PerfilSocialApi? api;
  final String usuario;

  @override
  State<AjustesPerfilSocial> createState() => _AjustesPerfilSocialState();
}

class _AjustesPerfilSocialState extends State<AjustesPerfilSocial> {
  PerfilSocial? _ps;
  bool _suenan = true;
  bool _ocupado = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final suenan = await PreferenciasPerfilSocial.presentacionesSuenan();
    PerfilSocial? ps;
    try {
      ps = await widget.api?.de(widget.usuario);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _suenan = suenan;
        _ps = ps;
      });
    }
  }

  Future<void> _guardar(Map<String, Object?> cambio) async {
    final api = widget.api;
    if (api == null || _ocupado) return;
    setState(() => _ocupado = true);
    try {
      final r = await api.guardar(cambio);
      if (mounted && r != null) setState(() => _ps = r);
    } catch (e) {
      if (mounted) Caudal.leer(context).avisar(Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Widget _interruptor(String titulo, String texto, bool valor, ValueChanged<bool>? alCambiar) => Container(
        margin: const EdgeInsets.only(bottom: Esp.s),
        decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16)),
        child: SwitchListTile(
          value: valor,
          onChanged: alCambiar,
          title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(texto, style: estiloSecundario),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ps = _ps;
    return Column(children: [
      if (ps != null) ...[
        _interruptor(
          'Que no se vea que visité perfiles',
          'Tus amigos no verán tu nombre cuando visites su perfil o escuches su nota (la visita se cuenta igual, sin nombre).',
          ps.ocultarVisitas,
          _ocupado ? null : (v) => _guardar({'ocultar_visitas': v}),
        ),
        _interruptor(
          'Mural abierto',
          'Tus amigos pueden dejarte canciones dedicadas en tu perfil. Si lo cierras, nadie más lo ve.',
          ps.muralAbierto,
          _ocupado ? null : (v) => _guardar({'mural_abierto': v}),
        ),
      ],
      // «Mostrar lo que escucho» (chat_musical_ui.dart): se guarda en la nube, aparte de lo de arriba
      const InterruptorMostrarEscuchando(),
      // «Confirmaciones de lectura» (visto_ui.dart): el «Visto» de los chats, se guarda en la nube
      const InterruptorConfirmacionesLectura(),
      _interruptor(
        'Presentaciones que suenan solas',
        'Al abrir el perfil de un donador suena unos segundos su canción de presentación (nunca si ya estás escuchando algo). En los demás perfiles solo se escucha si tocas el botón.',
        _suenan,
        (v) async {
          setState(() => _suenan = v);
          await PreferenciasPerfilSocial.ponerPresentacionesSuenan(v);
        },
      ),
    ]);
  }
}

// ============================================================ me gusta

/// El rojo del corazón de «me gusta» (notas e historias).
const colorMeGusta = Color(0xFFFF3B5C);

/// El corazón de «me gusta»: lleno y rojo si ya le di, solo el contorno si no. Late al marcarlo.
class BotonMeGusta extends StatelessWidget {
  const BotonMeGusta({super.key, required this.activo, required this.alPulsar, this.color = Colors.white, this.lado = 28});
  final bool activo;
  final VoidCallback alPulsar;
  final Color color;
  final double lado;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        toggled: activo,
        label: activo ? 'Quitar me gusta' : 'Me gusta',
        child: IconButton(
          tooltip: activo ? 'Quitar me gusta' : 'Me gusta',
          onPressed: alPulsar,
          icon: AnimatedScale(
            scale: activo ? 1.15 : 1,
            duration: const Duration(milliseconds: 260),
            curve: Curves.elasticOut,
            child: Icon(activo ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: lado, color: activo ? colorMeGusta : color),
          ),
        ),
      );
}