// Notificaciones sociales: ajustes por tipo, enlaces de los avisos, la guía de «Avisos al instante»
// (cuándo sale, posponer 7 días, tope de 3, pausado) y sus pantallas.
//
// Con CAPTURAS=<carpeta> guarda capturas de la guía y de Ajustes › Notificaciones.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/notificaciones.dart';
import 'package:caudal/ui/guia_avisos_instante.dart';
import 'package:caudal/ui/paginas/notificaciones_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _carpeta = Platform.environment['CAPTURAS'];

Future<void> _fuentes(WidgetTester t) async {
  if (_carpeta == null) return;
  // todo dentro de runAsync: leer los archivos es E/S real (fuera del reloj falso de la prueba)
  await t.runAsync(() async {
    Future<ByteData> leer(String r) async => ByteData.view((await File(r).readAsBytes()).buffer);
    final f = FontLoader('Seg')
      ..addFont(leer('C:/Windows/Fonts/segoeui.ttf'))
      ..addFont(leer('C:/Windows/Fonts/segoeuib.ttf'));
    await f.load();
    final i = FontLoader('MaterialIcons')
      ..addFont(leer('C:/Users/USER/FlutterSDK/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'));
    await i.load();
  });
  Directory(_carpeta!).createSync(recursive: true);
}

Future<void> _captura(WidgetTester t, GlobalKey llave, String nombre) async {
  if (_carpeta == null) return;
  await t.runAsync(() async {
    final ro = llave.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 2.0);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_carpeta/$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Un teléfono de mentira: el estado se puede cambiar y se cuentan las acciones.
class _Telefono {
  _Telefono(this.estado);
  EstadoAvisos estado;
  bool inicio = false;
  int pedidosNotif = 0, pedidosBateria = 0, abiertosInicio = 0, activados = 0;

  AccionesGuia get acciones => AccionesGuia(
        leerEstado: () async => estado,
        pedirNotificaciones: () async => pedidosNotif++,
        pedirBateria: () async => pedidosBateria++,
        abrirInicio: () async => abiertosInicio++,
        activar: () async => activados++,
        leerInicioHecho: () async => inicio,
        marcarInicio: (v) async => inicio = v,
      );
}

const _nada = EstadoAvisos(disponible: true, fabricante: 'xiaomi');

Widget _app(Widget home, GlobalKey llave) => RepaintBoundary(
      key: llave,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        // InkRipple: el destello por shader depende de los recursos compilados de la prueba
        theme: temaCaudal().copyWith(
            textTheme: temaCaudal().textTheme.apply(fontFamily: 'Seg'), splashFactory: InkRipple.splashFactory),
        home: home,
      ),
    );

Widget _guia(_Telefono tel, GlobalKey llave, {bool soloFaltantes = false, VoidCallback? alAhoraNo}) => _app(
    Scaffold(
      backgroundColor: C.fondo,
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          color: C.panel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          child: SingleChildScrollView(
            child: GuiaAvisosInstante(acciones: tel.acciones, soloFaltantes: soloFaltantes, alAhoraNo: alAhoraNo),
          ),
        ),
      ),
    ),
    llave);

FilledButton _botonActivar(WidgetTester t) =>
    t.widget<FilledButton>(find.ancestor(of: find.text('Activar'), matching: find.byWidgetPredicate((w) => w is FilledButton)));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ajustes por tipo', () {
    test('por defecto todo avisa menos «solo menciones» y «al instante»', () async {
      final v = await AjustesNotificaciones.todos();
      expect(v['mensajes'], isTrue);
      expect(v['likes'], isTrue);
      expect(v['resumen'], isTrue);
      expect(v['grupos_solo_menciones'], isFalse);
      expect(v['instante'], isFalse);
      expect(v.length, AjustesNotificaciones.tipos.length + 1);
    });

    test('se guardan con la clave que lee Android', () async {
      await AjustesNotificaciones.guardar('likes', false);
      final p = await SharedPreferences.getInstance();
      expect(p.getBool('caudal_notif_likes'), isFalse);
      expect(await AjustesNotificaciones.leer('likes'), isFalse);
    });
  });

  group('enlaces de los avisos', () {
    test('chat con su id y usuario', () {
      final d = DestinoAviso.leer('caudal://aviso?ir=chat&chat=abc-1&usuario=ana')!;
      expect(d.ir, 'chat');
      expect(d.datos, {'chat': 'abc-1', 'usuario': 'ana'});
    });
    test('otros enlaces no son avisos', () {
      expect(DestinoAviso.leer('caudal://juntos?sala=X'), isNull);
      expect(DestinoAviso.leer('caudal://aviso'), isNull);
      expect(DestinoAviso.leer('https://youtube.com'), isNull);
    });
    test('la línea del aviso dentro de la app', () {
      const m = AvisoApp(tipo: 'mensaje', titulo: 'Ana', texto: 'hola', enlace: '');
      const l = AvisoApp(tipo: 'like', titulo: 'A Ana le gustó tu perfil', texto: 'Toca', enlace: '');
      expect(m.linea, 'Ana · hola');
      expect(l.linea, 'A Ana le gustó tu perfil');
    });
  });

  group('cuándo sale la guía', () {
    final hoy = DateTime(2026, 12, 5);
    ModoGuia? modo(EstadoAvisos e, {bool instante = false, int veces = 0, DateTime? hasta, DateTime? ahora}) =>
        GuiaInstante.queMostrar(estado: e, instante: instante, vecesAhoraNo: veces, hasta: hasta, ahora: ahora ?? hoy);

    test('sin el modo: la guía entera', () => expect(modo(_nada), ModoGuia.completa));
    test('versión de la tienda: nunca', () => expect(modo(const EstadoAvisos()), isNull));
    test('«Ahora no»: vuelve a los 7 días', () async {
      await GuiaInstante.ahoraNo(ahora: hoy);
      final (veces, hasta) = await GuiaInstante.recuerdo();
      expect(veces, 1);
      expect(modo(_nada, veces: veces, hasta: hasta, ahora: hoy.add(const Duration(days: 6))), isNull);
      expect(modo(_nada, veces: veces, hasta: hasta, ahora: hoy.add(const Duration(days: 8))), ModoGuia.completa);
    });
    test('tras 3 «Ahora no» ya no sale sola', () async {
      for (var i = 0; i < 3; i++) {
        await GuiaInstante.ahoraNo(ahora: hoy);
      }
      final (veces, hasta) = await GuiaInstante.recuerdo();
      expect(veces, 3);
      expect(modo(_nada, veces: veces, hasta: hasta, ahora: hoy.add(const Duration(days: 60))), isNull);
    });
    test('encendido y le quitaron un permiso: «pausado»', () {
      const sinBateria = EstadoAvisos(disponible: true, notificaciones: true);
      const todo = EstadoAvisos(disponible: true, notificaciones: true, bateria: true);
      expect(modo(sinBateria, instante: true), ModoGuia.pausado);
      expect(modo(sinBateria, instante: true, veces: 3), ModoGuia.pausado);
      expect(modo(todo, instante: true), isNull);
    });
    test('pasos según la marca', () {
      expect(GuiaInstante.faltan(_nada, inicioHecho: false),
          [PasoGuia.notificaciones, PasoGuia.bateria, PasoGuia.inicio]);
      expect(
          GuiaInstante.faltan(const EstadoAvisos(fabricante: 'google', notificaciones: true), inicioHecho: false),
          [PasoGuia.bateria]);
      expect(GuiaInstante.faltan(const EstadoAvisos(fabricante: 'samsung', notificaciones: true, bateria: true), inicioHecho: true),
          isEmpty);
    });
    test('la primera apertura no cuenta', () async {
      expect(await GuiaInstante.primeraApertura(), isTrue);
      expect(await GuiaInstante.primeraApertura(), isFalse);
    });
  });

  group('la guía en pantalla', () {
    testWidgets('falta todo (Xiaomi): 3 pasos y «Activar» apagado', (t) async {
      await _fuentes(t);
      await t.binding.setSurfaceSize(const Size(400, 820));
      final llave = GlobalKey();
      final tel = _Telefono(_nada);
      await t.pumpWidget(_guia(tel, llave));
      await t.pumpAndSettle();
      expect(find.text('Entérate al momento cuando te escriban'), findsOneWidget);
      expect(find.text('Permitir notificaciones'), findsOneWidget);
      expect(find.text('Quitar la restricción de batería'), findsOneWidget);
      expect(find.text('Inicio automático'), findsOneWidget);
      expect(find.text('Busca Caudal y enciende «Inicio automático».'), findsOneWidget);
      expect(_botonActivar(t).onPressed, isNull);
      await t.tap(find.text('Permitir'));
      expect(tel.pedidosNotif, 1);
      await _captura(t, llave, 'guia_falta_todo');
    });

    testWidgets('al volver de los ajustes se marcan solas; falta solo batería', (t) async {
      await _fuentes(t);
      await t.binding.setSurfaceSize(const Size(400, 820));
      final llave = GlobalKey();
      final tel = _Telefono(const EstadoAvisos(disponible: true, fabricante: 'google'));
      await t.pumpWidget(_guia(tel, llave));
      await t.pumpAndSettle();
      expect(find.text('Inicio automático'), findsNothing); // esta marca no lo tiene
      tel.estado = const EstadoAvisos(disponible: true, fabricante: 'google', notificaciones: true);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      expect(find.text('Listo'), findsOneWidget);
      expect(_botonActivar(t).onPressed, isNull);
      await t.tap(find.text('Abrir'));
      expect(tel.pedidosBateria, 1);
      await _captura(t, llave, 'guia_falta_bateria');
    });

    testWidgets('todo listo: «Activar» enciende el modo', (t) async {
      await _fuentes(t);
      await t.binding.setSurfaceSize(const Size(400, 820));
      final llave = GlobalKey();
      final tel = _Telefono(const EstadoAvisos(disponible: true, fabricante: 'samsung', notificaciones: true, bateria: true));
      await t.pumpWidget(_guia(tel, llave));
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
      await t.tap(find.text('Ya lo hice'));
      await t.pumpAndSettle();
      expect(tel.inicio, isTrue);
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(3));
      await _captura(t, llave, 'guia_todo_listo');
      await t.tap(find.text('Activar'));
      await t.pumpAndSettle();
      expect(tel.activados, 1);
    });

    testWidgets('pausado: solo los pasos que faltan; «Ahora no» avisa', (t) async {
      await _fuentes(t);
      await t.binding.setSurfaceSize(const Size(400, 820));
      final llave = GlobalKey();
      var ahoraNo = 0;
      final tel = _Telefono(const EstadoAvisos(disponible: true, fabricante: 'google', notificaciones: true));
      await t.pumpWidget(_guia(tel, llave, soloFaltantes: true, alAhoraNo: () => ahoraNo++));
      await t.pumpAndSettle();
      expect(find.text('Vuelve a recibir tus avisos al momento'), findsOneWidget);
      expect(find.text('Permitir notificaciones'), findsNothing);
      expect(find.text('Quitar la restricción de batería'), findsOneWidget);
      await _captura(t, llave, 'guia_pausado');
      await t.tap(find.text('Ahora no'));
      expect(ahoraNo, 1);
    });
  });

  group('Ajustes › Notificaciones', () {
    testWidgets('interruptores por tipo y «Avisos al instante»', (t) async {
      await _fuentes(t);
      await t.binding.setSurfaceSize(const Size(400, 1100));
      final llave = GlobalKey();
      final tel = _Telefono(const EstadoAvisos(disponible: true, fabricante: 'google', notificaciones: true, bateria: true));
      await t.pumpWidget(_app(NotificacionesPagina(acciones: tel.acciones), llave));
      await t.pumpAndSettle();
      expect(find.text('Avisos al instante'), findsOneWidget);
      expect(find.text('Me gusta a tu perfil'), findsOneWidget);
      await _captura(t, llave, 'ajustes_notificaciones');
      await t.tap(find.text('Me gusta a tu perfil'));
      await t.pumpAndSettle();
      expect(await AjustesNotificaciones.leer('likes'), isFalse);
      // con los permisos listos, encender no abre la guía: activa directo
      await t.tap(find.byKey(const ValueKey('interruptor_instante')));
      await t.pumpAndSettle();
      expect(tel.activados, 1);
    });

    testWidgets('«solo menciones» se apaga si los grupos no avisan', (t) async {
      SharedPreferences.setMockInitialValues({'caudal_notif_grupos': false});
      final tel = _Telefono(const EstadoAvisos());
      await t.binding.setSurfaceSize(const Size(400, 1100));
      await t.pumpWidget(_app(NotificacionesPagina(acciones: tel.acciones), GlobalKey()));
      await t.pumpAndSettle();
      expect(find.text('Avisos al instante'), findsNothing); // versión de la tienda
      final s = t.widget<SwitchListTile>(find.byKey(const ValueKey('notif_grupos_solo_menciones')));
      expect(s.onChanged, isNull);
    });
  });
}
