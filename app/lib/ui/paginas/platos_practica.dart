// El modo práctica de los Platos: la barra con el marcador en vivo y la hoja con la nota final y el
// récord. Las cuentas están en practica_dj.dart. Parte de platos_pagina.dart.

part of 'platos_pagina.dart';

class _EstadoPractica {
  _EstadoPractica(this.a, this.b, this.record);
  final Json a, b;
  final RecordPractica record;
  final puntuacion = PuntuacionPractica();
  Timer? reloj;
  bool midiendo = false;
  bool mezclando = false;
  double? faseMs, tempo;

  void cerrar() => reloj?.cancel();
}

Color _colorNota(num p) => p >= 75 ? C.exito : (p >= 45 ? const Color(0xFFFFB020) : C.error);

/// La barra de arriba mientras se practica: qué hacer, cómo va (fase, tempo, nota) y «Terminar».
class _BarraPractica extends StatelessWidget {
  const _BarraPractica({required this.estado, required this.alTerminar});
  final _EstadoPractica estado;
  final VoidCallback alTerminar;

  @override
  Widget build(BuildContext context) {
    final e = estado;
    final p = e.puntuacion;
    final nota = p.puntosRecientes();
    final progreso = (p.segundos / minimoPractica).clamp(0.0, 1.0);
    final String texto;
    if (!e.mezclando) {
      texto = p.notas.isEmpty
          ? 'Pon a sonar los dos platos, que se oigan los dos, y cuádralos a oído'
          : 'En pausa: que suenen y se oigan los dos para seguir contando';
    } else {
      final f = e.faseMs ?? 0, t = (e.tempo ?? 0) * 100;
      final fase = f.abs() < faseSinError ? 'golpes juntos' : 'B va ${f.abs().round()} ms ${f > 0 ? 'adelantado' : 'atrasado'}';
      final tempo = t.abs() < 0.1 ? 'tempo igual' : 'B ${t > 0 ? 'más rápido' : 'más lento'} ${t.abs().toStringAsFixed(1).replaceAll('.', ',')} %';
      texto = '$fase · $tempo';
    }
    return Material(
      color: C.panel,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: C.borde))),
        child: Row(children: [
          SizedBox(
            width: 44,
            height: 44,
            child: Stack(alignment: Alignment.center, children: [
              CircularProgressIndicator(
                value: p.cuenta ? 1 : progreso,
                strokeWidth: 3,
                color: _colorNota(nota),
                backgroundColor: C.superficie3,
              ),
              Text(p.notas.isEmpty ? '—' : '$nota',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: _colorNota(nota),
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Práctica sin SYNC${e.record.puntos > 0 ? ' · récord ${e.record.puntos}' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              Text(texto, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: C.texto2, height: 1.2)),
            ]),
          ),
          TextButton(
            onPressed: alTerminar,
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            child: Text(p.cuenta ? 'Calificar' : 'Terminar'),
          ),
        ]),
      ),
    );
  }
}

/// La nota final, el veredicto, el récord y la evolución de la nota.
class _HojaResultadoPractica extends StatelessWidget {
  const _HojaResultadoPractica({required this.puntuacion, required this.recordAntes, required this.alOtraVez});
  final PuntuacionPractica puntuacion;
  final int recordAntes;
  final VoidCallback alOtraVez;

  @override
  Widget build(BuildContext context) {
    final p = puntuacion;
    final nuevo = p.puntos > recordAntes;
    final color = _colorNota(p.puntos);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text('${p.puntos}', style: TextStyle(fontSize: 54, fontWeight: FontWeight.w900, color: color, height: 1)),
            const Text(' / 100', style: TextStyle(fontSize: 18, color: C.texto2, fontWeight: FontWeight.w700)),
            const Spacer(),
            if (nuevo)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: C.acento, borderRadius: BorderRadius.circular(999)),
                child: Text('¡Nuevo récord!', style: TextStyle(fontWeight: FontWeight.w900, color: C.acentoTexto)),
              )
            else
              Text('Récord: $recordAntes', style: estiloSecundario),
          ]),
          const SizedBox(height: 8),
          Text(p.veredicto, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(p.consejo, style: estiloSecundario),
          const SizedBox(height: 14),
          SizedBox(height: 70, child: CustomPaint(painter: _PintorNotas(p.notas, color))),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _Dato('Golpes separados', '${p.faseMedia.round()} ms de media')),
            const SizedBox(width: 10),
            Expanded(child: _Dato('Diferencia de tempo', '${(p.tempoMedio * 100).toStringAsFixed(2).replaceAll('.', ',')} %')),
            const SizedBox(width: 10),
            Expanded(child: _Dato('Mezclando', '${p.segundos.round()} s')),
          ]),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(context);
              alOtraVez();
            },
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: const StadiumBorder()),
            icon: const Icon(Icons.replay_rounded),
            label: const Text('Otra pareja'),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            child: const Text('Seguir mezclando'),
          ),
        ]),
      ),
    );
  }
}

class _Dato extends StatelessWidget {
  const _Dato(this.titulo, this.valor);
  final String titulo, valor;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titulo, style: const TextStyle(fontSize: 11, color: C.texto2)),
          const SizedBox(height: 2),
          Text(valor, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
        ]),
      );
}

/// La nota a lo largo de la práctica (cada medida, suavizada).
class _PintorNotas extends CustomPainter {
  _PintorNotas(this.notas, this.color);
  final List<double> notas;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    c.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(10)), Paint()..color = C.superficie2);
    final guia = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..strokeWidth = 1;
    for (final y in [0.25, 0.5, 0.75]) {
      c.drawLine(Offset(0, s.height * y), Offset(s.width, s.height * y), guia);
    }
    if (notas.length < 2) return;
    final camino = Path();
    var suave = notas.first;
    for (var i = 0; i < notas.length; i++) {
      suave = suave * 0.8 + notas[i] * 0.2;
      final x = i / (notas.length - 1) * s.width;
      final y = s.height - 4 - suave / 100 * (s.height - 8);
      if (i == 0) {
        camino.moveTo(x, y);
      } else {
        camino.lineTo(x, y);
      }
    }
    final relleno = Path.from(camino)
      ..lineTo(s.width, s.height)
      ..lineTo(0, s.height)
      ..close();
    c.drawPath(relleno, Paint()
      ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0)]).createShader(Offset.zero & s));
    c.drawPath(camino, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = color);
  }

  @override
  bool shouldRepaint(_PintorNotas o) => o.notas.length != notas.length;
}
