// La pantalla de los Platos: en vertical (360×740, 412×915) y en horizontal (740×360, 915×412) sin
// desbordes y con todo lo tocable de al menos 44 dp; cargar, play, pestañas, efectos honestos, grabar y
// los avisos de la web y del motor del sistema. Motores de mentira (sin media_kit).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/onda_plato.dart';
import 'package:caudal/nucleo/que_suena.dart' show Grabador;
import 'package:caudal/nucleo/sampler_dj.dart';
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
  final filas = <String, Json>{};
  List<Json> gustan = [];
  @override
  Future<void> guardar(Json el) async => filas['${el['tipo']}|${el['id']}'] = Map<String, dynamic>.from(el);
  @override
  Future<void> olvidar(String tipo, String id) async => filas.remove('$tipo|$id');
  @override
  bool guardado(String tipo, String id) => filas.containsKey('$tipo|$id');
  @override
  Future<List<Json>> guardados([String? tipo]) async =>
      [for (final e in filas.entries) if (tipo == null || e.key.startsWith('$tipo|')) e.value];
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
late _MicroFalso _micro;

class _MicroFalso implements Grabador {
  bool grabando = false;
  @override
  Future<bool> permiso() async => true;
  @override
  Future<void> empezar() async => grabando = true;
  @override
  Future<(Uint8List, String)?> parar() async {
    grabando = false;
    const hz = 16000;
    final x = Float32List(hz);
    for (var i = 4000; i < 10000; i++) {
      x[i] = 0.4 * ((i ~/ 20).isEven ? 1 : -1);
    }
    return (wavMono16(x, hz: hz), 'audio/wav');
  }

  @override
  Future<void> soltar() async {}
}

/// Sonidos de fábrica cortitos para las pruebas (sintetizar los de verdad es lento en el reloj falso).
Future<List<Float32List>> _sonidosCortos() async =>
    [for (var i = 0; i < padsSampler; i++) Float32List.fromList([for (var k = 0; k < 2205; k++) 0.3 * ((k ~/ (10 + i)).isEven ? 1 : -1)])];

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
  _micro = _MicroFalso();
  final carpeta = Directory.systemTemp.createTempSync('caudal_platos_');
  addTearDown(() {
    try {
      carpeta.deleteSync(recursive: true);
    } catch (_) {}
  });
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
            carpetaSampler: () async => carpeta,
            sintetizar: _sonidosCortos,
            grabador: () => _micro,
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

/// Deja terminar lo que lee y escribe archivos de verdad (el reloj de la prueba es falso).
Future<void> _esperar(WidgetTester t, [int veces = 12]) async {
  for (var i = 0; i < veces; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await t.pump(const Duration(milliseconds: 20));
  }
}

/// Los avisos salen en fila: pasa los de antes hasta ver el que contiene [texto].
Future<Finder> _aviso(WidgetTester t, String texto) async {
  final f = find.textContaining(texto);
  for (var i = 0; i < 6 && f.evaluate().isEmpty; i++) {
    t.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first).removeCurrentSnackBar();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
  }
  return f;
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
  for (final nombre in ['_Perilla', '_FaderCanal', '_PadPunto', '_PadSampler', '_RuedaJog']) {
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
        _tocablesGrandes(t);
      }
      // el centro de la mesa: ruedas y sampler, también sin desbordes y con lo tocable de 44 dp
      for (final modo in ['Ruedas', 'Sampler', 'Mezcla']) {
        await t.ensureVisible(find.byTooltip(modo));
        await t.tap(find.byTooltip(modo));
        await _esperar(t);
        expect(t.takeException(), isNull, reason: 'modo $modo');
        _tocablesGrandes(t);
      }
    }, timeout: const Timeout(Duration(seconds: 60)));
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
    await t.tap(find.byTooltip('Más'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cómo se usa'));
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

  testWidgets('pads: 8 por plato, guardar, saltar, mantener borra y repone, Q, editar color; viajan como «puntos_dj»',
      (t) async {
    await _montar(t);
    await _cargar(t, 'A', 'Canción 1');
    await t.tap(find.byTooltip('Puntos').first);
    await t.pump();
    final pads = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_PadPunto');
    expect(pads, findsNWidgets(8));
    await t.tap(find.bySemanticsLabel(RegExp(r'^Pad 3 vacío')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    final fila = _col.filas['puntos_dj|yt:id1']!;
    expect((fila['puntos'] as List).length, 8);
    expect((fila['puntos'] as List)[2], isNotNull);
    // mantener uno lleno lo borra (y la fila desaparece al quedar sin pads); mantener el vacío lo repone
    await t.longPress(find.bySemanticsLabel(RegExp(r'^Pad 3 en ')));
    await t.pump();
    expect(find.text('Pad 3 borrado.'), findsOneWidget);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(_col.filas.containsKey('puntos_dj|yt:id1'), isFalse);
    await t.longPress(find.bySemanticsLabel(RegExp(r'^Pad 3 vacío: toca para guardarlo aquí, mantén para reponer')));
    await t.pump();
    expect(find.bySemanticsLabel(RegExp(r'^Pad 3 en ')), findsOneWidget);
    // Q se apaga y se enciende
    await t.tap(find.bySemanticsLabel(RegExp(r'^Saltos al pulso encendido')).first);
    await t.pump();
    expect(find.bySemanticsLabel(RegExp(r'^Saltos al pulso apagado')), findsOneWidget);
    // editar: color propio del pad 3
    await t.tap(find.bySemanticsLabel(RegExp(r'^Editar los pads del plato A')));
    await t.pumpAndSettle();
    expect(find.text('Pads del plato A'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Color del pad 3').at(6));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect((_col.filas['puntos_dj|yt:id1']!['colores'] as List)[2], isNotNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('los pads guardados (también los que llegan de la PC) se cargan con la canción', (t) async {
    await _montar(t);
    _col.filas['puntos_dj|yt:id2'] = {'tipo': 'puntos_dj', 'id': 'yt:id2', 'puntos': [null, null, null, null, null, null, null, 42.5]};
    await t.tap(find.text('Plato B'));
    await t.pumpAndSettle();
    await t.tap(find.text('Tus me gusta'));
    await t.pumpAndSettle();
    await t.tap(find.text('Canción 2').last);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Puntos').last);
    await t.pump();
    expect(find.bySemanticsLabel(RegExp(r'^Pad 8 en 0:42,5')), findsOneWidget);
  });

  testWidgets('ruedas: en pausa girar mueve la canción; sonando empuja y al soltar vuelve', (t) async {
    await _montar(t);
    await _cargar(t, 'A', 'Canción 1');
    await t.tap(find.byTooltip('Ruedas'));
    await t.pump();
    final rueda = find.bySemanticsLabel(RegExp(r'^Rueda del plato A'));
    expect(rueda, findsOneWidget);
    final m = _motores.single;
    final saltosAntes = m.saltos.length;
    final c = t.getCenter(rueda);
    final g = await t.startGesture(c + const Offset(0, -50));
    for (var k = 1; k <= 8; k++) {
      final a = -pi / 2 + k * pi / 16;
      await g.moveTo(c + Offset(cos(a), sin(a)) * 50);
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await t.pump();
    expect(m.saltos.length, greaterThan(saltosAntes), reason: 'en pausa la rueda mueve la canción');
    expect(m.saltos.last, greaterThan(0.1), reason: 'a la derecha, hacia delante');
    await t.tap(find.byIcon(Icons.play_arrow_rounded).first);
    await t.pump(const Duration(milliseconds: 50));
    final g2 = await t.startGesture(c + const Offset(0, -50));
    for (var k = 1; k <= 6; k++) {
      final a = -pi / 2 + k * pi / 12;
      await g2.moveTo(c + Offset(cos(a), sin(a)) * 50);
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(m.velocidades.last, greaterThan(1), reason: 'sonando, girar a la derecha empuja');
    await g2.up();
    await t.pump();
    expect(m.velocidades.last, 1);
  });

  testWidgets('sampler: motores aparte, suena al tocar, «Al compás» y un sonido propio grabado', (t) async {
    await _montar(t);
    await _cargar(t, 'A', 'Canción 1');
    final motoresPlatos = _motores.length;
    await t.tap(find.byTooltip('Sampler'));
    for (var i = 0; i < 400 && _motores.length < motoresPlatos + vocesSampler; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 50));
    }
    await _esperar(t, 4);
    expect(_motores.length, motoresPlatos + vocesSampler,
        reason: 'el sampler suena con sus propios motores: ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].join(' | ')}');
    final voces = _motores.sublist(motoresPlatos);
    expect(voces.every((v) => v.abierto!.contains('banco_')), isTrue);
    expect(find.text('Bocina'), findsOneWidget);
    expect(find.text('Scratch'), findsOneWidget);
    await t.tap(find.bySemanticsLabel(RegExp(r'^Sonido Bocina')));
    await t.pump();
    expect(voces[0].sonando, isTrue);
    expect(_motores.first.sonando, isFalse, reason: 'el plato no se toca');
    await t.tap(find.bySemanticsLabel(RegExp(r'^Al compás')));
    await t.pump();
    expect(find.textContaining('ahora no suena nada con ritmo'), findsOneWidget);
    expect(_col.estados['platos_sampler'], containsPair('al_compas', true));
    // mantener el pad abre la hoja: grabar con el micrófono
    await t.longPress(find.bySemanticsLabel(RegExp(r'^Sonido ¡Eeey!')));
    await t.pumpAndSettle();
    expect(find.text('Pad 2 del sampler'), findsOneWidget);
    final boton = find.bySemanticsLabel(RegExp(r'^Mantén pulsado para grabar'));
    final g = await t.startGesture(t.getCenter(boton));
    await t.pump(const Duration(milliseconds: 700));
    expect(_micro.grabando, isTrue);
    await g.up();
    await _esperar(t, 20);
    await t.pumpAndSettle();
    await _esperar(t);
    expect(find.text('Mi sonido 2'), findsOneWidget);
    final propios = (_col.estados['platos_sampler'] as Map)['propios'] as List;
    expect(File((propios[1] as Map)['archivo'] as String).existsSync(), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('modo práctica: propone dos canciones, SYNC apagado y al terminar pronto pide más tiempo', (t) async {
    await _montar(t);
    await t.tap(find.byTooltip('Más'));
    await t.pumpAndSettle();
    await t.tap(find.text('Modo práctica'));
    await _esperar(t);
    await t.pumpAndSettle();
    expect(find.textContaining('Práctica sin SYNC'), findsOneWidget);
    expect(find.text('Canción 1'), findsOneWidget);
    expect(find.text('Canción 2'), findsOneWidget);
    await t.tap(find.text('SYNC').last);
    await t.pump();
    expect(await _aviso(t, 'se mezcla a oído'), findsOneWidget);
    await t.tap(find.text('Terminar'));
    await t.pump();
    expect(await _aviso(t, 'Hacen falta al menos 20 s'), findsOneWidget);
    expect(find.textContaining('Práctica sin SYNC'), findsNothing);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('el set grabado se puede sacar como historia (canción que más se oye y desde dónde)', (t) async {
    await _montar(t);
    await _cargar(t, 'A', 'Canción 1');
    await t.tap(find.byIcon(Icons.play_arrow_rounded).first);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.text('Grabar'));
    await t.pump(const Duration(milliseconds: 50));
    _reloj.t = 40;
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byTooltip('Terminar la grabación'));
    await t.pump(const Duration(milliseconds: 400));
    await t.ensureVisible(find.text('Sacar 15 s como historia'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Sacar 15 s como historia'));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Tu set como historia'), findsOneWidget);
    expect(find.textContaining('desde el 0:00 de la canción'), findsOneWidget);
    await t.ensureVisible(find.text('Seguir con la historia'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Seguir con la historia'));
    await t.pump();
    expect(await _aviso(t, 'Entra con tu cuenta'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('el botón «¿Qué sigue?» está en la barra y sin canción lo explica', (t) async {
    await _montar(t);
    await t.tap(find.byTooltip('¿Qué sigue?'));
    await t.pump();
    expect(find.textContaining('Carga una canción en un plato'), findsOneWidget);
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
      Future<void> foto(String sufijo) => t.runAsync(() async {
            final ro = _llave.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final img = await ro.toImage(pixelRatio: 2.0);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            File('$carpeta/platos_$nombre$sufijo.png').writeAsBytesSync(bytes!.buffer.asUint8List());
          });
      await foto('');
      // pads (algunos guardados, uno con color propio), sampler y ruedas
      await t.tap(find.byTooltip('Puntos').first);
      await t.pump();
      for (final (i, s) in [(0, 2.1), (2, 4.6), (3, 8.1), (5, 10.1)]) {
        await t.tap(find.bySemanticsLabel(RegExp('^Pad ${i + 1} vacío')));
        _reloj.t = 7.3 + s;
        await t.pump(const Duration(milliseconds: 30));
      }
      await t.ensureVisible(find.byTooltip('Sampler'));
      await t.tap(find.byTooltip('Sampler'));
      await _esperar(t);
      await foto('_pads_sampler');
      await t.tap(find.byTooltip('Ruedas'));
      await t.pump(const Duration(milliseconds: 300));
      await foto('_ruedas');
      expect(t.takeException(), isNull);
    }, timeout: const Timeout(Duration(seconds: 120)));
  }

  testWidgets('el Mezclador tiene el acceso a los Platos', (t) async {
    await _montar(t, pagina: const MezcladorPagina());
    expect(find.byTooltip('Platos: mezclar a mano'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });
}
