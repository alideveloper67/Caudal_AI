// Los diseños de las historias y de las notas (supabase/disenos_historias_notas.sql): claves, caída al
// diseño de siempre, que cada diseño se dibuje sin errores ni desbordes en pantallas chicas y grandes,
// y que lo elegido en los selectores sea lo que se publica.
import 'package:caudal/nucleo/disenos.dart';
import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/nucleo/social.dart';
import 'package:caudal/ui/paginas/historias_ui.dart';
import 'package:caudal/ui/paginas/notas_disenos.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _cancion = {'video_id': 'abc123', 'titulo': 'Jeremías 17-5 (versión larga de estudio)', 'artista': 'Canserbero', 'miniatura': ''};

Map<String, dynamic> _historia(String estilo, {String texto = 'La canción de mi semana', String? emoji = '🔥', bool letra = true,
        bool etiquetas = true}) =>
    {
      'id': 3,
      'cancion': _cancion,
      'inicio': 61,
      'texto': texto,
      'emoji': emoji,
      'estilo': estilo,
      'letra': letra
          ? [
              [0, 'Esta canción no es para nadie'],
              [4000, 'Que tu risita venía con la fecha ya vencía y ahora qué'],
              [9000, 'y tenga fe en que el camino se abre'],
            ]
          : [],
      'creado': DateTime(2026, 12, 10).toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 20)).toUtc().toIso8601String(),
      'es_mia': false,
      if (etiquetas)
        'etiquetas': [
          {'usuario': 'carla', 'nombre': 'Carla', 'foto_url': ''},
          {'usuario': 'dani', 'nombre': 'Dani', 'foto_url': ''},
        ],
    };

Map<String, dynamic> _nota(String estilo, {String texto = 'Esta me tiene en bucle todo el día'}) => {
      'id': 7,
      'cancion': _cancion,
      'texto': texto,
      'estilo': estilo,
      'creado': DateTime.now().toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 5)).toUtc().toIso8601String(),
      'es_mia': true,
      'total_reacciones': 0,
      'etiquetas': [
        {'usuario': 'carlita_larga_de_nombre', 'nombre': 'Carla', 'foto_url': ''},
        {'usuario': 'dani', 'nombre': 'Dani', 'foto_url': ''},
      ],
    };

Widget _app(Widget hijo, {bool animar = true}) => MaterialApp(
      theme: temaCaudal(),
      // por encima del Navigator: también vale para las hojas que se abren
      builder: (context, nav) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: !animar),
        child: nav!,
      ),
      home: hijo,
    );

void main() {
  group('Claves', () {
    test('las mismas listas que el servidor', () {
      expect(DisenosHistoria.claves, [
        'portada', 'aurora', 'atardecer', 'sakura', 'oceano', 'bosque', 'medianoche',
        'vinilo', 'neon', 'cristal', 'polaroid', 'ecualizador', 'cassette', 'minimal', 'holograma', 'revista', 'ondas',
      ]);
      expect(PaletaHistorias.estilos, DisenosHistoria.claves);
      expect(DisenosHistoria.nuevos.length, 10);
      expect(DisenosHistoria.ordenSelector.toSet(), DisenosHistoria.claves.toSet());
      expect(DisenosHistoria.ordenSelector.first, 'portada');
      expect(DisenosNota.claves,
          ['clasica', 'degradado', 'neon', 'cristal', 'vinilo', 'pastel', 'noche', 'fuego', 'holograma', 'minimal']);
      for (final d in [...DisenosHistoria.todos, ...DisenosNota.todos]) {
        expect(d.nombre.trim(), isNotEmpty);
      }
      expect(DisenosHistoria.nombre('neon'), 'Neón');
      expect(DisenosNota.nombre('clasica'), 'Clásica');
    });

    test('un diseño desconocido cae al de siempre', () {
      expect(DisenosHistoria.valido(' VINILO '), 'vinilo');
      expect(DisenosHistoria.valido('galaxia'), 'portada');
      expect(DisenosHistoria.valido(null), 'portada');
      expect(Historia.desde(_historia('Holograma'))!.estilo, 'holograma');
      expect(Historia.desde(_historia('de-una-app-futura'))!.estilo, 'portada');
      expect(DisenosNota.valido('FUEGO'), 'fuego');
      expect(DisenosNota.valido('arcoiris'), 'clasica');
      expect(DisenosNota.valido(42), 'clasica');
    });

    test('la nota lee su diseño y lo conserva al darle me gusta', () {
      expect(NotaMusical.desde(_nota('Neon'))!.estilo, 'neon');
      expect(NotaMusical.desde(_nota('raro'))!.estilo, 'clasica');
      expect(NotaMusical.desde({..._nota('noche')}..remove('estilo'))!.estilo, 'clasica', reason: 'servidor viejo');
      final n = NotaMusical.desde(_nota('fuego'))!;
      expect(n.conMeGusta(true).estilo, 'fuego');
      expect(n.conReaccion(null, 0).estilo, 'fuego');
    });

    test('publicar una nota manda p_estilo solo si no es la clásica', () async {
      final llamadas = <Map<String, dynamic>>[];
      final api = PerfilSocialApi((n, p) async {
        llamadas.add(p);
        return _nota(p['p_estilo'] as String? ?? 'clasica');
      });
      final c = CancionFav.desde(_cancion)!;
      final clasica = await api.publicarNota(c, 'hola');
      expect(llamadas.last.containsKey('p_estilo'), isFalse);
      expect(clasica!.estilo, 'clasica');
      final neon = await api.publicarNota(c, 'hola', estilo: 'neon');
      expect(llamadas.last['p_estilo'], 'neon');
      expect(neon!.estilo, 'neon');
      await api.publicarNota(c, 'hola', estilo: 'inventado');
      expect(llamadas.last.containsKey('p_estilo'), isFalse, reason: 'uno desconocido se manda como clásica');
    });
  });

  group('Historias: cada diseño se dibuja', () {
    for (final tam in const [Size(240, 427), Size(390, 844), Size(820, 1460)]) {
      testWidgets('los 17 diseños en ${tam.width.toInt()}×${tam.height.toInt()}', (t) async {
        await t.binding.setSurfaceSize(tam);
        addTearDown(() => t.binding.setSurfaceSize(null));
        for (final e in DisenosHistoria.claves) {
          for (final variante in [
            _historia(e),
            _historia(e, texto: '', emoji: null, letra: false, etiquetas: false),
            _historia(e, texto: 'Un texto bastante largo que llena la pegatina hasta el tope de ochenta letras ya', emoji: '🎧'),
          ]) {
            final h = Historia.desde(variante)!;
            await t.pumpWidget(_app(Scaffold(body: SizedBox.expand(child: LienzoHistoria(historia: h, ms: 5200)))));
            await t.pump(const Duration(milliseconds: 16));
            expect(t.takeException(), isNull, reason: '$e en $tam');
            // y avanzando el fragmento (lo que se mueve no rompe nada)
            await t.pumpWidget(_app(Scaffold(body: SizedBox.expand(child: LienzoHistoria(historia: h, ms: 12900)))));
            await t.pump(const Duration(milliseconds: 16));
            expect(t.takeException(), isNull, reason: '$e en $tam (más tarde)');
          }
        }
      });
    }

    testWidgets('sin animaciones ni miniatura: quieto y sin errores', (t) async {
      for (final e in DisenosHistoria.nuevos) {
        final h = Historia.desde(_historia(e))!;
        await t.pumpWidget(_app(
            Center(child: SizedBox(width: 120, height: 213, child: LienzoHistoria(historia: h, ms: 3000, animar: false, ligero: true))),
            animar: false));
        await t.pump();
        expect(t.takeException(), isNull, reason: e);
      }
    });

    testWidgets('el selector del creador cambia el diseño que se publica', (t) async {
      final llamadas = <(String, Map<String, dynamic>)>[];
      final api = HistoriasApi((n, p) async {
        llamadas.add((n, p));
        return _historia(p['p_estilo'] as String? ?? 'portada');
      });
      await t.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(
        CrearHistoriaPagina(
          api: api,
          pista: {..._cancion, 'duracion': 200},
          cargarLetra: (_) async => const [],
          conSonido: false,
          conPaleta: false,
          animar: false,
        ),
        animar: false,
      ));
      await t.pumpAndSettle();
      final selector = find.byKey(const ValueKey('selector_disenos_historia'));
      await t.scrollUntilVisible(selector, 200, scrollable: find.byType(Scrollable).first);
      Scrollable.ensureVisible(t.element(selector), alignment: 0.4);
      await t.pumpAndSettle();
      // los nuevos van justo después de la carátula
      expect(find.bySemanticsLabel('Diseño Vinilo'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Diseño Vinilo'));
      await t.pump();
      expect(t.state<CrearHistoriaPaginaState>(find.byType(CrearHistoriaPagina)).estilo, 'vinilo');
      await t.scrollUntilVisible(find.bySemanticsLabel('Diseño Revista'), 200,
          scrollable: find.descendant(of: selector, matching: find.byType(Scrollable)).first);
      await t.tap(find.bySemanticsLabel('Diseño Revista'));
      await t.pump();
      await t.tap(find.text('Compartir'));
      await t.pumpAndSettle();
      final p = llamadas.where((l) => l.$1 == 'publicar_historia').single.$2;
      expect(p['p_estilo'], 'revista');
      expect(t.takeException(), isNull);
    });
  });

  group('Notas: cada diseño se dibuja', () {
    for (final ancho in const [92.0, 150.0, 230.0]) {
      testWidgets('las 10 burbujas a $ancho de ancho, con texto y etiquetas', (t) async {
        for (final e in DisenosNota.claves) {
          for (final texto in ['Esta me tiene en bucle todo el día, de verdad que no paro', '']) {
            final n = NotaMusical.desde(_nota(e, texto: texto))!;
            var tocada = '';
            await t.pumpWidget(_app(Scaffold(
              body: Center(child: BurbujaNota(nota: n, ancho: ancho, alEtiqueta: (u) => tocada = u)),
            )));
            await t.pump(const Duration(milliseconds: 700));
            expect(t.takeException(), isNull, reason: '$e a $ancho');
            final con = find.textContaining('con @carlita_larga_de_nombre');
            expect(con, findsOneWidget, reason: 'las etiquetas se ven en $e');
            if (ancho >= 150) {
              await t.tap(con);
              expect(tocada, 'carlita_larga_de_nombre');
            }
          }
        }
      });
    }

    testWidgets('el escenario de la nota en grande con cada diseño', (t) async {
      for (final e in DisenosNota.claves.skip(1)) {
        final n = NotaMusical.desde(_nota(e))!;
        await t.pumpWidget(_app(Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: EscenarioNota(
                estilo: e,
                t: 2.5,
                alto: 320,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  BurbujaNotaDisenada(nota: n, ancho: 230, t: 2.5, giro: 0.3, lineas: 3),
                  const SizedBox(width: 150, height: 150),
                ]),
              ),
            ),
          ),
        )));
        await t.pump();
        expect(t.takeException(), isNull, reason: e);
      }
    });

    testWidgets('al cambiar la nota se elige el diseño y se publica', (t) async {
      final llamadas = <Map<String, dynamic>>[];
      final api = PerfilSocialApi((n, p) async {
        llamadas.add(p);
        return _nota(p['p_estilo'] as String? ?? 'clasica');
      });
      final actual = NotaMusical.desde(_nota('pastel'))!;
      NotaMusical? publicada;
      await t.binding.setSurfaceSize(const Size(412, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => publicada = await publicarNota(context, api, actual: actual),
              child: const Text('abrir'),
            ),
          ),
        ),
        animar: false,
      ));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      expect(find.text('Diseño'), findsOneWidget);
      expect(find.text('Pastel'), findsWidgets, reason: 'parte del diseño que tenía');
      await t.tap(find.bySemanticsLabel('Diseño Neón'));
      await t.pump();
      await t.tap(find.text('Cambiar nota'));
      await t.pumpAndSettle();
      expect(llamadas.single['p_estilo'], 'neon');
      expect(publicada?.estilo, 'neon');
      expect(t.takeException(), isNull);
    });
  });
}
