import 'dart:io';

import 'package:caudal/nucleo/mixes.dart';
import 'package:caudal/nucleo/premium_letras.dart';
import 'package:caudal/nucleo/resumen_anual.dart';
import 'package:caudal/nucleo/resumen_comunidad.dart';
import 'package:caudal/nucleo/resumen_video.dart';
import 'package:caudal/ui/paginas/resumen_anual_capitulos.dart';
import 'package:caudal/ui/paginas/resumen_anual_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

/// La historia de «Tu año en Caudal» en pantallas de teléfono, las tarjetas exportadas y el video.

Escucha _e(String titulo, String artista, DateTime f, {int dur = 200}) => Escucha({
      'clave': 'yt:$titulo',
      'video_id': 'v$titulo',
      'titulo': titulo,
      'artista': artista,
      'artistas': [
        {'id': 'id_$artista', 'nombre': artista}
      ],
      'duracion': dur,
      'miniatura': '',
    }, f);

/// Un año rico: hay de todo para que salgan todos los capítulos (nombres largos incluidos).
List<Escucha> _historial() => [
      _e('Canción del año pasado', 'Viejo Conocido', DateTime(2025, 8, 1, 10)),
      for (var i = 0; i < 160; i++)
        _e(
          switch (i % 7) {
            0 => 'Llorando por ti en la madrugada más larga del año',
            1 => 'Fiesta total',
            2 => 'Eres mi amor $i',
            _ => 'Tema ${i % 23}',
          },
          i % 9 == 0 ? 'Un artista con un nombre larguísimo de verdad' : 'Artista ${i % 8}',
          DateTime(2026, 1 + i % 11, 1 + i % 27, (i * 5) % 24),
        ),
      for (var i = 0; i < 5; i++) _e('La repetida', 'Artista 1', DateTime(2026, 4, 2, 10 + i)),
    ];

final _ahora = DateTime(2026, 12, 10);
final _carpeta = '${Directory.systemTemp.path}${Platform.pathSeparator}caudal_anio_tarjetas';

final _top = {
  'suficiente': true,
  'oyentes': 1240,
  'artistas': [
    for (var i = 0; i < 5; i++) {'nombre': 'Artista ${i + 1}', 'oyentes': 300 - i * 40}
  ],
  'canciones': [
    {'titulo': 'Tema', 'artista': 'X', 'oyentes': 40}
  ],
};

Future<dynamic> _nube(String f, Map<String, dynamic> p) async => switch (f) {
      'resumen_comunidad_top' => _top,
      'resumen_comunidad_mis_puestos' => [
          {'artista': 'Artista 1', 'top': 5, 'oyentes': 300}
        ],
      _ => {'ok': true},
    };

Future<void> _cargarFuente() async {
  // una letra de verdad (las pruebas usan cuadritos): así se miden los textos como en el teléfono
  for (final (familia, archivo) in [('Roboto', 'segoeui.ttf'), ('Roboto', 'seguisb.ttf'), ('Roboto', 'segoeuib.ttf'), ('Roboto', 'seguibl.ttf')]) {
    final f = File('C:/Windows/Fonts/$archivo');
    if (!f.existsSync()) continue;
    final l = FontLoader(familia)..addFont(Future.value(ByteData.view(Uint8List.fromList(f.readAsBytesSync()).buffer)));
    await l.load();
  }
}

(int, int) _tamPng(Uint8List b) {
  final d = ByteData.view(b.buffer, b.offsetInBytes);
  return (d.getUint32(16), d.getUint32(20));
}

void main() {
  setUpAll(_cargarFuente);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => esPremiumLetras = () => false);

  final r = ResumenAnual.calcular(_historial(), anio: 2026, ahora: _ahora);

  test('el año de prueba trae todos los capítulos', () {
    expect(capitulosDe(r, donador: true, comunidad: true).length, 16);
  });

  group('historia', () {
    const tamanos = <(String, Size, double)>[
      ('360x640', Size(360, 640), 2.0),
      ('412x915', Size(412, 915), 2.625),
    ];

    for (final (nombre, tam, dpr) in tamanos) {
      for (final donador in [true, false]) {
        testWidgets('${donador ? 'donador' : 'sin donar'}: todos los capítulos sin desbordes · $nombre', (t) async {
          t.view.physicalSize = tam * dpr;
          t.view.devicePixelRatio = dpr;
          addTearDown(t.view.reset);
          await t.pumpWidget(MaterialApp(
              theme: temaCaudal(),
              home: ResumenAnualPagina(historial: _historial(), ahora: _ahora, donador: donador, llamadaComunidad: _nube)));
          await t.pump(const Duration(milliseconds: 300));
          await t.pump(const Duration(milliseconds: 300));
          final caps = capitulosDe(r, donador: donador, comunidad: true);
          expect(find.text('Compartir'), findsOneWidget);
          expect(find.text('Cuadrada'), findsOneWidget);
          expect(find.text('Video'), donador ? findsOneWidget : findsNothing);
          expect(find.text('Donar aquí'), findsNothing, reason: 'ya no hay candado');
          final vistos = <String>[];
          for (var i = 0; i < caps.length; i++) {
            final tarjeta = t.widget<TarjetaAnual>(find.byType(TarjetaAnual));
            vistos.add(tarjeta.capitulo);
            await t.pump(const Duration(milliseconds: 1500)); // que termine de entrar
            expect(t.takeException(), isNull, reason: 'capítulo ${tarjeta.capitulo}');
            if (tarjeta.capitulo == 'comunidad') {
              expect(find.text('Sumar mi año'), findsOneWidget);
              expect(find.text('Ahora no'), findsOneWidget);
            }
            if (tarjeta.capitulo == 'cierre' && !donador) {
              expect(find.textContaining('Los donadores ven'), findsOneWidget);
            }
            if (tarjeta.capitulo == 'mezcla') expect(find.text('Mezclar mi año'), findsOneWidget);
            // tocar a la derecha pasa al siguiente
            await t.tapAt(Offset(tam.width * 0.85, tam.height * 0.15));
            await t.pump(const Duration(milliseconds: 50));
          }
          expect(vistos, caps);
          if (donador) expect(find.text('EDICIÓN DONADOR'), findsOneWidget);
          // tocar a la izquierda vuelve
          await t.tapAt(Offset(tam.width * 0.1, tam.height * 0.15));
          await t.pump(const Duration(milliseconds: 50));
          expect(t.widget<TarjetaAnual>(find.byType(TarjetaAnual)).capitulo, caps[caps.length - 2]);
          await t.pumpWidget(const SizedBox());
        });
      }
    }

    testWidgets('avanza sola, se pausa al mantener pulsado y sumar tu año funciona', (t) async {
      t.view.physicalSize = const Size(360, 640) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final llamadas = <String>[];
      await t.pumpWidget(MaterialApp(
          theme: temaCaudal(),
          home: ResumenAnualPagina(
              historial: _historial(),
              ahora: _ahora,
              donador: false,
              llamadaComunidad: (f, p) {
                llamadas.add(f);
                return _nube(f, p);
              })));
      await t.pump(const Duration(milliseconds: 300));
      String actual() => t.widget<TarjetaAnual>(find.byType(TarjetaAnual)).capitulo;
      expect(actual(), 'portada');
      await t.pump(const Duration(seconds: 6));
      await t.pump(const Duration(milliseconds: 100));
      expect(actual(), 'minutos', reason: 'a los 6 s pasa sola');
      final gesto = await t.startGesture(const Offset(200, 300));
      await t.pump(const Duration(milliseconds: 600)); // pulsación larga
      await t.pump(const Duration(seconds: 8));
      expect(actual(), 'minutos', reason: 'pausada no avanza');
      await gesto.up();
      await t.pump(const Duration(milliseconds: 50));
      // ir hasta «El año de Caudal» y sumar
      final caps = capitulosDe(r, comunidad: true);
      while (actual() != 'comunidad') {
        await t.tapAt(const Offset(300, 100));
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(caps.contains('comunidad'), isTrue);
      expect(llamadas, ['resumen_comunidad_top']);
      await t.tap(find.text('Sumar mi año'));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect(llamadas, containsAll(['resumen_comunidad_aportar', 'resumen_comunidad_mis_puestos']));
      expect(find.text('Estás en el 5 % que más escuchó a Artista 1'), findsOneWidget);
      expect(find.text('Sumar mi año'), findsNothing);
      expect((await SharedPreferences.getInstance()).getBool('resumen_comunidad.compartir'), isTrue);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('sin la nube (o sin las funciones) el capítulo de la comunidad no sale', (t) async {
      t.view.physicalSize = const Size(360, 640) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          theme: temaCaudal(),
          home: ResumenAnualPagina(
              historial: _historial(), ahora: _ahora, donador: true, llamadaComunidad: (f, p) async => throw Exception('404'))));
      await t.pump(const Duration(milliseconds: 300));
      final caps = <String>[];
      for (var i = 0; i < 20; i++) {
        caps.add(t.widget<TarjetaAnual>(find.byType(TarjetaAnual)).capitulo);
        await t.tapAt(const Offset(300, 100));
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(caps.contains('comunidad'), isFalse);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('con «quitar animaciones» no avanza sola ni anima, pero se puede tocar', (t) async {
      t.view.physicalSize = const Size(360, 640) * 2;
      t.view.devicePixelRatio = 2;
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await t.pumpWidget(MaterialApp(theme: temaCaudal(), home: ResumenAnualPagina(historial: _historial(), ahora: _ahora, donador: false)));
      await t.pump(const Duration(milliseconds: 300));
      final tarjeta = t.widget<TarjetaAnual>(find.byType(TarjetaAnual));
      expect(tarjeta.t, 1.0, reason: 'todo entra ya puesto');
      await t.pump(const Duration(seconds: 10));
      expect(t.widget<TarjetaAnual>(find.byType(TarjetaAnual)).capitulo, 'portada');
      await t.tapAt(const Offset(300, 100));
      await t.pump();
      expect(t.widget<TarjetaAnual>(find.byType(TarjetaAnual)).capitulo, 'minutos');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('con pocas escuchas se explica con cariño', (t) async {
      await t.pumpWidget(MaterialApp(
          theme: temaCaudal(), home: ResumenAnualPagina(historial: [_e('Una', 'A', DateTime(2026, 5, 5))], ahora: _ahora)));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Todavía es pronto para tu resumen'), findsOneWidget);
      expect(find.text('Compartir'), findsNothing);
    });
  });

  group('diseño', () {
    test('cada capítulo tiene su color entero de la paleta y el texto se lee (contraste ≥ 4,5)', () {
      for (final cap in capitulosDe(r, donador: true, comunidad: true)) {
        final fondo = fondoCapitulo(cap);
        expect(paletaAnual, contains(fondo), reason: cap);
        final tinta = tintaSobre(fondo);
        expect(contrasteAnual(fondo, tinta), greaterThanOrEqualTo(4.5), reason: cap);
        // las formas de fondo no le quitan contraste al texto que pasa por encima
        expect(contrasteAnual(tonoDe(fondo), tinta), greaterThanOrEqualTo(4.5), reason: '$cap (formas)');
      }
      expect(contrasteAnual(colorTarjetaResumen, tintaSobre(colorTarjetaResumen)), greaterThanOrEqualTo(4.5));
      expect(tintaSobre(azulAnual), const Color(0xFFFFFFFF));
      expect(tintaSobre(limaAnual), const Color(0xFF000000));
    });

    test('dos capítulos seguidos nunca repiten color', () {
      for (final donador in [true, false]) {
        for (final comunidad in [true, false]) {
          final caps = capitulosDe(r, donador: donador, comunidad: comunidad);
          for (var i = 1; i < caps.length; i++) {
            expect(fondoCapitulo(caps[i]), isNot(fondoCapitulo(caps[i - 1])), reason: '${caps[i - 1]} → ${caps[i]}');
          }
        }
      }
    });

    // Cada capítulo pintado tal como sale en la pantalla de cada teléfono (el lienzo de 360 de ancho toma el
    // alto que deja la pantalla), en los extremos del alto y en las dos exportaciones: sin desbordes.
    for (final (nombre, tam) in [('360x640', Size(360, 640)), ('412x915', Size(412, 915))]) {
      testWidgets('cada capítulo se pinta sin desbordes · $nombre', (t) async {
        t.view.physicalSize = tam * 2;
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        const com = ComunidadAnual(
            oyentes: 1240,
            artistas: [
              PuestoComunidad(nombre: 'Un artista con un nombre larguísimo de verdad', oyentes: 300),
              PuestoComunidad(nombre: 'Artista 2', oyentes: 260),
              PuestoComunidad(nombre: 'Artista 3', oyentes: 220),
              PuestoComunidad(nombre: 'Artista 4', oyentes: 200),
              PuestoComunidad(nombre: 'Artista 5', oyentes: 180),
            ],
            puestos: [PuestoPropio(artista: 'Un artista con un nombre larguísimo de verdad', top: 5)]);
        // como lo pinta la página en este teléfono (con y sin la barra del video), una pantalla muy
        // apaisada (manda el alto) y las dos exportaciones
        final medidas = <({double alto, EdgeInsets margen})>[
          lienzoEnPantalla(tam.width, tam.height, 56, 66),
          lienzoEnPantalla(tam.width, tam.height, 56, 118),
          lienzoEnPantalla(tam.height, tam.width, 56, 66),
          (alto: altoHistoria, margen: EdgeInsets.zero),
          (alto: altoCuadrada, margen: EdgeInsets.zero),
        ];
        final fallos = <String>[];
        for (final cap in capitulosDe(r, donador: true, comunidad: true)) {
          for (final (:alto, :margen) in medidas) {
            for (final (interactivo, compartir, donador) in [(true, null, false), (true, true, true), (false, true, true)]) {
              await t.pumpWidget(MaterialApp(
                theme: temaCaudal(),
                home: Scaffold(
                  body: FittedBox(
                    fit: BoxFit.contain,
                    alignment: Alignment.topLeft,
                    child: TarjetaAnual(
                      capitulo: cap,
                      r: r,
                      alto: alto,
                      donador: donador,
                      comunidad: com,
                      compartir: compartir,
                      interactivo: interactivo && alto > altoCuadrada,
                      margen: interactivo ? margen : EdgeInsets.zero,
                      extrasDonador: 6,
                    ),
                  ),
                ),
              ));
              final error = t.takeException();
              if (error != null) fallos.add('$cap a $alto (interactivo: $interactivo, donador: $donador): $error');
            }
          }
        }
        expect(fallos, isEmpty, reason: nombre);
        await t.pumpWidget(const SizedBox());
      });
    }
  });

  group('tarjetas para compartir', () {
    Future<Uint8List> pintar(WidgetTester t, String cap, double alto, {bool donador = true}) async {
      final llave = GlobalKey();
      await t.pumpWidget(MaterialApp(
        theme: temaCaudal(),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: llave,
              child: TarjetaAnual(
                  capitulo: cap,
                  r: r,
                  alto: alto,
                  donador: donador,
                  comunidad: const ComunidadAnual(
                      oyentes: 1240,
                      artistas: [PuestoComunidad(nombre: 'Artista 1', oyentes: 300), PuestoComunidad(nombre: 'Artista 2', oyentes: 260)],
                      puestos: [PuestoPropio(artista: 'Artista 1', top: 5)]),
                  compartir: true),
            ),
          ),
        ),
      ));
      await t.pump();
      expect(t.takeException(), isNull, reason: '$cap a $alto');
      final ro = llave.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      return (await t.runAsync(() => pngDeTarjeta(ro)))!;
    }

    testWidgets('historia 1080x1920 y cuadrada 1080x1080, todos los capítulos', (t) async {
      t.view.physicalSize = const Size(1200, 2000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Directory(_carpeta).createSync(recursive: true);
      for (final cap in capitulosDe(r, donador: true, comunidad: true)) {
        final historia = await pintar(t, cap, altoHistoria);
        expect(_tamPng(historia), (1080, 1920), reason: cap);
        final cuadrada = await pintar(t, cap, altoCuadrada);
        expect(_tamPng(cuadrada), (1080, 1080), reason: cap);
        File('$_carpeta\\historia_$cap.png').writeAsBytesSync(historia);
        File('$_carpeta\\cuadrada_$cap.png').writeAsBytesSync(cuadrada);
      }
      File('$_carpeta\\historia_portada_sin_donar.png').writeAsBytesSync(await pintar(t, 'portada', altoHistoria, donador: false));
    });
  });

  group('video', () {
    test('el guion reparte ~2,6 s por capítulo entre 15 y 30 s', () {
      expect(GuionVideoAnual.paraCapitulos(7).total, closeTo(18.2, 0.001));
      expect(GuionVideoAnual.paraCapitulos(3).total, closeTo(15, 0.001));
      expect(GuionVideoAnual.paraCapitulos(20).total, closeTo(30, 0.001));
      final g = GuionVideoAnual.paraCapitulos(7);
      expect(g.cuadrosPorCapitulo, 78);
      final lista = g.listaConcat([for (var i = 0; i < 7; i++) 'C:\\tmp\\cap $i.png']);
      expect(lista.split('\n').where((l) => l.startsWith('file')).length, 8);
      expect(lista, contains("file 'C:/tmp/cap 0.png'"));
      final a = g.argumentos(lista: 'l.txt', salida: 's.mp4');
      expect(a, containsAll(['libx264', '-an', 's.mp4']));
      expect(a.firstWhere((x) => x.contains('zoompan')), allOf(contains('s=1080x1920'), contains('format=yuv420p'), contains('mod(on,78)')));
    });

    const ffmpeg = r'C:\Users\USER\Caudal\escritorio\bin\ffmpeg.exe';
    const ffprobe = r'C:\Users\USER\Caudal\escritorio\bin\ffprobe.exe';
    final sinFfmpeg = !File(ffmpeg).existsSync() || !File(ffprobe).existsSync();
    test('un video corto de verdad con el ffmpeg de escritorio sale a 1080x1920', skip: sinFfmpeg ? 'sin ffmpeg de escritorio' : false, () async {
      final dir = Directory.systemTemp.createTempSync('anio_video_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final rutas = <String>[];
      for (final (i, color) in [img.ColorRgb8(11, 14, 20), img.ColorRgb8(34, 211, 238), img.ColorRgb8(244, 114, 182)].indexed) {
        final im = img.Image(width: 1080, height: 1920);
        img.fill(im, color: color);
        final f = File('${dir.path}\\cap_$i.png')..writeAsBytesSync(img.encodePng(im, level: 1));
        rutas.add(f.path);
      }
      const g = GuionVideoAnual(0.6, 3);
      final lista = File('${dir.path}\\lista.txt')..writeAsStringSync(g.listaConcat(rutas));
      final salida = '${dir.path}\\anio.mp4';
      final r1 = await Process.run(ffmpeg, g.argumentos(lista: lista.path, salida: salida));
      expect(r1.exitCode, 0, reason: '${r1.stderr}'.split('\n').reversed.take(4).join('\n'));
      expect(File(salida).existsSync(), isTrue);
      final r2 = await Process.run(
          ffprobe, ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height,codec_name,pix_fmt', '-of', 'csv=p=0', salida]);
      expect('${r2.stdout}'.trim(), 'h264,1080,1920,yuv420p');
    });
  });
}
