// Capturas REALES de pantallas de la app para «Todo lo que ofrece» de la web.
// Solo corre a mano, con la carpeta de salida:
//   $env:CAUDAL_CAPTURAS_WEB='C:\ruta'; flutter test test/web_capturas_funciones_test.dart
// Deja PNG a 2x: adn_pagina, compatibilidad y fiesta_qr. Los datos son los mismos de
// adn_musical_test, compatibilidad_test y fiesta_pagina_test.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/compatibilidad.dart';
import 'package:caudal/nucleo/fiesta.dart';
import 'package:caudal/nucleo/mixes.dart' show Escucha;
import 'package:caudal/ui/compatibilidad_ui.dart';
import 'package:caudal/ui/paginas/adn_musical_pagina.dart';
import 'package:caudal/ui/paginas/fiesta_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fiesta_test.dart' show BaseFalsa, ReproductorFalso;

const _fuentes = r'C:\Users\USER\FlutterSDK\flutter\bin\cache\artifacts\material_fonts';

Future<void> _cargarFuente(String familia, List<String> archivos) async {
  final f = FontLoader(familia);
  for (final a in archivos) {
    final archivo = File('$_fuentes${Platform.pathSeparator}$a');
    if (!archivo.existsSync()) return;
    f.addFont(Future.value(ByteData.view(Uint8List.fromList(archivo.readAsBytesSync()).buffer)));
  }
  await f.load();
}

final _ahora = DateTime(2026, 12, 5, 12);

Map<String, dynamic> _p(int n, String titulo, String artista, {int? anio}) => {
      'clave': 'yt:$n', 'video_id': 'id$n', 'titulo': titulo, 'artista': artista, 'duracion': 200, 'miniatura': '',
      'artistas': [
        {'id': 'UC$artista', 'nombre': artista}
      ],
      'anio': ?anio,
    };

Escucha _e(Map<String, dynamic> p, int dias, int hora) {
  final d = _ahora.subtract(Duration(days: dias));
  return Escucha(p, DateTime(d.year, d.month, d.day, hora));
}

List<Escucha> _historial() {
  final bad = _p(1, 'Tití Me Preguntó', 'Bad Bunny', anio: 2022);
  final karol = _p(2, 'Provenza', 'Karol G', anio: 2022);
  final queen = _p(3, 'Bohemian Rhapsody', 'Queen', anio: 1975);
  final luis = _p(4, 'La Incondicional', 'Luis Miguel', anio: 1989);
  return [
    for (var i = 1; i < 9; i++) ...[_e(bad, i, 22), _e(karol, i, 23)],
    _e(queen, 2, 9), _e(queen, 3, 9), _e(luis, 4, 15),
  ];
}

const _compat = {
  'permitido': true, 'motivo': null, 'porcentaje': 72, 'nivel': 'muy', //
  'partes': [
    {'clave': 'artistas', 'valor': 80}, {'clave': 'canciones', 'valor': 60}, //
    {'clave': 'generos', 'valor': 67}, {'clave': 'energia', 'valor': 90},
  ],
  'artistas_comunes': ['Karol G', 'Bad Bunny', 'Feid', 'Rauw'],
  'generos_comunes': ['Urbano', 'Pop'], 'canciones_comunes': 3,
  'canciones': [{'video_id': 'abc12345678', 'titulo': 'Tema'}],
  'energia': {'mia': 70, 'suya': 55},
};

Future<void> _guardar(WidgetTester t, GlobalKey clave, String salida, String nombre) async {
  final ro = clave.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = (await t.runAsync(() => ro.toImage(pixelRatio: 2)))!;
  final datos = (await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png)))!;
  File('$salida${Platform.pathSeparator}$nombre.png').writeAsBytesSync(datos.buffer.asUint8List());
}

void main() {
  final salida = Platform.environment['CAUDAL_CAPTURAS_WEB'];

  setUpAll(() async {
    await _cargarFuente('Roboto',
        ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf', 'roboto-italic.ttf']);
    await _cargarFuente('MaterialIcons', ['materialicons-regular.otf']);
  });

  Future<GlobalKey> montar(WidgetTester t, Widget hijo, {Size tam = const Size(390, 844)}) async {
    t.view.physicalSize = tam * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final clave = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: clave,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: temaCaudal(), home: hijo),
    ));
    return clave;
  }

  group('capturas de funciones para la web', skip: salida == null, () {
    setUpAll(() => Directory(salida!).createSync(recursive: true));
    tearDown(() => FiestaAnfitrion.activa.value = null);

    testWidgets('ADN musical', (t) async {
      final c = await montar(t, AdnMusicalPagina(historial: _historial(), ahora: _ahora), tam: const Size(390, 900));
      await t.pump(const Duration(milliseconds: 1500));
      expect(t.takeException(), isNull);
      await _guardar(t, c, salida!, 'adn_pagina');
    });

    testWidgets('compatibilidad', (t) async {
      final c = await montar(
          t,
          Scaffold(
              body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: TarjetaCompatibilidad(
                      otro: 'bea-id', nombre: 'Bea', cargar: () async => Compatibilidad.desde(_compat)))),
          tam: const Size(390, 700));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
      await _guardar(t, c, salida!, 'compatibilidad');
    });

    testWidgets('fiesta por QR', (t) async {
      final base = BaseFalsa();
      final rep = ReproductorFalso();
      final c = await montar(
          t,
          FiestaPagina(
              crear: (nombre, limite, {aprobar = false, ordenDj = false}) => FiestaAnfitrion.crear(
                  control: rep, nombre: nombre, limite: limite, llamar: base.llamar, conTiempoReal: false)),
          tam: const Size(390, 900));
      await t.pump();
      await _guardar(t, c, salida!, 'fiesta_crear');
      await t.runAsync(() async {
        await t.tap(find.text('Empezar la fiesta'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull);
      await _guardar(t, c, salida, 'fiesta_qr');
      await t.runAsync(() async => FiestaAnfitrion.activa.value?.cerrar());
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}
