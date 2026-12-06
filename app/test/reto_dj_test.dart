import 'dart:io';

import 'package:caudal/nucleo/reto_dj.dart';
import 'package:caudal/nucleo/set_grabado.dart';
import 'package:caudal/ui/paginas/reto_dj_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const vids = ['AAAAAAAAAAA', 'BBBBBBBBBBB', 'CCCCCCCCCCC', 'DDDDDDDDDDD', 'EEEEEEEEEEE'];

/// El reto en memoria, con las reglas de supabase/retos_dj.sql que usa la app (las de verdad se
/// prueban en supabase/pruebas/retos_dj.prueba.mjs).
class RetoFalso {
  final llamadas = <String, Map<String, dynamic>>{};
  bool abierto = true;
  int misVotos = 0;
  Map<String, dynamic>? miSet;
  final sets = <Map<String, dynamic>>[
    {'id': 1, 'titulo': 'Set de Beto', 'votos': 3, 'puesto': 1, 'mio': false, 'vote': false,
      'autor': {'usuario': 'beto', 'nombre': 'Beto'},
      'subida': {'id': 's-beto', 'titulo': 'Set de Beto', 'ruta': 'u1/set.mp3', 'estado': 'publicada'}},
    {'id': 2, 'titulo': 'Set anónimo', 'votos': 1, 'puesto': 2, 'mio': false, 'vote': false,
      'autor': {'anonimo': true, 'nombre': 'Un DJ de la comunidad'}, 'subida': null},
  ];

  Map<String, dynamic> semana() => {
        'semana': '2026-11-30', 'existe': true, 'abierto': abierto, 'cerrado': !abierto,
        'desde': 0, 'hasta': 3 * 86400000 + 5000, 'ahora': 5000, 'votos_max': 3, 'mis_votos': misVotos,
        'participantes': sets.length + (miSet == null ? 0 : 1), 'mi_set': miSet,
        'canciones': [for (final v in vids) {'video_id': v, 'titulo': 'Tema $v', 'artista': 'Artista'}],
        'sets': [...sets, ?miSet],
        'insignias': abierto ? [] : [{'puesto': 1, 'votos': 3, 'titulo': 'Set de Beto', 'autor': {'usuario': 'beto'}}],
      };

  Future<dynamic> llamar(String n, Map<String, dynamic> p) async {
    llamadas[n] = p;
    switch (n) {
      case 'reto_dj_actual':
      case 'reto_dj_semana':
        return semana();
      case 'reto_dj_semanas':
        return [
          {'semana': '2026-11-23', 'abierto': false, 'participantes': 4, 'ganador': {'autor': {'usuario': 'ana'}, 'votos': 9}},
        ];
      case 'reto_dj_mis_sets':
        return [{'id': 'mi-subida', 'titulo': 'Mi set del domingo', 'ruta': 'yo/set.mp3', 'estado': 'publicada'}];
      case 'reto_dj_participar':
        final temas = (p['p_temas'] as List).toSet();
        if (!vids.every(temas.contains)) throw const ErrorReto('Tu set tiene que usar las 5 canciones del reto.');
        miSet = {'id': 9, 'titulo': p['p_titulo'] ?? 'Mi set', 'votos': 0, 'puesto': 3, 'mio': true, 'vote': false,
          'autor': {'usuario': 'yo'}, 'subida': {'id': p['p_subida'], 'titulo': 'Mi set', 'ruta': 'yo/set.mp3', 'estado': 'publicada'}};
        return semana();
      case 'reto_dj_retirar':
        miSet = null;
        return semana();
      case 'reto_dj_votar':
        final s = sets.firstWhere((x) => x['id'] == p['p_set']);
        final voto = p['p_voto'] == true;
        if (voto && misVotos >= 3) throw const ErrorReto('Ya usaste tus 3 votos de esta semana.');
        s['vote'] = voto;
        s['votos'] = (s['votos'] as int) + (voto ? 1 : -1);
        misVotos += voto ? 1 : -1;
        return semana();
      case 'reto_dj_insignias_de':
        return [{'semana': '2026-11-23', 'puesto': 1}];
    }
    throw StateError(n);
  }
}

SetGrabado setCon(List<String> ids) => SetGrabado(
      creado: DateTime(2026, 12, 1),
      duracion: 600,
      eventos: const [],
      pistas: [
        for (final (i, v) in ids.indexed) PistaSet(id: i, pista: {'video_id': v, 'clave': 'yt:$v', 'titulo': 'Tema $v'}),
        const PistaSet(id: 99, pista: {'video_id': 'ZZZZZZZZZZZ', 'clave': 'yt:ZZZZZZZZZZZ'}),
      ],
    );

void main() {
  group('modelos y llamadas', () {
    test('lee la semana, el ranking, los anónimos y el tiempo', () async {
      final api = RetoDjApi(RetoFalso().llamar);
      final s = (await api.actual())!;
      expect(s.semana, '2026-11-30');
      expect(s.canciones.length, 5);
      expect(s.videoIds, vids.toSet());
      expect(s.sets.first.autor.visible, '@beto');
      expect(s.sets.last.autor.visible, 'Un DJ de la comunidad');
      expect(s.sets.first.subida!.ruta, 'u1/set.mp3');
      expect(s.votosLibres, 3);
      expect(s.textoTiempo, 'Quedan 3 días');
      expect(nombreInsignia(1), 'Oro');
      expect(nombreInsignia(3), 'Bronce');
      final h = await api.semanas();
      expect(h.single.ganador!.autor.visible, '@ana');
      expect(await api.insigniasDe('beto'), [('2026-11-23', 1)]);
    });

    test('textos de tiempo', () {
      expect(const SemanaReto(semana: 'x', abierto: true, fin: 5 * 86400000, ahora: 0).textoTiempo, 'Quedan 5 días');
      expect(const SemanaReto(semana: 'x', abierto: true, fin: 3600000 + 10, ahora: 0).textoTiempo, 'Queda 1 hora');
      expect(const SemanaReto(semana: 'x', abierto: true, fin: 100, ahora: 0).textoTiempo, 'Queda menos de una hora');
      expect(const SemanaReto(semana: 'x', abierto: false).textoTiempo, 'Terminó');
    });

    test('participar manda la subida, las 5 y el título; votar y retirar', () async {
      final base = RetoFalso();
      final api = RetoDjApi(base.llamar);
      final s = (await api.participar('mi-subida', vids, titulo: '  Mi set  '))!;
      expect(base.llamadas['reto_dj_participar'], {'p_subida': 'mi-subida', 'p_temas': vids, 'p_titulo': 'Mi set'});
      expect(s.miSet!.mio, isTrue);
      await expectLater(api.participar('mi-subida', vids.take(4)), throwsA(isA<ErrorReto>()));
      final v = (await api.votar(1, true))!;
      expect(v.sets.first.vote, isTrue);
      expect(v.votosLibres, 2);
      expect((await api.retirar())!.miSet, isNull);
      expect((await api.misSets()).single.id, 'mi-subida');
    });

    test('mensajes de error', () {
      expect(mensajeErrorRetoHttp(400, '{"code":"P0001","message":"Ya usaste tus 3 votos de esta semana."}'),
          'Ya usaste tus 3 votos de esta semana.');
      expect(mensajeErrorRetoHttp(404, '{"code":"PGRST202","message":"Could not find the function"}'), contains('todavía no está activo'));
      expect(mensajeErrorRetoHttp(401, ''), contains('Entra con tu cuenta'));
      expect(mensajeErrorRetoHttp(0, ''), contains('internet'));
      expect(mensajeErrorReto(const ErrorReto('hola')), 'hola');
    });

    test('qué canciones del reto hay en un set grabado (y los sets de la carpeta Platos)', () async {
      expect(cancionesDelRetoEnSet(setCon(vids.take(3).toList()), vids.toSet()), vids.take(3).toSet());
      final dir = await Directory.systemTemp.createTemp('platos_');
      try {
        await File('${dir.path}/viejo.set_grabado.json').writeAsString(setCon(vids).aTexto());
        await File('${dir.path}/roto.set_grabado.json').writeAsString('{no es json');
        await File('${dir.path}/otro.mp3').writeAsString('x');
        final l = await setsGrabadosEn(dir);
        expect(l.length, 1);
        expect(l.single.$1, endsWith('viejo.set_grabado.json'));
        expect(await setsGrabadosEn(Directory('${dir.path}/no_existe')), isEmpty);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('pantalla', () {
    testWidgets('enseña las 5, el ranking y el historial; vota', (t) async {
      final base = RetoFalso();
      await t.pumpWidget(MaterialApp(home: RetoDjPagina(api: RetoDjApi(base.llamar), setsGrabados: () async => const [])));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      expect(find.text('Semana del 30 de noviembre'), findsOneWidget);
      expect(find.text('1. Tema AAAAAAAAAAA'), findsOneWidget);
      final lista = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      await t.scrollUntilVisible(find.text('Participar con mi set'), 200, scrollable: lista);
      expect(find.text('Participar con mi set'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Set de Beto'), 200, scrollable: lista);
      final voto = find.widgetWithIcon(TextButton, Icons.favorite_border_rounded).first;
      await t.ensureVisible(voto);
      await t.pump();
      await t.runAsync(() async {
        await t.tap(voto);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pump();
      expect(base.llamadas['reto_dj_votar'], {'p_set': 1, 'p_voto': true});
      expect(find.text('4'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Semana del 23 de noviembre'), 200, scrollable: lista);
      expect(find.text('Ganó @ana · 4 sets'), findsOneWidget);
    });

    testWidgets('participar: elige su subida y se marcan solas las 5 de su set grabado', (t) async {
      final base = RetoFalso();
      await t.pumpWidget(MaterialApp(
        home: RetoDjPagina(api: RetoDjApi(base.llamar), setsGrabados: () async => [('C:/Platos/fiesta.set_grabado.json', setCon(vids))]),
      ));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      final boton0 = find.widgetWithText(FilledButton, 'Participar con mi set');
      await t.scrollUntilVisible(boton0, 200,
          scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      await t.ensureVisible(boton0);
      await t.pump();
      await t.runAsync(() async {
        await t.tap(boton0);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      expect(find.text('Mi set del domingo'), findsWidgets);
      expect(find.textContaining('«fiesta»'), findsOneWidget);
      final boton = find.widgetWithText(FilledButton, 'Inscribir mi set');
      await t.ensureVisible(boton);
      expect(t.widget<FilledButton>(boton).onPressed, isNotNull, reason: 'las 5 ya vienen marcadas');
      await t.runAsync(() async {
        await t.tap(boton);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      expect(base.llamadas['reto_dj_participar']!['p_subida'], 'mi-subida');
      expect(find.text('Tu set'), findsWidgets);
      expect(find.text('Retirar'), findsOneWidget);
    });

    testWidgets('sin las 5 marcadas no deja inscribir', (t) async {
      final base = RetoFalso();
      await t.pumpWidget(MaterialApp(home: RetoDjPagina(api: RetoDjApi(base.llamar), setsGrabados: () async => const [])));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      final boton0 = find.widgetWithText(FilledButton, 'Participar con mi set');
      await t.scrollUntilVisible(boton0, 200,
          scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      await t.ensureVisible(boton0);
      await t.pump();
      await t.runAsync(() async {
        await t.tap(boton0);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      final boton = find.widgetWithText(FilledButton, 'Inscribir mi set');
      await t.ensureVisible(boton);
      expect(t.widget<FilledButton>(boton).onPressed, isNull);
      expect(find.text('Tu set tiene que usar las 5 para entrar al reto.'), findsOneWidget);
    });
  });
}
