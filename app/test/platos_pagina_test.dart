// La pantalla de los Platos: en vertical (360×740, 412×915) y en horizontal (740×360, 915×412) sin
// desbordes y con todo lo tocable de al menos 44 dp; cargar, play, pestañas, efectos honestos, grabar y
// los avisos de la web y del motor del sistema. Motores de mentira (sin media_kit).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/onda_plato.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/motor_eleccion.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/mezclador_pagina.dart';
import 'package:caudal/ui/paginas/platos_pagina.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platos_test.dart' show MotorFalso, Reloj, analisis, pista;

class _ReproductorFalso extends ChangeNotifier implements Reproductor {
  @override
  Json? actual;
  @override
  List<Json> proximas = [];
  @override
  List<Json> get siguientesDeContexto => [];
  @override
  bool get puedeEstirarTiempo => true;
  @override
  bool get puedeFiltrar => true;
  @override
  bool get puedeEco => false;
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ColeccionFalsa extends ChangeNotifier implements Coleccion {
  final estados = <String, Object?>{};
  List<Json> gustan = [];
  @override
  Future<dynamic> estado(String clave) async => estados[clave];
  @override
  Future<void> guardarEstado(String clave, Object? valor) async => estados[clave] = valor;
  @override
  Future<List<Json>> listaMeGusta() async => gustan;
  @override
  Future<List<Json>> listas() async => [];
  @override
  bool meGusta(String? clave) => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StreamsFalsos implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DescargasFalsas extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _llave = GlobalKey();
var _conFuente = false;
late _ColeccionFalsa _col;
late List<MotorFalso> _motores;
late Reloj _reloj;

OndaPlato _ondaFalsa() {
  final x = [for (var i = 0; i < 11025 * 20; i++) (i % 5512 < 400 ? 0.8 : 0.1) * ((i % 7) - 3) / 3];
  return ondaDeMuestras(x, 11025);
}

Future<void> _montar(WidgetTester t, {Size tamano = const Size(360, 740), Widget? pagina}) async {
  SharedPreferences.setMockInitialValues({});
  _col = _ColeccionFalsa()
    ..gustan = [pista(1), pista(2)]
    ..estados['ritmo_cache'] = {'yt:id1': analisis(120).aJson(), 'yt:id2': analisis(126).aJson()};
  _motores = [];
  _reloj = Reloj();
  final s = Servicios(
    cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
    ajustes: await Ajustes.cargar('prueba'),
    coleccion: _col,
    reproductor: _ReproductorFalso(),
    streams: _StreamsFalsos(),
    descargas: _DescargasFalsas(),
    cerrarSesion: () async {},
  );
  t.view.physicalSize = tamano * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final onda = _ondaFalsa();
  final tema = temaCaudal().copyWith(splashFactory: NoSplash.splashFactory);
  await t.pumpWidget(RepaintBoundary(
    key: _llave,
    child: Caudal(
    s: s,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _conFuente ? tema.copyWith(textTheme: tema.textTheme.apply(fontFamily: 'Seg')) : tema,
      scaffoldMessengerKey: s.mensajero,
      home: pagina ??
          PlatosPagina(
            crearMotor: () {
              final m = MotorFalso();
              _motores.add(m);
              return m;
            },
            cargarOnda: (_) async => onda,
            origenDe: (p) async => '/musica/${p['video_id']}.m4a',
            buscar: (texto) async => [pista(7)],
            vigilar: false,
            reloj: _reloj.call,
          ),
    ),
  )));
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _cargar(WidgetTester t, String plato, String cancion) async {
  await t.tap(find.text('Plato $plato'));
  await t.pumpAndSettle();
  await t.tap(find.text('Tus me gusta'));
  await t.pumpAndSettle();
  await t.tap(find.text(cancion).last);
  await t.pumpAndSettle();
}

/// Todo lo tocable de la mesa (botones, pads, perillas, faders) mide al menos 44 dp.
void _tocablesGrandes(WidgetTester t) {
  final cajas = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Caja');
  expect(cajas, findsWidgets);
  for (final e in cajas.evaluate()) {
    final s = t.getSize(find.byWidget(e.widget));
    expect(s.height, greaterThanOrEqualTo(44), reason: 'botón de ${s.height} dp de alto');
    expect(s.width, greaterThanOrEqualTo(44), reason: 'botón de ${s.width} dp de ancho');
  }
  for (final nombre in ['_Perilla', '_FaderCanal']) {
    for (final e in find.byWidgetPredicate((w) => w.runtimeType.toString() == nombre).evaluate()) {
      final s = t.getSize(find.byWidget(e.widget));
      expect(min2(s), greaterThanOrEqualTo(44), reason: '$nombre de $s');
    }
  }
}

double min2(Size s) => s.width < s.height ? s.width : s.height;

void main() {
  for (final (nombre, tamano) in const [
    ('vertical 360×740', Size(360, 740)),
    ('vertical 412×915', Size(412, 915)),
    ('horizontal 740×360', Size(740, 360)),
    ('horizontal 915×412', Size(915, 412)),
  ]) {
    testWidgets('$nombre: dos platos y la mesa, sin desbordes y con botones de 44 dp', (t) async {
      await _montar(t, tamano: tamano);
      expect(t.takeException(), isNull);
      expect(find.text('Plato A'), findsOneWidget);
      expect(find.text('Plato B'), findsOneWidget);
      expect(find.text('CUE'), findsNWidgets(2));
      expect(find.text('Graves'), findsNWidgets(2));
      expect(find.text('Filtro'), findsNWidgets(2));
      expect(find.text('Suave'), findsOneWidget);
      _tocablesGrandes(t);
      final a = t.getTopLeft(find.text('Plato A')), b = t.getTopLeft(find.text('Plato B'));
      if (tamano.width > tamano.height) {
        expect(b.dx, greaterThan(a.dx + 200), reason: 'en horizontal, uno al lado del otro');
      } else {
        expect(b.dy, greaterThan(a.dy + 200), reason: 'en vertical, uno encima del otro');
        // en 360×740 todo entra sin tener que desplazar
        expect(t.getBottomLeft(find.text('CUE').last).dy, lessThan(tamano.height));
      }
      // con dos canciones cargadas y sonando sigue sin desbordarse (títulos largos incluidos)
      _col.gustan = [
        {...pista(1), 'titulo': 'Una canción con un título larguísimo que no cabe en ningún lado'},
        pista(2),
      ];
      await _cargar(t, 'A', 'Una canción con un título larguísimo que no cabe en ningún lado');
      await _cargar(t, 'B', 'Canción 2');
      await t.tap(find.byIcon(Icons.play_arrow_rounded).first);
      await t.pump(const Duration(milliseconds: 100));
      _reloj.t = 3;
      await t.pump(const Duration(milliseconds: 100));
      for (final pestana in ['Tempo', 'Bucle', 'Puntos', 'Efectos']) {
        await t.tap(find.byTooltip(pestana).first);
        await t.pump(const Duration(milliseconds: 100));
        await t.tap(find.byTooltip(pestana).last);
        await t.pump(const Duration(milliseconds: 100));
        expect(t.takeException(), isNull, reason: 'pestaña $pestana');
      }
      _tocablesGrandes(t);
    });
  }

  testWidgets('cargar desde Tus me gusta: abre en el motor, con BPM, tono y onda; play suena', (t) async {
    await _montar(t);
    await _cargar(t, 'A', 'Canción 1');
    expect(_motores.single.abierto, '/musica/id1.m4a');
    expect(find.text('Canción 1'), findsOneWidget);
    expect(find.text('120.0'), findsOneWidget);
    expect(find.textContaining('8A'), findsOneWidget);
    await t.tap(find.byIcon(Icons.play_arrow_rounded).first);
    await t.pump(const Duration(milliseconds: 50));
    expect(_motores.single.sonando, isTrue);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    await t.pump(const Duration(milliseconds: 200));
    expect(t.takeException(), isNull);
  });

  testWidgets('buscar una canción para cargarla', (t) async {
    await _montar(t);
    await t.tap(find.text('Plato B'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Buscar'));
    await t.tap(find.text('Buscar'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'algo');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    await t.tap(find.text('Canción 7'));
    await t.pumpAndSettle();
    expect(_motores.single.abierto, '/musica/id7.m4a');
    expect(find.text('Canción 7'), findsOneWidget);
  });

  testWidgets('Efectos: solo los que funcionan en el teléfono; la ayuda dice cuáles son de la PC', (t) async {
    await _montar(t);
    await t.tap(find.byTooltip('Efectos').first);
    await t.pump();
    for (final fx in ['Corte', 'Barrido', 'Freno', 'Repetir']) {
      expect(find.text(fx), findsOneWidget);
    }
    expect(find.text('Eco'), findsNothing);
    await t.tap(find.byTooltip('Cómo se usa'));
    await t.pumpAndSettle();
    final pc = find.textContaining('El eco y el giro hacia atrás necesitan filtros que el teléfono no tiene');
    await t.scrollUntilVisible(pc, 200, scrollable: find.byType(Scrollable).last);
    expect(pc, findsOneWidget);
  });

  testWidgets('pestaña Bucle: ½ y ×2 cambian el largo', (t) async {
    await _montar(t);
    await _cargar(t, 'A', 'Canción 1');
    await t.tap(find.byTooltip('Bucle').first);
    await t.pump();
    expect(find.text('4 pulsos'), findsOneWidget);
    await t.tap(find.text('×2').first);
    await t.pump();
    expect(find.text('8 pulsos'), findsOneWidget);
    await t.tap(find.text('½').first);
    await t.tap(find.text('½').first);
    await t.tap(find.text('½').first);
    await t.pump();
    expect(find.text('1 pulso'), findsOneWidget);
    await t.tap(find.text('Bucle').first);
    await t.pump();
    expect(_motores.single.props['ab-loop-a'], isNot('no'));
    expect(find.text('Salir'), findsOneWidget);
  });

  testWidgets('grabar: al terminar enseña el set con su lista de temas y ofrece crear el archivo', (t) async {
    await _montar(t);
    await t.tap(find.text('Grabar'));
    await t.pump();
    expect(find.textContaining('Carga al menos una canción'), findsOneWidget);
    await _cargar(t, 'A', 'Canción 1');
    await t.tap(find.byIcon(Icons.play_arrow_rounded).first);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.text('Grabar'));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('00:00'), findsOneWidget);
    _reloj.t = 65;
    await t.pump(const Duration(seconds: 1));
    expect(find.text('01:05'), findsOneWidget);
    await t.tap(find.byTooltip('Terminar la grabación'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Tu set'), findsOneWidget);
    expect(find.text('Artista 1 – Canción 1'), findsOneWidget);
    expect(find.text('Crear el archivo'), findsOneWidget);
    expect(find.text('M4A (AAC)'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('en la web: explica que los Platos son para la app', (t) async {
    await _montar(t, pagina: const PlatosPagina(soloWeb: true));
    expect(find.text('Los Platos son para la app'), findsOneWidget);
    expect(find.text('CUE'), findsNothing);
  });

  testWidgets('con el motor del sistema: explica cómo poner el de Caudal', (t) async {
    final antes = EleccionMotor.actual;
    EleccionMotor.actual = MotorSonido.android;
    addTearDown(() => EleccionMotor.actual = antes);
    await _montar(t, pagina: const PlatosPagina());
    expect(find.text('Los Platos necesitan el motor de Caudal'), findsOneWidget);
    expect(find.textContaining('Ajustes › Motor de sonido'), findsOneWidget);
  });

  // Capturas para revisar a ojo (solo con CAPTURAS=<carpeta>): dos canciones, una sonando, con bucle,
  // SYNC y algo de ecualizador.
  final carpeta = Platform.environment['CAPTURAS'];
  for (final (nombre, tamano) in const [('360x740', Size(360, 740)), ('740x360', Size(740, 360)), ('412x915', Size(412, 915))]) {
    testWidgets('captura $nombre', (t) async {
      if (carpeta == null) return;
      await t.runAsync(() async {
        ByteData leer(String r) => ByteData.view(File(r).readAsBytesSync().buffer);
        await (FontLoader('Seg')
              ..addFont(Future.value(leer('C:/Windows/Fonts/segoeui.ttf')))
              ..addFont(Future.value(leer('C:/Windows/Fonts/segoeuib.ttf'))))
            .load();
        await (FontLoader('MaterialIcons')
              ..addFont(Future.value(
                  leer('C:/Users/USER/FlutterSDK/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'))))
            .load();
      });
      _conFuente = true;
      addTearDown(() => _conFuente = false);
      Directory(carpeta).createSync(recursive: true);
      await _montar(t, tamano: tamano);
      await _cargar(t, 'A', 'Canción 1');
      await _cargar(t, 'B', 'Canción 2');
      await t.tap(find.byIcon(Icons.play_arrow_rounded).first);
      await t.pump(const Duration(milliseconds: 50));
      _reloj.t = 7.3;
      await t.tap(find.byTooltip('Bucle').first);
      await t.pump();
      await t.tap(find.text('Bucle').first);
      await t.pump();
      await t.tap(find.byTooltip('Efectos').last);
      await t.pump(const Duration(milliseconds: 300));
      await t.runAsync(() async {
        final ro = _llave.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await ro.toImage(pixelRatio: 2.0);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$carpeta/platos_$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
      expect(t.takeException(), isNull);
    }, timeout: const Timeout(Duration(seconds: 90)));
  }

  testWidgets('el Mezclador tiene el acceso a los Platos', (t) async {
    await _montar(t, pagina: const MezcladorPagina());
    expect(find.byTooltip('Platos: mezclar a mano'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });
}
