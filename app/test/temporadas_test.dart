// Temporadas del perfil (lib/nucleo/temporadas.dart y lib/ui/temporadas_ui.dart): el calendario en
// hora de Lima, qué canción suma para qué insignia, lo ganado, la nube (con una falsa), los marcos, las
// insignias, la decoración y el aviso de Inicio. Con CAPTURAS=<carpeta> guarda imágenes para mirarlas.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/temporadas.dart';
import 'package:caudal/ui/tema.dart';
import 'package:caudal/ui/temporadas_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _carpeta = Platform.environment['CAPTURAS'];

Future<void> _fuentes(WidgetTester t) async {
  if (_carpeta == null) return;
  final f = FontLoader('Seg')
    ..addFont(File('C:/Windows/Fonts/segoeui.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)))
    ..addFont(File('C:/Windows/Fonts/segoeuib.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
  await t.runAsync(f.load);
  final i = FontLoader('MaterialIcons')
    ..addFont(File('C:/Users/USER/FlutterSDK/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
        .readAsBytes()
        .then((b) => ByteData.view(b.buffer)));
  await t.runAsync(i.load);
  Directory(_carpeta!).createSync(recursive: true);
}

Future<void> _captura(WidgetTester t, GlobalKey llave, String nombre) async {
  if (_carpeta == null) return;
  await t.runAsync(() async {
    final ro = llave.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 2.0);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_carpeta/$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Widget _app(Widget hijo, {GlobalKey? llave, bool sinAnimar = true}) => RepaintBoundary(
      key: llave,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: temaCaudal().copyWith(
            splashFactory: InkRipple.splashFactory, textTheme: temaCaudal().textTheme.apply(fontFamily: 'Seg')),
        builder: (c, h) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: sinAnimar), child: h!),
        home: Scaffold(body: hijo),
      ),
    );

/// Una hora de Lima (UTC-5) como instante.
DateTime lima(int a, int m, int d, [int h = 12, int min = 0]) => DateTime.utc(a, m, d, h + 5, min);

Map<String, dynamic> pista(String clave, String titulo, [String artista = 'Alguien']) =>
    {'clave': clave, 'titulo': titulo, 'artista': artista};

void main() {
  final t = temporadaPorId;

  group('calendario', () {
    test('las fechas de cada temporada (hora de Lima)', () {
      DateTime d(int a, int m, int dd) => DateTime.utc(a, m, dd);
      expect(edicionDe(t['navidad']!, d(2026, 12, 1)), 2026);
      expect(edicionDe(t['navidad']!, d(2026, 12, 26)), 2026);
      expect(edicionDe(t['navidad']!, d(2026, 12, 27)), isNull);
      expect(edicionDe(t['anio_nuevo']!, d(2026, 12, 31)), 2026);
      expect(edicionDe(t['anio_nuevo']!, d(2027, 1, 2)), 2026, reason: 'Año Nuevo cruza el año');
      expect(edicionDe(t['anio_nuevo']!, d(2027, 1, 3)), isNull);
      expect(edicionDe(t['verano']!, d(2027, 3, 20)), 2027);
      expect(edicionDe(t['san_valentin']!, d(2027, 2, 14)), 2027);
      expect(edicionDe(t['fiestas_patrias']!, d(2027, 7, 28)), 2027);
      expect(edicionDe(t['cancion_criolla']!, d(2026, 11, 1)), 2026);
      expect(edicionReclamable(t['anio_nuevo']!, d(2027, 1, 4)), 2026, reason: '2 días de gracia');
      expect(edicionReclamable(t['anio_nuevo']!, d(2027, 1, 5)), isNull);
    });

    test('las activas, de la más especial a la menos', () {
      expect([for (final x in temporadasActivasEl(DateTime.utc(2026, 10, 31))) x.id], ['cancion_criolla', 'halloween']);
      expect([for (final x in temporadasActivasEl(DateTime.utc(2027, 2, 14))) x.id], ['san_valentin', 'verano']);
      expect(temporadasActivasEl(DateTime.utc(2027, 6, 10)), isEmpty);
      // el 1 de diciembre a las 2 a. m. en Lima ya es Navidad; a las 23:00 del 30 de noviembre (04:00 UTC del 1) aún no
      expect(temporadasActivas(lima(2026, 12, 1, 2)).map((x) => x.id), ['navidad']);
      expect(temporadasActivas(DateTime.utc(2026, 12, 1, 4)), isEmpty);
    });

    test('textos de fechas', () {
      expect(fechasDeTemporada(t['navidad']!), 'del 1 al 26 de diciembre');
      expect(fechasDeTemporada(t['anio_nuevo']!), 'del 27 de diciembre al 2 de enero');
    });
  });

  group('qué canción es de qué temporada', () {
    test('navideñas', () {
      expect(esNavidena(pista('a', 'Feliz Navidad', 'José Feliciano')), isTrue);
      expect(esNavidena(pista('a', 'All I Want for Christmas Is You', 'Mariah Carey')), isTrue);
      expect(esNavidena(pista('a', 'Villancicos de siempre')), isTrue);
      expect(esNavidena(pista('a', 'Canción NAVIDEÑA')), isTrue, reason: 'sin tildes ni mayúsculas');
      expect(esNavidena(pista('a', 'Noelia', 'Nino Bravo')), isFalse, reason: '«noel» es una palabra entera');
      expect(esNavidena(pista('a', 'Despacito')), isFalse);
    });
    test('criollas y peruanas', () {
      expect(esCriolla(pista('a', 'La flor de la canela', 'Chabuca Granda')), isTrue);
      expect(esCriolla({'clave': 'a', 'titulo': 'Toro mata', 'artistas': [{'nombre': 'Eva Ayllón'}]}), isTrue);
      expect(esCriolla(pista('a', 'Rock and roll')), isFalse);
      expect(esPeruana(pista('a', 'Contigo Perú', 'Arturo Cavero')), isTrue);
      expect(esPeruana(pista('a', 'Cariñito', 'Los Hijos del Sol')), isFalse);
      expect(esPeruana(pista('a', 'Cariñito', 'Los Mirlos')), isTrue);
      expect(esPeruana(pista('a', 'Mal paso', 'Lucha Reyes')), isTrue, reason: 'lo criollo también es peruano');
    });
  });

  group('lo ganado', () {
    test('10 navideñas distintas en Navidad ganan la insignia (una vez)', () {
      final p = ProgresoTemporadas();
      var ganadas = <Temporada>[];
      for (var i = 0; i < 9; i++) {
        ganadas = p.anotar(pista('n$i', 'Feliz Navidad $i'), lima(2026, 12, 10));
      }
      p.anotar(pista('n0', 'Feliz Navidad 0'), lima(2026, 12, 11)); // repetida: no suma
      p.anotar(pista('x', 'Despacito'), lima(2026, 12, 11)); // no es navideña
      expect(p.valor(t['navidad']!, 2026), 9);
      expect(ganadas, isEmpty);
      ganadas = p.anotar(pista('n9', 'Jingle Bells'), lima(2026, 12, 12));
      expect(ganadas.map((x) => x.id), ['navidad']);
      expect(p.tiene('navidad'), isTrue);
      expect(p.anotar(pista('n10', 'Noche de paz'), lima(2026, 12, 12)), isEmpty, reason: 'ya ganada');
      expect(p.porReclamar, ['navidad@2026']);
    });

    test('fuera de temporada no suma nada', () {
      final p = ProgresoTemporadas();
      for (var i = 0; i < 12; i++) {
        p.anotar(pista('n$i', 'Feliz Navidad $i'), lima(2026, 11, 30));
      }
      expect(p.cuentas, isEmpty);
    });

    test('Halloween cuenta de 9 p. m. a 3 a. m. de Lima', () {
      final p = ProgresoTemporadas();
      p.anotar(pista('a', 'x'), lima(2026, 10, 25, 20, 59));
      p.anotar(pista('b', 'x'), lima(2026, 10, 25, 21));
      p.anotar(pista('c', 'x'), lima(2026, 10, 26, 2, 30));
      p.anotar(pista('d', 'x'), lima(2026, 10, 26, 3));
      expect(p.valor(t['halloween']!, 2026), 2);
      for (var i = 0; i < 11; i++) {
        p.anotar(pista('h$i', 'x'), lima(2026, 10, 27, 22));
      }
      expect(p.tiene('halloween'), isTrue);
    });

    test('Canción Criolla: solo el 31 de octubre y solo criollas', () {
      final p = ProgresoTemporadas();
      for (var i = 0; i < 5; i++) {
        p.anotar(pista('c$i', 'Vals criollo $i'), lima(2026, 10, 30));
      }
      expect(p.tiene('cancion_criolla'), isFalse);
      final g = <Temporada>[];
      for (var i = 0; i < 5; i++) {
        g.addAll(p.anotar(pista('c$i', 'Vals criollo $i'), lima(2026, 10, 31, 23)));
      }
      expect(g.map((x) => x.id), contains('cancion_criolla'));
    });

    test('Año Nuevo: canciones del 31 de diciembre o el 1 de enero; verano: días', () {
      final p = ProgresoTemporadas();
      for (var i = 0; i < 5; i++) {
        p.anotar(pista('a$i', 'x'), lima(2026, 12, 30));
      }
      expect(p.valor(t['anio_nuevo']!, 2026), 0);
      for (var i = 0; i < 5; i++) {
        p.anotar(pista('a$i', 'x'), lima(2026, 12, 31, 23));
        p.anotar(pista('b$i', 'x'), lima(2027, 1, 1, 1));
      }
      expect(p.tiene('anio_nuevo'), isTrue);
      expect(p.ganadasAqui.keys, contains('anio_nuevo@2026'));
      for (var d = 3; d < 17; d++) {
        p.anotar(pista('v', 'x'), lima(2027, 1, d));
        p.anotar(pista('w', 'x'), lima(2027, 1, d, 18));
      }
      expect(p.valor(t['verano']!, 2027), 14);
      expect(p.tiene('verano'), isFalse);
      p.anotar(pista('v', 'x'), lima(2027, 1, 17));
      expect(p.tiene('verano'), isTrue);
    });

    test('el marco solo se ve en su temporada y con la insignia', () {
      final p = ProgresoTemporadas()..marcoElegido = 'navidad';
      expect(p.marcoVisible(lima(2026, 12, 10)), isNull, reason: 'sin la insignia');
      p.premiosNube = const [PremioTemporada('navidad', 2025, 1)];
      expect(p.marcoVisible(lima(2026, 12, 10)), 'navidad', reason: 'la del año pasado vale para ponérselo');
      expect(p.marcoVisible(lima(2026, 12, 27)), isNull, reason: 'terminó la temporada');
    });

    test('se guarda y se lee igual', () {
      final p = ProgresoTemporadas();
      for (var i = 0; i < 10; i++) {
        p.anotar(pista('n$i', 'Feliz Navidad $i'), lima(2026, 12, 10));
      }
      p
        ..marcoElegido = 'navidad'
        ..bannersCerrados.add('navidad@2026');
      final q = ProgresoTemporadas()..cargar(p.aJson());
      expect(q.valor(t['navidad']!, 2026), 10);
      expect(q.tiene('navidad'), isTrue);
      expect(q.marcoElegido, 'navidad');
      expect(q.bannersCerrados, {'navidad@2026'});
      expect(q.todas.single.titulo, 'Navidad 2026');
    });
  });

  group('el servicio y la nube', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('reclama lo ganado, avisa y elige el marco', () async {
      final llamadas = <String>[];
      final premios = <Map<String, Object>>[];
      String? elegido;
      Future<dynamic> nube(String nombre, Map<String, dynamic> p) async {
        llamadas.add(nombre);
        switch (nombre) {
          case 'temporada_reclamar':
            if (p['p_temporada'] == 'san_valentin') throw const ErrorNube('Dedica una canción');
            premios.add({'temporada': p['p_temporada'] as String, 'edicion': 2026, 'ganada': 100});
          case 'temporada_elegir_marco':
            elegido = p['p_marco'] as String?;
        }
        return {'premios': premios, 'elegido': elegido, 'marco': elegido};
      }

      final s = Temporadas.prueba()..reloj = () => lima(2026, 12, 10);
      final ganadas = <String>[];
      s.alGanar = (x) => ganadas.add(x.id);
      await s.iniciar('c1', null, llamar: nube, leerDisco: false);
      expect(s.bannerPendiente?.id, 'navidad');
      expect(await s.elegirMarco('navidad'), contains('Primero gana'));
      for (var i = 0; i < 10; i++) {
        s.anotarPista(pista('n$i', 'Feliz Navidad $i'), cuando: lima(2026, 12, 10));
      }
      expect(ganadas, ['navidad']);
      await s.sincronizar();
      expect(llamadas, containsAllInOrder(['temporada_mias', 'temporada_reclamar']));
      expect(s.progreso.premiosNube.single.temporada, 'navidad');
      expect(await s.elegirMarco('navidad'), isNull);
      expect(s.marcoMio, 'navidad');
      expect(await s.elegirMarco('halloween'), contains('solo se puede poner durante Halloween'));
      s.cerrarBanner(t['navidad']!);
      expect(s.bannerPendiente, isNull);
      s.reloj = () => lima(2026, 12, 27);
      expect(s.marcoMio, isNull, reason: 'al terminar Navidad vuelve el marco de siempre');
      expect(s.bannerPendiente?.id, 'anio_nuevo');
      s.reiniciar();
    });

    test('sin red no rompe y lo de otros se lee limpio', () async {
      final s = Temporadas.prueba()..reloj = () => lima(2026, 12, 10);
      await s.iniciar('c2', null, llamar: (n, p) async => throw const SinConexion(), leerDisco: false);
      await s.sincronizar();
      expect(await s.de('ana'), isNull);
      final d = TemporadaDe.desde({
        'marco': 'navidad',
        'premios': [
          {'temporada': 'navidad', 'edicion': 2026, 'ganada': 5},
          {'temporada': 'inventada', 'edicion': 2026},
          'basura',
        ],
      })!;
      expect(d.marco, 'navidad');
      expect(d.premios.single.titulo, 'Navidad 2026');
      expect(TemporadaDe.desde({'marco': 'otra'})!.marco, isNull);
      s.reiniciar();
    });
  });

  group('en pantalla', () {
    testWidgets('marcos, insignias y decoración de todas las temporadas se dibujan', (tester) async {
      await _fuentes(tester);
      final llave = GlobalKey();
      await tester.pumpWidget(_app(
        llave: llave,
        Container(
          color: C.fondo,
          padding: const EdgeInsets.all(24),
          child: Wrap(spacing: 34, runSpacing: 34, children: [
            for (final x in calendarioTemporadas)
              SizedBox(
                width: 150,
                child: Column(children: [
                  SizedBox(
                    height: 110,
                    child: Stack(alignment: Alignment.center, children: [
                      Positioned.fill(child: DecoracionTemporada(temporada: x.id)),
                      MarcoTemporada(
                        temporada: x.id,
                        radio: 40,
                        child: const CircleAvatar(radius: 38, backgroundColor: Color(0xFF3A4150),
                            child: Text('A', style: TextStyle(fontSize: 30, color: Colors.white))),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    InsigniaTemporada(temporada: x.id, lado: 54),
                    const SizedBox(width: 8),
                    InsigniaTemporada(temporada: x.id, lado: 54, conseguida: false),
                  ]),
                  Text(x.marco, style: const TextStyle(color: Colors.white, fontSize: 11)),
                ]),
              ),
          ]),
        ),
      ));
      await tester.pump();
      expect(find.byType(MarcoTemporada), findsNWidgets(7));
      expect(find.byType(InsigniaTemporada), findsNWidgets(14));
      expect(tester.takeException(), isNull);
      await _captura(tester, llave, 'temporadas_marcos');
    });

    testWidgets('con animaciones el marco se mueve; con «reducir movimiento», no', (tester) async {
      await tester.pumpWidget(_app(sinAnimar: false,
          const Center(child: MarcoTemporada(temporada: 'navidad', radio: 40, child: SizedBox(width: 80, height: 80)))));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpWidget(_app(sinAnimar: true,
          const Center(child: MarcoTemporada(temporada: 'halloween', radio: 40, child: SizedBox(width: 80, height: 80)))));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('el aviso de Inicio dice qué se gana y se cierra', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await _fuentes(tester);
      final s = Temporadas.prueba()..reloj = () => lima(2026, 12, 5);
      final llave = GlobalKey();
      await tester.pumpWidget(_app(llave: llave, Padding(padding: const EdgeInsets.only(top: 40),
          child: Column(children: [TemporadaInicio(servicio: s)]))));
      expect(find.text('¡Llegó Navidad! Gana el marco de nieve'), findsOneWidget);
      expect(find.textContaining('10 canciones navideñas'), findsOneWidget);
      await _captura(tester, llave, 'temporadas_banner');
      await tester.tap(find.byTooltip('Cerrar'));
      await tester.pump();
      expect(find.textContaining('Gana el marco'), findsNothing);
    });

    testWidgets('la sección del perfil: la temporada activa, el progreso y mis insignias', (tester) async {
      await _fuentes(tester);
      final s = Temporadas.prueba()..reloj = () => lima(2026, 12, 5);
      for (var i = 0; i < 4; i++) {
        s.progreso.anotar(pista('n$i', 'Feliz Navidad $i'), lima(2026, 12, 4));
      }
      s.progreso.premiosNube = const [
        PremioTemporada('halloween', 2026, 1761900000),
        PremioTemporada('fiestas_patrias', 2026, 1753700000),
      ];
      final llave = GlobalKey();
      await tester.pumpWidget(_app(llave: llave, SingleChildScrollView(child: SeccionTemporadas(propio: true, servicio: s))));
      expect(find.text('Navidad · Espíritu navideño'), findsOneWidget);
      expect(find.text('4 de 10'), findsOneWidget);
      expect(find.text('Halloween 2026'), findsOneWidget);
      await _captura(tester, llave, 'temporadas_perfil');
      // con la insignia ganada sale el botón del marco
      for (var i = 4; i < 10; i++) {
        s.anotarPista(pista('n$i', 'Feliz Navidad $i'), cuando: lima(2026, 12, 5));
      }
      await tester.pump();
      expect(find.text('Ponerme el marco'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('en el perfil de otra persona: sin insignias no ocupa lugar', (tester) async {
      await tester.pumpWidget(_app(const SeccionTemporadas(propio: false, datos: TemporadaDe())));
      expect(find.text('Temporadas'), findsNothing);
      await tester.pumpWidget(_app(const SeccionTemporadas(
          propio: false, datos: TemporadaDe(premios: [PremioTemporada('san_valentin', 2027, 1)]))));
      expect(find.text('San Valentín 2027'), findsOneWidget);
    });

    testWidgets('el calendario enseña las 7 temporadas', (tester) async {
      await _fuentes(tester);
      final s = Temporadas.prueba()..reloj = () => lima(2026, 10, 31);
      final llave = GlobalKey();
      await tester.binding.setSurfaceSize(const Size(430, 1400));
      await tester.pumpWidget(_app(llave: llave, Builder(
        builder: (c) => Center(child: FilledButton(onPressed: () => HojaTemporadas.abrir(c, servicio: s), child: const Text('abrir'))),
      )));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(find.text('Temporadas de Caudal'), findsOneWidget);
      expect(find.text('Ahora'), findsNWidgets(2), reason: 'el 31 de octubre: Halloween y Canción Criolla');
      await _captura(tester, llave, 'temporadas_calendario');
      await tester.binding.setSurfaceSize(null);
    });
  });
}
