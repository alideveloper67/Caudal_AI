// Capturas REALES de la app para la web (sección «Ser donador» y galería de mascotas).
// Solo corre a mano, con la carpeta de salida:
//   $env:CAUDAL_CAPTURAS_WEB='C:\ruta'; flutter test test/web_capturas_donador_test.dart
// Deja PNG a 2x: personalizar_donador, fondo_donador, donar_dialogo, donadores_<n> (cada diapositiva
// de «Gracias, donador») y mascotas_<n> (cada diapositiva de la presentación de mascotas).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/fondo_app.dart';
import 'package:caudal/nucleo/mascota_app.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/premium.dart';
import 'package:caudal/nucleo/social.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/novedades/presentacion_donadores.dart';
import 'package:caudal/ui/novedades/presentacion_mascotas.dart';
import 'package:caudal/ui/paginas/donar.dart';
import 'package:caudal/ui/paginas/fondo_pagina.dart';
import 'package:caudal/ui/premium/personalizar_pagina.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _fuentes = r'C:\Users\USER\FlutterSDK\flutter\bin\cache\artifacts\material_fonts';

Future<void> _cargarFuente(String familia, List<String> archivos, {String carpeta = _fuentes}) async {
  final f = FontLoader(familia);
  for (final a in archivos) {
    final archivo = File('$carpeta${Platform.pathSeparator}$a');
    if (!archivo.existsSync()) return;
    f.addFont(Future.value(ByteData.view(Uint8List.fromList(archivo.readAsBytesSync()).buffer)));
  }
  await f.load();
}

class _Sesion extends Sesion {
  _Sesion() : super('yo', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));
  Object? premium = {'premium': true, 'tipo': 'donador', 'vence': null};

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    if (ruta == 'rpc/mi_premium') return premium;
    if (ruta == 'rpc/puede_poner_fondo') return true;
    if (metodo == 'GET') return [<String, dynamic>{}];
    return null;
  }
}

class _Reproductor extends ChangeNotifier implements Reproductor {
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Coleccion extends ChangeNotifier implements Coleccion {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Streams implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Descargas extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Servicios> _servicios(_Sesion sesion) async => Servicios(
      cuenta: Cuenta(id: 'yo', usuario: 'ana', nombre: 'Ana', sesion: sesion),
      ajustes: await Ajustes.cargar('prueba'),
      coleccion: _Coleccion(),
      reproductor: _Reproductor(),
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    );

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
    await _cargarFuente('Poppins', ['Poppins-Bold.ttf', 'Poppins-ExtraBold.ttf'], carpeta: 'assets/fuentes');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Premium.i.reiniciar();
  });

  /// Una pantalla de la app con una cuenta donadora (como en zz_capturas_premium_tmp_test).
  Future<void> pantalla(WidgetTester t, String nombre, Widget hijo, {Size tam = const Size(390, 844), bool dialogo = false}) async {
    final ses = _Sesion();
    await Premium.i.iniciar('yo', Social(ses));
    final s = await _servicios(ses);
    t.view.physicalSize = tam * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final clave = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: clave,
      child: Caudal(
        s: s,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: temaCaudal(),
          home: dialogo
              ? Builder(
                  builder: (c) => Scaffold(
                      body: Center(child: TextButton(onPressed: () => mostrarDonar(c), child: const Text('abrir')))))
              : hijo,
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    if (dialogo) {
      await t.tap(find.text('abrir'));
      await t.pump(const Duration(milliseconds: 400));
    }
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await t.pump(const Duration(milliseconds: 150));
    }
    expect(t.takeException(), isNull);
    await _guardar(t, clave, salida!, nombre);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  group('capturas para la web', skip: salida == null, () {
    setUpAll(() => Directory(salida!).createSync(recursive: true));

    testWidgets('personalizar (donador)',
        (t) => pantalla(t, 'personalizar_donador', const PersonalizarPagina(), tam: const Size(390, 2600)));

    testWidgets('fondo de la app (donador)', (t) async {
      FondoApp.i.puede = true;
      await pantalla(t, 'fondo_donador', const FondoPagina(), tam: const Size(390, 1000));
      FondoApp.i.puede = false;
    });

    testWidgets('donar', (t) => pantalla(t, 'donar_dialogo', const SizedBox(), dialogo: true, tam: const Size(390, 900)));

    testWidgets('presentación «Gracias, donador», cada diapositiva', (t) async {
      t.view.physicalSize = const Size(390, 844) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final clave = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
        key: clave,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: temaCaudal(),
          home: const PresentacionDonadores(nombre: 'Ana'),
        ),
      ));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(seconds: 3));
      await _guardar(t, clave, salida!, 'donadores_1');
      for (var i = 2; i <= 9; i++) {
        if (find.text('Siguiente').evaluate().isEmpty) break;
        await t.tap(find.text('Siguiente'));
        await t.pump(const Duration(milliseconds: 100));
        for (var k = 0; k < 30; k++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(t.takeException(), isNull);
        await _guardar(t, clave, salida, 'donadores_$i');
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('presentación de mascotas, cada diapositiva', (t) async {
      final catalogo = File('assets/mascotas/catalogo.json').readAsStringSync();
      await t.runAsync(() async {
        await MascotaApp.i.cargarCatalogo(texto: catalogo);
        await Future.wait([
          for (final m in MascotaApp.i.catalogo) ...[MascotaApp.i.imagen(m.clave), MascotaApp.i.imagenEstela(m.clave)],
        ]);
      });
      t.view.physicalSize = const Size(390, 844) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      const momentos = [4.2, 5.0, 5.0, 3.6, 5.4];
      for (var i = 0; i < 5; i++) {
        final clave = GlobalKey();
        await t.pumpWidget(RepaintBoundary(
          key: clave,
          child: MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            theme: temaCaudal(),
            home: PresentacionMascotas(paginaInicial: i, catalogo: MascotaApp.i.catalogo),
          ),
        ));
        await t.pump();
        final ctx = t.element(find.byType(PresentacionMascotas));
        await t.runAsync(() async {
          for (final k in Aspecto.temas.keys) {
            await precacheImage(AssetImage(Aspecto.patronDe(k)!), ctx);
          }
        });
        await t.pump();
        for (var k = 0; k < (momentos[i] * 10).round(); k++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(t.takeException(), isNull);
        await _guardar(t, clave, salida!, 'mascotas_${i + 1}');
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}
