import 'package:caudal/nucleo/seguidores.dart';
import 'package:caudal/nucleo/social.dart';
import 'package:caudal/ui/paginas/amigos_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// La pantalla de Amigos al estilo Instagram: pastillas con sus números, solicitudes recibidas y
// enviadas (con «Cancelar»), y el buscador que filtra a tus amigos mientras busca por @usuario.

Widget _app(Widget hijo) => MaterialApp(
      theme: ThemeData.dark().copyWith(splashFactory: NoSplash.splashFactory),
      home: Scaffold(body: hijo),
    );

ControladorAmigos _controlador() => ControladorAmigos(null, usuario: 'yo')
  ..amigos = const [
    Contacto(id: 'a1', usuario: 'beto', nombre: 'Beto Ríos', relacion: Relacion.amigo),
    Contacto(id: 'a2', usuario: 'ana', nombre: 'Ana', relacion: Relacion.amigo),
  ]
  ..solicitudes = const [Contacto(id: 'r1', usuario: 'dani', nombre: 'Dani', relacion: Relacion.recibida, solicitudId: 7)]
  ..enviadas = const [Contacto(id: 'e1', usuario: 'zoe', nombre: 'Zoe', relacion: Relacion.enviada)]
  ..seguimiento = const Seguimiento(seguidores: 12800, seguidos: 8);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('amigosQueCoinciden', () {
    const amigos = [
      Contacto(id: '1', usuario: 'beto', nombre: 'Beto Ríos'),
      Contacto(id: '2', usuario: 'ana_dj', nombre: 'Ana'),
    ];
    test('por usuario, con o sin @, y por nombre', () {
      expect(amigosQueCoinciden(amigos, '@BE').map((c) => c.id), ['1']);
      expect(amigosQueCoinciden(amigos, 'dj').map((c) => c.id), ['2']);
      expect(amigosQueCoinciden(amigos, 'ríos').map((c) => c.id), ['1']);
    });
    test('vacío no devuelve nada', () {
      expect(amigosQueCoinciden(amigos, '  @ '), isEmpty);
      expect(amigosQueCoinciden(amigos, 'zzz'), isEmpty);
    });
  });

  testWidgets('pastillas con sus números y la lista de amigos', (t) async {
    final c = _controlador();
    await t.pumpWidget(_app(AmigosCentro(controlador: c)));
    await t.pumpAndSettle();
    expect(find.text('Amigos'), findsOneWidget);
    expect(find.text('Solicitudes'), findsOneWidget);
    expect(find.text('Seguidores'), findsOneWidget);
    expect(find.text('Seguidos'), findsOneWidget);
    expect(find.text('12,8 mil'), findsOneWidget);
    expect(find.text('Tus amigos'), findsOneWidget);
    expect(find.text('Beto Ríos'), findsOneWidget);
    expect(find.text('Buscar por @usuario'), findsOneWidget);
  });

  testWidgets('solicitudes: recibidas y enviadas con «Cancelar»', (t) async {
    final c = _controlador();
    await t.pumpWidget(_app(AmigosCentro(controlador: c, inicial: SeccionAmigos.solicitudes)));
    await t.pumpAndSettle();
    expect(find.text('Recibidas'), findsOneWidget);
    expect(find.text('Dani'), findsOneWidget);
    expect(find.byTooltip('Aceptar la solicitud de Dani'), findsOneWidget);
    expect(find.text('Enviadas'), findsOneWidget);
    expect(find.text('Zoe'), findsOneWidget);
    expect(find.text('Cancelar'), findsOneWidget);
  });

  testWidgets('cambiar de pastilla cambia la lista y el buscador', (t) async {
    final c = _controlador();
    await t.pumpWidget(_app(AmigosCentro(controlador: c)));
    await t.pumpAndSettle();
    await t.tap(find.text('Solicitudes'));
    await t.pumpAndSettle();
    expect(find.text('Recibidas'), findsOneWidget);
    await t.tap(find.text('Seguidos'));
    await t.pumpAndSettle();
    expect(find.text('Buscar entre quienes sigues'), findsOneWidget);
    // sin conexión, la lista de seguidos lo explica en vez de quedarse en blanco
    expect(find.text('Sin conexión'), findsOneWidget);
  });

  testWidgets('el buscador filtra a tus amigos', (t) async {
    final c = _controlador();
    await t.pumpWidget(_app(AmigosCentro(controlador: c)));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'an');
    await t.pump();
    expect(find.text('Entre tus amigos'), findsOneWidget);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Beto Ríos'), findsNothing);
    expect(find.text('Sigue escribiendo el usuario…'), findsOneWidget);
  });

  test('quitarDe saca a la persona de todas las listas', () {
    final c = _controlador()..quitarDe('e1');
    expect(c.enviadas, isEmpty);
    c.quitarDe('a1');
    expect(c.amigos!.map((x) => x.id), ['a2']);
    c.dispose();
  });
}
