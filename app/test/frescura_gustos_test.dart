// Las listas «para ti» se rehacen cuando cambia tu gusto (escuchas, me gusta, saltos) en vez de quedarse
// iguales todo el día; lo que suena no cambia bajo los pies y ante un fallo queda lo de antes.

import 'dart:io';

import 'package:caudal/nucleo/canciones_para_ti.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/frescura_gustos.dart';
import 'package:caudal/nucleo/listas_inteligentes.dart';
import 'package:caudal/nucleo/mixes.dart';
import 'package:caudal/nucleo/recomendador.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> p(String vid, String artista) => {
      'tipo': 'pista', 'clave': 'yt:$vid', 'video_id': vid, 'titulo': 'T$vid',
      'artista': artista, 'artistas': [{'nombre': artista, 'id': 'id_$artista'}], 'duracion': 200,
      'miniatura': 'm$vid',
    };

/// Video id de 11 caracteres, como los reales.
String v(String base) => base.padRight(11, 'z').substring(0, 11);

/// Las pruebas que escriben en una base real: con la PC cargada tardan más de los 30 s por defecto.
const largo = Timeout(Duration(minutes: 4));

void main() {
  final momento = DateTime(2026, 12, 9, 18);
  const base = HuellaGustos(escuchas: 100, ultimaEscucha: 100, meGusta: 10, ultimoMeGusta: 5000, saltos: 4);

  bool rehacer({String? dia = '2026-12-09', HuellaGustos? huella = base, Duration hace = const Duration(hours: 1),
          required HuellaGustos ahora}) =>
      FrescuraGustos.hayQueRehacer(
          dia: dia, huella: huella, cuando: momento.subtract(hace).millisecondsSinceEpoch,
          hoy: '2026-12-09', ahora: ahora, momento: momento);

  HuellaGustos con({int escuchas = 0, int meGusta = 0, double ultimoMeGusta = 5000, int saltos = 0}) => HuellaGustos(
      escuchas: base.escuchas + escuchas, ultimaEscucha: base.ultimaEscucha + escuchas,
      meGusta: base.meGusta + meGusta, ultimoMeGusta: ultimoMeGusta, saltos: base.saltos + saltos);

  group('cuándo se rehace', () {
    test('sin cambios, el mismo día: se queda', () => expect(rehacer(ahora: base), isFalse));
    test('otro día o algo armado sin huella (versión anterior): se rehace', () {
      expect(rehacer(dia: '2026-12-08', ahora: base), isTrue);
      expect(rehacer(huella: null, ahora: base), isTrue);
    });
    test('escuchas nuevas: con 8 sí, con 3 solo si ya pasaron unas horas', () {
      expect(rehacer(ahora: con(escuchas: 8)), isTrue);
      expect(rehacer(ahora: con(escuchas: 3)), isFalse);
      expect(rehacer(ahora: con(escuchas: 3), hace: const Duration(hours: 4)), isTrue);
    });
    test('un me gusta nuevo (o quitado) rehace', () {
      expect(rehacer(ahora: con(meGusta: 1, ultimoMeGusta: 6000)), isTrue);
      expect(rehacer(ahora: con(meGusta: -1)), isTrue);
    });
    test('los saltos restan: 3 saltos nuevos rehacen', () {
      expect(rehacer(ahora: con(saltos: 3)), isTrue);
      expect(rehacer(ahora: con(saltos: 1)), isFalse);
    });
    test('historial borrado: se rehace', () => expect(rehacer(ahora: con(escuchas: -20)), isTrue));
    test('recién armado (menos de 5 min) no se rehace aunque cambie algo', () {
      expect(rehacer(ahora: con(escuchas: 20, meGusta: 2), hace: const Duration(minutes: 2)), isFalse);
      expect(rehacer(dia: '2026-12-08', ahora: base, hace: const Duration(minutes: 2)), isTrue);
    });
    test('lo guardado de forma rara cuenta como «rehacer»', () {
      expect(FrescuraGustos.hayQueRehacerGuardado(null, base, momento, '2026-12-09'), isTrue);
      expect(FrescuraGustos.hayQueRehacerGuardado('x', base, momento, '2026-12-09'), isTrue);
      expect(
          FrescuraGustos.hayQueRehacerGuardado({
            'dia': '2026-12-09', 'huella': base.aJson(),
            'cuando': momento.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
          }, base, momento, '2026-12-09'),
          isFalse);
    });
    test('huella: ida y vuelta, saltos sumados y variante que cambia', () {
      expect(HuellaGustos.deJson(base.aJson())!.aJson(), base.aJson());
      expect(HuellaGustos.deJson('nada'), isNull);
      expect(HuellaGustos.totalSaltos({'canciones': {'a': 2, 'b': 1}, 'hoy': {'ids': ['a', 'c']}}), 5);
      expect(HuellaGustos.totalSaltos(null), 0);
      expect(con(escuchas: 1).variante, isNot(base.variante));
    });
    test('enUso: lo que suena se reconoce y un fallo no rompe nada', () {
      FrescuraGustos.enUso = () => {'mix_diario_2'};
      expect(FrescuraGustos.sonando(['mix_diario_1', 'mix_diario_2']), isTrue);
      expect(FrescuraGustos.sonando(['descubre_para_ti']), isFalse);
      FrescuraGustos.enUso = () => throw StateError('x');
      expect(FrescuraGustos.sonando(['mix_diario_1']), isFalse);
      FrescuraGustos.enUso = () => const {};
    });
  });

  group('mixes con tu gusto', () {
    final hoy = DateTime(2026, 12, 9, 12);
    List<Escucha> historial() => [
          for (var d = 0; d < 10; d++) ...[
            Escucha(p(v('a1'), 'A'), DateTime(2026, 12, 9 - d, 10)),
            Escucha(p(v('a2'), 'A'), DateTime(2026, 12, 9 - d, 10, 4)),
            Escucha(p(v('b1'), 'B'), DateTime(2026, 12, 9 - d, 10, 8)),
            Escucha(p(v('c1'), 'C'), DateTime(2026, 12, 9 - d, 20)),
          ],
        ];
    List<String> pistasDe(List<GrupoMix> g) => [for (final x in g) for (final q in x.pistas) '${q['video_id']}'];

    test('la canción saltada dos veces (o hoy) sale del mix; el me gusta entra', () {
      final g = Gusto.desde(historial(), {
        'canciones': {v('a2'): 2},
        'hoy': {'dia': claveDia(hoy), 'ids': [v('b1')]},
      }, ahora: hoy);
      final gustada = p(v('nuevo1'), 'A');
      final grupos = Mixes.agrupar(historial(), ahora: hoy, gusto: g, megusta: [gustada]);
      final ids = pistasDe(grupos);
      expect(ids, isNot(contains(v('a2'))));
      expect(ids, isNot(contains(v('b1'))));
      expect(ids, contains(v('nuevo1')));
      expect(ids, contains(v('a1')));
    });

    test('un artista que saltas mucho baja de peso', () {
      final sin = Mixes.agrupar(historial(), ahora: hoy);
      final g = Gusto.desde(historial(), {'artistas': {'id:id_C': 6}}, ahora: hoy);
      final con = Mixes.agrupar(historial(), ahora: hoy, gusto: g);
      double pesoDe(List<GrupoMix> l) => l.firstWhere((x) => x.artistas.contains('id:id_C')).peso;
      expect(pesoDe(con), lessThan(pesoDe(sin)));
    });

    test('la radio: fuera lo que saltas, lo que acaba de sonar al final', () {
      final g = Gusto.desde(historial(), {'canciones': {v('r2'): 2}}, ahora: hoy);
      final radio = [p(v('a1'), 'A'), p(v('r1'), 'R'), p(v('r2'), 'R'), p(v('r3'), 'S')];
      expect(Mixes.filtrarRadio(radio, g).map((x) => x['video_id']), [v('r1'), v('r3'), v('a1')]);
      expect(Mixes.filtrarRadio(radio, null), radio);
    });

    test('con otra variante (cambió tu gusto) el mix sale en otro orden; con la misma, igual', () async {
      Future<List<String>> orden(int variante) async => [
            for (final q in (await Mixes.construir(historial(), ahora: hoy, variante: variante,
                    radio: (s) async => [for (var i = 0; i < 20; i++) p(v('r${s.substring(0, 3)}x$i'), 'R$i')]))
                .first['pistas'] as List)
              '${(q as Map)['video_id']}'
          ];
      expect(await orden(5), await orden(5));
      final distintos = <String>{for (final x in [1, 2, 3, 4]) (await orden(x)).join(',')};
      expect(distintos.length, greaterThan(1));
    });
  });

  group('Descubre para ti', () {
    final hoy = DateTime(2026, 12, 9, 12);
    test('lo saltado hoy no sale y lo que ya estaba en el anterior baja', () {
      final g = Gusto.desde([], {'hoy': {'dia': claveDia(hoy), 'ids': [v('n2')]}}, ahora: hoy);
      final cand = Recomendador.combinar([
        [p(v('n1'), 'N1'), p(v('n2'), 'N2'), p(v('n3'), 'N3'), p(v('n4'), 'N4')],
      ]);
      final sin = Recomendador.puntuarDescubre(cand, g).map((x) => x['video_id']).toList();
      expect(sin, isNot(contains(v('n2'))));
      expect(sin.first, v('n1'));
      final con = Recomendador.puntuarDescubre(cand, g, anteriores: {v('n1')}).map((x) => x['video_id']).toList();
      expect(con.first, isNot(v('n1')));
      expect(con, contains(v('n1')), reason: 'sigue, solo más abajo');
    });

    test('las semillas varían con tu gusto y meten tus últimos me gusta', () {
      final h = [
        for (var i = 0; i < 12; i++)
          for (var k = 0; k <= 12 - i; k++) Escucha(p(v('s$i'), 'Art$i'), hoy.subtract(Duration(hours: k + i))),
      ];
      final top3 = Recomendador.semillas(h, n: 3, ahora: hoy);
      final gustan = [p(v('like1'), 'L1'), p(v('like2'), 'L2'), p(v('like3'), 'L3')];
      final a = Recomendador.semillasVariadas(h, megusta: gustan, variante: 1, ahora: hoy);
      expect(a.length, 6);
      expect(a.take(3), top3, reason: 'las 3 más tuyas siempre');
      expect(a, containsAll([v('like1'), v('like2')]));
      expect(a, isNot(contains(v('like3'))));
      final otras = <String>{for (var x = 0; x < 6; x++) Recomendador.semillasVariadas(h, variante: x, ahora: hoy).join(',')};
      expect(otras.length, greaterThan(1));
      expect(Recomendador.semillasVariadas(const [], ahora: hoy), isEmpty);
    });
  });

  group('Canciones para ti', () {
    final hoy = DateTime(2026, 12, 9, 12);
    final favoritas = [for (var i = 0; i < 20; i++) p(v('f$i'), 'F${i % 7}')];
    final nuevas = [for (var i = 0; i < 12; i++) p(v('n$i'), 'N${i % 5}')];

    test('mezcla tus favoritas de ahora con nuevas, sin repetir y sin dos seguidas del mismo artista', () {
      final l = CancionesParaTi.armar(favoritas: favoritas, nuevas: nuevas, variante: 3);
      expect(l.length, CancionesParaTi.largo);
      final ids = l.map((x) => x['video_id']).toList();
      expect(ids.toSet().length, ids.length);
      final nuevasDentro = ids.where((x) => '$x'.startsWith('n')).length;
      expect(nuevasDentro, inInclusiveRange(6, 10), reason: 'unas 2 de cada 5 son nuevas');
      for (var i = 1; i < l.length; i++) {
        expect(l[i]['artista'], isNot(l[i - 1]['artista']));
      }
    });

    test('lo saltado no sale y lo que acaba de sonar va al final de tus favoritas', () {
      final hist = [Escucha(p(v('f0'), 'F0'), hoy.subtract(const Duration(minutes: 5)))];
      final g = Gusto.desde(hist, {
        'canciones': {v('f1'): 2},
        'hoy': {'dia': claveDia(hoy), 'ids': [v('n0')]},
      }, ahora: hoy);
      final l = CancionesParaTi.armar(favoritas: favoritas, nuevas: nuevas, gusto: g, largo: 40);
      final ids = l.map((x) => x['video_id']).toList();
      expect(ids, isNot(contains(v('f1'))));
      expect(ids, isNot(contains(v('n0'))));
      final mias = ids.where((x) => '$x'.startsWith('f')).toList();
      expect(mias.indexOf(v('f0')), greaterThanOrEqualTo(10), reason: 'la que acaba de sonar no va arriba');
    });

    test('cambia cuando cambia tu gusto (variante) y es estable con la misma', () {
      String de(int x) => CancionesParaTi.armar(favoritas: favoritas, nuevas: nuevas, variante: x)
          .map((q) => q['video_id']).join(',');
      expect(de(7), de(7));
      expect({for (final x in [1, 2, 3, 4]) de(x)}.length, greaterThan(1));
    });

    test('sin nuevas quedan tus favoritas; con poco no se enseña', () {
      expect(CancionesParaTi.armar(favoritas: favoritas, nuevas: const []).length, CancionesParaTi.largo);
      expect(CancionesParaTi.seccion(favoritas.take(3).toList()), isNull);
      final s = CancionesParaTi.seccion(favoritas)!;
      expect(s['titulo'], 'Canciones para ti');
      expect(s['estilo'], 'filas');
      expect(CancionesParaTi.iguales(favoritas, List.of(favoritas)), isTrue);
      expect(CancionesParaTi.iguales(favoritas, favoritas.reversed.toList()), isFalse);
    });
  });

  test('listas inteligentes al azar: el mismo día, el mismo orden; cada lista con el suyo', () {
    final pares = [for (var i = 0; i < 30; i++) (<String, dynamic>{'clave': '$i'}, <String, dynamic>{'clave': '$i'})];
    String orden(String id) => ordenarPares(pares, campo: 'azar', semilla: id).map((x) => x.$1['clave']).join(',');
    expect(orden('lista1'), orden('lista1'));
    expect(orden('lista1'), isNot(orden('lista2')));
  });

  group('con la colección', () {
    late Directory tmp;
    late Coleccion col;
    var pedidas = 0;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('frescura');
      col = await Coleccion.abrirEn('${tmp.path}/c.db');
      Historial.olvidar();
      FrescuraGustos.enUso = () => const {};
      pedidas = 0;
    });

    tearDown(() async {
      FrescuraGustos.enUso = () => const {};
      Historial.olvidar();
      try {
        await col.db.close();
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<List<Json>> radio(String s) async {
      pedidas++;
      return [for (var i = 0; i < 15; i++) p(v('r${s.substring(0, 3)}x$i'), 'R$i')];
    }

    Future<void> escuchar(int n, [int desde = 0]) async {
      for (var i = desde; i < desde + n; i++) {
        await col.registrarEscucha(p(v('e${i % 6}'), 'Art${i % 3}'), null);
      }
    }

    test('los mixes se rehacen tras escuchar, no a cada rato, y no mientras suena uno', () async {
      await escuchar(12);
      final t0 = DateTime.now();
      final m1 = await Mixes.delDia(col, radio: radio, ahora: t0);
      expect(m1, isNotEmpty);
      final tras1 = pedidas;
      // sin cambios: lo guardado, sin pedir radio
      final m2 = await Mixes.delDia(col, radio: radio, ahora: t0.add(const Duration(minutes: 30)));
      expect(pedidas, tras1);
      expect(m2.map((m) => m['id']), m1.map((m) => m['id']));
      // 10 escuchas nuevas y pasado el respiro: se rehacen
      await escuchar(10, 12);
      Historial.olvidar();
      // mientras suena uno de ellos, no se tocan
      FrescuraGustos.enUso = () => {'${m1.first['id']}'};
      await Mixes.delDia(col, radio: radio, ahora: t0.add(const Duration(minutes: 40)));
      expect(pedidas, tras1);
      FrescuraGustos.enUso = () => const {};
      await Mixes.delDia(col, radio: radio, ahora: t0.add(const Duration(minutes: 40)));
      expect(pedidas, greaterThan(tras1));
      final guardado = await col.estado('mixes_del_dia') as Map;
      expect(HuellaGustos.deJson(guardado['huella'])!.escuchas, 22);
      // un me gusta también los rehace
      final tras2 = pedidas;
      await col.alternarMeGusta(p(v('e1'), 'Art1'));
      await Mixes.delDia(col, radio: radio, ahora: t0.add(const Duration(minutes: 50)));
      expect(pedidas, greaterThan(tras2));
    }, timeout: largo);

    test('si rehacer falla, quedan los de antes', () async {
      await escuchar(12);
      final t0 = DateTime.now();
      final m1 = await Mixes.delDia(col, radio: radio, ahora: t0);
      await col.alternarMeGusta(p(v('e2'), 'Art2'));
      // la radio falla: el armado sin radio no pisa el que la tenía
      final m2 = await Mixes.delDia(col, radio: (_) async => throw Exception('sin red'),
          ahora: t0.add(const Duration(minutes: 20)));
      expect(m2.map((m) => m['pistas']), m1.map((m) => m['pistas']));
      expect(await Mixes.guardados(col), isNotEmpty);
    }, timeout: largo);

    test('Canciones para ti sale de la colección sin red', () async {
      await escuchar(30);
      final l = await CancionesParaTi.deColeccion(col);
      expect(l.map((x) => x['video_id']).toSet(), {for (var i = 0; i < 6; i++) v('e$i')});
    }, timeout: largo);
  });
}
