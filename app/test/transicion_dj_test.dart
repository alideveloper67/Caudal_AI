// Transiciones de DJ del teléfono: el plan puro (nucleo/transicion_dj.dart) con análisis sintéticos.
// Alineación (≤ 10 ms en cada uno del cambio, también con tempo que deriva y a mitad o doble de tempo), curvas
// continuas y de potencia constante, estilo según la pareja, regreso del tempo y el amarre de fase simulado.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:caudal/nucleo/mezcla_dj.dart' show TipoTransicion;
import 'package:caudal/nucleo/ritmo.dart';
import 'package:caudal/nucleo/transicion_dj.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una canción sintética: rejilla (uno o varios tramos), frases cada 8 compases desde el uno, salida 3 frases
/// antes del final.
AnalisisRitmo cancion({
  required double bpm,
  double uno = 0.4,
  double dur = 240,
  String camelot = '8A',
  double tonoConf = 0.9,
  List<TramoRejilla>? rejilla,
  double inicioMusica = 0.3,
  double? finMusica,
  bool conSalida = true,
}) {
  final p = 60 / bpm;
  final rej = rejilla ?? [TramoRejilla(uno, p, ((dur - uno) / p).floor() + 1)];
  final pulsos = pulsosDeRejilla(rej);
  final frases = [for (var k = 0; k < pulsos.length; k += 32) pulsos[k]];
  return AnalisisRitmo(
    bpm: bpm, primerTiempo: uno, version: 3, confianza: 0.9, unoConf: 0.9, rejilla: rej,
    frases: frases, salidaInicio: conSalida && frases.length > 4 ? frases[frases.length - 3] : null,
    introFin: frases.length > 1 ? frases[1] : null, inicioMusica: inicioMusica, finMusica: finMusica ?? dur - 1,
    duracionAnalizada: dur, camelot: camelot, tonoConf: tonoConf, energia: 0.6,
  );
}

/// Reproduce la que entra a la velocidad que pide el plan (paso de 1 ms de la que sale) y devuelve, para cada
/// uno de la que sale dentro de la ventana, el desfase con el uno de la que entra (segundos).
List<double> desfasesSimulados(PlanTransicion plan, RejillaDj rs, RejillaDj re) {
  var s = plan.arranqueSale, e = plan.arranqueEntra;
  const dt = 0.001;
  final errores = <double>[];
  var k = rs.unoCercano(plan.desde, haciaDelante: true);
  while (s < plan.hasta) {
    final siguiente = rs.tiempo(k.toDouble());
    if (s + dt >= siguiente && siguiente <= plan.hasta) {
      // la que entra justo en ese instante
      final eAhi = e + (siguiente - s) * plan.razonEn(s);
      final kE = re.indice(eAhi);
      final uno = re.unoCercano(eAhi);
      errores.add((kE - uno) * re.periodoEn(eAhi));
      k += tiemposPorCompas;
    }
    e += dt * plan.razonEn(s);
    s += dt;
  }
  return errores;
}

void main() {
  group('rejilla', () {
    test('índice y tiempo son inversos, también entre tramos que derivan', () {
      const r = [TramoRejilla(0.5, 0.5, 100), TramoRejilla(50.2, 0.49, 100)];
      final g = RejillaDj.de(cancion(bpm: 120, uno: 0.5, rejilla: r))!;
      for (final t in [0.0, 0.5, 10.3, 49.9, 50.05, 50.2, 80.0, 120.0]) {
        expect(g.tiempo(g.indice(t)), closeTo(t, 1e-9));
      }
      expect(g.indice(50.2), 100); // el primer pulso del segundo tramo sigue la cuenta
      expect(g.esUno(g.kUno + 8), isTrue);
      expect(g.esUno(g.kUno + 6), isFalse);
    });

    test('sin rejilla, con tempo y uno: rejilla regular desde el uno; sin fase o sin tempo: nada', () {
      final g = RejillaDj.de(const AnalisisRitmo(bpm: 120, primerTiempo: 1.3, duracionAnalizada: 200))!;
      expect(g.tiempo(g.kUno.toDouble()), closeTo(1.3, 1e-9));
      expect(g.periodoEn(20), closeTo(0.5, 1e-9));
      expect(RejillaDj.de(const AnalisisRitmo(bpm: 120, sinFase: true)), isNull);
      expect(RejillaDj.de(const AnalisisRitmo(bpm: 0)), isNull);
      expect(RejillaDj.de(null), isNull);
    });
  });

  group('alineación', () {
    test('mezcla 124 → 128: cada uno de la ventana cae en un uno de la que entra (≤ 10 ms)', () {
      final a = cancion(bpm: 124, uno: 0.37), b = cancion(bpm: 128, uno: 0.52, camelot: '9A');
      final plan = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60);
      expect(plan.tipo, TipoTransicion.graves);
      expect(plan.alineado, isTrue);
      expect(plan.estira, isTrue);
      expect(plan.razon, closeTo(124 / 128, 1e-9)); // la que entra frena un 3,1 % sin cambiar el tono
      expect(plan.ancla, closeTo(a.salidaInicio!, 1e-9)); // sale en su frase de salida
      expect(plan.anclaEntra, closeTo(b.frases.first, 1e-9)); // entra en su primera frase
      final rs = RejillaDj.de(a)!, re = RejillaDj.de(b)!;
      // la cuenta exacta (el mapa del plan) y la simulada (velocidad integrada desde que arranca callada)
      for (var j = 0; j <= plan.compases; j++) {
        final s = rs.tiempo((rs.unoCercano(plan.ancla) + j * 4).toDouble());
        final e = plan.entradaEn(s);
        expect((e - re.tiempo(re.unoCercano(e).toDouble())).abs(), lessThan(0.010), reason: 'compás $j');
      }
      final err = desfasesSimulados(plan, rs, re);
      expect(err.length, greaterThanOrEqualTo(plan.compases)); // los unos de la ventana
      expect(err.map((x) => x.abs()).reduce(max), lessThan(0.010));
    });

    test('con el tempo que deriva (rejilla en tramos) sigue amarrado', () {
      final pa = 60 / 124.0, pb = 60 / 127.0;
      final a = cancion(bpm: 124, uno: 0.37, rejilla: [
        TramoRejilla(0.37, pa, 200), TramoRejilla(0.37 + 200 * pa + 0.004, pa * 1.004, 270),
      ]);
      final b = cancion(bpm: 127, uno: 0.2, rejilla: [
        TramoRejilla(0.2, pb, 48), TramoRejilla(0.2 + 48 * pb - 0.003, pb * 0.996, 400),
      ]);
      final plan = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60);
      expect(plan.alineado, isTrue);
      final err = desfasesSimulados(plan, RejillaDj.de(a)!, RejillaDj.de(b)!);
      expect(err, isNotEmpty);
      expect(err.map((x) => x.abs()).reduce(max), lessThan(0.010));
    });

    test('tempo a la mitad (140 → 70): un pulso de la nueva por cada dos, unos a la vez', () {
      final a = cancion(bpm: 140, uno: 0.1), b = cancion(bpm: 71, uno: 0.9);
      final plan = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60);
      expect(plan.multiplo, 0.5);
      expect(plan.razon, closeTo(0.5 * 140 / 71, 1e-9));
      final err = desfasesSimulados(plan, RejillaDj.de(a)!, RejillaDj.de(b)!);
      // a medio tempo la nueva tiene un uno cada dos compases de la que sale: se mira la fase del pulso
      expect(err.every((x) => (x.abs() < 0.010) || ((x.abs() - 60 / 71 * 2).abs() < 0.010)), isTrue, reason: '$err');
    });

    test('arranca callada antes de la ventana; si la nueva empieza en 0, arranca justo a tiempo', () {
      final a = cancion(bpm: 124), b = cancion(bpm: 124, uno: 0.4);
      final p = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60);
      // el ancla de la nueva está a 0,4 s de su inicio: no caben 1,5 s callada antes, arranca en 0
      expect(p.arranqueEntra, 0);
      expect(p.arranqueSale, closeTo(p.desde - 0.4, 1e-6));
      final b2 = cancion(bpm: 124, uno: 0.4, inicioMusica: 10); // la música de la nueva empieza más tarde
      final p2 = planificarTransicion(sale: a, entra: b2, duracionSale: 240, desde: 60);
      expect(p2.arranqueSale, closeTo(p2.desde - adelantoEntrada, 1e-9));
      expect(p2.entradaEn(p2.arranqueSale), closeTo(p2.arranqueEntra, 1e-9));
      expect(p2.anclaEntra, greaterThanOrEqualTo(10 - 0.05));
    });

    test('respeta «desde» y el final de la música: si no cabe la frase de salida, otra o más corta', () {
      final a = cancion(bpm: 124, dur: 240);
      final tarde = a.salidaInicio! + 1; // ya pasó la frase de salida
      final p = planificarTransicion(sale: a, entra: cancion(bpm: 124), duracionSale: 240, desde: tarde);
      expect(p.desde, greaterThanOrEqualTo(tarde));
      expect(p.hasta, lessThanOrEqualTo(a.finMusica + 1e-6));
      expect(p.compases, greaterThanOrEqualTo(1));
      final g = RejillaDj.de(a)!;
      expect(g.esUno(g.indice(p.ancla).round()), isTrue);
    });
  });

  group('curvas', () {
    for (final tipo in [TipoTransicion.graves, TipoTransicion.filtro, TipoTransicion.fundido, TipoTransicion.corte]) {
      test('${tipo.name}: potencia constante, continuas, sin pasarse del margen', () {
        final a = cancion(bpm: 124), b = cancion(bpm: 126, camelot: '8A');
        final plan = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60, tipo: tipo);
        expect(plan.tipo, tipo);
        PuntoDj? antes;
        const h = 1e-5;
        final topeSuma = pow(10, margenCruceDb / 20) + 1e-9;
        for (var x = -0.01; x <= 1.01; x += h) {
          final p = plan.punto(x);
          expect(p.volSale * p.volSale + p.volEntra * p.volEntra, closeTo(1, 1e-9));
          expect(p.ampSale + p.ampEntra, lessThanOrEqualTo(topeSuma));
          expect(p.margen, inInclusiveRange(pow(10, -3.1 / 20), 1));
          if (antes != null) {
            expect((p.volSale - antes.volSale).abs(), lessThan(1e-3));
            expect((p.volEntra - antes.volEntra).abs(), lessThan(1e-3));
            final ba = antes.sale.bandas(), bb = p.sale.bandas(), ea = antes.entra.bandas(), eb = p.entra.bandas();
            for (final k in ba.keys) {
              expect((bb[k]! - ba[k]!).abs(), lessThan(0.2), reason: 'sale $k en $x');
              expect((eb[k]! - ea[k]!).abs(), lessThan(0.2), reason: 'entra $k en $x');
            }
          }
          antes = p;
        }
        final ini = plan.punto(0), fin = plan.punto(1);
        expect(ini.volSale, 1);
        expect(ini.volEntra, 0);
        expect(fin.volSale, closeTo(0, 1e-12));
        expect(fin.volEntra, 1);
        expect(fin.entra.esNeutro, isTrue); // la que se queda suena tal cual al acabar
        expect(ini.sale.esNeutro, isTrue); // y la que sale empieza tal cual
      });
    }

    test('cambio de graves: nunca dos graves a la vez, y el cambio termina antes del uno del medio', () {
      final a = cancion(bpm: 124), b = cancion(bpm: 124);
      final plan = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60);
      expect(plan.tipo, TipoTransicion.graves);
      for (var x = 0.0; x <= 1; x += 0.001) {
        final p = plan.punto(x);
        // la suma de los dos graves (en amplitud, en fase: el peor caso) no pasa de lo que tendría uno solo
        // (+0,01 dB: lo que se cuela del grave quitado, -26 dB, al principio y al final)
        final g = p.volSale * pow(10, p.sale.graves / 20) + p.volEntra * pow(10, p.entra.graves / 20);
        expect(g, lessThanOrEqualTo(1.002), reason: 'en $x');
      }
      final medio = (plan.compases / 2).round() / plan.compases;
      expect(plan.punto(medio).sale.graves, closeTo(dbGravesFuera, 0.5));
      expect(plan.punto(medio).entra.graves, closeTo(0, 0.5));
      expect(plan.punto(medio - 1 / (plan.compases * 4)).sale.graves, closeTo(0, 0.5)); // un pulso antes, aún no
    });

    test('filtros: cadena neutra con las 8 bandas; órdenes solo de lo que cambia y el regreso exacto a 0', () {
      final c = cadenaDj();
      expect(c, startsWith('@dj:lavfi=['));
      expect('equalizer@'.allMatches(c).length, bandasDj.length);
      expect(c, contains('equalizer@djg1=f=45:t=q:w=1.2:g=0.00'));
      expect(ordenesDj(null, FiltroDj.neutro).length, bandasDj.length);
      final o = ordenesDj(FiltroDj.neutro, const FiltroDj(graves: -10));
      expect(o.map((x) => x.$3), ['equalizer@djg1', 'equalizer@djg2', 'equalizer@djg3']);
      expect(o.first, ('g', '-10.00', 'equalizer@djg1'));
      expect(ordenesDj(const FiltroDj(graves: -10), const FiltroDj(graves: -10.1)), isEmpty);
      expect(ordenesDj(const FiltroDj(graves: -0.1), FiltroDj.neutro).first, ('g', '0.00', 'equalizer@djg1'));
      expect(cadenaDj(const FiltroDj(agudos: -24)), contains('equalizer@dja3=f=14000:t=q:w=0.9:g=-24.00'));
      expect(cadenaDj(FiltroDj.neutro, true), endsWith('],@djtempo:$estiradorDj'));
    });

    test('envío: un barrido lento (0,15 dB por tic) llega igual, a saltitos de 0,2 dB, y acaba exacto', () {
      final e = EnvioFiltroDj(FiltroDj.neutro);
      var mandadas = 0;
      for (var k = 1; k <= 160; k++) {
        final o = e.ordenes(FiltroDj(corte: -0.15 * k));
        mandadas += o.length;
        final puesto = e.enviado!['djg1']!;
        expect((puesto - (-0.15 * k)).abs(), lessThan(0.2)); // nunca más de 0,2 dB por detrás
      }
      expect(mandadas, greaterThan(100));
      e.ordenes(FiltroDj.neutro);
      expect(e.enviado!.values.every((v) => v == 0), isTrue);
      expect(e.ordenes(FiltroDj.neutro), isEmpty);
    });

    test('volumen de mpv cúbico: el factor al cubo es la amplitud pedida; ExoPlayer lineal', () {
      for (final a in [0.0, 0.1, 0.5, 0.707, 1.0]) {
        expect(pow(factorVolumenDj(a), 3), closeTo(a, 1e-12));
        expect(factorVolumenDj(a, cubico: false), a);
      }
      expect(factorVolumenDj(1.4), 1);
    });
  });

  group('estilo', () {
    test('tempo cerca y tono compatible: mezcla larga de 16 compases con cambio de graves', () {
      final p = planificarTransicion(sale: cancion(bpm: 124, camelot: '8A'), entra: cancion(bpm: 126, camelot: '9A'),
          duracionSale: 240, desde: 60);
      expect(p.tipo, TipoTransicion.graves);
      expect(p.compases, compasesLargos);
      expect(p.filtros, isTrue);
      expect(p.motivo, contains('cambio de graves'));
    });

    test('tonos que chocan: filtro de 4 compases', () {
      final p = planificarTransicion(sale: cancion(bpm: 124, camelot: '8A'), entra: cancion(bpm: 124, camelot: '2B'),
          duracionSale: 240, desde: 60);
      expect(p.tipo, TipoTransicion.filtro);
      expect(p.compases, compasesCortos);
    });

    test('tonalidad poco fiable: no se cuenta como choque', () {
      final p = planificarTransicion(sale: cancion(bpm: 124, camelot: '8A', tonoConf: 0.1),
          entra: cancion(bpm: 124, camelot: '2B', tonoConf: 0.1), duracionSale: 240, desde: 60);
      expect(p.tipo, TipoTransicion.graves);
    });

    test('más del 8 % de tempo: corte en el uno, sin estirar, la nueva casi entera en el golpe', () {
      final a = cancion(bpm: 100), b = cancion(bpm: 128);
      final p = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60);
      expect(p.tipo, TipoTransicion.corte);
      expect(p.razon, 1);
      expect(p.estira, isFalse);
      expect(p.duracion, lessThanOrEqualTo(0.33 + 1e-9));
      expect(p.punto(p.avance(p.ancla)).volEntra, greaterThan(0.98));
      expect(p.punto(p.avance(p.ancla)).volSale, lessThan(0.15)); // la que sale, ya a −17 dB en el golpe
      expect(p.entradaEn(p.ancla), closeTo(p.anclaEntra, 1e-12)); // el uno de las dos, a la vez
      expect(RejillaDj.de(b)!.esUno(RejillaDj.de(b)!.indice(p.anclaEntra).round()), isTrue);
      // pedir una mezcla larga con tempos tan lejos también da corte (sonaría a golpes desfasados)
      expect(planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60, tipo: TipoTransicion.graves).tipo,
          TipoTransicion.corte);
    });

    test('iPhone (sin scaletempo): 3 % de diferencia es corte; 0,1 % se mezcla sin estirar', () {
      final a = cancion(bpm: 124);
      expect(planificarTransicion(sale: a, entra: cancion(bpm: 128), duracionSale: 240, desde: 60, puedeEstirar: false)
          .tipo, TipoTransicion.corte);
      final p = planificarTransicion(sale: a, entra: cancion(bpm: 124.1), duracionSale: 240, desde: 60, puedeEstirar: false);
      expect(p.tipo, TipoTransicion.graves);
      expect(p.razon, 1);
    });

    test('motor sin filtros (ExoPlayer o un filtro que falló): fundido al compás, corto', () {
      final p = planificarTransicion(sale: cancion(bpm: 124), entra: cancion(bpm: 125), duracionSale: 240, desde: 60,
          puedeFiltrar: false);
      expect(p.tipo, TipoTransicion.fundido);
      expect(p.alineado, isTrue);
      expect(p.filtros, isFalse);
      expect(p.compases, compasesCortos);
      expect(p.punto(0.5).sale.esNeutro && p.punto(0.5).entra.esNeutro, isTrue);
    });

    test('sin análisis: fundido libre que acaba con la música', () {
      final p = planificarTransicion(sale: null, entra: cancion(bpm: 120), duracionSale: 200, desde: 30);
      expect(p.tipo, TipoTransicion.fundido);
      expect(p.alineado, isFalse);
      expect(p.hasta, 200);
      expect(p.duracion, 8);
      expect(p.motivo, contains('la que suena'));
    });

    test('lo pedido en la mesa: tipo, largo en compases y punto de salida marcado', () {
      final a = cancion(bpm: 124), b = cancion(bpm: 124);
      final frase = a.frases[a.frases.length - 5];
      final p = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60, tipo: TipoTransicion.filtro,
          segundos: 8, salida: frase + 1.0);
      expect(p.tipo, TipoTransicion.filtro);
      expect(p.compases, 4); // 8 s a 124 BPM ≈ 4 compases
      expect(p.ancla, closeTo(frase, 1e-9)); // la frase más cercana a lo marcado
      final eco = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60, tipo: TipoTransicion.eco);
      expect(eco.tipo, TipoTransicion.filtro); // el teléfono no tiene eco
    });
  });

  group('tempo', () {
    test('tras el cambio vuelve a su tempo poco a poco, sin saltos', () {
      final p = planificarTransicion(sale: cancion(bpm: 120), entra: cancion(bpm: 126), duracionSale: 240, desde: 60);
      expect(p.razonFinal, closeTo(120 / 126, 1e-6));
      expect(p.regreso, inInclusiveRange(6, 16));
      expect(p.razonTras(0), closeTo(p.razonFinal, 1e-12));
      expect(p.razonTras(p.regreso), 1);
      expect(p.razonTras(p.regreso + 5), 1);
      var antes = p.razonTras(0);
      for (var t = 0.05; t <= p.regreso; t += 0.05) {
        final r = p.razonTras(t);
        expect(r, greaterThanOrEqualTo(antes - 1e-12)); // solo sube (de 0,952 a 1)
        expect(r - antes, lessThan(0.0015)); // pasitos de menos de 0,15 % cada 50 ms
        antes = r;
      }
    });
  });

  group('amarre de fase', () {
    /// Simula los dos motores a 30 Hz: la que entra arranca tarde, el salto tarda en hacerse, la posición llega
    /// cada ~23 ms con ruido y el tempo real de la nueva difiere un 0,1 % de su análisis.
    List<(double, double, double)> simular({double tarde = 0.08, double latenciaSalto = 0.035, bool tempo = true}) {
      final a = cancion(bpm: 124), b = cancion(bpm: 127, uno: 0.4, inicioMusica: 12);
      final plan = planificarTransicion(sale: a, entra: b, duracionSale: 240, desde: 60);
      final c = CorrectorFase(plan, puedeAjustarTempo: tempo);
      final azar = Random(7);
      var s = plan.arranqueSale, e = plan.arranqueEntra - tarde * plan.razon;
      var razon = plan.razonEn(s);
      double? saltoEn;
      double? destino;
      var reloj = 0.0;
      final salida = <(double, double, double)>[]; // (avance, error real, volumen de la nueva)
      const dt = 0.001;
      var proxTic = 0.0;
      while (s < plan.hasta) {
        reloj += dt;
        s += dt;
        e += dt * razon * 1.001; // la nueva va un 0,1 % más rápida que lo que dice su análisis
        if (saltoEn != null && reloj >= saltoEn) {
          e = destino!;
          saltoEn = null;
        }
        if (reloj >= proxTic) {
          proxTic += 1 / 30;
          // lo que se lee: cuantizado a 23 ms y con ±2 ms de ruido
          double leer(double x) => (x / 0.023).floor() * 0.023 + 0.0115 + (azar.nextDouble() - 0.5) * 0.004;
          final p = plan.punto(plan.avance(s));
          final acc = c.corregir(posSale: leer(s), posEntra: leer(e), volEntra: p.volEntra);
          razon = acc.razon;
          if (acc.irA != null) {
            saltoEn = reloj + latenciaSalto;
            destino = acc.irA! + latenciaSalto * razon; // mientras salta, el reloj sigue
          }
          salida.add((plan.avance(s), e - plan.entradaEn(s), p.volEntra));
        }
      }
      return salida;
    }

    test('arranca 80 ms tarde: callada salta y se amarra; cuando se oye, ≤ 10 ms y sin saltos', () {
      final r = simular();
      final audible = [for (final x in r) if (x.$3 >= 0.25) x];
      expect(audible, isNotEmpty);
      expect(audible.map((x) => x.$2.abs()).reduce(max), lessThan(0.010));
      // amarrada ya antes de que empiece a oírse
      final alEmpezar = r.firstWhere((x) => x.$1 >= 0);
      expect(alEmpezar.$2.abs(), lessThan(0.010));
    });

    test('sin poder tocar el tempo (iPhone): solo saltos mientras está callada', () {
      final r = simular(tempo: false, tarde: 0.2);
      final alEmpezar = r.firstWhere((x) => x.$1 >= 0);
      expect(alEmpezar.$2.abs(), lessThan(0.015));
    });
  });

  group('guion para libmpv', () {
    // Lo que el teléfono haría en cada tic de 30 Hz (volúmenes y órdenes af-command, ya con el umbral de 0,2 dB),
    // para herramientas/medir_transicion_dj.py: lo pasa por el libmpv de la PC y mide la mezcla de verdad.
    test('escribe build/transicion_dj/guion.json', () {
      Map<String, Object> escenario(String nombre, AnalisisRitmo a, AnalisisRitmo b, {TipoTransicion? tipo}) {
        final plan = planificarTransicion(sale: a, entra: b, duracionSale: a.duracionAnalizada, desde: 40, tipo: tipo);
        final tics = <Map<String, Object>>[];
        final fs = EnvioFiltroDj(), fe = EnvioFiltroDj();
        for (var s = plan.arranqueSale; s <= plan.hasta + 0.2; s += 1 / 30) {
          final p = plan.punto(plan.avance(s));
          final e = plan.entradaEn(s);
          tics.add({
            's': s, 'e': e, 'amp_sale': p.ampSale, 'amp_entra': p.ampEntra, 'razon': plan.razonEn(s),
            'ordenes_sale': [for (final o in fs.ordenes(p.sale)) [o.$1, o.$2, o.$3]],
            'ordenes_entra': [for (final o in fe.ordenes(p.entra)) [o.$1, o.$2, o.$3]],
          });
        }
        return {
          'nombre': nombre,
          'a': {'bpm': a.bpm, 'uno': a.uno, 'dur': a.duracionAnalizada},
          'b': {'bpm': b.bpm, 'uno': b.uno, 'dur': b.duracionAnalizada},
          'plan': plan.aJson(),
          'cadena_sale': cadenaDj(plan.punto(-1).sale),
          'cadena_entra': cadenaDj(plan.punto(-1).entra, plan.estira && plan.razon != 1),
          'tics': tics,
        };
      }

      final guion = {
        'escenarios': [
          escenario('graves 124 → 128', cancion(bpm: 124, uno: 0.37, dur: 120),
              cancion(bpm: 128, uno: 0.52, dur: 120, inicioMusica: 0.5, camelot: '9A')),
          escenario('filtro 124 → 124 (tonos que chocan)', cancion(bpm: 124, uno: 0.25, dur: 120),
              cancion(bpm: 124, uno: 0.61, dur: 120, camelot: '2B')),
          escenario('corte 100 → 128', cancion(bpm: 100, uno: 0.3, dur: 120), cancion(bpm: 128, uno: 0.44, dur: 120)),
        ],
      };
      expect((guion['escenarios'] as List).map((e) => ((e as Map)['plan'] as Map)['tipo']),
          ['graves', 'filtro', 'corte']);
      final f = File('build/transicion_dj/guion.json')..createSync(recursive: true);
      f.writeAsStringSync(jsonEncode(guion));
    });
  });
}
