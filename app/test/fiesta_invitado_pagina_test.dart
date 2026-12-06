import 'package:caudal/nucleo/fiesta.dart';
import 'package:caudal/nucleo/fiesta_invitado.dart';
import 'package:caudal/ui/paginas/fiesta_invitado_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una fiesta de un amigo en memoria (las reglas de verdad están en supabase/pruebas/fiesta_dj.prueba.mjs).
class FiestaDeAmigo {
  final cola = <Map<String, dynamic>>[];
  final mios = <Map<String, dynamic>>[];
  bool abierta = true;
  bool aprobar = true;
  int version = 1;
  int _id = 0;
  final llamadas = <String>[];

  Map<String, dynamic> ver() => {
        'codigo': 'ABC234', 'nombre': 'Cumple de Lu', 'abierta': abierta, 'limite': 2, 'version': ++version,
        'invitados': 3, 'aprobar': aprobar, 'orden_dj': true, 'cola': cola, 'mis_pedidos': mios,
        'mias': mios.length + cola.where((c) => c['mia'] == true).length,
      };

  Future<dynamic> llamar(String n, Map<String, dynamic> p) async {
    llamadas.add(n);
    switch (n) {
      case 'fiesta_entrar':
        if (p['p_codigo'] != 'ABC234') throw const ErrorFiesta('Esa fiesta no existe. Revisa el código.');
      case 'fiesta_ver':
        break;
      case 'fiesta_anadir':
        final pista = p['p_pista'] as Map;
        mios.add({'id': ++_id, 'video_id': pista['video_id'], 'titulo': pista['titulo'], 'estado': 'pendiente'});
      case 'fiesta_votar':
        final c = cola.firstWhere((c) => c['id'] == p['p_cancion']);
        c['vote'] = p['p_voto'];
        c['votos'] = (c['votos'] as int) + (p['p_voto'] == true ? 1 : -1);
      default:
        throw StateError(n);
    }
    return ver();
  }
}

void main() {
  Future<FiestaDeAmigo> abrir(WidgetTester t) async {
    final base = FiestaDeAmigo()
      ..cola.add({'id': 50, 'video_id': 'CCCCCCCCCCC', 'titulo': 'La de Beto', 'nombre': 'Beto', 'votos': 1, 'estado': 'cola'});
    await t.pumpWidget(MaterialApp(
      home: FiestaInvitadoPagina(
        codigoInicial: 'abc 234',
        crear: (codigo, nombre) async =>
            FiestaInvitado(codigo: codigo, token: 't' * 32, nombre: nombre, llamar: base.llamar, conTiempoReal: false),
        buscar: (q) async => [
          {'video_id': 'AAAAAAAAAAA', 'titulo': 'Resultado $q', 'artista': 'Alguien'},
          {'video_id': 'CCCCCCCCCCC', 'titulo': 'La de Beto', 'artista': 'Otro'},
        ],
        miMusica: () async => [{'video_id': 'MMMMMMMMMMM', 'titulo': 'Mi favorita', 'artista': 'Yo'}],
      ),
    ));
    return base;
  }

  testWidgets('entra con el código, pide, ve su pedido esperando y vota', (t) async {
    final base = await abrir(t);
    await t.enterText(find.widgetWithText(TextField, 'Tu nombre (lo ven los demás)'), 'Lu');
    await t.runAsync(() async {
      await t.tap(find.text('Entrar a la fiesta'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(find.text('Cumple de Lu'), findsOneWidget);
    expect(find.textContaining('Código ABC 234'), findsOneWidget);
    expect(find.text('Te quedan 2 canciones por pedir.'), findsOneWidget);
    expect(find.textContaining('aprueba cada pedido'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Busca una canción para pedirla'), 'hola');
    await t.pump(const Duration(milliseconds: 500)); // la búsqueda espera a que dejes de escribir
    await t.pump();
    expect(find.text('Resultado hola'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Ya está'), findsOneWidget, reason: 'la de Beto ya está en la cola');

    await t.runAsync(() async {
      await t.tap(find.widgetWithText(FilledButton, 'Pedir'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(base.llamadas, contains('fiesta_anadir'));
    expect(find.text('Te queda 1 canción por pedir.'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Esperando que el anfitrión la apruebe'), 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    expect(find.text('Tus pedidos'), findsOneWidget);

    await t.scrollUntilVisible(find.text('Siguientes (ordenadas por el DJ)'), 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    expect(find.text('Siguientes (ordenadas por el DJ)'), findsOneWidget);
    final voto = find.widgetWithIcon(TextButton, Icons.favorite_border_rounded).last;
    await t.scrollUntilVisible(voto, 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    await t.ensureVisible(voto);
    await t.pump();
    await t.runAsync(() async {
      await t.tap(voto);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(base.cola.single['votos'], 2);
    expect(find.widgetWithIcon(TextButton, Icons.favorite_rounded), findsOneWidget);
  });

  testWidgets('elige de sus me gusta', (t) async {
    await abrir(t);
    await t.runAsync(() async {
      await t.tap(find.text('Entrar a la fiesta'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.text('Mis me gusta'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(find.text('Mi favorita'), findsOneWidget);
  });

  testWidgets('un código mal escrito o una fiesta que no existe se explican', (t) async {
    final base = FiestaDeAmigo();
    await t.pumpWidget(MaterialApp(
      home: FiestaInvitadoPagina(
        crear: (codigo, nombre) async =>
            FiestaInvitado(codigo: codigo, token: 't' * 32, llamar: base.llamar, conTiempoReal: false),
      ),
    ));
    await t.enterText(find.widgetWithText(TextField, 'Código de la fiesta'), 'AB');
    await t.tap(find.text('Entrar a la fiesta'));
    await t.pump();
    expect(find.textContaining('6 letras o números'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Código de la fiesta'), 'XYZ789');
    await t.runAsync(() async {
      await t.tap(find.text('Entrar a la fiesta'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(find.text('Esa fiesta no existe. Revisa el código.'), findsOneWidget);
  });
}
