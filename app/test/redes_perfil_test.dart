import 'dart:convert';
import 'dart:io';

import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/redes_perfil.dart';
import 'package:caudal/ui/paginas/redes_perfil_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Normalización de las redes del perfil. Los casos son LOS MISMOS que prueba el servidor
/// (supabase/pruebas/redes_perfil_casos.json): si una regla cambia en un lado, esta prueba lo nota.
void main() {
  final casos = (jsonDecode(File('../supabase/pruebas/redes_perfil_casos.json').readAsStringSync())
      as Map<String, dynamic>)['casos'] as List;

  group('casos compartidos con el servidor', () {
    test('hay casos para todas las redes', () {
      final redes = {for (final c in casos) (c as List)[0]};
      expect(redes, {for (final r in RedSocial.values) r.clave});
    });
    for (final c in casos) {
      final red = RedSocial.de((c as List)[0] as String)!;
      final entrada = c[1] as String;
      final esperado = c[2] as String?;
      test('${red.clave}: «$entrada»', () {
        if (esperado == 'ERROR') {
          expect(() => RedesPerfil.normalizar(red, entrada), throwsA(isA<RedNoValida>()));
        } else {
          expect(RedesPerfil.normalizar(red, entrada), esperado);
          // normalizar lo normalizado da lo mismo
          if (esperado != null) expect(RedesPerfil.normalizar(red, esperado), esperado);
        }
      });
    }
  });

  group('mensajes', () {
    test('dicen de qué red es el enlace ajeno', () {
      expect(
          () => RedesPerfil.normalizar(RedSocial.instagram, 'https://www.tiktok.com/@dj'),
          throwsA(predicate((e) => e is RedNoValida && e.mensaje.contains('no es de Instagram'))));
    });
    test('revisar devuelve el primer error con el nombre de la red', () {
      final m = RedesPerfil.revisar({RedSocial.instagram: '@dj', RedSocial.x: 'https://x.com/home'});
      expect(m, startsWith('X (Twitter): '));
      expect(RedesPerfil.revisar({RedSocial.web: 'javascript:alert(1)'}), contains('https://'));
      expect(RedesPerfil.revisar({RedSocial.instagram: '@dj', RedSocial.web: ''}), isNull);
    });
  });

  group('lo que llega del servidor', () {
    test('se descarta lo raro y se ordena', () {
      final l = RedesPerfil.desde([
        {'red': 'web', 'url': 'https://tumusica.com'},
        {'red': 'web', 'url': 'javascript:alert(1)'},
        {'red': 'instagram', 'url': 'https://www.instagram.com/dj'},
        {'red': 'instagram', 'url': 'https://www.instagram.com/otro'},
        {'red': 'myspace', 'url': 'https://myspace.com/dj'},
        {'red': 'x', 'url': 'https://evil.com/x'},
        'basura',
        {'red': 'tiktok'},
      ]);
      expect(l, const [
        RedPerfil(RedSocial.instagram, 'https://www.instagram.com/dj'),
        RedPerfil(RedSocial.web, 'https://tumusica.com'),
      ]);
      expect(RedesPerfil.desde(null), isEmpty);
      expect(RedesPerfil.desde({'x': 1}), isEmpty);
    });
    test('se enseña el @ o el dominio', () {
      expect(const RedPerfil(RedSocial.instagram, 'https://www.instagram.com/dj.alex').visible, '@dj.alex');
      expect(const RedPerfil(RedSocial.tiktok, 'https://www.tiktok.com/@dj').visible, '@dj');
      expect(const RedPerfil(RedSocial.youtube, 'https://www.youtube.com/@canal').visible, '@canal');
      expect(const RedPerfil(RedSocial.web, 'https://www.tumusica.com/agenda').visible, 'tumusica.com/agenda');
    });
  });

  group('api', () {
    test('guardar manda todas las redes y lee lo que quedó', () async {
      late Map<String, dynamic> enviado;
      final api = RedesPerfilApi((n, p) async {
        expect(n, 'guardar_redes_perfil');
        enviado = p;
        return [
          {'red': 'instagram', 'url': 'https://www.instagram.com/dj'},
        ];
      });
      final r = await api.guardar({RedSocial.instagram: ' @dj ', RedSocial.web: ''});
      expect(enviado, {
        'p_redes': {'instagram': '@dj', 'web': ''},
      });
      expect(r.single.red, RedSocial.instagram);
    });
    test('leer: un perfil que no se puede ver (o sin el archivo aplicado) da null', () async {
      expect(await RedesPerfilApi((n, p) async => null).de('ana'), isNull);
      expect(await RedesPerfilApi((n, p) async => throw const ErrorNube('no existe')).de('ana'), isNull);
      expect(() => RedesPerfilApi((n, p) async => throw const SinConexion()).de('ana'), throwsA(isA<SinConexion>()));
    });
  });

  group('pantalla', () {
    testWidgets('la fila enseña un botón por red con su nombre', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: FilaRedesPerfil(redes: [
            RedPerfil(RedSocial.instagram, 'https://www.instagram.com/dj'),
            RedPerfil(RedSocial.web, 'https://tumusica.com'),
          ]),
        ),
      ));
      expect(find.byType(BotonRed), findsNWidgets(2));
      expect(find.bySemanticsLabel(RegExp('Instagram')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Web')), findsOneWidget);
    });
    testWidgets('sin redes no ocupa nada', (t) async {
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: FilaRedesPerfil(redes: []))));
      expect(find.byType(BotonRed), findsNothing);
    });
    testWidgets('el editor avisa al momento si el enlace no es de la red', (t) async {
      final control = ControlRedes();
      control.cargar(const [RedPerfil(RedSocial.instagram, 'https://www.instagram.com/dj')]);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: EditorRedesPerfil(control: control))),
      ));
      expect(find.text('https://www.instagram.com/dj'), findsOneWidget);
      expect(control.cambio, isFalse);
      await t.enterText(find.byType(TextField).first, 'https://www.tiktok.com/@dj');
      await t.pump();
      expect(find.textContaining('no es de Instagram'), findsOneWidget);
      expect(control.cambio, isTrue);
      expect(control.revisar(), isNotNull);
      control.dispose();
    });
  });
}
