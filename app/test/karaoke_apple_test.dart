// El modo karaoke a pantalla completa (al estilo de Apple Music): filas y pausas, verso activo con la
// posición interpolada, tocar un verso para saltar, los «•••», los controles que se esconden y que en
// pausa / con «quitar animaciones» no quede nada moviéndose.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/premium_letras.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/cast.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/karaoke_pagina.dart';
import 'package:caudal/ui/reproductor/a_continuacion.dart';
import 'package:caudal/ui/reproductor/karaoke_piezas.dart';
import 'package:caudal/ui/reproductor/linea_karaoke.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'apoyo/cast_falso.dart';

class _R extends ChangeNotifier implements Reproductor {
  @override
  late final ControlCast cast = castFalso();
  @override
  Json? actual;
  @override
  EstadoRepro estado = EstadoRepro.sonando;
  @override
  double velocidad = 1;
  @override
  bool bajarVoz = false;
  @override
  bool get puedeBajarVoz => false;
  @override
  final ValueNotifier<Duration> posicion = ValueNotifier(Duration.zero);
  @override
  final ValueNotifier<Duration> duracion = ValueNotifier(const Duration(minutes: 3));

  final saltos = <Duration>[];

  @override
  Future<void> buscar(Duration d) async {
    saltos.add(d);
    posicion.value = d;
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

class _Col extends ChangeNotifier implements Coleccion {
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

const _pista = <String, dynamic>{'tipo': 'pista', 'clave': 'yt:k1', 'titulo': 'Canción', 'artista': 'Artista', 'miniatura': ''};

const _letra = <String, dynamic>{
  'texto': '',
  'lineas': [
    [0, 'Primera línea de la canción'],
    [4000, 'Segunda línea más larga'],
    [9000, 'Tercera'],
    [14000, 'Cuarta línea'],
  ],
};

late _R _r;

Future<void> _montar(WidgetTester t, Widget hijo, {bool sinAnimar = false, Size tam = const Size(360, 740)}) async {
  SharedPreferences.setMockInitialValues({});
  esPremiumLetras = () => true;
  final ajustes = await Ajustes.cargar('prueba');
  _r = _R()..actual = Map.of(_pista);
  final s = Servicios(
    cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
    ajustes: ajustes,
    coleccion: _Col(),
    reproductor: _r,
    streams: _Str(),
    descargas: _Desc(),
    cerrarSesion: () async {},
  );
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: s,
    child: MaterialApp(
      theme: temaCaudal(),
      scaffoldMessengerKey: s.mensajero,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: sinAnimar),
        child: child!,
      ),
      home: hijo,
    ),
  ));
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _desmontar(WidgetTester t) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump(const Duration(milliseconds: 50));
}

String? _activa(WidgetTester t) {
  final f = find.byType(LineaKaraoke);
  return f.evaluate().isEmpty ? null : t.widget<LineaKaraoke>(f).texto;
}

void main() {
  final antes = esPremiumLetras;
  tearDown(() => esPremiumLetras = antes);

  group('filas del karaoke', () {
    test('la intro larga y los versos vacíos largos llevan sus «•••»; los cortos no', () {
      final it = itemsKaraoke(const [(6000, 'Hola'), (9000, ''), (16000, 'Adiós'), (19000, '♪'), (20000, 'Fin')]);
      expect(it.first, const ItemKaraoke(0, 6000, null)); // intro
      expect(it.where((x) => x.pausa).map((x) => x.inicio), [0, 9000]); // el «♪» de 1 s no cuenta
      expect(it.where((x) => !x.pausa).map((x) => x.linea), [0, 2, 4]);
    });

    test('con el tiempo de cada palabra se detecta el hueco entre dos versos', () {
      final it = itemsKaraoke(const [(1000, 'uno dos'), (12000, 'tres')], palabras: const [
        [(0, 400), (500, 1000)],
        null,
      ]);
      // el verso acaba a los 2000 ms y el siguiente empieza a los 12000: pausa en medio
      expect(it, const [ItemKaraoke(1000, 2000, 0), ItemKaraoke(2300, 12000, null), ItemKaraoke(12000, 14000, 1)]);
    });

    test('sin tiempos por palabra, un hueco normal no se toma por silencio', () {
      final it = itemsKaraoke(const [(1000, 'una nota sostenida muy larga'), (8000, 'sigue')]);
      expect(it.any((x) => x.pausa), isFalse);
    });

    test('indiceKaraoke encuentra la fila hacia adelante y hacia atrás', () {
      final it = itemsKaraoke(const [(0, 'a'), (4000, 'b'), (9000, 'c')]);
      expect(indiceKaraoke(it, -10), -1);
      expect(indiceKaraoke(it, 4100), 1);
      expect(indiceKaraoke(it, 9500, desde: 0), 2);
      expect(indiceKaraoke(it, 100, desde: 2), 0);
    });
  });

  group('pantalla', () {
    testWidgets('la línea activa cambia con la posición, también entre aviso y aviso (interpolada)', (t) async {
      await _montar(t, const KaraokePagina(pista: _pista, letra: _letra));
      _r.posicion.value = const Duration(milliseconds: 500);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(_activa(t), 'Primera línea de la canción');
      // el reproductor dice 3000 ms y se calla: el reloj sigue y a los ~750 ms ya suena la segunda
      _r.posicion.value = const Duration(milliseconds: 3000);
      await t.pump(const Duration(milliseconds: 16));
      expect(_activa(t), 'Primera línea de la canción');
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(_activa(t), 'Segunda línea más larga');
      // un salto hacia atrás (buscar) vuelve a la primera
      _r.posicion.value = const Duration(milliseconds: 200);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(_activa(t), 'Primera línea de la canción');
      expect(t.takeException(), isNull);
      await _desmontar(t);
    });

    testWidgets('tocar una línea pide saltar justo a su tiempo', (t) async {
      await _montar(t, const KaraokePagina(pista: _pista, letra: _letra));
      await t.pump(const Duration(milliseconds: 800));
      await t.tap(find.text('Tercera'));
      await t.pump(const Duration(milliseconds: 200));
      expect(_r.saltos, [const Duration(milliseconds: 9000)]);
      await t.pump(const Duration(milliseconds: 200));
      expect(_activa(t), 'Tercera');
      await _desmontar(t);
    });

    testWidgets('una intro larga muestra «•••» que se llenan mientras dura', (t) async {
      await _montar(t, const KaraokePagina(pista: _pista, letra: {
        'texto': '',
        'lineas': [
          [8000, 'Por fin canto'],
          [12000, 'Y sigo'],
        ],
      }));
      _r.posicion.value = const Duration(milliseconds: 2000);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      final puntos = t.widget<PuntosPausa>(find.byType(PuntosPausa));
      expect(puntos.activa, isTrue);
      expect(_activa(t), isNull);
      _r.posicion.value = const Duration(milliseconds: 8000);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.widget<PuntosPausa>(find.byType(PuntosPausa)).activa, isFalse);
      expect(_activa(t), 'Por fin canto');
      expect(t.takeException(), isNull);
      await _desmontar(t);
    });

    testWidgets('los controles se esconden solos mientras suena y vuelven al tocar', (t) async {
      await _montar(t, const KaraokePagina(pista: _pista, letra: _letra));
      double opacidad() => t
          .widget<AnimatedOpacity>(find.ancestor(of: find.byTooltip('Anterior'), matching: find.byType(AnimatedOpacity)).first)
          .opacity;
      expect(opacidad(), 1);
      await t.pump(KaraokePagina.esconderTras + const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 400));
      expect(opacidad(), 0);
      await t.tapAt(const Offset(180, 120));
      await t.pump(const Duration(milliseconds: 400));
      expect(opacidad(), 1);
      // en pausa no se esconden
      await t.tap(find.byTooltip('Pausa'));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(KaraokePagina.esconderTras * 2);
      expect(opacidad(), 1);
      await _desmontar(t);
    });

    testWidgets('en pausa y con «quitar animaciones» no queda nada pidiendo cuadros', (t) async {
      await _montar(t, const KaraokePagina(pista: _pista, letra: _letra), sinAnimar: true);
      _r.estado = EstadoRepro.pausa;
      _r.notifyListeners();
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(seconds: 2));
      expect(t.binding.hasScheduledFrame, isFalse);
      expect(t.takeException(), isNull);
      await _desmontar(t);
    });

    testWidgets('en pausa (con animaciones) tampoco: el fondo y el reloj se paran', (t) async {
      await _montar(t, const KaraokePagina(pista: _pista, letra: _letra));
      _r.estado = EstadoRepro.pausa;
      _r.notifyListeners();
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(seconds: 2));
      expect(t.binding.hasScheduledFrame, isFalse);
      await _desmontar(t);
    });

    for (final tam in const [Size(320, 568), Size(412, 915), Size(800, 1280)]) {
      testWidgets('sin desbordes a ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
        await _montar(t, const KaraokePagina(pista: _pista, letra: _letra), tam: tam);
        _r.posicion.value = const Duration(milliseconds: 14500);
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(_activa(t), 'Cuarta línea');
        expect(t.takeException(), isNull);
        await _desmontar(t);
      });
    }
  });

  testWidgets('junto a la pestaña «Letra» hay un botón que abre el karaoke', (t) async {
    var abierto = 0;
    await t.pumpWidget(MaterialApp(
      theme: temaCaudal(),
      home: Scaffold(body: PestanasReproductor(letra: true, alCambiar: (_) {}, alKaraoke: () => abierto++)),
    ));
    await t.tap(find.byTooltip('Modo karaoke'));
    expect(abierto, 1);
    // con «A continuación» a la vista no aparece
    await t.pumpWidget(MaterialApp(
      theme: temaCaudal(),
      home: Scaffold(body: PestanasReproductor(letra: false, alCambiar: (_) {}, alKaraoke: () => abierto++)),
    ));
    expect(find.byTooltip('Modo karaoke'), findsNothing);
  });
}
