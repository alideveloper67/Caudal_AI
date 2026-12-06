// Los 8 pads de puntos rápidos de cada plato y la hoja para editarlos (colores, mover y borrar).
// Parte de platos_pagina.dart.

part of 'platos_pagina.dart';

String _minSeg(double s) {
  final t = s.isFinite ? s : 0.0;
  final m = t ~/ 60;
  final x = t - m * 60;
  return '$m:${x.toStringAsFixed(1).padLeft(4, '0').replaceAll('.', ',')}';
}

/// Un pad: tocar = guardar aquí (vacío) o saltar (lleno); mantener = borrar (lleno) o reponer el que
/// se borró (vacío).
class _PadPunto extends StatelessWidget {
  const _PadPunto({required this.mesa, required this.plato, required this.i});
  final MesaPlatos mesa;
  final Plato plato;
  final int i;

  void _mantener(BuildContext context) {
    final id = plato.id;
    if (plato.cues[i] != null) {
      HapticFeedback.heavyImpact();
      mesa.borrarCue(id, i);
      final m = ScaffoldMessenger.maybeOf(context);
      m?.hideCurrentSnackBar();
      m?.showSnackBar(SnackBar(
        content: Text('Pad ${i + 1} borrado.'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(label: 'Reponer', onPressed: () => mesa.reponerCue(id, i)),
      ));
    } else if (plato.borrados[i] != null) {
      HapticFeedback.mediumImpact();
      mesa.reponerCue(id, i);
    } else {
      Caudal.leer(context).avisar('El pad ${i + 1} está vacío: tócalo para guardar aquí un punto.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lleno = plato.cues[i] != null;
    final color = _colorPad(plato, i);
    final listo = plato.cargado;
    return Semantics(
      button: true,
      enabled: listo,
      label: lleno
          ? 'Pad ${i + 1} en ${_minSeg(plato.cues[i]!)}: toca para saltar, mantén para borrarlo'
          : plato.borrados[i] != null
              ? 'Pad ${i + 1} vacío: toca para guardarlo aquí, mantén para reponer el que borraste'
              : 'Pad ${i + 1} vacío: toca para guardar aquí un punto',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: listo
            ? () {
                HapticFeedback.lightImpact();
                unawaited(mesa.tocarCue(plato.id, i));
              }
            : null,
        onLongPress: listo ? () => _mantener(context) : null,
        child: AnimatedContainer(
          duration: Mov.rapido,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: lleno ? color : C.superficie2,
            gradient: lleno
                ? LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    colors: [Color.lerp(color, Colors.white, 0.18)!, color])
                : null,
            border: Border.all(color: lleno ? color : color.withValues(alpha: 0.45), width: lleno ? 1 : 1.4),
            boxShadow: lleno ? [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 8)] : null,
          ),
          child: Opacity(
            opacity: listo ? 1 : 0.4,
            child: Stack(children: [
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('${i + 1}',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w900, height: 1.05,
                            color: lleno ? Colors.black.withValues(alpha: 0.82) : color)),
                    if (lleno)
                      Text(_minSeg(plato.cues[i]!),
                          style: TextStyle(fontSize: 9, height: 1.15, fontWeight: FontWeight.w700,
                              color: Colors.black.withValues(alpha: 0.65),
                              fontFeatures: const [FontFeature.tabularFigures()])),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Editar los pads de un plato: color de cada uno, moverlo a donde va la canción y borrarlo.
class _HojaPads extends StatelessWidget {
  const _HojaPads({required this.mesa, required this.plato});
  final MesaPlatos mesa;
  final String plato;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: ListenableBuilder(
          listenable: mesa,
          builder: (context, _) {
            final p = mesa.plato(plato);
            return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), children: [
              Text('Pads del plato ${plato.toUpperCase()}', style: estiloTituloSeccion),
              const SizedBox(height: 4),
              Text(p.titulo.isEmpty ? 'Sin canción' : p.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: p.sync || p.cuantizar,
                onChanged: p.sync ? null : (_) => mesa.alternarCuantizar(plato),
                title: const Text('Saltar al pulso (Q)'),
                subtitle: Text(p.sync
                    ? 'Con SYNC siempre: la mezcla no se descuadra.'
                    : 'Al saltar a un pad mientras suena, cae en el mismo punto del golpe.', style: estiloDetalle),
              ),
              const Divider(height: 18),
              for (var i = 0; i < cuantosCues; i++) _FilaPad(mesa: mesa, plato: p, i: i),
              const SizedBox(height: 6),
              const Text('Los pads se guardan con tu cuenta: los verás también en Caudal para PC.', style: estiloDetalle),
            ]);
          },
        ),
      ),
    );
  }
}

class _FilaPad extends StatelessWidget {
  const _FilaPad({required this.mesa, required this.plato, required this.i});
  final MesaPlatos mesa;
  final Plato plato;
  final int i;

  @override
  Widget build(BuildContext context) {
    final q = plato.cues[i];
    final color = _colorPad(plato, i);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: q == null ? Colors.transparent : color, borderRadius: BorderRadius.circular(8),
                border: Border.all(color: color, width: 1.5)),
            child: Text('${i + 1}', style: TextStyle(fontWeight: FontWeight.w900, color: q == null ? color : Colors.black87)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(q == null ? 'Vacío' : _minSeg(q),
                style: TextStyle(fontWeight: FontWeight.w700, color: q == null ? C.texto3 : C.texto,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          TextButton(
            onPressed: plato.cargado ? () => mesa.reponerCue(plato.id, i) : null,
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            child: Text(q == null ? (plato.borrados[i] != null ? 'Reponer' : 'Aquí') : 'Mover aquí'),
          ),
          IconButton(
            tooltip: 'Borrar el pad ${i + 1}',
            onPressed: q == null ? null : () => mesa.borrarCue(plato.id, i),
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ]),
        const SizedBox(height: 4),
        Wrap(spacing: 2, children: [
          for (final k in paletaPuntos)
            Semantics(
              button: true,
              selected: plato.colorCue(i) == k,
              label: 'Color del pad ${i + 1}',
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  HapticFeedback.selectionClick();
                  mesa.pintarCue(plato.id, i, k);
                },
                child: SizedBox(
                  width: 44,
                  height: 36,
                  child: Center(
                    child: AnimatedContainer(
                      duration: Mov.rapido,
                      width: plato.colorCue(i) == k ? 26 : 20,
                      height: plato.colorCue(i) == k ? 26 : 20,
                      decoration: BoxDecoration(
                        color: Color(k),
                        shape: BoxShape.circle,
                        border: plato.colorCue(i) == k ? Border.all(color: Colors.white, width: 2.5) : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}
