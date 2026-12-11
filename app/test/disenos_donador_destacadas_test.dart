// Beneficios de donador: los diseños exclusivos de historias y notas (supabase/disenos_donador.sql) y las
// historias destacadas (supabase/historias_destacadas.sql). Claves y caídas, que cada diseño exclusivo se
// dibuje sin errores en pantallas chicas y grandes (animado y quieto), que quien no dona los vea con
// candado y no pueda publicarlos, y las destacadas: modelo, llamadas, círculos del perfil y visor.
import 'package:caudal/nucleo/disenos.dart';
import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/nucleo/historias_destacadas.dart';
import 'package:caudal/nucleo/nube.dart' show ErrorNube;
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/nucleo/premium.dart';
import 'package:caudal/ui/paginas/historias_destacadas_ui.dart';
import 'package:caudal/ui/paginas/historias_ui.dart';
import 'package:caudal/ui/paginas/notas_disenos.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _cancion = {'video_id': 'abc123', 'titulo': 'Jeremías 17-5 (versión larga de estudio)', 'artista': 'Canserbero', 'miniatura': ''};

Map<String, dynamic> _historia(String estilo, {int id = 3, String texto = 'La canción de mi semana', bool letra = true, bool mia = false}) => {
      'id': id,
      'cancion': _cancion,
      'inicio': 61,
      'texto': texto,
      'emoji': '🔥',
      'estilo': estilo,
      'letra': letra
          ? [
              [0, 'Esta canción no es para nadie'],
              [4000, 'Que tu risita venía con la fecha ya vencía y ahora qué'],
            ]
          : [],
      'creado': DateTime(2026, 12, 10).toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 20)).toUtc().toIso8601String(),
      'es_mia': mia,
      'vistas': mia ? 4 : null,
    };

Map<String, dynamic> _item(int id, {int original = 900, String estilo = 'cosmos'}) => {
      ..._historia(estilo, id: id),
      'historia': original,
      'vence': null,
      'vista': true,
      'destacada': true,
    };

Map<String, dynamic> _nota(String estilo) => {
      'id': 7,
      'cancion': _cancion,
      'texto': 'Esta me tiene en bucle todo el día',
      'estilo': estilo,
      'creado': DateTime.now().toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 5)).toUtc().toIso8601String(),
      'es_mia': true,
      'total_reacciones': 0,
    };

Map<String, dynamic> _destacadas({bool esMio = false, bool activas = true}) => {
      'usuario': 'dona',
      'nombre': 'Dona',
      'foto_url': '',
      'user_id': 'u1',
      'es_mio': esMio,
      'activas': activas,
      'maximo': 10,
      'maximo_historias': 50,
      'colecciones': [
        {
          'id': 7,
          'nombre': 'Verano',
          'portada': _item(2, original: 902),
          'total': 2,
          'historias': [_item(1, original: 901), _item(2, original: 902, estilo: 'aurora')],
        },
        {'id': 8, 'nombre': 'Vacía', 'portada': null, 'total': 0, 'historias': []},
      ],
    };

Widget _app(Widget hijo, {bool animar = true}) => MaterialApp(
      theme: temaCaudal(),
      builder: (context, nav) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: !animar),
        child: nav!,
      ),
      home: hijo,
    );

void main() {
  tearDown(() => Premium.i.reiniciar());

  group('Claves de los exclusivos', () {
    test('aparte de las listas de siempre, con su pariente de respaldo', () {
      expect(DisenosHistoria.clavesExclusivas, [
        'aurora_boreal', 'cosmos', 'fuego_liquido', 'disco_oro', 'lluvia_neon', 'prisma',
        // disenos_donador_2.sql
        'duotono', 'papel', 'marmol', 'grano', 'seda', 'crepusculo',
      ]);
      // los mismos parientes que historia_donador_respaldo() en el servidor
      expect({for (final e in ['duotono', 'papel', 'marmol', 'grano', 'seda', 'crepusculo']) e: DisenosHistoria.respaldo(e)}, {
        'duotono': 'portada', 'papel': 'minimal', 'marmol': 'medianoche', 'grano': 'vinilo', 'seda': 'sakura',
        'crepusculo': 'atardecer',
      });
      expect(DisenosNota.clavesExclusivas,
          ['aurora_boreal', 'cosmos', 'oro', 'prisma', 'duotono', 'papel', 'atardecer', 'marmol', 'seda', 'tinta']);
      expect(DisenosHistoria.claves.length, 17, reason: 'las de siempre no cambian');
      expect(DisenosNota.claves.length, 10);
      for (final e in DisenosHistoria.clavesExclusivas) {
        expect(DisenosHistoria.claves.contains(e), isFalse);
        expect(DisenosHistoria.valido(e.toUpperCase()), e);
        expect(DisenosHistoria.esExclusivo(e), isTrue);
        expect(DisenosHistoria.claves.contains(DisenosHistoria.respaldo(e)), isTrue);
        expect(DisenosHistoria.nombre(e), isNot('Carátula'));
      }
      for (final e in DisenosNota.clavesExclusivas) {
        expect(DisenosNota.valido(e), e);
        expect(DisenosNota.claves.contains(DisenosNota.respaldo(e)), isTrue);
      }
      // las mismas que en el servidor (diseno_donador_respaldo)
      expect(DisenosHistoria.respaldo('cosmos'), 'medianoche');
      expect(DisenosHistoria.respaldo('disco_oro'), 'vinilo');
      expect(DisenosNota.respaldo('oro'), 'vinilo');
      expect(DisenosNota.respaldo('prisma'), 'holograma');
      expect(DisenosHistoria.nombre('cosmos'), 'Galaxia');
      expect(DisenosHistoria.valido('galaxia'), 'portada');
      expect(DisenosNota.valido('arcoiris'), 'clasica');
      expect(Historia.desde(_historia('fuego_liquido'))!.estilo, 'fuego_liquido');
      expect(NotaMusical.desde(_nota('oro'))!.estilo, 'oro');
    });
  });

  group('Historias exclusivas: cada una se dibuja', () {
    for (final tam in const [Size(240, 427), Size(390, 844), Size(820, 1460)]) {
      testWidgets('todas en ${tam.width.toInt()}×${tam.height.toInt()}', (t) async {
        await t.binding.setSurfaceSize(tam);
        addTearDown(() => t.binding.setSurfaceSize(null));
        for (final e in DisenosHistoria.clavesExclusivas) {
          for (final variante in [_historia(e), _historia(e, texto: '', letra: false)]) {
            final h = Historia.desde(variante)!;
            for (final ms in const [0, 5200, 12900]) {
              await t.pumpWidget(_app(Scaffold(body: SizedBox.expand(child: LienzoHistoria(historia: h, ms: ms)))));
              await t.pump(const Duration(milliseconds: 16));
              expect(t.takeException(), isNull, reason: '$e en $tam a $ms ms');
            }
          }
        }
      });
    }

    testWidgets('quietas en miniatura y sin animaciones', (t) async {
      for (final e in DisenosHistoria.clavesExclusivas) {
        final h = Historia.desde(_historia(e))!;
        await t.pumpWidget(_app(
            Center(child: SizedBox(width: 78, height: 139, child: LienzoHistoria(historia: h, ms: 3000, animar: false, ligero: true))),
            animar: false));
        await t.pump();
        expect(t.takeException(), isNull, reason: e);
      }
    });

    testWidgets('quien no dona: la ve en la vista previa, con candado, y no la puede compartir', (t) async {
      final llamadas = <(String, Map<String, dynamic>)>[];
      final api = HistoriasApi((n, p) async {
        llamadas.add((n, p));
        return _historia(p['p_estilo'] as String? ?? 'portada', mia: true);
      });
      await t.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(
        CrearHistoriaPagina(api: api, pista: {..._cancion, 'duracion': 200}, cargarLetra: (_) async => const [],
            conSonido: false, conPaleta: false, animar: false),
        animar: false,
      ));
      await t.pumpAndSettle();
      final fila = find.byKey(const ValueKey('selector_disenos_exclusivos'));
      await t.scrollUntilVisible(fila, 200, scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      final galaxia = find.bySemanticsLabel('Diseño Galaxia, exclusivo de donadores, con candado');
      expect(galaxia, findsOneWidget);
      await t.tap(galaxia);
      await t.pump();
      final estado = t.state<CrearHistoriaPaginaState>(find.byType(CrearHistoriaPagina));
      expect(estado.estilo, 'cosmos', reason: 'se prueba en la vista previa');
      expect(estado.exclusivoBloqueado, isTrue);
      expect(find.byKey(const ValueKey('invitacion_exclusivo')), findsOneWidget);
      // arriba, en la vista previa: el sello con candado
      await t.drag(find.byType(Scrollable).first, const Offset(0, 4000));
      await t.pumpAndSettle();
      expect(find.text('Vista previa'), findsOneWidget);
      await t.tap(find.text('Compartir'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(llamadas.where((l) => l.$1 == 'publicar_historia'), isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('un donador la comparte con su diseño exclusivo', (t) async {
      Premium.i.estado = const EstadoPremium(premium: true, tipo: 'donador');
      final llamadas = <(String, Map<String, dynamic>)>[];
      final api = HistoriasApi((n, p) async {
        llamadas.add((n, p));
        return _historia(p['p_estilo'] as String? ?? 'portada', mia: true);
      });
      await t.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(
        CrearHistoriaPagina(api: api, pista: {..._cancion, 'duracion': 200}, cargarLetra: (_) async => const [],
            conSonido: false, conPaleta: false, animar: false),
        animar: false,
      ));
      await t.pumpAndSettle();
      final fila = find.byKey(const ValueKey('selector_disenos_exclusivos'));
      await t.scrollUntilVisible(fila, 200, scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.bySemanticsLabel('Diseño Disco de oro, exclusivo de donadores'), 200,
          scrollable: find.descendant(of: fila, matching: find.byType(Scrollable)).first);
      await t.tap(find.bySemanticsLabel('Diseño Disco de oro, exclusivo de donadores'));
      await t.pump();
      expect(find.byKey(const ValueKey('invitacion_exclusivo')), findsNothing);
      await t.tap(find.text('Compartir'));
      await t.pumpAndSettle();
      final p = llamadas.where((l) => l.$1 == 'publicar_historia').single.$2;
      expect(p['p_estilo'], 'disco_oro');
      expect(t.takeException(), isNull);
    });
  });

  group('Notas exclusivas', () {
    for (final ancho in const [92.0, 150.0, 230.0]) {
      testWidgets('las burbujas exclusivas a $ancho de ancho', (t) async {
        for (final e in DisenosNota.clavesExclusivas) {
          final n = NotaMusical.desde(_nota(e))!;
          await t.pumpWidget(_app(Scaffold(body: Center(child: BurbujaNota(nota: n, ancho: ancho, usuario: 'dona')))));
          await t.pump(const Duration(milliseconds: 700));
          await t.pump(const Duration(milliseconds: 900));
          expect(t.takeException(), isNull, reason: '$e a $ancho');
          expect(find.text('Esta me tiene en bucle todo el día'), findsOneWidget);
        }
      });
    }

    testWidgets('el escenario en grande', (t) async {
      for (final e in DisenosNota.clavesExclusivas) {
        final n = NotaMusical.desde(_nota(e))!;
        await t.pumpWidget(_app(Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: EscenarioNota(
                estilo: e,
                t: 2.5,
                alto: 320,
                child: BurbujaNotaDisenada(nota: n, ancho: 230, t: 2.5, giro: 0.3, lineas: 3),
              ),
            ),
          ),
        )));
        await t.pump();
        expect(t.takeException(), isNull, reason: e);
      }
    });

    Future<List<Map<String, dynamic>>> abrirHoja(WidgetTester t) async {
      final llamadas = <Map<String, dynamic>>[];
      final api = PerfilSocialApi((n, p) async {
        llamadas.add(p);
        return _nota(p['p_estilo'] as String? ?? 'clasica');
      });
      await t.binding.setSurfaceSize(const Size(412, 1500));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => publicarNota(context, api, actual: NotaMusical.desde(_nota('pastel'))!),
              child: const Text('abrir'),
            ),
          ),
        ),
        animar: false,
      ));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      return llamadas;
    }

    testWidgets('quien no dona: candado, invitación y sin publicar', (t) async {
      final llamadas = await abrirHoja(t);
      expect(find.text('Diseño'), findsOneWidget);
      expect(find.text('Exclusivos de donadores'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Diseño Oro, exclusivo de donadores, con candado'));
      await t.pump();
      expect(find.byKey(const ValueKey('invitacion_nota_exclusiva')), findsOneWidget);
      await t.tap(find.text('Cambiar nota'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(llamadas, isEmpty);
      // vuelve a uno de siempre y ya puede
      await t.tap(find.bySemanticsLabel('Diseño Neón'));
      await t.pump();
      expect(find.byKey(const ValueKey('invitacion_nota_exclusiva')), findsNothing);
      await t.tap(find.text('Cambiar nota'));
      await t.pumpAndSettle();
      expect(llamadas.single['p_estilo'], 'neon');
      expect(t.takeException(), isNull);
    });

    testWidgets('un donador la publica con su diseño exclusivo', (t) async {
      Premium.i.estado = const EstadoPremium(premium: true, tipo: 'prueba');
      final llamadas = await abrirHoja(t);
      expect(find.byKey(const ValueKey('selector_notas_exclusivas')), findsOneWidget);
      await t.ensureVisible(find.bySemanticsLabel('Diseño Prisma, exclusivo de donadores'));
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('Diseño Prisma, exclusivo de donadores'));
      await t.pump();
      await t.tap(find.text('Cambiar nota'));
      await t.pumpAndSettle();
      expect(llamadas.single['p_estilo'], 'prisma');
      expect(t.takeException(), isNull);
    });
  });

  group('Historias destacadas', () {
    test('el modelo lee lo del servidor', () {
      final d = DestacadasPerfil.desde(_destacadas())!;
      expect(d.persona.usuario, 'dona');
      expect(d.esMio, isFalse);
      expect(d.activas, isTrue);
      expect(d.colecciones.map((c) => c.nombre), ['Verano', 'Vacía']);
      expect(d.visibles.map((c) => c.nombre), ['Verano'], reason: 'a los demás no se les enseña la vacía');
      final v = d.colecciones.first;
      expect(v.portada!.id, 2);
      expect(v.tiene(901), isTrue);
      expect(v.tiene(3), isFalse);
      expect(v.historias.every((h) => h.destacada && h.vence == null), isTrue);
      final gs = d.grupos();
      expect(gs.single.titulo, 'Verano');
      expect(gs.single.clave, 7);
      expect(gs.single.historias.first.original, 901);
      // la mía: también la vacía; si no dono, apagadas
      final mia = DestacadasPerfil.desde(_destacadas(esMio: true, activas: false))!;
      expect(mia.visibles.length, 2);
      expect(mia.puedeCrear, isFalse);
      expect(DestacadasPerfil.desde(null), isNull);
      expect(DestacadasPerfil.desde({'colecciones': []}), isNull);
      expect(Destacada.limpiarNombre('  Mis   viajes \n por el sur y más allá de todo lo conocido  ').length, lessThanOrEqualTo(30));
    });

    test('las llamadas van a las funciones del servidor', () async {
      final llamadas = <(String, Map<String, dynamic>)>[];
      final api = DestacadasApi((n, p) async {
        llamadas.add((n, p));
        return n == 'destacadas_reportar' ? true : _destacadas(esMio: true);
      });
      await api.de('@Dona');
      await api.crear('  Verano ', historia: 5);
      await api.renombrar(7, 'Invierno');
      await api.portada(7, 2);
      await api.anadir(7, 6);
      await api.quitar(7, 2);
      await api.borrar(7);
      expect(await api.reportar(2), isTrue);
      expect(llamadas.map((l) => l.$1), [
        'destacadas_de', 'destacadas_crear', 'destacadas_renombrar', 'destacadas_portada', 'destacadas_anadir',
        'destacadas_quitar', 'destacadas_borrar', 'destacadas_reportar',
      ]);
      expect(llamadas[0].$2['p_usuario'], 'dona');
      expect(llamadas[1].$2['p_nombre'], 'Verano');
      expect(llamadas[1].$2['p_historia'], 5);
    });

    test('sin el servidor actualizado no se rompe nada', () async {
      final api = DestacadasApi((n, p) async => throw const ErrorNube('function destacadas_de does not exist'));
      expect(await api.de('dona'), isNull);
    });

    testWidgets('los círculos del perfil abren el visor con el nombre y sin anotar vistas', (t) async {
      final llamadas = <String>[];
      final hApi = HistoriasApi((n, p) async {
        llamadas.add(n);
        return null;
      });
      final dApi = DestacadasApi((n, p) async {
        llamadas.add(n);
        return n == 'destacadas_reportar' ? true : _destacadas();
      });
      await t.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(Scaffold(body: ListView(children: [FilaDestacadas(usuario: 'dona', api: dApi, historiasApi: hApi)])),
          animar: false));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('fila_destacadas')), findsOneWidget);
      expect(find.text('Verano'), findsOneWidget);
      expect(find.text('Vacía'), findsNothing);
      await t.tap(find.bySemanticsLabel('Destacada Verano'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(VisorHistorias), findsOneWidget);
      expect(find.text('Verano'), findsWidgets, reason: 'el visor lleva el nombre de la destacada');
      expect(llamadas.contains('ver_historia'), isFalse);
      expect(llamadas.contains('likes_historia'), isFalse);
      expect(find.text('Destacar'), findsNothing);
      // quien la mira puede reportarla
      await t.tap(find.byType(PopupMenuButton<String>));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Reportar esta historia'), findsOneWidget);
      await t.tap(find.text('Reportar esta historia'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.text('Reportar'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(llamadas.contains('destacadas_reportar'), isTrue);
      Navigator.of(t.element(find.byType(VisorHistorias))).pop();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('sin destacadas que ver, la fila no ocupa nada', (t) async {
      final dApi = DestacadasApi((n, p) async => {..._destacadas(), 'colecciones': []});
      await t.pumpWidget(_app(Scaffold(body: FilaDestacadas(usuario: 'dona', api: dApi))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('fila_destacadas')), findsNothing);
    });

    testWidgets('las mías apagadas: aviso de que siguen guardadas', (t) async {
      final dApi = DestacadasApi((n, p) async => _destacadas(esMio: true, activas: false));
      await t.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(Scaffold(body: ListView(children: [FilaDestacadas(usuario: 'dona', propio: true, api: dApi)])),
          animar: false));
      await t.pumpAndSettle();
      expect(find.textContaining('No se borraron'), findsOneWidget);
      expect(find.text('Nueva'), findsNothing, reason: 'sin beneficios no se crean más');
      expect(find.bySemanticsLabel(RegExp('Destacada Vacía')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('«Destacar» en mi historia: sin beneficios, la invitación', (t) async {
      final h = Historia.desde(_historia('portada', mia: true))!;
      final g = GrupoHistorias(persona: const PersonaBreve(usuario: 'yo', nombre: 'Yo'), esMio: true, historias: [h]);
      await t.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(
        VisorHistorias(grupos: [g], api: HistoriasApi((n, p) async => null), conSonido: false, conPaleta: false),
        animar: false,
      ));
      await t.pump();
      expect(find.text('Destacar'), findsOneWidget);
      await t.tap(find.text('Destacar'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Historias destacadas'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('«Destacar» siendo donador: elegir la destacada y guardarla', (t) async {
      Premium.i.estado = const EstadoPremium(premium: true, tipo: 'donador');
      final llamadas = <(String, Map<String, dynamic>)>[];
      final dApi = DestacadasApi((n, p) async {
        llamadas.add((n, p));
        return _destacadas(esMio: true);
      });
      final h = Historia.desde(_historia('portada', id: 55, mia: true))!;
      final g = GrupoHistorias(persona: const PersonaBreve(usuario: 'dona', nombre: 'Dona'), esMio: true, historias: [h]);
      await t.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(
        VisorHistorias(grupos: [g], api: HistoriasApi((n, p) async => null), conSonido: false, conPaleta: false, destacadasApi: dApi),
        animar: false,
      ));
      await t.pump();
      await t.tap(find.text('Destacar'));
      await t.pumpAndSettle();
      expect(find.text('Destacar en tu perfil'), findsOneWidget);
      await t.tap(find.bySemanticsLabel(RegExp('^Verano')));
      await t.pumpAndSettle();
      final anadir = llamadas.where((l) => l.$1 == 'destacadas_anadir').single.$2;
      expect(anadir['p_id'], 7);
      expect(anadir['p_historia'], 55);
      expect(find.text('Guardada en «Verano».'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
