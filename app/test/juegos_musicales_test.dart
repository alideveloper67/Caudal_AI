import 'package:caudal/nucleo/coleccion.dart' show Json;
import 'package:caudal/nucleo/juegos_musicales.dart';
import 'package:caudal/nucleo/mixes.dart' show Escucha;
import 'package:caudal/nucleo/streams.dart' show Fuente;
import 'package:caudal/reproduccion/jugador.dart';
import 'package:caudal/ui/paginas/adivina_pagina.dart';
import 'package:caudal/ui/paginas/duelos_pagina.dart';
import 'package:caudal/ui/paginas/jugar_pagina.dart';
import 'package:caudal/ui/paginas/retos_escucha_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Los juegos en memoria, con las reglas de supabase/juegos_musicales.sql que usa la app (las de verdad
/// se prueban en supabase/pruebas/juegos_musicales.prueba.mjs).
class JuegosFalsos {
  final llamadas = <String>[];
  int n = 0;
  int puntos = 0;
  final votos = <int, int>{};
  Json? propuesta;

  static Json cancion(int i) => {'video_id': 'vid${'$i'.padLeft(8, '0')}', 'titulo': 'Tema $i', 'artista': 'Artista $i', 'duracion': 200};

  Json partida({bool termine = false}) => {
        'id': 7, 'modo': 'solo', 'fuente': 'popular', 'total': 3, 'abierta': true,
        'creador': {'usuario': 'yo', 'nombre': 'Yo', 'yo': true},
        'yo': {'puntos': puntos, 'aciertos': n, 'respondidas': n, 'terminado': termine},
        'respuestas': [for (var i = 1; i <= n; i++) {'n': i, 'correcta': true, 'correcta_idx': 2, 'puntos': 200, 'cancion': cancion(i)}],
        'jugadores': [],
      };

  Json duelos() => {
        'semana': '2026-12-07', 'existe': true, 'ronda': 1, 'cerrado': false,
        'canciones': [for (var i = 0; i < 8; i++) cancion(i)],
        'cruces': [
          for (var p = 0; p < 4; p++)
            {'id': p + 1, 'ronda': 1, 'pos': p, 'a': p * 2, 'b': p * 2 + 1, 'abierto': true, 'mi_voto': votos[p + 1],
              'votos': votos[p + 1] == null ? null : 4, 'pct_a': votos[p + 1] == null ? null : 75,
              'hasta': DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch},
        ],
        'propuesta': propuesta, 'propuestas': propuesta == null ? 0 : 1,
      };

  Json retos() => {
        'semana': '2026-12-07', 'semanas_completas': 2,
        'retos': [
          {'clave': 'generos', 'grupo': 'escuchar', 'titulo': 'Explorador de géneros', 'detalle': 'Escucha 5 géneros distintos', 'meta': 5, 'valor': 1, 'hecho': false},
          {'clave': 'dias', 'grupo': 'escuchar', 'titulo': 'Música cada día', 'detalle': 'Escucha música 5 días distintos', 'meta': 5, 'valor': 5, 'hecho': true},
          {'clave': 'compartir', 'grupo': 'comunidad', 'titulo': 'Comparte el amor', 'detalle': 'Manda una canción', 'meta': 1, 'valor': 0, 'hecho': false},
          {'clave': 'adivina', 'grupo': 'comunidad', 'titulo': 'Oído fino', 'detalle': 'Termina 3 partidas', 'meta': 3, 'valor': 1, 'hecho': false},
        ],
      };

  Future<dynamic> llamar(String nombre, Map<String, dynamic> p) async {
    llamadas.add(nombre);
    switch (nombre) {
      case 'juegos_pendientes':
        return {'duelos': 1, 'grupos': 1, 'votar': 4};
      case 'juegos_mis_insignias':
        return [{'clave': 'adivina_rayo', 'juego': 'adivina', 'titulo': 'Rayo', 'detalle': 'En menos de 2 s'}];
      case 'duelos_actual':
        return duelos();
      case 'duelos_votar':
        votos[p['p_cruce'] as int] = p['p_lado'] as int;
        return duelos();
      case 'duelos_proponer':
        propuesta = Map<String, dynamic>.from(p['p_cancion'] as Map);
        return duelos();
      case 'duelos_semanas_pasadas':
        return [{'semana': '2026-11-30', 'campeona': cancion(9)}];
      case 'retos_escucha_semana':
        return retos();
      case 'adivina_mias':
        return {
          'pendientes': [
            {'id': 9, 'modo': 'duelo', 'fuente': 'popular', 'total': 10, 'abierta': true,
              'creador': {'usuario': 'beto', 'nombre': 'Beto'}, 'rival': {'usuario': 'yo', 'nombre': 'Yo', 'yo': true},
              'vence': DateTime.now().add(const Duration(hours: 30)).millisecondsSinceEpoch},
          ],
          'recientes': [],
        };
      case 'adivina_ranking':
        return {
          'semana': '2026-12-07', 'alcance': p['p_alcance'],
          'filas': [
            {'puesto': 1, 'puntos': 2100, 'partidas': 2, 'persona': {'anonimo': true, 'nombre': 'Un oyente de Caudal'}},
            {'puesto': 2, 'puntos': 900, 'partidas': 1, 'persona': {'usuario': 'yo', 'nombre': 'Yo', 'yo': true}},
          ],
          'insignias': [],
        };
      case 'adivina_crear':
        return partida();
      case 'adivina_partida':
        return partida(termine: n >= 3);
      case 'adivina_pregunta':
        if (n >= 3) return {'fin': true, 'partida': partida(termine: true)};
        return {'fin': false, 'n': n + 1, 'total': 3, 'pista': cancion(n + 1), 'inicio': 40, 'fragmento_s': 5};
      case 'adivina_opciones':
        return {'n': n + 1, 'opciones': [for (var i = 0; i < 4; i++) {'titulo': 'Opción $i', 'artista': 'Grupo $i'}], 'restante_ms': 15000};
      case 'adivina_responder':
        n++;
        final ok = p['p_opcion'] == 2;
        final pts = ok ? ReglasAdivina.puntos(1200, n) : 0;
        puntos += pts;
        return {'n': n, 'correcta': ok, 'correcta_idx': 2, 'elegida': p['p_opcion'], 'ms': 1200, 'puntos': pts,
          'racha': ok ? n : 0, 'cancion': cancion(n), 'fin': n >= 3, 'total_puntos': puntos};
    }
    throw ErrorJuego('No esperaba $nombre');
  }
}

class FragmentoFalso implements FragmentoJuego {
  final sonados = <(String, int, Duration)>[];
  int parados = 0;
  @override
  Future<bool> sonar(Json pista, int inicio, Duration largo, {VoidCallback? alEmpezar}) async {
    sonados.add(('${pista['video_id']}', inicio, largo));
    alEmpezar?.call();
    return true;
  }

  @override
  void parar() => parados++;
}


/// Un motor de sonido falso: anota lo que se le pide.
class MotorFalso implements Jugador {
  final abiertos = <(Fuente, Duration?)>[];
  bool sonando = false, cerrado = false;
  int pausas = 0;

  @override
  EstadoJugador get state => _EstadoFalso(this);
  @override
  Future<void> open(Fuente f, {Duration? inicio, bool play = true}) async {
    abiertos.add((f, inicio));
    sonando = play;
  }

  @override
  Future<void> pause() async {
    pausas++;
    sonando = false;
  }

  @override
  Future<void> stop() async => sonando = false;
  @override
  Future<void> dispose() async => cerrado = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _EstadoFalso implements EstadoJugador {
  _EstadoFalso(this.m);
  final MotorFalso m;
  @override
  bool get playing => m.sonando;
  @override
  bool get buffering => false;
  @override
  Duration get position => Duration.zero;
}

Escucha esc(String vid, String artista, DateTime f, {String titulo = 'X', Map<String, dynamic>? album}) => Escucha({
      'clave': 'yt:$vid', 'video_id': vid, 'titulo': titulo, 'artista': artista,
      'artistas': [{'nombre': artista, 'id': ''}], 'album': album ?? const {},
    }, f);

Future<void> esperar(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 400)); // que termine el cambio de vista (AnimatedSwitcher)
}

void main() {
  group('reglas', () {
    test('puntos: acierto, rapidez y racha (como adivina_puntos)', () {
      expect(ReglasAdivina.puntos(0, 1), 200);
      expect(ReglasAdivina.puntos(15000, 1), 100);
      expect(ReglasAdivina.puntos(7500, 1), 150);
      expect(ReglasAdivina.puntos(10000, 2), 143); // 100 + 33 + 10
      expect(ReglasAdivina.puntos(0, 20), ReglasAdivina.maximo); // la racha se topa en +50
      expect(ReglasAdivina.puntos(-50, 1), 200);
      expect(ReglasAdivina.puntos(99999, 1), 100);
    });

    test('el marcador sigue a la base y cuenta la mejor racha', () {
      final m = MarcadorAdivina();
      m.anotar(const ResultadoRespuesta(n: 1, correcta: true, puntos: 190, racha: 1, totalPuntos: 190));
      m.anotar(const ResultadoRespuesta(n: 2, correcta: true, puntos: 150, racha: 2, totalPuntos: 340));
      m.anotar(const ResultadoRespuesta(n: 3, correcta: false, racha: 0, totalPuntos: 340));
      expect((m.puntos, m.aciertos, m.racha, m.mejorRacha, m.respondidas), (340, 2, 0, 2, 3));
      expect(MarcadorAdivina.frase(10, 10), '¡Oído perfecto!');
      expect(MarcadorAdivina.frase(0, 10), contains('revancha'));
    });

    test('textoQueda', () {
      final a = DateTime(2026, 12, 10, 12);
      expect(textoQueda(a.add(const Duration(days: 3, hours: 1)), ahora: a), 'Quedan 3 días');
      expect(textoQueda(a.add(const Duration(hours: 5)), ahora: a), 'Quedan 5 horas');
      expect(textoQueda(a.add(const Duration(minutes: 5)), ahora: a), 'Termina pronto');
      expect(textoQueda(a.subtract(const Duration(minutes: 5)), ahora: a), 'Terminó');
    });
  });

  group('modelos', () {
    test('partida, turno y opciones desde la base', () {
      final p = PartidaAdivina.desde({
        'id': 3, 'modo': 'duelo', 'fuente': 'genero', 'genero': 'rock', 'genero_nombre': 'Rock', 'total': 10,
        'creador': {'usuario': 'ana', 'nombre': 'Ana', 'yo': true}, 'rival': {'usuario': 'beto', 'nombre': 'Beto'},
        'yo': {'puntos': 300, 'aciertos': 2, 'respondidas': 3, 'terminado': false}, 'resultado': null, 'abierta': true,
      })!;
      expect(p.titulo, 'Duelo con Beto');
      expect(p.fuenteTexto, 'Rock');
      expect(p.porJugar, isTrue);
      final t = TurnoAdivina.desde({'fin': false, 'n': 2, 'total': 10, 'pista': JuegosFalsos.cancion(1), 'inicio': 33})!;
      expect(t.fin, isFalse);
      expect(t.pregunta!.inicio, 33);
      expect(t.pregunta!.fragmento, const Duration(seconds: 5));
      expect(TurnoAdivina.desde({'fin': true, 'partida': {'id': 3}})!.fin, isTrue);
      final o = OpcionesAdivina.desde({'n': 2, 'opciones': [{'titulo': 'A', 'artista': 'B'}], 'restante_ms': 9000})!;
      expect(o.opciones.single.texto, 'A — B');
      expect(o.restante, const Duration(seconds: 9));
    });

    test('una persona anónima no enseña nada', () {
      final p = PersonaJuego.desde({'anonimo': true, 'nombre': 'Un oyente de Caudal', 'id': null});
      expect(p.visible, 'Un oyente de Caudal');
      expect(PersonaJuego.desde({'usuario': 'beto'}).visible, '@beto');
    });

    test('duelos: porcentajes solo tras votar y cuántos faltan', () {
      final f = JuegosFalsos();
      var s = SemanaDuelos.desde(f.duelos())!;
      expect(s.porVotar, 4);
      expect(s.cruces.first.conResultado, isFalse);
      f.votos[1] = 0;
      s = SemanaDuelos.desde(f.duelos())!;
      expect(s.porVotar, 3);
      expect((s.cruces.first.pctA, s.cruces.first.pctB), (75, 25));
      expect(s.deRonda(1).length, 4);
      expect(nombreRonda(3), 'Final');
      expect(CancionJuego.desde(JuegosFalsos.cancion(1))!.inicioFragmento, 60);
    });

    test('retos: lo del teléfono adelanta la barra pero no la confirma', () {
      final s = SemanaRetos.desde(JuegosFalsos().retos())!.conLocal({'generos': 5, 'dias': 2});
      final g = s.retos.firstWhere((r) => r.clave == 'generos');
      expect(g.mostrado, 5);
      expect(g.porConfirmar, isTrue);
      expect(g.hecho, isFalse);
      final d = s.retos.firstWhere((r) => r.clave == 'dias');
      expect(d.mostrado, 5); // hecho en la base: siempre lleno
      expect(s.hechos, 1);
      expect(s.completa, isFalse);
    });

    test('mensajes de error de la base', () {
      expect(mensajeErrorJuegoHttp(400, '{"code":"P0001","message":"Ya votaste en este duelo."}'), 'Ya votaste en este duelo.');
      expect(mensajeErrorJuegoHttp(404, '{"code":"PGRST202","message":"Could not find the function"}'), contains('todavía no están activos'));
      expect(mensajeErrorJuegoHttp(0, ''), contains('internet'));
    });
  });

  group('progreso local de los retos', () {
    final lunes = DateTime(2026, 12, 7);
    test('cuenta géneros, artistas nuevos, disco, días y canciones de la semana', () {
      final h = [
        esc('queen000001', 'Queen', lunes.subtract(const Duration(days: 10))), // de antes: Queen no es nuevo
        esc('aaaaaaaaaa1', 'Soda Stereo', lunes.add(const Duration(hours: 3))),
        esc('aaaaaaaaaa2', 'Queen', lunes.add(const Duration(days: 1))),
        esc('aaaaaaaaaa3', 'Bad Bunny', lunes.add(const Duration(days: 1, hours: 2))),
        esc('aaaaaaaaaa4', 'Celia Cruz', lunes.add(const Duration(days: 2))),
        esc('aaaaaaaaaa4', 'Celia Cruz', lunes.add(const Duration(days: 2, hours: 1))), // la misma otra vez
        for (var i = 0; i < 5; i++)
          esc('disco00000$i', 'Los Ejemplo', lunes.add(const Duration(days: 3)), album: {'id': 'MPRE1', 'nombre': 'El disco'}),
        esc('fuera000001', 'Taylor Swift', lunes.add(const Duration(days: 7, hours: 1))), // la semana siguiente
      ];
      final p = progresoLocalRetos(h, lunes);
      expect(p['generos'], 3); // rock, urbano, salsa
      expect(p['artistas_nuevos'], 4); // Soda, Bad Bunny, Celia, Los Ejemplo
      expect(p['disco'], 5);
      expect(p['dias'], 4);
      expect(p['canciones'], 9);
    });

    test('sin escuchas: todo en cero', () {
      expect(progresoLocalRetos(const [], lunes).values.every((v) => v == 0), isTrue);
    });
  });

  group('el fragmento no delata la canción', () {
    test('suena en un motor aparte: solo viaja el id del video y la música de antes solo se pausa y vuelve', () async {
      final motor = MotorFalso();
      final principal = <String>[]; // todo lo que se le pide al reproductor de Caudal
      final pedidos = <String>[];
      var sonaba = true;
      final f = FragmentoAparte(
        resolver: (vid) async {
          pedidos.add(vid);
          return Fuente(url: 'https://audio.test/$vid', videoId: vid);
        },
        crearMotor: () => motor,
        musicaSonando: () => sonaba,
        pausarMusica: () async {
          principal.add('pausar');
          sonaba = false;
        },
        reanudarMusica: () async => principal.add('reanudar'),
      );
      final pista = CancionJuego.desde(JuegosFalsos.cancion(3))!.comoPista();
      var empezo = false;
      final ok = await f.sonar(pista, 42, const Duration(milliseconds: 250), alEmpezar: () => empezo = true);
      expect(ok, isTrue);
      expect(empezo, isTrue);
      // al motor aparte solo le llega el enlace de sonido (sin título, artista ni carátula)
      expect(pedidos, ['vid00000003']);
      expect(motor.abiertos.single.$1.url, 'https://audio.test/vid00000003');
      expect(motor.abiertos.single.$2, const Duration(seconds: 42));
      expect(motor.sonando, isFalse, reason: 'se calla solo al terminar el fragmento');
      // segunda pregunta: no vuelve a tocar la música de antes
      await f.sonar(CancionJuego.desde(JuegosFalsos.cancion(4))!.comoPista(), 0, const Duration(milliseconds: 150));
      f.parar();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // el reproductor principal (el que alimenta la notificación, la pantalla de bloqueo, el historial,
      // «Escuchando ahora», los logros y los retos) nunca recibió la canción: solo pausa y reanuda
      expect(principal, ['pausar', 'reanudar']);
      expect(motor.cerrado, isTrue);
    });

    test('si no había música, al salir no la enciende', () async {
      final principal = <String>[];
      final f = FragmentoAparte(
        resolver: (vid) async => Fuente(url: 'x', videoId: vid),
        crearMotor: MotorFalso.new,
        musicaSonando: () => false,
        pausarMusica: () async => principal.add('pausar'),
        reanudarMusica: () async => principal.add('reanudar'),
      );
      await f.sonar(JuegosFalsos.cancion(1), 0, const Duration(milliseconds: 100));
      f.parar();
      expect(principal, isEmpty);
    });

    test('sin red: dice que no sonó y no se queda colgado', () async {
      final f = FragmentoAparte(
        resolver: (vid) async => throw Exception('sin internet'),
        crearMotor: MotorFalso.new,
        musicaSonando: () => false,
        pausarMusica: () async {},
        reanudarMusica: () async {},
      );
      expect(await f.sonar(JuegosFalsos.cancion(1), 0, const Duration(seconds: 1)), isFalse);
    });
  });

  group('pantallas', () {
    testWidgets('Jugar: las tres puertas con lo pendiente y las insignias', (t) async {
      final f = JuegosFalsos();
      await t.pumpWidget(MaterialApp(home: JugarPagina(api: JuegosApi(f.llamar), fragmento: FragmentoFalso())));
      await esperar(t);
      expect(find.text('Adivina la canción'), findsOneWidget);
      expect(find.text('Duelos de canciones'), findsOneWidget);
      expect(find.text('Retos de escucha'), findsOneWidget);
      expect(find.text('2 partidas esperan tu turno'), findsOneWidget);
      expect(find.textContaining('Cuartos de final'), findsOneWidget);
      expect(find.text('1 de 4 retos de esta semana'), findsOneWidget);
      expect(find.text('Rayo'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Adivina: salón con lo que espera, ranking con anónimos y partida entera', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = JuegosFalsos();
      final frag = FragmentoFalso();
      await t.pumpWidget(MaterialApp(home: AdivinaPagina(api: JuegosApi(f.llamar), fragmento: frag,
          amigos: () async => [(id: 'b', nombre: 'Beto', foto: '', detalle: '@beto')], grupos: () async => [])));
      await esperar(t);
      expect(find.text('Beto te reta'), findsOneWidget);
      expect(find.text('Rechazar'), findsOneWidget);
      expect(find.text('Un oyente de Caudal'), findsOneWidget);
      expect(find.text('Yo (tú)'), findsOneWidget);

      await t.tap(find.text('Jugar solo'));
      await esperar(t);
      // pregunta 1: sonó el fragmento de 5 s desde su segundo y salen las opciones
      expect(frag.sonados.first.$2, 40);
      expect(frag.sonados.first.$3, const Duration(seconds: 5));
      expect(find.text('¿Cuál suena?'), findsOneWidget);
      expect(find.text('Opción 0'), findsOneWidget);
      expect(find.text('Tema 1'), findsNothing); // la respuesta no se enseña antes de responder
      await t.tap(find.text('Opción 2'));
      await esperar(t);
      expect(find.textContaining('¡Acertaste!'), findsOneWidget);
      expect(find.text('Tema 1'), findsOneWidget);
      await t.tap(find.text('Siguiente canción'));
      await esperar(t);
      await t.tap(find.text('Opción 1'));
      await esperar(t);
      expect(find.text('Era otra'), findsOneWidget);
      await t.tap(find.text('Siguiente canción'));
      await esperar(t);
      await t.tap(find.text('No sé'));
      await esperar(t);
      expect(find.text('Se acabó el tiempo'), findsOneWidget);
      await t.tap(find.text('Ver resultado'));
      await esperar(t);
      expect(find.text('Volver al salón'), findsOneWidget);
      expect(f.llamadas.where((x) => x == 'adivina_responder').length, 3);
      await t.pumpWidget(const SizedBox());
      expect(frag.parados, greaterThanOrEqualTo(1));
      expect(t.takeException(), isNull);
    });

    testWidgets('Adivina: el tiempo se acaba solo', (t) async {
      final f = JuegosFalsos();
      final p = PartidaAdivina.desde(f.partida())!;
      await t.pumpWidget(MaterialApp(home: AdivinaJuegoPagina(partida: p, api: JuegosApi(f.llamar), fragmento: FragmentoFalso())));
      await esperar(t);
      expect(find.text('¿Cuál suena?'), findsOneWidget);
      await t.pump(const Duration(seconds: 16));
      await esperar(t);
      expect(find.text('Se acabó el tiempo'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Duelos: escuchar, votar y ver el porcentaje; proponer', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = JuegosFalsos();
      final frag = FragmentoFalso();
      await t.pumpWidget(MaterialApp(home: DuelosPagina(api: JuegosApi(f.llamar), fragmento: frag,
          elegir: (_) async => {'video_id': 'nuevo000001', 'titulo': 'Mi favorita', 'artista': 'Yo'})));
      await esperar(t);
      expect(find.text('Cuartos de final'), findsWidgets);
      expect(find.text('Votar'), findsNWidgets(8));
      expect(find.text('75 %'), findsNothing);
      await t.tap(find.byTooltip('Escuchar un fragmento').first);
      await esperar(t);
      expect(frag.sonados.single.$3, const Duration(seconds: 15));
      await t.tap(find.text('Votar').first);
      await esperar(t);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('75 %'), findsOneWidget);
      expect(find.text('25 %'), findsOneWidget);
      expect(find.text('Votar'), findsNWidgets(6));
      expect(find.text('Tema 9'), findsOneWidget); // campeona anterior
      await t.tap(find.text('Proponer una canción'));
      await esperar(t);
      expect(find.text('Mi favorita'), findsOneWidget);
      expect(find.text('Tu propuesta'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      expect(t.takeException(), isNull);
    });

    testWidgets('Retos: barras, hechos y lo que falta confirmar', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final lunes = DateTime(2026, 12, 7);
      final f = JuegosFalsos();
      await t.pumpWidget(MaterialApp(home: RetosEscuchaPagina(
        api: JuegosApi(f.llamar),
        ahora: lunes.add(const Duration(days: 3)),
        historial: (_) async => [
          for (final (i, a) in ['Soda Stereo', 'Bad Bunny', 'Celia Cruz', 'Taylor Swift', 'Grupo 5'].indexed)
            esc('aaaaaaaaaa$i', a, lunes.add(Duration(hours: i + 1))),
        ],
      )));
      await esperar(t);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Explorador de géneros'), findsOneWidget);
      expect(find.text('5 de 5'), findsNWidgets(2)); // géneros (por confirmar) y días (hecho)
      expect(find.text('Casi tuyo'), findsOneWidget);
      expect(find.text('0 de 1'), findsOneWidget);
      expect(find.text('1/4'), findsOneWidget);
      expect(find.text('2 semanas completas'), findsOneWidget, reason: 'cuenta las semanas completas');
      expect(t.takeException(), isNull);
    });
  });
}
