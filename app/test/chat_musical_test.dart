// Lo musical del chat: fragmentos que empiezan en el segundo exacto (y vuelven a lo que sonaba),
// «Escuchando ahora» (cuándo se sube y cómo se lee), la invitación a «Escuchar juntos» que viaja como texto,
// «Lo que los dos aman» y la cola de «Escuchar nuestra mezcla». Sin red ni audio: dobles de todo.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/chat.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/dedicatorias.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/escuchando_ahora.dart';
import 'package:caudal/nucleo/fragmento_chat.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/chat_musical_ui.dart';
import 'package:caudal/ui/premium/dedicatoria_ui.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json _pista([String id = 'abc12345678', String titulo = 'Tema']) => {
      'tipo': 'pista',
      'clave': 'yt:$id',
      'video_id': id,
      'titulo': titulo,
      'artista': 'Artista',
      'miniatura': '',
      'duracion': '3:20',
    };

// ------------------------------------------------------------ dobles

class _Reproductor extends ChangeNotifier implements Reproductor {
  @override
  Json? actual;
  @override
  EstadoRepro estado = EstadoRepro.parado;
  @override
  final ValueNotifier<Duration> posicion = ValueNotifier(Duration.zero);
  @override
  final ValueNotifier<Duration> duracion = ValueNotifier(const Duration(minutes: 3));
  @override
  List<Json> secuencia = [];
  @override
  List<Json> original = [];
  @override
  List<Json> proximas = [];
  @override
  int pos = -1;
  @override
  Json? contexto;
  @override
  String modo = 'audio';
  final llamadas = <String>[];

  @override
  Future<void> reproducirPista(Json pista, {Json? contexto, String? modo, bool conRadio = true}) async {
    llamadas.add('reproducir:${pista['video_id']}');
    actual = pista;
    secuencia = [pista];
    original = [pista];
    pos = 0;
    if (modo != null) this.modo = modo;
    estado = EstadoRepro.sonando;
    notifyListeners();
  }

  @override
  Future<void> reproducirLista(List<Json> pistas, {int inicio = 0, Json? contexto, bool? aleatorio, String? modo,
      Duration desde = Duration.zero}) async {
    llamadas.add('lista:${pistas.map((p) => p['video_id']).join(',')}@$inicio desde ${desde.inSeconds}s modo=$modo');
    secuencia = List.of(pistas);
    original = List.of(pistas);
    pos = inicio;
    actual = pistas[inicio];
    this.contexto = contexto;
    if (modo != null) this.modo = modo;
    posicion.value = desde;
    estado = EstadoRepro.sonando;
    notifyListeners();
  }

  @override
  Future<void> buscar(Duration p) async {
    llamadas.add('buscar:${p.inSeconds}');
    posicion.value = p;
  }

  @override
  Future<void> pausar() async {
    llamadas.add('pausar');
    estado = EstadoRepro.pausa;
    notifyListeners();
  }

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

class _Sesion extends Sesion {
  _Sesion() : super('yo', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));
  final pedidos = <String>[];
  Object? Function(String ruta, Object? cuerpo)? responder;

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    pedidos.add(ruta);
    return responder?.call(ruta, cuerpo);
  }
}

late _Reproductor _r;
late _Sesion _nube;

Future<Servicios> _montar(WidgetTester t, Widget hijo, {Size tam = const Size(411, 900)}) async {
  _r = _Reproductor();
  _nube = _Sesion();
  final s = Servicios(
    cuenta: Cuenta(id: 'yo', usuario: 'yo', nombre: 'Yo', sesion: _nube),
    ajustes: await Ajustes.cargar('prueba'),
    coleccion: _Coleccion(),
    reproductor: _r,
    streams: _Streams(),
    descargas: _Descargas(),
    cerrarSesion: () async {},
  );
  t.view.physicalSize = tam * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: s,
    child: MaterialApp(
        scaffoldMessengerKey: s.mensajero,
        theme: temaCaudal().copyWith(splashFactory: InkRipple.splashFactory),
        home: hijo),
  ));
  await t.pump(const Duration(milliseconds: 100));
  return s;
}

/// Un control falso con foto y vuelta atrás, que anota lo que le piden.
class _Control {
  final pasos = <String>[];
  Json? actual = _pista('antes000001', 'Lo de antes');
  bool sonando = true;
  bool conFoto = true;

  ControlFragmento get control => ControlFragmento(
        actual: () => actual,
        sonando: () => sonando,
        duracion: () => const Duration(minutes: 3),
        reproducir: (p) async {
          pasos.add('reproducir:${p['video_id']}');
          actual = p;
          sonando = true;
        },
        buscar: (d) async => pasos.add('buscar:${d.inSeconds}'),
        pausar: () async {
          pasos.add('pausar');
          sonando = false;
        },
        instantanea: conFoto ? () => 'foto:${actual?['video_id']}:$sonando' : null,
        restaurar: (f) async => pasos.add('volver:$f'),
      );
}

SonarFragmento _sonador(_Control c, {int largoMs = 60}) => SonarFragmento(c.control,
    paso: const Duration(milliseconds: 5), largo: Duration(milliseconds: largoMs),
    esperaMaxima: const Duration(milliseconds: 80));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // ================================================================ el fragmento
  group('Fragmento', () {
    test('viaja dentro de la pista y se lee igual; lo raro se acomoda', () {
      final p = Fragmento.conFragmento(_pista(), const Fragmento(inicio: 65, duracion: 20, verso: '  Y  canta  el coro '));
      expect(p['fragmento'], {'inicio': 65, 'duracion': 20, 'verso': 'Y canta el coro'});
      final f = Fragmento.de(p)!;
      expect((f.inicio, f.duracion, f.verso), (65, 20, 'Y canta el coro'));
      expect(f.tramo, '1:05 – 1:25');
      // de la red puede llegar cualquier cosa
      final raro = Fragmento.de({..._pista(), 'fragmento': {'inicio': -4, 'duracion': 999, 'verso': 'x' * 400}})!;
      expect(raro.inicio, 0);
      expect(raro.duracion, Fragmento.maximo);
      expect(raro.verso.length, Fragmento.maxVerso);
      expect(Fragmento.de({..._pista(), 'fragmento': {'inicio': '30', 'duracion': 2}})!.duracion, Fragmento.minimo);
      expect(Fragmento.de({..._pista(), 'fragmento': {'inicio': 30}})!.duracion, Fragmento.porDefecto);
      expect(Fragmento.de(_pista()), isNull);
      expect(Fragmento.de({..._pista(), 'fragmento': 'nada'}), isNull);
    });

    test('una dedicatoria no se confunde con un fragmento y la pista limpia no lleva ninguna', () {
      final ded = Dedicatoria.conDedicatoria(_pista(), const Dedicatoria(mensaje: 'hola'));
      expect(Fragmento.esFragmento({...ded, 'fragmento': {'inicio': 3}}), isFalse);
      final p = Fragmento.conFragmento(ded, const Fragmento(inicio: 3));
      expect(p.containsKey('dedicatoria'), isFalse);
      expect(Fragmento.pistaLimpia(p).containsKey('fragmento'), isFalse);
      expect(Fragmento.pistaLimpia(p)['video_id'], 'abc12345678');
    });

    test('vista previa en la lista de chats (y la de antes sigue igual)', () {
      final p = Fragmento.conFragmento(_pista(), const Fragmento(inicio: 45));
      expect(Fragmento.vistaPrevia(p), '🎵 Fragmento · Tema (0:45)');
      final c = ResumenChat.desde({'id': '1', 'otro': '2', 'usuario': 'beto', 'ultimo': '2026-12-05T10:00:00Z',
        'ultimo_pista': p, 'ultimo_autor': 'yo'}, 'yo');
      expect(c.vistaPrevia, 'Tú: 🎵 Fragmento · Tema (0:45)');
      final normal = ResumenChat.desde({'id': '1', 'otro': '2', 'usuario': 'beto', 'ultimo': '2026-12-05T10:00:00Z',
        'ultimo_pista': _pista(), 'ultimo_autor': 'otro'}, 'yo');
      expect(normal.vistaPrevia, '♪ Tema');
    });

    test('tiempos, inicio que cabe en la canción y solo canciones en línea', () {
      expect(Fragmento.tiempo(5), '0:05');
      expect(Fragmento.tiempo(3723), '1:02:03');
      expect(Fragmento.ajustarInicio(190, 15, 200), 185);
      expect(Fragmento.ajustarInicio(-3, 15, 200), 0);
      expect(Fragmento.ajustarInicio(500, 15, 0), 500); // sin saber cuánto dura, se respeta
      expect(Fragmento.duracionCancion(_pista()), 200);
      expect(Fragmento.sePuedeMandar(_pista()), isTrue);
      expect(Fragmento.sePuedeMandar({'titulo': 'audio.mp3'}), isFalse);
    });

    test('el verso: la línea que suena en ese segundo, con el ajuste de la persona', () {
      const lineas = [(0, ''), (12000, 'Primera'), (30000, 'El coro'), (30500, 'El coro'), (45000, '')];
      expect(Fragmento.versoEn(lineas, 5), '');
      expect(Fragmento.versoEn(lineas, 12), 'Primera');
      expect(Fragmento.versoEn(lineas, 31), 'El coro');
      // la persona adelantó la letra 2 s: en el segundo 28 ya se ve el coro
      expect(Fragmento.versoEn(lineas, 28, desfaseMs: 2000), 'El coro');
      final tocables = Fragmento.versosTocables(lineas);
      expect(tocables, [(12, 'Primera'), (30, 'El coro')]);
      expect(Fragmento.versosTocables(lineas, desfaseMs: 2000), [(10, 'Primera'), (28, 'El coro')]);
    });

    test('la forma de onda es siempre la misma para la misma canción', () {
      final a = Fragmento.formaDeOnda('abc', 40), b = Fragmento.formaDeOnda('abc', 40);
      expect(a, b);
      expect(a.length, 40);
      expect(a.every((v) => v >= 0.18 && v <= 1), isTrue);
      expect(Fragmento.formaDeOnda('otra', 40), isNot(a));
    });
  });

  // ================================================================ sonar el tramo
  group('Sonar el tramo', () {
    test('salta al segundo elegido, dura lo pedido y vuelve a lo que sonaba', () async {
      final c = _Control();
      final ok = await _sonador(c).sonarTramo(Fragmento.conFragmento(_pista(), const Fragmento(inicio: 40)),
          inicio: 40, duracion: const Duration(milliseconds: 40));
      expect(ok, isTrue);
      expect(c.pasos, ['reproducir:abc12345678', 'buscar:40', 'volver:foto:antes000001:true']);
    });

    test('la pista que suena va limpia (sin fragmento)', () async {
      final c = _Control();
      Json? sonada;
      final ctl = c.control;
      final s = SonarFragmento(
          ControlFragmento(
            actual: ctl.actual,
            sonando: ctl.sonando,
            duracion: ctl.duracion,
            reproducir: (p) async {
              sonada = p;
              await ctl.reproducir(p);
            },
            buscar: ctl.buscar,
            pausar: ctl.pausar,
          ),
          paso: const Duration(milliseconds: 5),
          largo: const Duration(milliseconds: 20));
      await s.sonarTramo(Fragmento.conFragmento(_pista(), const Fragmento(inicio: 1)), inicio: 1);
      expect(sonada!.containsKey('fragmento'), isFalse);
      expect(c.pasos.last, 'pausar'); // sin foto, se calla como siempre
    });

    test('«terminar» lo corta y también vuelve a lo de antes', () async {
      final c = _Control();
      final s = _sonador(c, largoMs: 5000);
      final f = s.sonarTramo(_pista(), inicio: 10);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      s.terminar();
      expect(await f, isTrue);
      expect(c.pasos.last, startsWith('volver:'));
    });

    test('si la persona cambia de canción o lo cancela, no se toca nada', () async {
      final c = _Control();
      final s = _sonador(c, largoMs: 5000);
      final f = s.sonarTramo(_pista(), inicio: 10);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      c.actual = _pista('otra0000001');
      expect(await f, isTrue);
      expect(c.pasos.where((p) => p.startsWith('volver') || p == 'pausar'), isEmpty);

      final c2 = _Control();
      final s2 = _sonador(c2, largoMs: 5000);
      final f2 = s2.sonarTramo(_pista(), inicio: 10);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      s2.cancelar();
      await f2;
      expect(c2.pasos.where((p) => p.startsWith('volver') || p == 'pausar'), isEmpty);
    });

    test('las dedicatorias siguen igual (empiezan en su segundo)', () async {
      final c = _Control()..conFoto = false;
      final ok = await _sonador(c).iniciar(_pista(), const Dedicatoria(mensaje: '', inicio: 30));
      expect(ok, isTrue);
      expect(c.pasos, ['reproducir:abc12345678', 'buscar:30', 'pausar']);
    });

    testWidgets('con el reproductor de verdad: vuelve la misma cola, en su segundo y en su modo', (t) async {
      await _montar(t, const SizedBox());
      final antes = [_pista('cola0000001'), _pista('cola0000002'), _pista('cola0000003')];
      _r
        ..secuencia = List.of(antes)
        ..original = List.of(antes)
        ..proximas = [_pista('prox0000001')]
        ..pos = 1
        ..actual = antes[1]
        ..modo = 'video'
        ..estado = EstadoRepro.sonando;
      _r.posicion.value = const Duration(seconds: 73);
      final control = controlDeReproductor(_r);
      final foto = control.instantanea!();
      await control.reproducir(_pista()); // el fragmento pisa la cola
      await control.restaurar!(foto);
      expect(_r.llamadas.last, 'lista:cola0000001,cola0000002,cola0000003@1 desde 73s modo=video');
      expect(_r.actual!['video_id'], 'cola0000002');
      expect(_r.proximas.single['video_id'], 'prox0000001');
      expect(_r.estado, EstadoRepro.sonando);
      // si estaba en pausa, queda en pausa
      _r.estado = EstadoRepro.pausa;
      final foto2 = control.instantanea!();
      await control.reproducir(_pista());
      await control.restaurar!(foto2);
      expect(_r.llamadas.last, 'pausar');
      // si no sonaba nada, simplemente se calla
      _r
        ..actual = null
        ..secuencia = [];
      final foto3 = control.instantanea!();
      await control.reproducir(_pista());
      await control.restaurar!(foto3);
      expect(_r.llamadas.last, 'pausar');
    });
  });

  // ================================================================ escuchando ahora
  group('Escuchando ahora', () {
    final t0 = DateTime(2026, 12, 5, 20);
    Duration s(int n) => Duration(seconds: n);

    test('se sube al cambiar de canción, no cada vez que el reproductor avisa', () {
      final p = PublicadorEscuchando();
      expect(p.decidir(pista: _pista(), sonando: true, ahora: t0), AccionEscuchando.publicar);
      p.hecho(AccionEscuchando.publicar, pista: _pista(), ahora: t0);
      expect(p.decidir(pista: _pista(), sonando: true, ahora: t0.add(s(25))), AccionEscuchando.nada);
      expect(p.decidir(pista: _pista('otra0000001'), sonando: true, ahora: t0.add(s(5))), AccionEscuchando.nada,
          reason: 'saltar canciones a lo loco no inunda la nube');
      expect(p.decidir(pista: _pista('otra0000001'), sonando: true, ahora: t0.add(s(25))), AccionEscuchando.publicar);
      p.hecho(AccionEscuchando.publicar, pista: _pista('otra0000001'), ahora: t0.add(s(25)));
      // un repaso cada 5 minutos con la misma (para que no caduque)
      expect(p.decidir(pista: _pista('otra0000001'), sonando: true, ahora: t0.add(const Duration(minutes: 4))),
          AccionEscuchando.nada);
      expect(p.decidir(pista: _pista('otra0000001'), sonando: true, ahora: t0.add(const Duration(minutes: 6))),
          AccionEscuchando.publicar);
    });

    test('al entrar en una sala se vuelve a subir (con su código)', () {
      final p = PublicadorEscuchando();
      p.hecho(AccionEscuchando.publicar, pista: _pista(), ahora: t0);
      expect(p.decidir(pista: _pista(), sonando: true, sala: 'ABC234', ahora: t0.add(s(30))), AccionEscuchando.publicar);
    });

    test('una pausa corta no cuenta; una larga, sí; un archivo propio se quita', () {
      final p = PublicadorEscuchando();
      expect(p.decidir(pista: _pista(), sonando: false, ahora: t0), AccionEscuchando.nada, reason: 'nada publicado');
      p.hecho(AccionEscuchando.publicar, pista: _pista(), ahora: t0);
      expect(p.decidir(pista: _pista(), sonando: false, ahora: t0.add(s(30))), AccionEscuchando.nada);
      expect(p.decidir(pista: _pista(), sonando: false, ahora: t0.add(s(100))), AccionEscuchando.nada);
      expect(p.decidir(pista: _pista(), sonando: false, ahora: t0.add(s(151))), AccionEscuchando.quitar);
      p.hecho(AccionEscuchando.quitar, ahora: t0.add(s(151)));
      expect(p.decidir(pista: _pista(), sonando: false, ahora: t0.add(s(400))), AccionEscuchando.nada);
      // un archivo del teléfono: se quita lo publicado en el acto
      p.hecho(AccionEscuchando.publicar, pista: _pista(), ahora: t0.add(s(500)));
      expect(p.decidir(pista: {'titulo': 'mi audio', 'archivo': 'x.mp3'}, sonando: true, ahora: t0.add(s(560))),
          AccionEscuchando.quitar);
    });

    test('lo que se sube va limpio', () {
      final x = PublicadorEscuchando.paraSubir({..._pista(), 'archivo': 'C:/a.mp3', 'miniatura': 'file:///x.jpg', '_y': 1});
      expect(x.keys.toSet(), {'video_id', 'clave', 'titulo', 'artista', 'duracion'});
      expect(x['clave'], 'yt:abc12345678');
    });

    test('se lee lo de los amigos y se descarta lo raro', () {
      final e = Escuchando.desde({'id': 'b', 'usuario': 'beto', 'nombre': '', 'sala': 'abc234',
        'actualizado': '2026-12-05T20:00:00Z', 'pista': {'video_id': 'abc12345678', 'titulo': 'Coro', 'artista': 'X'}})!;
      expect(e.visible, 'beto');
      expect(e.cancion, 'Coro · X');
      expect(e.sala, 'ABC234');
      expect(e.pista['clave'], 'yt:abc12345678');
      expect('${e.pista['miniatura']}', contains('abc12345678'));
      expect(Escuchando.desde({'id': 'b', 'pista': {'titulo': 'sin id'}}), isNull);
      expect(Escuchando.desde({'id': 'b', 'sala': 'no vale', 'pista': {'video_id': 'abc12345678'}})!.sala, isNull);
    });
  });

  // ================================================================ invitación, coincidencias y mezcla
  group('Invitación y mezcla', () {
    test('la invitación viaja como texto y se reconoce', () {
      final t = InvitacionJuntos.texto('ABC234', titulo: 'Coro');
      expect(t, contains('ABC234'));
      expect(t, contains('caudal://juntos?sala=ABC234'));
      final i = InvitacionJuntos.de(t)!;
      expect((i.codigo, i.titulo), ('ABC234', 'Coro'));
      expect(InvitacionJuntos.de('mira caudal://juntos?sala=ABC234'), isNull, reason: 'un texto cualquiera no es tarjeta');
      final c = ResumenChat.desde({'id': '1', 'otro': '2', 'usuario': 'beto', 'ultimo': '2026-12-05T10:00:00Z',
        'ultimo_texto': t, 'ultimo_autor': '2'}, 'yo');
      expect(c.vistaPrevia, '🎧 Invitación a escuchar juntos');
    });

    test('«Lo que los dos aman»: como mucho 5 y la razón sin jerga', () {
      final r = EnComun.desde({
        'permitido': true,
        'canciones': [for (var i = 0; i < 8; i++) {'clave': 'yt:cancion000$i', 'titulo': 'T$i'}],
      });
      expect(r.permitido, isTrue);
      expect(r.canciones.length, 5);
      expect(r.canciones.first['video_id'], 'cancion0000');
      final no = EnComun.desde({'permitido': false, 'motivo': 'ocultas', 'canciones': []});
      expect(no.explicacion('Ana'), contains('Ana prefiere no mostrar'));
      expect(EnComun.desde({'permitido': false, 'motivo': 'privado'}).explicacion('Ana'), contains('privado'));
      expect(EnComun.desde(null).permitido, isFalse);
    });

    test('la cola de la mezcla: lo común primero y luego por turnos, sin repetir', () {
      Map<String, String> c(String id) => {'clave': 'yt:$id', 'titulo': id};
      final cola = Chat.colaMezcla({
        'comunes': [c('comun000001'), c('comun000002')],
        'mias': [c('mia00000001'), c('mia00000002'), c('comun000001')],
        'suyas': [c('suya0000001')],
      });
      expect([for (final p in cola) p['video_id']],
          ['comun000001', 'comun000002', 'mia00000001', 'suya0000001', 'mia00000002']);
      // con la respuesta de la mezcla de antes, su orden de siempre
      final vieja = Chat.colaMezcla({'antigua': true, 'comunes': [c('comun000001')], 'mezcla': [c('aaaaaaaaaa1')]});
      expect([for (final p in vieja) p['video_id']], ['comun000001', 'aaaaaaaaaa1']);
      final mix = Chat.mixDeMezclaCon({'afinidad': 61, 'comunes': [c('comun000001')], 'mias': [], 'suyas': [],
        'artistas_comunes': ['Bad Bunny']}, 'Ana', 'chat1');
      expect(mix['titulo'], 'Nuestra mezcla con Ana');
      expect(mix['subtitulo'], contains('61 %'));
      expect(mix['total'], 1);
    });

    test('mezcla con una base vieja: usa la «Mezcla» de siempre', () async {
      final s = _Sesion();
      s.responder = (ruta, _) {
        if (ruta == 'rpc/mezcla_con') throw const ErrorNube('Could not find the function public.mezcla_con');
        if (ruta == 'rpc/mezcla') return {'afinidad': 40, 'comunes': [], 'mezcla': [{'clave': 'yt:aaaaaaaaaa1'}]};
        return null;
      };
      final m = await Chat(s).mezclaCon('otro', chat: 'chat1');
      expect(m['antigua'], isTrue);
      expect(Chat.colaMezcla(m).single['video_id'], 'aaaaaaaaaa1');
      // sin conexión no se disimula
      s.responder = (ruta, _) => throw const SinConexion();
      await expectLater(Chat(s).mezclaCon('otro', chat: 'chat1'), throwsA(isA<SinConexion>()));
    });
  });

  // ================================================================ pantallas
  group('Pantallas', () {
    testWidgets('la tarjeta del fragmento muestra el tramo y el verso, y al tocarla suena ese tramo', (t) async {
      final p = Fragmento.conFragmento(_pista('abc12345678', 'Mi canción'),
          const Fragmento(inicio: 62, duracion: 15, verso: 'Y aquí viene el coro'));
      final pedidos = <String>[];
      SonadorFragmentos.i.fabrica = (r) => SonarFragmento(
            ControlFragmento(
              actual: () => r.actual,
              sonando: () => r.estado == EstadoRepro.sonando,
              duracion: () => const Duration(minutes: 3),
              reproducir: (x) async {
                pedidos.add('reproducir:${x['video_id']}');
                await r.reproducirPista(x);
              },
              buscar: (d) async => pedidos.add('buscar:${d.inSeconds}'),
              pausar: () async => pedidos.add('pausar'),
            ),
            paso: const Duration(milliseconds: 10),
            largo: const Duration(milliseconds: 50),
          );
      addTearDown(() => SonadorFragmentos.i.fabrica = null);
      await _montar(t, Scaffold(body: Center(child: FragmentoEnChat(pista: p, mio: false, clave: 'm1'))));
      expect(find.text('Mi canción'), findsOneWidget);
      expect(find.textContaining('Y aquí viene el coro'), findsOneWidget);
      expect(find.text('1:02 – 1:17 · 15 s'), findsOneWidget);
      await t.tap(find.byType(FragmentoEnChat));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(SonadorFragmentos.i.clave.value, 'm1');
      expect(find.textContaining('Sonando'), findsOneWidget);
      // suena los 15 s del tramo y se calla sola
      await t.pump(const Duration(seconds: 14));
      expect(pedidos, ['reproducir:abc12345678', 'buscar:62']);
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(pedidos, ['reproducir:abc12345678', 'buscar:62', 'pausar']);
      expect(SonadorFragmentos.i.clave.value, isNull);
    });

    testWidgets('elegir el fragmento: tocar un verso fija el inicio, la duración se elige y se manda', (t) async {
      Json? enviada;
      await _montar(
        t,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  enviada = await showModalBottomSheet<Json>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => HojaFragmento(
                      para: 'Ana',
                      pista: _pista('abc12345678', 'Mi canción'),
                      letra: (_) async => const [(5000, 'Empieza suave'), (61000, 'Y aquí viene el coro')],
                    ),
                  );
                },
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      expect(find.text('Un fragmento para Ana'), findsOneWidget);
      expect(find.text('0:00'), findsWidgets);
      await t.tap(find.text('Y aquí viene el coro'));
      await t.pump();
      expect(find.text('1:01'), findsWidgets);
      await t.tap(find.text('30 s'));
      await t.pump();
      final enviar = find.textContaining('Enviar 1:01');
      await t.ensureVisible(enviar);
      await t.tap(enviar);
      await t.pumpAndSettle();
      expect(enviada, isNotNull);
      final f = Fragmento.de(enviada)!;
      expect((f.inicio, f.duracion, f.verso), (61, 30, 'Y aquí viene el coro'));
    });

    testWidgets('la tarjeta cabe en 320 de ancho con letra grande', (t) async {
      final p = Fragmento.conFragmento(_pista('abc12345678', 'Una canción con un título larguísimo que no cabe ' * 2),
          const Fragmento(inicio: 3600, duracion: 30, verso: 'Un verso muy largo que ocupa varias líneas en la burbuja'));
      await _montar(t, Scaffold(body: Center(child: FragmentoEnChat(pista: p, mio: true, clave: 'm2'))),
          tam: const Size(320, 640));
      expect(t.takeException(), isNull);
    });

    testWidgets('«Lo que los dos aman»: muestra las canciones y, si está oculto, lo explica', (t) async {
      await _montar(
        t,
        Scaffold(
          body: ListView(children: [
            LoQueLosDosAman(
              otro: 'b',
              nombre: 'Beto',
              cargar: () async => EnComun.desde({
                'permitido': true,
                'canciones': [{'clave': 'yt:abc12345678', 'titulo': 'La de los dos', 'artista': 'X'}],
              }),
            ),
            LoQueLosDosAman(
              otro: 'c',
              nombre: 'Caro',
              cargar: () async => EnComun.desde({'permitido': false, 'motivo': 'ocultas'}),
            ),
          ]),
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Lo que los dos aman'), findsOneWidget);
      expect(find.text('La de los dos'), findsOneWidget);
      expect(find.text('Escuchar nuestra mezcla'), findsOneWidget);
      expect(find.textContaining('Caro prefiere no mostrar'), findsOneWidget);
    });

    testWidgets('«Escuchando ahora» en la cabecera de la conversación, con «Escuchar con…»', (t) async {
      var tocado = false;
      final e = Escuchando.desde({'id': 'b', 'usuario': 'beto', 'nombre': 'Beto Pérez', 'actualizado': DateTime.now().toIso8601String(),
        'pista': {'video_id': 'abc12345678', 'titulo': 'Coro', 'artista': 'X'}})!;
      await _montar(t, Scaffold(body: Column(children: [BarraEscuchando(e: e, alEscucharCon: () => tocado = true)])));
      expect(find.text('Beto Pérez está escuchando'), findsOneWidget);
      expect(find.text('Coro · X'), findsOneWidget);
      await t.tap(find.text('Escuchar con Beto'));
      expect(tocado, isTrue);
    });
  });
}
