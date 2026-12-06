// «¿Qué sigue?»: la rueda armónica (Camelot) con la tonalidad de la que suena en el centro y un semáforo
// verde / amarillo / rojo para cada candidata (tono y tempo). Se abre desde la cola, desde el DJ en vivo y
// desde el Mezclador; la lógica está en nucleo/set_dj.dart, igual que escritorio/descargador/ui/que_sigue.py.
//
//   final elegida = await abrirQueSigue(context, actual: pista, candidatas: lista);
//
// Sin [candidatas], se miran las que vienen en la cola. Las que aún no se escucharon salen en gris al final
// (el DJ en vivo las escucha por adelantado; el Mezclador, con «Detectar el ritmo»).

import 'dart:math';

import 'package:flutter/material.dart';

import '../nucleo/coleccion.dart';
import '../nucleo/ritmo.dart';
import '../nucleo/set_dj.dart';
import 'servicios.dart';
import 'tema.dart';

/// El color de cada luz del semáforo.
Color colorSemaforo(ColorSemaforo c) => switch (c) {
      ColorSemaforo.verde => const Color(0xFF2BD576),
      ColorSemaforo.amarillo => const Color(0xFFF5C542),
      ColorSemaforo.rojo => const Color(0xFFF2555A),
      ColorSemaforo.gris => const Color(0xFF6B7385),
    };

/// Abre la hoja y devuelve la canción elegida (null si se cierra sin elegir).
Future<Json?> abrirQueSigue(BuildContext context,
    {required Json actual, List<Json> candidatas = const [], String textoBoton = 'Que suene después'}) {
  final s = Caudal.of(context);
  final r = s.reproductor;
  final lista = candidatas.isNotEmpty ? candidatas : [...r.proximas, ...r.siguientesDeContexto];
  AnalisisRitmo? an(Json p) => r.djVivo.ritmo(p);
  return showModalBottomSheet<Json>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => QueSigueContenido(
        actual: actual,
        analisisActual: an(actual),
        sugerencias: queSigue(actual, an(actual), lista, an, sonadas: r.sonadas),
        textoBoton: textoBoton,
        scroll: scroll,
        alElegir: (p) => Navigator.pop(ctx, p),
      ),
    ),
  );
}

/// Lo que se ve en la hoja (sin servicios: se prueba tal cual).
class QueSigueContenido extends StatefulWidget {
  const QueSigueContenido({
    super.key,
    required this.actual,
    required this.analisisActual,
    required this.sugerencias,
    required this.alElegir,
    this.textoBoton = 'Que suene después',
    this.scroll,
  });

  final Json actual;
  final AnalisisRitmo? analisisActual;
  final List<Sugerencia> sugerencias;
  final ValueChanged<Json> alElegir;
  final String textoBoton;
  final ScrollController? scroll;

  @override
  State<QueSigueContenido> createState() => _QueSigueContenidoState();
}

class _QueSigueContenidoState extends State<QueSigueContenido> {
  String? _codigo; // el código de la rueda que se tocó (filtra la lista)

  @override
  Widget build(BuildContext context) {
    final an = widget.analisisActual;
    final codigo = an?.camelotFiable ?? '';
    final lista = _codigo == null
        ? widget.sugerencias
        : widget.sugerencias.where((x) => x.analisis?.camelotFiable == _codigo).toList();
    final verdes = widget.sugerencias.where((x) => x.color == ColorSemaforo.verde).length;
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        const Text('¿Qué sigue?', style: estiloTituloSeccion),
        const SizedBox(height: 4),
        Text(
          an == null || !an.valido
              ? 'La que suena aún no se ha escuchado: enciende «DJ en vivo» para que la escuche y vuelve a mirar.'
              : codigo.isEmpty
                  ? 'De «${widget.actual['titulo'] ?? 'la que suena'}» no se sabe bien el tono: se mira solo el tempo '
                      '(${an.bpm.round()} BPM).'
                  : 'Suena «${widget.actual['titulo'] ?? ''}» en $codigo a ${an.bpm.round()} BPM. En verde, lo que '
                      'encaja; en amarillo, con cuidado; en rojo, lo que choca.',
          style: estiloSecundario,
        ),
        if (codigo.isNotEmpty) ...[
          const SizedBox(height: 12),
          Center(
            child: RuedaCamelotDj(
              codigo: codigo,
              elegido: _codigo,
              alTocar: (c) => setState(() => _codigo = _codigo == c ? null : c),
            ),
          ),
          if (_codigo != null)
            Center(
              child: TextButton(
                onPressed: () => setState(() => _codigo = null),
                child: Text('Viendo solo $_codigo · ver todas'),
              ),
            ),
        ],
        const SizedBox(height: 10),
        Text(
          widget.sugerencias.isEmpty
              ? 'No hay canciones en la cola para elegir. Añade algunas y vuelve a mirar.'
              : '$verdes de ${widget.sugerencias.length} encajan bien',
          key: const ValueKey('que-sigue-resumen'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        if (_codigo != null && lista.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text('Ninguna candidata está en ese tono.', style: estiloSecundario),
          ),
        for (final x in lista) _FilaSugerencia(x: x, textoBoton: widget.textoBoton, alElegir: widget.alElegir),
      ],
    );
  }
}

class _FilaSugerencia extends StatelessWidget {
  const _FilaSugerencia({required this.x, required this.textoBoton, required this.alElegir});
  final Sugerencia x;
  final String textoBoton;
  final ValueChanged<Json> alElegir;

  @override
  Widget build(BuildContext context) {
    final color = colorSemaforo(x.color);
    final an = x.analisis;
    final datos = an != null && an.valido
        ? '${an.camelotFiable.isEmpty ? '' : '${an.camelotFiable} · '}${an.bpm.round()} BPM'
        : '';
    return Semantics(
      button: true,
      label: '${x.color.nombre}: ${x.pista['titulo'] ?? ''}. ${x.texto}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => alElegir(x.pista),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Container(width: 14, height: 14, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${x.pista['titulo'] ?? 'Sin título'}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
                Text(
                  [if ('${x.pista['artista'] ?? ''}'.isNotEmpty) '${x.pista['artista']}', if (datos.isNotEmpty) datos]
                      .join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: estiloDetalle,
                ),
                const SizedBox(height: 2),
                Text(x.texto, style: estiloSecundario),
              ]),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: textoBoton,
              child: Icon(Icons.playlist_play_rounded, color: x.color == ColorSemaforo.rojo ? C.texto3 : C.acento),
            ),
          ]),
        ),
      ),
    );
  }
}

/// La rueda de Camelot: 12 números alrededor; fuera las mayores (B), dentro las menores (A). Cada casilla con el
/// color de cómo encaja con [codigo] (en el centro). Tocar una casilla filtra la lista por ese tono.
class RuedaCamelotDj extends StatelessWidget {
  const RuedaCamelotDj({super.key, required this.codigo, this.elegido, this.alTocar, this.tamano = 240});
  final String codigo;
  final String? elegido;
  final ValueChanged<String>? alTocar;
  final double tamano;

  /// El código que hay en [punto] (o null fuera de la rueda o en el centro).
  static String? codigoEn(Offset punto, double tamano) {
    final c = Offset(tamano / 2, tamano / 2);
    final d = punto - c;
    final r = d.distance, radio = tamano / 2;
    if (r > radio || r < radio * 0.34) return null;
    // el 12 arriba, en el sentido de las agujas del reloj
    var ang = atan2(d.dx, -d.dy);
    if (ang < 0) ang += 2 * pi;
    final n = ((ang + pi / 12) / (pi / 6)).floor() % 12;
    final numero = n == 0 ? 12 : n;
    return '$numero${r >= radio * 0.67 ? 'B' : 'A'}';
  }

  @override
  Widget build(BuildContext context) {
    final casillas = rueda(codigo);
    return Semantics(
      label: 'Rueda de tonos: suena $codigo. Verde: ${[
        for (final c in casillas) if (c.$3 == ColorSemaforo.verde) c.$1
      ].join(', ')}',
      child: GestureDetector(
        onTapUp: alTocar == null
            ? null
            : (e) {
                final c = codigoEn(e.localPosition, tamano);
                if (c != null) alTocar!(c);
              },
        child: CustomPaint(
          key: const ValueKey('rueda-camelot'),
          size: Size.square(tamano),
          painter: _PintorRueda(casillas, codigo, elegido),
        ),
      ),
    );
  }
}

class _PintorRueda extends CustomPainter {
  _PintorRueda(this.casillas, this.codigo, this.elegido);
  final List<(String, String, ColorSemaforo)> casillas;
  final String codigo;
  final String? elegido;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final radio = size.width / 2;
    final anillos = {'B': (radio * 0.67, radio), 'A': (radio * 0.34, radio * 0.66)};
    for (final (cod, _, color) in casillas) {
      final n = int.parse(cod.substring(0, cod.length - 1));
      final letra = cod.substring(cod.length - 1);
      final (r0, r1) = anillos[letra]!;
      final ini = -pi / 2 + (n % 12) * pi / 6 - pi / 12;
      final camino = Path()
        ..addArc(Rect.fromCircle(center: c, radius: r1), ini, pi / 6)
        ..arcTo(Rect.fromCircle(center: c, radius: r0), ini + pi / 6, -pi / 6, false)
        ..close();
      final base = colorSemaforo(color);
      canvas.drawPath(camino, Paint()..color = base.withValues(alpha: cod == codigo ? 0.95 : 0.55));
      canvas.drawPath(
          camino,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = cod == elegido ? 3 : 1
            ..color = cod == elegido ? Colors.white : C.fondo);
      final medio = ini + pi / 12;
      final rm = (r0 + r1) / 2;
      final tp = TextPainter(
        text: TextSpan(
            text: cod,
            style: TextStyle(
                fontSize: radio * 0.085,
                fontWeight: cod == codigo ? FontWeight.w900 : FontWeight.w600,
                color: const Color(0xFF0B0D12))),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c + Offset(cos(medio) * rm, sin(medio) * rm) - Offset(tp.width / 2, tp.height / 2));
    }
    final tp = TextPainter(
      text: TextSpan(text: codigo, style: TextStyle(fontSize: radio * 0.2, fontWeight: FontWeight.w900, color: C.texto)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(_PintorRueda old) => old.codigo != codigo || old.elegido != elegido;
}
