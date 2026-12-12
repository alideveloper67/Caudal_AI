import 'dart:async';

import 'package:caudal/nucleo/coleccion.dart' show Json;
import 'package:caudal/nucleo/dedicatorias.dart' show ControlFragmento;
import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/nucleo/social.dart' show CancionFav;
import 'package:caudal/ui/paginas/historias_ui.dart';
import 'package:caudal/ui/paginas/notas_fila.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart' show BotonMeGusta;
import 'package:caudal/ui/tema.dart';
import 'package:flutter/gestures.dart' show HitTestResult;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _cancion = {'video_id': 'abc123', 'titulo': 'Canción', 'artista': 'Artista', 'miniatura': ''};

Map<String, dynamic> _historia(int id,
        {bool mia = false, bool vista = false, int inicio = 30, String texto = '', String? emoji, List letra = const []}) =>
    {
      'id': id,
      'cancion': {..._cancion, 'video_id': 'vid$id', 'titulo': 'Canción $id'},
      'inicio': inicio,
      'largo': 15,
      'texto': texto,
      'emoji': emoji,
      'estilo': 'aurora',
      'letra': letra,
      'creado': DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 22)).toUtc().toIso8601String(),
      'es_mia': mia,
      'vista': vista,
      if (mia) 'vistas': 4,
    };

Map<String, dynamic> _grupo(String usuario, List historias, {bool mio = false}) => {
      'usuario': usuario,
      'nombre': usuario[0].toUpperCase() + usuario.substring(1),
      'foto_url': '',
      'user_id': 'id_$usuario',
      'marco': 'ninguno',
      'es_mio': mio,
      'historias': historias,
    };

/// Una API de mentira que anota lo que se le pide.
class _ApiFalsa {
  final llamadas = <(String, Map<String, dynamic>)>[];
  final respuestas = <String, Object?>{};
  final fallos = <String, Object>{};

  late final api = HistoriasApi((nombre, p) async {
    llamadas.add((nombre, p));
    final f = fallos[nombre];
    if (f != null) throw f;
    return respuestas[nombre];
  });

  List<Map<String, dynamic>> de(String nombre) => [for (final l in llamadas) if (l.$1 == nombre) l.$2];
}

/// Un reproductor de mentira para el sonido de las historias.
class _ReproductorFalso {
  Json? actual;
  bool sonando = false;
  bool cargando = false;
  Duration duracion = const Duration(minutes: 4);
  final buscadas = <Duration>[];
  int pausas = 0;
  int reanudadas = 0;
  final devueltas = <(Object, bool)>[];
  bool enLaTele = false;

  late final control = ControlHistoria(
    fragmento: ControlFragmento(
      actual: () => actual,
      sonando: () => sonando,
      duracion: () => duracion,
      reproducir: (p) async {
        actual = p;
        sonando = true;
      },
      buscar: (d) async => buscadas.add(d),
      pausar: () async {
        pausas++;
        sonando = false;
      },
    ),
    ocupado: () => sonando || cargando,
    reanudar: () async {
      reanudadas++;
      sonando = true;
    },
    tomarCola: () => actual == null ? null : {'antes': actual},
    devolverCola: (foto, seguir) async {
      devueltas.add((foto, seguir));
      actual = (foto as Map)['antes'] as Json;
      sonando = seguir;
    },
    disponible: () => !enLaTele,
  );
}

Widget _app(Widget hijo, {Size? tam}) => MaterialApp(
      theme: temaCaudal().copyWith(splashFactory: InkRipple.splashFactory),
      home: MediaQuery(
        data: MediaQueryData(size: tam ?? const Size(412, 915), disableAnimations: true),
        child: hijo,
      ),
    );

void main() {
  group('modelos', () {
    test('una historia se lee tolerante a datos raros', () {
      final h = Historia.desde({
        ..._historia(1, letra: [
          [9000, 'tercera'],
          [0, 'primera'],
          [99999, 'muy tarde'],
          [500, '   '],
          'basura',
          ['x', 'segunda'],
        ]),
        'emoji': '💩',
        'estilo': 'RARO',
        'inicio': 99999,
      })!;
      expect(h.emoji, isNull, reason: 'un emoji fuera de la lista no se usa');
      expect(h.estilo, 'portada');
      expect(h.inicio, PaletaHistorias.maxInicio);
      expect(h.letra.map((l) => l.$2), ['primera', 'segunda', 'tercera', 'muy tarde']);
      expect(h.letra.last.$1, 15000, reason: 'nada pasa del final del fragmento');
      expect(h.vistas, isNull, reason: 'a quien no es dueño no le llega el número');
      expect(Historia.desde(_historia(2, mia: true))!.vista, isTrue, reason: 'lo mío cuenta como visto');
      expect(Historia.desde(_historia(2, mia: true))!.vistas, 4);
      expect(Historia.desde({'id': 3, 'cancion': {'titulo': 'sin video'}}), isNull);
      expect(Historia.desde('nada'), isNull);
    });

    test('un grupo deja fuera lo caducado y sabe por dónde empezar', () {
      final g = GrupoHistorias.desde(_grupo('ana', [
        _historia(1, vista: true),
        {..._historia(2), 'vence': DateTime.now().subtract(const Duration(minutes: 1)).toUtc().toIso8601String()},
        _historia(3),
        _historia(4),
      ]))!;
      expect(g.historias.map((h) => h.id), [1, 3, 4]);
      expect(g.sinVer, 2);
      expect(g.haySinVer, isTrue);
      expect(g.primeraSinVer, 1);
      expect(g.conVista(3).conVista(4).haySinVer, isFalse);
      expect(g.conVista(3).conVista(4).primeraSinVer, 0, reason: 'todo visto: desde la primera');
      expect(g.sin(1).historias.length, 2);
    });

    test('la letra del tramo: la línea que sonaba entra en 0 y el resto con su tiempo', () {
      final lineas = [
        (10000, 'muy vieja'),
        (55000, 'la que sonaba'),
        (61000, 'dentro uno'),
        (70000, '  dentro   dos '),
        (75000, 'justo al final'),
        (80000, 'fuera'),
      ];
      final t = letraDelTramo(lineas, 60);
      expect(t, [(0, 'la que sonaba'), (1000, 'dentro uno'), (10000, 'dentro dos')],
          reason: 'la de 75 s ya cae fuera de los 15 s');
      expect(letraDelTramo(lineas, 20), isEmpty, reason: 'una línea de hace 10 s ya no se está cantando');
      final muchas = [for (var i = 0; i < 30; i++) (i * 500, 'línea $i')];
      expect(letraDelTramo(muchas, 0).length, PaletaHistorias.maxLineas);
      expect(lineaActiva(t, 0), 0);
      expect(lineaActiva(t, 1500), 1);
      expect(lineaActiva(t, 14000), 2);
      expect(lineaActiva(const [(2000, 'x')], 500), -1);
    });

    test('el inicio sugerido busca el estribillo y no se pasa del final', () {
      expect(inicioSugerido(0, const []), 0);
      expect(inicioSugerido(180, const []), 60);
      expect(inicioSugerido(180, const [(55000, 'a'), (66000, 'b')]), 55, reason: 'se pega a una línea cercana');
      expect(inicioSugerido(3000, const []), PaletaHistorias.maxInicio);
      expect(inicioSugerido(30, const []), 10);
    });

    test('visto por: frases claras', () {
      final v = VistasHistoria.desde({
        'total': 5,
        'sin_nombre': 3,
        'personas': [
          {'usuario': 'beto', 'nombre': 'Beto', 'creado': DateTime.now().toUtc().toIso8601String()},
          {'nombre': 'sin usuario'},
        ],
      })!;
      expect(v.resumen, 'La vieron 5 personas');
      expect(v.personas.length, 1);
      expect(v.notaSinNombre, contains('3 personas más'));
      expect(const VistasHistoria().resumen, 'Nadie la ha visto todavía');
      expect(const VistasHistoria(total: 1).resumen, 'La vio 1 persona');
    });

    test('la respuesta del chat se reconoce y se limpia', () {
      final p = {..._cancion, 'clave': 'yt:abc123', 'historia': {'id': 4, 'inicio': 45, 'texto': 'hola'}};
      expect(RespuestaHistoria.es(p), isTrue);
      expect(RespuestaHistoria.es({..._cancion}), isFalse);
      expect(RespuestaHistoria.inicio(p), 45);
      expect(RespuestaHistoria.texto(p), 'hola');
      expect(RespuestaHistoria.pistaLimpia(p).containsKey('historia'), isFalse);
    });

    test('textos limpios', () {
      expect(PaletaHistorias.limpiarTexto('  hola \n  mundo  '), 'hola mundo');
      expect(PaletaHistorias.limpiarTexto('x' * 200).length, PaletaHistorias.maxTexto);
      expect(PaletaHistorias.limpiarRespuesta('a\r\n\n\n\nb'), 'a\n\nb');
    });
  });

  group('orden del visor', () {
    List<GrupoHistorias> grupos() => [
          GrupoHistorias.desde(_grupo('ana', [_historia(1, vista: true), _historia(2), _historia(3)]))!,
          GrupoHistorias.desde(_grupo('nadie', []))!,
          GrupoHistorias.desde(_grupo('beto', [_historia(4), _historia(5)]))!,
        ];

    test('empieza en la primera sin ver y pasa de persona en persona', () {
      final s = SecuenciaHistorias(grupos());
      expect(s.grupos.length, 2, reason: 'quien no tiene historias no entra');
      expect(s.actual.id, 2);
      expect(s.siguiente(), isTrue);
      expect(s.actual.id, 3);
      expect(s.siguiente(), isTrue);
      expect(s.actual.id, 4);
      expect(s.actualGrupo.usuario, 'beto');
      expect(s.anterior(), isTrue);
      expect(s.actual.id, 3, reason: 'atrás vuelve a la última de la persona anterior');
      s.siguiente();
      s.siguiente();
      expect(s.siguiente(), isFalse, reason: 'al acabar todas se cierra');
    });

    test('saltar de persona, marcar vistas y borrar', () {
      final s = SecuenciaHistorias(grupos(), grupo: 2);
      expect(s.actualGrupo.usuario, 'beto');
      expect(s.anteriorPersona(), isTrue);
      expect(s.actual.id, 2);
      s.marcarVista();
      expect(s.actualGrupo.sinVer, 1);
      expect(s.quitarActual(), isTrue);
      expect(s.actualGrupo.historias.map((h) => h.id), [1, 3]);
      final sola = SecuenciaHistorias([GrupoHistorias.desde(_grupo('eva', [_historia(9)]))!]);
      expect(sola.quitarActual(), isFalse, reason: 'sin nada que ver, el visor se cierra');
      expect(SecuenciaHistorias(const []).vacia, isTrue);
    });
  });

  group('API', () {
    test('publicar manda todo limpio', () async {
      final f = _ApiFalsa()..respuestas['publicar_historia'] = _historia(7, mia: true);
      final h = await f.api.publicar(
        cancion: const CancionFav(videoId: 'abc123', titulo: 'Canción', artista: 'Artista'),
        inicio: 9999,
        texto: '  hola   ',
        emoji: '💩',
        estilo: 'SAKURA',
        letra: [for (var i = 0; i < 40; i++) (i * 100, 'l$i')],
      );
      expect(h?.id, 7);
      final p = f.de('publicar_historia').single;
      expect(p['p_inicio'], PaletaHistorias.maxInicio);
      expect(p['p_texto'], 'hola');
      expect(p['p_emoji'], isNull);
      expect(p['p_estilo'], 'sakura');
      expect((p['p_letra'] as List).length, PaletaHistorias.maxLineas);
      expect((p['p_cancion'] as Map)['video_id'], 'abc123');
    });

    test('la duración: 15 no se manda (servidor viejo), las demás sí; se leen hasta 60 s', () async {
      final f = _ApiFalsa()..respuestas['publicar_historia'] = _historia(7, mia: true);
      const c = CancionFav(videoId: 'abc123', titulo: 'Canción', artista: 'Artista');
      await f.api.publicar(cancion: c, inicio: 0);
      expect(f.de('publicar_historia').last.containsKey('p_largo'), isFalse);
      await f.api.publicar(cancion: c, inicio: 0, largo: 30);
      expect(f.de('publicar_historia').last['p_largo'], 30);
      await f.api.publicar(cancion: c, inicio: 0, largo: 44);
      expect(f.de('publicar_historia').last['p_largo'], 30, reason: 'la más cercana de las que se ofrecen');
      expect(Historia.desde({..._historia(1), 'largo': 60})!.largo, const Duration(seconds: 60));
      expect(Historia.desde({..._historia(1), 'largo': 500})!.largo, const Duration(seconds: 60));
      expect(Historia.desde({..._historia(1), 'largo': 2})!.largo, const Duration(seconds: 5));
      expect(letraDelTramo([(10000, 'a'), (40000, 'b'), (80000, 'c')], 5, largo: const Duration(seconds: 60)),
          [(5000, 'a'), (35000, 'b')]);
    });

    test('leer sin el servidor actualizado no rompe nada; sin red, sí avisa', () async {
      final f = _ApiFalsa()..fallos['historias_amigos'] = ErrorNube('no existe la función');
      expect(await f.api.amigos(), isEmpty);
      f.fallos['historias_de'] = ErrorNube('x');
      expect(await f.api.de('@Ana'), isNull);
      expect(f.de('historias_de').single['p_usuario'], 'ana');
      f.fallos['historias_amigos'] = SinConexion();
      expect(f.api.amigos(), throwsA(isA<SinConexion>()));
      f.fallos['ver_historia'] = SinConexion();
      await f.api.ver(3); // nunca lanza
    });

    test('la fila deja fuera a quien no tiene historias vigentes', () async {
      final f = _ApiFalsa()
        ..respuestas['historias_amigos'] = [
          _grupo('yo', [_historia(1, mia: true)], mio: true),
          _grupo('ana', []),
          _grupo('beto', [_historia(2)]),
        ];
      final g = await f.api.amigos();
      expect(g.map((x) => x.usuario), ['yo', 'beto']);
      expect(g.first.esMio, isTrue);
    });

    test('responder devuelve el chat y manda el texto limpio', () async {
      final f = _ApiFalsa()..respuestas['responder_historia'] = {'chat': 'c1', 'mensaje': 9};
      expect(await f.api.responder(4, '  🔥  '), 'c1');
      expect(f.de('responder_historia').single, {'p_id': 4, 'p_texto': '🔥'});
    });
  });

  group('sonido del fragmento', () {
    final h = Historia.desde(_historia(1, inicio: 42))!;

    test('pausa lo que sonaba, suena el fragmento en su segundo y al cerrar devuelve la cola sonando', () async {
      final r = _ReproductorFalso()
        ..actual = {'clave': 'yt:antes'}
        ..sonando = true;
      final s = SonidoHistorias(r.control, paso: const Duration(milliseconds: 1));
      await s.abrir();
      expect(r.pausas, 1, reason: 'lo que sonaba se pausa al abrir');
      expect(s.sonaba, isTrue);
      expect(await s.sonar(h), isTrue);
      expect(r.actual?['video_id'], 'vid1');
      expect(r.buscadas.single, const Duration(seconds: 42));
      await s.pausar();
      expect(r.sonando, isFalse);
      await s.reanudar();
      expect(r.sonando, isTrue);
      await s.cerrar();
      expect(r.devueltas.single.$2, isTrue, reason: 'sonaba: vuelve a sonar');
      expect(r.actual?['clave'], 'yt:antes');
    });

    test('si el primer salto se pierde (la canción aún cargaba), lo repite hasta quedar en su segundo', () async {
      var actual = <String, dynamic>{};
      var sonando = false;
      var pos = Duration.zero;
      var dur = const Duration(seconds: 30); // la duración de la canción ANTERIOR (aún no llegó la nueva)
      final saltos = <Duration>[];
      final control = ControlHistoria(
        fragmento: ControlFragmento(
          actual: () => actual,
          sonando: () => sonando,
          duracion: () => dur,
          posicion: () => pos,
          reproducir: (p) async {
            actual = p;
            sonando = true;
            // la duración de verdad llega un poco después
            unawaited(Future<void>.delayed(const Duration(milliseconds: 4), () => dur = const Duration(minutes: 3)));
          },
          buscar: (d) async {
            saltos.add(d);
            // los dos primeros saltos los ignora el motor; luego ya obedece
            if (saltos.length >= 3) pos = d;
          },
          pausar: () async => sonando = false,
        ),
        ocupado: () => sonando,
        reanudar: () async => sonando = true,
        tomarCola: () => null,
        devolverCola: (_, _) async {},
      );
      final s = SonidoHistorias(control, paso: const Duration(milliseconds: 1));
      await s.abrir();
      expect(await s.sonar(Historia.desde(_historia(1, inicio: 42))!), isTrue);
      expect(pos, const Duration(seconds: 42), reason: 'suena desde donde se eligió, no desde el principio');
      expect(saltos.length, 3);
      await s.cerrar();
    });

    test('si no sonaba nada, el fragmento queda en pausa al cerrar', () async {
      final r = _ReproductorFalso();
      final s = SonidoHistorias(r.control, paso: const Duration(milliseconds: 1));
      await s.abrir();
      await s.sonar(h);
      await s.cerrar();
      expect(r.devueltas, isEmpty);
      expect(r.sonando, isFalse);
    });

    test('si había algo en pausa, vuelve en pausa', () async {
      final r = _ReproductorFalso()..actual = {'clave': 'yt:antes'};
      final s = SonidoHistorias(r.control, paso: const Duration(milliseconds: 1));
      await s.abrir();
      await s.sonar(h);
      await s.cerrar();
      expect(r.devueltas.single.$2, isFalse);
      expect(r.sonando, isFalse);
    });

    test('si la persona puso otra cosa, no se toca', () async {
      final r = _ReproductorFalso()
        ..actual = {'clave': 'yt:antes'}
        ..sonando = true;
      final s = SonidoHistorias(r.control, paso: const Duration(milliseconds: 1));
      await s.abrir();
      await s.sonar(h);
      r.actual = {'clave': 'yt:otra'};
      await s.cerrar();
      expect(r.devueltas, isEmpty);
      expect(r.actual?['clave'], 'yt:otra');
      expect(r.sonando, isTrue);
    });

    test('abrir y cerrar sin que suene ninguna: lo de antes sigue', () async {
      final r = _ReproductorFalso()
        ..actual = {'clave': 'yt:antes'}
        ..sonando = true;
      final s = SonidoHistorias(r.control, paso: const Duration(milliseconds: 1));
      await s.abrir();
      await s.cerrar();
      expect(r.reanudadas, 1);
      expect(r.sonando, isTrue);
    });

    test('sonando en la tele no se toca nada', () async {
      final r = _ReproductorFalso()
        ..actual = {'clave': 'yt:antes'}
        ..sonando = true
        ..enLaTele = true;
      final s = SonidoHistorias(r.control, paso: const Duration(milliseconds: 1));
      await s.abrir();
      expect(r.pausas, 0);
      expect(await s.sonar(h), isFalse);
      expect(r.actual?['clave'], 'yt:antes');
      await s.cerrar();
    });

    test('si no llega a sonar a tiempo, se rinde sin colgarse', () async {
      final r = _ReproductorFalso();
      final control = ControlHistoria(
        fragmento: ControlFragmento(
          actual: () => null,
          sonando: () => false,
          duracion: () => Duration.zero,
          reproducir: (_) async {},
          buscar: (_) async {},
          pausar: () async {},
        ),
        ocupado: () => false,
        reanudar: () async {},
        tomarCola: () => null,
        devolverCola: (_, _) async {},
      );
      final s = SonidoHistorias(control, paso: const Duration(milliseconds: 1), esperaMaxima: const Duration(milliseconds: 20));
      await s.abrir();
      expect(await s.sonar(h), isFalse);
      await s.cerrar();
      expect(r.devueltas, isEmpty);
    });
  });

  group('pantallas', () {
    List<GrupoHistorias> grupos() => [
          GrupoHistorias.desde(_grupo('ana', [
            _historia(1, texto: 'Esta me encanta', emoji: '🔥', letra: [
              [0, 'Primera línea'],
              [6000, 'Segunda línea'],
            ]),
            _historia(2, texto: 'La segunda'),
          ]))!,
          GrupoHistorias.desde(_grupo('beto', [_historia(3, texto: 'La de Beto')]))!,
        ];

    testWidgets('el visor pasa con un toque, se pausa al mantener y anota lo visto', (t) async {
      final f = _ApiFalsa();
      final clave = GlobalKey<VisorHistoriasState>();
      await t.pumpWidget(_app(VisorHistorias(
          key: clave, grupos: grupos(), api: f.api, conSonido: false, conPaleta: false, puedeResponder: (_) => true)));
      await t.pump();
      await t.pump();
      expect(find.text('Ana'), findsOneWidget);
      expect(find.text('Esta me encanta'), findsOneWidget);
      expect(find.text('Primera línea'), findsOneWidget);
      expect(find.text('Responder a Ana…'), findsOneWidget);
      expect(find.text('🔥'), findsWidgets);
      expect(find.byType(BarrasProgreso), findsOneWidget);
      expect(f.de('ver_historia').map((p) => p['p_id']), [1]);
      // a los 7 s ya suena la segunda línea
      await t.pump(const Duration(seconds: 7));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Segunda línea'), findsOneWidget);
      // mantener pulsado pausa
      final gesto = await t.startGesture(const Offset(250, 450));
      await t.pump(const Duration(milliseconds: 700));
      expect(clave.currentState!.pausado, isTrue);
      final antes = clave.currentState!.progreso.value;
      await t.pump(const Duration(seconds: 2));
      expect(clave.currentState!.progreso.value, antes, reason: 'en pausa no avanza');
      await gesto.up();
      await t.pump();
      expect(clave.currentState!.pausado, isFalse);
      // un toque a la derecha: la siguiente
      await t.tapAt(const Offset(330, 450));
      await t.pump();
      await t.pump();
      expect(find.text('La segunda'), findsOneWidget);
      // sola, al acabar el fragmento pasa a la siguiente persona
      await t.pump(const Duration(seconds: 16));
      await t.pump();
      expect(find.text('Beto'), findsOneWidget);
      expect(find.text('La de Beto'), findsOneWidget);
      expect(f.de('ver_historia').map((p) => p['p_id']), [1, 2, 3]);
      // un toque a la izquierda: vuelve
      await t.tapAt(const Offset(40, 450));
      await t.pump();
      await t.pump();
      expect(find.text('La segunda'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('responder con un mensaje llega por el chat; ya no hay emojis de reacción', (t) async {
      final f = _ApiFalsa()..respuestas['responder_historia'] = {'chat': 'c1'};
      await t.pumpWidget(_app(VisorHistorias(
          grupos: grupos(), api: f.api, conSonido: false, conPaleta: false, puedeResponder: (_) => true)));
      await t.pump();
      await t.pump();
      for (final e in PaletaHistorias.reacciones) {
        if (e == '🔥') continue; // el 🔥 es la pegatina de la propia historia
        expect(find.text(e), findsNothing, reason: 'sin fila de emojis');
      }
      await t.enterText(find.byType(TextField), 'Qué temazo');
      await t.tap(find.byTooltip('Enviar'));
      await t.pump();
      expect(f.de('responder_historia').single, {'p_id': 1, 'p_texto': 'Qué temazo'});
      expect(find.text('Enviado. A Ana le llega por el chat.'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(t.takeException(), isNull);
    });

    testWidgets('sin likes_respuestas.sql en el servidor no sale el corazón ni falla nada', (t) async {
      final f = _ApiFalsa()..fallos['likes_historia'] = const ErrorNube('El servidor de cuentas respondió un error (404).');
      await t.pumpWidget(_app(VisorHistorias(
          grupos: grupos(), api: f.api, conSonido: false, conPaleta: false, puedeResponder: (_) => true)));
      await t.pump();
      await t.pump();
      expect(f.de('likes_historia').map((p) => p['p_id']), [1]);
      expect(find.byType(BotonMeGusta), findsNothing);
      expect(find.text('Responder a Ana…'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    });

    testWidgets('me gusta a una historia: se marca, se quita y, si falla, vuelve como estaba', (t) async {
      final f = _ApiFalsa()
        ..respuestas['likes_historia'] = {'id': 1, 'es_mia': false, 'me_gusta': false}
        ..respuestas['me_gusta_historia'] = {'id': 1, 'es_mia': false, 'me_gusta': true};
      await t.pumpWidget(_app(VisorHistorias(
          grupos: grupos(), api: f.api, conSonido: false, conPaleta: false, puedeResponder: (_) => true)));
      await t.pump();
      await t.pump();
      expect(find.byTooltip('Me gusta'), findsOneWidget);
      await t.tap(find.byTooltip('Me gusta'));
      await t.pump();
      expect(f.de('me_gusta_historia').single, {'p_id': 1, 'p_si': true});
      expect(find.byTooltip('Quitar me gusta'), findsOneWidget);
      // ahora el servidor falla: el corazón vuelve a como estaba, sin avisos
      f.fallos['me_gusta_historia'] = const ErrorNube('Esa historia ya no está.');
      await t.tap(find.byTooltip('Quitar me gusta'));
      await t.pump();
      await t.pump();
      expect(f.de('me_gusta_historia').last, {'p_id': 1, 'p_si': false});
      expect(find.byTooltip('Quitar me gusta'), findsOneWidget);
      expect(find.text('Esa historia ya no está.'), findsNothing);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    });

    testWidgets('en las mías se ve cuántos me gusta y quién', (t) async {
      final f = _ApiFalsa()
        ..respuestas['likes_historia'] = {
          'id': 5, 'es_mia': true, 'me_gusta': false, 'total': 2,
          'personas': [
            {'usuario': 'beto', 'nombre': 'Beto'},
            {'usuario': 'dani', 'nombre': 'Dani'},
          ],
        };
      final mias = [GrupoHistorias.desde(_grupo('yo', [_historia(5, mia: true)], mio: true))!];
      await t.pumpWidget(_app(VisorHistorias(grupos: mias, api: f.api, conSonido: false, conPaleta: false)));
      await t.pump();
      await t.pump();
      expect(find.byType(BotonMeGusta), findsNothing, reason: 'a lo mío no se le da me gusta');
      expect(find.text('2'), findsOneWidget);
      await t.tap(find.text('2'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Le gustó a 2 personas'), findsOneWidget);
      expect(find.text('Dani'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('quien no es amigo no ve el cuadro de responder; las mías llevan «Visto por»', (t) async {
      final f = _ApiFalsa();
      await t.pumpWidget(_app(VisorHistorias(grupos: grupos(), api: f.api, conSonido: false, conPaleta: false)));
      await t.pump();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Canción 1 · Artista'), findsOneWidget);
      final mias = [GrupoHistorias.desde(_grupo('yo', [_historia(5, mia: true)], mio: true))!];
      f.respuestas['vistas_historia'] = {
        'total': 4,
        'sin_nombre': 2,
        'personas': [
          {'usuario': 'beto', 'nombre': 'Beto'},
          {'usuario': 'dani', 'nombre': 'Dani'},
        ],
      };
      await t.pumpWidget(_app(VisorHistorias(key: UniqueKey(), grupos: mias, api: f.api, conSonido: false, conPaleta: false)));
      await t.pump();
      expect(find.text('Tu historia'), findsOneWidget);
      expect(find.text('Visto por 4'), findsOneWidget);
      expect(f.de('ver_historia').where((p) => p['p_id'] == 5), isEmpty, reason: 'lo mío no se anota como visita');
      await t.tap(find.text('Visto por 4'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('La vieron 4 personas'), findsOneWidget);
      expect(find.text('Beto'), findsOneWidget);
      expect(find.textContaining('2 personas más'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('deslizar hacia abajo cierra y devuelve lo visto', (t) async {
      final f = _ApiFalsa();
      List<GrupoHistorias>? vuelta;
      await t.pumpWidget(_app(Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async => vuelta = await abrirHistorias(context, grupos: grupos(), api: f.api),
            child: const Text('abrir'),
          ),
        ),
      )));
      await t.tap(find.text('abrir'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('Esta me encanta'), findsOneWidget);
      await t.drag(find.byType(VisorHistorias), const Offset(0, 400));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byType(VisorHistorias), findsNothing);
      expect(vuelta, isNotNull);
      expect(vuelta!.first.historias.first.vista, isTrue);
      expect(t.takeException(), isNull);
    });

    testWidgets('la fila de notas suma las historias: aro en quien tiene sin ver y el «+» en la mía', (t) async {
      final f = _ApiFalsa();
      final grupos = [
        GrupoHistorias.desde(_grupo('yo', [_historia(1, mia: true)], mio: true))!,
        GrupoHistorias.desde(_grupo('carla', [_historia(2)]))!,
        GrupoHistorias.desde(_grupo('dani', [_historia(3, vista: true)]))!,
      ];
      await t.pumpWidget(_app(Scaffold(
          body: FilaNotas(notas: const [], historias: grupos, historiasApi: f.api, miNombre: 'yo'))));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('Carla'), findsOneWidget, reason: 'quien solo tiene historias también sale');
      expect(find.text('Dani'), findsOneWidget);
      final aros = t.widgetList<AroHistorias>(find.byType(AroHistorias)).toList();
      expect(aros.where((a) => a.hay).length, 3);
      expect(aros.where((a) => a.hay && a.sinVer).length, 1, reason: 'solo carla tiene algo sin ver');
      expect(find.byType(BotonNuevaHistoria), findsOneWidget);
      // la que falta por ver va antes que la ya vista
      expect(t.getTopLeft(find.text('Carla')).dx, lessThan(t.getTopLeft(find.text('Dani')).dx));
      expect(t.takeException(), isNull);
      // sin historias ni notas de amigos, la fila sigue sin ocupar lugar
      await t.pumpWidget(_app(const Scaffold(body: FilaNotas(notas: [], historias: []))));
      await t.pump();
      expect(find.text('Tu nota'), findsNothing);
    });

    testWidgets('el aro del perfil: con historias se ve y en el mío hay «+»', (t) async {
      final f = _ApiFalsa();
      final g = GrupoHistorias.desde(_grupo('ana', [_historia(1)]))!;
      await t.pumpWidget(_app(Scaffold(
        body: Center(
          child: HistoriasEnAvatar(usuario: 'ana', api: f.api, grupo: g, radio: 40, child: const CircleAvatar(radius: 40)),
        ),
      )));
      await t.pump();
      expect(t.widget<AroHistorias>(find.byType(AroHistorias)).hay, isTrue);
      expect(find.byType(BotonNuevaHistoria), findsNothing);
      await t.pumpWidget(_app(Scaffold(
        body: Center(
          child: HistoriasEnAvatar(
              key: UniqueKey(), usuario: 'yo', propio: true, api: f.api, grupo: const GrupoHistorias(persona: PersonaBreve(usuario: 'yo')),
              radio: 40, child: const CircleAvatar(radius: 40)),
        ),
      )));
      await t.pump();
      expect(t.widget<AroHistorias>(find.byType(AroHistorias)).hay, isFalse);
      expect(find.byType(BotonNuevaHistoria), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    // El fallo de la 2.11.0: el «+» se dibujaba fuera de los límites de su Stack y el toque no le
    // llegaba (en el celular «le doy al + y no pasa nada»).
    bool llegaElToque(WidgetTester t, Finder f) {
      final res = HitTestResult();
      WidgetsBinding.instance.hitTestInView(res, t.getCenter(f), t.view.viewId);
      final ro = t.renderObject(f);
      return res.path.any((e) => e.target == ro);
    }

    for (final hay in [false, true]) {
      testWidgets('el «+» de la foto del perfil recibe el toque (${hay ? 'con' : 'sin'} historias)', (t) async {
        final f = _ApiFalsa();
        final g = GrupoHistorias(
            persona: const PersonaBreve(usuario: 'yo'),
            esMio: true,
            historias: [if (hay) Historia.desde(_historia(1, mia: true))!]);
        await t.pumpWidget(_app(Scaffold(
          body: Center(
            child: HistoriasEnAvatar(usuario: 'yo', propio: true, api: f.api, grupo: g, radio: 58,
                child: const CircleAvatar(radius: 58)),
          ),
        )));
        await t.pump();
        expect(llegaElToque(t, find.byType(BotonNuevaHistoria)), isTrue);
        expect(t.getSize(find.byType(BotonNuevaHistoria)).width, greaterThanOrEqualTo(40), reason: 'fácil de tocar');
      });
    }

    testWidgets('el «+» de la fila de notas recibe el toque', (t) async {
      final f = _ApiFalsa();
      await t.pumpWidget(_app(Scaffold(
          body: FilaNotas(notas: const [], historias: const [], historiasApi: f.api, miNombre: 'yo', mostrarVacia: true))));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byType(BotonNuevaHistoria), findsOneWidget);
      expect(llegaElToque(t, find.byType(BotonNuevaHistoria)), isTrue);
      expect(t.takeException(), isNull);
    });

    for (final tam in [const Size(320, 640), const Size(412, 915)]) {
      testWidgets('el creador nuevo se ve sin desbordes en ${tam.width.toInt()}×${tam.height.toInt()}', (t) async {
        await t.binding.setSurfaceSize(tam);
        await t.pumpWidget(_app(
          CrearHistoriaPagina(
            api: _ApiFalsa().api,
            pista: {..._cancion, 'duracion': 180},
            cargarLetra: (_) async => const [],
            conSonido: false,
            conPaleta: false,
            animar: false,
          ),
          tam: tam,
        ));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull);
        expect(find.text('Compartir'), findsOneWidget);
        // el botón de compartir queda siempre a la vista, abajo
        expect(t.getBottomLeft(find.text('Compartir')).dy, lessThanOrEqualTo(tam.height));
        await t.binding.setSurfaceSize(null);
      });
    }

    testWidgets('el creador: tramo sugerido, tira del fragmento, texto y publicar', (t) async {
      final f = _ApiFalsa()..respuestas['publicar_historia'] = _historia(10, mia: true);
      final lineas = [(55000, 'Antes del estribillo'), (61000, 'El estribillo'), (66000, 'Sigue')];
      Historia? publicada;
      await t.pumpWidget(_app(Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async => publicada = await Navigator.of(context).push<Historia>(MaterialPageRoute(
              builder: (_) => CrearHistoriaPagina(
                api: f.api,
                pista: {..._cancion, 'duracion': 180},
                cargarLetra: (_) async => lineas,
                conSonido: false,
                conPaleta: false,
                animar: false,
              ),
            )),
            child: const Text('crear'),
          ),
        ),
      )));
      await t.tap(find.text('crear'));
      await t.pumpAndSettle();
      final estado = t.state<CrearHistoriaPaginaState>(find.byType(CrearHistoriaPagina));
      expect(estado.inicio, 61, reason: 'cerca de un tercio, pegado a la línea más cercana');
      // la tira del fragmento va fija abajo, como en Instagram: se ve el inicio y no hay botones de pasos
      final tira = find.byKey(const ValueKey('tira_fragmento'));
      expect(tira, findsOneWidget);
      expect(find.descendant(of: tira, matching: find.text('1:01 – 1:16')), findsOneWidget);
      expect(find.text('−5 s'), findsNothing);
      expect(find.text('Escuchar'), findsNothing);
      // zona táctil cómoda para el dedo
      expect(t.getSize(tira).height, greaterThanOrEqualTo(48));
      // arrastrar la tira 5 s hacia la derecha vuelve 5 s atrás (la canción va con el dedo)
      final pps = BarraTramo.pixelesPorSegundo(t.getSize(tira).width);
      await t.drag(tira, Offset(5 * pps, 0));
      await t.pump();
      expect(estado.inicio, 56);
      expect(find.descendant(of: tira, matching: find.text('0:56 – 1:11')), findsOneWidget);
      // y hacia la izquierda avanza
      await t.drag(tira, Offset(-2 * pps, 0));
      await t.pump();
      expect(estado.inicio, 58);
      await t.drag(tira, Offset(2 * pps, 0));
      await t.pump();
      expect(estado.inicio, 56);
      // el texto ya no tiene selector de emojis: se escriben con el teclado
      expect(find.text('Un emoji'), findsNothing);
      expect(find.text('✨'), findsNothing);
      await t.scrollUntilVisible(find.byType(TextField), 200, scrollable: find.byType(Scrollable).first);
      await t.enterText(find.byType(TextField), 'Mi canción del día 🌙');
      await t.pump();
      // el selector de diseños es un carrusel: primero se baja hasta él y luego se corre de lado
      final selector = find.byKey(const ValueKey('selector_disenos_historia'));
      await t.scrollUntilVisible(selector, 200, scrollable: find.byType(Scrollable).first);
      Scrollable.ensureVisible(t.element(selector), alignment: 0.4);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Sakura'), 200,
          scrollable: find.descendant(of: selector, matching: find.byType(Scrollable)).first);
      await t.tap(find.text('Sakura'));
      await t.pump();
      await t.tap(find.text('Compartir'));
      await t.pumpAndSettle();
      final p = f.de('publicar_historia').single;
      expect(p['p_inicio'], 56);
      expect(p['p_texto'], 'Mi canción del día 🌙');
      expect(p['p_emoji'], isNull, reason: 'el servidor aún lo acepta, pero la app ya no lo manda');
      expect(p['p_estilo'], 'sakura');
      expect(p['p_letra'], [
        [0, 'Antes del estribillo'],
        [5000, 'El estribillo'],
        [10000, 'Sigue'],
      ]);
      expect(publicada?.id, 10);
      expect(t.takeException(), isNull);
    });

    testWidgets('el creador: elegir la duración (5 a 60 s) y empezar tocando una línea de la letra', (t) async {
      final f = _ApiFalsa()..respuestas['publicar_historia'] = _historia(10, mia: true);
      final lineas = [(20000, 'Uno'), (55000, 'Antes del estribillo'), (61000, 'El estribillo'), (90000, 'Puente')];
      await t.pumpWidget(_app(Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CrearHistoriaPagina(
                api: f.api,
                pista: {..._cancion, 'duracion': 180},
                cargarLetra: (_) async => lineas,
                conSonido: false,
                conPaleta: false,
                animar: false,
              ),
            )),
            child: const Text('crear'),
          ),
        ),
      )));
      await t.tap(find.text('crear'));
      await t.pumpAndSettle();
      final estado = t.state<CrearHistoriaPaginaState>(find.byType(CrearHistoriaPagina));
      expect(estado.largo, 15);
      for (final s in ['5 s', '10 s', '15 s', '30 s', '60 s']) {
        expect(find.text(s), findsOneWidget);
      }
      await t.tap(find.text('30 s'));
      await t.pump();
      expect(estado.largo, 30);
      final tira = find.byKey(const ValueKey('tira_fragmento'));
      expect(find.descendant(of: tira, matching: find.text('1:01 – 1:31')), findsOneWidget);
      // tocar una línea de la letra: empieza ahí y se pone a sonar
      final letra = find.byKey(const ValueKey('elegir_por_letra'));
      await t.scrollUntilVisible(letra, 150, scrollable: find.byType(Scrollable).first);
      // que quede encima del panel fijo de abajo (la tira y «Compartir»)
      Scrollable.ensureVisible(t.element(letra), alignment: 0.3);
      await t.pumpAndSettle();
      expect(letra, findsOneWidget);
      final puente = find.descendant(of: letra, matching: find.text('Puente'));
      await t.dragUntilVisible(puente, find.descendant(of: letra, matching: find.byType(ListView)), const Offset(-120, 0));
      await t.pumpAndSettle();
      // centrada en la fila y en la página (por encima del panel fijo de abajo)
      unawaited(Scrollable.ensureVisible(t.element(puente), alignment: 0.5));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: letra, matching: find.text('Puente')));
      await t.pump();
      expect(estado.inicio, 90);
      expect(estado.escuchando, isTrue);
      expect(find.descendant(of: tira, matching: find.text('1:30 – 2:00')), findsOneWidget);
      await t.tap(find.text('Compartir'));
      await t.pumpAndSettle();
      final p = f.de('publicar_historia').single;
      expect(p['p_largo'], 30);
      expect(p['p_inicio'], 90);
      expect(p['p_letra'], [
        [0, 'Puente'],
      ]);
      expect(t.takeException(), isNull);
    });

    testWidgets('una canción corta solo ofrece las duraciones que caben', (t) async {
      final f = _ApiFalsa();
      await t.pumpWidget(_app(CrearHistoriaPagina(
        api: f.api,
        pista: {..._cancion, 'duracion': 25},
        cargarLetra: (_) async => const [],
        conSonido: false,
        conPaleta: false,
        animar: false,
      )));
      await t.pumpAndSettle();
      expect(find.text('15 s'), findsOneWidget);
      expect(find.text('30 s'), findsNothing);
      expect(find.text('60 s'), findsNothing);
    });

    testWidgets('el creador avisa si la canción no tiene letra con tiempos', (t) async {
      await t.pumpWidget(_app(CrearHistoriaPagina(
          api: null, pista: {..._cancion}, cargarLetra: (_) async => const [], conSonido: false, conPaleta: false, animar: false)));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.textContaining('no tiene letra con tiempos'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('no tiene letra con tiempos'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('la respuesta en el chat se lee bien en los dos lados', (t) async {
      final p = {..._cancion, 'historia': {'id': 1, 'texto': 'Mi día'}};
      await t.pumpWidget(_app(Scaffold(body: Column(children: [
        RespuestaHistoriaEnChat(pista: p, mio: false),
        RespuestaHistoriaEnChat(pista: p, mio: true),
      ]))));
      expect(find.text('Respondió a tu historia'), findsOneWidget);
      expect(find.text('Respondiste a su historia'), findsOneWidget);
      expect(find.text('«Mi día»'), findsNWidgets(2));
      expect(t.takeException(), isNull);
    });

    testWidgets('el lienzo aguanta pantallas chicas y letra grande', (t) async {
      final h = Historia.desde(_historia(1, texto: 'Un texto bastante largo para ver que no se sale de su sitio', emoji: '🎧',
          letra: [[0, 'Una línea de la letra muy pero muy larga que tiene que caber como sea en la pantalla']]))!;
      for (final tam in const [Size(320, 568), Size(412, 915), Size(160, 284)]) {
        await t.pumpWidget(MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: tam, textScaler: const TextScaler.linear(1.3), disableAnimations: true),
            child: SizedBox(width: tam.width, height: tam.height, child: LienzoHistoria(historia: h, ms: 3000)),
          ),
        ));
        await t.pump();
        expect(t.takeException(), isNull, reason: 'sin desbordes en ${tam.width}x${tam.height}');
      }
    });
  });
}
