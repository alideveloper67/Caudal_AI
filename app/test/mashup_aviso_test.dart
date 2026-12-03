import 'package:caudal/ui/paginas/mashup_aviso.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// «Mashup automático» en el teléfono: un acceso en la mesa vacía del Mezclador
/// que explica que se crea en el PC y se escucha desde la Comunidad. Cabe en
/// teléfonos de 360 y 412 dp, también con letra grande.
Future<void> _montar(WidgetTester t, double ancho, {double letra = 1.0}) async {
  t.view.physicalSize = Size(ancho, 760) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: temaCaudal(),
    home: MediaQuery.withClampedTextScaling(
      minScaleFactor: letra,
      maxScaleFactor: letra,
      child: Scaffold(
        body: ListView(padding: const EdgeInsets.all(Esp.lado), children: const [MashupEnPc()]),
      ),
    ),
  ));
  await t.pump();
}

void main() {
  for (final ancho in [360.0, 412.0]) {
    for (final letra in [1.0, 1.3]) {
      testWidgets('cabe a $ancho dp con letra x$letra y explica dónde se hace', (t) async {
        await _montar(t, ancho, letra: letra);
        expect(find.text(MashupEnPc.titulo), findsOneWidget);
        expect(find.text('En el PC'), findsOneWidget);
        expect(find.text(MashupEnPc.resumen), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tap(find.byType(MashupEnPc));
        await t.pumpAndSettle();
        expect(find.textContaining('solo lo hace Caudal para PC'), findsOneWidget);
        expect(find.textContaining('«Mashup automático»'), findsOneWidget);
        expect(find.textContaining('«mashup»'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Abrir la Comunidad'), findsOneWidget);
        expect(t.takeException(), isNull);
        // la hoja es oscura, como el resto
        final hoja = t.widget<BottomSheet>(find.byType(BottomSheet));
        expect(hoja.backgroundColor, C.superficie);
      });
    }
  }
}
