// Genera imágenes de las historias musicales (visor, creador y fila) para revisarlas a ojo.
// Solo escribe archivos si se define CAPTURAS (carpeta); sin eso solo comprueba que no hay errores.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/ui/paginas/historias_ui.dart';
import 'package:caudal/ui/paginas/notas_fila.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _fuentes() async {
  final texto = FontLoader('Seg')..addFont(File('C:/Windows/Fonts/segoeuib.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
  await texto.load();
  final emoji = FontLoader('Emoji')..addFont(File('C:/Windows/Fonts/seguiemj.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
  await emoji.load();
  final iconos = FontLoader('MaterialIcons')
    ..addFont(File('C:/Users/USER/FlutterSDK/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
        .readAsBytes()
        .then((b) => ByteData.view(b.buffer)));
  await iconos.load();
}

Map<String, dynamic> _h(int id, {bool mia = false, String estilo = 'medianoche', String texto = '', String? emoji}) => {
      'id': id,
      'cancion': {'video_id': 'v$id', 'titulo': 'Jeremías 17-5', 'artista': 'Canserbero', 'miniatura': ''},
      'inicio': 61,
      'texto': texto,
      'emoji': emoji,
      'estilo': estilo,
      'letra': [
        [0, 'Esta canción no es para nadie'],
        [4000, 'Que tu risita venía con la fecha ya vencía'],
        [9000, 'y tenga fe en que el camino se abre'],
      ],
      'creado': DateTime.now().subtract(const Duration(hours: 3)).toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 21)).toUtc().toIso8601String(),
      'es_mia': mia,
      'vista': false,
      if (mia) 'vistas': 12,
    };

Map<String, dynamic> _g(String u, List h, {bool mio = false}) =>
    {'usuario': u, 'nombre': u[0].toUpperCase() + u.substring(1), 'foto_url': '', 'marco': 'ninguno', 'es_mio': mio, 'historias': h};

void main() {
  final carpeta = Platform.environment['CAPTURAS'];
  final api = HistoriasApi((_, _) async => null);

  Future<void> foto(WidgetTester t, GlobalKey llave, String nombre) async {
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

  testWidgets('capturas de las historias', (t) async {
    if (carpeta != null) {
      await t.runAsync(_fuentes);
      Directory(carpeta).createSync(recursive: true);
    }
    t.view.physicalSize = const Size(390, 844) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final llave = GlobalKey();

    final amigos = [
      GrupoHistorias.desde(_g('carla', [_h(1, texto: 'La canción de mi semana', emoji: '🔥'), _h(2, estilo: 'atardecer')]))!,
    ];
    await t.pumpWidget(app(llave, VisorHistorias(grupos: amigos, api: api, conSonido: false, conPaleta: false, puedeResponder: (_) => true)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 5200));
    await t.pump(const Duration(milliseconds: 500));
    await foto(t, llave, 'historia_visor_amiga');

    final mias = [GrupoHistorias.desde(_g('yo', [_h(3, mia: true, estilo: 'sakura', texto: 'Hoy suena esto', emoji: '🎧')], mio: true))!];
    await t.pumpWidget(app(llave, VisorHistorias(key: UniqueKey(), grupos: mias, api: api, conSonido: false, conPaleta: false)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 9600));
    await t.pump(const Duration(milliseconds: 500));
    await foto(t, llave, 'historia_visor_mia');

    await t.pumpWidget(app(
        llave,
        CrearHistoriaPagina(
          api: api,
          pista: {'video_id': 'v1', 'titulo': 'Jeremías 17-5', 'artista': 'Canserbero', 'miniatura': '', 'duracion': 240},
          cargarLetra: (_) async => [(70000, 'Esta canción no es para nadie'), (76000, 'Que tu risita venía'), (83000, 'y tenga fe')],
          conSonido: false,
          conPaleta: false,
          animar: false,
        )));
    await t.pumpAndSettle();
    await foto(t, llave, 'historia_creador');
    await t.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await t.pumpAndSettle();
    await foto(t, llave, 'historia_creador_abajo');

    await t.pumpWidget(app(
        llave,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.only(top: 60),
            child: FilaNotas(notas: const [], historiasApi: api, historias: [
              GrupoHistorias.desde(_g('yo', [_h(5, mia: true)], mio: true))!,
              GrupoHistorias.desde(_g('carla', [_h(6)]))!,
              GrupoHistorias.desde(_g('dani', [{..._h(7), 'vista': true}]))!,
            ], miNombre: 'yo'),
          ),
        )));
    await t.pump(const Duration(seconds: 1));
    await foto(t, llave, 'historia_fila');
  });
}
