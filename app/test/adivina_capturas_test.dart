// Capturas de «Adivina la canción» (salón y partida) para revisarlas a ojo. Solo escribe archivos si se
// define CAPTURAS (carpeta); sin eso solo comprueba que todo se dibuja sin errores ni desbordes.
//
//   $env:CAPTURAS='C:\Users\USER\Caudal\capturas\adivina'; flutter test --no-pub test/adivina_capturas_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/coleccion.dart' show Json, PortadasMem;
import 'package:caudal/nucleo/juegos_musicales.dart';
import 'package:caudal/ui/paginas/adivina_pagina.dart';
import 'package:caudal/ui/paginas/jugar_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _fuente(String familia, String ruta) async {
  final f = FontLoader(familia)..addFont(File(ruta).readAsBytes().then((b) => ByteData.view(b.buffer)));
  await f.load();
}

Future<void> _caratula() async {
  const lado = 400.0;
  final g = ui.PictureRecorder();
  final c = Canvas(g);
  const r = Rect.fromLTWH(0, 0, lado, lado);
  c.drawRect(r, Paint()..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: [Color(0xFFFFB86B), Color(0xFFE0457B), Color(0xFF3B1F6E)]).createShader(r));
  c.drawCircle(const Offset(lado * 0.62, lado * 0.4), lado * 0.2, Paint()..color = const Color(0xFFFFE6A8));
  final img = await g.endRecording().toImage(lado.toInt(), lado.toInt());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  PortadasMem.poner('mem:caratula', png!.buffer.asUint8List());
}

/// Una partida de mentira con canciones de verdad.
class _Base {
  int n = 0, puntos = 0;
  String dificultad = 'dificil';
  static const canciones = [
    ('Provenza', 'Karol G'),
    ('Tusa', 'Karol G'),
    ('Bichota', 'Karol G'),
    ('Mamiii', 'Becky G, Karol G'),
  ];
  static Json cancion(int i) => {'video_id': 'vid${'$i'.padLeft(8, '0')}', 'titulo': canciones[i % 4].$1,
        'artista': canciones[i % 4].$2, 'duracion': 210, 'miniatura': 'mem:caratula'};

  Json partida({bool fin = false}) => {
        'id': 7, 'modo': 'duelo', 'fuente': 'popular', 'total': 10, 'abierta': true, 'dificultad': dificultad,
        'creador': {'usuario': 'yo', 'nombre': 'Ali', 'yo': true}, 'rival': {'usuario': 'beto', 'nombre': 'Beto'},
        'resuelto': fin, 'resultado': fin ? 'ganaste' : null,
        'yo': {'puntos': puntos, 'aciertos': n - 1, 'respondidas': n, 'terminado': fin},
        'respuestas': [
          for (var i = 1; i <= n; i++)
            {'n': i, 'correcta': i != 2, 'correcta_idx': 0, 'puntos': i != 2 ? 287 : 0, 'cancion': cancion(i)}
        ],
        'jugadores': fin
            ? [
                {'persona': {'usuario': 'yo', 'nombre': 'Ali', 'yo': true}, 'puntos': puntos, 'aciertos': n - 1, 'terminado': true, 'ms_total': 31200, 'yo': true},
                {'persona': {'usuario': 'beto', 'nombre': 'Beto'}, 'puntos': 1650, 'aciertos': 6, 'terminado': true, 'ms_total': 52100},
              ]
            : [],
      };

  Future<dynamic> llamar(String nombre, Map<String, dynamic> p) async {
    switch (nombre) {
      case 'adivina_mias':
        return {
          'pendientes': [
            {'id': 9, 'modo': 'duelo', 'fuente': 'popular', 'total': 10, 'abierta': true, 'dificultad': 'dificil',
              'creador': {'usuario': 'beto', 'nombre': 'Beto'}, 'rival': {'usuario': 'yo', 'nombre': 'Ali', 'yo': true},
              'vence': DateTime.now().add(const Duration(hours: 30)).millisecondsSinceEpoch},
          ],
          'recientes': [],
        };
      case 'adivina_ranking':
        return {
          'semana': '2026-12-07', 'alcance': 'global',
          'filas': [
            {'puesto': 1, 'puntos': 4210, 'partidas': 3, 'persona': {'anonimo': true, 'nombre': 'Un oyente de Caudal'}},
            {'puesto': 2, 'puntos': 2980, 'partidas': 2, 'persona': {'usuario': 'yo', 'nombre': 'Ali', 'yo': true}},
          ],
          'insignias': [],
        };
      case 'adivina_pregunta':
        return {'fin': false, 'n': n + 1, 'total': 10, 'pista': cancion(n + 1), 'inicio': 70, 'fragmento_s': 5,
          'momento': 'estribillo', 'puede_cambiar': true};
      case 'adivina_opciones':
        return {'n': n + 1, 'opciones': [for (var i = 0; i < 4; i++) {'titulo': canciones[i].$1, 'artista': canciones[i].$2}], 'restante_ms': 15000};
      case 'adivina_responder':
        n++;
        final ok = p['p_opcion'] == 0;
        final pts = ok ? 287 : 0;
        puntos += pts;
        return {'n': n, 'correcta': ok, 'correcta_idx': 0, 'elegida': p['p_opcion'], 'ms': 2100, 'puntos': pts,
          'racha': ok ? n : 0, 'cancion': cancion(0), 'fin': false, 'total_puntos': puntos};
    }
    return null;
  }
}

class _Frag implements FragmentoJuego {
  bool suena = true;
  @override
  Future<bool> sonar(Json pista, int inicio, Duration largo, {VoidCallback? alEmpezar}) async {
    if (!suena) return Completer<bool>().future;
    alEmpezar?.call();
    return true;
  }

  @override
  void parar() {}
}

void main() {
  final carpeta = Platform.environment['CAPTURAS'];

  Future<void> foto(WidgetTester t, GlobalKey llave, String nombre) async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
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
          theme: temaCaudal().copyWith(textTheme: temaCaudal().textTheme.apply(fontFamily: 'Seg')),
          home: DefaultTextStyle.merge(style: const TextStyle(fontFamily: 'Seg'), child: hijo),
        ),
      );

  Future<void> asentar(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('capturas de Adivina', (t) async {
    await t.runAsync(() async {
      await _caratula();
      if (carpeta != null) {
        await _fuente('Seg', 'C:/Windows/Fonts/segoeuib.ttf');
        await _fuente('MaterialIcons', 'C:/Users/USER/FlutterSDK/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
        Directory(carpeta).createSync(recursive: true);
      }
    });
    t.view.physicalSize = const Size(390, 844) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final llave = GlobalKey();

    // el salón
    final base = _Base();
    final frag = _Frag();
    await t.pumpWidget(app(llave, AdivinaPagina(api: JuegosApi(base.llamar), fragmento: frag,
        amigos: () async => [], grupos: () async => [])));
    await asentar(t);
    await foto(t, llave, '01_salon');
    await t.tap(find.text(DificultadAdivina.dificil.detalle));
    await asentar(t);
    await foto(t, llave, '02_salon_dificil');
    await t.drag(find.byType(ListView).first, const Offset(0, -700));
    await asentar(t);
    await foto(t, llave, '03_salon_abajo');

    // la partida: escuchando (no suena aún)
    frag.suena = false;
    final p = PartidaAdivina.desde(base.partida())!;
    await t.pumpWidget(app(llave, AdivinaJuegoPagina(partida: p, api: JuegosApi(base.llamar), fragmento: frag)));
    await asentar(t);
    await foto(t, llave, '04_escuchando');
    await t.pump(AdivinaJuegoPagina.avisoLento);
    await asentar(t);
    await foto(t, llave, '05_tarda_en_sonar');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 20));

    // eligiendo, con la cuenta atrás a medias
    frag.suena = true;
    await t.pumpWidget(app(llave, AdivinaJuegoPagina(partida: p, api: JuegosApi(base.llamar), fragmento: frag)));
    await asentar(t);
    await t.pump(const Duration(seconds: 6));
    await asentar(t);
    await foto(t, llave, '06_eligiendo');
    await t.tap(find.text('Provenza'));
    await asentar(t);
    await foto(t, llave, '07_acierto');
    await t.pump(const Duration(seconds: 2));
    await asentar(t);
    await t.tap(find.text('Bichota'));
    await asentar(t);
    await foto(t, llave, '08_fallo');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 20));

    // el resultado
    base.n = 10;
    base.puntos = 2583;
    await t.pumpWidget(app(llave, AdivinaJuegoPagina(partida: PartidaAdivina.desde(base.partida(fin: true))!,
        api: JuegosApi(base.llamar), fragmento: frag)));
    await asentar(t);
    await t.pump(const Duration(seconds: 1));
    await foto(t, llave, '09_resultado');
    await t.pumpWidget(const SizedBox());
  });
}
