import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/pantalla_bloqueo_caudal.dart';
import '../../nucleo/premium.dart';
import '../tema.dart';
import 'estilo_premium.dart';

/// «Letra en la pantalla de bloqueo» dentro de «Beneficios de donador»: una vista previa en miniatura de la
/// pantalla (con versos que van subiendo, como en el teléfono) y el interruptor. Apagado por defecto. Sin
/// beneficios se ve la vista previa y el interruptor con candado.
class SeccionPantallaBloqueo extends StatefulWidget {
  const SeccionPantallaBloqueo({super.key, this.control, required this.alBloqueado});

  /// Para las pruebas.
  final PantallaBloqueoCaudal? control;

  /// Qué hacer si alguien sin beneficios intenta encenderla (el aviso de la pantalla de beneficios).
  final VoidCallback alBloqueado;

  @override
  State<SeccionPantallaBloqueo> createState() => _SeccionPantallaBloqueoState();
}

class _SeccionPantallaBloqueoState extends State<SeccionPantallaBloqueo> {
  PantallaBloqueoCaudal get _c => widget.control ?? PantallaBloqueoCaudal.i;

  @override
  void initState() {
    super.initState();
    unawaited(_c.leerAjuste().then((_) {
      if (mounted) setState(() {});
    }));
  }

  void _cambiar(bool si) {
    if (si && !Premium.i.activo) return widget.alBloqueado();
    unawaited(_c.poner(si));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_c.elegida, _c.bloqueadaPorTelefono, Premium.i]),
      builder: (context, _) {
        final activo = Premium.i.activo;
        final puesta = _c.elegida.value && activo;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TarjetaPremium(
            resaltada: puesta,
            padding: const EdgeInsets.fromLTRB(Esp.l, Esp.l, Esp.m, Esp.l),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              const MiniPantallaBloqueo(),
              const SizedBox(width: Esp.l),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Al encender la pantalla con música sonando', style: EstiloPremium.titulo),
                  const SizedBox(height: 6),
                  const Text(
                      'Ves la carátula, la letra en grande verso a verso y los controles, sin desbloquear el teléfono. '
                      'Desliza hacia arriba para cerrarla.',
                      style: EstiloPremium.descripcion),
                  const SizedBox(height: Esp.m),
                  Semantics(
                    container: true,
                    toggled: puesta,
                    onTap: () => _cambiar(!puesta),
                    label: 'Letra en la pantalla de bloqueo${activo ? '' : ', bloqueado: exclusivo de donadores'}',
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _cambiar(!puesta),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          Switch.adaptive(value: puesta, onChanged: _cambiar),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(puesta ? 'Encendida' : 'Apagada',
                                style: TextStyle(
                                    fontSize: 13.5, fontWeight: FontWeight.w700, color: puesta ? C.texto : C.texto2)),
                          ),
                          if (!activo) const Icon(Icons.lock_rounded, size: 16, color: C.texto3),
                        ]),
                      ),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
          if (puesta && _c.bloqueadaPorTelefono.value) ...[
            const SizedBox(height: Esp.m),
            AvisoPremium(
              icono: Icons.phonelink_lock_rounded,
              texto: 'Tu teléfono no dejó que se abra sola',
              detalle: 'Algunas marcas lo piden aparte. En los ajustes de Caudal, busca «Mostrar en la pantalla de '
                  'bloqueo» o «Abrir ventanas en segundo plano» y permítelo. Mientras tanto, la letra sigue en la '
                  'notificación de la música.',
              acciones: [
                OutlinedButton.icon(
                  onPressed: () => unawaited(_c.puente.abrirAjustes()),
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  label: const Text('Abrir ajustes de Caudal'),
                ),
              ],
            ),
          ],
        ]);
      },
    );
  }
}

/// La pantalla de bloqueo de Caudal en miniatura: el mismo orden que la de verdad (hora, carátula, verso que
/// suena entre el anterior y el siguiente, controles). Los versos suben solos solo mientras se ve.
class MiniPantallaBloqueo extends StatefulWidget {
  const MiniPantallaBloqueo({super.key, this.animar = true});
  final bool animar;

  static const versos = [
    'Y me quedo mirando la ciudad',
    'con tu canción en los audífonos',
    'que nadie más sepa lo que siento',
    'esta noche suena solo para mí',
  ];

  @override
  State<MiniPantallaBloqueo> createState() => _MiniPantallaBloqueoState();
}

class _MiniPantallaBloqueoState extends State<MiniPantallaBloqueo> {
  Timer? _reloj;
  int _i = 0;

  @override
  void initState() {
    super.initState();
    if (widget.animar) {
      _reloj = Timer.periodic(const Duration(milliseconds: 2600), (_) {
        if (mounted && TickerMode.valuesOf(context).enabled) setState(() => _i = (_i + 1) % MiniPantallaBloqueo.versos.length);
      });
    }
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const v = MiniPantallaBloqueo.versos;
    final tono = C.acento;
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return ExcludeSemantics(
      child: Container(
        width: 116,
        height: 232,
        padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 3),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color.lerp(tono, Colors.black, 0.4)!, Color.lerp(C.violeta, Colors.black, 0.86)!],
          ),
          boxShadow: [BoxShadow(color: tono.withValues(alpha: 0.18), blurRadius: 22, offset: const Offset(0, 8))],
        ),
        child: Column(children: [
          const Text('22:47',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w200, color: Colors.white, height: 1, letterSpacing: -0.5)),
          const SizedBox(height: 10),
          Row(children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                gradient: LinearGradient(colors: [C.acentoAlto, C.violeta]),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(height: 4, width: 44, decoration: _barra(0.85)),
                const SizedBox(height: 3),
                Container(height: 3, width: 30, decoration: _barra(0.45)),
              ]),
            ),
          ]),
          Expanded(
            child: AnimatedSwitcher(
              duration: quieto ? Duration.zero : const Duration(milliseconds: 420),
              switchInCurve: Mov.curvaEntrada,
              transitionBuilder: (hijo, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                    position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(a), child: hijo),
              ),
              child: Column(
                key: ValueKey(_i),
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(v[(_i + v.length - 1) % v.length],
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 7.5, color: Colors.white.withValues(alpha: 0.38))),
                  const SizedBox(height: 6),
                  Text(v[_i],
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w900, color: Colors.white, height: 1.12)),
                  const SizedBox(height: 6),
                  Text(v[(_i + 1) % v.length],
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: TextStyle(fontSize: 8.5, color: Colors.white.withValues(alpha: 0.6), height: 1.15)),
                ],
              ),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.skip_previous_rounded, size: 14, color: Colors.white.withValues(alpha: 0.8)),
            const SizedBox(width: 8),
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(shape: BoxShape.circle, color: C.acentoAlto),
              child: const Icon(Icons.pause_rounded, size: 15, color: Color(0xFF101114)),
            ),
            const SizedBox(width: 8),
            Icon(Icons.skip_next_rounded, size: 14, color: Colors.white.withValues(alpha: 0.8)),
          ]),
          const SizedBox(height: 6),
          Container(height: 3, width: 30, decoration: _barra(0.35)),
        ]),
      ),
    );
  }

  static BoxDecoration _barra(double a) =>
      BoxDecoration(color: Colors.white.withValues(alpha: a), borderRadius: BorderRadius.circular(2));
}
