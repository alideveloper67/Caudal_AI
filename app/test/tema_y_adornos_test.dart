// El tema sigue al color elegido (logo, «Caudal», «Tus me gusta») y las fotos de perfil
// llevan el adorno de la temporada (gorro de Navidad, sombrero de bruja...).
// Con CAPTURAS=<carpeta> escribe imágenes para revisarlas a ojo.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/temporadas.dart';
import 'package:caudal/ui/adorno_temporada.dart';
import 'package:caudal/ui/comunes.dart';
import 'package:caudal/ui/cumpleanos.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _fuentes() async {
  final f = File('C:/Windows/Fonts/segoeuib.ttf');
  if (!f.existsSync()) return;
  final texto = FontLoader('Seg')..addFont(f.readAsBytes().then((b) => ByteData.view(b.buffer)));
  await texto.load();
}

void main() {
  final carpeta = Platform.environment['CAPTURAS'];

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

  setUpAll(() async {
    if (carpeta != null) await _fuentes();
  });

  tearDown(() {
    Aspecto.aplicar('cian', 'oscuro');
    Temporadas.i.reloj = DateTime.now;
    AdornosTemporada.activos = true;
  });

  group('el tema sigue al color elegido', () {
    test('con cian el degradado sigue azul-violeta → cian', () {
      Aspecto.aplicar('cian', 'oscuro');
      // el cian (189°) gira el logo azul (215°): pero el degradado sigue siendo azul-violeta
      final d = C.degradadoAcento;
      expect(HSVColor.fromColor(d.first).hue, inInclusiveRange(215, 240));
      expect(d.last, C.acento);
    });

    test('con rosa: el degradado, el violeta y el logo son rosados/morados, no azules', () {
      Aspecto.aplicar('rosa', 'oscuro');
      for (final c in [...C.degradadoAcento, C.violeta]) {
        final h = HSVColor.fromColor(c).hue;
        expect(h >= 280 || h <= 20, isTrue, reason: 'tono $h no es rosado/morado');
      }
    });

    testWidgets('el logo rosado: la parte azul pasa a rosado y la nota sigue blanca', (t) async {
      final px = (await t.runAsync(() async {
        final img = await LogoCaudal.recolorear(const Color(0xFFFF5C8A));
        return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      }))!;
      var azules = 0, blancos = 0;
      for (var i = 0; i < px.length; i += 4) {
        if (px[i + 3] < 250) continue;
        final c = HSVColor.fromColor(Color.fromARGB(255, px[i], px[i + 1], px[i + 2]));
        if (c.saturation > 0.4 && c.hue > 180 && c.hue < 260) azules++;
        if (c.saturation < 0.1 && c.value > 0.9) blancos++;
      }
      expect(azules, 0, reason: 'quedó azul en el logo rosado');
      expect(blancos, greaterThan(500), reason: 'la nota blanca se perdió');
    });

    test('un color gris quita el color del logo sin romper', () {
      Aspecto.aplicar('#9A9A9A', 'oscuro');
      expect(C.degradadoAcento.length, 2);
    });

    for (final acento in ['cian', 'rosa', 'verde', 'dorado', 'violeta']) {
      testWidgets('cabecera y «Tus me gusta» con $acento', (t) async {
        Aspecto.aplicar(acento, 'oscuro');
        await t.runAsync(() => LogoCaudal.preparar(C.acento));
        final llave = GlobalKey();
        await t.binding.setSurfaceSize(const Size(360, 220));
        await t.pumpWidget(MaterialApp(
          theme: temaCaudal(),
          home: Scaffold(
            body: RepaintBoundary(
              key: llave,
              child: Container(
                color: C.fondo,
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const LogoCaudal(lado: 34),
                    const SizedBox(width: 10),
                    Text('Caudal', style: TextStyle(fontFamily: 'Seg', fontSize: 21, fontWeight: FontWeight.w900, color: C.textoMarca)),
                  ]),
                  const SizedBox(height: 12),
                  const PortadaMeGusta(lado: 110, radio: 10),
                ]),
              ),
            ),
          ),
        ));
        await t.runAsync(() async {
          await precacheImage(const AssetImage('assets/logo/caudal.png'), t.element(find.byType(LogoCaudal)));
        });
        await t.pump();
        await foto(t, llave, 'tema_$acento');
        await t.binding.setSurfaceSize(null);
      });
    }
  });

  group('adornos de temporada en la foto', () {
    test('cada temporada del calendario tiene su adorno', () {
      for (final tp in calendarioTemporadas) {
        expect(AdornosTemporada.conocidos, contains(tp.id));
      }
    });

    test('en Navidad toca el gorro; en mayo no hay nada; apagados no sale', () {
      Temporadas.i.reloj = () => DateTime.utc(2026, 12, 10, 17);
      expect(adornoDeHoy(), 'navidad');
      Temporadas.i.reloj = () => DateTime.utc(2026, 5, 10, 17);
      expect(adornoDeHoy(), isNull);
      Temporadas.i.reloj = () => DateTime.utc(2026, 10, 31, 17);
      expect(adornoDeHoy(), 'cancion_criolla'); // el 31/10 la criolla manda sobre Halloween
      AdornosTemporada.activos = false;
      expect(adornoDeHoy(), isNull);
    });

    testWidgets('la foto lleva el adorno de hoy, menos en fotos muy chicas', (t) async {
      Temporadas.i.reloj = () => DateTime.utc(2026, 12, 10, 17);
      Widget av(double r) => ConGorro(radio: r, child: CircleAvatar(radius: r));
      await t.pumpWidget(MaterialApp(home: Center(child: Row(mainAxisSize: MainAxisSize.min, children: [av(30), av(9)]))));
      expect(find.byType(AdornoTemporada), findsOneWidget);
      final a = t.widget<AdornoTemporada>(find.byType(AdornoTemporada));
      expect(a.id, 'navidad');
    });

    testWidgets('todos los adornos se pintan sin errores', (t) async {
      Aspecto.aplicar('rosa', 'oscuro');
      final llave = GlobalKey();
      await t.binding.setSurfaceSize(const Size(760, 200));
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: llave,
            child: Container(
              color: C.fondo,
              padding: const EdgeInsets.fromLTRB(20, 70, 20, 20),
              child: Row(children: [
                for (final id in AdornosTemporada.conocidos)
                  Padding(
                    padding: const EdgeInsets.only(right: 30),
                    child: Stack(clipBehavior: Clip.none, children: [
                      CircleAvatar(radius: 36, backgroundColor: C.acento,
                          child: Text('J', style: TextStyle(fontSize: 30, color: C.acentoTexto, fontWeight: FontWeight.w900))),
                      Positioned.fill(child: AdornoTemporada(id: id, radio: 36)),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
      ));
      await foto(t, llave, 'adornos');
      await t.binding.setSurfaceSize(null);
    });
  });
}
