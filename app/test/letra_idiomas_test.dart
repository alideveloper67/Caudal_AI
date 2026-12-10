// Idiomas de la letra en el teléfono: capas (original · pronunciación · traducción), el botón «Traducir» con
// su flechita, el modo aprender (tocar una palabra), «Mis palabras» y el karaoke con pronunciación y el tiempo
// de cada palabra. A 360 y 412 dp, sin desbordes y sin red (el traductor se finge).
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/palabras_aprendidas.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/nucleo/traductor.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/karaoke_pagina.dart';
import 'package:caudal/ui/paginas/reproductor_pagina.dart' show BotonTraducir;
import 'package:caudal/ui/reproductor/letra_idiomas.dart';
import 'package:caudal/ui/reproductor/linea_karaoke.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _R extends ChangeNotifier implements Reproductor {
  @override
  Json? actual = {'clave': 'yt:kpop', 'video_id': 'kpop', 'titulo': 'Estrella', 'artista': 'Luna', 'miniatura': ''};
  @override
  EstadoRepro estado = EstadoRepro.pausa;
  @override
  double velocidad = 1;
  @override
  bool bajarVoz = false;
  @override
  bool get puedeBajarVoz => false;
  @override
  final ValueNotifier<Duration> posicion = ValueNotifier(const Duration(milliseconds: 12600));
  @override
  final ValueNotifier<Duration> duracion = ValueNotifier(const Duration(seconds: 200));
  final saltos = <Duration>[];
  @override
  Future<void> buscar(Duration d) async => saltos.add(d);
  @override
  Stream<String> get avisos => const Stream.empty();
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Col extends ChangeNotifier implements Coleccion {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Str implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Desc extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

late Servicios _s;
late _R _r;

Future<void> _montar(WidgetTester t, Widget hijo, {double ancho = 412, Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final ajustes = await Ajustes.cargar('prueba');
  _r = _R();
  _s = Servicios(
    cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
    ajustes: ajustes,
    coleccion: _Col(),
    reproductor: _r,
    streams: _Str(),
    descargas: _Desc(),
    cerrarSesion: () async {},
  );
  t.view.physicalSize = Size(ancho, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: _s,
    child: MaterialApp(theme: temaCaudal(), scaffoldMessengerKey: _s.mensajero, home: hijo),
  ));
  await t.pump(const Duration(milliseconds: 100));
}

Future<void> _asentar(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 150));
  }
}

const _letra = {
  'sincronizada': true,
  'lineas': [
    [12000, '사랑해 너를 정말 많이'],
    [16000, 'Cuando la noche cae'],
    [20500, 'te busco entre la gente'],
  ],
  'palabras': [
    [
      [0, 500],
      [600, 1000],
      [1100, 1600],
      [1700, 2300]
    ],
    null,
    null
  ],
  'texto': '',
};

void main() {
  final googleOriginal = Traductor.googleRm;
  setUp(() {
    Traductor.olvidar();
    PalabrasAprendidas.i.reiniciar(); // cada prueba con su reloj: nada a medias de la anterior
  });
  tearDown(() => Traductor.googleRm = googleOriginal);

  group('capas', () {
    testWidgets('elegirCapas y nunca la letra en blanco', (t) async {
      await _montar(t, const SizedBox());
      final a = _s.ajustes;
      a.poner(ajTraduccion, true);
      a.poner(ajPronunciacion, true);
      void igual((String, List<(String, String)>) r, String principal, List<(String, String)> debajo) {
        expect(r.$1, principal);
        expect(r.$2, debajo);
      }

      igual(elegirCapas('사랑해', 'saranghae', 'te amo', a), '사랑해', [('pron', 'saranghae'), ('trad', 'te amo')]);
      ponerCapa(a, ajOriginal, false);
      igual(elegirCapas('사랑해', 'saranghae', 'te amo', a), 'saranghae', [('trad', 'te amo')]);
      igual(elegirCapas('Baby', '', '', a), 'Baby', []);
      ponerCapa(a, ajPronunciacion, false);
      ponerCapa(a, ajTraduccion, false);
      expect(a.sino(ajOriginal), isTrue);
    });

    test('qué palabra se toca', () {
      const estilo = TextStyle(fontSize: 20);
      expect(palabraEnTexto('Hola, mundo bonito', estilo, 400, const Offset(4, 10)), 'Hola');
      final tp = TextPainter(text: const TextSpan(text: 'Hola, mundo bonito', style: estilo),
          textDirection: TextDirection.ltr)..layout();
      final x = tp.getOffsetForCaret(const TextPosition(offset: 8), Rect.zero).dx;
      expect(palabraEnTexto('Hola, mundo bonito', estilo, 400, Offset(x, 10)), 'mundo');
      expect(palabraEnTexto('Hola, mundo bonito', estilo, 400, Offset(tp.width + 60, 10)), isNull);
      expect(palabraEnTexto('Hola', estilo, 400, const Offset(4, 300)), isNull);
    });
  });

  for (final ancho in [360.0, 412.0]) {
    group('a $ancho dp', () {
      testWidgets('«Traducir»: el toque enciende y la flechita abre la hoja', (t) async {
        await _montar(t, const Scaffold(body: Center(child: BotonTraducir())), ancho: ancho);
        final a = _s.ajustes;
        expect(a.sino(ajTraduccion), isTrue);
        await t.tap(find.text('Traducir'));
        await t.pump();
        expect(a.sino(ajTraduccion), isFalse);
        await t.tap(find.byIcon(Icons.expand_more_rounded));
        await _asentar(t);
        expect(find.text('Qué se ve en la letra'), findsOneWidget);
        await t.tap(find.text('Pronunciación'));
        await t.pump();
        expect(a.sino(ajPronunciacion), isTrue);
        await t.tap(find.text('Original'));
        await t.pump();
        expect(a.sino(ajOriginal), isFalse);
        await t.tap(find.text('Modo aprender'));
        await t.pump();
        expect(a.sino(ajAprender), isTrue);
        expect(find.text('Mis palabras'), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('tarjeta de una palabra: significado, guardar y quitar', (t) async {
        Traductor.googleRm = (texto, _) async => ('de verdad', 'jeongmal', 'ko');
        await _montar(t, const Scaffold(body: TarjetaPalabra(palabra: '정말', cancion: 'Estrella')), ancho: ancho);
        await _asentar(t);
        expect(find.text('정말'), findsOneWidget);
        expect(find.text('COREANO'), findsOneWidget);
        expect(find.text('jeongmal'), findsOneWidget);
        expect(find.text('de verdad'), findsOneWidget);
        await t.tap(find.text('Guardar palabra'));
        await _asentar(t);
        expect(PalabrasAprendidas.i.esta('정말', 'ko'), isTrue);
        expect(find.text('Guardada'), findsOneWidget);
        await t.tap(find.text('Guardada'));
        await _asentar(t);
        expect(PalabrasAprendidas.i.esta('정말', 'ko'), isFalse);
        expect(t.takeException(), isNull);
      });

      testWidgets('tarjeta sin red: lo explica y deja reintentar', (t) async {
        Traductor.googleRm = (_, _) async => throw Exception('sin red');
        await _montar(t, const Scaffold(body: TarjetaPalabra(palabra: '사랑')), ancho: ancho);
        await _asentar(t);
        // sin Google se intenta MyMemory: en las pruebas tampoco hay red
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _asentar(t);
        expect(find.textContaining('Revisa tu conexión'), findsOneWidget);
        expect(find.text('Reintentar'), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('Mis palabras: por idioma y repaso', (t) async {
        // se carga antes de montar (fuera del reloj falso de la prueba, que no corre dentro de runAsync)
        SharedPreferences.setMockInitialValues({});
        final a = PalabrasAprendidas.prueba();
        await t.runAsync(a.cargar);
        await _montar(t, MisPalabrasPagina(almacen: a), ancho: ancho);
        await t.runAsync(() async {
          await a.guardar('사랑', 'ko', pronunciacion: 'sarang', significado: 'amor', cancion: 'Una canción de título largo',
              artista: 'Alguien con nombre largo');
          await a.guardar('밤', 'ko', pronunciacion: 'bam', significado: 'noche');
          await a.guardar('love', 'en', significado: 'amor');
        });
        await _asentar(t);
        expect(find.text('Coreano · 2'), findsOneWidget);
        expect(find.text('amor'), findsOneWidget);
        expect(find.text('noche'), findsOneWidget);
        await t.tap(find.text('Repasar'));
        await _asentar(t);
        expect(find.text('noche'), findsNothing);
        await t.tap(find.text('밤'));
        await _asentar(t);
        expect(find.text('noche'), findsOneWidget);
        expect(find.text('amor'), findsNothing);
        await t.tap(find.byTooltip('La sabía'));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await _asentar(t);
        expect(a.todas('ko').firstWhere((x) => x['palabra'] == '밤')['sabida'], isTrue);
        await t.tap(find.text('Inglés · 1'));
        await _asentar(t);
        expect(find.text('love'), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('Mis palabras vacío explica cómo empezar', (t) async {
        SharedPreferences.setMockInitialValues({});
        final a = PalabrasAprendidas.prueba();
        await t.runAsync(a.cargar);
        await _montar(t, MisPalabrasPagina(almacen: a), ancho: ancho);
        await _asentar(t);
        expect(find.textContaining('Modo aprender'), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('karaoke: pronunciación bajo el verso, palabra a palabra y modo aprender', (t) async {
        Traductor.googleRm = (texto, _) async => ('de verdad', 'jeongmal', 'ko');
        await _montar(t, const KaraokePagina(pista: {'clave': 'yt:kpop', 'titulo': 'Estrella', 'artista': 'Luna'},
            letra: _letra), ancho: ancho, prefs: {
          'aj.prueba.traducir_letra': false,
          'aj.prueba.letra_pronunciacion': true,
          'aj.prueba.letra_aprender': true,
        });
        await _asentar(t);
        _r.posicion.value = const Duration(milliseconds: 12700);
        await _asentar(t);
        expect(find.text('saranghae neoreul jeongmal mani'), findsOneWidget);
        expect(find.byType(BotonTraducir), findsOneWidget);
        // el verso que suena se llena con el tiempo de cada palabra
        final linea = t.widget<LineaKaraoke>(find.byType(LineaKaraoke));
        expect(linea.palabras, [(12000, 12500), (12600, 13000), (13100, 13600), (13700, 14300)]);
        // modo aprender: tocar «정말» abre su tarjeta y no salta la canción
        final caja = t.getRect(find.byType(LineaKaraoke));
        final tp = TextPainter(
          text: TextSpan(text: '사랑해 너를 정말 많이', style: linea.estilo),
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.start, // el karaoke va alineado a la izquierda (como Apple Music)
          textWidthBasis: TextWidthBasis.longestLine,
        )..layout(maxWidth: caja.width);
        final x = tp.getOffsetForCaret(const TextPosition(offset: 8), Rect.zero).dx;
        await t.tapAt(caja.topLeft + Offset(x + 4, tp.preferredLineHeight / 2));
        await _asentar(t);
        expect(find.byType(TarjetaPalabra), findsOneWidget);
        expect(find.text('de verdad'), findsOneWidget);
        expect(_r.saltos, isEmpty);
        expect(t.takeException(), isNull);
      });
    });
  }

  testWidgets('el relleno del karaoke sigue el tiempo de cada palabra', (t) async {
    final r = _R()..posicion.value = const Duration(milliseconds: 16950);
    const estilo = TextStyle(fontSize: 26, fontWeight: FontWeight.w800);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360,
          child: LineaKaraoke(
              texto: 'Cuando la noche cae', estilo: estilo, inicio: 16000, fin: 17500, r: r,
              hecho: Colors.white, falta: Colors.black, adelanto: 0,
              palabras: const [(16000, 16300), (16400, 16700), (17800, 18400), (18500, 19100)]),
        ),
      ),
    ));
    await t.pump();
    final pintor = t.widget<CustomPaint>(find.descendant(of: find.byType(LineaKaraoke), matching: find.byType(CustomPaint)))
        .painter! as PintorKaraoke;
    // a los 16,95 s ya se dijo «Cuando la» y «noche» aún no empieza: quieto en «Cuando la »
    expect(pintor.mapa!(pintor.reloj.value), closeTo('Cuando la '.length / 'Cuando la noche cae'.length, 0.02));
    expect(t.takeException(), isNull);
  });
}
