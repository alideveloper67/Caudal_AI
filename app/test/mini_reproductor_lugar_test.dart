// Dónde se ve el mini reproductor: solo en la pantalla de inicio de las cuatro pestañas
// (Inicio, Buscar, Tu biblioteca, Descargar), en su propio sitio (nunca encima de un botón),
// se aparta con el teclado y se esconde en cualquier pantalla de dentro. La música no se
// detiene por nada de esto. Se monta el Armazón de verdad con páginas de mentira.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/armazon.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ReproductorFalso extends ChangeNotifier implements Reproductor {
  _ReproductorFalso(this.actual);
  @override
  Json? actual;
  @override
  EstadoRepro estado = EstadoRepro.sonando;
  @override
  final ValueNotifier<Duration> posicion = ValueNotifier(Duration.zero);
  @override
  final ValueNotifier<Duration> duracion = ValueNotifier(const Duration(minutes: 3));
  @override
  Stream<String> get avisos => const Stream.empty();

  int detenciones = 0;

  @override
  Future<void> detener() async {
    detenciones++;
    estado = EstadoRepro.parado;
    notifyListeners();
  }

  @override
  Future<void> alternar() async {
    estado = estado == EstadoRepro.sonando ? EstadoRepro.pausa : EstadoRepro.sonando;
    notifyListeners();
  }

  @override
  Future<void> dispose() async => super.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ColeccionFalsa extends ChangeNotifier implements Coleccion {
  @override
  bool meGusta(String? clave) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StreamsFalsos implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DescargasFalsas extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final Json _cancion = {
  'tipo': 'pista', 'clave': 'yt:id1', 'video_id': 'id1', 'titulo': 'Canción 1', 'artista': 'Artista 1',
  'miniatura': '',
};

int _toquesUltimo = 0;
int _toquesFlotante = 0;

/// Una pantalla de dentro (perfil, chat, ajustes…): lista larga y un botón pegado abajo.
class _PantallaDeDentro extends StatelessWidget {
  const _PantallaDeDentro();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pantalla de dentro')),
        body: Column(children: [
          Expanded(child: ListView(children: [for (var i = 0; i < 30; i++) ListTile(title: Text('Fila $i'))])),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const ValueKey('ultimo'),
              onPressed: () => _toquesUltimo++,
              child: const Text('Último botón'),
            ),
          ),
        ]),
      );
}

/// La pantalla de inicio de una pestaña: lista larga, botón flotante y un botón para entrar.
Widget _pestana(String n) => Builder(
      builder: (context) => Scaffold(
        floatingActionButton: FloatingActionButton(
          key: ValueKey('flotante $n'),
          onPressed: () => _toquesFlotante++,
          child: const Icon(Icons.add),
        ),
        body: ListView(children: [
          TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const _PantallaDeDentro())),
            child: Text('Entrar $n'),
          ),
          TextButton(
            onPressed: () => showModalBottomSheet<void>(
                context: context, builder: (_) => const SizedBox(height: 120, child: Text('Una hoja'))),
            child: Text('Hoja $n'),
          ),
          const TextField(key: ValueKey('campo')),
          for (var i = 0; i < 40; i++) ListTile(title: Text('$n $i'), onTap: () {}),
        ]),
      ),
    );

Future<Servicios> _montar(WidgetTester t, {bool sonando = true, Size tamano = const Size(360, 640)}) async {
  SharedPreferences.setMockInitialValues({});
  _toquesUltimo = 0;
  _toquesFlotante = 0;
  final ajustes = await Ajustes.cargar('prueba');
  final s = Servicios(
    cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
    ajustes: ajustes,
    coleccion: _ColeccionFalsa(),
    reproductor: _ReproductorFalso(sonando ? _cancion : null),
    streams: _StreamsFalsos(),
    descargas: _DescargasFalsas(),
    cerrarSesion: () async {},
  );
  t.view.physicalSize = tamano * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: s,
    child: MaterialApp(
      scaffoldMessengerKey: s.mensajero,
      theme: temaCaudal().copyWith(splashFactory: NoSplash.splashFactory),
      home: Armazon(
        versionActual: '2.0.0',
        paginas: [for (final n in ['Inicio', 'Buscar', 'Biblioteca', 'Descargar']) _pestana(n)],
      ),
    ),
  ));
  await t.pump(const Duration(milliseconds: 400));
  return s;
}

Future<void> _entrar(WidgetTester t, [String n = 'Inicio']) async {
  await t.tap(find.text('Entrar $n'));
  await t.pumpAndSettle();
}

void main() {
  group('en las pestañas', () {
    for (final n in ['Inicio', 'Buscar', 'Tu biblioteca', 'Descargar']) {
      testWidgets('$n: se ve el mini y no tapa ni el final de la lista ni el botón flotante', (t) async {
        await _montar(t);
        if (n != 'Inicio') {
          await t.tap(find.text(n));
          await t.pumpAndSettle();
        }
        final pagina = n == 'Tu biblioteca' ? 'Biblioteca' : n;
        expect(find.byType(MiniReproductor), findsOneWidget);
        final mini = t.getRect(find.byType(MiniReproductor));
        // el contenido de la pestaña termina donde empieza el mini (hueco exacto)
        expect(t.getRect(find.byType(IndexedStack)).bottom, closeTo(mini.top, 0.5));
        // el botón flotante queda encima del mini y se puede tocar
        final flotante = find.byKey(ValueKey('flotante $pagina'));
        expect(t.getRect(flotante).bottom, lessThanOrEqualTo(mini.top));
        await t.tap(flotante);
        expect(_toquesFlotante, 1);
        // el último elemento de la lista también
        await t.scrollUntilVisible(find.text('$pagina 39'), 300, scrollable: find.byType(Scrollable).hitTestable().first);
        await t.pumpAndSettle();
        expect(t.getRect(find.text('$pagina 39')).bottom, lessThanOrEqualTo(mini.top));
        await t.tap(find.text('$pagina 39')); // sin aviso de que algo lo tapa
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('los avisos flotan sobre el mini, no debajo', (t) async {
      final s = await _montar(t);
      s.avisar('Añadida a Tus me gusta');
      await t.pumpAndSettle();
      final aviso = t.getRect(find.byType(SnackBar));
      expect(aviso.bottom, lessThanOrEqualTo(t.getRect(find.byType(MiniReproductor)).top + 0.5));
    });

    testWidgets('sin nada sonando no hay mini ni hueco', (t) async {
      await _montar(t, sonando: false);
      expect(find.byType(MiniReproductor), findsNothing);
      expect(find.byType(PastillaReproductor), findsNothing);
      // la pestaña llega hasta la franja de la versión
      final version = find.textContaining('Caudal ');
      expect(t.getRect(find.byType(IndexedStack)).bottom, closeTo(t.getRect(version).top, 3.5));
    });

    testWidgets('una hoja abierta (una nota, un menú) aparta el mini y al cerrarla vuelve', (t) async {
      final s = await _montar(t);
      await t.tap(find.text('Hoja Inicio'));
      await t.pumpAndSettle();
      expect(find.text('Una hoja'), findsOneWidget);
      expect(find.byType(MiniReproductor), findsNothing);
      expect(s.reproductor.estado, EstadoRepro.sonando, reason: 'la música sigue');
      Navigator.of(t.element(find.text('Una hoja'))).pop();
      await t.pumpAndSettle();
      expect(find.byType(MiniReproductor), findsOneWidget);
    });
  });

  group('en una pantalla de dentro', () {
    testWidgets('no hay mini, usa todo el alto y el último botón se puede tocar', (t) async {
      final s = await _montar(t);
      final r = s.reproductor as _ReproductorFalso;
      await _entrar(t);
      expect(find.text('Pantalla de dentro'), findsOneWidget);
      expect(find.byType(MiniReproductor), findsNothing);
      expect(find.byType(PastillaReproductor), findsNothing);
      // la pantalla llega hasta la franja de la versión: ningún hueco reservado
      final ultimo = find.byKey(const ValueKey('ultimo'));
      final version = find.textContaining('Caudal ');
      expect(t.getRect(ultimo).bottom, closeTo(t.getRect(version).top, 3.5));
      await t.tap(ultimo);
      expect(_toquesUltimo, 1);
      // la música sigue
      expect(r.detenciones, 0);
      expect(r.estado, EstadoRepro.sonando);
      expect(r.actual, isNotNull);
      expect(t.takeException(), isNull);
    });

    testWidgets('la pestaña lleva una onda y, al tocarla, vuelve el mini', (t) async {
      final s = await _montar(t);
      expect(find.byKey(const ValueKey('onda_pestana')), findsNothing);
      await _entrar(t);
      expect(find.byKey(const ValueKey('onda_pestana')), findsOneWidget);
      await t.tap(find.text('Inicio'));
      await t.pumpAndSettle();
      expect(find.text('Pantalla de dentro'), findsNothing);
      expect(find.byType(MiniReproductor), findsOneWidget);
      expect(find.byKey(const ValueKey('onda_pestana')), findsNothing);
      expect((s.reproductor as _ReproductorFalso).detenciones, 0);
    });

    testWidgets('al volver atrás el mini reaparece', (t) async {
      await _montar(t);
      await _entrar(t);
      expect(find.byType(MiniReproductor), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.byType(MiniReproductor), findsOneWidget);
    });

    testWidgets('cada pestaña lleva su cuenta: entrar en Inicio no esconde el mini de Buscar', (t) async {
      await _montar(t);
      await _entrar(t);
      expect(find.byType(MiniReproductor), findsNothing);
      await t.tap(find.text('Buscar'));
      await t.pumpAndSettle();
      expect(find.byType(MiniReproductor), findsOneWidget);
      await t.tap(find.text('Inicio'));
      await t.pumpAndSettle();
      // se vuelve a la pantalla de dentro que se dejó abierta
      expect(find.text('Pantalla de dentro'), findsOneWidget);
      expect(find.byType(MiniReproductor), findsNothing);
    });
  });

  group('con el teclado', () {
    testWidgets('se aparta mientras está abierto y vuelve al cerrarlo; la música sigue', (t) async {
      final s = await _montar(t);
      t.view.viewInsets = const FakeViewPadding(bottom: 600);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      expect(find.byType(MiniReproductor), findsNothing);
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      expect(find.byType(MiniReproductor), findsOneWidget);
      expect((s.reproductor as _ReproductorFalso).detenciones, 0);
      expect(s.reproductor.estado, EstadoRepro.sonando);
    });
  });

  group('la pastilla', () {
    testWidgets('achicado, ocupa poco, va en la esquina y vuelve al tocarla', (t) async {
      final s = await _montar(t);
      final r = s.reproductor as _ReproductorFalso;
      final antes = t.getRect(find.byType(IndexedStack)).bottom;
      await t.fling(find.byType(MiniReproductor), const Offset(0, 160), 1500);
      await t.pumpAndSettle();
      expect(find.byType(MiniReproductor), findsNothing);
      final pastilla = t.getRect(find.byType(PastillaReproductor));
      // en la esquina de la derecha, bajita
      expect(pastilla.right, greaterThan(300));
      expect(pastilla.height, lessThanOrEqualTo(40));
      // la pantalla gana sitio y la pastilla tampoco tapa nada
      expect(t.getRect(find.byType(IndexedStack)).bottom, greaterThan(antes + 20));
      expect(t.getRect(find.byType(IndexedStack)).bottom, lessThanOrEqualTo(pastilla.top + 0.5));
      // su botón pausa sin abrir nada
      await t.tap(find.descendant(of: find.byType(PastillaReproductor), matching: find.byType(IconButton)));
      await t.pump();
      expect(r.estado, EstadoRepro.pausa);
      expect(find.byType(PastillaReproductor), findsOneWidget);
      // tocar el título lo vuelve a abrir
      await t.tap(find.descendant(of: find.byType(PastillaReproductor), matching: find.text('Canción 1')));
      await t.pumpAndSettle();
      expect(find.byType(MiniReproductor), findsOneWidget);
      expect(r.detenciones, 0);
    });

    testWidgets('en una pantalla de dentro tampoco se ve', (t) async {
      await _montar(t);
      await t.fling(find.byType(MiniReproductor), const Offset(0, 160), 1500);
      await t.pumpAndSettle();
      await _entrar(t);
      expect(find.byType(PastillaReproductor), findsNothing);
      expect(find.byKey(const ValueKey('onda_pestana')), findsOneWidget);
    });
  });

  testWidgets('pantalla ancha (tableta): mismo trato, el mini bajo las pestañas', (t) async {
    await _montar(t, tamano: const Size(1100, 800));
    expect(find.byType(MiniReproductor), findsOneWidget);
    final mini = t.getRect(find.byType(MiniReproductor));
    expect(t.getRect(find.byType(IndexedStack)).bottom, closeTo(mini.top, 0.5));
    await _entrar(t);
    expect(find.byType(MiniReproductor), findsNothing);
    t.takeException(); // la letra de las pruebas desborda el menú lateral (ver version_visible_test)
  });
}
