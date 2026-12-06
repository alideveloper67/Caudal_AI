// Medidor de energía del set: la curva de energía de la cola (o del set del Mezclador), dónde se estanca o cae de
// golpe y qué canción la levantaría sin chocar, aplicable con un toque. Igual que
// escritorio/descargador/ui/energia_set.py; la lógica está en nucleo/set_dj.dart.
//
//   await abrirEnergia(context, pistas: lista, analisisDe: fn, alAplicar: (sug, pistas) => nuevaLista);
//
// `alAplicar` hace el cambio (mover o añadir la canción) y devuelve la lista tal como queda; sin él, solo se
// muestra.

import 'package:flutter/material.dart';

import '../nucleo/coleccion.dart';
import '../nucleo/ritmo.dart';
import '../nucleo/set_dj.dart';
import 'tema.dart';

typedef AplicarSubida = List<Json>? Function(SubidaEnergia sugerencia, List<Json> pistas);

Future<void> abrirEnergia(BuildContext context,
    {required List<Json> pistas,
    required AnalisisRitmo? Function(Json) analisisDe,
    AplicarSubida? alAplicar,
    List<Json> extras = const [],
    String titulo = 'Energía del set'}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => EnergiaContenido(
        pistas: pistas,
        analisisDe: analisisDe,
        alAplicar: alAplicar,
        extras: extras,
        titulo: titulo,
        scroll: scroll,
      ),
    ),
  );
}

/// Lo que se ve en la hoja (sin servicios: se prueba tal cual).
class EnergiaContenido extends StatefulWidget {
  const EnergiaContenido({
    super.key,
    required this.pistas,
    required this.analisisDe,
    this.alAplicar,
    this.extras = const [],
    this.titulo = 'Energía del set',
    this.scroll,
  });

  final List<Json> pistas;
  final AnalisisRitmo? Function(Json) analisisDe;
  final AplicarSubida? alAplicar;
  final List<Json> extras;
  final String titulo;
  final ScrollController? scroll;

  @override
  State<EnergiaContenido> createState() => _EnergiaContenidoState();
}

class _EnergiaContenidoState extends State<EnergiaContenido> {
  late List<Json> _pistas = List.of(widget.pistas);
  late final List<Json> _extras = List.of(widget.extras);

  void _aplicar(SubidaEnergia sug) {
    final nueva = widget.alAplicar!(sug, List.of(_pistas));
    setState(() {
      if (sug.deExtras) _extras.removeWhere((p) => identical(p, sug.pista));
      _pistas = nueva ?? moverDetras(_pistas, sug.pista, sug.despuesDe);
    });
  }

  @override
  Widget build(BuildContext context) {
    final energias = curvaEnergia(_pistas, widget.analisisDe);
    final titulos = [for (final p in _pistas) '${p['titulo'] ?? ''}'];
    final problemas = problemasEnergia(energias, titulos);
    final conocidas = energias.whereType<double>().length;
    final sin = energias.length - conocidas;
    final subidas = conocidas < 2 ? const <SubidaEnergia>[] : sugerirSubidas(_pistas, widget.analisisDe, extras: _extras);
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        Text(widget.titulo, style: estiloTituloSeccion),
        const SizedBox(height: 4),
        Text(
          conocidas < 2
              ? 'Aún no se sabe la energía de estas canciones. Enciende «DJ en vivo» o detecta el ritmo en el '
                  'Mezclador y vuelve a mirar.'
              : 'Arriba, más energía. $conocidas ${conocidas == 1 ? 'canción medida' : 'canciones medidas'}'
                  '${sin > 0 ? ' y $sin sin escuchar (puntos grises)' : ''}.',
          key: const ValueKey('energia-resumen'),
          style: estiloSecundario,
        ),
        const SizedBox(height: 12),
        CurvaEnergiaDj(energias: energias, problemas: problemas),
        const SizedBox(height: 12),
        if (conocidas >= 2 && problemas.isEmpty)
          const Text('La energía va bien: no se estanca ni cae de golpe.'),
        if (conocidas >= 2)
          for (final p in problemas)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(p.tipo == 'cae' ? Icons.trending_down_rounded : Icons.trending_flat_rounded,
                    size: 18, color: p.tipo == 'cae' ? C.error : const Color(0xFFF5C542)),
                const SizedBox(width: 8),
                Expanded(child: Text(p.texto)),
              ]),
            ),
        if (conocidas >= 2 && problemas.isNotEmpty && subidas.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('No hay en la cola ninguna con más energía que encaje sin chocar.', style: estiloSecundario),
          ),
        for (final sug in subidas)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Expanded(child: Text(sug.texto)),
              if (widget.alAplicar != null) ...[
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _aplicar(sug),
                  style: FilledButton.styleFrom(shape: const StadiumBorder()),
                  child: Text('Hacerlo', semanticsLabel: 'Hacerlo: ${sug.texto}'),
                ),
              ],
            ]),
          ),
      ],
    );
  }
}

/// La curva: un punto por canción (más alto, más energía); en rojo la zona donde cae de golpe y en ámbar donde se
/// queda plana. Las que aún no se escucharon, como puntos grises abajo.
class CurvaEnergiaDj extends StatelessWidget {
  const CurvaEnergiaDj({super.key, required this.energias, this.problemas = const [], this.alto = 140});
  final List<double?> energias;
  final List<ProblemaEnergia> problemas;
  final double alto;

  @override
  Widget build(BuildContext context) {
    final conocidas = energias.whereType<double>().length;
    return Semantics(
      label: 'Curva de energía: $conocidas de ${energias.length} canciones medidas'
          '${problemas.isEmpty ? '' : '. ${problemas.map((p) => p.texto).join('. ')}'}',
      child: SizedBox(
        height: alto,
        width: double.infinity,
        child: CustomPaint(painter: _PintorCurva(energias, problemas)),
      ),
    );
  }
}

class _PintorCurva extends CustomPainter {
  _PintorCurva(this.energias, this.problemas);
  final List<double?> energias;
  final List<ProblemaEnergia> problemas;

  @override
  void paint(Canvas canvas, Size size) {
    const m = 10.0;
    final area = Rect.fromLTWH(m, m, size.width - 2 * m, size.height - 2 * m);
    final guia = Paint()
      ..color = C.texto3.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    for (final k in const [0.25, 0.5, 0.75]) {
      final y = area.bottom - k * area.height;
      canvas.drawLine(Offset(area.left, y), Offset(area.right, y), guia);
    }
    final n = energias.length;
    if (n == 0) return;
    double x(int i) => area.left + (n > 1 ? area.width * i / (n - 1) : area.width / 2);
    double y(double e) => area.bottom - e * area.height;
    for (final p in problemas) {
      final color = (p.tipo == 'cae' ? C.error : const Color(0xFFF5C542)).withValues(alpha: 0.18);
      final x0 = x(p.desde), x1 = x(p.hasta);
      canvas.drawRect(Rect.fromLTRB(x0 - 6, area.top, x1 + 6, area.bottom), Paint()..color = color);
    }
    final linea = Paint()
      ..color = C.acento
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke;
    final camino = Path();
    var abierto = false;
    for (var i = 0; i < n; i++) {
      final e = energias[i];
      if (e == null) {
        abierto = false;
        continue;
      }
      abierto ? camino.lineTo(x(i), y(e)) : camino.moveTo(x(i), y(e));
      abierto = true;
    }
    canvas.drawPath(camino, linea);
    for (var i = 0; i < n; i++) {
      final e = energias[i];
      if (e == null) {
        canvas.drawCircle(Offset(x(i), area.bottom), 3, Paint()..color = const Color(0xFF6B7385));
      } else {
        canvas.drawCircle(Offset(x(i), y(e)), 4, Paint()..color = C.acento);
      }
    }
  }

  @override
  bool shouldRepaint(_PintorCurva old) => old.energias != energias || old.problemas != problemas;
}
