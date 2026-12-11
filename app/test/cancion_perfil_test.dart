// «Perfil con canción de fondo» (beneficio de donador): datos, el fragmento en el motor aparte con sus
// fundidos, la franja del perfil (suena sola solo si no hay música) y la sección de «Beneficios de donador».
// Sin red: la sesión y el motor de sonido son de mentira.
import 'dart:io';

import 'package:caudal/nucleo/ahorro.dart';
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/cancion_perfil.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/premium.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/jugador.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/comunes.dart' show Portada;
import 'package:caudal/ui/premium/cancion_perfil_ui.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Estado implements EstadoJugador {
  @override
  bool playing = false;
  @override
  Duration position = Duration.zero;
  @override
  bool buffering = false;
}

/// Un motor de sonido de mentira: apunta lo que se le pide.
class _Motor implements Jugador {
  final volumenes = <double>[];
  final abiertos = <(String, Duration?)>[];
  bool parado = false, soltado = false;
  @override
  final _Estado state = _Estado();

  @override
  Future<void> open(Fuente f, {Duration? inicio, bool play = true}) async {
    abiertos.add((f.url, inicio));
    state.playing = play;
  }

  @override
  Future<void> setVolume(double v) async => volumenes.add(v);
  @override
  Future<void> pause() async => state.playing = false;
  @override
  Future<void> stop() async {
    parado = true;
    state.playing = false;
  }

  @override
  Future<void> dispose() async => soltado = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Musica {
  bool sonando = false;
  int pausas = 0, reanudas = 0;
}

FragmentoPerfil _fragmento(_Musica m, List<_Motor> motores, {List<String>? resueltos}) => FragmentoPerfil(
      resolver: (vid) async {
        resueltos?.add(vid);
        return Fuente(url: 'https://audio/$vid');
      },
      crearMotor: () {
        final x = _Motor();
        motores.add(x);
        return x;
      },
      musicaSonando: () => m.sonando,
      pausarMusica: () async {
        m.pausas++;
        m.sonando = false;
      },
      reanudarMusica: () async {
        m.reanudas++;
        m.sonando = true;
      },
    );

const _yt = CancionPerfil(
    cancion: {'video_id': 'abc123', 'titulo': 'Luz', 'artista': 'Ana', 'miniatura': ''}, inicio: 42, largo: 10);

// ---------------------------------------------------------------- servicios de mentira

class _Sesion extends Sesion {
  _Sesion() : super('11111111-1111-1111-1111-111111111111', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));
  Object? mia = {'cancion': null, 'inicio': 0, 'largo': 20, 'puede': true};
  final enviados = <(String, String, Object?)>[];
  Iterable<Map> get patches => enviados.where((e) => e.$1 == 'PATCH').map((e) => e.$3 as Map);

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    enviados.add((metodo, ruta, cuerpo));
    if (ruta == 'rpc/mi_cancion_perfil') return mia;
    if (metodo == 'GET') return [];
    return null;
  }
}

class _Reproductor extends ChangeNotifier implements Reproductor {
  @override
  EstadoRepro estado = EstadoRepro.parado;
  @override
  Json? get actual => null;
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Coleccion extends ChangeNotifier implements Coleccion {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Streams implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Descargas extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Servicios> _servicios(_Sesion s) async => Servicios(
      cuenta: Cuenta(id: 'yo', usuario: 'ana', nombre: 'Ana', sesion: s),
      ajustes: await Ajustes.cargar('prueba'),
      coleccion: _Coleccion(),
      reproductor: _Reproductor(),
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    );

Future<void> _montar(WidgetTester t, Servicios s, Widget hijo) async {
  t.view.physicalSize = const Size(411, 1400) * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(s: s, child: MaterialApp(theme: temaCaudal(), home: Scaffold(body: ListView(children: [hijo])))));
}

void _premium(bool si) {
  Premium.i.estado = si ? const EstadoPremium(premium: true, tipo: 'donador') : EstadoPremium.ninguno;
  // ignore: invalid_use_of_protected_member
  Premium.i.notifyListeners();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CancionPerfil.olvidar();
    CancionesDePerfiles.reiniciar();
    MiCancionPerfil.i.reiniciar();
    Premium.i.reiniciar();
  });

  group('Datos', () {
    test('de YouTube y de la Comunidad sí; un archivo del teléfono no', () {
      final yt = CancionPerfil.cancionDe({'video_id': 'abc', 'titulo': 'T', 'artista': 'A', 'archivo': 'x', 'clave': 'yt:abc'});
      expect(yt, {'video_id': 'abc', 'titulo': 'T', 'artista': 'A', 'miniatura': ''});
      final sub = CancionPerfil.cancionDe({
        'clave': 'sub:1', 'video_id': '', 'subida_id': '0E9B2C3D-1111-2222-3333-444455556666', 'titulo': 'C', 'archivo': 'https://x/a.mp3',
      });
      expect(sub?['subida_id'], '0e9b2c3d-1111-2222-3333-444455556666');
      expect(sub!.containsKey('video_id'), isFalse);
      expect(CancionPerfil.cancionDe({'clave': 'local:1', 'video_id': '', 'archivo': 'C:/musica/a.mp3', 'titulo': 'Mía'}), isNull);
    });

    test('lo del servidor se limpia y el tramo queda entre 5 y 30 s', () {
      final c = CancionPerfil.desde({
        'cancion': {'subida_id': '0e9b2c3d-1111-2222-3333-444455556666', 'titulo': 'C', 'audio': 'u/a.mp3', 'portada': 'u/a.jpg', 'duracion': 200},
        'inicio': 30,
        'largo': 90,
      })!;
      expect(c.largo, 30);
      expect(c.deComunidad, isTrue);
      expect(c.urlAudio, contains('/storage/v1/object/public/musica/u/a.mp3'));
      expect(c.miniatura, contains('/musica/u/a.jpg'));
      expect(c.comoPista()['clave'], 'sub:0e9b2c3d-1111-2222-3333-444455556666');
      expect(CancionPerfil.desde({'cancion': {'subida_id': 'x'}}), isNull);
      expect(CancionPerfil.desde(null), isNull);
      expect(CancionPerfil.largoValido(2), 5);
    });

    test('los mismos límites que la base', () {
      final sql = File('../supabase/cancion_perfil_donador.sql').readAsStringSync();
      expect(sql, contains('cancion_perfil_largo between ${CancionPerfil.largoMinimo} and ${CancionPerfil.largoMaximo}'));
    });

    test('la presentación espera a saber si hay canción de donador', () async {
      expect(CancionPerfil.tieneCancion('beto'), isNull);
      final c = CancionPerfil.anunciar('@Beto');
      final f = CancionPerfil.tieneCancion('beto')!;
      c.complete(true);
      expect(await f, isTrue);
    });
  });

  group('El fragmento en el motor aparte', () {
    testWidgets('sube suave, baja suave y se calla solo; no toca la música', (t) async {
      final m = _Musica();
      final motores = <_Motor>[];
      final f = _fragmento(m, motores);
      final fin = f.sonar(_yt);
      await t.pump(const Duration(milliseconds: 300));
      expect(f.estado.value, EstadoFragmento.sonando);
      expect(motores.single.abiertos.single, ('https://audio/abc123', const Duration(seconds: 42)));
      await t.pump(const Duration(seconds: 11));
      expect(await fin, isTrue);
      final v = motores.single.volumenes;
      expect(v.first, 0);
      expect(v.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(f.volumen));
      expect(v.reduce((a, b) => a > b ? a : b), greaterThan(f.volumen * 0.9));
      expect(v.last, lessThan(f.volumen * 0.2), reason: 'termina con fundido');
      expect(motores.single.parado && motores.single.soltado, isTrue);
      expect(f.estado.value, EstadoFragmento.parado);
      expect(m.pausas + m.reanudas, 0);
    });

    testWidgets('si ya suena música, solo no suena; al pedirlo, pausa la música y la devuelve', (t) async {
      final m = _Musica()..sonando = true;
      final motores = <_Motor>[];
      final f = _fragmento(m, motores);
      expect(await f.sonar(_yt), isFalse);
      expect(motores, isEmpty);
      final fin = f.sonar(_yt, aunqueSuene: true);
      await t.pump(const Duration(seconds: 11));
      expect(await fin, isTrue);
      expect(m.pausas, 1);
      expect(m.reanudas, 1);
      expect(m.sonando, isTrue);
    });

    testWidgets('silenciar lo calla con fundido corto', (t) async {
      final m = _Musica();
      final motores = <_Motor>[];
      final f = _fragmento(m, motores);
      final fin = f.sonar(_yt);
      await t.pump(const Duration(seconds: 3));
      final callar = f.callar();
      await t.pump(const Duration(seconds: 1));
      await callar;
      await t.pump(const Duration(seconds: 1));
      expect(await fin, isTrue);
      expect(motores.single.parado, isTrue);
      expect(f.estado.value, EstadoFragmento.parado);
    });

    testWidgets('las de la Comunidad suenan desde su audio, sin buscar en YouTube', (t) async {
      final resueltos = <String>[];
      final motores = <_Motor>[];
      final f = _fragmento(_Musica(), motores, resueltos: resueltos);
      final c = CancionPerfil.desde({
        'cancion': {'subida_id': '0e9b2c3d-1111-2222-3333-444455556666', 'titulo': 'C', 'audio': 'u/a.mp3'},
        'inicio': 5,
        'largo': 5,
      })!;
      final fin = f.sonar(c);
      await t.pump(const Duration(seconds: 6));
      expect(await fin, isTrue);
      expect(resueltos, isEmpty);
      expect(motores.single.abiertos.single.$1, contains('/musica/u/a.mp3'));
    });
  });

  group('En el perfil', () {
    testWidgets('suena sola si no hay música; con el ajuste apagado solo se ofrece', (t) async {
      final s = await _servicios(_Sesion());
      final motores = <_Motor>[];
      final m = _Musica();
      await _montar(t, s, CancionDePerfil(
          usuario: 'beto', color: Colors.pink, fragmento: _fragmento(m, motores), cargar: () async => _yt));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('SONANDO SU CANCIÓN'), findsOneWidget);
      expect(find.byTooltip('Silenciar'), findsOneWidget);
      await t.tap(find.byTooltip('Silenciar'));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('SU CANCIÓN DE PERFIL'), findsOneWidget);
      expect(find.text('No volver a sonar'), findsOneWidget);
      await t.tap(find.text('No volver a sonar'));
      await t.pump(const Duration(milliseconds: 100));
      expect(CancionesDePerfiles.encendido.value, isFalse);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));

      // con el ajuste apagado, no suena sola
      motores.clear();
      await _montar(t, s, CancionDePerfil(
          usuario: 'beto', color: Colors.pink, fragmento: _fragmento(m, motores), cargar: () async => _yt));
      await t.pump(const Duration(milliseconds: 400));
      expect(motores, isEmpty);
      expect(find.byTooltip('Escuchar su canción'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('si el visitante ya escucha algo, no se la corta: aparece «Escuchar su canción»', (t) async {
      final s = await _servicios(_Sesion());
      final motores = <_Motor>[];
      final m = _Musica()..sonando = true;
      await _montar(t, s, CancionDePerfil(
          usuario: 'beto', color: Colors.pink, fragmento: _fragmento(m, motores), cargar: () async => _yt));
      await t.pump(const Duration(milliseconds: 400));
      expect(motores, isEmpty);
      expect(m.pausas, 0);
      await t.tap(find.byTooltip('Escuchar su canción'));
      await t.pump(const Duration(milliseconds: 300));
      expect(m.pausas, 1);
      expect(find.text('SONANDO SU CANCIÓN'), findsOneWidget);
      // al salir del perfil se calla y la música vuelve
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(milliseconds: 100));
      expect(motores.single.parado, isTrue);
      expect(m.reanudas, 1);
    });

    testWidgets('con el ahorro de batería y datos, no suena sola', (t) async {
      final s = await _servicios(_Sesion());
      await s.ajustes.poner(claveAhorro, 'siempre');
      Ahorro.i.vincular(s.ajustes);
      addTearDown(Ahorro.i.soltar);
      final motores = <_Motor>[];
      await _montar(t, s, CancionDePerfil(
          usuario: 'beto', color: Colors.pink, fragmento: _fragmento(_Musica(), motores), cargar: () async => _yt));
      await t.pump(const Duration(milliseconds: 400));
      expect(motores, isEmpty);
      expect(find.byTooltip('Escuchar su canción'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('sin canción no ocupa nada', (t) async {
      final s = await _servicios(_Sesion());
      await _montar(t, s, CancionDePerfil(usuario: 'beto', color: Colors.pink, cargar: () async => null));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(Portada), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('En «Beneficios de donador»', () {
    testWidgets('sin donar: se elige y se prueba, pero guardar tiene candado', (t) async {
      final ses = _Sesion()..mia = {'cancion': null, 'puede': false};
      final s = await _servicios(ses);
      var bloqueos = 0;
      await _montar(t, s, SeccionCancionPerfil(
        alBloqueado: () => bloqueos++,
        fragmento: _fragmento(_Musica(), []),
        elegir: (_) async => {'video_id': 'abc123', 'titulo': 'Luz', 'artista': 'Ana', 'duracion': 210},
      ));
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(find.text('Elegir la canción'));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.text('Empieza en 1:10 · suena 20 s'), findsOneWidget);
      await t.tap(find.text('30 s'));
      await t.pump();
      expect(find.text('Empieza en 1:10 · suena 30 s'), findsOneWidget);
      await t.tap(find.text('Guardar'));
      await t.pump();
      expect(bloqueos, 1);
      expect(ses.patches, isEmpty);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('donador: guarda la canción con su tramo; un archivo del teléfono no se acepta', (t) async {
      _premium(true);
      final ses = _Sesion();
      final s = await _servicios(ses);
      var elegida = <String, dynamic>{'clave': 'local:1', 'video_id': '', 'archivo': 'C:/a.mp3', 'titulo': 'Mía'};
      await _montar(t, s, SeccionCancionPerfil(
        alBloqueado: () {},
        fragmento: _fragmento(_Musica(), []),
        elegir: (_) async => elegida,
      ));
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(find.text('Elegir la canción'));
      await t.pump(const Duration(milliseconds: 200));
      // no se acepta: sigue invitando a elegir
      expect(find.text('Elegir la canción'), findsOneWidget);
      expect(find.textContaining('Empieza en'), findsNothing);
      elegida = {'video_id': 'abc123', 'titulo': 'Luz', 'artista': 'Ana', 'duracion': 210};
      await t.tap(find.text('Elegir la canción'));
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(find.text('15 s'));
      await t.pump();
      await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 200));
      expect(ses.patches.last, {
        'cancion_perfil': {'video_id': 'abc123', 'titulo': 'Luz', 'artista': 'Ana', 'miniatura': ''},
        'cancion_perfil_inicio': 70,
        'cancion_perfil_largo': 15,
      });
      expect(MiCancionPerfil.i.cancion?.largo, 15);
      expect(find.text('Guardar'), findsNothing);
      await t.pump(const Duration(seconds: 5));
      await t.pumpWidget(const SizedBox());
      _premium(false);
    });
  });
}
