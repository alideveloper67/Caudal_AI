import 'package:caudal/nucleo/fiesta_dj.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:flutter_test/flutter_test.dart';

/// El orden de DJ de la fiesta. Los resultados esperados son los mismos que da
/// escritorio/descargador/fiesta_dj.py (escritorio/pruebas/test_fiesta_dj.py usa el mismo caso).
AnalisisRitmo? r(double? bpm, double? energia, String? camelot, double? conf) =>
    ritmoFiesta(bpm: bpm, energia: energia, camelot: camelot, tonoConf: conf);

void main() {
  final cola = [
    CandidataFiesta(1, 0, r(128, 0.8, '8A', 0.9)),
    CandidataFiesta(2, 0, r(90, 0.3, '3B', 0.8)),
    CandidataFiesta(3, 1, r(126, 0.7, '9A', 0.9)),
    const CandidataFiesta(4, 0, null),
    CandidataFiesta(5, 3, r(100, 0.5, '8A', 0.2)),
    CandidataFiesta(6, 0, r(124, 0.75, '8A', 0.9)),
  ];

  test('ritmo: sin tempo válido no hay ritmo', () {
    expect(r(null, 0.5, '8A', 0.9), isNull);
    expect(r(30, 0.5, '8A', 0.9), isNull);
    expect(r(300, 0.5, '8A', 0.9), isNull);
    final x = r(120, null, null, null)!;
    expect(x.bpm, 120);
    expect(x.energia, 0.5);
  });

  test('lo que cuesta cada paso (igual que en la PC)', () {
    expect(costoPasoFiesta(null, r(128, 0.8, '8A', 0.9)), closeTo(5.4, 1e-4));
    expect(costoPasoFiesta(r(125, 0.7, '8A', 0.9), r(126, 0.7, '9A', 0.9)), closeTo(0.49, 1e-4));
    expect(costoPasoFiesta(r(125, 0.8, '8A', 0.9), r(124, 0.3, '8A', 0.9)), closeTo(5.0406, 1e-4),
        reason: 'bajar mucho la energía cuesta más');
    expect(costoPasoFiesta(r(125, 0.8, '8A', 0.9), null), 6);
  });

  test('orden de DJ desde cero y desde lo que suena (mismo resultado que Python)', () {
    expect(ordenFiestaDj(cola), [5, 4, 2, 3, 1, 6]);
    expect(ordenFiestaDj(cola, actual: r(125, 0.7, '8A', 0.9)), [3, 1, 6, 4, 5, 2]);
  });

  test('sin ritmos queda el orden de llegada; los votos adelantan', () {
    expect(ordenFiestaDj(const [CandidataFiesta(1, 0, null), CandidataFiesta(2, 0, null), CandidataFiesta(3, 0, null)]),
        [1, 2, 3]);
    expect(ordenFiestaDj([CandidataFiesta(1, 0, r(120, 0.5, '1A', 0.9)), CandidataFiesta(2, 5, r(120, 0.5, '1A', 0.9))]),
        [2, 1]);
    expect(ordenFiestaDj(const []), isEmpty);
  });

  test('no repite ni pierde canciones', () {
    final o = ordenFiestaDj(cola, actual: r(125, 0.7, '8A', 0.9));
    expect(o.toSet().length, cola.length);
    expect(o.toSet(), {for (final c in cola) c.id});
  });

  test('texto del ritmo', () {
    expect(textoRitmoFiesta(r(123.6, 0.8, '8A', 0.9)), '124 BPM · 8A · energía alta');
    expect(textoRitmoFiesta(r(90, 0.2, '3B', 0.1)), '90 BPM · energía baja', reason: 'el tono poco fiable no se enseña');
    expect(textoRitmoFiesta(null), '');
  });
}
