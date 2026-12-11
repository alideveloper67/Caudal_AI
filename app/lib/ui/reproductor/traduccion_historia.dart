import 'package:flutter/material.dart';

import '../../nucleo/ajustes.dart';
import '../../nucleo/traducciones_guardadas.dart';
import '../../nucleo/traductor.dart';
import '../servicios.dart';
import 'letra_idiomas.dart';

/// La traducción del verso que suena en el lienzo de una historia musical, debajo del verso.
///
/// Sigue el mismo interruptor que la letra del reproductor («Traducir la letra») y el mismo idioma; la
/// traducción queda guardada en el teléfono y se ve sin conexión la siguiente vez. Sin [Caudal] encima (una
/// captura de la historia) o con la traducción apagada no ocupa sitio.
class TraduccionVersoHistoria extends StatefulWidget {
  const TraduccionVersoHistoria(
      {super.key, required this.letra, required this.indice, required this.k, this.animar = true, this.ajustes,
      this.color = Colors.white, this.alinear = TextAlign.center});

  /// La letra del tramo (tiempo, texto).
  final List<(int, String)> letra;

  /// El verso que suena (-1 = aún ninguno).
  final int indice;
  final double k;
  final bool animar;

  /// El color del texto (los diseños de historia sobre papel claro la quieren oscura).
  final Color color;
  final TextAlign alinear;

  /// Para pruebas: los ajustes a usar (si no, los de la app).
  final Ajustes? ajustes;

  @override
  State<TraduccionVersoHistoria> createState() => _TraduccionVersoHistoriaState();
}

class _TraduccionVersoHistoriaState extends State<TraduccionVersoHistoria> {
  Ajustes? _a;
  List<String> _trad = const [];
  String _pedida = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nuevo = widget.ajustes ??
        (context.getElementForInheritedWidgetOfExactType<Caudal>() == null ? null : Caudal.leer(context).ajustes);
    if (!identical(nuevo, _a)) {
      _a?.removeListener(_pedir);
      _a = nuevo?..addListener(_pedir);
      _pedir();
    }
  }

  @override
  void didUpdateWidget(covariant TraduccionVersoHistoria old) {
    super.didUpdateWidget(old);
    if (!identical(old.letra, widget.letra)) _pedir();
  }

  @override
  void dispose() {
    _a?.removeListener(_pedir);
    super.dispose();
  }

  void _pedir() {
    final a = _a;
    final textos = [for (final l in widget.letra) l.$2];
    if (a == null || !a.sino(ajTraduccion) || textos.every((t) => t.trim().isEmpty)) {
      _pedida = '';
      if (_trad.isNotEmpty && mounted) setState(() => _trad = const []);
      return;
    }
    final destino = destinoTraduccion(a);
    final clave = 'historia|${TraduccionesGuardadas.huella(textos)}';
    final pedida = '$clave|$destino';
    if (pedida == _pedida) return;
    _pedida = pedida;
    Traductor.traducir(clave, textos, destino: destino).then((t) {
      if (!mounted || _pedida != pedida) return;
      setState(() => _trad = t == null || t.mismoIdioma ? const [] : t.lineas);
    });
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.indice;
    final texto = i >= 0 && i < _trad.length ? _trad[i].trim() : '';
    final k = widget.k;
    return AnimatedSwitcher(
      duration: widget.animar ? const Duration(milliseconds: 380) : Duration.zero,
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (hijo, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(a), child: hijo),
      ),
      child: texto.isEmpty
          ? const SizedBox(key: ValueKey('sin_traduccion'), width: double.infinity)
          : Padding(
              key: ValueKey('trad_$i'),
              padding: EdgeInsets.only(top: 6 * k),
              child: Text(
                texto,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: widget.alinear,
                style: TextStyle(
                  fontSize: 15.5 * k,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: widget.color.withValues(alpha: 0.82),
                  shadows: [
                    if (widget.color.computeLuminance() > 0.5) Shadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 6 * k)
                  ],
                ),
              ),
            ),
    );
  }
}
