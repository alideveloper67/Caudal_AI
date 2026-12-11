// Los gráficos de «Tu mes en Caudal»: el reloj de 24 horas, la semana y los géneros.
//
// Un solo tono por gráfico (el acento del mes para lo que destaca, blanco translúcido para el resto),
// marcas finas con las puntas redondeadas y etiquetas directas: el texto va siempre en blanco, nunca
// del color de la barra. Se pintan con CustomPainter (nada de capas ni animaciones caras).

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../nucleo/resumen_mensual.dart';

/// Los colores de cada mes: un fondo hondo, uno algo más claro y un acento vivo (todos sacados del
/// tono del mes; el texto blanco cumple AA sobre los dos fondos).
class ColoresMes {
  const ColoresMes(this.hondo, this.medio, this.acento);
  final Color hondo;
  final Color medio;
  final Color acento;

  // un tono por mes, del azul de enero al rojo de diciembre, pasando por el verde del otoño austral
  static const _tonos = [208.0, 330.0, 150.0, 48.0, 280.0, 190.0, 18.0, 255.0, 92.0, 30.0, 300.0, 352.0];

  static ColoresMes de(int mes) {
    final h = _tonos[(mes - 1).clamp(0, 11)];
    return ColoresMes(
      HSVColor.fromAHSV(1, h, 0.72, 0.20).toColor(),
      HSVColor.fromAHSV(1, (h + 22) % 360, 0.62, 0.38).toColor(),
      HSVColor.fromAHSV(1, (h + 350) % 360, 0.50, 1.0).toColor(),
    );
  }
}

/// La hora del día como reloj: 24 barras que salen del centro, la más larga es tu hora.
class RelojHoras extends StatelessWidget {
  const RelojHoras({super.key, required this.minutos, required this.acento, this.lado = 200, this.conTexto = true});

  final List<int> minutos;
  final Color acento;
  final double lado;
  final bool conTexto;

  @override
  Widget build(BuildContext context) {
    var top = -1, valor = 0;
    for (var i = 0; i < minutos.length; i++) {
      if (minutos[i] > valor) {
        valor = minutos[i];
        top = i;
      }
    }
    return Semantics(
      label: top < 0 ? 'Sin música este mes' : 'Tu hora con más música: las ${ResumenMensual.hora(top)}',
      child: SizedBox(
        width: lado,
        height: lado,
        child: CustomPaint(
          painter: _RelojPintor(minutos, acento, top),
          child: conTexto && top >= 0
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(ResumenMensual.hora(top),
                        style: TextStyle(
                            fontSize: lado * 0.13, fontWeight: FontWeight.w900, color: Colors.white, height: 1,
                            fontFeatures: const [FontFeature.tabularFigures()])),
                    Text('tu hora', style: TextStyle(fontSize: lado * 0.06, color: Colors.white.withValues(alpha: 0.75))),
                  ]),
                )
              : null,
        ),
      ),
    );
  }
}

class _RelojPintor extends CustomPainter {
  _RelojPintor(this.minutos, this.acento, this.top);
  final List<int> minutos;
  final Color acento;
  final int top;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final dentro = r * 0.38, fuera = r * 0.96;
    final maximo = minutos.fold<int>(0, math.max);
    // el aro de las horas (recesivo)
    canvas.drawCircle(c, dentro - r * 0.04, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.14));
    final pincel = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(2.5, r * 0.075);
    for (var h = 0; h < 24; h++) {
      final v = h < minutos.length ? minutos[h] : 0;
      final t = maximo == 0 ? 0.0 : v / maximo;
      final largo = (fuera - dentro) * (0.06 + 0.94 * t);
      final ang = -math.pi / 2 + h * 2 * math.pi / 24;
      final dir = Offset(math.cos(ang), math.sin(ang));
      pincel.color = h == top ? acento : Colors.white.withValues(alpha: v > 0 ? 0.28 + 0.42 * t : 0.12);
      canvas.drawLine(c + dir * dentro, c + dir * (dentro + largo), pincel);
    }
    // marcas de las 0, 6, 12 y 18 (solo para orientarse)
    final punto = Paint()..color = Colors.white.withValues(alpha: 0.5);
    for (final h in const [0, 6, 12, 18]) {
      final ang = -math.pi / 2 + h * 2 * math.pi / 24;
      canvas.drawCircle(c + Offset(math.cos(ang), math.sin(ang)) * (dentro - r * 0.1), math.max(1.2, r * 0.016), punto);
    }
  }

  @override
  bool shouldRepaint(_RelojPintor o) => o.acento != acento || o.top != top || !_iguales(o.minutos, minutos);
}

bool _iguales(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Minutos de lunes a domingo, en barras; el día con más música, con el acento.
class BarrasSemana extends StatelessWidget {
  const BarrasSemana({super.key, required this.minutos, required this.acento, this.alto = 96});
  final List<int> minutos;
  final Color acento;
  final double alto;

  static const _letras = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];

  @override
  Widget build(BuildContext context) {
    final tope = math.max(1, minutos.fold<int>(0, math.max));
    var top = -1, valor = 0;
    for (var i = 0; i < minutos.length; i++) {
      if (minutos[i] > valor) {
        valor = minutos[i];
        top = i;
      }
    }
    return Semantics(
      label: top < 0 ? 'Sin música este mes' : 'Tu día con más música: el ${ResumenMensual.nombresDia[top]}',
      child: ExcludeSemantics(
        child: SizedBox(
          height: alto,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  // la barra ocupa lo que deje la letra (que crece con el tamaño de letra del teléfono)
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: FractionallySizedBox(
                        heightFactor: math.max(0.05, (i < minutos.length ? minutos[i] : 0) / tope),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 5),
                          decoration: BoxDecoration(
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                            color: i == top
                                ? acento
                                : Colors.white.withValues(alpha: (i < minutos.length && minutos[i] > 0) ? 0.42 : 0.14),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(_letras[i],
                      style: TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white.withValues(alpha: i == top ? 1 : 0.65))),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Los géneros como barras horizontales con su nombre y su parte.
class BarrasGeneros extends StatelessWidget {
  const BarrasGeneros({super.key, required this.generos, required this.acento, this.compacto = false});
  final List<GeneroDelMes> generos;
  final Color acento;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    if (generos.isEmpty) {
      return Text('No pudimos reconocer los géneros de tus canciones este mes.',
          style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.75)));
    }
    final tope = generos.fold<int>(0, (a, g) => math.max(a, g.porcentaje));
    return Column(children: [
      for (var i = 0; i < generos.length; i++)
        Padding(
          padding: EdgeInsets.only(bottom: compacto ? 6 : 10),
          child: Row(children: [
            SizedBox(
              width: compacto ? 92 : 128,
              child: Text(generos[i].nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compacto ? 12 : 13.5, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (_, c) => Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: math.max(4.0, c.maxWidth * generos[i].porcentaje / math.max(1, tope)),
                    height: compacto ? 8 : 10,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: i == 0 ? acento : Colors.white.withValues(alpha: generos[i].clave == 'otros' ? 0.22 : 0.45),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 44,
              child: Text('${generos[i].porcentaje} %',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      fontSize: compacto ? 12 : 13, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.85),
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ),
          ]),
        ),
    ]);
  }
}

/// Este mes contra el anterior: dos barras y la diferencia.
class ComparacionMes extends StatelessWidget {
  const ComparacionMes({super.key, required this.resumen, required this.acento});
  final ResumenMensual resumen;
  final Color acento;

  @override
  Widget build(BuildContext context) {
    final r = resumen;
    final tope = math.max(1, math.max(r.minutos, r.minutosMesAnterior));
    Widget fila(String nombre, int minutos, Color color) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            SizedBox(
              width: 86,
              child: Text(nombre,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (_, c) => Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: math.max(4.0, c.maxWidth * minutos / tope),
                    height: 10,
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), color: color),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 74,
              child: Text(horasCortas(minutos),
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.85),
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ),
          ]),
        );
    String mayus(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
    return Column(children: [
      fila(mayus(r.mes.nombre), r.minutos, acento),
      fila(mayus(r.mes.anterior.nombre), r.minutosMesAnterior, Colors.white.withValues(alpha: 0.35)),
    ]);
  }
}

/// «38 h», «45 min».
String horasCortas(int minutos) => minutos < 60 ? '$minutos min' : '${(minutos / 60).round()} h';

/// «+18 % que octubre», «−12 % que octubre», «Igual que octubre» o null si no hay con qué comparar.
String? textoVariacion(ResumenMensual r) {
  final v = r.variacion;
  if (v == null) return null;
  final antes = r.mes.anterior.nombre;
  if (v == 0) return 'Igual que $antes';
  return v > 0 ? '+$v % que $antes' : '−${v.abs()} % que $antes';
}
