// Modo ensayo en el teléfono: las cuentas (nucleo/ensayo.dart), el control con un reproductor de mentira
// (nucleo/ensayo_control.dart) y la pantalla a 360 y 412 dp sin desbordes (ui/paginas/ensayo_pagina.dart).
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/ensayo.dart';
import 'package:caudal/nucleo/ensayo_control.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/ensayo_pagina.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _pista = <String, dynamic>{
  'tipo': 'pista', 'clave': 'yt:ens1', 'video_id': 'ens1', 'titulo': 'Canción para ensayar',
  'artista': 'Banda', 'miniatura': '', 'duracion': 200, 'archivo': '/musica/ens1.m4a',
};

class _ReproductorFalso extends ChangeNotifier implements Reproductor {
  @override
  Json? actual = _pista;
  @override
  double velocidad = 1.0;
  @override
  EstadoRepro estado = EstadoRepro.pausa;
  @override
  final ValueNotifier<Duration> posicion = ValueNotifier(const Duration(seconds: 30));
  @override
  final ValueNotifier<Duration> duracion = ValueNotifier(const Duration(seconds: 200));
  @override
  String afEnsayo = '';
  bool conFiltros = true;
  @override
  bool get ensayoConFiltros => conFiltros;

  bool? sinCorreccion;
  final ordenes = <(String, String, String)>[];
  final bucles = <(double?, double?)>[];
  final busquedas = <Duration>[];
  int reanudados = 0, pausados = 0;

  @override
  Future<void> fijarVelocidad(double v, {bool guardar = true}) async => velocidad = v;
  @override
  Future<void> fijarEnsayo({String af = '', bool sinCorreccionTono = false}) async {
    afEnsayo = af;
    sinCorreccion = sinCorreccionTono;
  }

  @override
  Future<void> ordenEnsayo(String orden, String valor, String filtro) async => ordenes.add((orden, valor, filtro));
  @override
  Future<void> fijarBucleAB(double? a, double? b) async => bucles.add((a, b));
  @override
  Future<void> buscar(Duration p) async {
    busquedas.add(p);
    posicion.value = p;
  }

  @override
  Future<void> reanudar() async {
    reanudados++;
    estado = EstadoRepro.sonando;
    notifyListeners();
  }

  @override
  Future<void> pausar() async {
    pausados++;
    estado = EstadoRepro.pausa;
    notifyListeners();
  }

  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ColeccionFalsa extends ChangeNotifier implements Coleccion {
  final estados = <String, Object?>{};
  @override
  Future<dynamic> estado(String clave) async => estados[clave];
  @override
  Future<void> guardarEstado(String clave, Object? valor) async => estados[clave] = valor;
  @override
  bool estaDescargada(Json p) => true;
  @override
  Json? copiaLocal(String? videoId, {bool conVideo = false}) => null;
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

AnalisisRitmo? _ritmo120(String _) => const AnalisisRitmo(bpm: 120, primerTiempo: 0.5);

void main() {
  group('cuentas', () {
    test('tempo: 50–150 %, de 1 en 1', () {
      expect(tempoValido(30), 50);
      expect(tempoValido(171), 150);
      expect(tempoValido(87.4), 87);
      expect(velocidadDe(75), 0.75);
      expect(tempoDe(1.25), 125);
      expect(tempoDe(null), 100);
    });

    test('tono: ±12 semitonos y su factor', () {
      expect(tonoValido(20), 12);
      expect(factorTono(12), closeTo(2.0, 1e-12));
      expect(factorTono(-12), closeTo(0.5, 1e-12));
      expect(factorTono(7), closeTo(1.4983, 1e-4));
      expect(textoTono(0), 'Tono original');
      expect(textoTono(-1), '-1 semitono');
      expect(textoTono(3), '+3 semitonos');
    });

    test('tono en el teléfono: velocidad = factor y scaletempo = tempo / factor', () {
      expect(tonoTelefono(80, 0), (0.8, ''));
      final (v, af) = tonoTelefono(80, 2);
      final p = factorTono(2);
      expect(v, closeTo(p, 1e-12));
      expect(af, '@ensayotono:scaletempo=scale=${(0.8 / p).toStringAsFixed(6)}:speed=pitch');
      // lo medido con libmpv: duración = la del tempo, tono = el pedido
      expect(v * (0.8 / p), closeTo(0.8, 1e-6));
    });

    test('mezcla: silencio, solo y quitar', () {
      final m = MezclaEnsayo();
      expect(m.esNormal, isTrue);
      m.alternarSolo('voz');
      expect(m.ganancias(), {'voz': 1.0, 'bateria': 0.0, 'bajo': 0.0, 'resto': 0.0});
      m.alternarSilencio('voz');
      expect(m.solo['voz'], isFalse);
      expect(m.ganancias()['voz'], 0.0);
      m.quitar('bateria');
      expect(m.ganancias(), {'voz': 1.0, 'bateria': 0.0, 'bajo': 1.0, 'resto': 1.0});
      m.ponerVolumen('bajo', 1.7);
      expect(m.volumen['bajo'], 1.0);
    });

    test('filtros: el bajo con equalizer (lo único del libmpv del teléfono)', () {
      final f = filtroBajoTelefono(0);
      expect(f, startsWith('@ensayo:lavfi=['));
      expect(f, contains('equalizer@b1=f=42:t=q:w=2.0:g=-24.00'));
      expect(f, isNot(contains('pan')));
      expect(f, isNot(contains('volume')));
      expect(filtroBajoTelefono(1), contains('g=0.00'));
      expect(ordenesBajoTelefono(0.5).first, ('g', '-12.00', 'equalizer@b1'));
    });

    test('filtros de la PC: mismas cadenas que ensayo_audio.py', () {
      final f = filtroAlMomento({'voz': 0}, 0);
      expect(f, contains('volume@voz=volume=0.0000'));
      expect(f, contains('volume@bajo=volume=1.0000'));
      expect(f, isNot(contains('rubberband')));
      expect(filtroAlMomento({}, 3), contains('rubberband@tono=pitch=1.189207'));
      expect(ordenesCambio(({}, 0), ({'voz': 0.5}, 0)), [('volume', '0.5000', 'volume@voz')]);
      expect(ordenesCambio(({}, 0), ({}, 2)), isNull); // poner rubberband: se rehace la cadena
      expect(ordenesCambio(({}, 2), ({}, 3)), [('pitch', factorTono(3).toStringAsFixed(6), 'rubberband@tono')]);
    });

    test('bucle A–B: orden, mínimo, empujar y vueltas', () {
      final b = BucleEnsayo(100);
      b.ponerA(50);
      b.ponerB(40); // al revés: se ordenan
      expect((b.a, b.b), (40.0, 50.0));
      expect(b.ponerTramo(10, 10.1), isFalse); // demasiado corto
      b.empujar('a', 20);
      expect(b.a, closeTo(50 - bucleMinS, 1e-9));
      b.ponerTramo(10, 12);
      b.vueltas = 2;
      expect(b.alAvanzar(11.0, 11.5), isNull);
      expect(b.alAvanzar(40.0, 10.0), isNull); // un salto desde lejos no es una vuelta
      expect(b.alAvanzar(11.95, 10.02), 'vuelta');
      expect(b.alAvanzar(11.95, 10.02), 'fin');
      expect(b.texto(), contains('0:10,0 – 0:12,0'));
    });

    test('pulso: tiempos, compás y cuenta previa', () {
      expect(siguienteTiempo(1.0, 120, 0.25), closeTo(1.25, 1e-9));
      expect(tiempoAnterior(1.0, 120, 0.25), closeTo(0.75, 1e-9));
      expect(tiemposEntre(0, 2, 120, 0.25), [0.25, 0.75, 1.25, 1.75]);
      expect(esPrimeroDelCompas(2.25, 120, 0.25), isTrue);
      expect(esPrimeroDelCompas(2.75, 120, 0.25), isFalse);
      expect(cuentaPrevia(120, 0.5), [0.0, 1.0, 2.0, 3.0]); // a medio tempo, los golpes también van a medias
    });

    test('picos de la forma de onda', () {
      expect(picos([0, 0.5, -1, 0.25], 2), [0.5, 1.0]);
      expect(picos(const [], 10), isEmpty);
    });

    test('el clic es un WAV válido', () {
      final w = wavClic(true);
      expect(String.fromCharCodes(w.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(w.sublist(8, 12)), 'WAVE');
      expect(w.length, 44 + 882 * 2);
    });
  });

  group('control', () {
    late _ReproductorFalso r;
    late ControlEnsayo c;
    final tics = <bool>[];

    setUp(() {
      r = _ReproductorFalso()..velocidad = 1.1;
      tics.clear();
      c = ControlEnsayo(r, ritmoDe: _ritmo120, tic: tics.add)..entrar();
    });

    test('tempo sin tono: solo la velocidad; al salir vuelve la de antes', () async {
      expect(c.tempo, 110);
      await c.ponerTempo(80);
      expect(r.velocidad, 0.8);
      expect(r.afEnsayo, '');
      await c.salir();
      expect(r.velocidad, 1.1);
    });

    test('tono: velocidad = factor, scaletempo con el tempo y sin la corrección de mpv', () async {
      await c.ponerTempo(80);
      await c.ponerTono(2);
      expect(r.velocidad, closeTo(factorTono(2), 1e-12));
      expect(r.sinCorreccion, isTrue);
      expect(r.afEnsayo, tonoTelefono(80, 2).$2);
      await c.ponerTempo(100); // con el tono puesto el tempo cambia el scaletempo
      expect(r.afEnsayo, contains('scale=${(1 / factorTono(2)).toStringAsFixed(6)}'));
      await c.ponerTono(0);
      expect(r.afEnsayo, '');
      expect(r.sinCorreccion, isFalse);
      expect(r.velocidad, 1.0);
      await c.salir();
      expect(r.velocidad, 1.1);
    });

    test('sin filtros (ExoPlayer): el tono no se toca y el tempo sí', () async {
      r.conFiltros = false;
      await c.ponerTono(3);
      expect(c.tono, 0);
      await c.ponerTempo(70);
      expect(r.velocidad, 0.7);
      expect(r.afEnsayo, '');
    });

    test('bajo: la primera vez se pone la cadena; después af-command (sin cortes)', () async {
      await c.alternarSinBajo();
      expect(r.afEnsayo, filtroBajoTelefono(0));
      expect(r.ordenes, isEmpty);
      await c.alternarSinBajo();
      expect(r.ordenes.length, bandasBajoTelefono.length);
      expect(r.ordenes.first, ('g', '0.00', 'equalizer@b1'));
      await c.ponerTono(1); // bajo y tono juntos
      expect(r.afEnsayo, startsWith(filtroBajoTelefono(1)));
      expect(r.afEnsayo, contains('scaletempo'));
    });

    test('bucle: A y B en la posición, mpv recibe el tramo y las vueltas lo apagan', () async {
      r.posicion.value = const Duration(seconds: 20);
      await c.ponerA();
      r.posicion.value = const Duration(seconds: 24);
      await c.ponerB();
      expect(r.bucles.last, (20.0, 24.0));
      await c.ponerVueltas(1);
      r.posicion.value = const Duration(milliseconds: 23900);
      r.posicion.value = const Duration(milliseconds: 20050); // mpv volvió a A
      expect(c.repetir, isFalse);
      expect(r.bucles.last, (null, null));
      await c.alternarRepetir();
      expect(r.bucles.last, (20.0, 24.0));
      await c.limpiarBucle();
      expect(r.bucles.last, (null, null));
      await c.salir();
    });

    test('otra canción: el tramo se olvida', () async {
      await c.ponerTramo(10, 20);
      r.actual = {..._pista, 'clave': 'yt:otra'};
      r.notifyListeners();
      expect(c.bucle.listo, isFalse);
      expect(r.bucles.last, (null, null));
    });

    testWidgets('cuenta previa: 4 golpes al BPM (a la velocidad del ensayo) y luego suena', (t) async {
      c.alternarCuentaPrevia();
      await c.ponerTempo(50);
      await c.ponerTramo(40, 48);
      await c.reproducirPausar();
      expect(r.busquedas.last, const Duration(seconds: 40)); // empieza en A
      await t.pump(const Duration(milliseconds: 10));
      expect(c.cuenta, 4);
      await t.pump(const Duration(milliseconds: 3000)); // 120 BPM al 50 %: un golpe por segundo
      expect(tics, [true, false, false, false]);
      expect(r.reanudados, 0);
      await t.pump(const Duration(milliseconds: 1100));
      expect(r.reanudados, 1);
      expect(c.cuenta, isNull);
      await c.salir();
    });

    testWidgets('metrónomo: suena en cada tiempo, más agudo en el 1', (t) async {
      var ahora = 0.0;
      final m = ControlEnsayo(r, ritmoDe: _ritmo120, tic: tics.add, reloj: () => ahora)..entrar();
      r.estado = EstadoRepro.sonando;
      r.posicion.value = const Duration(milliseconds: 400); // primer tiempo en 0,5 (120 BPM)
      m.alternarMetronomo();
      for (var k = 0; k < 112; k++) {
        ahora += 0.01;
        await t.pump(const Duration(milliseconds: 10));
      } // pasa 0,5 · 1,0 · 1,5 (el 0,5 es el 1 del compás)
      expect(tics, [true, false, false]);
      m.alternarMetronomo();
      for (var k = 0; k < 100; k++) {
        ahora += 0.01;
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(tics.length, 3);
      await m.salir();
      await c.salir();
    });
  });

  group('pantalla', () {
    late _ReproductorFalso r;

    Future<void> montar(WidgetTester t, double ancho) async {
      SharedPreferences.setMockInitialValues({});
      r = _ReproductorFalso();
      final col = _ColeccionFalsa()
        ..estados['ritmo_cache'] = {'yt:ens1': const AnalisisRitmo(bpm: 120, primerTiempo: 0.5).aJson()};
      final s = Servicios(
        cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
        ajustes: await Ajustes.cargar('prueba'),
        coleccion: col,
        reproductor: r,
        streams: _StreamsFalsos(),
        descargas: _DescargasFalsas(),
        cerrarSesion: () async {},
      );
      t.view.physicalSize = Size(ancho, 800) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(Caudal(
        s: s,
        child: MaterialApp(
          theme: temaCaudal().copyWith(splashFactory: NoSplash.splashFactory),
          home: EnsayoPagina(
            cargarOnda: (_) async => [for (var i = 0; i < 400; i++) (i % 17) / 17],
            tic: (_) {},
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 300));
    }

    for (final ancho in [360.0, 412.0]) {
      testWidgets('a $ancho dp: todo cabe y se puede recorrer sin desbordes', (t) async {
        await montar(t, ancho);
        expect(find.text('Modo ensayo'), findsOneWidget);
        expect(find.text('110 %'), findsNothing);
        expect(find.byKey(const Key('ensayo-tempo')), findsOneWidget);
        final lista = find.byType(Scrollable).first;
        for (final k in ['ensayo-tono', 'ensayo-poner-a', 'ensayo-metronomo', 'ensayo-sin-bajo', 'ensayo-aviso-pc']) {
          await t.scrollUntilVisible(find.byKey(Key(k)), 200, scrollable: lista);
          await t.pump();
        }
        expect(find.textContaining('función de Caudal para PC'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('botones grandes: tempo, tono, A–B, bajo y metrónomo mueven al reproductor', (t) async {
      await montar(t, 360);
      await t.tap(find.byKey(const Key('ensayo-tempo-menos')));
      await t.pump();
      expect(r.velocidad, 0.95);
      expect(find.text('95 %'), findsOneWidget);
      await t.tap(find.byKey(const Key('ensayo-tono-mas')));
      await t.pump();
      expect(find.text('+1 semitono'), findsOneWidget);
      expect(r.afEnsayo, contains('scaletempo'));
      final lista = find.byType(Scrollable).first;
      Future<void> pulsar(String k) async {
        await t.ensureVisible(find.byKey(Key(k)));
        await t.pump();
        await t.tap(find.byKey(Key(k)));
        await t.pump();
      }

      await t.scrollUntilVisible(find.byKey(const Key('ensayo-poner-b')), 200, scrollable: lista);
      r.posicion.value = const Duration(seconds: 12);
      await pulsar('ensayo-poner-a');
      r.posicion.value = const Duration(seconds: 16);
      await pulsar('ensayo-poner-b');
      expect(r.bucles.last, (12.0, 16.0));
      expect(find.text('A 0:12,0'), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const Key('ensayo-sin-bajo')), 200, scrollable: lista);
      await pulsar('ensayo-sin-bajo');
      expect(r.afEnsayo, contains('equalizer@b1'));
      expect(find.text('Con bajo'), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const Key('ensayo-metronomo')), -200, scrollable: lista);
      expect(find.textContaining('120 BPM'), findsOneWidget);
      // al salir, todo vuelve
      await t.pumpWidget(const SizedBox());
      await t.pump();
      expect(r.velocidad, 1.0);
      expect(r.afEnsayo, '');
      expect(r.bucles.last, (null, null));
    });

    testWidgets('arrastrar en la onda marca el tramo; tocar busca', (t) async {
      await montar(t, 412);
      final onda = find.byKey(const Key('ensayo-onda'));
      final caja = t.getRect(onda);
      await t.tapAt(caja.centerLeft + Offset(caja.width * 0.5, 0));
      await t.pump();
      expect(r.busquedas.last.inSeconds, 100);
      await t.dragFrom(caja.centerLeft + Offset(caja.width * 0.25, 0), Offset(caja.width * 0.1, 0));
      await t.pump();
      final (a, b) = r.bucles.last;
      expect(a, closeTo(50, 1.5));
      expect(b, closeTo(70, 3));
      expect(t.takeException(), isNull);
    });
  });
}
