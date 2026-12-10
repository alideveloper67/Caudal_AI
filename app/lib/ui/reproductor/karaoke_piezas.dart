// Piezas del modo karaoke a pantalla completa (al estilo de las letras de Apple Music):
//  - [itemsKaraoke]: los versos y las pausas instrumentales largas («•••») con su tiempo;
//  - [indiceKaraoke]: qué fila suena en un momento dado;
//  - [FondoFluido]: un degradado vivo con los colores de la carátula que se mueve muy despacio;
//  - [PuntosPausa]: los tres puntos que se llenan durante una pausa larga.
//
// Todo pensado para teléfonos sencillos: el fondo se repinta a ~24 cuadros por segundo (su movimiento
// es lentísimo, no se nota la diferencia) y se queda quieto en pausa, con «quitar animaciones» o con el
// ahorro de batería; los puntos solo se repintan mientras su pausa es la que suena.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Una fila del karaoke: un verso ([linea] = su índice en la letra) o una pausa ([linea] null).
@immutable
class ItemKaraoke {
  const ItemKaraoke(this.inicio, this.fin, this.linea);

  /// Milisegundos de la letra (ya con su desfase aplicado por quien la usa) en que empieza y termina.
  final int inicio, fin;
  final int? linea;

  bool get pausa => linea == null;

  @override
  bool operator ==(Object other) =>
      other is ItemKaraoke && other.inicio == inicio && other.fin == fin && other.linea == linea;

  @override
  int get hashCode => Object.hash(inicio, fin, linea);

  @override
  String toString() => pausa ? 'Pausa($inicio–$fin)' : 'Verso#$linea($inicio–$fin)';
}

/// Una pausa de al menos esto merece sus puntos.
const pausaMinima = 4000;

/// Sin el tiempo de cada palabra no se sabe cuándo acaba un verso: solo se ponen puntos si el hueco
/// hasta el siguiente es muy largo (una nota sostenida larga no debe parecer silencio).
const _huecoSinPalabras = 12000;

/// Hasta cuándo se canta un verso sin tiempos por palabra (una estimación prudente).
int _finEstimado(int inicio, String texto) => inicio + (texto.trim().length * 95).clamp(2000, 7000);

/// Los versos de [ls] y, entre ellos, las pausas largas: la intro antes del primer verso, los versos
/// vacíos (o «♪») largos y los huecos largos entre dos versos. Con [palabras] (tiempos relativos por
/// verso, ver palabras_letra.dart) se sabe dónde acaba cada verso y los huecos se detectan bien.
List<ItemKaraoke> itemsKaraoke(List<(int, String)> ls, {List<List<(int, int)>?>? palabras}) {
  final salida = <ItemKaraoke>[];
  if (ls.isEmpty) return salida;
  bool vacio(String t) => t.trim().isEmpty || t.trim() == '♪';
  // la intro: desde el principio hasta el primer verso con texto
  final primero = ls.indexWhere((l) => !vacio(l.$2));
  if (primero < 0) return salida; // solo pausas: no hay nada que cantar
  if (ls[primero].$1 >= pausaMinima) salida.add(ItemKaraoke(0, ls[primero].$1, null));
  for (var i = primero; i < ls.length; i++) {
    final (inicio, texto) = ls[i];
    final siguiente = i + 1 < ls.length ? ls[i + 1].$1 : null;
    if (vacio(texto)) {
      // un verso vacío: pausa si dura lo suficiente (si no, sigue el verso anterior)
      if (siguiente != null && siguiente - inicio >= pausaMinima) salida.add(ItemKaraoke(inicio, siguiente, null));
      continue;
    }
    final rel = palabras != null && i < palabras.length ? palabras[i] : null;
    final finPalabras = rel == null || rel.isEmpty ? null : inicio + rel.last.$2;
    final fin = finPalabras ?? _finEstimado(inicio, texto);
    final hastaSiguiente = siguiente ?? inicio + 6000;
    salida.add(ItemKaraoke(inicio, math.max(inicio + 1, math.min(fin, hastaSiguiente)), i));
    if (siguiente == null || (i + 1 < ls.length && vacio(ls[i + 1].$2))) continue;
    final hueco = siguiente - fin;
    final larga = finPalabras != null ? hueco >= pausaMinima : siguiente - inicio >= _huecoSinPalabras && hueco >= 6000;
    if (larga) salida.add(ItemKaraoke(fin + 300, siguiente, null));
  }
  return salida;
}

/// La fila que suena en [ms] (−1 antes de la primera). Empieza a mirar desde [desde] (la que sonaba),
/// así a cada cuadro solo se comparan una o dos filas.
int indiceKaraoke(List<ItemKaraoke> items, int ms, {int desde = -1}) {
  if (items.isEmpty) return -1;
  var i = desde.clamp(-1, items.length - 1);
  // hacia atrás (se buscó hacia atrás o se corrigió la sincronía)
  while (i >= 0 && items[i].inicio > ms) {
    i--;
  }
  // hacia adelante
  while (i + 1 < items.length && items[i + 1].inicio <= ms) {
    i++;
  }
  return i;
}

/// El fondo del karaoke: manchas grandes y suaves con los colores de la carátula que se desplazan muy
/// despacio, como el fondo de las letras de Apple Music. No usa la imagen (nada que decodificar ni
/// desenfocar): son cuatro degradados radiales que la GPU pinta sin esfuerzo.
class FondoFluido extends StatefulWidget {
  const FondoFluido({super.key, required this.colores, this.enMovimiento = true});

  /// Los tonos de la carátula (el primero, el de fondo; luego los vivos).
  final List<Color> colores;

  /// Se mueve solo si suena y no se pidió quietud (pausa, «quitar animaciones», ahorro).
  final bool enMovimiento;

  @override
  State<FondoFluido> createState() => _FondoFluidoState();
}

class _FondoFluidoState extends State<FondoFluido> with SingleTickerProviderStateMixin {
  late final Ticker _reloj = createTicker(_cuadro);

  /// Tiempo del fondo en segundos: solo avanza mientras se mueve (al volver sigue donde iba).
  final _t = ValueNotifier<double>(7.3);
  Duration _ultimo = Duration.zero, _acumulado = Duration.zero;

  @override
  void initState() {
    super.initState();
    if (widget.enMovimiento) _reloj.start();
  }

  @override
  void didUpdateWidget(covariant FondoFluido old) {
    super.didUpdateWidget(old);
    if (widget.enMovimiento && !_reloj.isActive) {
      _ultimo = _acumulado = Duration.zero;
      _reloj.start();
    } else if (!widget.enMovimiento && _reloj.isActive) {
      _reloj.stop();
    }
  }

  void _cuadro(Duration t) {
    if (_ultimo != Duration.zero) _acumulado += t - _ultimo;
    _ultimo = t;
    // ~24 cuadros por segundo bastan para algo que tarda medio minuto en dar una vuelta:
    // entre medias no cambia el valor y no se repinta nada
    if (_acumulado < const Duration(milliseconds: 41)) return;
    _t.value += _acumulado.inMicroseconds / 1e6;
    _acumulado = Duration.zero;
  }

  @override
  void dispose() {
    _reloj.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: PintorFondoFluido(_t, widget.colores),
          child: const SizedBox.expand(),
        ),
      );
}

@visibleForTesting
class PintorFondoFluido extends CustomPainter {
  PintorFondoFluido(this.t, this.colores) : super(repaint: t);

  final ValueListenable<double> t;
  final List<Color> colores;

  Color _c(int i) => colores.isEmpty ? const Color(0xFF2A3240) : colores[i % colores.length];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = t.value;
    final base = _c(0);
    final oscuro = Color.lerp(base, Colors.black, 0.55)!;
    canvas.drawRect(Offset.zero & size, Paint()..color = oscuro);
    final lado = math.max(size.width, size.height);
    // cuatro manchas: cada una describe un ocho lento con su propio ritmo (periodos de 23 a 41 s)
    final manchas = <(Color, double, double, double, double, double)>[
      // color, centro x, centro y, radio, velocidad, fase
      (Color.lerp(_c(1), base, 0.25)!, 0.20, 0.22, 0.85, 0.27, 0.0),
      (Color.lerp(_c(2), base, 0.15)!, 0.85, 0.35, 0.80, 0.19, 1.7),
      (Color.lerp(base, Colors.white, 0.12)!, 0.35, 0.78, 0.90, 0.23, 3.1),
      (Color.lerp(_c(1), _c(2), 0.5)!, 0.75, 0.92, 0.70, 0.15, 4.6),
    ];
    for (final (color, cx, cy, r, v, f) in manchas) {
      final a = s * v + f;
      final centro = Offset(
        size.width * (cx + 0.22 * math.sin(a) + 0.08 * math.sin(a * 2.3)),
        size.height * (cy + 0.16 * math.cos(a * 0.8) + 0.06 * math.sin(a * 1.7)),
      );
      final radio = lado * r * (0.92 + 0.08 * math.sin(a * 1.3));
      canvas.drawCircle(
        centro,
        radio,
        Paint()
          ..shader = RadialGradient(colors: [
            color.withValues(alpha: 0.78),
            color.withValues(alpha: 0.32),
            color.withValues(alpha: 0),
          ], stops: const [0, 0.45, 1]).createShader(Rect.fromCircle(center: centro, radius: radio)),
      );
    }
    // un velo oscuro para que el blanco de la letra se lea siempre (más denso abajo, donde van los controles)
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x33000000), Color(0x40000000), Color(0x80000000)],
          stops: [0, 0.6, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant PintorFondoFluido old) => !listEquals(old.colores, colores) || old.t != t;
}

/// Los tres puntos de una pausa instrumental: mientras suena se llenan uno tras otro y respiran;
/// al acabar la pausa se encogen. Quieta (sin animar) cuando no es la que suena.
class PuntosPausa extends StatelessWidget {
  const PuntosPausa({
    super.key,
    required this.inicio,
    required this.fin,
    required this.activa,
    required this.ms,
    this.tamano = 14,
    this.color = Colors.white,
    this.quieto = false,
  });

  final int inicio, fin;
  final bool activa;

  /// La posición (ms de la letra) interpolada: solo se escucha si la pausa está sonando.
  final ValueListenable<int> ms;
  final double tamano;
  final Color color;

  /// Sin respirar (con «quitar animaciones»): solo se llenan.
  final bool quieto;

  @override
  Widget build(BuildContext context) {
    final caja = SizedBox(height: tamano * 2.2, width: tamano * 6);
    if (!activa) {
      return Semantics(
        label: 'Pausa instrumental',
        child: SizedBox(
          height: tamano * 2.2,
          child: Align(alignment: Alignment.centerLeft, child: _puntos(0, 1, 0.22)),
        ),
      );
    }
    return Semantics(
      label: 'Pausa instrumental',
      child: RepaintBoundary(
        child: ValueListenableBuilder<int>(
          valueListenable: ms,
          builder: (_, m, _) {
            final largo = math.max(1, fin - inicio);
            final f = ((m - inicio) / largo).clamp(0.0, 1.0);
            // respira con un ritmo tranquilo; en el último medio segundo se encoge y se va
            final resto = fin - m;
            final salida = resto < 500 ? (resto / 500).clamp(0.0, 1.0) : 1.0;
            final latido = quieto ? 1.0 : 1 + 0.12 * math.sin(m / 1000 * math.pi * 1.6);
            return SizedBox(
              height: caja.height,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Transform.scale(
                  scale: latido * (0.6 + 0.4 * salida),
                  alignment: Alignment.centerLeft,
                  child: _puntos(f, salida, 0.3),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// [f]: cuánto de la pausa pasó (cada punto se enciende en su tercio).
  Widget _puntos(double f, double opacidad, double tenue) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var k = 0; k < 3; k++) ...[
            if (k > 0) SizedBox(width: tamano * 0.7),
            Container(
              width: tamano,
              height: tamano,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(
                    alpha: (tenue + (1 - tenue) * ((f * 3 - k).clamp(0.0, 1.0))) * opacidad),
              ),
            ),
          ],
        ],
      );
}
