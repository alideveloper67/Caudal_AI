import 'package:caudal/nucleo/busqueda_animo.dart';
import 'package:caudal/nucleo/lista_tu_dia.dart';
import 'package:caudal/nucleo/mixes.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> pista(String id, String artista, {String titulo = ''}) =>
    {'video_id': id, 'clave': 'yt:$id', 'titulo': titulo.isEmpty ? 'Canción $id' : titulo, 'artista': artista};

void main() {
  group('franjas', () {
    test('cada hora cae en su franja', () {
      Franja f(int h, [int m = 0]) => franjaDe(DateTime(2026, 12, 10, h, m));
      expect(f(0), Franja.madrugada);
      expect(f(5, 59), Franja.madrugada);
      expect(f(6), Franja.manana);
      expect(f(11, 59), Franja.manana);
      expect(f(12), Franja.mediodia);
      expect(f(14, 59), Franja.mediodia);
      expect(f(15), Franja.tarde);
      expect(f(19, 59), Franja.tarde);
      expect(f(20), Franja.noche);
      expect(f(23, 59), Franja.noche);
    });

    test('la siguiente franja empieza a su hora (y la noche sigue en la madrugada de mañana)', () {
      expect(siguienteFranja(DateTime(2026, 12, 10, 7, 30)), DateTime(2026, 12, 10, 12));
      expect(siguienteFranja(DateTime(2026, 12, 10, 16)), DateTime(2026, 12, 10, 20));
      expect(siguienteFranja(DateTime(2026, 12, 10, 22)), DateTime(2026, 12, 11));
      expect(siguienteFranja(DateTime(2026, 12, 31, 23)), DateTime(2027, 1, 1));
    });
  });

  group('clima', () {
    test('códigos WMO de Open-Meteo', () {
      expect(Clima.cieloDeCodigo(0), Cielo.despejado);
      expect(Clima.cieloDeCodigo(2), Cielo.nublado);
      expect(Clima.cieloDeCodigo(45), Cielo.niebla);
      expect(Clima.cieloDeCodigo(53), Cielo.llovizna);
      expect(Clima.cieloDeCodigo(63), Cielo.lluvia);
      expect(Clima.cieloDeCodigo(81), Cielo.lluvia);
      expect(Clima.cieloDeCodigo(73), Cielo.nieve);
      expect(Clima.cieloDeCodigo(95), Cielo.tormenta);
    });

    test('lee la respuesta de Open-Meteo y aguanta respuestas rotas', () {
      final c = Clima.deOpenMeteo({
        'current': {'temperature_2m': 17.4, 'weather_code': 61, 'is_day': 0}
      }, lugar: 'Lima')!;
      expect(c.cielo, Cielo.lluvia);
      expect(c.temperatura, 17.4);
      expect(c.deDia, isFalse);
      expect(c.lugar, 'Lima');
      expect(Clima.deOpenMeteo(null), isNull);
      expect(Clima.deOpenMeteo({'current': {}}), isNull);
      expect(Clima.deOpenMeteo('nada'), isNull);
    });

    test('clima → ánimo: la lluvia pide algo triste y tranquilo; el sol, alegre y con energía', () {
      final lluvia = objetivoDe(Franja.tarde, const Clima(cielo: Cielo.lluvia));
      expect(lluvia.animos.keys, contains('triste'));
      expect(lluvia.energia!.$2, lessThanOrEqualTo(0.6));

      final sol = objetivoDe(Franja.mediodia, const Clima(cielo: Cielo.despejado, temperatura: 30));
      expect(sol.animos.keys, contains('alegre'));
      expect(sol.energia!.$1, greaterThanOrEqualTo(0.35));

      // de noche y despejado no es «soleado»
      expect(fraseClima(const Clima(cielo: Cielo.despejado, deDia: false)), isEmpty);
      expect(fraseClima(const Clima(cielo: Cielo.nublado, temperatura: 4)), 'nublado, frio');
      expect(fraseClima(null), isEmpty);
    });

    test('sin clima solo cuenta la hora', () {
      final madrugada = objetivoDe(Franja.madrugada, null);
      expect(madrugada.vacio, isFalse);
      expect(madrugada.energia!.$2, lessThanOrEqualTo(0.5));
      expect(objetivoDe(Franja.noche, null).animos, isEmpty);
    });

    test('títulos con concordancia', () {
      expect(tituloDe(Franja.tarde, const Clima(cielo: Cielo.lluvia)), 'Tu tarde lluviosa');
      expect(tituloDe(Franja.mediodia, const Clima(cielo: Cielo.lluvia)), 'Tu mediodía lluvioso');
      expect(tituloDe(Franja.manana, const Clima(cielo: Cielo.despejado)), 'Tu mañana soleada');
      expect(tituloDe(Franja.noche, const Clima(cielo: Cielo.despejado, deDia: false)), 'Tu noche despejada');
      expect(tituloDe(Franja.madrugada, const Clima(cielo: Cielo.nublado, temperatura: 3)), 'Tu madrugada fría');
      expect(tituloDe(Franja.noche, null), 'Tu noche');
    });

    test('la llave cambia con la franja o el clima, no con un grado de más', () {
      final t = DateTime(2026, 12, 10, 16);
      const a = Clima(cielo: Cielo.lluvia, temperatura: 15);
      const b = Clima(cielo: Cielo.lluvia, temperatura: 16);
      expect(ListaTuDia.llave(t, a), ListaTuDia.llave(t, b));
      expect(ListaTuDia.llave(t, a), isNot(ListaTuDia.llave(t, const Clima(cielo: Cielo.despejado))));
      expect(ListaTuDia.llave(t, a), isNot(ListaTuDia.llave(DateTime(2026, 12, 10, 21), a)));
      expect(ListaTuDia.variante('x'), ListaTuDia.variante('x'));
    });

    test('la capital del país del catálogo; los países enormes quedan sin clima', () {
      expect(LugarClima.deRegion('PE')!.nombre, 'Lima');
      expect(LugarClima.deRegion('us'), isNull);
      final l = LugarClima.deJson(const LugarClima('Cusco', -13.5, -71.9, detalle: 'Perú').aJson())!;
      expect(l.nombre, 'Cusco');
      expect(l.detalle, 'Perú');
    });

    test('Open-Meteo falso: clima y búsqueda de ciudades sin red de verdad', () async {
      final pedidas = <Uri>[];
      ClimaRed.pedir = (uri) async {
        pedidas.add(uri);
        if (uri.host.startsWith('geocoding')) {
          return '{"results":[{"name":"Arequipa","latitude":-16.4,"longitude":-71.5,"admin1":"Arequipa","country":"Perú"}]}';
        }
        return '{"current":{"temperature_2m":21.0,"weather_code":2,"is_day":1}}';
      };
      final c = await ClimaRed.ahora(const LugarClima('Lima', -12.05, -77.04));
      expect(c!.cielo, Cielo.nublado);
      expect(pedidas.first.queryParameters['current'], contains('weather_code'));
      final ciudades = await ClimaRed.buscar('Arequipa');
      expect(ciudades.single.detalle, 'Arequipa, Perú');
      ClimaRed.pedir = (_) async => throw Exception('sin red');
      expect(await ClimaRed.ahora(const LugarClima('Lima', 0, 0)), isNull);
      expect(await ClimaRed.buscar('Lima'), isEmpty);
    });
  });

  group('costumbre', () {
    final ahora = DateTime(2026, 12, 10, 16);
    final tarde = pista('t1', 'A');
    final manana = pista('m1', 'B');
    final vieja = pista('v1', 'C');

    test('cuenta lo que sonó en esta franja, lo reciente pesa más y la franja de al lado un poco', () {
      final historial = [
        for (var d = 1; d <= 5; d++) Escucha(tarde, DateTime(2026, 12, 10 - d, 17)),
        for (var d = 1; d <= 5; d++) Escucha(manana, DateTime(2026, 12, 10 - d, 8)),
        // mucha escucha, pero hace meses: casi no cuenta
        for (var d = 0; d < 8; d++) Escucha(vieja, DateTime(2026, 8, 1 + d, 16)),
        // un poco antes de la tarde (mediodía, franja de al lado)
        Escucha(pista('x', 'D'), DateTime(2026, 12, 9, 14)),
      ];
      final c = costumbreEn(historial, Franja.tarde, ahora: ahora);
      expect(c.first.$1['video_id'], 't1');
      expect(c.first.$2, 1.0);
      expect(c.map((x) => x.$1['video_id']), isNot(contains('m1')));
      final x = c.firstWhere((e) => e.$1['video_id'] == 'x');
      expect(x.$2, lessThan(0.2));
      final v = c.where((e) => e.$1['video_id'] == 'v1');
      expect(v.isEmpty || v.first.$2 < 0.5, isTrue);
    });

    test('sin historial no hay costumbre', () {
      expect(costumbreEn(const [], Franja.noche, ahora: ahora), isEmpty);
    });
  });

  group('mezcla', () {
    List<(Map<String, dynamic>, double)> costumbreDe(int n, {int artistas = 10}) =>
        [for (var i = 0; i < n; i++) (pista('c$i', 'Artista ${i % artistas}'), 1 - i / (n + 1))];

    test('25 canciones, sin repetir, sin dos seguidas del mismo artista y como mucho 3 por artista', () {
      final l = ListaTuDia.armar(costumbre: costumbreDe(60), variante: 7);
      expect(l.length, ListaTuDia.largo);
      expect(l.map((p) => p['video_id']).toSet().length, l.length);
      for (var i = 1; i < l.length; i++) {
        expect(l[i]['artista'], isNot(l[i - 1]['artista']));
      }
      final cuenta = <String, int>{};
      for (final p in l) {
        cuenta.update('${p['artista']}', (v) => v + 1, ifAbsent: () => 1);
      }
      expect(cuenta.values.every((v) => v <= 3), isTrue);
    });

    test('determinista con la misma variante', () {
      final a = ListaTuDia.armar(costumbre: costumbreDe(40), variante: 3);
      final b = ListaTuDia.armar(costumbre: costumbreDe(40), variante: 3);
      expect([for (final p in a) p['video_id']], [for (final p in b) p['video_id']]);
    });

    test('con lluvia, lo tranquilo de tu biblioteca entra y lo de fiesta no; la costumbre se queda', () {
      final obj = objetivoDe(Franja.tarde, const Clima(cielo: Cielo.lluvia));
      final tranquilas = [
        for (var i = 0; i < 6; i++)
          (pista('tq$i', 'Calma $i'), <String, dynamic>{'animo': 'triste', 'energia': 0.3, 'bpm': 80.0})
      ];
      final fiesta = [
        for (var i = 0; i < 6; i++)
          (pista('fi$i', 'Fiesta $i'), <String, dynamic>{'animo': 'fiesta', 'energia': 0.95, 'bpm': 128.0})
      ];
      final l = ListaTuDia.armar(
        costumbre: costumbreDe(8, artistas: 8),
        biblioteca: [...tranquilas, ...fiesta],
        objetivo: obj,
        variante: 1,
      );
      final ids = l.map((p) => '${p['video_id']}').toList();
      expect(ids.where((i) => i.startsWith('tq')).length, 6);
      expect(ids.where((i) => i.startsWith('fi')), isEmpty);
      expect(ids.where((i) => i.startsWith('c')).length, 8);
    });

    test('las nuevas entran de a pocas (una de cada cinco) y solo si encajan', () {
      final nuevas = [for (var i = 0; i < 20; i++) pista('n$i', 'Nuevo $i')];
      final l = ListaTuDia.armar(costumbre: costumbreDe(40), nuevas: nuevas, variante: 2);
      final n = l.where((p) => '${p['video_id']}'.startsWith('n')).length;
      expect(n, greaterThanOrEqualTo(3));
      expect(n, lessThanOrEqualTo(6));

      final sinReggaeton = entender('sin reguetón');
      final urbanas = [for (var i = 0; i < 5; i++) pista('u$i', 'Bad Bunny $i', titulo: 'Perreo reggaeton $i')];
      final l2 = ListaTuDia.armar(costumbre: costumbreDe(20), nuevas: urbanas, objetivo: sinReggaeton, variante: 2);
      expect(l2.where((p) => '${p['video_id']}'.startsWith('u')), isEmpty);
    });

    test('sin red: solo lo que suena sin internet (lo descargado)', () {
      final descargadas = {'c1', 'c3', 'c5', 'c7', 'c9', 'c11', 'c13'};
      final l = ListaTuDia.armar(
        costumbre: costumbreDe(30),
        nuevas: [pista('n1', 'Nuevo')],
        disponible: (p) => descargadas.contains(p['video_id']),
      );
      expect(l, isNotEmpty);
      expect(l.every((p) => descargadas.contains(p['video_id'])), isTrue);
    });

    test('sin nada que mezclar queda vacía (la tarjeta no se enseña)', () {
      expect(ListaTuDia.armar(costumbre: const []), isEmpty);
    });
  });
}
