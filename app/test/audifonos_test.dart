// «Perfil de tus audífonos»: la lista de modelos, reconocerlos por su nombre de Bluetooth, la curva
// (aproximada por tipo), los filtros para el motor, sumarla al ecualizador propio y la pantalla.
// ignore_for_file: experimental_member_use
import 'package:audio_session/audio_session.dart';
import 'package:caudal/nucleo/audifonos.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/reproduccion/audifonos_control.dart';
import 'package:caudal/ui/paginas/audifonos_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// la misma lectura que hace el motor de la web (jugador_audio_web.dart, filtrosDeMpv), que no se
// puede importar fuera del navegador
List<(double, double)> filtrosDeMpv(String cadena) => [
      for (final m in RegExp(r'equalizer=f=([\d.]+)[^,\]]*?:g=(-?[\d.]+)').allMatches(cadena))
        (double.parse(m.group(1)!), double.parse(m.group(2)!)),
    ];

AudioDevice _d(String nombre, AudioDeviceType tipo, {bool salida = true}) =>
    AudioDevice(id: nombre, name: nombre, isInput: !salida, isOutput: salida, type: tipo);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('la lista', () {
    test('trae al menos 40 modelos, sin ids repetidos, y ninguno dice ser medido', () {
      expect(modelosAudifonos.length, greaterThanOrEqualTo(40));
      expect(modelosAudifonos.map((m) => m.id).toSet().length, modelosAudifonos.length);
      expect(modelosAudifonos.where((m) => m.medida), isEmpty, reason: 'las curvas son aproximadas por tipo');
      for (final marca in ['Apple', 'Samsung', 'JBL', 'Sony', 'Xiaomi', 'Huawei', 'Beats', 'Bose', 'Soundcore']) {
        expect(modelosAudifonos.where((m) => m.marca == marca), isNotEmpty, reason: marca);
      }
      expect(modelosAudifonos.where((m) => m.marca.isEmpty), isNotEmpty, reason: 'genéricos');
    });

    test('reconoce el modelo por el nombre que anuncia por Bluetooth', () {
      String? id(String n) => modeloPorNombreDispositivo(n)?.id;
      expect(id('AirPods Pro de Ana'), 'airpods_pro');
      expect(id('AirPods de Luis'), 'airpods');
      expect(id('AirPods Max'), 'airpods_max');
      expect(id('Galaxy Buds2 Pro (1A2B)'), 'galaxy_buds2_pro');
      expect(id('Galaxy Buds2 (9F3C)'), 'galaxy_buds2');
      expect(id('Galaxy Buds+ (55C1)'), 'galaxy_buds_plus');
      expect(id('JBL TUNE510BT'), 'jbl_tune_510');
      expect(id('JBL Flip 6'), 'jbl_flip');
      expect(id('JBL GO 3'), 'jbl_go');
      expect(id('WH-1000XM4'), 'sony_xm4');
      expect(id('LE_WH-1000XM5'), 'sony_xm5');
      expect(id('WF-1000XM4'), 'sony_wf_xm4');
      expect(id('Redmi Buds 4 Lite'), 'redmi_buds_lite');
      expect(id('Redmi Buds 5 Pro'), 'redmi_buds_pro');
      expect(id('HUAWEI FreeBuds 5i'), 'freebuds_4i');
      expect(id('HUAWEI FreeBuds 4'), 'freebuds_4');
      expect(id('Bose QC45'), 'bose_qc45');
      expect(id('Soundcore Life Q20'), 'soundcore_q20');
      expect(id('Beats Studio Buds'), 'beats_studio_buds');
      expect(id('Mi Coche'), isNull);
      expect(id(''), isNull);
    });

    test('buscar por lo que escribe la persona', () {
      expect(buscarAudifonos('xm4').map((m) => m.id), containsAll(['sony_xm4', 'sony_wf_xm4']));
      expect(buscarAudifonos('buds 2 pro').map((m) => m.id), contains('galaxy_buds2_pro'));
      expect(buscarAudifonos('jbl tune').every((m) => m.marca == 'JBL'), isTrue);
      expect(buscarAudifonos('genéricos'), isNotEmpty);
      expect(buscarAudifonos('').length, modelosAudifonos.length);
      expect(buscarAudifonos('zzzz'), isEmpty);
    });
  });

  group('la curva', () {
    test('cada tipo corrige con suavidad y el preamplificador evita saturar', () {
      for (final t in TipoAudifono.values) {
        final puntos = puntosCurva(t.curva);
        final maximo = puntos.map((p) => p.$2).reduce((a, b) => a > b ? a : b);
        final minimo = puntos.map((p) => p.$2).reduce((a, b) => a < b ? a : b);
        expect(maximo, lessThanOrEqualTo(6), reason: t.name);
        expect(minimo, greaterThanOrEqualTo(-6), reason: t.name);
        final pre = preampCurva(t.curva);
        expect(pre, lessThanOrEqualTo(0));
        expect(maximo + pre, lessThanOrEqualTo(0.05), reason: '${t.name}: con el preamplificador nada pasa de 0 dB');
      }
    });

    test('un filtro de pico da su ganancia en su frecuencia y casi nada lejos', () {
      const b = BandaEq(1000, 1.0, 6);
      expect(respuestaBanda(b, 1000), closeTo(6, 0.05));
      expect(respuestaBanda(b, 20).abs(), lessThan(0.2));
      expect(respuestaBanda(const BandaEq(1000, 1, 0), 1000), 0);
    });

    test('los filtros van en el formato del motor y el de la web los entiende', () {
      final partes = partesFiltroCurva(TipoAudifono.intrauralGraves.curva);
      expect(partes.first, 'equalizer=f=60:t=q:w=0.60:g=-3.0');
      final web = filtrosDeMpv('lavfi=[${partes.join(',')}]');
      expect(web.length, partes.length);
      expect(web.first, (60.0, -3.0));
    });

    test('se suma al ecualizador propio: primero el audífono, luego lo tuyo', () {
      const propio = (-3.0, ['equalizer=f=31:t=o:w=1:g=5']);
      final curva = TipoAudifono.botonAbierto.curva;
      final (previa, partes) = combinarConPropio(propio, curva);
      expect(partes.last, propio.$2.single);
      expect(partes.length, curva.length + 1);
      expect(previa, closeTo(-3.0 + preampCurva(curva), 0.011));
      expect(combinarConPropio(propio, null), propio);
    });
  });

  group('el control', () {
    late Coleccion col;
    late ControlAudifonos c;
    var sonados = 0;

    setUp(() async {
      col = await Coleccion.abrirEn(inMemoryDatabasePath);
      // la base en memoria es la misma en todas las pruebas: se empieza de cero
      await col.guardarEstado('audifonos_perfil', null);
      sonados = 0;
      c = ControlAudifonos.prueba();
      await c.enlazar(col, () async => sonados++, escuchar: false);
    });

    test('la salida sale de los dispositivos: Bluetooth gana, la bocina no lleva perfil', () {
      final bt = salidaAudifonosDe([
        _d('Altavoz', AudioDeviceType.builtInSpeaker),
        _d('Galaxy Buds2 Pro', AudioDeviceType.bluetoothA2dp),
        _d('Micrófono', AudioDeviceType.builtInMic, salida: false),
      ]);
      expect(bt?.clave, 'bt:galaxybuds2pro');
      expect(bt?.bluetooth, isTrue);
      expect(salidaAudifonosDe([_d('x', AudioDeviceType.wiredHeadphones)])?.clave, 'cable');
      expect(salidaAudifonosDe([_d('Altavoz', AudioDeviceType.builtInSpeaker)]), isNull);
    });

    test('se recuerda por audífono y se pone solo al volver a sonar por él', () async {
      const buds = (clave: 'bt:galaxybuds2pro', nombre: 'Galaxy Buds2 Pro', bluetooth: true);
      c.ponerSalida(buds);
      expect(c.sugerido?.id, 'galaxy_buds2_pro');
      expect(c.curvaSonando, isNull);
      await c.elegir(c.sugerido);
      expect(c.curvaSonando, isNotNull);
      expect(sonados, greaterThanOrEqualTo(2));
      expect(c.combinar((0.0, const <String>[])).$2, isNotEmpty);

      c.ponerSalida(null); // pasa a la bocina del teléfono
      expect(c.curvaSonando, isNull);
      expect(c.combinar((0.0, const <String>[])).$2, isEmpty);
      c.ponerSalida(buds);
      expect(c.modeloActual?.id, 'galaxy_buds2_pro');

      // otra vez en la app: se lee lo guardado
      final otro = ControlAudifonos.prueba();
      await otro.enlazar(col, () async {}, escuchar: false);
      otro.ponerSalida(buds);
      expect(otro.modeloActual?.id, 'galaxy_buds2_pro');
      expect(otro.recordados.single.nombre, 'Galaxy Buds2 Pro');
    });

    test('«Antes» suena sin la corrección y el interruptor la apaga sin olvidarla', () async {
      c.ponerSalida((clave: 'cable', nombre: 'Audífonos con cable', bluetooth: false));
      await c.elegir(modeloPorId('generico_cable_intraural'));
      final antes = sonados;
      await c.comparar(true);
      expect(c.curvaSonando, isNull);
      expect(sonados, antes + 1);
      await c.comparar(false);
      expect(c.curvaSonando, isNotNull);
      await c.ponerActivo(false);
      expect(c.curvaSonando, isNull);
      expect(c.modeloActual, isNotNull);
    });

    test('donde el sistema no dice la salida se elige para «este equipo»', () async {
      expect(c.detecta, isFalse);
      expect(c.puedeElegir, isTrue);
      await c.elegir(modeloPorId('sony_xm5'));
      expect(c.salidaParaElegir.clave, 'manual');
      expect(c.curvaSonando, isNotNull);
      // con el sistema diciendo «bocina del teléfono» no se corrige
      c.ponerSalida(null, detecta: true);
      expect(c.puedeElegir, isFalse);
      expect(c.curvaSonando, isNull);
    });
  });

  testWidgets('la pantalla: buscar, elegir, ver la curva y comparar', (t) async {
    final col = await t.runAsync(() => Coleccion.abrirEn(inMemoryDatabasePath));
    await t.runAsync(() => col!.guardarEstado('audifonos_perfil', null));
    final c = ControlAudifonos.prueba();
    await t.runAsync(() => c.enlazar(col!, () async {}, escuchar: false));
    c.ponerSalida((clave: 'bt:wh1000xm4', nombre: 'WH-1000XM4', bluetooth: true));
    await t.pumpWidget(MaterialApp(home: AudifonosPagina(control: c)));
    expect(find.text('Suena por: WH-1000XM4'), findsOneWidget);
    expect(find.textContaining('¿Son unos Sony WH-1000XM4?'), findsOneWidget);

    await t.enterText(find.byKey(const Key('buscar_audifonos')), 'xm4');
    await t.pump();
    expect(find.text('Sony WF-1000XM4'), findsOneWidget);
    await t.tap(find.text('Sony WH-1000XM4').last);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    expect(c.modeloActual?.id, 'sony_xm4');
    expect(find.byType(CustomPaint), findsWidgets);
    expect(find.byKey(const Key('antes_despues')), findsOneWidget);

    await t.tap(find.text('Antes'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
    expect(c.comparando, isTrue);
    expect(find.textContaining('sin corregir'), findsOneWidget);

    // al salir de la pantalla vuelve a sonar corregido
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(c.comparando, isFalse);
  });

  testWidgets('el botón de la hoja de Sonido dice qué perfil está en uso', (t) async {
    final c = ControlAudifonos.prueba();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: BotonAudifonos(control: c))));
    expect(find.text('Perfil de tus audífonos'), findsOneWidget);
    expect(find.textContaining('Busca tu modelo'), findsOneWidget);
  });
}
