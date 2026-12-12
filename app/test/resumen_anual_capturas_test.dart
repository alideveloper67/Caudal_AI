// Capturas de «Tu año en Caudal» para revisarlo a ojo: la página de verdad ([ResumenAnualPagina]) capítulo a
// capítulo en dos teléfonos, y las tarjetas exportadas (historia 9:16 y cuadrada). Con Roboto de verdad y
// portadas de colores, con un año con artistas reales (así sale también el género).
// Solo escribe archivos si se define CAPTURAS (carpeta); sin eso solo comprueba que no hay errores:
//   $env:CAPTURAS='C:\Users\USER\Caudal\capturas\anual'; flutter test --no-pub test/resumen_anual_capturas_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/mixes.dart';
import 'package:caudal/nucleo/resumen_anual.dart';
import 'package:caudal/nucleo/resumen_comunidad.dart';
import 'package:caudal/ui/paginas/resumen_anual_capitulos.dart';
import 'package:caudal/ui/paginas/resumen_anual_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

const _material = r'C:\Users\USER\FlutterSDK\flutter\bin\cache\artifacts\material_fonts';

Future<void> _fuente(String familia, List<String> archivos) async {
  final f = FontLoader(familia);
  for (final a in archivos) {
    final archivo = File('$_material${Platform.pathSeparator}$a');
    if (!archivo.existsSync()) return;
    f.addFont(Future.value(ByteData.view(Uint8List.fromList(archivo.readAsBytesSync()).buffer)));
  }
  await f.load();
}

ThemeData _temaConRoboto() {
  final t = temaCaudal();
  // los botones con borde traen su propio estilo de texto (sin familia): en las pruebas saldría con cuadritos
  const roboto = TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w700);
  return t.copyWith(
    textTheme: t.textTheme.apply(fontFamily: 'Roboto'),
    primaryTextTheme: t.primaryTextTheme.apply(fontFamily: 'Roboto'),
    outlinedButtonTheme:
        OutlinedButtonThemeData(style: t.outlinedButtonTheme.style?.copyWith(textStyle: const WidgetStatePropertyAll(roboto))),
    textButtonTheme: TextButtonThemeData(style: t.textButtonTheme.style?.copyWith(textStyle: const WidgetStatePropertyAll(roboto))),
  );
}

/// Portadas de mentira (degradados) en una carpeta temporal.
final _portadas = <String>[];
void _crearPortadas() {
  final dir = Directory.systemTemp.createTempSync('anio_portadas_');
  const colores = [
    (0xFF3B0A45, 0xFFE94560),
    (0xFF0F3460, 0xFF16C79A),
    (0xFF2C061F, 0xFFF8B400),
    (0xFF1B1B2F, 0xFF4ECCA3),
    (0xFF5C2A9D, 0xFFF5A3C7),
    (0xFF0B3D2E, 0xFFB8F1B0),
    (0xFF3D0C02, 0xFFFF7B54),
    (0xFF1A1A40, 0xFF7A0BC0),
  ];
  for (final (i, (a, b)) in colores.indexed) {
    final im = img.Image(width: 160, height: 160);
    for (var y = 0; y < 160; y++) {
      for (var x = 0; x < 160; x++) {
        final f = (x + y) / 318;
        int canal(int sh) => (((a >> sh) & 0xFF) * (1 - f) + ((b >> sh) & 0xFF) * f).round();
        im.setPixelRgb(x, y, canal(16), canal(8), canal(0));
      }
    }
    // un círculo claro, como un disco
    img.fillCircle(im, x: 80 + (i % 3 - 1) * 30, y: 80 + (i % 2) * 20, radius: 34, color: img.ColorRgba8(255, 255, 255, 70));
    final f = File('${dir.path}${Platform.pathSeparator}p$i.png')..writeAsBytesSync(img.encodePng(im));
    _portadas.add(f.path);
  }
}

Escucha _e(String titulo, String artista, DateTime f, int i, {int dur = 210}) => Escucha({
      'clave': 'yt:$titulo',
      'video_id': 'v${titulo.hashCode}',
      'titulo': titulo,
      'artista': artista,
      'artistas': [
        {'id': 'id_$artista', 'nombre': artista}
      ],
      'duracion': dur,
      'miniatura': _portadas.isEmpty ? '' : _portadas[i % _portadas.length],
    }, f);

const _canciones = [
  ('Tití me preguntó', 'Bad Bunny'),
  ('Provenza', 'Karol G'),
  ('Ojitos lindos', 'Bad Bunny'),
  ('Motivo', 'Grupo 5'),
  ('Vivir mi vida', 'Marc Anthony'),
  ('Lamento boliviano', 'Enanitos Verdes'),
  ('Te quiero, te extraño', 'Corazón Serrano'),
  ('Amor de mis amores', 'Agua Marina'),
  ('Me porto bonito', 'Bad Bunny'),
  ('Bichota', 'Karol G'),
  ('De música ligera', 'Soda Stereo'),
  ('Propuesta indecente', 'Romeo Santos'),
];

List<Escucha> _historial() => [
      _e('Canción del año pasado', 'Viejo Conocido', DateTime(2025, 8, 1, 10), 0),
      for (var i = 0; i < 420; i++)
        () {
          // reparto desigual: las primeras suenan mucho más
          final k = (i * i * 7 + i * 3) % 97;
          final j = k < 30 ? 0 : k < 50 ? 1 : k < 62 ? 2 : k < 70 ? 3 : k < 77 ? 4 : k < 83 ? 5 : 6 + k % 6;
          final (titulo, artista) = _canciones[j];
          final noche = i % 3 != 0;
          return _e(titulo, artista, DateTime(2026, 1 + (i * 5) % 11, 1 + (i * 7) % 27, noche ? 21 + i % 3 : 9 + i % 8), j);
        }(),
      for (var i = 0; i < 7; i++) _e('Tití me preguntó', 'Bad Bunny', DateTime(2026, 4, 2, 10 + i), 0),
      _e('Llorando se fue', 'Los Kjarkas', DateTime(2026, 2, 14, 23), 7),
      _e('Fiesta en la playa', 'Grupo 5', DateTime(2026, 7, 4, 22), 3),
    ];

final _ahora = DateTime(2026, 12, 10);

Future<dynamic> _nube(String f, Map<String, dynamic> p) async => switch (f) {
      'resumen_comunidad_top' => {
          'suficiente': true,
          'oyentes': 12480,
          'artistas': [
            for (final (i, n) in ['Bad Bunny', 'Karol G', 'Grupo 5', 'Peso Pluma', 'Shakira'].indexed) {'nombre': n, 'oyentes': 5200 - i * 640}
          ],
          'canciones': [
            {'titulo': 'Tema', 'artista': 'X', 'oyentes': 40}
          ],
        },
      'resumen_comunidad_mis_puestos' => [
          {'artista': 'Bad Bunny', 'top': 5, 'oyentes': 5200}
        ],
      _ => {'ok': true},
    };

void main() {
  final carpeta = Platform.environment['CAPTURAS'];

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
    await _fuente('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']);
    await _fuente('FlutterTest', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']);
    await _fuente('MaterialIcons', ['materialicons-regular.otf']);
    _crearPortadas();
    if (carpeta != null) Directory(carpeta).createSync(recursive: true);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> guardar(WidgetTester t, GlobalKey clave, String nombre, {double escala = 2}) async {
    if (carpeta == null) return;
    await t.runAsync(() async {
      final ro = clave.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final imagen = await ro.toImage(pixelRatio: escala);
      final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
      File('$carpeta${Platform.pathSeparator}$nombre.png').writeAsBytesSync(datos!.buffer.asUint8List());
    });
  }

  /// Deja que las portadas (archivos) se lean y se pinten.
  Future<void> esperarImagenes(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  test('el año de las capturas trae género', () {
    final r = ResumenAnual.calcular(_historial(), anio: 2026, ahora: _ahora);
    expect(r.suficiente, isTrue);
    expect(generoDelAnio(r), isNotNull);
  });

  for (final (nombre, tam) in [('412x915', Size(412, 915)), ('360x640', Size(360, 640))]) {
    testWidgets('la historia en un teléfono de $nombre', (t) async {
      t.view.physicalSize = tam * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final clave = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
        key: clave,
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _temaConRoboto(),
            home: ResumenAnualPagina(historial: _historial(), ahora: _ahora, donador: true, llamadaComunidad: _nube)),
      ));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      final r = ResumenAnual.calcular(_historial(), anio: 2026, ahora: _ahora);
      final caps = capitulosDe(r, donador: true, comunidad: true);
      for (var i = 0; i < caps.length; i++) {
        final cap = t.widget<TarjetaAnual>(find.byType(TarjetaAnual)).capitulo;
        expect(cap, caps[i]);
        await t.pump(const Duration(milliseconds: 2500)); // que termine de entrar
        await esperarImagenes(t);
        expect(t.takeException(), isNull, reason: '$cap a $nombre');
        await guardar(t, clave, '${nombre}_${(i + 1).toString().padLeft(2, '0')}_$cap');
        await t.tapAt(Offset(tam.width * 0.85, tam.height * 0.12));
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 12));
    });
  }

  testWidgets('las tarjetas exportadas (historia y cuadrada)', (t) async {
    t.view.physicalSize = const Size(400, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final r = ResumenAnual.calcular(_historial(), anio: 2026, ahora: _ahora);
    const com = ComunidadAnual(
        oyentes: 12480,
        artistas: [PuestoComunidad(nombre: 'Bad Bunny', oyentes: 5200), PuestoComunidad(nombre: 'Karol G', oyentes: 4560)],
        puestos: [PuestoPropio(artista: 'Bad Bunny', top: 5)]);
    for (final cap in capitulosDe(r, donador: true, comunidad: true)) {
      for (final (tipo, alto) in [('historia', altoHistoria), ('cuadrada', altoCuadrada)]) {
        final clave = GlobalKey();
        await t.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _temaConRoboto(),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                  key: clave, child: TarjetaAnual(capitulo: cap, r: r, alto: alto, donador: cap == 'cierre', comunidad: com, compartir: true)),
            ),
          ),
        ));
        await esperarImagenes(t);
        expect(t.takeException(), isNull, reason: '$cap $tipo');
        if (cap == 'cierre' || tipo == 'historia' && const {'portada', 'canciones', 'artistas'}.contains(cap) || tipo == 'cuadrada') {
          await guardar(t, clave, 'exportada_${tipo}_$cap', escala: 1.5);
        }
      }
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
  });
}
