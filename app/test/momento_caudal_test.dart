// Momento Caudal (modelos, cuenta atrás con la hora del servidor, tarjeta de Inicio, página de compartir
// y feed bloqueado) y los enlaces de los avisos nuevos de la v5 (seguidores, juegos, Momento, en vivo).

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/momento_caudal.dart';
import 'package:caudal/nucleo/notificaciones.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/avisos_enlace.dart';
import 'package:caudal/ui/momento_ui.dart';
import 'package:caudal/ui/paginas/adivina_pagina.dart';
import 'package:caudal/ui/paginas/duelos_pagina.dart';
import 'package:caudal/ui/paginas/jugar_pagina.dart';
import 'package:caudal/ui/paginas/emisora_pagina.dart';
import 'package:caudal/ui/paginas/perfil_pagina.dart';
import 'package:caudal/ui/paginas/seguidores_ui.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class _Reproductor implements Reproductor {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Servicios> _servicios() async => Servicios(
      cuenta: Cuenta(id: 'yo', usuario: 'yo', nombre: 'Yo', sesion: null),
      ajustes: await Ajustes.cargar('prueba'),
      coleccion: _Coleccion(),
      reproductor: _Reproductor(),
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    );

/// Un servidor de mentira para momento_caudal.sql.
class _Servidor {
  _Servidor({required this.estado, this.feed});
  Map<String, dynamic> estado;
  Map<String, dynamic>? feed;
  final llamadas = <String, Map<String, dynamic>>{};
  Object? errorPublicar;

  late final api = MomentoApi((nombre, p) async {
    llamadas[nombre] = p;
    switch (nombre) {
      case 'momento_estado':
        return estado;
      case 'momento_feed':
        return feed;
      case 'momento_publicar':
        if (errorPublicar != null) throw errorPublicar!;
        final m = _momento(1, 'yo', mio: true, titulo: '${(p['p_cancion'] as Map)['titulo']}', texto: '${p['p_texto']}');
        estado = {...estado, 'mio': m, 'racha': 3};
        feed = {'bloqueado': false, 'cuantos': 1, 'quienes': [], 'momentos': [_momento(2, 'ana', tarde: true)], 'mio': m};
        return m;
      case 'momento_me_gusta':
        return _momento(2, 'ana', tarde: true, meGusta: p['p_si'] == true, likes: p['p_si'] == true ? 1 : 0);
      case 'momento_racha_de':
        return {'racha': 5, 'mejor': 9, 'hoy': true};
    }
    return null;
  });
}

Map<String, dynamic> _momento(int id, String usuario,
        {bool mio = false, bool tarde = false, bool meGusta = false, int likes = 0, String titulo = 'Lamento boliviano', String texto = ''}) =>
    {
      'id': id,
      'dia': '2026-12-11',
      'cancion': {'video_id': 'aaaaaaaaaaa', 'titulo': titulo, 'artista': 'Enanitos Verdes', 'miniatura': ''},
      'texto': texto,
      'tarde': tarde,
      'retraso_s': tarde ? 400 : 30,
      'creado': '2026-12-11T20:00:00Z',
      'vence': '2026-12-12T20:00:00Z',
      'es_mio': mio,
      'usuario': usuario,
      'nombre': usuario == 'ana' ? 'Ana' : 'Yo',
      'foto_url': '',
      'racha': 2,
      'me_gusta': meGusta,
      'total_likes': likes,
    };

Map<String, dynamic> _activo({int empezoHaceS = 10}) {
  final ahora = DateTime.now().millisecondsSinceEpoch;
  final empezo = ahora - empezoHaceS * 1000;
  return {'activo': true, 'dia': '2026-12-11', 'empezo': empezo, 'a_tiempo_hasta': empezo + 120000, 'ahora': ahora,
    'mio': null, 'racha': 2, 'mejor': 4};
}

Widget _app(Widget hijo) => MaterialApp(theme: temaCaudal(), home: Scaffold(body: hijo));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('reglas', () {
    test('cuenta atrás, tarde, racha y texto', () {
      expect(ReglasMomento.cuentaAtras(const Duration(seconds: 120)), '2:00');
      expect(ReglasMomento.cuentaAtras(const Duration(milliseconds: 4100)), '0:05');
      expect(ReglasMomento.cuentaAtras(const Duration(seconds: -3)), '0:00');
      expect(ReglasMomento.tarde(30), '1 min tarde');
      expect(ReglasMomento.tarde(400), '6 min tarde');
      expect(ReglasMomento.tarde(3600 * 2), '2 h tarde');
      expect(ReglasMomento.tarde(3600 + 300), '1 h 5 min tarde');
      expect(ReglasMomento.racha(1), '🔥 1 día');
      expect(ReglasMomento.racha(5), '🔥 5 días seguidos');
      expect(ReglasMomento.limpiarTexto('  hola    mundo  '), 'hola mundo');
      expect(ReglasMomento.limpiarTexto('x' * 100), hasLength(80));
    });

    test('la cuenta atrás usa la hora del servidor, no la del teléfono', () {
      // el teléfono va 5 minutos adelantado: igual quedan 110 s
      final local = DateTime(2026, 12, 11, 15, 5, 0);
      final servidor = DateTime(2026, 12, 11, 15, 0, 0);
      final e = EstadoMomento.desde({
        'activo': true,
        'empezo': servidor.subtract(const Duration(seconds: 10)).millisecondsSinceEpoch,
        'a_tiempo_hasta': servidor.add(const Duration(seconds: 110)).millisecondsSinceEpoch,
        'ahora': servidor.millisecondsSinceEpoch,
      }, recibido: local)!;
      expect(e.restante(local).inSeconds, 110);
      expect(e.aTiempo(local), isTrue);
      expect(e.aTiempo(local.add(const Duration(minutes: 2))), isFalse);
      expect(e.restante(local.add(const Duration(minutes: 3))), Duration.zero);
    });

    test('antes de la hora no hay cuenta atrás ni tarjeta', () {
      final e = EstadoMomento.desde({'activo': false, 'dia': '2026-12-11', 'ahora': 1, 'racha': 3})!;
      expect(e.mostrarTarjeta, isFalse);
      expect(e.restante(), Duration.zero);
      expect(e.racha, 3);
    });

    test('modelos tolerantes', () {
      expect(Momento.desde(null), isNull);
      expect(Momento.desde({'id': 1}), isNull, reason: 'sin canción no hay Momento');
      final m = Momento.desde(_momento(7, 'ana', tarde: true, likes: 2))!;
      expect(m.persona.nombre, 'Ana');
      expect(m.tarde, isTrue);
      expect(m.conMeGusta(true).totalLikes, 3);
      expect(m.conMeGusta(true).conMeGusta(false).totalLikes, 2);
      final f = FeedMomentos.desde({'cuantos': 'x'})!;
      expect(f.bloqueado, isTrue, reason: 'sin dato, bloqueado');
      expect(f.cuantos, 0);
    });
  });

  group('tarjeta de Inicio', () {
    testWidgets('no ocupa lugar antes de la hora', (t) async {
      final srv = _Servidor(estado: {'activo': false, 'dia': '2026-12-11', 'ahora': 1});
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: srv.api)));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('momento_tarjeta')), findsNothing);
    });

    testWidgets('activo: «¡Es el Momento Caudal!» con la cuenta atrás que baja', (t) async {
      final srv = _Servidor(estado: _activo(empezoHaceS: 10));
      var abierta = 0;
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: srv.api, alAbrir: () => abierta++)));
      await t.pump();
      await t.pump();
      expect(find.text('¡Es el Momento Caudal!'), findsOneWidget);
      final antes = t.widget<Text>(find.byKey(const ValueKey('momento_cuenta'))).data!;
      expect(antes, anyOf('1:50', '1:49', '1:51'));
      await t.tap(find.text('Compartir'));
      expect(abierta, 1);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('pasados los 2 minutos: «vas tarde»', (t) async {
      final srv = _Servidor(estado: _activo(empezoHaceS: 300));
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: srv.api, alAbrir: () {})));
      await t.pump();
      await t.pump();
      expect(find.textContaining('Vas tarde'), findsOneWidget);
      expect(find.byKey(const ValueKey('momento_cuenta')), findsNothing);
    });

    testWidgets('ya publicado: la racha y «Ver los Momentos de hoy»', (t) async {
      final srv = _Servidor(estado: {..._activo(), 'mio': _momento(1, 'yo', mio: true), 'racha': 4});
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: srv.api, alAbrir: () {})));
      await t.pump();
      await t.pump();
      expect(find.text('Ver los Momentos de hoy'), findsOneWidget);
      expect(find.textContaining('4 días seguidos'), findsOneWidget);
    });

    testWidgets('el aviso del Momento la pone al día en el acto', (t) async {
      final srv = _Servidor(estado: {'activo': false, 'ahora': 1});
      await t.pumpWidget(_app(TarjetaMomentoInicio(api: srv.api, alAbrir: () {})));
      await t.pump();
      expect(find.byKey(const ValueKey('momento_tarjeta')), findsNothing);
      srv.estado = _activo();
      Novedades.pulsoMomento.value++;
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('momento_tarjeta')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('página del Momento', () {
    testWidgets('bloqueado: cuántos esperan; al compartir se abre el feed', (t) async {
      final srv = _Servidor(
        estado: _activo(empezoHaceS: 20),
        feed: {
          'bloqueado': true,
          'cuantos': 2,
          'quienes': [
            {'usuario': 'ana', 'nombre': 'Ana', 'foto_url': ''},
            {'usuario': 'beto', 'nombre': 'Beto', 'foto_url': ''},
          ],
          'momentos': [],
        },
      );
      await t.pumpWidget(MaterialApp(
        theme: temaCaudal(),
        home: MomentoPagina(
          api: srv.api,
          sonando: const {'video_id': 'bbbbbbbbbbb', 'titulo': 'De música ligera', 'artista': 'Soda Stereo', 'miniatura': ''},
        ),
      ));
      await t.pump();
      await t.pump();
      expect(find.text('2 Momentos te esperan'), findsOneWidget);
      expect(find.text('De música ligera'), findsOneWidget, reason: 'lo que suena ya viene elegido');
      await t.enterText(find.byType(TextField), '  en el micro   ');
      await t.tap(find.byKey(const ValueKey('momento_publicar')));
      await t.pump();
      await t.pump();
      await t.pump();
      expect(srv.llamadas['momento_publicar']!['p_texto'], 'en el micro');
      expect((srv.llamadas['momento_publicar']!['p_cancion'] as Map)['video_id'], 'bbbbbbbbbbb');
      expect(find.text('Tu Momento'), findsOneWidget);
      expect(find.text('Ana'), findsOneWidget);
      expect(find.text('6 min tarde'), findsOneWidget);
      // me gusta
      await t.tap(find.byTooltip('Me gusta'));
      await t.pump();
      await t.pump();
      expect(srv.llamadas['momento_me_gusta'], {'p_id': 2, 'p_si': true});
      expect(find.byTooltip('Quitar me gusta'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('si no se puede publicar, dice por qué', (t) async {
      final srv = _Servidor(estado: _activo(), feed: {'bloqueado': true, 'cuantos': 0})
        ..errorPublicar = const ErrorNube('Ya compartiste tu Momento de hoy.');
      await t.pumpWidget(MaterialApp(
        theme: temaCaudal(),
        home: MomentoPagina(api: srv.api, sonando: const {'video_id': 'bbbbbbbbbbb', 'titulo': 'X', 'artista': 'Y'}),
      ));
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const ValueKey('momento_publicar')));
      await t.pump();
      await t.pump();
      expect(find.text('Ya compartiste tu Momento de hoy.'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('sin nada sonando hay que elegir una canción', (t) async {
      final srv = _Servidor(estado: _activo(), feed: {'bloqueado': true, 'cuantos': 0});
      await t.pumpWidget(MaterialApp(
        theme: temaCaudal(),
        home: MomentoPagina(
          api: srv.api,
          sonando: const {'clave': 'archivo:1', 'titulo': 'Del teléfono'},
          elegir: (_) async => {'video_id': 'ccccccccccc', 'titulo': 'Elegida', 'artista': 'Alguien'},
        ),
      ));
      await t.pump();
      await t.pump();
      expect(find.textContaining('No suena nada'), findsOneWidget);
      final boton = t.widget<FilledButton>(find.byKey(const ValueKey('momento_publicar')));
      expect(boton.onPressed, isNull);
      await t.tap(find.text('Elegir'));
      await t.pump();
      expect(find.text('Elegida'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('antes de la hora: «todavía no llega»', (t) async {
      final srv = _Servidor(estado: {'activo': false, 'ahora': 1, 'racha': 0}, feed: {'bloqueado': true, 'cuantos': 0});
      await t.pumpWidget(MaterialApp(theme: temaCaudal(), home: MomentoPagina(api: srv.api, sonando: const {})));
      await t.pump();
      await t.pump();
      expect(find.text('El Momento de hoy todavía no llega'), findsOneWidget);
      expect(find.byKey(const ValueKey('momento_publicar')), findsNothing);
    });
  });

  testWidgets('racha en el perfil', (t) async {
    final srv = _Servidor(estado: const {});
    await t.pumpWidget(_app(RachaMomentoPerfil(usuario: 'ana', api: srv.api)));
    await t.pump();
    await t.pump();
    expect(find.textContaining('5 días seguidos de Momento Caudal'), findsOneWidget);
    expect(find.textContaining('mejor: 9'), findsOneWidget);
  });

  group('enlaces de los avisos nuevos', () {
    Future<Widget?> ir(String enlace) async => paginaDeAviso(await _servicios(), DestinoAviso.leer(enlace)!);

    test('seguidores', () async {
      final uno = await ir('caudal://aviso?ir=seguidor&usuario=ana');
      expect((uno! as PerfilPagina).usuario, 'ana');
      final varios = await ir('caudal://aviso?ir=seguidores');
      expect(varios, isA<SeguidoresPagina>());
      expect((varios! as SeguidoresPagina).usuario, 'yo');
      expect((varios as SeguidoresPagina).propio, isTrue);
    });

    test('juegos', () async {
      expect(await ir('caudal://aviso?ir=jugar&juego=adivina'), isA<AdivinaPagina>());
      expect(await ir('caudal://aviso?ir=jugar&juego=duelos'), isA<DuelosPagina>());
      expect(await ir('caudal://aviso?ir=jugar&juego=insignias'), isA<JugarPagina>());
    });

    test('Momento y en vivo', () async {
      expect(await ir('caudal://aviso?ir=momento'), isA<MomentoPagina>());
      final vivo = await ir('caudal://aviso?ir=emisora&id=e1&usuario=beto');
      expect((vivo! as EmisoraPagina).id, 'e1', reason: 'el aviso «en vivo» abre la emisora');
      final viejo = await ir('caudal://aviso?ir=emisora&usuario=beto');
      expect((viejo! as PerfilPagina).usuario, 'beto', reason: 'sin id (aviso viejo): su perfil');
    });

    test('interruptores nuevos en Ajustes › Notificaciones (encendidos por defecto)', () async {
      final v = await AjustesNotificaciones.todos();
      for (final k in ['seguidores', 'juegos', 'momento', 'en_vivo']) {
        expect(v[k], isTrue, reason: k);
      }
    });
  });
}
