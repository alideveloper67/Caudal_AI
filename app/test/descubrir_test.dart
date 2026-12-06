// El modo «Descubrir»: el mazo (con fuentes inventadas, sin red) y la pantalla a pantalla completa con gestos y
// teclado: → me gusta, ← saltar, ↑ guardar; al salir vuelve lo que sonaba y se añade lo mandado a la cola.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/dedicatorias.dart' show ControlFragmento;
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/descubrir.dart';
import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/descubrir_pagina.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json _p(int n, {int dur = 210}) =>
    {'video_id': 'v$n', 'titulo': 'Canción $n', 'artista': 'Artista $n', 'duracion': dur, 'miniatura': ''};

class _Fuentes {
  _Fuentes(this.hoy, {this.par = const {}, this.oidas = const {}, List<String> vistas = const [], this.gustan = const []})
      : vistas = List.of(vistas);
  final Object hoy; // List<Json> o una excepción
  final Map<String, List<Json>> par;
  final Set<String> oidas;
  List<String> vistas;
  final List<Json> gustan;
  final saltos = <String>[];
  final pedidas = <String>[];

  FuentesDescubrir get f => FuentesDescubrir(
        deHoy: () async => hoy is List<Json> ? List.of(hoy as List<Json>) : throw hoy,
        parecidas: (s) async {
          pedidas.add('${s['video_id']}');
          return List.of(par['${s['video_id']}'] ?? const []);
        },
        oidas: () async => oidas,
        meGusta: () async => gustan,
        leerVistas: () async => List.of(vistas),
        guardarVistas: (l) async => vistas = List.of(l),
        anotarSalto: (p) async => saltos.add('${p['video_id']}'),
      );
}

List<String> _ids(MazoDescubrir m) => [for (final p in m.mazo) '${p['video_id']}'];

// ------------------------------------------------------------ dobles para la pantalla

class _R extends ChangeNotifier implements Reproductor {
  final cola = <Json>[];
  @override
  void agregarACola(List<Json> pistas) => cola.addAll(pistas);
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Col extends ChangeNotifier implements Coleccion {
  final gustan = <String>{};
  @override
  bool meGusta(String? clave) => gustan.contains(clave);
  @override
  Future<bool> alternarMeGusta(Json pista) async => gustan.add('${pista['clave']}');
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

/// El reproductor de mentira detrás del sonido de las historias.
class _Motor {
  Json? actual = {'clave': 'yt:antes', 'video_id': 'antes'};
  bool sonando = true;
  final sonadas = <String>[];
  final buscadas = <int>[];
  Object? devuelta;
  bool? seguia;

  SonidoHistorias get sonido => SonidoHistorias(ControlHistoria(
        fragmento: ControlFragmento(
          actual: () => actual,
          sonando: () => sonando,
          duracion: () => const Duration(seconds: 210),
          reproducir: (p) async {
            actual = p;
            sonando = true;
            sonadas.add('${p['video_id']}');
          },
          buscar: (d) async => buscadas.add(d.inSeconds),
          pausar: () async => sonando = false,
        ),
        ocupado: () => sonando,
        reanudar: () async => sonando = true,
        tomarCola: () => 'foto',
        devolverCola: (foto, seguir) async {
          devuelta = foto;
          seguia = seguir;
        },
      ));
}

void main() {
  test('nuevas: sin oídas, vistas, repetidas ni sin video, y con su clave', () {
    final r = Descubrir.nuevas([_p(1), _p(2), _p(1), {'titulo': 'sin video'}, _p(3), _p(4)],
        vistas: {'v2'}, oidas: {'v3'}, fuera: {'v4'});
    expect(r.map((p) => p['video_id']), ['v1']);
    expect(r.first['clave'], 'yt:v1');
    expect(Descubrir.pistaLista({'video_id': 'x', 'clave': 'local:1'})['clave'], 'local:1');
  });

  test('el fragmento empieza hacia un tercio', () {
    expect(Descubrir.inicio(_p(1, dur: 210)), 70);
    expect(Descubrir.inicio(_p(1, dur: 18)), 0);
    expect(Descubrir.inicio({'video_id': 'x'}), 45);
  });

  test('el mazo salta, anota y recuerda lo visto', () async {
    final f = _Fuentes([_p(1), _p(2), _p(3), _p(4), _p(5)], oidas: {'v2'}, vistas: ['v5']);
    final m = MazoDescubrir(f.f);
    expect(await m.preparar(), isTrue);
    expect(_ids(m), ['v1', 'v3', 'v4']);
    await m.pasar('saltar');
    expect(m.actual!['video_id'], 'v3');
    expect(f.saltos, ['v1']);
    expect(f.vistas, ['v5', 'v1']);
    await m.pasar('me_gusta');
    expect(m.gustadas, 1);
    expect(f.saltos, ['v1']);
    final m2 = MazoDescubrir(_Fuentes([_p(1), _p(3), _p(4)], vistas: f.vistas).f);
    await m2.preparar();
    expect(_ids(m2), ['v4']);
  });

  test('cuando quedan pocas busca parecidas a lo que te gustó', () async {
    final f = _Fuentes([_p(1), _p(2)], par: {
      'v1': [_p(1), _p(10), _p(11)],
      'g': [_p(20)],
    }, gustan: [
      {'video_id': 'g', 'titulo': 'fav'}
    ]);
    final m = MazoDescubrir(f.f);
    await m.preparar();
    expect(f.pedidas.first, 'g');
    expect(_ids(m), contains('v20'));
    await m.pasar('me_gusta'); // le gustó la v1: se usa de semilla
    expect(f.pedidas, contains('v1'));
    expect(_ids(m), containsAll(['v10', 'v11']));
    expect(_ids(m).where((x) => x == 'v1'), isEmpty);
  });

  test('sin red ni semillas el mazo queda vacío', () async {
    final m = MazoDescubrir(_Fuentes(Exception('sin red')).f);
    expect(await m.preparar(), isFalse);
    expect(m.actual, isNull);
    await m.pasar('saltar');
  });

  group('pantalla', () {
    late _R r;
    late _Col col;
    late _Motor motor;

    Future<void> montar(WidgetTester t, FuentesDescubrir f, {double ancho = 412}) async {
      SharedPreferences.setMockInitialValues({});
      final ajustes = await Ajustes.cargar('prueba');
      r = _R();
      col = _Col();
      motor = _Motor();
      final s = Servicios(
        cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
        ajustes: ajustes,
        coleccion: col,
        reproductor: r,
        streams: _Str(),
        descargas: _Desc(),
        cerrarSesion: () async {},
      );
      t.view.physicalSize = Size(ancho, 820);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final sonido = motor.sonido;
      await t.pumpWidget(Caudal(
        s: s,
        child: MaterialApp(
          theme: temaCaudal(),
          scaffoldMessengerKey: s.mensajero,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => DescubrirPagina(fuentes: f, sonido: sonido))),
                  child: const Text('Abrir'),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('Abrir'));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> asentar(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    for (final ancho in [360.0, 412.0]) {
      testWidgets('teclado: me gusta, saltar, a la cola y salir devuelve lo de antes ($ancho dp)', (t) async {
        final fu = _Fuentes([for (var i = 1; i < 8; i++) _p(i)]);
        await montar(t, fu.f, ancho: ancho);
        expect(find.text('Canción 1'), findsOneWidget);
        expect(motor.sonadas, ['v1']);
        expect(motor.buscadas, [70]);
        expect(t.takeException(), isNull);

        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight); // me gusta
        await asentar(t);
        expect(col.gustan, {'yt:v1'});
        expect(find.text('Canción 2'), findsWidgets);
        expect(motor.sonadas.last, 'v2');

        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // saltar
        await asentar(t);
        expect(fu.saltos, ['v2']);

        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp); // guardar: se elige la cola
        await asentar(t); // que la hoja termine de subir
        await t.tap(find.text('Añadir a la cola'));
        await asentar(t);
        expect(r.cola, isEmpty); // se añade al salir
        expect(find.text('Canción 4'), findsWidgets);

        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await asentar(t);
        expect(find.text('Abrir'), findsOneWidget);
        expect(motor.devuelta, 'foto');
        expect(motor.seguia, isTrue);
        expect(r.cola.map((p) => p['video_id']), ['v3']);
      });
    }

    testWidgets('deslizar con el dedo: a la izquierda salta, poco vuelve, arriba y cancelar vuelve', (t) async {
      final fu = _Fuentes([for (var i = 1; i < 8; i++) _p(i)]);
      await montar(t, fu.f);
      await t.drag(find.text('Canción 1'), const Offset(-60, 0));
      await asentar(t);
      expect(fu.saltos, isEmpty);
      await t.drag(find.text('Canción 1'), const Offset(-300, 0));
      await asentar(t);
      expect(fu.saltos, ['v1']);
      await t.drag(find.text('Canción 2').first, const Offset(0, -320));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Añadir a una lista'), findsOneWidget);
      await t.tapAt(const Offset(10, 10)); // cierra la hoja sin elegir
      await asentar(t);
      expect(find.text('Canción 2'), findsWidgets);
      expect(t.takeException(), isNull);
    });

    testWidgets('sin canciones lo explica', (t) async {
      await montar(t, _Fuentes(Exception('sin red')).f);
      expect(find.text('No hay canciones nuevas ahora'), findsOneWidget);
      expect(find.text('Intentar otra vez'), findsOneWidget);
    });

    testWidgets('el fragmento vuelve a empezar a los 15 s', (t) async {
      await montar(t, _Fuentes([for (var i = 1; i < 8; i++) _p(i)]).f);
      expect(motor.buscadas, [70]);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15200)));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect(motor.buscadas.length, greaterThanOrEqualTo(2));
      expect(motor.buscadas.last, 70);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
