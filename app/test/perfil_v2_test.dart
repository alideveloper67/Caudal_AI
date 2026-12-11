// Perfil v2: la música que suena sola al entrar a un perfil es solo de donadores (lo dice el servidor con
// 'suena_sola', supabase/perfil_v2.sql), la cifra de amigos y la fila de botones (Agregar, Seguir, Me gusta, ⋯).
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/nucleo/social.dart' show Relacion;
import 'package:caudal/ui/paginas/perfil_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _ps({Object? suena, Object? premium, Object? amigos, bool presentacion = true}) => {
      'es_mio': false,
      'presentacion': presentacion ? {'video_id': 'abc', 'titulo': 'Intro', 'artista': 'Yo', 'inicio': 5} : null,
      'suena_sola': ?suena,
      'dueno_premium': ?premium,
      'amigos': ?amigos,
    };

void main() {
  group('la presentación suena sola solo en perfiles de donadores', () {
    test('donador: suena sola en el perfil ajeno', () {
      final ps = PerfilSocial.desde(_ps(suena: true, premium: true, amigos: 12))!;
      expect(ps.suenaSola, isTrue);
      expect(ps.duenoPremium, isTrue);
      expect(ps.amigos, 12);
      expect(presentacionSuenaSola(ps, propio: false), isTrue);
    });

    test('nunca en el propio', () {
      final ps = PerfilSocial.desde(_ps(suena: true, premium: true))!;
      expect(presentacionSuenaSola(ps, propio: true), isFalse);
    });

    test('sin beneficios: no suena sola (queda el botón)', () {
      final ps = PerfilSocial.desde(_ps(suena: false, premium: false))!;
      expect(ps.presentacion, isNotNull);
      expect(presentacionSuenaSola(ps, propio: false), isFalse);
    });

    test('una base sin perfil_v2.sql (sin la clave) nunca deja sonar nada solo', () {
      final ps = PerfilSocial.desde(_ps())!;
      expect(ps.suenaSola, isFalse);
      expect(ps.amigos, isNull, reason: 'sin la cifra, no se inventa un cero');
      expect(presentacionSuenaSola(ps, propio: false), isFalse);
    });

    test('sin presentación no hay nada que sonar', () {
      final ps = PerfilSocial.desde(_ps(suena: true, presentacion: false))!;
      expect(presentacionSuenaSola(ps, propio: false), isFalse);
    });

    test('copiar conserva lo nuevo', () {
      final ps = PerfilSocial.desde(_ps(suena: true, premium: true, amigos: 3))!.copiar(nota: null);
      expect((ps.suenaSola, ps.duenoPremium, ps.amigos), (true, true, 3));
    });
  });

  Future<void> pintar(WidgetTester t, Widget w, {double ancho = 390}) async {
    t.view.physicalSize = Size(ancho, 400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: temaCaudal(),
      home: Scaffold(body: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: w)),
    ));
  }

  AccionesPerfil ajena(String relacion, {bool sigo = false, bool meSigue = false, List<String>? pulsados}) =>
      AccionesPerfil(
        relacion: relacion,
        alAmistad: () => pulsados?.add('amistad'),
        alEscribir: () => pulsados?.add('mensaje'),
        seguir: (sigo: sigo, meSigue: meSigue, ocupado: false, alPulsar: () => pulsados?.add('seguir')),
        meGusta: (di: false, total: 1234, alPulsar: () => pulsados?.add('like')),
        menu: [
          (icono: Icons.ios_share_rounded, texto: 'Compartir perfil', peligro: false, accion: () => pulsados?.add('compartir')),
          (icono: Icons.outlined_flag_rounded, texto: 'Reportar perfil', peligro: false, accion: () => pulsados?.add('reportar')),
          (icono: Icons.block_rounded, texto: 'Bloquear', peligro: true, accion: () => pulsados?.add('bloquear')),
        ],
      );

  group('fila de botones', () {
    testWidgets('el botón de amistad cambia con la relación', (t) async {
      for (final (rel, texto) in [
        (Relacion.ninguna, 'Agregar'),
        (Relacion.enviada, 'Enviada'),
        (Relacion.recibida, 'Aceptar'),
        (Relacion.amigo, 'Mensaje'),
      ]) {
        await pintar(t, ajena(rel));
        expect(find.text(texto), findsOneWidget, reason: rel);
      }
    });

    testWidgets('Agregar, Seguir, Me gusta y ⋯ responden; amigo abre el chat', (t) async {
      final p = <String>[];
      await pintar(t, ajena(Relacion.ninguna, pulsados: p));
      await t.tap(find.text('Agregar'));
      await t.tap(find.text('Seguir'));
      await t.tap(find.text('1234'));
      await t.tap(find.byTooltip('Más opciones'));
      await t.pumpAndSettle();
      expect(find.text('Reportar perfil'), findsOneWidget);
      await t.tap(find.text('Reportar perfil'));
      await t.pumpAndSettle();
      expect(p, ['amistad', 'seguir', 'like', 'reportar']);
      p.clear();
      await pintar(t, ajena(Relacion.amigo, sigo: true, pulsados: p));
      expect(find.text('Siguiendo'), findsOneWidget);
      await t.tap(find.text('Mensaje'));
      expect(p, ['mensaje']);
    });

    testWidgets('si te sigue el botón sigue diciendo «Seguir»; en pantalla estrecha no se desborda', (t) async {
      await pintar(t, ajena(Relacion.enviada, meSigue: true));
      expect(find.text('Seguir'), findsOneWidget);
      await pintar(t, ajena(Relacion.enviada, meSigue: true), ancho: 320);
      expect(find.text('Seguir'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('en el mío: Editar perfil y Compartir', (t) async {
      final p = <String>[];
      await pintar(t, AccionesPerfil.propio(alEditar: () => p.add('editar'), alCompartir: () => p.add('compartir')));
      await t.tap(find.text('Editar perfil'));
      await t.tap(find.text('Compartir'));
      expect(p, ['editar', 'compartir']);
      expect(find.text('Agregar'), findsNothing);
    });
  });

  testWidgets('cifras: solo las que se saben; seguidores abre su lista', (t) async {
    var abierta = false;
    await pintar(t, CifrasPerfil(seguidores: 15800, seguidos: 120, meGusta: 7, alSeguidores: () => abierta = true));
    expect(find.text('15,8 mil'), findsOneWidget);
    expect(find.text('siguiendo'), findsOneWidget);
    expect(find.text('amigos'), findsNothing, reason: 'sin la cifra de amigos no sale');
    await t.tap(find.text('15,8 mil'));
    expect(abierta, isTrue);
  });
}
