// El set de un DJ (nucleo/set_dj.dart) y lo que lo usa: «¿Qué sigue?» con semáforo y rueda, la energía del set,
// la rotación, el resumen de un orden, las plantillas, los cambios guardados, el reintento del DJ en vivo, la
// energía en el plan de cada cambio, «mover detrás de» en la cola y las hojas (sin motores ni servicios).
// Los números son los mismos que las pruebas de la PC (escritorio/pruebas/test_set_dj.py).

import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/mezcla_dj.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:caudal/nucleo/set_dj.dart';
import 'package:caudal/nucleo/transicion_dj.dart';
import 'package:caudal/reproduccion/cola_ops.dart' as cola;
import 'package:caudal/reproduccion/dj_en_vivo.dart';
import 'package:caudal/ui/cambios_guardados_hoja.dart';
import 'package:caudal/ui/energia_set_hoja.dart';
import 'package:caudal/ui/que_sigue_hoja.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Json _p(String id, {String artista = '', String? titulo}) =>
    {'clave': 'yt:$id', 'video_id': id, 'titulo': titulo ?? 'Canción $id', 'artista': artista, 'duracion': 200};

AnalisisRitmo _an(double bpm, String camelot, {double energia = 0.5}) {
  final p = 60 / bpm;
  final rej = [TramoRejilla(0.5, p, (199 / p).floor())];
  final pulsos = pulsosDeRejilla(rej);
  final frases = [for (var k = 0; k < pulsos.length; k += 32) pulsos[k]];
  return AnalisisRitmo(
    bpm: bpm, primerTiempo: 0.5, version: 3, confianza: 0.9, unoConf: 0.9, rejilla: rej, frases: frases,
    salidaInicio: frases[frases.length - 3], inicioMusica: 0.5, finMusica: 199, duracionAnalizada: 200,
    camelot: camelot, tonoConf: 0.9, energia: energia,
  );
}

/// Una colección de mentira: solo el estado (donde viven los cambios guardados).
class _ColeccionFalsa extends ChangeNotifier implements Coleccion {
  final estados = <String, Object?>{};
  @override
  Future<void> guardarEstado(String clave, Object? valor) async => estados[clave] = valor;
  @override
  Future<dynamic> estado(String clave) async => estados[clave];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _vuelta() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('semáforo y «¿Qué sigue?»', () {
    test('verde, amarillo, rojo y gris', () {
      expect(semaforo(_an(124, '8A'), _an(125, '9A')).$1, ColorSemaforo.verde);
      expect(semaforo(_an(124, '8A'), _an(130, '8A')).$1, ColorSemaforo.amarillo); // 4,8 % de tempo
      expect(semaforo(_an(124, '8A'), _an(124, '3B')).$1, ColorSemaforo.rojo); // tonos que chocan
      expect(semaforo(_an(124, '8A'), _an(150, '8A')).$1, ColorSemaforo.rojo); // 21 % de tempo
      expect(semaforo(_an(124, '8A'), null).$1, ColorSemaforo.gris);
      expect(semaforo(_an(124, '8A'), _an(125, '9A')).$2, contains('8A → 9A'));
      expect(semaforo(_an(120, '8A', energia: 0.3), _an(121, '8A', energia: 0.7)).$2, contains('más energía'));
    });

    test('ordena de lo que mejor encaja a lo que choca; lo sonado y el mismo artista bajan', () {
      final actual = _p('a', artista: 'x');
      final buena = _p('b'), sonada = _p('c'), choca = _p('d'), sin = _p('e'), mismo = _p('f', artista: 'x');
      final ans = {
        'a': _an(124, '8A'), 'b': _an(124, '9A'), 'c': _an(124, '8A'), 'd': _an(124, '3B'), 'f': _an(124, '8A'),
      };
      AnalisisRitmo? de(Json p) => ans[p['video_id']];
      final r = queSigue(actual, de(actual), [choca, sin, sonada, mismo, buena, actual], de, sonadas: [sonada]);
      expect(r.map((x) => x.pista['video_id']), ['b', 'f', 'c', 'd', 'e']);
      expect(r[1].texto, contains('mismo artista'));
      expect(r[2].yaSono, isTrue);
      expect(r[2].texto, startsWith('Ya sonó en esta sesión'));
      expect(r.last.color, ColorSemaforo.gris);
      expect(queSigue(actual, de(actual), [buena, choca], de, n: 1).length, 1);
    });

    test('la rueda: 24 casillas con el color visto desde la que suena', () {
      final r = rueda('8A');
      expect(r.length, 24);
      final color = {for (final c in r) c.$1: c.$3};
      expect(color['8A'], ColorSemaforo.verde);
      expect(color['8B'], ColorSemaforo.verde);
      expect(color['9A'], ColorSemaforo.verde);
      expect(color['7A'], ColorSemaforo.verde);
      expect(color['3B'], ColorSemaforo.rojo);
      expect(rueda('').every((c) => c.$3 == ColorSemaforo.gris), isTrue);
    });

    test('tocar la rueda da el código de esa casilla', () {
      const t = 240.0;
      expect(RuedaCamelotDj.codigoEn(const Offset(120, 5), t), '12B'); // arriba, fuera
      expect(RuedaCamelotDj.codigoEn(const Offset(120, 50), t), '12A'); // arriba, dentro
      expect(RuedaCamelotDj.codigoEn(const Offset(235, 120), t), '3B'); // derecha
      expect(RuedaCamelotDj.codigoEn(const Offset(120, 120), t), isNull); // el centro
    });

    test('título base y «ya sonó»: otra subida de la misma canción cuenta', () {
      expect(tituloBase({'titulo': 'Canción Bonita (Official Video) [HD]'}), 'cancion bonita');
      expect(tituloBase({'titulo': 'Shadow (Remix)'}), 'shadow remix');
      final a = {'clave': 'yt:1', 'titulo': 'Luz (Audio)', 'artista': 'Ana'};
      final b = {'clave': 'yt:2', 'titulo': 'Luz (Video Oficial)', 'artista': 'Ana'};
      final c = {'clave': 'yt:3', 'titulo': 'Luz', 'artista': 'Otro'};
      expect(yaSono(b, [a]), isTrue);
      expect(yaSono(c, [a]), isFalse);
    });
  });

  group('energía del set', () {
    test('cae, se queda plana y pierde fuerza', () {
      final p = problemasEnergia([0.8, 0.5, 0.52, 0.5, 0.51, 0.3], ['a', 'b', 'c', 'd', 'e', 'f']);
      expect(p.map((x) => x.tipo), containsAll(['cae', 'plana', 'baja']));
      expect(p.first.texto, 'La energía cae de golpe de «a» a «b»');
      expect(problemasEnergia([0.3, 0.4, 0.5, 0.6]), isEmpty);
      expect(problemasEnergia([0.5, null, 0.2]).single.tipo, 'cae'); // salta los huecos
    });

    test('sugiere una más fuerte que no choca (de la propia lista y luego de fuera)', () {
      final pistas = [for (final id in ['a', 'b', 'c', 'd']) _p(id)];
      final extra = _p('x');
      final ans = {
        'a': _an(124, '8A', energia: 0.8), 'b': _an(124, '8A', energia: 0.4), 'c': _an(124, '8A', energia: 0.45),
        'd': _an(124, '9A', energia: 0.9), 'x': _an(124, '3B', energia: 0.95),
      };
      AnalisisRitmo? de(Json p) => ans[p['video_id']];
      final s = sugerirSubidas(pistas, de, extras: [extra]);
      expect(s.length, 1);
      expect(s.first.pista['video_id'], 'd'); // la de fuera choca de tono
      expect(s.first.despuesDe, 0);
      expect(s.first.deExtras, isFalse);
      expect(s.first.texto, startsWith('Pon «Canción d» después de «Canción a»'));
      expect(moverDetras(pistas, pistas[3], 0).map((x) => x['video_id']), ['a', 'd', 'b', 'c']);
      expect(moverDetras(pistas, extra, 1).map((x) => x['video_id']), ['a', 'b', 'x', 'c', 'd']);
    });
  });

  group('rotación', () {
    test('avisa de lo que ya sonó y del mismo artista seguido', () {
      final l = [_p('a', artista: 'x'), _p('b', artista: 'x'), _p('c', artista: 'y')];
      final av = avisosRotacion(l, sonadas: [_p('c')]);
      expect(av.map((x) => x.$1), [1, 2]);
      expect(av.last.$2, contains('ya sonó'));
    });

    test('separa al mismo artista sin quitar nada', () {
      final l = [_p('1', artista: 'x'), _p('2', artista: 'x'), _p('3', artista: 'x'), _p('4', artista: 'y'),
        _p('5', artista: 'z')];
      final r = espaciarArtistas(l);
      expect(r.length, 5);
      expect(r.map((x) => x['video_id']), ['1', '4', '5', '2', '3']);
    });
  });

  group('ordenar como DJ', () {
    test('el resumen cuenta cambios que encajan, chocan y artistas seguidos', () {
      final a = _p('a', artista: 'x'), b = _p('b', artista: 'x'), c = _p('c');
      final ans = {'a': _an(124, '8A'), 'b': _an(124, '3B'), 'c': _an(124, '9A')};
      AnalisisRitmo? de(Json p) => ans[p['video_id']];
      final r = resumenOrden([a, b, c], [a, c, b], de);
      expect(r.verdesAntes, 0);
      expect(r.verdes, 1);
      expect(r.artistasAntes, 1);
      expect(r.artistas, 0);
      expect(r.texto, startsWith('1 de 2 cambios encajan (antes 0)'));
    });

    test('con artistas, dos seguidas del mismo cuestan más (como la PC)', () {
      final pasos = [
        PasoMezcla(pista: _p('a', artista: 'x')),
        PasoMezcla(pista: _p('b', artista: 'x')),
        PasoMezcla(pista: _p('c', artista: 'y')),
      ];
      final ritmo = {'yt:a': _an(124, '8A'), 'yt:b': _an(124, '8A'), 'yt:c': _an(124, '8A')};
      final o = ordenarComoDj(pasos, ritmo, separarArtistas: true).map((p) => p.pista['video_id']).toList();
      expect(o.indexOf('c'), 1); // la del otro artista queda en medio
      expect(o.length, 3);
    });

    test('el ancla hace pagar a la primera su unión con la que suena', () {
      final ans = [_an(124, '3B'), _an(124, '8A')];
      expect(ordenOptimo(ans, ancla: _an(124, '8A'), arco: false).first, 1);
    });
  });

  group('plantillas', () {
    test('sin eco en el teléfono; el paso del Mezclador se queda en 16 s', () {
      expect(plantillasDj.map((p) => p.clave), ['subida', 'corte', 'filtro', 'fundido']);
      final pl = plantillaDj('filtro')!;
      final paso = pasoDePlantilla(pl, PasoMezcla(pista: _p('a')), ritmo: _an(120, '8A'));
      expect(segundosDePlantilla(pl, _an(120, '8A')), 32);
      expect(paso.tipo, TipoTransicion.filtro);
      expect(paso.fundido, fundidoMax);
      final sube = pasoDePlantilla(plantillaDj('subida')!, PasoMezcla(pista: _p('a')), ritmo: _an(120, '8A'));
      expect(sube.tipo, TipoTransicion.graves);
      expect(sube.fundido, 16); // 8 compases a 120 BPM
      expect(sube.igualarTempo, isTrue);
      expect(plantillaDj('eco'), isNull);
    });

    test('el plan respeta los compases de la plantilla', () {
      final p = planificarTransicion(
          sale: _an(124, '8A'), entra: _an(124, '9A'), duracionSale: 200, compasesPlantilla: 4);
      expect(p.compases, 4);
      final corte = planificarTransicion(
          sale: _an(124, '8A'), entra: _an(124, '9A'), duracionSale: 200, tipo: TipoTransicion.corte);
      expect(corte.tipo, TipoTransicion.corte);
    });
  });

  group('energía en el plan del cambio', () {
    test('si la siguiente es mucho más tranquila, la que suena se cierra con filtro en 8 compases', () {
      final p = planificarTransicion(
          sale: _an(124, '8A', energia: 0.9), entra: _an(124, '8A', energia: 0.4), duracionSale: 200);
      expect(p.tipo, TipoTransicion.filtro);
      expect(p.compases, compasesMezcla);
      expect(p.motivo, contains('más tranquila'));
    });

    test('un salto grande hacia arriba no deja mezclar 16 compases', () {
      final p = planificarTransicion(
          sale: _an(124, '8A', energia: 0.3), entra: _an(124, '8A', energia: 0.8), duracionSale: 200);
      expect(p.tipo, TipoTransicion.graves);
      expect(p.compases, compasesMezcla);
      final igual = planificarTransicion(sale: _an(124, '8A'), entra: _an(124, '8A'), duracionSale: 200);
      expect(igual.compases, compasesLargos);
    });
  });

  group('cambios guardados', () {
    test('firma y parecido: tempo, salto, tono y energía', () {
      final f = firmaPareja(_an(124, '8A'), _an(126, '9A'))!;
      expect(f.bpm, 124);
      expect(f.rel, 'adyacente');
      expect(distanciaFirma(f, firmaPareja(_an(125, '3A'), _an(127, '4A'))), lessThan(0.5));
      expect(distanciaFirma(f, firmaPareja(_an(90, '8A'), _an(90, '3B'))), greaterThan(CambiosGrabados.parecidoMax));
      expect(firmaPareja(_an(124, '8A'), null), isNull);
    });

    test('guardar, reemplazar el casi igual, buscar y borrar', () async {
      final c = _ColeccionFalsa();
      final paso = PasoMezcla(pista: _p('a'), tipo: TipoTransicion.filtro, fundido: 12, entraAntes: 14);
      await CambiosGrabados.guardar(c, _an(124, '8A'), _an(126, '9A'), paso, nombre: '«a» → «b»', eqEntra: [-3, 0, 2]);
      await CambiosGrabados.guardar(c, _an(124, '8A'), _an(126, '9A'),
          paso.copiaCon(tipo: TipoTransicion.corte), nombre: 'otra vez');
      await CambiosGrabados.guardar(c, _an(90, '1A'), _an(90, '1A'), paso, nombre: 'lenta');
      var l = await CambiosGrabados.leer(c);
      expect(l.map((g) => g.nombre), ['lenta', 'otra vez']); // el casi igual se reemplazó
      final g = CambiosGrabados.buscar(l, _an(125, '3A'), _an(127, '4A'))!;
      expect(g.nombre, 'otra vez');
      expect(g.tipo, TipoTransicion.corte);
      expect(CambiosGrabados.buscar(l, _an(170, '8A'), _an(120, '3B')), isNull);
      await CambiosGrabados.borrar(c, 0);
      l = await CambiosGrabados.leer(c);
      expect(l.single.nombre, 'otra vez');
      expect(() => CambiosGrabados.guardar(c, null, _an(120, '8A'), paso), throwsFormatException);
    });

    test('se lee lo que guarda la PC (mismas claves de firma)', () {
      // tal cual lo escribe set_dj.guardar_grabada en la PC
      final g = CambioGrabado.deJson({
        'firma': {'bpm': 124.0, 'dt': 0.016, 'rel': 'adyacente', 'de': 0.2},
        'paso': {'entra': 32, 'dur': 30, 'graves': true, 'tipo': 'graves', 'curva': 'suave', 'tempo': true,
          'compases': 16, 'plantilla': 'filtro'},
        'nombre': 'x', 'fecha': 1764979200.0, 'eq': [1.5, 2.0],
      })!;
      expect(g.segundos, fundidoMax);
      expect(g.compases, 16);
      expect(g.eq, [2, 2, 0]);
      expect(g.fecha.year, 2025);
      expect(g.descripcion, contains('16 compases'));
      expect(g.descripcion, contains('sube la energía'));
      // y lo que guarda el teléfono tiene las claves que lee la PC (firma y paso)
      final j = g.aJson();
      expect((j['paso'] as Map)['tipo'], 'graves');
      expect((j['firma'] as Map)['rel'], 'adyacente');
      expect(CambioGrabado.deJson({'firma': j['firma']}), isNull); // sin paso no vale, igual que en la PC
    });
  });

  group('DJ en vivo: reintento', () {
    test('lo que falló se vuelve a intentar a los 2 minutos', () async {
      var ahora = DateTime(2026, 12, 5, 20);
      final pedidos = <String>[];
      final dj = DjEnVivo(
        leer: (_) => null,
        analizar: (c, o, d) async {
          pedidos.add(c);
          return null;
        },
        origen: (p) async => 'archivo',
        reloj: () => ahora,
      );
      dj.encender(true);
      dj.alCambiarCola(_p('a'), [_p('b')]);
      await _vuelta();
      expect(pedidos, ['yt:a', 'yt:b']);
      dj.alCambiarCola(_p('a'), [_p('b')]);
      await _vuelta();
      expect(pedidos.length, 2); // al momento, no insiste
      expect(dj.estado, EstadoDjVivo.sinAnalisis);
      ahora = ahora.add(DjEnVivo.reintento);
      expect(dj.estado, EstadoDjVivo.escuchando);
      dj.alCambiarCola(_p('a'), [_p('b')]);
      await _vuelta();
      expect(pedidos, ['yt:a', 'yt:b', 'yt:a', 'yt:b']);
      dj.encender(false);
    });

    test('el aviso dice cuál entra', () {
      final dj = DjEnVivo(leer: (c) => _an(124, '8A'), analizar: (c, o, d) async => null, origen: (p) async => null);
      dj.encender(true);
      final sig = _p('b', titulo: 'Luz');
      dj.alCambiarCola(_p('a'), [sig]);
      expect(DjEnVivo.aviso.value, '«Luz» está lista para mezclarse.');
      dj.encender(false);
    });
  });

  group('la cola', () {
    test('mover detrás de una canción (manual o del contexto)', () {
      final a = _p('a'), b = _p('b'), c = _p('c'), d = _p('d'), e = _p('e');
      final proximas = [b], secuencia = [a, c, d, e], original = [a, c, d, e];
      cola.moverDetrasDe(proximas, secuencia, original, 0, e, c, actual: a);
      expect(secuencia.map((x) => x['video_id']), ['a', 'c', 'e', 'd']);
      cola.moverDetrasDe(proximas, secuencia, original, 0, d, b, actual: a);
      expect(proximas.map((x) => x['video_id']), ['b', 'd']);
      expect(secuencia.map((x) => x['video_id']), ['a', 'c', 'e']);
      cola.moverDetrasDe(proximas, secuencia, original, 0, e, a, actual: a); // detrás de la que suena
      expect(proximas.first['video_id'], 'e');
    });
  });

  group('las hojas', () {
    Widget app(Widget hijo) => MaterialApp(
          theme: temaCaudal().copyWith(splashFactory: NoSplash.splashFactory),
          home: Scaffold(body: hijo),
        );

    for (final ancho in [360.0, 412.0]) {
      testWidgets('«¿Qué sigue?» a $ancho dp: semáforo, rueda que filtra y elegir', (t) async {
        t.view.physicalSize = Size(ancho * 3, 800 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final actual = _p('a', titulo: 'La que suena');
        final ans = {'a': _an(124, '8A'), 'b': _an(124, '9A'), 'c': _an(124, '3B')};
        AnalisisRitmo? de(Json p) => ans[p['video_id']];
        Json? elegida;
        await t.pumpWidget(app(QueSigueContenido(
          actual: actual,
          analisisActual: de(actual),
          sugerencias: queSigue(actual, de(actual), [_p('c'), _p('b'), _p('e')], de),
          alElegir: (p) => elegida = p,
        )));
        expect(t.takeException(), isNull);
        expect(find.text('1 de 3 encajan bien'), findsOneWidget);
        expect(find.byKey(const ValueKey('rueda-camelot')), findsOneWidget);
        // tocar el 3B (a la derecha de la rueda) deja solo la que está en ese tono
        final rueda = t.getTopLeft(find.byKey(const ValueKey('rueda-camelot')));
        await t.tapAt(rueda + const Offset(234, 120));
        await t.pump();
        expect(find.text('Canción b'), findsNothing);
        expect(find.text('Canción c'), findsOneWidget);
        await t.tap(find.textContaining('ver todas'));
        await t.pump();
        await t.tap(find.text('Canción b'));
        expect(elegida?['video_id'], 'b');
        expect(t.takeException(), isNull);
      });

      testWidgets('energía a $ancho dp: curva, problema y «Hacerlo»', (t) async {
        t.view.physicalSize = Size(ancho * 3, 800 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final pistas = [for (final id in ['a', 'b', 'c', 'd']) _p(id)];
        final ans = {
          'a': _an(124, '8A', energia: 0.8), 'b': _an(124, '8A', energia: 0.4), 'c': _an(124, '8A', energia: 0.45),
          'd': _an(124, '9A', energia: 0.9),
        };
        List<Json>? aplicada;
        await t.pumpWidget(app(EnergiaContenido(
          pistas: pistas,
          analisisDe: (p) => ans[p['video_id']],
          alAplicar: (sug, l) => aplicada = moverDetras(l, sug.pista, sug.despuesDe),
        )));
        expect(t.takeException(), isNull);
        expect(find.textContaining('cae de golpe'), findsOneWidget);
        await t.tap(find.text('Hacerlo'));
        await t.pump();
        expect(aplicada!.map((x) => x['video_id']), ['a', 'd', 'b', 'c']);
        expect(find.text('Hacerlo'), findsNothing); // ya no cae de golpe
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('sin energía medida lo explica', (t) async {
      await t.pumpWidget(app(EnergiaContenido(pistas: [_p('a'), _p('b')], analisisDe: (_) => null)));
      expect(find.textContaining('Aún no se sabe la energía'), findsOneWidget);
    });

    testWidgets('plantillas: sin eco y con «que lo elija el DJ»', (t) async {
      String? elegida;
      await t.pumpWidget(app(ListaPlantillas(actual: 'corte', alElegir: (c) => elegida = c)));
      expect(find.text('Corte seco'), findsOneWidget);
      expect(find.text('Eco largo'), findsNothing);
      await t.tap(find.byKey(const ValueKey('plantilla-subida')));
      expect(elegida, 'subida');
      await t.tap(find.byKey(const ValueKey('plantilla-ninguna')));
      expect(elegida, '');
    });

    testWidgets('cambios guardados: se ven y se borran', (t) async {
      final c = _ColeccionFalsa();
      await CambiosGrabados.guardar(c, _an(124, '8A'), _an(126, '9A'), PasoMezcla(pista: _p('a')), nombre: '«a» → «b»');
      var avisos = <String>[];
      var cambios = 0;
      await t.pumpWidget(app(CambiosGuardadosContenido(
          coleccion: c, alCambiar: () => cambios++, avisar: (m) => avisos = [...avisos, m])));
      await t.pump();
      expect(find.text('«a» → «b»'), findsOneWidget);
      await t.tap(find.byTooltip('Borrar este cambio'));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('sin-cambios')), findsOneWidget);
      expect(cambios, 1);
      expect(avisos, ['Cambio borrado']);
    });
  });
}
