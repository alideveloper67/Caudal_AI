import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/seguidores.dart';
import 'package:caudal/ui/paginas/seguidores_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una sesión de mentira que responde las funciones de supabase/seguidores.sql.
class _Sesion extends Sesion {
  _Sesion() : super('yo', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));
  final llamadas = <(String, Map)>[];
  Object? Function(String nombre, Map p)? responder;

  @override
  Future<dynamic> rpc(String nombre, [Map<String, dynamic> parametros = const {}]) async {
    llamadas.add((nombre, parametros));
    final r = responder?.call(nombre, parametros);
    if (r is Exception) throw r;
    return r;
  }
}

Widget _app(Widget hijo) => MaterialApp(
      theme: ThemeData.dark().copyWith(splashFactory: NoSplash.splashFactory),
      home: Scaffold(body: Center(child: hijo)),
    );

void main() {
  group('modelos', () {
    test('perfil_seguimiento completo', () {
      final s = Seguimiento.desde(
          {'seguidores': 12, 'seguidos': 3, 'lo_sigo': true, 'me_sigue': false, 'puedo_seguir': true})!;
      expect(s.seguidores, 12);
      expect(s.seguidos, 3);
      expect(s.loSigo, isTrue);
      expect(s.meSigue, isFalse);
      expect(s.puedoSeguir, isTrue);
      expect(s.mostrarBoton, isTrue);
    });

    test('perfil_seguimiento tolerante: null, texto y números como texto', () {
      expect(Seguimiento.desde(null), isNull);
      expect(Seguimiento.desde('nada'), isNull);
      final s = Seguimiento.desde({'seguidores': '7', 'lo_sigo': 'true', 'seguidos': -4})!;
      expect(s.seguidores, 7);
      expect(s.loSigo, isTrue);
      expect(s.seguidos, 0, reason: 'un número negativo no se enseña');
      expect(s.puedoSeguir, isFalse);
    });

    test('sin poder seguir ni seguirlo, no hay botón', () {
      expect(const Seguimiento(seguidores: 3).mostrarBoton, isFalse);
      expect(const Seguimiento(loSigo: true).mostrarBoton, isTrue, reason: 'siempre se puede dejar de seguir');
    });

    test('resultado de seguir y sus avisos', () {
      final ok = ResultadoSeguir.desde({'estado': 'siguiendo', 'seguidores': 5}, alSeguir: true);
      expect(ok.sigue, isTrue);
      expect(ok.seguidores, 5);
      expect(ok.aviso, isNull);
      final no = ResultadoSeguir.desde({'estado': 'no_disponible', 'seguidores': 0}, alSeguir: true);
      expect(no.sigue, isFalse);
      expect(no.aviso, contains('No puedes seguir'));
      expect(ResultadoSeguir.desde({'estado': 'limite'}, alSeguir: true).aviso, contains('mañana'));
      expect(ResultadoSeguir.desde(null, alSeguir: true).estado, ResultadoSeguir.noDisponible);
      expect(ResultadoSeguir.desde({'estado': 'raro'}, alSeguir: false).estado, ResultadoSeguir.noSigues);
    });

    test('filas de las listas', () {
      final l = Seguidor.lista([
        {'id': 'u1', 'usuario': 'djmax', 'nombre': 'DJ Max', 'foto_url': 'u1/avatar.jpg',
          'desde': '2026-12-01T10:00:00Z', 'lo_sigo': false, 'me_sigue': true, 'es_yo': false},
        {'id': 'u2', 'usuario': 'ana', 'nombre': '', 'lo_sigo': true},
        {'id': 'u3', 'usuario': '  '},
        'basura',
        {'id': 'yo', 'usuario': 'yo', 'es_yo': true},
      ]);
      expect(l.map((x) => x.usuario), ['djmax', 'ana', 'yo']);
      expect(l[0].visible, 'DJ Max');
      expect(l[0].desde, isNotNull);
      expect(l[0].textoBoton, 'Seguir de vuelta');
      expect(l[1].visible, 'ana');
      expect(l[1].textoBoton, 'Siguiendo');
      expect(l[2].esYo, isTrue);
      expect(l[0].conLoSigo(true).textoBoton, 'Siguiendo');
      expect(Seguidor.lista(null), isEmpty);
    });

    test('números cortos', () {
      expect(numeroCorto(0), '0');
      expect(numeroCorto(9999), '9999');
      expect(numeroCorto(12345), '12,3 mil');
      expect(numeroCorto(100000), '100 mil');
      expect(numeroCorto(1250000), '1,3 M');
      expect(numeroCorto(2000000), '2 M');
    });
  });

  group('la capa de datos', () {
    test('manda el usuario limpio y la búsqueda', () async {
      final s = _Sesion()..responder = (n, p) => n == 'seguidores_de' ? [{'usuario': 'ana'}] : null;
      final api = SeguidoresApi(s);
      final l = await api.seguidores('@DJMax ', busqueda: ' an ', desde: 30);
      expect(l.single.usuario, 'ana');
      expect(s.llamadas.single.$1, 'seguidores_de');
      expect(s.llamadas.single.$2,
          {'p_usuario': 'djmax', 'p_limite': SeguidoresApi.porPagina, 'p_desde': 30, 'p_busqueda': 'an'});
      await api.seguidos('ana');
      expect(s.llamadas.last.$1, 'seguidos_de');
      expect(await api.de('ana'), isNull);
    });

    test('el control: seguir al instante y quedarse con el número del servidor', () async {
      final s = _Sesion()
        ..responder = (n, p) => switch (n) {
              'perfil_seguimiento' => {'seguidores': 10, 'seguidos': 2, 'lo_sigo': false, 'puedo_seguir': true},
              'seguir' => {'estado': 'siguiendo', 'seguidores': 12},
              'dejar_de_seguir' => {'estado': 'no_sigues', 'seguidores': 11},
              _ => null,
            };
      final c = SeguimientoControl(SeguidoresApi(s), 'djmax');
      await c.cargar();
      expect(c.dato!.seguidores, 10);
      final f = c.alternar();
      expect(c.dato!.loSigo, isTrue, reason: 'se marca antes de que responda el servidor');
      expect(c.dato!.seguidores, 11);
      expect(await f, isNull);
      expect(c.dato!.seguidores, 12);
      expect(await c.alternar(), isNull);
      expect(c.dato!.loSigo, isFalse);
      expect(c.dato!.seguidores, 11);
      c.dispose();
    });

    test('el control vuelve atrás si no se puede seguir o no hay red', () async {
      final s = _Sesion()
        ..responder = (n, p) => switch (n) {
              'perfil_seguimiento' => {'seguidores': 4, 'lo_sigo': false, 'puedo_seguir': true},
              'seguir' => {'estado': 'no_disponible', 'seguidores': 0},
              _ => null,
            };
      final c = SeguimientoControl(SeguidoresApi(s), 'priv');
      await c.cargar();
      expect(await c.alternar(), contains('No puedes seguir'));
      expect(c.dato!.loSigo, isFalse);
      expect(c.dato!.seguidores, 4);
      s.responder = (n, p) => const SinConexion();
      expect(await c.alternar(), contains('No hay conexión'));
      expect(c.dato!.seguidores, 4);
      expect(c.ocupado, isFalse);
      c.dispose();
    });
  });

  group('pantalla', () {
    testWidgets('botón Seguir / Siguiendo', (t) async {
      var toques = 0;
      await t.pumpWidget(_app(BotonSeguir(sigo: false, alPulsar: () => toques++)));
      expect(find.text('Seguir'), findsOneWidget);
      await t.tap(find.text('Seguir'));
      expect(toques, 1);
      await t.pumpWidget(_app(BotonSeguir(sigo: true, alPulsar: () => toques++)));
      await t.pumpAndSettle();
      expect(find.text('Siguiendo'), findsOneWidget);
      await t.pumpWidget(_app(BotonSeguir(sigo: true, ocupado: true, alPulsar: () => toques++)));
      await t.tap(find.text('Siguiendo'));
      expect(toques, 1, reason: 'mientras trabaja no se puede tocar');
    });

    testWidgets('contadores tocables y «Te sigue»', (t) async {
      final s = _Sesion()
        ..responder = (n, p) => switch (n) {
              'perfil_seguimiento' => {'seguidores': 1, 'seguidos': 12345, 'me_sigue': true, 'puedo_seguir': true},
              _ => <Object>[],
            };
      final c = SeguimientoControl(SeguidoresApi(s), 'djmax');
      await c.cargar();
      await t.pumpWidget(_app(Column(mainAxisSize: MainAxisSize.min, children: [
        ContadoresSeguimiento(control: c, nombre: 'DJ Max'),
        BotonSeguirPerfil(control: c),
      ])));
      expect(find.text('1'), findsOneWidget);
      expect(find.text('seguidor'), findsOneWidget, reason: 'singular con 1');
      expect(find.text('12,3 mil'), findsOneWidget);
      expect(find.text('Te sigue'), findsOneWidget);
      expect(find.text('Seguir de vuelta'), findsOneWidget);
      await t.tap(find.text('seguidos'));
      await t.pumpAndSettle();
      expect(find.text('Seguidores'), findsOneWidget, reason: 'se abrió la página de las listas');
      expect(find.text('Todavía no sigue a nadie'), findsOneWidget, reason: 'abre en «Seguidos», vacía');
      expect(s.llamadas.any((l) => l.$1 == 'seguidos_de'), isTrue);
      c.dispose();
    });

    testWidgets('fila de una persona', (t) async {
      var abrir = 0, seguir = 0;
      const x = Seguidor(id: 'u1', usuario: 'djmax', nombre: 'DJ Max', meSigue: true);
      await t.pumpWidget(_app(FilaSeguidor(seguidor: x, alAbrir: () => abrir++, alSeguir: () => seguir++)));
      expect(find.text('DJ Max'), findsOneWidget);
      expect(find.text('@djmax · te sigue'), findsOneWidget);
      await t.tap(find.text('Seguir de vuelta'));
      await t.tap(find.text('DJ Max'));
      expect((seguir, abrir), (1, 1));
      const yo = Seguidor(id: 'yo', usuario: 'yo', esYo: true);
      await t.pumpWidget(_app(FilaSeguidor(seguidor: yo, alAbrir: () {})));
      expect(find.text('Tú'), findsOneWidget);
      expect(find.byType(BotonSeguir), findsNothing);
    });
  });
}
