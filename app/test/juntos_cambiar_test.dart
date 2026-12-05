import 'dart:async';
import 'dart:convert';

import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/juntos.dart';
import 'package:flutter_test/flutter_test.dart';

import 'juntos_test.dart' show ReproductorFalso, hastaQue;

/// «Escuchar juntos»: cualquiera de la sala cambia la canción (evento `pedir`).
/// Sin red: las salas se hablan por un bus en memoria que imita a Supabase Realtime
/// (cada mensaje pasa por JSON, como por el cable, y llega un poco después).

class BusFalso {
  final canales = <CanalFalso>[];

  /// Para imitar a un anfitrión de una versión vieja: cambia o tira lo que manda [de].
  Map<String, dynamic>? Function(CanalFalso de, String ev, Map<String, dynamic> d)? transformar;

  void unir(CanalFalso c) {
    canales.add(c);
    for (final x in canales) {
      for (final y in canales) {
        x.presentes[y.clavePresencia] = Map.of(y.meta);
      }
    }
    _avisarPresencia();
  }

  void salir(CanalFalso c) {
    canales.remove(c);
    for (final x in canales) {
      x.presentes.remove(c.clavePresencia);
    }
    _avisarPresencia();
  }

  void _avisarPresencia() {
    for (final x in List.of(canales)) {
      Timer(const Duration(milliseconds: 5), () => x.alPresencia?.call());
    }
  }

  void difundir(CanalFalso de, String ev, Map<String, dynamic> d) {
    var datos = (jsonDecode(jsonEncode(d)) as Map).cast<String, dynamic>();
    final t = transformar;
    if (t != null) {
      final r = t(de, ev, datos);
      if (r == null) return;
      datos = r;
    }
    for (final x in List.of(canales)) {
      if (identical(x, de)) continue;
      final copia = (jsonDecode(jsonEncode(datos)) as Map).cast<String, dynamic>();
      Timer(const Duration(milliseconds: 20), () {
        if (x.unido) x.alMensaje?.call(ev, copia);
      });
    }
  }
}

class CanalFalso extends CanalRealtime {
  CanalFalso(this.bus, String tema, String clave, void Function(String, Map<String, dynamic>) alMensaje,
      void Function() alPresencia, void Function(bool) alConexion)
      : super(tema, clavePresencia: clave, alMensaje: alMensaje, alPresencia: alPresencia,
            alEstadoConexion: alConexion);

  final BusFalso bus;
  Map<String, dynamic> meta = {};
  final enviado = <(String, Map<String, dynamic>)>[];

  @override
  Future<void> abrir({Duration espera = const Duration(seconds: 12)}) async {
    unido = true;
    bus.unir(this);
  }

  @override
  void presentarme(Map<String, dynamic> datos) => meta = datos;

  @override
  void difundir(String evento, Map<String, dynamic> datos) {
    if (!unido) return;
    enviado.add((evento, datos));
    bus.difundir(this, evento, datos);
  }

  @override
  Future<void> cerrar() async {
    unido = false;
    bus.salir(this);
  }
}

const cancionA = {'video_id': 'dQw4w9WgXcQ', 'titulo': 'Prueba', 'artista': 'Caudal', 'duracion': 213};
const cancionB = {'video_id': 'kJQP7kiw5Fk', 'titulo': 'Otra', 'artista': 'Luis', 'duracion': 280};
const cancionC = {'video_id': 'JGwWNGJdvx8', 'titulo': 'Tercera', 'artista': 'Ed', 'duracion': 240};

Future<void> esperar(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  group('piezas del protocolo', () {
    test('pedido válido: limpia y rechaza lo que no sirve', () {
      final p = pedidoValido({
        'de': 'BETO', 'a': 'ANA', 'accion': 'pista', 'n': 'BETO-1', 'nombre': '  Beto  ', 'desde': 'v:x',
        'pista': {'video_id': 'abc', 'titulo': 'T', 'archivo': '/x.m4a', 'raro': [1]},
      })!;
      expect(p['pista'], {'video_id': 'abc', 'titulo': 'T'});
      expect(p['nombre'], 'Beto');
      expect(p['a'], 'ANA');
      expect(pedidoValido({'de': 'B', 'n': '1', 'accion': 'bailar'}), isNull);
      expect(pedidoValido({'de': 'B', 'accion': 'pausa'}), isNull, reason: 'sin n');
      expect(pedidoValido({'n': '1', 'accion': 'pausa'}), isNull, reason: 'sin de');
      // una canción sin video_id es un archivo de quien pide: nadie más la puede oír
      expect(pedidoValido({'de': 'B', 'n': '1', 'accion': 'pista', 'pista': {'titulo': 'demo'}}), isNull);
      expect(pedidoValido({'de': 'B', 'n': '1', 'accion': 'ir', 'pos': -5}), isNull);
      expect(pedidoValido({'de': 'B', 'n': '1', 'accion': 'ir', 'pos': 61234.7})!['pos'], 61235);
      expect(pedidoValido({'de': 'B', 'n': '1', 'accion': 'siguiente', 'nombre': ''})!['nombre'], 'Alguien');
      expect(pedidoValido('basura'), isNull);
    });

    test('filtro: sin repetidos y no más de uno cada 1,8 s por persona', () {
      final f = FiltroPedidos();
      expect(f.admitir('B-1', 'B', 1000), isTrue);
      expect(f.admitir('B-1', 'B', 9000), isFalse, reason: 'mismo n');
      expect(f.admitir('B-2', 'B', 2000), isFalse, reason: 'muy seguido');
      expect(f.admitir('C-1', 'C', 2000), isTrue, reason: 'otra persona');
      expect(f.admitir('B-3', 'B', 3000), isTrue);
    });

    test('textos de los avisos', () {
      expect(textoCambio({'nombre': 'Ana', 'accion': 'pista', 'titulo': 'Flores'}), 'Ana puso «Flores».');
      expect(textoCambio({'nombre': 'Ana', 'accion': 'siguiente'}), 'Ana pasó a la siguiente canción.');
      expect(textoCambio({'nombre': 'Ana', 'accion': 'ir', 'pos': 83000}), 'Ana movió la canción a 1:23.');
      expect(textoCambio({'accion': 'pausa'}), 'Alguien pausó la música.');
    });
  });

  group('sala en memoria', () {
    late BusFalso bus;
    late ReproductorFalso a;
    late ReproductorFalso b;
    SalaJuntos? anf;
    SalaJuntos? inv;

    setUp(() {
      bus = BusFalso();
      SalaJuntos.canalDePrueba = (t, k, m, p, c) => CanalFalso(bus, t, k, m, p, c);
      a = ReproductorFalso();
      b = ReproductorFalso();
      a.poner(Json.of(cancionA), const Duration(seconds: 30));
    });

    tearDown(() async {
      await inv?.salir();
      await anf?.salir();
      inv = null;
      anf = null;
      SalaJuntos.canalDePrueba = null;
    });

    Future<(SalaJuntos, SalaJuntos)> abrir() async {
      final x = await SalaJuntos.crear(control: a, nombre: 'Ana');
      final y = await SalaJuntos.unirse(x.codigo, control: b, nombre: 'Beto');
      anf = x;
      inv = y;
      await hastaQue(() => b.pista?['video_id'] == cancionA['video_id'] && y.anfitrionId == x.miId,
          'el invitado sigue al anfitrión');
      return (x, y);
    }

    test('el invitado elige otra canción: la pone el anfitrión y la oyen todos', () async {
      final (x, y) = await abrir();
      expect(y.puedoCambiar, isTrue);
      expect(x.textoPuestaPor, 'La pusiste tú');
      await hastaQue(() => y.textoPuestaPor == 'Puesta por Ana', 'el invitado ve quién la puso');

      expect(await y.cambiar('pista', pista: Json.of(cancionB)), isNull);
      expect(y.esperandoCambio, isTrue);
      await hastaQue(() => a.pista?['video_id'] == cancionB['video_id'], 'el anfitrión la pone');
      await hastaQue(() => b.pista?['video_id'] == cancionB['video_id'], 'el invitado la oye');
      await hastaQue(() => !y.esperandoCambio, 'el pedido vuelve confirmado');
      expect(a.tocadas, 1);
      expect(x.textoPuestaPor, 'Puesta por Beto');
      expect(y.textoPuestaPor, 'La pusiste tú');
      expect(x.aviso, 'Beto puso «Otra».');
      // lo que viaja en el estado (campos nuevos)
      final ultimo = (bus.canales.first.enviado.lastWhere((e) => e.$1 == 'estado')).$2;
      expect(ultimo['todos'], isTrue);
      expect((ultimo['por'] as Map)['nombre'], 'Beto');
      expect((ultimo['ult'] as Map)['accion'], 'pista');
    });

    test('siguiente, pausa, seguir, ir y anterior desde el invitado', () async {
      final (_, y) = await abrir();
      a.cola.add(Json.of(cancionC));

      expect(await y.cambiar('siguiente'), isNull);
      await hastaQue(() => b.pista?['video_id'] == cancionC['video_id'], 'pasa a la siguiente');
      expect(a.siguientes, 1);

      await esperar(2100);
      expect(await y.cambiar('pausa'), isNull);
      await hastaQue(() => !a.sonando && !b.sonando, 'pausa para todos');

      await esperar(2100);
      expect(await y.cambiar('seguir'), isNull);
      await hastaQue(() => a.sonando && b.sonando, 'sigue para todos');

      await esperar(2100);
      expect(await y.cambiar('ir', pos: const Duration(seconds: 100)), isNull);
      await hastaQue(() => a.posicion.inSeconds >= 99 && (b.posicion - a.posicion).inMilliseconds.abs() < 1500,
          'todos saltan al mismo punto');

      await esperar(2100);
      expect(await y.cambiar('anterior'), isNull);
      await hastaQue(() => b.pista?['video_id'] == cancionA['video_id'], 'vuelve a la anterior');
      expect(a.anteriores, 1);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('no más de un cambio cada 2 s por persona', () async {
      final (_, y) = await abrir();
      a.cola.addAll([Json.of(cancionB), Json.of(cancionC)]);
      expect(await y.cambiar('siguiente'), isNull);
      expect(await y.cambiar('siguiente'), contains('Espera un momento'));
      await hastaQue(() => b.pista?['video_id'] == cancionB['video_id'], 'solo un salto');
      await esperar(600);
      expect(a.siguientes, 1);
    });

    test('el anfitrión ignora un pedido repetido y los demasiado seguidos', () async {
      final (_, y) = await abrir();
      a.cola.addAll([Json.of(cancionB), Json.of(cancionC)]);
      final canal = y.canal as CanalFalso;
      final pedido = {'de': y.miId, 'a': anf!.miId, 'accion': 'siguiente', 'nombre': 'Beto', 'n': 'X-1',
          'desde': clavePista(Json.of(cancionA))};
      canal.difundir('pedir', pedido);
      canal.difundir('pedir', pedido); // repetido (mismo n)
      canal.difundir('pedir', {...pedido, 'n': 'X-2', 'desde': clavePista(Json.of(cancionB))}); // muy seguido
      await esperar(800);
      expect(a.siguientes, 1);
      expect(a.pista?['video_id'], cancionB['video_id']);
      // uno que llega tarde (sobre una canción que ya no suena) tampoco se aplica
      await esperar(2000);
      canal.difundir('pedir', {...pedido, 'n': 'X-3'});
      await esperar(500);
      expect(a.siguientes, 1);
    });

    test('«Solo yo»: los demás no pueden y el anfitrión no hace caso', () async {
      final (x, y) = await abrir();
      x.fijarTodosPueden(false);
      await hastaQue(() => !y.puedoCambiar, 'el invitado sabe que no puede');
      expect(await y.cambiar('siguiente'), 'En esta sala solo Ana cambia la canción.');
      (y.canal as CanalFalso).difundir('pedir', {'de': y.miId, 'accion': 'pausa', 'nombre': 'Beto', 'n': 'F-1'});
      await esperar(500);
      expect(a.sonando, isTrue);
      // el anfitrión sí puede, y al pasar el mando el ajuste sigue
      expect(await x.cambiar('pausa'), isNull);
      expect(a.sonando, isFalse);
      x.cederAnfitrion(y.miId);
      await hastaQue(() => y.soyAnfitrion, 'pasa el mando');
      expect(y.todosPueden, isFalse);
    });

    test('anfitrión con una versión vieja: el invitado lo nota y avisa', () async {
      // lo que mandaría una versión sin `pedir`: estado sin los campos nuevos y nada de pedidos
      bus.transformar = (de, ev, d) {
        if (ev == 'pedir') return null;
        if (ev == 'estado') return Map.of(d)..remove('todos')..remove('por')..remove('ult');
        return d;
      };
      final (_, y) = await abrir();
      expect(y.puedoCambiar, isTrue, reason: 'no se sabe hasta probar');
      expect(await y.cambiar('siguiente'), isNull);
      await hastaQue(() => (y.aviso ?? '').contains('versión de Caudal'), 'avisa de la versión vieja',
          max: const Duration(seconds: 8));
      expect(y.esperandoCambio, isFalse);
      expect(b.pista?['video_id'], cancionA['video_id']);
    });

    test('el invitado toca su reproductor: se pide, no se deshace', () async {
      final (_, y) = await abrir();
      await hastaQue(() => b.sonando && (b.posicion - a.posicion).inMilliseconds.abs() < 1500, 'a la par');
      await esperar(1700); // pasa el margen de lo que hizo la sala sola
      await b.pausar(); // el usuario pausa en su reproductor
      await hastaQue(() => !a.sonando, 'la pausa del invitado le llega al anfitrión');
      await esperar(1500);
      expect(b.sonando, isFalse, reason: 'no se deshizo');

      await esperar(1000);
      b.poner(Json.of(cancionB), Duration.zero); // elige otra canción en su app
      await hastaQue(() => a.pista?['video_id'] == cancionB['video_id'], 'el anfitrión la pone');
      await esperar(1000);
      expect(b.pista?['video_id'], cancionB['video_id']);
      expect(y.textoPuestaPor, 'La pusiste tú');

      // mueve la barra de su reproductor
      await esperar(2200);
      await b.buscar(const Duration(seconds: 150));
      await hastaQue(() => a.posicion.inSeconds >= 149, 'el anfitrión salta a ese punto');
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('una canción que solo está en el aparato del invitado no se pide', () async {
      final (_, y) = await abrir();
      final no = await y.cambiar('pista', pista: {'titulo': 'Mi demo', 'clave': 'local:3'});
      expect(no, contains('solo en tu aparato'));
      expect(y.esperandoCambio, isFalse);
    });
  });
}
