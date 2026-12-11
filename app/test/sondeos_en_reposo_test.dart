// Sondeos que no deben gastar red ni batería cuando nadie los ve: con Caudal en segundo plano (pantalla
// apagada, otra app) o con la pestaña / pantalla tapada por otra. Cuenta las peticiones en una hora.

import 'package:caudal/nucleo/emisora.dart';
import 'package:caudal/nucleo/momento_caudal.dart';
import 'package:caudal/nucleo/vida_app.dart';
import 'package:caudal/ui/momento_ui.dart';
import 'package:caudal/ui/paginas/emisora_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Emisoras implements ServidorEmisoras {
  int enVivoPedidas = 0;

  @override
  Future<List<EmisoraResumen>> enVivo({int limite = 30}) async {
    enVivoPedidas++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget hijo, {bool visible = true}) =>
    MaterialApp(home: TickerMode(enabled: visible, child: Scaffold(body: hijo)));

void main() {
  tearDown(() => VidaApp.primerPlano.value = true);

  group('tarjeta del Momento en Inicio (cada 3 min)', () {
    late int pedidas;
    late MomentoApi api;
    setUp(() {
      pedidas = 0;
      api = MomentoApi((nombre, p) async {
        pedidas++;
        return {'activo': false, 'dia': '2026-12-11', 'ahora': 1};
      });
    });

    testWidgets('a la vista: pregunta al abrir y cada 3 min', (t) async {
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: api)));
      await t.pump();
      expect(pedidas, 1);
      await t.pump(const Duration(minutes: 60));
      expect(pedidas, 21);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('con Caudal en segundo plano no pregunta; al volver, en el acto', (t) async {
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: api)));
      await t.pump();
      expect(pedidas, 1);
      VidaApp.primerPlano.value = false;
      await t.pump(const Duration(minutes: 60));
      // ignore: avoid_print
      print('Momento: peticiones en 1 h con la app en segundo plano: ${pedidas - 1}');
      expect(pedidas, 1, reason: 'en segundo plano no hay nadie mirando Inicio');
      VidaApp.primerPlano.value = true;
      await t.pump();
      expect(pedidas, 2, reason: 'al volver se pone al día sin esperar 3 min');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('con Inicio tapado (otra pestaña u otra pantalla) no pregunta', (t) async {
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: api), visible: false));
      await t.pump();
      final alAbrir = pedidas;
      await t.pump(const Duration(minutes: 60));
      // ignore: avoid_print
      print('Momento: peticiones en 1 h con Inicio tapado: ${pedidas - alAbrir}');
      expect(pedidas, alAbrir);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('lista de emisoras en vivo (cada 20 s)', () {
    testWidgets('a la vista: cada 20 s', (t) async {
      final srv = _Emisoras();
      await t.pumpWidget(_app(EmisorasPagina(servidor: srv)));
      await t.pump();
      expect(srv.enVivoPedidas, 1);
      await t.pump(const Duration(minutes: 1));
      expect(srv.enVivoPedidas, 4);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('en segundo plano o tapada no pregunta', (t) async {
      final srv = _Emisoras();
      await t.pumpWidget(_app(EmisorasPagina(servidor: srv)));
      await t.pump();
      VidaApp.primerPlano.value = false;
      await t.pump(const Duration(minutes: 60));
      // ignore: avoid_print
      print('Emisoras: peticiones en 1 h con la app en segundo plano: ${srv.enVivoPedidas - 1}');
      expect(srv.enVivoPedidas, 1);
      VidaApp.primerPlano.value = true;
      await t.pump();
      expect(srv.enVivoPedidas, 2, reason: 'al volver, en el acto');
      await t.pumpWidget(const SizedBox());
    });
  });
}
