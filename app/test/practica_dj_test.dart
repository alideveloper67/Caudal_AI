// Modo práctica: la nota de fase y de tempo, la cuenta de una práctica, la elección de la pareja de
// canciones y el récord.
import 'dart:math';

import 'package:caudal/nucleo/practica_dj.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:flutter_test/flutter_test.dart';

import 'platos_test.dart' show analisis, pista;

void main() {
  test('la nota de fase y de tempo', () {
    expect(puntosFase(0), 100);
    expect(puntosFase(-faseSinError), 100);
    expect(puntosFase(29), closeTo(50, 0.01));
    expect(puntosFase(-faseMaxima), 0);
    expect(puntosFase(200), 0);
    expect(puntosTempo(0.0005), 100);
    expect(puntosTempo(0.008), closeTo(50, 0.01));
    expect(puntosTempo(-0.02), 0);
    expect(puntosMedida(0, 0), 100);
    expect(puntosMedida(100, 0), closeTo(35, 1e-9));
  });

  test('una práctica: hacen falta 20 s, termina sola al minuto, veredicto y consejo', () {
    final p = PuntuacionPractica();
    for (var i = 0; i < 40; i++) {
      p.anotar(4, 0.0002);
    }
    expect(p.segundos, 10);
    expect(p.cuenta, isFalse);
    for (var i = 0; i < 40; i++) {
      p.anotar(29, 0.0002); // golpes separados, tempo perfecto
    }
    expect(p.cuenta, isTrue);
    expect(p.puntos, closeTo((100 + (0.65 * 50 + 35)) / 2, 1));
    expect(p.puntosRecientes(), closeTo(0.65 * 50 + 35, 1));
    expect(p.consejo, contains('juntar los golpes'));
    expect(p.faseMedia, closeTo(16.5, 1e-9));
    expect(p.terminada, isFalse);
    for (var i = 0; i < 160; i++) {
      p.anotar(0, 0.03);
    }
    expect(p.terminada, isTrue);
    expect(PuntuacionPractica().veredicto, contains('Descuadradas'));
  });

  test('la pareja: mejor con tempos a 1,5–8 %; si no, cualquiera que se iguale; null si no hay', () {
    final ritmos = <String, AnalisisRitmo>{
      'yt:id1': analisis(120),
      'yt:id2': analisis(124), // 3,3 %: reto
      'yt:id3': analisis(120.2), // casi igual
      'yt:id4': analisis(170), // lejísimos
    };
    final pistas = [pista(1), pista(2), pista(3), pista(4), pista(1), pista(5)];
    for (var semilla = 0; semilla < 20; semilla++) {
      final par = elegirParPractica(pistas, (c) => ritmos[c], azar: Random(semilla))!;
      final claves = {par.$1['clave'], par.$2['clave']};
      expect(claves.contains('yt:id2'), isTrue, reason: 'siempre el reto (124 con 120 o 120,2)');
      expect(claves.contains('yt:id4'), isFalse);
    }
    final faciles = {'yt:id1': analisis(120), 'yt:id3': analisis(120.2)};
    expect(elegirParPractica(pistas, (c) => faciles[c]), isNotNull);
    expect(elegirParPractica([pista(1), pista(4)], (c) => ritmos[c]), isNull);
    expect(elegirParPractica([pista(1)], (c) => ritmos[c]), isNull);
    expect(sirvePractica(const AnalisisRitmo(bpm: 0)), isFalse);
  });

  test('el récord: sube solo si se supera; cuenta los intentos', () {
    final r0 = RecordPractica.deJson(null);
    expect(r0.puntos, 0);
    final r1 = r0.con(62, DateTime(2026, 12, 5));
    expect(r1.puntos, 62);
    final r2 = r1.con(40, DateTime(2026, 12, 6));
    expect(r2.puntos, 62);
    expect(r2.intentos, 2);
    expect(r2.fecha, DateTime(2026, 12, 5));
    final r3 = RecordPractica.deJson(r2.con(88, DateTime(2026, 12, 7)).aJson());
    expect(r3.puntos, 88);
    expect(r3.intentos, 3);
  });
}
