// El modo selección: marcar varias canciones (mantener pulsada una), la barra de abajo y lo que
// hace cada acción (me gusta, quitar de una lista, cola y remix con el DJ).
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/mezcla_dj.dart';
import 'package:caudal/nucleo/seleccion.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/comunes.dart';
import 'package:caudal/ui/paginas/mezclador_pagina.dart';
import 'package:caudal/ui/seleccion_barra.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json _p(int n) => {
      'tipo': 'pista', 'clave': 'yt:vid$n', 'video_id': 'vid$n', 'titulo': 'Canción $n',
      'artista': 'Artista', 'miniatura': '',
    };

class _R extends ChangeNotifier implements Reproductor {
  @override
  Json? actual;
  @override
  EstadoRepro estado = EstadoRepro.pausa;
  final cola = <Json>[];
  final reproducidas = <List<Json>>[];

  @override
  Future<void> agregarACola(List<Json> pistas) async => cola.addAll(pistas);

  @override
  Future<void> reproducirLista(List<Json> pistas,
      {int inicio = 0, Json? contexto, bool? aleatorio, String? modo, Duration desde = Duration.zero}) async {
    reproducidas.add(pistas);
  }

  @override
  Future<void> dispose() async => super.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Col extends ChangeNotifier implements Coleccion {
  final gustan = <String>{};
  final deLista = <int, List<Json>>{};
  final quitadasDeLista = <String>[];

  @override
  bool meGusta(String? clave) => clave != null && gustan.contains(clave);

  @override
  Future<bool> alternarMeGusta(Json pista) async {
    final c = '${pista['clave']}';
    final ahora = !gustan.contains(c);
    ahora ? gustan.add(c) : gustan.remove(c);
    notifyListeners();
    return ahora;
  }

  @override
  bool estaDescargada(Json pista) => false;

  @override
  Future<List<Json>> pistasDeLista(int id) async => List.of(deLista[id] ?? const []);

  @override
  Future<void> quitarVariasDeLista(int id, List<String> claves) async {
    quitadasDeLista.addAll(claves);
    deLista[id] = [for (final p in deLista[id] ?? const <Json>[]) if (!claves.contains('${p['clave']}')) p];
  }

  @override
  Future<int> agregarALista(int id, List<Json> nuevas) async {
    deLista[id] = [...?deLista[id], ...nuevas];
    return nuevas.length;
  }

  @override
  Future<void> moverEnLista(int id, List<String> claves) async {
    final por = {for (final p in deLista[id] ?? const <Json>[]) '${p['clave']}': p};
    deLista[id] = [for (final c in claves) if (por[c] != null) por[c]!];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Str implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Desc extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

late _R _r;
late _Col _c;
late Servicios _s;

Future<void> _montar(WidgetTester t, Widget Function(Servicios) hijo) async {
  SharedPreferences.setMockInitialValues({});
  final ajustes = await Ajustes.cargar('prueba');
  _r = _R();
  _c = _Col();
  _s = Servicios(
    cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
    ajustes: ajustes,
    coleccion: _c,
    reproductor: _r,
    streams: _Str(),
    descargas: _Desc(),
    cerrarSesion: () async {},
  );
  t.view.physicalSize = const Size(400, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: _s,
    child: MaterialApp(
      theme: temaCaudal(),
      scaffoldMessengerKey: _s.mensajero,
      home: Scaffold(body: hijo(_s)),
    ),
  ));
  await t.pump(const Duration(milliseconds: 300));
}

Widget _pantalla(Servicios s, List<Json> pistas, {ListaSeleccionable? lista}) => Stack(children: [
      ListView(children: [
        for (final p in pistas)
          FilaPista(pista: p, alPulsar: () => s.reproductor.reproducirLista([p]), listaSel: lista),
      ]),
      const Positioned(left: 0, right: 0, bottom: 0, child: BarraSeleccion()),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SeleccionPistas', () {
    test('entrar marca la primera; alternar marca y desmarca; la última desmarcada termina', () {
      final s = SeleccionPistas();
      expect(s.activa, isFalse);
      s.entrar(_p(1));
      expect(s.activa, isTrue);
      expect(s.cuenta, 1);
      s.alternar(_p(2));
      s.alternar(_p(3));
      expect([for (final p in s.elegidas) p['clave']], ['yt:vid1', 'yt:vid2', 'yt:vid3']);
      s.alternar(_p(2));
      expect(s.esta(_p(2)), isFalse);
      expect(s.cuenta, 2);
      s.alternar(_p(1));
      s.alternar(_p(3));
      expect(s.activa, isFalse);
      expect(s.cuenta, 0);
    });

    test('«Todas» marca las de la pantalla y vuelve a quitarlas', () {
      final s = SeleccionPistas();
      final todas = [for (var i = 1; i <= 5; i++) _p(i)];
      final lista = ListaSeleccionable(visibles: () => todas);
      s.entrar(todas.first, lista: lista);
      expect(s.estanTodas, isFalse);
      s.todas();
      expect(s.cuenta, 5);
      expect(s.estanTodas, isTrue);
      s.todas();
      expect(s.activa, isFalse);
    });

    test('se reconoce la misma canción venga de donde venga, y la pantalla de origen la suelta', () {
      final s = SeleccionPistas();
      expect(SeleccionPistas.clave({'video_id': 'x'}), 'x');
      expect(SeleccionPistas.clave({'archivo': '/a.mp3'}), '/a.mp3');
      expect(SeleccionPistas.clave({'titulo': 'T', 'artista': 'A'}), 'T|A');
      final lista = ListaSeleccionable(visibles: () => const []);
      final otra = ListaSeleccionable(visibles: () => const []);
      s.entrar(_p(1), lista: lista);
      s.salirSiEs(otra);
      expect(s.activa, isTrue);
      s.salirSiEs(lista);
      expect(s.activa, isFalse);
    });

    test('avisa a quien escucha en cada cambio', () {
      final s = SeleccionPistas();
      var avisos = 0;
      s.addListener(() => avisos++);
      s.entrar(_p(1));
      s.alternar(_p(2));
      s.salir();
      s.salir(); // la segunda no hace nada
      expect(avisos, 3);
    });
  });

  group('en pantalla', () {
    testWidgets('mantener pulsada una canción entra; tocar marca y desmarca; sin barra no hay nada', (t) async {
      await _montar(t, (s) => _pantalla(s, [_p(1), _p(2), _p(3)]));
      expect(find.byType(BarraSeleccion), findsOneWidget);
      expect(find.textContaining('seleccionada'), findsNothing);
      await t.longPress(find.text('Canción 2'));
      await t.pumpAndSettle();
      expect(_s.seleccion.activa, isTrue);
      expect(find.text('1 seleccionada'), findsOneWidget);
      await t.tap(find.text('Canción 3'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('2 seleccionadas'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
      // tocar una marcada la desmarca y tocar no reproduce mientras se elige
      await t.tap(find.text('Canción 2'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('1 seleccionada'), findsOneWidget);
      expect(_r.reproducidas, isEmpty);
      // la equis termina
      await t.tap(find.byIcon(Icons.close_rounded));
      await t.pumpAndSettle();
      expect(_s.seleccion.activa, isFalse);
      expect(find.textContaining('seleccionada'), findsNothing);
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    });

    testWidgets('fuera del modo selección, tocar reproduce como siempre', (t) async {
      await _montar(t, (s) => _pantalla(s, [_p(1), _p(2)]));
      await t.tap(find.text('Canción 1'));
      await t.pump();
      expect(_r.reproducidas.length, 1);
    });

    testWidgets('«Todas» y «Ninguna» según la lista de la pantalla', (t) async {
      final pistas = [_p(1), _p(2), _p(3)];
      await _montar(t, (s) => _pantalla(s, pistas, lista: ListaSeleccionable(visibles: () => pistas)));
      await t.longPress(find.text('Canción 1'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Todas'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('3 seleccionadas'), findsOneWidget);
      expect(find.text('Ninguna'), findsOneWidget);
    });

    testWidgets('A la cola, Me gusta y las acciones propias de la pantalla', (t) async {
      final pistas = [_p(1), _p(2), _p(3)];
      var recibidas = 0;
      final lista = ListaSeleccionable(visibles: () => pistas, extras: [
        AccionSel(Icons.remove_circle_outline_rounded, 'Quitar', (_, ps) async {
          recibidas = ps.length;
          return true;
        }, peligro: true),
      ]);
      await _montar(t, (s) => _pantalla(s, pistas, lista: lista));
      // a la cola
      await t.longPress(find.text('Canción 1'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Canción 2'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('A la cola'));
      await t.pumpAndSettle();
      expect([for (final p in _r.cola) p['clave']], ['yt:vid1', 'yt:vid2']);
      expect(_s.seleccion.activa, isFalse);
      // me gusta (solo las que aún no lo eran)
      _c.gustan.add('yt:vid1');
      await t.longPress(find.text('Canción 1'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Canción 3'));
      await t.pump(const Duration(milliseconds: 300));
      // la barra se desliza de lado: «Me gusta» está al final y se llega a ella con el dedo
      await t.scrollUntilVisible(find.text('Me gusta'), 120,
          scrollable: find.descendant(of: find.byType(BarraSeleccion), matching: find.byType(Scrollable)));
      await t.tap(find.text('Me gusta'));
      await t.pumpAndSettle();
      expect(_c.gustan, {'yt:vid1', 'yt:vid3'});
      expect(_s.seleccion.activa, isFalse);
      // acción propia
      await t.longPress(find.text('Canción 2'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Canción 3'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Quitar'));
      await t.pumpAndSettle();
      expect(recibidas, 2);
      expect(_s.seleccion.activa, isFalse);
      await t.pump(const Duration(seconds: 6)); // el aviso con «Deshacer» se va
    });

    testWidgets('«Remix DJ» ofrece los estilos y abre el Mezclador con lo elegido', (t) async {
      final pistas = [_p(1), _p(2), _p(3)];
      Widget? abierta;
      await _montar(t, (s) {
        s.abrirEnPestana = (w) => abierta = w;
        return _pantalla(s, pistas);
      });
      await t.longPress(find.text('Canción 1'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Canción 3'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Remix DJ'));
      await t.pumpAndSettle();
      for (final x in PerfilMezcla.values) {
        expect(find.text('Mezclar · ${x.nombre}'), findsOneWidget);
      }
      await t.tap(find.text('Mezclar · Club'));
      await t.pumpAndSettle();
      expect(abierta, isA<MezcladorPagina>());
      final m = abierta! as MezcladorPagina;
      expect([for (final p in m.inicial) p['clave']], ['yt:vid1', 'yt:vid3']);
      expect(m.perfilAuto, PerfilMezcla.club);
      expect(_s.seleccion.activa, isFalse);
    });

    testWidgets('con una sola canción no se puede mezclar pero sí llevarla a la mesa', (t) async {
      Widget? abierta;
      await _montar(t, (s) {
        s.abrirEnPestana = (w) => abierta = w;
        return _pantalla(s, [_p(1), _p(2)]);
      });
      await t.longPress(find.text('Canción 1'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Remix DJ'));
      await t.pumpAndSettle();
      // los estilos están apagados: tocar uno no hace nada
      await t.tap(find.text('Mezclar · Suave'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(abierta, isNull);
      await t.tap(find.text('Llevar a la mesa sin mezclar'));
      await t.pumpAndSettle();
      final m = abierta! as MezcladorPagina;
      expect(m.inicial.length, 1);
      expect(m.perfilAuto, isNull);
    });
  });

  group('acciones de Servicios', () {
    testWidgets('quitar de una lista varias a la vez y un solo «Deshacer» devuelve el orden', (t) async {
      await _montar(t, (s) => const SizedBox());
      _c.deLista[7] = [for (var i = 1; i <= 5; i++) _p(i)];
      final ok = await _s.quitarSeleccionDeLista(7, [_p(2), _p(4), _p(99)]);
      expect(ok, isTrue);
      expect(_c.quitadasDeLista, ['yt:vid2', 'yt:vid4']);
      expect([for (final p in _c.deLista[7]!) p['clave']], ['yt:vid1', 'yt:vid3', 'yt:vid5']);
      await t.pumpAndSettle();
      // el aviso con «Deshacer»
      await t.tap(find.text('Deshacer'));
      await t.pump(const Duration(milliseconds: 200));
      expect([for (final p in _c.deLista[7]!) p['clave']], [for (var i = 1; i <= 5; i++) 'yt:vid$i']);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('me gusta en bloque: solo las nuevas, y quitarlas en bloque con «Deshacer»', (t) async {
      await _montar(t, (s) => const SizedBox());
      _c.gustan.add('yt:vid1');
      expect(await _s.guardarSeleccionMeGusta([_p(1), _p(2), _p(3)]), isTrue);
      expect(_c.gustan, {'yt:vid1', 'yt:vid2', 'yt:vid3'});
      expect(await _s.guardarSeleccionMeGusta([_p(1), _p(2)]), isFalse); // ya estaban
      await t.pumpAndSettle();
      expect(await _s.quitarSeleccionDeMeGusta([_p(2), _p(3)]), isTrue);
      expect(_c.gustan, {'yt:vid1'});
      await t.pumpAndSettle();
      await t.tap(find.text('Deshacer'));
      await t.pump(const Duration(milliseconds: 200));
      expect(_c.gustan, {'yt:vid1', 'yt:vid2', 'yt:vid3'});
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('mezclarSeleccion pide al menos dos canciones para mezclar', (t) async {
      Widget? abierta;
      await _montar(t, (s) {
        s.abrirEnPestana = (w) => abierta = w;
        return const SizedBox();
      });
      expect(_s.mezclarSeleccion([_p(1)], perfil: PerfilMezcla.suave), isFalse);
      expect(abierta, isNull);
      expect(_s.mezclarSeleccion([_p(1), _p(2)], perfil: PerfilMezcla.rapida), isTrue);
      expect((abierta! as MezcladorPagina).perfilAuto, PerfilMezcla.rapida);
      await t.pump(const Duration(seconds: 6));
    });
  });
}
