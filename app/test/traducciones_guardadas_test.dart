// Letras traducidas: se guardan en el teléfono y se ven sin conexión, se traducen al idioma del teléfono (o al
// elegido) y salen también bajo el verso de las historias. Sin red: el traductor se finge.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/traducciones_guardadas.dart';
import 'package:caudal/nucleo/traductor.dart';
import 'package:caudal/ui/reproductor/letra_idiomas.dart';
import 'package:caudal/ui/reproductor/traduccion_historia.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TraduccionesGuardadas.i.reiniciar();
    Traductor.olvidar();
    Traductor.destinoActual = () => 'es';
  });
  tearDown(() {
    Traductor.motorDePrueba = null;
    Traductor.destinoActual = idiomaDelSistema;
  });

  test('la huella es la misma que en el escritorio', () {
    // mismo valor que escritorio/pruebas/test_traductor.py
    expect(TraduccionesGuardadas.huella(['Hello', ' world ', '']), '8cc66ba9-3');
  });

  test('lo traducido se guarda y se ve sin conexión', () async {
    final pedidos = <String>[];
    Traductor.motorDePrueba = (t, d) async {
      pedidos.add(d);
      return (t.replaceAll('love', 'amor'), 'en');
    };
    final t = await Traductor.traducir('k', ['my love', 'baby']);
    expect(t!.lineas, ['my amor', '']);
    expect(t.idioma, 'en');
    expect(pedidos, ['es']);
    final crudo = (await SharedPreferences.getInstance()).getString(TraduccionesGuardadas.claveAlmacen)!;
    expect(crudo, contains('"k|es"'));

    // otro día y sin internet: sale de lo guardado
    Traductor.olvidar();
    TraduccionesGuardadas.i.reiniciar();
    Traductor.motorDePrueba = (_, _) async => throw Exception('sin red');
    final otra = await Traductor.traducir('k', ['my love', 'baby']);
    expect(otra!.lineas, ['my amor', '']);
    expect(TraduccionesGuardadas.i.cuantas, 1);

    // si la letra cambió, la guardada no sirve
    Traductor.olvidar();
    expect(await Traductor.traducir('k', ['my love', 'otra']), isNull);
    await TraduccionesGuardadas.i.borrarTodo();
    expect(TraduccionesGuardadas.i.cuantas, 0);
  });

  test('ya en ese idioma también se guarda', () async {
    Traductor.motorDePrueba = (t, _) async => (t, 'es');
    expect((await Traductor.traducir('m', ['te quiero']))!.mismoIdioma, isTrue);
    Traductor.olvidar();
    Traductor.motorDePrueba = (_, _) async => fail('ya estaba guardada');
    expect((await Traductor.traducir('m', ['te quiero']))!.mismoIdioma, isTrue);
  });

  test('se traduce al idioma elegido y el chino no se confunde', () async {
    final pedidos = <String>[];
    Traductor.motorDePrueba = (t, d) async {
      pedidos.add(d);
      return ('x', d.startsWith('zh') ? 'zh-CN' : 'ko');
    };
    await Traductor.traducir('n', ['사랑'], destino: 'en');
    await Traductor.traducir('n', ['사랑']);
    expect(pedidos, ['en', 'es']);
    expect((await Traductor.traducir('o', ['你好'], destino: 'zh-CN'))!.mismoIdioma, isTrue);
  });

  test('el guardado no pasa del tope y lo que se vuelve a usar se queda', () async {
    final g = TraduccionesGuardadas.prueba();
    for (var i = 0; i < TraduccionesGuardadas.tope + 3; i++) {
      await g.guardar('c$i', ['l$i'], traducidas: ['t$i']);
      if (i == TraduccionesGuardadas.tope - 1) await g.leer('c0', ['l0']); // la 0 se usó: pasa a ser nueva
    }
    expect(g.cuantas, TraduccionesGuardadas.tope);
    expect(await g.leer('c0', ['l0']), isNotNull);
    expect(await g.leer('c1', ['l1']), isNull);
  });

  test('el idioma del teléfono', () {
    expect(idiomaDelSistema(const Locale('es', 'PE')), 'es');
    expect(idiomaDelSistema(const Locale('en', 'US')), 'en');
    expect(idiomaDelSistema(const Locale('zh', 'TW')), 'zh-TW');
    expect(idiomaDelSistema(const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')), 'zh-CN');
    expect(idiomaDelSistema(const Locale('iw')), 'he');
  });

  test('a qué idioma: el elegido o el del teléfono', () async {
    SharedPreferences.setMockInitialValues({});
    final a = await Ajustes.cargar('prueba');
    expect(destinoTraduccion(a), 'es');
    await a.poner(ajTraducirA, 'en');
    expect(destinoTraduccion(a), 'en');
    expect(nombreDestinoTraduccion(a), 'Inglés');
    expect(destinoTraduccion(null), 'es');
  });

  testWidgets('la traducción sale bajo el verso de la historia y sigue al verso que suena', (t) async {
    SharedPreferences.setMockInitialValues({});
    final a = await Ajustes.cargar('prueba');
    Traductor.motorDePrueba = (texto, _) async => (texto.replaceAll('Hello', 'Hola').replaceAll('Goodbye', 'Adiós'), 'en');
    const letra = [(0, 'Hello'), (3000, 'Goodbye')];
    Widget lienzo(int i) => MaterialApp(
        home: Scaffold(
            backgroundColor: Colors.black,
            body: TraduccionVersoHistoria(letra: letra, indice: i, k: 1, animar: false, ajustes: a)));
    await t.pumpWidget(lienzo(0));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('Hola'), findsOneWidget);
    await t.pumpWidget(lienzo(1));
    await t.pump();
    expect(find.text('Adiós'), findsOneWidget);
    // apagada la traducción, no ocupa sitio
    await t.runAsync(() => a.poner(ajTraduccion, false));
    await t.pump();
    expect(find.text('Adiós'), findsNothing);
  });
}
