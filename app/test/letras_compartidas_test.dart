import 'package:caudal/nucleo/fragmento_chat.dart';
import 'package:caudal/nucleo/historias.dart' show PaletaHistorias;
import 'package:caudal/nucleo/premium_letras.dart';
import 'package:caudal/nucleo/verso_compartido.dart';
import 'package:caudal/ui/paginas/compartir_letra.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _pista = {
  'video_id': 'abc123',
  'clave': 'yt:abc123',
  'titulo': 'Una canción con un título bastante largo para ver si se corta bien',
  'artista': 'Artista Invitado, Otro Artista y Unos Cuantos Más',
  'miniatura': '',
  'duracion': 200,
};

void main() {
  group('lo que viaja', () {
    test('al chat: los versos entre comillas, uno por línea, sin vacíos', () {
      expect(VersoCompartido.textoChat(['  Hola  ', '', 'mundo   bonito']), '«Hola\nmundo bonito»');
      expect(VersoCompartido.textoChat(const []), '');
      final largo = VersoCompartido.textoChat([for (var i = 0; i < 100; i++) 'un verso larguísimo número $i']);
      expect(largo.length, lessThanOrEqualTo(VersoCompartido.maxChat));
      expect(largo, endsWith('…»'));
    });

    test('a la historia: cabe en lo que admite y va en una sola línea', () {
      final t = VersoCompartido.textoHistoria([
        'Y si mañana no me ves llegar',
        'no es que me fui, es que aprendí a volar sobre la ciudad dormida',
      ]);
      expect(t.length, lessThanOrEqualTo(PaletaHistorias.maxTexto));
      expect(t, startsWith('«Y si mañana'));
      expect(t, isNot(contains('\n')));
      expect(VersoCompartido.textoHistoria(['corto']), '«corto»');
    });

    test('el segundo del verso: el primero elegido, aunque se eligiera después', () {
      final tiempos = [0, 12400, 18900, 25100];
      expect(VersoCompartido.segundoDe(tiempos, {3, 1}), 12);
      expect(VersoCompartido.segundoDe(tiempos, {2}), 18);
      expect(VersoCompartido.segundoDe(null, {1}), isNull);
      expect(VersoCompartido.segundoDe(tiempos, const <int>{}), isNull);
      expect(VersoCompartido.segundoDe(tiempos, {9}), isNull);
    });

    test('al chat va un fragmento que empieza en el verso y cabe en la canción', () {
      final p = VersoCompartido.pistaChat(_pista, ['Hola', 'mundo'], 192);
      final f = Fragmento.de(p)!;
      expect(f.verso, 'Hola / mundo');
      expect(f.fin, lessThanOrEqualTo(200));
      expect(Fragmento.de(VersoCompartido.pistaChat(_pista, ['Hola'], null)), isNull);
      expect(Fragmento.de(VersoCompartido.pistaHistoria(p)), isNull);
    });
  });

  group('la hoja de compartir letra', () {
    setUp(() => esPremiumLetras = () => true);

    Future<void> abrir(WidgetTester tester, List<String> lineas, {Set<int>? elegidas, Size tam = const Size(390, 860)}) async {
      tester.view.physicalSize = tam * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HojaCompartirLetra(
              pista: _pista, lineas: lineas, color: const Color(0xFF7A3FD0), lineaActual: 0, elegidas: elegidas,
              tiempos: [for (var i = 0; i < lineas.length; i++) i * 4000]),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 400));
    }

    /// Lleva [f] al centro de la vista (subiendo o bajando) para que el toque le llegue.
    Future<void> centrar(WidgetTester tester, Finder f, {bool arriba = false}) async {
      await tester.scrollUntilVisible(f, arriba ? -300 : 300, scrollable: find.byType(Scrollable).first);
      await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
      await tester.pump();
    }

    /// Baja hasta la lista de líneas (se construye a medida que se ve).
    Future<void> bajar(WidgetTester tester) => tester.scrollUntilVisible(find.textContaining('de 8)'), 300,
        scrollable: find.byType(Scrollable).first);

    /// Pasa por todos los diseños y formatos: ninguno se desborda.
    Future<void> recorrerDisenos(WidgetTester tester) async {
      for (final estilo in ['Estado', 'Color', 'Oscuro', 'Claro', 'Neón', 'Cristal', 'Papel', 'Aurora']) {
        for (final formato in ['Cuadrada', 'Vertical', 'Historia']) {
          await centrar(tester, find.widgetWithText(ChoiceChip, estilo), arriba: true);
          await tester.tap(find.widgetWithText(ChoiceChip, estilo));
          await centrar(tester, find.widgetWithText(ChoiceChip, formato));
          await tester.tap(find.widgetWithText(ChoiceChip, formato));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: '$estilo · $formato');
        }
      }
    }

    testWidgets('versos larguísimos (8 elegidos) no desbordan ninguna tarjeta', (tester) async {
      final largos = [
        for (var i = 0; i < 10; i++)
          'Este es un verso larguísimo número $i que no termina nunca porque la canción lo repite y lo estira '
              'hasta que ya no cabe en ninguna parte de la pantalla supercalifragilísticoespialidoso'
      ];
      await abrir(tester, largos, elegidas: {0, 1, 2, 3, 4, 5, 6, 7});
      await bajar(tester);
      expect(find.textContaining('(8 de 8)'), findsOneWidget);
      await recorrerDisenos(tester);
    });

    testWidgets('un verso corto tampoco, y en pantalla angosta', (tester) async {
      await abrir(tester, ['Ay', '', 'sí'], elegidas: {0}, tam: const Size(320, 640));
      await bajar(tester);
      expect(find.textContaining('(1 de 8)'), findsOneWidget);
      await recorrerDisenos(tester);
    });

    testWidgets('mantener pulsado un verso abre con ese solo; tocar suma y quita', (tester) async {
      final lineas = ['primera', 'segunda', '', 'tercera', 'cuarta'];
      await abrir(tester, lineas, elegidas: {3});
      await bajar(tester);
      expect(find.textContaining('(1 de 8)'), findsOneWidget);
      // sin elección previa entran la que suena y las siguientes
      await centrar(tester, find.text('segunda').last);
      await tester.tap(find.text('segunda').last);
      await tester.pump();
      await bajar(tester);
      expect(find.textContaining('(2 de 8)'), findsOneWidget);
      await tester.tap(find.text('segunda').last);
      await tester.pump();
      await bajar(tester);
      expect(find.textContaining('(1 de 8)'), findsOneWidget);
      // los destinos de dentro de Caudal están
      expect(find.text('A un chat'), findsOneWidget);
      expect(find.text('A tu historia'), findsOneWidget);
    });

    testWidgets('sin elección dada entran la línea que suena y las siguientes (hasta 4)', (tester) async {
      await abrir(tester, ['a', 'b', 'c', 'd', 'e', 'f']);
      await bajar(tester);
      expect(find.textContaining('(4 de 8)'), findsOneWidget);
    });

    testWidgets('sin nada elegido los botones de enviar se apagan', (tester) async {
      await abrir(tester, ['solo'], elegidas: {0});
      await bajar(tester);
      await centrar(tester, find.text('solo').last);
      await tester.tap(find.text('solo').last);
      await tester.pump();
      final chat = tester.widget<ButtonStyleButton>(
          find.ancestor(of: find.text('A un chat'), matching: find.bySubtype<ButtonStyleButton>()));
      expect(chat.onPressed, isNull);
    });
  });
}
