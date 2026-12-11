// Capturas de los diseños de las notas (los de siempre y los exclusivos de donadores) para revisarlas a
// ojo: la burbuja en el tamaño del perfil y de la fila, y la nota en grande con su escenario. Solo escribe
// archivos si se define CAPTURAS (carpeta); sin eso solo comprueba que todo se dibuja sin errores.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/coleccion.dart' show PortadasMem;
import 'package:caudal/nucleo/disenos.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/ui/paginas/notas_disenos.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart';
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
  await _fuente('Sym', 'C:/Windows/Fonts/seguisym.ttf');
  await _fuente('MaterialIcons', 'C:/Users/USER/FlutterSDK/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  await _fuente('DMSerifDisplay', 'assets/fuentes/DMSerifDisplay-Regular.ttf');
}

/// Una carátula de mentira (un atardecer con sol y franjas).
Future<void> _caratula() async {
  const lado = 240.0;
  final grabadora = ui.PictureRecorder();
  final c = Canvas(grabadora);
  const r = Rect.fromLTWH(0, 0, lado, lado);
  c.drawRect(r, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xFF2B1B5C), Color(0xFFB8336A), Color(0xFFFF9A3D)]).createShader(r));
  c.drawCircle(const Offset(lado * 0.5, lado * 0.58), lado * 0.24, Paint()..color = const Color(0xFFFFD36B));
  c.drawRect(const Rect.fromLTWH(0, lado * 0.78, lado, lado * 0.22), Paint()..color = const Color(0xFF1A1033));
  final img = await grabadora.endRecording().toImage(lado.toInt(), lado.toInt());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  PortadasMem.poner('mem:caratula_nota', png!.buffer.asUint8List());
}

Map<String, dynamic> _nota(String estilo, {String texto = 'Esta me tiene en bucle'}) => {
      'id': 7,
      'cancion': {'video_id': 'v1', 'titulo': 'Jeremías 17-5', 'artista': 'Canserbero', 'miniatura': 'mem:caratula_nota'},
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
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump(const Duration(milliseconds: 16));
    expect(t.takeException(), isNull, reason: nombre);
    if (carpeta == null) return;
    await t.runAsync(() async {
      final ro = llave.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await ro.toImage(pixelRatio: 2.0);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$carpeta/$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Widget app(GlobalKey llave, Widget hijo) => RepaintBoundary(
        key: llave,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: temaCaudal().copyWith(
            textTheme: temaCaudal().textTheme.apply(fontFamily: 'Seg', fontFamilyFallback: const ['Sym', 'Emoji']),
          ),
          home: DefaultTextStyle.merge(style: const TextStyle(fontFamily: 'Seg', fontFamilyFallback: ['Sym', 'Emoji']), child: hijo),
        ),
      );

  Widget rejilla(List<String> claves, double ancho, {String texto = 'Esta me tiene en bucle', bool nombres = true}) => Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(12, 28, 12, 12),
          child: Wrap(spacing: 10, runSpacing: 16, children: [
            for (final e in claves)
              SizedBox(
                width: ancho + 25,
                child: Column(children: [
                  BurbujaNota(nota: NotaMusical.desde(_nota(e, texto: texto))!, ancho: ancho, animar: false),
                  if (nombres) Text(DisenosNota.nombre(e), style: const TextStyle(fontSize: 11, color: C.texto2)),
                ]),
              ),
          ]),
        ),
      );

  testWidgets('capturas de las notas', (t) async {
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

    await t.pumpWidget(app(llave, rejilla(DisenosNota.claves, 150)));
    await foto(t, llave, 'burbujas_normales');
    await t.pumpWidget(app(llave, rejilla(DisenosNota.clavesExclusivas, 150)));
    await foto(t, llave, 'burbujas_exclusivas');
    await t.pumpWidget(app(llave, rejilla([...DisenosNota.claves, ...DisenosNota.clavesExclusivas], 92, texto: '', nombres: false)));
    await foto(t, llave, 'burbujas_fila');

    // la nota en grande, con su escenario, a medio ciclo
    for (final e in [...DisenosNota.claves.skip(1), ...DisenosNota.clavesExclusivas]) {
      const tt = 1.3;
      await t.pumpWidget(app(
        llave,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 40, 20, 0),
            child: Column(children: [
              EscenarioNota(
                estilo: e,
                t: tt,
                alto: 320,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  BurbujaNotaDisenada(
                      nota: NotaMusical.desde(_nota(e, texto: 'Esta me tiene en bucle desde que salió'))!,
                      ancho: 230,
                      t: tt,
                      giro: 0.1,
                      lineas: 3),
                  const SizedBox(height: 6),
                  Container(
                      width: 150, height: 150, decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF15161A))),
                ]),
              ),
              const SizedBox(height: 10),
              Text(DisenosNota.nombre(e), style: const TextStyle(fontSize: 13, color: C.texto2)),
            ]),
          ),
        ),
      ));
      await foto(t, llave, 'grande_$e');
    }

    // el selector del editor con un exclusivo elegido
    await t.pumpWidget(app(
      llave,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(12, 40, 12, 0),
          child: SelectorDisenoNota(
            nota: NotaMusical.desde(_nota('seda'))!,
            elegido: DisenosNota.clavesExclusivas.length > 4 ? DisenosNota.clavesExclusivas[4] : 'prisma',
            alElegir: (_) {},
            desbloqueado: true,
            burbuja: (n, animar) => BurbujaNota(nota: n, ancho: 92, animar: false),
          ),
        ),
      ),
    ));
    await foto(t, llave, 'selector');
  });
}
