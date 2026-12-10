// Dos fallos de Android que no deben volver:
//  1) la pantalla negra al abrir Caudal con el proceso ya vivo (el motor lo había despertado el
//     servicio de música, sin pantalla, y main() se quedaba colgada antes de runApp);
//  2) la sesión que se cerraba sola (tokens de renovación presentados dos veces o ya viejos).
import 'dart:async';
import 'dart:convert';

import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/vida_app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Sesion sesion(String refresh, {Duration vida = const Duration(hours: 1)}) =>
      Sesion('u1', 'acceso-$refresh', refresh, DateTime.now().add(vida));

  group('Renovador: una renovación a la vez y nunca un token viejo al servidor', () {
    test('dos partes de la app con el mismo token: un solo pedido y el mismo resultado', () async {
      final llega = Completer<Sesion>();
      final presentados = <String>[];
      final r = Renovador((t) {
        presentados.add(t);
        return llega.future;
      });
      final a = r.renovar('r1');
      final b = r.renovar('r1');
      llega.complete(sesion('r2'));
      expect((await a).refresh, 'r2');
      expect((await b).refresh, 'r2');
      expect(presentados, ['r1']);
    });

    test('un token que esta app ya cambió no se vuelve a presentar', () async {
      final presentados = <String>[];
      var n = 1;
      final r = Renovador((t) async {
        presentados.add(t);
        n++;
        return sesion('r$n');
      });
      expect((await r.renovar('r1')).refresh, 'r2');
      // otra copia de la sesión se quedó con r1: recibe r2 sin ir al servidor
      expect((await r.renovar('r1')).refresh, 'r2');
      expect(presentados, ['r1']);
    });

    test('si lo ya renovado venció, se renueva con el token MÁS NUEVO, no con el viejo', () async {
      final presentados = <String>[];
      var reloj = DateTime(2026, 12, 9, 10);
      var n = 1;
      final r = Renovador((t) async {
        presentados.add(t);
        n++;
        return Sesion('u1', 'a$n', 'r$n', reloj.add(const Duration(hours: 1)));
      }, reloj: () => reloj);
      await r.renovar('r1'); // r1 -> r2
      reloj = reloj.add(const Duration(minutes: 59));
      await r.renovar('r2'); // r2 -> r3
      reloj = reloj.add(const Duration(minutes: 59));
      // alguien con r1 (dos cambios atrás: Supabase borraría la sesión entera)
      expect((await r.renovar('r1')).refresh, 'r4');
      expect(presentados, ['r1', 'r2', 'r3']);
    });

    test('con tokens distintos, la segunda espera a que termine la primera', () async {
      final primera = Completer<Sesion>();
      final presentados = <String>[];
      final r = Renovador((t) {
        presentados.add(t);
        return t == 'r1' ? primera.future : Future.value(sesion('x2'));
      });
      final a = r.renovar('r1');
      final b = r.renovar('x1');
      await Future<void>.delayed(Duration.zero);
      expect(presentados, ['r1']); // la segunda aún no salió
      primera.complete(sesion('r2'));
      await a;
      expect((await b).refresh, 'x2');
      expect(presentados, ['r1', 'x1']);
    });

    test('sin red: el error se comparte y la siguiente vez se reintenta', () async {
      var veces = 0;
      final r = Renovador((t) async {
        veces++;
        if (veces == 1) throw const SinConexion();
        return sesion('r2');
      });
      await expectLater(r.renovar('r1'), throwsA(isA<SinConexion>()));
      expect((await r.renovar('r1')).refresh, 'r2');
      expect(veces, 2);
    });

    test('cada quien recibe su copia (cambiar una no cambia las demás)', () async {
      final r = Renovador((t) async => sesion('r2'));
      final a = await r.renovar('r1');
      a.refresh = 'tocado';
      expect((await r.renovar('r1')).refresh, 'r2');
    });
  });

  group('Solo se cierra la sesión si Supabase lo dice', () {
    test('token ya usado o inexistente (JSON de Supabase): sí', () {
      expect(Nube.sesionInvalida(400,
          '{"code":"refresh_token_already_used","message":"Invalid Refresh Token: Already Used"}'), isTrue);
      expect(Nube.sesionInvalida(400,
          '{"error":"invalid_grant","error_description":"Invalid Refresh Token: Refresh Token Not Found"}'), isTrue);
    });

    test('una página HTML (portal wifi, proxy) que diga «invalid refresh»: nunca', () {
      expect(Nube.sesionInvalida(400, '<html>Invalid refresh token, please log in to the wifi</html>'), isFalse);
      expect(Nube.sesionInvalida(401, 'invalid_grant'), isFalse);
      expect(Nube.sesionInvalida(500, '{"error":"invalid_grant"}'), isFalse);
    });

    test('un 200 sin los dos tokens es como no tener red (no se guarda un token vacío)', () {
      expect(() => Nube.sesionDeRespuesta('<html>Bienvenido al wifi</html>'), throwsA(isA<SinConexion>()));
      expect(() => Nube.sesionDeRespuesta('{"access_token":"a"}'), throwsA(isA<SinConexion>()));
      expect(() => Nube.sesionDeRespuesta('{"access_token":"a","refresh_token":""}'), throwsA(isA<SinConexion>()));
      final s = Nube.sesionDeRespuesta(
          '{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"u1"}}');
      expect(s.refresh, 'r');
      expect(s.userId, 'u1');
    });

    test('token de acceso vencido según el servidor: se renueva y reintenta', () {
      expect(Sesion.accesoVencido(401, '{"code":"PGRST303","message":"JWT expired"}'), isTrue);
      expect(Sesion.accesoVencido(401, '{"message":"permiso"}'), isFalse);
      expect(Sesion.accesoVencido(500, 'JWT expired'), isFalse);
    });
  });

  group('Al abrir no se gasta una renovación si el token de acceso aún vale', () {
    final ahora = DateTime(2026, 12, 9, 10);
    Map<String, dynamic> g(Duration resta) => {
          'id': 'u1', 'refresh': 'r1', 'acceso': 'a1',
          'expira': ahora.add(resta).millisecondsSinceEpoch,
        };

    test('vigente un buen rato: se usa', () {
      final s = Cuentas.sesionVigente(g(const Duration(minutes: 40)), ahora: ahora);
      expect(s?.acceso, 'a1');
      expect(s?.refresh, 'r1');
    });

    test('por vencer, vencido, reloj cambiado o sin token guardado: se renueva', () {
      expect(Cuentas.sesionVigente(g(const Duration(minutes: 3)), ahora: ahora), isNull);
      expect(Cuentas.sesionVigente(g(const Duration(minutes: -10)), ahora: ahora), isNull);
      expect(Cuentas.sesionVigente(g(const Duration(hours: 30)), ahora: ahora), isNull);
      expect(Cuentas.sesionVigente({'id': 'u1', 'refresh': 'r1'}, ahora: ahora), isNull);
    });

    test('recordada con token vigente no llama a la nube; recordar guarda el acceso', () async {
      SharedPreferences.setMockInitialValues({});
      final c = Cuenta(id: 'u1', usuario: 'ana', nombre: 'Ana', sesion: sesion('r1'));
      await Cuentas.recordar(c);
      final p = await SharedPreferences.getInstance();
      final guardado = jsonDecode(p.getString('cuenta.sesion')!) as Map;
      expect(guardado['acceso'], 'acceso-r1');
      expect(guardado['expira'], isA<int>());
      var llamadas = 0;
      final abierta = await Cuentas.recordada(
          sinRed: () async => false,
          renovar: (_) async {
            llamadas++;
            return sesion('r2');
          });
      expect(llamadas, 0);
      expect(abierta!.sesion!.refresh, 'r1');
      expect(abierta.sesion!.acceso, 'acceso-r1');
      expect(abierta.sinConexion, isFalse);
    });
  });

  group('Arranque sin pantalla (Android)', () {
    testWidgets('la cuenta espera a la pantalla; barras y orientación van cuando la hay', (t) async {
      VidaApp.iniciar();
      VidaApp.reiniciarVentanaParaPruebas();
      expect(VidaApp.esperaVentana, isTrue); // flutter_test simula Android
      var lista = false;
      unawaited(VidaApp.ventanaLista().then((_) => lista = true));
      var barras = 0;
      VidaApp.alHaberVentana(() => barras++);
      await t.pump();
      expect(lista, isFalse);   // sin pantalla: nada
      expect(barras, 0);
      VidaApp.senalParaPruebas(estado: AppLifecycleState.resumed);
      await t.pump();
      expect(lista, isTrue);
      expect(barras, 1);
      VidaApp.senalParaPruebas(estado: AppLifecycleState.paused);
      VidaApp.senalParaPruebas(estado: AppLifecycleState.resumed);
      expect(barras, 2);        // al volver se reponen (la actividad pudo rehacerse)
      VidaApp.appMontada = true;
      await t.pump(const Duration(seconds: 3));
      VidaApp.primerPlano.value = true;
    });

    testWidgets('el aviso «repintar» de MainActivity también cuenta como pantalla', (t) async {
      VidaApp.iniciar();
      VidaApp.reiniciarVentanaParaPruebas();
      await t.binding.defaultBinaryMessenger.handlePlatformMessage('caudal/vida',
          const StandardMethodCodec().encodeMethodCall(const MethodCall('repintar')), (_) {});
      expect(VidaApp.hayVentana, isTrue);
      VidaApp.appMontada = true;
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('red de seguridad: si main no llegó a runApp, se monta al ver la pantalla', (t) async {
      VidaApp.iniciar();
      VidaApp.reiniciarVentanaParaPruebas();
      var montajes = 0;
      VidaApp.montar = () => montajes++;
      // MainActivity pregunta y el motor contesta la verdad
      ByteData? respuesta;
      await t.binding.defaultBinaryMessenger.handlePlatformMessage('caudal/vida',
          const StandardMethodCodec().encodeMethodCall(const MethodCall('estado')), (d) => respuesta = d);
      expect(const StandardMethodCodec().decodeEnvelope(respuesta!), {'montada': false});
      VidaApp.senalParaPruebas(tamano: const Size(1080, 2400));
      await t.pump(const Duration(seconds: 3));
      expect(montajes, 1);
      expect(VidaApp.appMontada, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(montajes, 1);      // una sola vez
    });

    testWidgets('si main sí montó la app, la red de seguridad no hace nada', (t) async {
      VidaApp.iniciar();
      VidaApp.reiniciarVentanaParaPruebas();
      var montajes = 0;
      VidaApp.montar = () => montajes++;
      VidaApp.appMontada = true;
      VidaApp.senalParaPruebas(estado: AppLifecycleState.resumed);
      await t.pump(const Duration(seconds: 3));
      expect(montajes, 0);
    });
  });
}
