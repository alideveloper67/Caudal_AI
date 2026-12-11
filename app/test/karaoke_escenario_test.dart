// El karaoke completo del teléfono (como el del escritorio): las cuentas del puntaje con las MISMAS reglas que
// escritorio/descargador/karaoke_audio.py (los números esperados salen de correr el de Python con la misma
// secuencia), el reparto de palabras, la cadena de voz y tono para la libmpv de Android, el escenario sin
// desbordes en vertical y en horizontal, el micrófono (de mentira) con su resultado y la vista previa.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/karaoke_audio.dart';
import 'package:caudal/nucleo/karaoke_microfono.dart';
import 'package:caudal/nucleo/premium_letras.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/cast.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/karaoke_pagina.dart';
import 'package:caudal/ui/reproductor/karaoke_escenario.dart';
import 'package:caudal/ui/reproductor/karaoke_mandos.dart';
import 'package:caudal/ui/reproductor/karaoke_piezas.dart';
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
  bool puedeSonidoKaraoke = true;
  @override
  bool vozKaraokeFallo = false;
  final pedidos = <(String, double?, bool)>[];
  @override
  Future<void> fijarKaraoke({String af = '', double? tasa, bool sinCorreccionTono = false}) async {
    pedidos.add((af, tasa, sinCorreccionTono));
    if (tasa != null) velocidad = tasa;
  }

  @override
  final ValueNotifier<Duration> posicion = ValueNotifier(Duration.zero);
  @override
  final ValueNotifier<Duration> duracion = ValueNotifier(const Duration(minutes: 3));

  @override
  Future<void> buscar(Duration d) async => posicion.value = d;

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

/// Un micrófono de mentira: da el volumen que se le diga.
class _MicFalso implements FuenteMicrofono {
  _MicFalso(this.permiso);
  final PermisoMicro permiso;
  StreamController<Uint8List>? c;
  var cerrado = 0;

  @override
  Future<PermisoMicro> pedirPermiso() async => permiso;

  @override
  Future<Stream<Uint8List>> abrir() async => (c = StreamController<Uint8List>()).stream;

  @override
  Future<void> cerrar() async {
    cerrado++;
    await c?.close();
    c = null;
  }

  /// Un trozo con un tono de amplitud [a] (0..1).
  void sonar(double a) {
    final d = ByteData(1600);
    for (var i = 0; i < 800; i++) {
      d.setInt16(i * 2, (a * 32767 * math.sin(2 * math.pi * 440 * i / 16000)).round(), Endian.little);
    }
    c?.add(d.buffer.asUint8List());
  }
}

const _pista = <String, dynamic>{'tipo': 'pista', 'clave': 'yt:k1', 'titulo': 'Canción', 'artista': 'Artista', 'miniatura': ''};

/// Versos de 3 s seguidos y una pausa larga en medio (para la cuenta atrás).
final _letra = <String, dynamic>{
  'texto': '',
  'lineas': [
    [1000, 'Primera línea de la canción que es larga'],
    [4000, 'Segunda línea'],
    [7000, 'Tercera'],
    [10000, ''],
    [20000, 'Cuarta después del solo'],
    [23000, 'Quinta línea'],
    [26000, 'Sexta línea y última'],
  ],
};

late _R _r;
late Ajustes _ajustes;

Future<void> _montar(WidgetTester t, Widget hijo,
    {bool sinAnimar = false, Size tam = const Size(360, 640), bool donador = true, bool escenario = true}) async {
  SharedPreferences.setMockInitialValues({});
  esPremiumLetras = () => donador;
  _ajustes = await Ajustes.cargar('prueba');
  if (escenario) await _ajustes.poner('karaoke_vista', 'escenario');
  _r = _R()..actual = Map.of(_pista);
  final s = Servicios(
    cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
    ajustes: _ajustes,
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

/// Deja pasar las animaciones de hojas y diálogos (con la canción sonando nunca se «asienta» del todo).
Future<void> _asentar(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// Avanza la canción de [desde] a [hasta] ms a pasos de 100 ms (como el reproductor, que avisa a menudo).
Future<void> _avanzar(WidgetTester t, int desde, int hasta, {void Function(int ms)? cada}) async {
  for (var ms = desde; ms <= hasta; ms += 100) {
    _r.posicion.value = Duration(milliseconds: ms);
    cada?.call(ms);
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final antesPremium = esPremiumLetras;
  final antesFuente = MicrofonoKaraoke.crearFuente;
  final antesDisponible = MicrofonoKaraoke.disponible;
  tearDown(() {
    esPremiumLetras = antesPremium;
    MicrofonoKaraoke.crearFuente = antesFuente;
    MicrofonoKaraoke.disponible = antesDisponible;
  });

  group('las cuentas (iguales que en el escritorio)', () {
    test('las notas de un verso', () {
      expect([for (final x in [0.72, 0.71, 0.5, 0.25, 0.24]) notaDe(x)],
          [('¡Perfecto!', 100), ('¡Muy bien!', 70), ('¡Muy bien!', 70), ('Bien', 40), ('', 0)]);
    });

    test('el puntaje: fondo aprendido, rachas, versos cortos que no cuentan, porcentaje y estrellas', () {
      final p = PuntajeKaraoke();
      final avisos = <(String, int)>[];
      for (var i = 0; i < 10; i++) {
        p.oir(0.02, null, false, 0.1);
      }
      expect(p.fondo, closeTo(0.017244, 1e-6));
      expect(p.umbral(), closeTo(0.032763, 1e-6));
      const plan = [(0, 2.0, 2.0), (1, 2.0, 2.0), (2, 2.0, 1.02), (3, 2.0, 0.0), (4, 0.3, 0.3), (5, 2.0, 1.0)];
      for (final (k, total, canto) in plan) {
        final n = (total / 0.1).round(), c = (canto / 0.1).round();
        for (var i = 0; i < n; i++) {
          final r = p.oir(i < c ? 0.3 : 0.0, k, true, 0.1);
          if (r != null) avisos.add(r);
        }
      }
      final r = p.oir(0, null, false, 0.1);
      if (r != null) avisos.add(r);
      // lo mismo que da el de Python con esta secuencia
      expect(avisos, [('¡Perfecto!', 100), ('¡Perfecto!', 100), ('¡Muy bien!', 70), ('', 0), ('¡Muy bien!', 70)]);
      expect(p.puntos, 370);
      expect(p.combo, 1);
      expect(p.mejorCombo, 3);
      expect(p.versos, 5);
      expect(p.porcentaje(), 64);
      expect(p.estrellas(), 3);
      expect(nivelKaraoke(p.estrellas()), 'Vas muy bien');
    });

    test('el volumen de un trozo del micrófono', () {
      final d = ByteData(1600);
      for (var i = 0; i < 800; i++) {
        d.setInt16(i * 2, (16000 * math.sin(2 * math.pi * 440 * i / 16000)).truncate() + 300, Endian.little);
      }
      expect(nivelPcm16(d.buffer.asUint8List()), closeTo(0.3452535184862476, 1e-9));
      expect(nivelPcm16(Uint8List(0)), 0);
    });

    test('el reparto de palabras por letras', () {
      expect(repartirPalabras('Hola mundo, ¿qué tal? 123 ¡ay!', 1000, 2000), const [
        ('Hola', 1000), ('mundo,', 1444), ('¿qué', 2000), ('tal?', 2333), ('123', 2666), ('¡ay!', 2777),
      ]);
      expect(repartirPalabras('uno dos', 500), const [('uno', 500), ('dos', 1400)]);
      expect(repartirPalabras('   ', 0), isEmpty);
      // con los tiempos reales de cada palabra se usan esos
      expect(tiemposDePalabras('a b', 0, 1000, reales: const [(100, 300), (500, 900)]), const [(100, 500), (500, 1000)]);
    });

    test('la voz y el tono para la libmpv del teléfono', () {
      expect(filtroVozTelefono('original'), '');
      final sin = filtroVozTelefono('sin');
      // solo lo que trae la libmpv de Android: format, aresample y equalizer
      expect(sin, startsWith('format=channels=stereo,format=out-channels=fc-bc,lavfi=[aresample=ochl=stereo:matrix_encoding=dolby,'));
      expect(RegExp('equalizer=').allMatches(sin).length, 7);
      expect(sin, contains('g=-30:c=FR'));
      expect(filtroVozTelefono('baja'), contains('g=-12:c=FR'));
      expect(sin, isNot(contains('stereotools')));
      expect(sonidoKaraokeTelefono('original', 0), (1.0, '', false));
      final (tasa, af, sinCorr) = sonidoKaraokeTelefono('original', 12);
      expect(tasaMas(tasa), 2.0); // clamped a +6: 2^(6/12)
      expect(af, '@karaoketono:scaletempo=scale=${(1 / math.sqrt2).toStringAsFixed(6)}:speed=pitch');
      expect(sinCorr, isTrue);
      final (t2, af2, _) = sonidoKaraokeTelefono('sin', -2, tempo: 0.9);
      expect(t2, closeTo(math.pow(2, -2 / 12), 1e-9));
      expect(af2, startsWith('$sin,@karaoketono:scaletempo=scale='));
      expect(tonoKaraokeValido('+3'), 3);
      expect(tonoKaraokeValido(-40), -6);
      expect(vozValida('raro'), 'original');
    });

    test('la espera entre versos: 3-2-1 solo tras un silencio largo', () {
      final items = itemsKaraoke(const [(1000, 'uno'), (4000, 'dos'), (7000, ''), (20000, 'tres')]);
      final pausa = items.indexWhere((x) => x.pausa);
      expect(esperaKaraoke(items, pausa, 15000)!.cuenta, isFalse);
      final e = esperaKaraoke(items, pausa, 18500)!;
      expect(e.cuenta, isTrue);
      expect(e.falta, 1500);
      expect(esperaKaraoke(items, 0, 1500), isNull); // se canta
      // antes del primero (1 s): sin cuenta, «Entras en…»
      final antes = esperaKaraoke(items, -1, 200)!;
      expect(antes.primero, isTrue);
      expect(antes.cuenta, isFalse);
    });

    test('las luces siguen el pulso si se conoce el ritmo', () {
      final (e0, g0) = luzDeMusica(null, 1000, 0);
      expect(e0, inInclusiveRange(0, 1));
      expect(g0, 0);
    });
  });

  group('el escenario', () {
    for (final tam in const [Size(360, 640), Size(640, 360), Size(320, 568), Size(800, 1280)]) {
      testWidgets('sin desbordes a ${tam.width.toInt()}x${tam.height.toInt()}, con cuenta atrás y todo', (t) async {
        await _montar(t, KaraokePagina(pista: _pista, letra: _letra), tam: tam);
        expect(find.byType(EscenarioKaraoke), findsOneWidget);
        await _avanzar(t, 0, 3000);
        await _avanzar(t, 17000, 21000); // la pausa larga con su 3-2-1 y la entrada
        await _avanzar(t, 26000, 28000);
        expect(t.takeException(), isNull);
        final e = t.state<EstadoEscenario>(find.byType(EscenarioKaraoke));
        expect(e.versosPintados, lessThanOrEqualTo(6));
        await _desmontar(t);
      });
    }

    testWidgets('«Escenario» y «Letra entera» se alternan y se recuerdan', (t) async {
      await _montar(t, KaraokePagina(pista: _pista, letra: _letra), escenario: false);
      expect(find.byType(EscenarioKaraoke), findsNothing);
      await t.tap(find.byTooltip('Ver el escenario'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(EscenarioKaraoke), findsOneWidget);
      expect(_ajustes.texto('karaoke_vista'), 'escenario');
      await t.tap(find.byTooltip('Ver la letra entera'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(EscenarioKaraoke), findsNothing);
      await _desmontar(t);
    });

    for (final sinAnimar in const [false, true]) {
      testWidgets('en pausa no se pide ningún cuadro (quitar animaciones: $sinAnimar)', (t) async {
        await _montar(t, KaraokePagina(pista: _pista, letra: _letra), sinAnimar: sinAnimar);
        await _avanzar(t, 1000, 2000);
        _r.estado = EstadoRepro.pausa;
        _r.notifyListeners();
        await t.pump(const Duration(seconds: 2));
        await t.pump(const Duration(seconds: 2));
        expect(t.binding.hasScheduledFrame, isFalse);
        expect(t.takeException(), isNull);
        await _desmontar(t);
      });
    }
  });

  group('voz y tono', () {
    testWidgets('elegir «Sin voz» y subir el tono pide la cadena y la velocidad del tono; al salir todo vuelve', (t) async {
      await _montar(t, KaraokePagina(pista: _pista, letra: _letra));
      await t.tap(find.byTooltip('Bajar o quitar la voz y cambiar el tono'));
      await _asentar(t);
      await t.tap(find.text('Sin voz').last);
      await t.pump();
      await t.tap(find.byTooltip('Subir el tono'));
      await t.pump();
      await t.tap(find.byTooltip('Subir el tono'));
      await t.pump(const Duration(milliseconds: 400));
      final (af, tasa, sinCorr) = _r.pedidos.last;
      expect(af, contains('matrix_encoding=dolby'));
      expect(af, contains('@karaoketono:scaletempo'));
      expect(tasa, closeTo(math.pow(2, 2 / 12), 1e-9));
      expect(sinCorr, isTrue);
      expect(_ajustes.texto('karaoke_voz'), 'sin');
      Navigator.of(t.element(find.byType(HojaVozYTono))).pop();
      await _asentar(t);
      expect(find.text('Sin voz · Tono +2'), findsOneWidget);
      await _desmontar(t);
      expect(_r.pedidos.last, ('', 1.0, false)); // como estaba
    });

    testWidgets('donde el motor no puede, se explica en vez de ofrecerlo', (t) async {
      await _montar(t, KaraokePagina(pista: _pista, letra: _letra));
      _r.puedeSonidoKaraoke = false;
      await t.tap(find.byTooltip('Bajar o quitar la voz y cambiar el tono'));
      await _asentar(t);
      expect(find.byType(SegmentedButton<String>), findsNothing);
      expect(find.textContaining('no permite cambiar la voz'), findsOneWidget);
      await _desmontar(t);
    });
  });

  group('micrófono y puntaje', () {
    testWidgets('con permiso: escucha, da puntos y al terminar sale el resultado para compartir', (t) async {
      final mic = _MicFalso(PermisoMicro.concedido);
      MicrofonoKaraoke.crearFuente = () => mic;
      MicrofonoKaraoke.disponible = () => true;
      await _montar(t, KaraokePagina(pista: _pista, letra: _letra));
      await t.tap(find.byTooltip('Cantar con puntaje usando el micrófono'));
      await _asentar(t);
      // antes del permiso, qué hace (sin jerga)
      expect(find.textContaining('No graba tu voz'), findsOneWidget);
      await t.tap(find.text('Seguir'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(MedidorMicrofono), findsOneWidget);
      // canta en todos los versos (fuerte cuando toca, callado en el solo)
      await _avanzar(t, 0, 10000, cada: (ms) => mic.sonar(ms >= 1000 ? 0.4 : 0.01));
      await _avanzar(t, 19000, 29000, cada: (ms) => mic.sonar(ms >= 20000 ? 0.4 : 0.01));
      expect(t.takeException(), isNull);
      // fin de la canción
      _r.posicion.value = const Duration(milliseconds: 179500);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(TarjetaResultadoKaraoke), findsOneWidget);
      expect(find.text('Compartir'), findsOneWidget);
      expect(find.textContaining('puntos'), findsWidgets);
      await t.tap(find.text('Seguir cantando'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(TarjetaResultadoKaraoke), findsNothing);
      await _desmontar(t);
      expect(mic.cerrado, greaterThan(0)); // al salir se suelta el micrófono
    });

    testWidgets('sin permiso no se enciende y lo explica', (t) async {
      final mic = _MicFalso(PermisoMicro.bloqueado);
      MicrofonoKaraoke.crearFuente = () => mic;
      MicrofonoKaraoke.disponible = () => true;
      await _montar(t, KaraokePagina(pista: _pista, letra: _letra));
      await _ajustes.poner('karaoke_micro_explicado', true);
      await t.tap(find.byTooltip('Cantar con puntaje usando el micrófono'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(MedidorMicrofono), findsNothing);
      expect(find.textContaining('bloqueado'), findsOneWidget);
      expect(find.text('Abrir ajustes'), findsOneWidget);
      await _desmontar(t);
    });

    testWidgets('donde no hay micrófono para el karaoke, no aparece el botón', (t) async {
      MicrofonoKaraoke.disponible = () => false;
      await _montar(t, KaraokePagina(pista: _pista, letra: _letra));
      expect(find.byTooltip('Cantar con puntaje usando el micrófono'), findsNothing);
      await _desmontar(t);
    });
  });

  group('vista previa (sin beneficios de donador)', () {
    testWidgets('se ve un rato, los mandos llevan candado y luego se cierra con el aviso', (t) async {
      MicrofonoKaraoke.disponible = () => true;
      await _montar(t, KaraokePagina(pista: _pista, letra: _letra), donador: false);
      expect(find.text('Vista previa · para donadores'), findsOneWidget);
      expect(find.byIcon(Icons.lock_rounded), findsNWidgets(2));
      await t.tap(find.byTooltip('Bajar o quitar la voz y cambiar el tono'));
      await _asentar(t);
      expect(find.text('El karaoke es para donadores'), findsOneWidget);
      expect(find.byType(HojaVozYTono), findsNothing);
      Navigator.of(t.element(find.text('El karaoke es para donadores'))).pop();
      await _asentar(t);
      _r.estado = EstadoRepro.pausa;
      _r.notifyListeners();
      await t.pump(KaraokePagina.vistaPrevia);
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Hasta aquí la vista previa'), findsOneWidget);
      await _desmontar(t);
    });
  });
}

double tasaMas(double t) => (t * t * 1e6).round() / 1e6;
