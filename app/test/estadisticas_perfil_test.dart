// «Su música esta semana» (nucleo/estadisticas_perfil.dart + ui/paginas/estadisticas_perfil_ui.dart): lo que
// contesta supabase/estadisticas_perfil.sql convertido sin romperse, las frases, las horas, las canciones
// de la Comunidad listas para sonar y las tarjetas.
import 'package:caudal/nucleo/estadisticas_perfil.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/ui/paginas/estadisticas_perfil_ui.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _respuesta = {
  'es_mio': false,
  'sonando': null,
  'semana': {
    'minutos': 135, 'minutos_anterior': 100, 'escuchas': 40, 'canciones': 12, 'artistas': 5,
    'dias': [
      {'dia': '2026-12-05', 'minutos': 0}, {'dia': '2026-12-06', 'minutos': 10}, {'dia': '2026-12-07', 'minutos': 20},
      {'dia': '2026-12-08', 'minutos': 15}, {'dia': '2026-12-09', 'minutos': 30}, {'dia': '2026-12-10', 'minutos': 25},
      {'dia': '2026-12-11', 'minutos': 35},
    ],
  },
  'artista': {'nombre': 'Bad Bunny', 'veces': 20, 'minutos': 60,
    'cancion': {'clave': 'yt:abc12345678', 'video_id': 'abc12345678', 'titulo': 'Monaco', 'artista': 'Bad Bunny'}},
  'cancion': {'clave': 'sub:0d9f4a3e-1111-2222-3333-444455556666', 'video_id': '',
    'subida_id': '0d9f4a3e-1111-2222-3333-444455556666', 'titulo': 'Canción del barrio', 'artista': 'Los Vecinos',
    'duracion': 150, 'ruta': 'u1/a.mp3', 'portada': 'u1/a.jpg', 'usuario': 'fito', 'veces': 7},
  'racha_artista': {'nombre': 'Bad Bunny', 'dias': 3,
    'cancion': {'clave': 'yt:abc12345678', 'video_id': 'abc12345678', 'titulo': 'Monaco', 'artista': 'Bad Bunny'}},
  'racha_dias': 6,
  'hora': {'hora': 23, 'veces': 9},
  'generos': [{'genero': 'urbano', 'nombre': 'Urbano', 'veces': 20}],
};

class _Nube extends Sesion {
  _Nube(this.respuestas) : super('u1', 'a', 'r', DateTime.now().add(const Duration(hours: 1)));
  final Map<String, Object?> respuestas;
  final llamadas = <(String, Map<String, dynamic>)>[];

  @override
  Future<dynamic> rpc(String nombre, [Map<String, dynamic> parametros = const {}]) async {
    llamadas.add((nombre, parametros));
    final r = respuestas[nombre];
    if (r is Exception) throw r;
    return r;
  }
}

Widget _app(Widget hijo) => MaterialApp(theme: temaCaudal(), home: Scaffold(body: SingleChildScrollView(child: hijo)));

void main() {
  group('modelo', () {
    test('se convierte todo lo que manda el servidor', () {
      final e = EstadisticasPerfil.desde(_respuesta)!;
      expect(e.minutos, 135);
      expect(e.dias, hasLength(7));
      expect(e.dias.last.minutos, 35);
      expect(e.artista!.nombre, 'Bad Bunny');
      expect(e.rachaArtista!.dias, 3);
      expect(e.vecesCancion, 7);
      expect(e.hora, 23);
      expect(e.generos.single.nombre, 'Urbano');
      expect(e.cambio, 35);
      expect(e.ajuste, isNull, reason: 'el ajuste solo llega en el propio');
      expect(e.hayAlgo, isTrue);
    });

    test('lo raro no rompe nada', () {
      expect(EstadisticasPerfil.desde(null), isNull);
      expect(EstadisticasPerfil.desde('hola'), isNull);
      final e = EstadisticasPerfil.desde({'semana': {'dias': [{'dia': 'mal'}, 3]}, 'racha_artista': {'nombre': 'X', 'dias': 1},
        'artista': {'nombre': '  '}, 'cancion': {'titulo': ''}, 'hora': null})!;
      expect(e.dias, isEmpty);
      expect(e.rachaArtista, isNull, reason: 'un solo día no es racha');
      expect(e.artista, isNull);
      expect(e.cancion, isNull);
      expect(e.hayAlgo, isFalse);
      expect(e.fraseDestacada(), '');
    });

    test('en el propio llega el ajuste', () {
      final e = EstadisticasPerfil.desde({..._respuesta, 'es_mio': true, 'nivel': 'todos', 'menor': true})!;
      expect(e.ajuste!.nivel, NivelEstadisticas.todos);
      expect(e.ajuste!.explicacion, contains('solo te ven tus amigos'));
    });

    test('frases', () {
      final e = EstadisticasPerfil.desde(_respuesta)!;
      expect(e.fraseDestacada(), 'Lleva 3 días seguidos escuchando a Bad Bunny');
      expect(e.fraseDestacada(propio: true), 'Llevas 3 días seguidos escuchando a Bad Bunny');
      expect(e.fraseDestacada(nombre: 'Ana'), 'Ana lleva 3 días seguidos escuchando a Bad Bunny');
      final sinRacha = EstadisticasPerfil.desde({..._respuesta, 'racha_artista': null})!;
      expect(sinRacha.fraseDestacada(), 'Su artista de la semana es Bad Bunny');
      expect(sinRacha.fraseDestacada(propio: true), 'Tu artista de la semana es Bad Bunny');
    });

    test('horas y minutos en palabras', () {
      expect(TextosEstadisticas.hora(23), 'las 11 de la noche');
      expect(TextosEstadisticas.hora(0), 'las 12 de la noche');
      expect(TextosEstadisticas.hora(1), 'la 1 de la madrugada');
      expect(TextosEstadisticas.hora(9), 'las 9 de la mañana');
      expect(TextosEstadisticas.hora(12), 'las 12 del mediodía');
      expect(TextosEstadisticas.hora(16), 'las 4 de la tarde');
      expect(TextosEstadisticas.minutos(45), '45 min');
      expect(TextosEstadisticas.minutos(120), '2 h');
      expect(TextosEstadisticas.minutos(135), '2 h 15 min');
      expect(TextosEstadisticas.inicialDia(DateTime(2026, 12, 11)), 'V');
    });

    test('las canciones salen listas para sonar (YouTube y Comunidad)', () {
      final e = EstadisticasPerfil.desde(_respuesta)!;
      final yt = pistaDeEstadistica(e.artista!.cancion!);
      expect(yt['video_id'], 'abc12345678');
      expect(yt['clave'], 'yt:abc12345678');
      final sub = pistaDeEstadistica(e.cancion!);
      expect(sub['clave'], 'sub:0d9f4a3e-1111-2222-3333-444455556666');
      expect('${sub['archivo']}', contains('u1/a.mp3'));
      expect(sub['subida_id'], '0d9f4a3e-1111-2222-3333-444455556666');
      expect(portadaDeEstadistica(e.cancion), contains('u1/a.jpg'));
    });

    test('frases de amigos', () {
      expect(FraseAmigo.desde({'usuario': 'ana', 'nombre': 'Ana Pérez', 'tipo': 'racha', 'artista': 'Bad Bunny', 'dias': 3})!.texto,
          'Ana lleva 3 días seguidos escuchando a Bad Bunny');
      expect(FraseAmigo.desde({'usuario': 'eva', 'tipo': 'artista', 'artista': 'Karol G'})!.texto,
          '@eva no para de escuchar a Karol G');
      expect(FraseAmigo.desde({'usuario': 'beto', 'nombre': 'Beto', 'tipo': 'cancion', 'cancion': {'titulo': 'Monaco'}})!.texto,
          'Beto tiene en bucle «Monaco»');
      expect(FraseAmigo.desde({'usuario': 'x', 'tipo': 'otro', 'artista': 'Y'}), isNull);
      expect(FraseAmigo.desde({'usuario': 'x', 'tipo': 'racha', 'artista': '', 'dias': 3}), isNull);
      expect(FraseAmigo.desde(null), isNull);
    });
  });

  group('servidor', () {
    test('pide con el usuario limpio y convierte', () async {
      final n = _Nube({'perfil_estadisticas': _respuesta, 'estadisticas_amigos': [
        {'usuario': 'ana', 'tipo': 'racha', 'artista': 'Bad Bunny', 'dias': 3}, {'usuario': '', 'tipo': 'racha'}],
        'mi_ajuste_estadisticas': {'nivel': 'seguidores', 'menor': false},
        'ajustar_estadisticas': {'nivel': 'nadie', 'menor': false}});
      final api = EstadisticasApi.de(n);
      expect((await api.de('@Ana '))!.artista!.nombre, 'Bad Bunny');
      expect(n.llamadas.first.$2, {'p_usuario': 'ana'});
      expect(await api.amigos(), hasLength(1));
      expect((await api.ajuste())!.nivel, NivelEstadisticas.seguidores);
      expect((await api.ajustar(NivelEstadisticas.nadie))!.nivel, NivelEstadisticas.nadie);
      expect(n.llamadas.last.$2, {'p_nivel': 'nadie'});
    });

    test('sin la función en el servidor: nulo y lista vacía; sin red se avisa', () async {
      final api = EstadisticasApi.de(_Nube({'perfil_estadisticas': ErrorNube('no existe'),
        'estadisticas_amigos': ErrorNube('no existe')}));
      expect(await api.de('ana'), isNull);
      expect(await api.amigos(), isEmpty);
      final sinRed = EstadisticasApi.de(_Nube({'perfil_estadisticas': SinConexion()}));
      expect(() => sinRed.de('ana'), throwsA(isA<SinConexion>()));
    });
  });

  group('pantalla', () {
    testWidgets('la tarjeta enseña la frase, los minutos, la canción y las pastillas', (t) async {
      final e = EstadisticasPerfil.desde(_respuesta)!;
      Object? sonada;
      await t.pumpWidget(_app(TarjetaSemana(datos: e, color: Colors.pink, alSonar: (c) => sonada = c)));
      await t.pumpAndSettle();
      expect(find.textContaining('Lleva 3 días seguidos escuchando a', findRichText: true), findsOneWidget);
      expect(find.text('2 h 15 min'), findsOneWidget);
      expect(find.text('35 % más que la semana pasada'), findsOneWidget);
      expect(find.text('Canción de la semana'), findsOneWidget);
      expect(find.text('Canción del barrio'), findsOneWidget);
      expect(find.text('7 veces'), findsOneWidget);
      expect(find.text('Sobre las 11 de la noche'), findsOneWidget);
      expect(find.text('6 días seguidos con música'), findsOneWidget);
      expect(find.text('Urbano'), findsOneWidget);
      await t.tap(find.text('Canción del barrio'));
      expect((sonada as Map)['titulo'], 'Canción del barrio');
      await t.tap(find.byIcon(Icons.play_circle_fill_rounded));
      expect((sonada as Map)['titulo'], 'Monaco');
    });

    testWidgets('la sección de otra persona sin música esta semana no ocupa lugar', (t) async {
      await t.pumpWidget(_app(SeccionEstadisticasPerfil(usuario: 'ana', propio: false,
          datos: EstadisticasPerfil.desde({'semana': {'escuchas': 0}}))));
      expect(find.text('Su música esta semana'), findsNothing);
      await t.pumpWidget(_app(SeccionEstadisticasPerfil(key: const ValueKey('con_musica'), usuario: 'ana', propio: false,
          datos: EstadisticasPerfil.desde(_respuesta))));
      await t.pumpAndSettle();
      expect(find.text('Su música esta semana'), findsOneWidget);
    });

    testWidgets('en el propio sin música: una invitación y quién la ve', (t) async {
      await t.pumpWidget(_app(SeccionEstadisticasPerfil(usuario: 'yo', propio: true,
          datos: EstadisticasPerfil.desde({'es_mio': true, 'semana': {'escuchas': 0}, 'nivel': 'amigos', 'menor': false}))));
      expect(find.text('Tu música esta semana'), findsOneWidget);
      expect(find.textContaining('aún no hay música que contar'), findsOneWidget);
      expect(find.text('La ven: amigos.'), findsOneWidget);
      expect(find.text('Cambiar'), findsOneWidget);
    });

    testWidgets('«Tus amigos esta semana» enseña las frases', (t) async {
      final api = EstadisticasApi.de(_Nube({}));
      await t.pumpWidget(_app(FilaAmigosEstaSemana(api: api, frases: [
        FraseAmigo.desde({'usuario': 'ana', 'nombre': 'Ana', 'tipo': 'racha', 'artista': 'Bad Bunny', 'dias': 3})!,
        FraseAmigo.desde({'usuario': 'eva', 'nombre': 'Eva', 'tipo': 'artista', 'artista': 'Karol G'})!,
      ])));
      expect(find.text('Tus amigos esta semana'), findsOneWidget);
      expect(find.text('Ana lleva 3 días seguidos escuchando a Bad Bunny'), findsOneWidget);
      expect(find.text('Eva no para de escuchar a Karol G'), findsOneWidget);
      expect(find.text('3d'), findsOneWidget);
    });

    testWidgets('sin frases de amigos no ocupa lugar', (t) async {
      await t.pumpWidget(_app(FilaAmigosEstaSemana(api: EstadisticasApi.de(_Nube({})), frases: const [])));
      expect(find.text('Tus amigos esta semana'), findsNothing);
    });
  });
}
