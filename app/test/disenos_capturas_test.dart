// Capturas de los diseños de historias y notas para revisarlas a ojo. Solo escribe archivos si se
// define CAPTURAS (carpeta); sin eso solo comprueba que todo se dibuja sin errores.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:caudal/nucleo/coleccion.dart' show PortadasMem;
import 'package:caudal/nucleo/disenos.dart';
import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/ui/paginas/historias_ui.dart';
import 'package:caudal/ui/paginas/notas_disenos.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart';
import 'package:caudal/ui/reproductor/paleta_portada.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _fuente(String familia, String ruta) async {
  final f = FontLoader(familia)..addFont(File(ruta).readAsBytes().then((b) => ByteData.view(b.buffer)));
  await f.load();
}

Future<void> _fuentes() async {
  await _fuente('Seg', 'C:/Windows/Fonts/segoeuib.ttf');
  await _fuente('Emoji', 'C:/Windows/Fonts/seguiemj.ttf');
  await _fuente('MaterialIcons', 'C:/Users/USER/FlutterSDK/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  for (final (familia, archivo) in [
    ('DMSerifDisplay', 'assets/fuentes/DMSerifDisplay-Regular.ttf'),
    ('Pacifico', 'assets/fuentes/Pacifico-Regular.ttf'),
    ('Righteous', 'assets/fuentes/Righteous-Regular.ttf'),
    ('BebasNeue', 'assets/fuentes/BebasNeue-Regular.ttf'),
    ('Poppins', 'assets/fuentes/Poppins-ExtraBold.ttf'),
    ('CaveatBrush', 'assets/fuentes_extra/CaveatBrush-Regular.ttf'),
    ('PermanentMarker', 'assets/fuentes_extra/PermanentMarker-Regular.ttf'),
    ('AbrilFatface', 'assets/fuentes_extra/AbrilFatface-Regular.ttf'),
    ('Audiowide', 'assets/fuentes_extra/Audiowide-Regular.ttf'),
  ]) {
    await _fuente(familia, archivo);
  }
}

/// Una carátula de mentira (un atardecer con sol y franjas) para ver los diseños con imagen.
Future<void> _caratula() async {
  const lado = 480.0;
  final grabadora = ui.PictureRecorder();
  final c = Canvas(grabadora);
  const r = Rect.fromLTWH(0, 0, lado, lado);
  c.drawRect(r, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xFF2B1B5C), Color(0xFFB8336A), Color(0xFFFF9A3D)]).createShader(r));
  c.drawCircle(const Offset(lado * 0.5, lado * 0.58), lado * 0.24, Paint()..color = const Color(0xFFFFD36B));
  for (var i = 0; i < 6; i++) {
    c.drawRect(Rect.fromLTWH(0, lado * (0.62 + i * 0.045), lado, lado * 0.018), Paint()..color = const Color(0xFFB8336A));
  }
  c.drawRect(const Rect.fromLTWH(0, lado * 0.78, lado, lado * 0.22), Paint()..color = const Color(0xFF1A1033));
  final rnd = math.Random(2);
  for (var i = 0; i < 40; i++) {
    c.drawCircle(Offset(rnd.nextDouble() * lado, rnd.nextDouble() * lado * 0.4), 1.4, Paint()..color = Colors.white70);
  }
  final img = await grabadora.endRecording().toImage(lado.toInt(), lado.toInt());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  PortadasMem.poner('mem:caratula', png!.buffer.asUint8List());
}

const _paleta = PaletaPortada(fondo: Color(0xFF4A2350), acento: Color(0xFFFFB86B), contraste: Color(0xFF2B3B7A));

Map<String, dynamic> _historia(String estilo, {bool texto = true}) => {
      'id': 3,
      'cancion': {'video_id': 'v1', 'titulo': 'Jeremías 17-5', 'artista': 'Canserbero', 'miniatura': 'mem:caratula'},
      'inicio': 61,
      'texto': texto ? 'La canción de mi semana' : '',
      'emoji': texto ? '🔥' : null,
      'estilo': estilo,
      'letra': [
        [0, 'Esta canción no es para nadie'],
        [4000, 'Que tu risita venía con la fecha ya vencía'],
        [9000, 'y tenga fe en que el camino se abre'],
      ],
      'creado': DateTime(2026, 12, 10, 9).toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 20)).toUtc().toIso8601String(),
      'etiquetas': [
        {'usuario': 'carla', 'nombre': 'Carla', 'foto_url': ''},
      ],
    };

Map<String, dynamic> _nota(String estilo, {String texto = 'Esta me tiene en bucle'}) => {
      'id': 7,
      'cancion': {'video_id': 'v1', 'titulo': 'Jeremías 17-5', 'artista': 'Canserbero', 'miniatura': 'mem:caratula'},
      'texto': texto,
      'estilo': estilo,
      'vence': DateTime.now().add(const Duration(hours: 5)).toUtc().toIso8601String(),
      'es_mia': true,
      'etiquetas': [
        {'usuario': 'carla', 'nombre': 'Carla', 'foto_url': ''},
      ],
    };

void main() {
  final carpeta = Platform.environment['CAPTURAS'];

  Future<void> foto(WidgetTester t, GlobalKey llave, String nombre) async {
    // que las imágenes en memoria terminen de decodificarse
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump(const Duration(milliseconds: 16));
    expect(t.takeException(), isNull, reason: nombre);
    if (carpeta == null) return;
    await t.runAsync(() async {
      final ro = llave.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await ro.toImage(pixelRatio: 1.0);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$carpeta/$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Widget app(GlobalKey llave, Widget hijo) => RepaintBoundary(
        key: llave,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: temaCaudal().copyWith(
            textTheme: temaCaudal().textTheme.apply(fontFamily: 'Seg', fontFamilyFallback: const ['Emoji']),
          ),
          home: DefaultTextStyle.merge(style: const TextStyle(fontFamily: 'Seg', fontFamilyFallback: ['Emoji']), child: hijo),
        ),
      );

  testWidgets('capturas de los diseños', (t) async {
    // las sombras de verdad (en las pruebas salen sin desenfoque y engañan a la vista)
    if (carpeta != null) debugDisableShadows = false;
    await t.runAsync(() async {
      await _caratula();
      if (carpeta != null) {
        await _fuentes();
        Directory(carpeta).createSync(recursive: true);
      }
    });
    t.view.physicalSize = const Size(390, 844) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final llave = GlobalKey();

    // las historias, una por diseño, a media canción
    for (final e in [...DisenosHistoria.ordenSelector, ...DisenosHistoria.clavesExclusivas]) {
      final h = Historia.desde(_historia(e))!;
      await t.pumpWidget(app(llave, Scaffold(backgroundColor: Colors.black, body: LienzoHistoria(historia: h, ms: 5600, paleta: _paleta))));
      await foto(t, llave, 'historia_$e');
    }

    // las notas: todas juntas, en el tamaño de la fila (92) y del perfil (150)
    await t.pumpWidget(app(
      llave,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(12, 40, 12, 12),
          child: Wrap(spacing: 10, runSpacing: 14, children: [
            for (final e in DisenosNota.claves)
              SizedBox(
                width: 175,
                child: Column(children: [
                  BurbujaNota(nota: NotaMusical.desde(_nota(e))!, ancho: 150, animar: false),
                  Text(DisenosNota.nombre(e), style: const TextStyle(fontSize: 11, color: C.texto2)),
                ]),
              ),
          ]),
        ),
      ),
    ));
    await foto(t, llave, 'notas_perfil');

    await t.pumpWidget(app(
      llave,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(8, 40, 8, 8),
          child: Wrap(spacing: 4, runSpacing: 14, children: [
            for (final e in DisenosNota.claves)
              SizedBox(width: 120, child: BurbujaNota(nota: NotaMusical.desde(_nota(e, texto: ''))!, ancho: 92, animar: false)),
          ]),
        ),
      ),
    ));
    await foto(t, llave, 'notas_fila');

    // la nota en grande, con su escenario
    for (final e in ['neon', 'noche', 'fuego', 'holograma']) {
      await t.pumpWidget(app(
        llave,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 60, 20, 0),
            child: EscenarioNota(
              estilo: e,
              t: 1.3,
              alto: 320,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                BurbujaNotaDisenada(nota: NotaMusical.desde(_nota(e, texto: 'Esta me tiene en bucle desde que salió'))!,
                    ancho: 230, t: 1.3, giro: 0.1, lineas: 3),
                const SizedBox(height: 6),
                Container(width: 150, height: 150, decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF15161A))),
              ]),
            ),
          ),
        ),
      ));
      await foto(t, llave, 'nota_grande_$e');
    }

    // el creador de historias con el selector a la vista
    await t.pumpWidget(app(
        llave,
        CrearHistoriaPagina(
          api: HistoriasApi((_, _) async => null),
          pista: {'video_id': 'v1', 'titulo': 'Jeremías 17-5', 'artista': 'Canserbero', 'miniatura': 'mem:caratula', 'duracion': 240},
          cargarLetra: (_) async => [(70000, 'Esta canción no es para nadie'), (76000, 'Que tu risita venía'), (83000, 'y tenga fe')],
          conSonido: false,
          conPaleta: false,
          animar: false,
        )));
    await t.pumpAndSettle();
    // arriba: la vista previa y, fija abajo, la tira del fragmento (como en Instagram)
    await foto(t, llave, 'historia_creador_tira');
    final selector = find.byKey(const ValueKey('selector_disenos_historia'));
    await t.scrollUntilVisible(selector, 200, scrollable: find.byType(Scrollable).first);
    Scrollable.ensureVisible(t.element(selector), alignment: 0.5);
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.bySemanticsLabel('Diseño Cassette'), 120,
        scrollable: find.descendant(of: selector, matching: find.byType(Scrollable)).first);
    await t.tap(find.bySemanticsLabel('Diseño Cassette'));
    await t.pumpAndSettle();
    await foto(t, llave, 'historia_selector');
    debugDisableShadows = true;
  });
}
