// Tono de notificación propio (beneficio de donador): lista cerrada igual a la base y a Android, archivos
// de sonido cortos, lo elegido por la cuenta, la escucha previa y la pantalla de Beneficios. Sin red.
import 'dart:io';
import 'dart:typed_data';

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/beneficios_donador.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/notificaciones.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/premium.dart';
import 'package:caudal/nucleo/social.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/nucleo/tonos_aviso.dart';
import 'package:caudal/reproduccion/jugador.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/premium/beneficios_donador_pagina.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sesion extends Sesion {
  _Sesion() : super('11111111-1111-1111-1111-111111111111', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));

  Object? premium = {'premium': true, 'tipo': 'donador', 'vence': null};
  Object? miTono = {'tono': 'gota', 'puede': true};
  bool fallaPatch = false;
  final enviados = <(String, String, Object?)>[];

  Iterable<Map> get patches => enviados.where((e) => e.$1 == 'PATCH').map((e) => e.$3 as Map);

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    enviados.add((metodo, ruta, cuerpo));
    if (ruta == 'rpc/mi_premium') return premium;
    if (ruta == 'rpc/mi_tono_aviso') return miTono;
    if (metodo == 'PATCH') {
      if (fallaPatch) throw const SinConexion();
      return null;
    }
    if (metodo == 'GET') return [];
    return null;
  }
}

class _JugadorFalso implements Jugador {
  final llamadas = <String>[];
  final abiertos = <String>[];

  @override
  Future<void> setVolume(double v) async => llamadas.add('volumen');

  @override
  Future<void> open(dynamic f, {Duration? inicio, bool play = true}) async {
    llamadas.add('abrir');
    abiertos.add((f as Fuente).archivo);
  }

  @override
  Future<void> dispose() async => llamadas.add('soltar');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Reproductor extends ChangeNotifier implements Reproductor {
  @override
  Future<void> dispose() async => super.dispose();
  @override
  Json? get actual => null;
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
      cuenta: Cuenta(id: 'yo', usuario: 'ana', nombre: 'Ana Luz', sesion: sesion),
      ajustes: await Ajustes.cargar('prueba'),
      coleccion: _Coleccion(),
      reproductor: _Reproductor(),
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    );

Future<void> _montar(WidgetTester t, Servicios s, Widget hijo) async {
  t.view.physicalSize = const Size(411, 3600) * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(s: s, child: MaterialApp(theme: temaCaudal(), home: hijo)));
  await t.pump(const Duration(milliseconds: 200));
}

/// La duración de un .ogg: la posición (en muestras) de su última página / la frecuencia de muestreo.
double _duracionOgg(Uint8List b) {
  final d = ByteData.sublistView(b);
  final frec = d.getUint32(40, Endian.little); // cabecera de identificación de Vorbis
  for (var i = b.length - 4; i >= 0; i--) {
    if (b[i] == 0x4F && b[i + 1] == 0x67 && b[i + 2] == 0x67 && b[i + 3] == 0x53) {
      return d.getUint64(i + 6, Endian.little) / frec;
    }
  }
  return double.infinity;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Premium.i.reiniciar();
    MisBeneficiosDonador.i.reiniciar();
    MiTonoAviso.i.reiniciar();
  });

  group('Lista y archivos', () {
    test('la lista es la misma que acepta la base', () {
      final sql = File('../supabase/tono_donador.sql').readAsStringSync();
      final i = sql.indexOf('function public.tonos_aviso_validos()');
      final ini = sql.indexOf('array[', i);
      final fin = sql.indexOf(']', ini);
      final claves = RegExp(r"'([a-z_]+)'").allMatches(sql.substring(ini, fin)).map((m) => m.group(1)!).toList();
      expect(claves, TonosAviso.claves);
      expect(TonosAviso.tonos.length, inInclusiveRange(9, 13)); // 8–12 tonos + «Sonido normal»
    });

    test('Android conoce todos los tonos (canal y sonido de res/raw)', () {
      final kt = File('android/app/src/main/kotlin/com/kevinrr/caudal/NotificacionesCaudal.kt').readAsStringSync();
      for (final t in TonosAviso.tonos.where((t) => !t.normal)) {
        expect(kt, contains('"${t.clave}" to ("${t.nombre}" to R.raw.tono_${t.clave})'), reason: t.clave);
      }
    });

    test('cada tono existe, es OGG, pesa poco y dura como mucho 1,5 s', () {
      for (final t in TonosAviso.tonos.where((t) => !t.normal)) {
        for (final ruta in ['assets/tonos/${t.clave}.ogg', 'android/app/src/main/res/raw/tono_${t.clave}.ogg']) {
          final f = File(ruta);
          expect(f.existsSync(), isTrue, reason: ruta);
          final b = f.readAsBytesSync();
          expect(String.fromCharCodes(b.sublist(0, 4)), 'OggS', reason: ruta);
          expect(b.length, lessThan(40 * 1024), reason: ruta);
          expect(_duracionOgg(b), lessThanOrEqualTo(1.5), reason: ruta);
          expect(_duracionOgg(b), greaterThan(0.3), reason: ruta);
        }
      }
      final pub = File('pubspec.yaml').readAsStringSync();
      expect(pub, contains('- assets/tonos/'));
    });

    test('claves limpias', () {
      expect(TonosAviso.clave(' Kalimba '), 'kalimba');
      expect(TonosAviso.clave('cancion-famosa'), TonosAviso.normal);
      expect(TonosAviso.clave(null), TonosAviso.normal);
      expect(TonosAviso.def('nada').normal, isTrue);
    });
  });

  group('Ajustes de quien recibe', () {
    test('«Tonos de donadores» existe y viene encendido', () async {
      final t = AjustesNotificaciones.tipos.firstWhere((t) => t.clave == TonosAviso.interruptor);
      expect(t.titulo, 'Tonos de donadores');
      expect(t.defecto, isTrue);
      expect(await AjustesNotificaciones.leer(TonosAviso.interruptor), isTrue);
      await AjustesNotificaciones.guardar(TonosAviso.interruptor, false);
      // lo nativo lo lee como flutter.caudal_notif_tonos_donador
      final p = await SharedPreferences.getInstance();
      expect(p.getBool('caudal_notif_tonos_donador'), isFalse);
    });

    test('Android lo respeta: interruptor, canal normal silenciado y canal de tono apagado', () {
      final kt = File('android/app/src/main/kotlin/com/kevinrr/caudal/NotificacionesCaudal.kt').readAsStringSync();
      expect(kt, contains('AjustesAviso.activo(ctx, "tonos_donador")'));
      expect(kt, contains('base.importance < NotificationManager.IMPORTANCE_DEFAULT'));
      expect(kt, contains('propio.importance == NotificationManager.IMPORTANCE_NONE'));
      expect(kt, contains('"Mensajes · tono \${t.first}"'));
    });
  });

  group('Lo mío', () {
    test('carga de la nube y guarda con PATCH', () async {
      final ses = _Sesion();
      final social = Social(ses);
      await MiTonoAviso.i.cargar('yo', social);
      expect(MiTonoAviso.i.tono, 'gota');
      await MiTonoAviso.i.guardar(social, 'Arpa');
      expect(ses.patches.last, {'tono_aviso': 'arpa'});
      expect(MiTonoAviso.i.tono, 'arpa');
      // recordado en el teléfono para la próxima vez (otra cuenta no lo ve)
      MiTonoAviso.i.reiniciar();
      await MiTonoAviso.i.cargar('yo', null);
      expect(MiTonoAviso.i.tono, 'arpa');
      MiTonoAviso.i.reiniciar();
      await MiTonoAviso.i.cargar('otra', null);
      expect(MiTonoAviso.i.tono, TonosAviso.normal);
    });

    test('si no se guarda, vuelve al de antes con un mensaje claro', () async {
      final ses = _Sesion()..fallaPatch = true;
      final social = Social(ses);
      await MiTonoAviso.i.cargar('yo', social);
      await expectLater(MiTonoAviso.i.guardar(social, 'pixel'),
          throwsA(isA<ErrorNube>().having((e) => e.mensaje, 'mensaje', contains('Sin internet'))));
      expect(MiTonoAviso.i.tono, 'gota');
    });

    test('sin la función en la base no pasa nada', () async {
      final ses = _Sesion()..miTono = null;
      await MiTonoAviso.i.cargar('yo', Social(ses));
      expect(MiTonoAviso.i.tono, TonosAviso.normal);
    });
  });

  group('Escucha previa', () {
    late Directory carpeta;
    late _JugadorFalso motor;
    var creados = 0;
    EscuchaTono hacer({bool falla = false}) => EscuchaTono(
          fabrica: () {
            if (falla) throw StateError('sin motor');
            creados++;
            return motor;
          },
          carpeta: () async => carpeta,
          cargarAsset: (a) async => Uint8List.fromList(List.filled(64, 7)),
          duracion: const Duration(milliseconds: 400),
        );

    setUp(() {
      carpeta = Directory.systemTemp.createTempSync('tonos_aviso');
      motor = _JugadorFalso();
      creados = 0;
    });
    tearDown(() => carpeta.deleteSync(recursive: true));

    test('suena el archivo del tono y marca cuál suena', () async {
      final e = hacer();
      await e.escuchar('kalimba');
      expect(e.sonados, 1);
      expect(e.sonando, 'kalimba');
      expect(motor.abiertos.single, endsWith('kalimba_v1.ogg'));
      await e.escuchar('gota');
      expect(creados, 1, reason: 'un solo motor');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(e.sonando, isNull);
      await e.soltar();
      expect(motor.llamadas.last, 'soltar');
    });

    test('«Sonido normal» no suena; un fallo no rompe nada', () async {
      final e = hacer();
      await e.escuchar(TonosAviso.normal);
      expect(e.sonados, 0);
      final mala = hacer(falla: true);
      await mala.escuchar('arpa');
      expect(mala.sonados, 0);
    });
  });

  group('Pantalla de Beneficios', () {
    testWidgets('sin beneficios: escucha el tono, pero con candado y sin guardar', (t) async {
      final ses = _Sesion()..premium = {'premium': false, 'tipo': null, 'vence': null};
      final s = await _servicios(ses);
      final motor = _JugadorFalso();
      final escucha = EscuchaTono(fabrica: () => motor, carpeta: () async => Directory.systemTemp,
          cargarAsset: (a) async => Uint8List.fromList(List.filled(64, 7)));
      await _montar(t, s, BeneficiosDonadorPagina(escucha: escucha));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Tono de tus mensajes'), findsOneWidget);
      await t.tap(find.bySemanticsLabel(RegExp('^Kalimba, bloqueado')));
      await t.pump(const Duration(milliseconds: 300));
      expect(escucha.sonando, 'kalimba', reason: 'la escucha previa arrancó');
      expect(ses.patches, isEmpty);
      expect(find.bySemanticsLabel(RegExp('^Sonido normal, bloqueado')), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('donador: el tono elegido suena y se guarda', (t) async {
      final ses = _Sesion();
      final s = await _servicios(ses);
      await Premium.i.iniciar('yo', Social(ses));
      final motor = _JugadorFalso();
      final escucha = EscuchaTono(fabrica: () => motor, carpeta: () async => Directory.systemTemp,
          cargarAsset: (a) async => Uint8List.fromList(List.filled(64, 7)));
      await _montar(t, s, BeneficiosDonadorPagina(escucha: escucha));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.bySemanticsLabel('Acorde feliz'));
      await t.pump(const Duration(milliseconds: 300));
      expect(ses.patches.last, {'tono_aviso': 'acorde'});
      expect(escucha.sonando, 'acorde');
      expect(MiTonoAviso.i.tono, 'acorde');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
      Premium.i.reiniciar();
    });
  });
}
