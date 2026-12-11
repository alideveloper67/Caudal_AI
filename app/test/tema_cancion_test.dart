// «Tema que cambia con la canción»: el contraste de la paleta derivada y que el tema vuelve al de siempre.
import 'dart:math';

import 'package:caudal/nucleo/coleccion.dart' show Json;
import 'package:caudal/nucleo/premium_letras.dart';
import 'package:caudal/nucleo/tema_cancion.dart';
import 'package:caudal/ui/reproductor/paleta_portada.dart';
import 'package:caudal/ui/tema.dart';
import 'package:caudal/ui/tema_cancion_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Suena extends ChangeNotifier {
  Json? actual;
  void poner(String? url) {
    actual = url == null ? null : {'miniatura': url};
    notifyListeners();
  }
}

Future<void> _esperar() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('contraste', () {
    test('la cuenta del contraste es la de WCAG', () {
      expect(contrasteEntre(Colors.white, Colors.black), closeTo(21, 0.01));
      expect(contrasteEntre(Colors.white, Colors.white), closeTo(1, 0.001));
    });

    test('conContraste no toca un color que ya se lee y arregla el que no', () {
      const claro = Color(0xFF67E8F9);
      expect(conContraste(claro, C.fondo), claro);
      const hondo = Color(0xFF1A1050);
      final arreglado = conContraste(hondo, C.fondo);
      expect(contrasteEntre(arreglado, C.fondo), greaterThanOrEqualTo(4.5));
      // conserva el tono (más o menos)
      expect((HSLColor.fromColor(arreglado).hue - HSLColor.fromColor(hondo).hue).abs(), lessThan(3));
    });

    test('cualquier carátula da colores legibles (AA) donde hay texto', () {
      final azar = Random(7);
      Color color() => Color.fromARGB(255, azar.nextInt(256), azar.nextInt(256), azar.nextInt(256));
      const texto = Color(0xFFF3F5F9);
      for (var i = 0; i < 400; i++) {
        final c = coloresDeCancion(acento: color(), fondo: color(), contraste: color(), fondoApp: C.fondo);
        expect(contrasteEntre(c.acento, C.fondo), greaterThanOrEqualTo(4.5), reason: 'acento $i');
        expect(contrasteEntre(c.acentoAlto, C.fondo), greaterThanOrEqualTo(4.5), reason: 'alto $i');
        expect(contrasteEntre(c.acentoTexto, c.acento), greaterThanOrEqualTo(4.5), reason: 'texto sobre acento $i');
        expect(contrasteEntre(texto, c.cabecera), greaterThanOrEqualTo(4.5), reason: 'cabecera $i');
        expect(contrasteEntre(texto, c.fondo), greaterThanOrEqualTo(4.5), reason: 'fondo $i');
        expect(contrasteEntre(texto, c.contraste), greaterThanOrEqualTo(4.5), reason: 'contraste $i');
      }
    });

    test('los casos difíciles: negro, blanco, amarillo puro', () {
      for (final a in const [Color(0xFF000000), Color(0xFFFFFFFF), Color(0xFFFFFF00), Color(0xFF0000FF)]) {
        final c = coloresDeCancion(acento: a, fondo: a, contraste: a, fondoApp: C.fondo);
        expect(contrasteEntre(c.acento, C.fondo), greaterThanOrEqualTo(4.5));
        expect(contrasteEntre(c.acentoTexto, c.acento), greaterThanOrEqualTo(4.5));
        expect(contrasteEntre(const Color(0xFFF3F5F9), c.cabecera), greaterThanOrEqualTo(4.5));
      }
    });
  });

  group('el tema sigue a la canción', () {
    late _Suena suena;
    late Color acentoDeSiempre;
    var donador = true;
    const rojo = PaletaPortada(fondo: Color(0xFF6A1020), acento: Color(0xFFFF3355), contraste: Color(0xFF301018));
    const verde = PaletaPortada(fondo: Color(0xFF105A30), acento: Color(0xFF33FF88), contraste: Color(0xFF0A2A18));

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      donador = true;
      esPremiumLetras = () => donador;
      Aspecto.aplicar('cian', 'oscuro');
      acentoDeSiempre = C.acento;
      TemaCancion.i.reiniciarParaPruebas();
      TemaCancionApp.i.reiniciarParaPruebas();
      TemaCancionApp.i.paletaDeUrl = (url) async => switch (url) {
            'rojo' => rojo,
            'verde' => verde,
            _ => PaletaPortada.neutra,
          };
      suena = _Suena();
      TemaCancionApp.i.vincularCon(suena, () => suena.actual);
      await _esperar();
    });

    tearDown(() {
      TemaCancionApp.i.reiniciarParaPruebas();
      TemaCancion.i.reiniciarParaPruebas();
      esPremiumLetras = () => false;
      Aspecto.aplicar('cian', 'oscuro');
    });

    test('apagado no cambia nada', () async {
      suena.poner('rojo');
      await _esperar();
      expect(TemaCancion.i.colores, isNull);
      expect(C.acento, acentoDeSiempre);
    });

    test('encendido toma la carátula, cambia con la canción y vuelve al apagarlo', () async {
      var avisos = 0;
      void contar() => avisos++;
      TemaCancion.i.addListener(contar);
      addTearDown(() => TemaCancion.i.removeListener(contar));

      await TemaCancion.i.poner(true);
      suena.poner('rojo');
      await _esperar();
      final enRojo = TemaCancion.i.colores!;
      expect(C.acento, enRojo.acento);
      expect(HSLColor.fromColor(C.acento).hue, closeTo(HSLColor.fromColor(rojo.acento).hue, 3));
      expect(avisos, greaterThan(0));

      suena.poner('verde');
      await _esperar();
      expect(TemaCancion.i.colores, isNot(enRojo));
      expect(C.acento, TemaCancion.i.colores!.acento);

      await TemaCancion.i.poner(false);
      await _esperar();
      expect(TemaCancion.i.colores, isNull);
      expect(C.acento, acentoDeSiempre);
      expect(TemaCancionApp.i.baseParaPruebas, isNull);
    });

    test('una carátula que no se puede leer deja el tema de siempre', () async {
      await TemaCancion.i.poner(true);
      suena.poner('rojo');
      await _esperar();
      suena.poner('rota');
      await _esperar();
      expect(TemaCancion.i.colores, isNull);
      expect(C.acento, acentoDeSiempre);
    });

    test('sin beneficios de donador vuelve el tema de siempre', () async {
      await TemaCancion.i.poner(true);
      suena.poner('rojo');
      await _esperar();
      expect(TemaCancion.i.colores, isNotNull);
      donador = false;
      TemaCancion.i.revisar();
      await _esperar();
      expect(TemaCancion.i.colores, isNull);
      expect(C.acento, acentoDeSiempre);
    });

    test('cambiar el color en Aspecto con la canción mandando: al apagar vuelve el color nuevo', () async {
      await TemaCancion.i.poner(true);
      suena.poner('verde');
      await _esperar();
      final cancion = TemaCancion.i.colores!.acento;
      Aspecto.aplicar('violeta', 'oscuro');
      expect(C.acento, cancion, reason: 'la canción sigue mandando');
      await TemaCancion.i.poner(false);
      await _esperar();
      expect(C.acento, Aspecto.acentos['violeta']!.$2);
    });

    test('sin canción, el tema de siempre', () async {
      await TemaCancion.i.poner(true);
      suena.poner('rojo');
      await _esperar();
      suena.poner(null);
      await _esperar();
      expect(TemaCancion.i.colores, isNull);
      expect(C.acento, acentoDeSiempre);
    });

    test('la opción se recuerda en el teléfono', () async {
      await TemaCancion.i.poner(true);
      TemaCancion.i.reiniciarParaPruebas();
      expect(TemaCancion.i.encendido, isFalse);
      await TemaCancion.i.cargar();
      expect(TemaCancion.i.encendido, isTrue);
    });
  });

  testWidgets('la opción en Aspecto: el donador la enciende; sin beneficios no se puede', (t) async {
    SharedPreferences.setMockInitialValues({});
    TemaCancion.i.reiniciarParaPruebas();
    addTearDown(() {
      TemaCancion.i.reiniciarParaPruebas();
      esPremiumLetras = () => false;
    });
    esPremiumLetras = () => true;
    await t.pumpWidget(MaterialApp(theme: temaCaudal(), home: const Scaffold(body: AjusteTemaCancion())));
    expect(find.text('Colores que cambian con la canción'), findsOneWidget);
    await t.tap(find.byType(Switch));
    await t.pump();
    expect(TemaCancion.i.encendido, isTrue);

    esPremiumLetras = () => false;
    TemaCancion.i.revisar();
    await t.pump();
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);
  });
}
