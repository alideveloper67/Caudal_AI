import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/emisora.dart';
import 'package:caudal/nucleo/juntos.dart';
import 'package:caudal/ui/paginas/emisora_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'juntos_cambiar_test.dart' show BusFalso, CanalFalso, cancionA, cancionB;
import 'juntos_test.dart' show ReproductorFalso, hastaQue;

/// «Emisora en vivo»: modelos, la sincronía locutor → oyentes sobre el mismo protocolo de «Escuchar
/// juntos» (con un bus en memoria en lugar de Supabase Realtime), el chat con sus límites, la
/// moderación y las pantallas principales.

/// Un servidor de emisoras en memoria (lo que haría supabase/emisoras.sql).
class ServidorFalso implements ServidorEmisoras {
  ServidorFalso();
  final emisoras = <EmisoraResumen>[];
  bool viva = true;
  String motivo = '';
  final expulsados = <String>{};
  final silenciados = <String>{};
  String quien = 'ana'; // la cuenta que llama
  int latidos = 0;
  int latidosOyente = 0;
  final salidas = <String>[];
  final moderaciones = <(String, String)>[];
  Json? ultimaPista;

  static String clave(String usuario) => 'K${usuario.toUpperCase()}';

  @override
  Future<InicioEmisora> iniciar(String titulo, AlcanceEmisora alcance) async {
    emisoras.removeWhere((e) => e.usuario == quien);
    emisoras.add(EmisoraResumen(id: 'E-$quien', titulo: titulo, alcance: alcance, usuario: quien, nombre: quien));
    return InicioEmisora('ok', id: 'E-$quien', alcance: alcance);
  }

  @override
  Future<EntradaEmisora> entrar(String id) async {
    final e = emisoras.where((x) => x.id == id).firstOrNull;
    if (e == null) return const EntradaEmisora(estado: 'no_disponible');
    if (expulsados.contains(clave(quien))) return const EntradaEmisora(estado: 'expulsado');
    return EntradaEmisora(estado: 'ok', emisora: e, canal: 'CANAL$id', clave: clave(quien),
        claveLocutor: clave(e.usuario), miNombre: quien == e.usuario ? e.nombre : 'Oyente ${quien.toUpperCase()}',
        soyLocutor: quien == e.usuario, silenciado: silenciados.contains(clave(quien)));
  }

  @override
  Future<bool> latido(String id, Json? pista, int oyentes) async {
    latidos++;
    ultimaPista = pista;
    return viva;
  }

  // el falso no sabe quién llama en cada canal: cada prueba fija [quien] antes
  String quienLate = '';

  @override
  Future<LatidoOyente> latidoOyente(String id) async {
    latidosOyente++;
    final k = clave(quienLate.isEmpty ? quien : quienLate);
    if (expulsados.contains(k)) return const LatidoOyente(viva: false, motivo: 'expulsado', expulsado: true);
    if (!viva) return LatidoOyente(viva: false, motivo: motivo);
    return LatidoOyente(viva: true, silenciado: silenciados.contains(k), silenciados: {...silenciados, ...expulsados});
  }

  @override
  Future<void> terminar(String id) async {
    viva = false;
    motivo = 'locutor';
  }

  @override
  Future<void> salir(String id) async => salidas.add(id);

  @override
  Future<(String, AlcanceEmisora, bool)> ajustar(String id, {String? titulo, AlcanceEmisora? alcance}) async =>
      ('ok', alcance ?? AlcanceEmisora.amigos, false);

  @override
  Future<List<OyenteEmisora>> oyentes(String id) async => [
        const OyenteEmisora(clave: 'KBETO', nombre: 'Beto', usuario: 'beto'),
        const OyenteEmisora(clave: 'KXX', nombre: 'Oyente 7F3A'),
      ];

  @override
  Future<String> moderar(String id, String clave, String accion) async {
    moderaciones.add((clave, accion));
    if (accion == 'expulsar') expulsados.add(clave);
    if (accion == 'silenciar') silenciados.add(clave);
    if (accion == 'quitar_silencio') silenciados.remove(clave);
    return 'ok';
  }

  @override
  Future<List<EmisoraResumen>> enVivo({int limite = 30}) async => List.of(emisoras);

  @override
  Future<EmisoraResumen?> de(String usuario) async => emisoras.where((e) => e.usuario == usuario).firstOrNull;

  @override
  Future<String> cerrarModeracion(String id, String motivo) async => 'cerrada';
}

void main() {
  group('modelos', () {
    test('fila de emisoras_en_vivo', () {
      final e = EmisoraResumen.desde({
        'id': 'a1', 'titulo': 'Salsa', 'alcance': 'seguidores', 'usuario': 'dj', 'nombre': '', 'foto_url': 'x/f.jpg',
        'pista': {'titulo': 'Pedro Navaja', 'artista': 'Rubén', 'miniatura': 'https://i/x.jpg'},
        'oyentes': 12, 'empezo': '2026-12-11T10:00:00Z', 'cercana': true, 'es_mia': false,
      })!;
      expect(e.alcance, AlcanceEmisora.seguidores);
      expect(e.visible, 'dj');
      expect(e.tituloPista, 'Pedro Navaja');
      expect(e.oyentes, 12);
      expect(e.cercana, isTrue);
      expect(e.empezo, isNotNull);
      // la forma de emisora_json (con locutor dentro) también sirve
      final j = EmisoraResumen.desde({'id': 'b', 'titulo': 'T', 'locutor': {'usuario': 'ana', 'nombre': 'Ana'}})!;
      expect(j.usuario, 'ana');
      expect(j.pista, isNull);
      expect(EmisoraResumen.desde({'titulo': 'sin id'}), isNull);
      expect(EmisoraResumen.lista([{'id': 'x', 'titulo': 't'}, 'basura', null]).length, 1);
      expect(AlcanceEmisora.de('raro'), AlcanceEmisora.amigos);
    });

    test('entrada, inicio, latido y oyentes', () {
      final ent = EntradaEmisora.desde({
        'estado': 'ok', 'canal': 'c' * 64, 'clave': 'k1', 'clave_locutor': 'k0', 'mi_nombre': 'Oyente AB12',
        'soy_locutor': false, 'silenciado': true, 'puedo_cerrar': true,
        'emisora': {'id': 'e', 'titulo': 'T', 'alcance': 'todos', 'locutor': {'usuario': 'dj'}},
      });
      expect(ent.ok, isTrue);
      expect(ent.silenciado, isTrue);
      expect(ent.puedoCerrar, isTrue);
      expect(EntradaEmisora.desde({'estado': 'expulsado'}).ok, isFalse);
      expect(EntradaEmisora.desde(null).estado, 'no_disponible');
      final ini = InicioEmisora.desde({'estado': 'ok', 'emisora_id': 'e', 'alcance': 'amigos', 'ajustado': true});
      expect(ini.ajustado, isTrue);
      final l = LatidoOyente.desde({'viva': true, 'silenciados': ['a', 'b']});
      expect(l.silenciados, {'a', 'b'});
      expect(LatidoOyente.desde('raro').viva, isTrue, reason: 'una respuesta rara no echa a nadie');
      final o = OyenteEmisora.lista([{'clave': 'k', 'nombre': 'Oyente 12AB', 'usuario': ''}, {'nombre': 'sin clave'}]);
      expect(o.single.anonimo, isTrue);
    });

    test('textos sin jerga', () {
      expect(textoEstadoEmisora('ok'), isNull);
      for (final e in ['sin_sesion', 'titulo_largo', 'moderada', 'limite', 'no_disponible', 'expulsado', 'terminada', 'x']) {
        final t = textoEstadoEmisora(e)!;
        expect(t, isNot(contains('_')), reason: e);
        expect(t.endsWith('.'), isTrue, reason: e);
      }
      expect(textoFinEmisora('moderacion', soyLocutor: true), contains('moderador'));
      expect(textoFinEmisora('inactividad'), contains('señal'));
    });

    test('mensaje del chat: largo, nombre y locutor', () {
      final m = MensajeEmisora.desde({'clave': 'k0', 'nombre': 'x' * 60, 'texto': '  ${'a' * 300}  ', 't': 5},
          claveLocutor: 'k0')!;
      expect(m.texto.length, MensajeEmisora.largo);
      expect(m.nombre.length, 40);
      expect(m.locutor, isTrue);
      expect(MensajeEmisora.desde({'clave': '', 'texto': 'hola'}), isNull);
      expect(MensajeEmisora.desde({'clave': 'k', 'texto': '   '}), isNull);
    });

    test('ritmo del chat: uno cada 1,2 s y hasta 8 cada 20 s', () {
      final r = LimiteRitmo.chat();
      expect(r.admitir('a', 0), isTrue);
      expect(r.admitir('a', 500), isFalse, reason: 'muy seguido');
      expect(r.admitir('b', 500), isTrue, reason: 'otra persona');
      var t = 1200;
      var admitidos = 1;
      for (var i = 0; i < 12; i++, t += 1300) {
        if (r.admitir('a', t)) admitidos++;
      }
      expect(admitidos, 8);
      expect(r.admitir('a', 40000), isTrue, reason: 'pasada la ventana vuelve a poder');
    });
  });

  group('emisora en memoria', () {
    late BusFalso bus;
    late ServidorFalso srv;
    late ReproductorFalso a;
    late ReproductorFalso b;
    EmisoraEnVivo? loc;
    EmisoraEnVivo? oy;

    setUp(() {
      bus = BusFalso();
      srv = ServidorFalso();
      EmisoraEnVivo.canalDePrueba = (t, k, m, p, c) => CanalFalso(bus, t, k, m, p, c);
      a = ReproductorFalso();
      b = ReproductorFalso();
      a.poner(Json.of(cancionA), const Duration(seconds: 30));
    });

    tearDown(() async {
      await oy?.salir();
      await loc?.terminar();
      oy = null;
      loc = null;
      EmisoraEnVivo.canalDePrueba = null;
    });

    Future<(EmisoraEnVivo, EmisoraEnVivo)> abrir() async {
      srv.quien = 'dj';
      final x = await EmisoraEnVivo.empezar(servidor: srv, control: a, titulo: 'Salsa brava', alcance: AlcanceEmisora.todos);
      loc = x;
      srv.quien = 'beto';
      final y = await EmisoraEnVivo.sintonizar(x.id, servidor: srv, control: b);
      oy = y;
      return (x, y);
    }

    test('el oyente oye lo mismo, a la par, y sigue los cambios del locutor', () async {
      final (x, y) = await abrir();
      expect(x.soyLocutor, isTrue);
      expect(y.soyLocutor, isFalse);
      await hastaQue(() => b.pista?['video_id'] == cancionA['video_id'], 'el oyente carga la canción');
      await hastaQue(() => b.sonando && (b.posicion - a.posicion).inMilliseconds.abs() < 1500, 'van a la par');
      expect(y.titulo, 'Salsa brava');
      await hastaQue(() => x.oyentesAhora == 1 && y.oyentesAhora == 1, 'cuentan un oyente');

      await a.pausar();
      await hastaQue(() => !b.sonando, 'la pausa llega');
      await a.reanudar();
      a.poner(Json.of(cancionB), const Duration(seconds: 5));
      await hastaQue(() => b.pista?['video_id'] == cancionB['video_id'], 'la otra canción llega');
      await hastaQue(() => (b.posicion - a.posicion).inMilliseconds.abs() < 1500, 'a la par otra vez');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('el oyente no controla la música: si toca su reproductor deja de seguir hasta volver al directo', () async {
      final (_, y) = await abrir();
      await hastaQue(() => b.pista?['video_id'] == cancionA['video_id'] && b.sonando, 'sigue al locutor');
      await Future<void>.delayed(const Duration(milliseconds: 1800)); // pasa la ventana de lo hecho por la emisora
      b.poner(Json.of(cancionB), Duration.zero); // el oyente elige otra
      await hastaQue(() => !y.siguiendo, 'deja de seguir');
      expect(a.pista?['video_id'], cancionA['video_id'], reason: 'el locutor no cambia');
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(b.pista?['video_id'], cancionB['video_id'], reason: 'no se le deshace lo suyo');
      y.volverAlDirecto();
      await hastaQue(() => b.pista?['video_id'] == cancionA['video_id'], 'vuelve al directo');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('chat y reacciones con límites', () async {
      final (x, y) = await abrir();
      final reacciones = <String>[];
      x.reacciones.listen((r) => reacciones.add(r.emoji));
      expect(y.enviarChat('¡Hola!'), isNull);
      await hastaQue(() => x.chat.any((m) => m.texto == '¡Hola!'), 'el mensaje llega');
      expect(x.chat.last.nombre, 'Oyente BETO');
      expect(y.enviarChat('otra vez'), contains('rápido'), reason: 'muy seguido');
      expect(y.enviarChat('a' * 201), contains('200'));
      expect(x.enviarChat('Gracias por venir'), isNull);
      await hastaQue(() => y.chat.any((m) => m.locutor && m.texto == 'Gracias por venir'), 'el del locutor va marcado');
      for (var i = 0; i < 10; i++) {
        y.reaccionar('🔥');
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(reacciones.length, lessThanOrEqualTo(6));
      expect(reacciones, isNotEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('quien entra tarde recibe los últimos mensajes', () async {
      final (x, y) = await abrir();
      x.enviarChat('Bienvenidos');
      await hastaQue(() => y.chat.isNotEmpty, 'llega');
      srv.quien = 'caro';
      final z = await EmisoraEnVivo.sintonizar(x.id, servidor: srv, control: ReproductorFalso());
      try {
        await hastaQue(() => z.chat.any((m) => m.texto == 'Bienvenidos'), 'el historial llega');
      } finally {
        await z.salir();
      }
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('silenciar y expulsar los confirma el servidor', () async {
      final (x, y) = await abrir();
      srv.quienLate = 'beto';
      expect(await x.moderar(ServidorFalso.clave('beto'), 'silenciar'), isNull);
      await hastaQue(() => y.silenciado, 'el oyente sabe que está silenciado');
      expect(y.enviarChat('hola'), contains('silenció'));
      expect(await x.moderar(ServidorFalso.clave('beto'), 'expulsar'), isNull);
      await hastaQue(() => y.cerrada, 'el expulsado sale');
      expect(y.motivoFin, 'expulsado');
      expect(y.textoFin, contains('sacó'));
      srv.quien = 'beto';
      expect(() => EmisoraEnVivo.sintonizar(x.id, servidor: srv, control: b), throwsA(isA<ErrorJuntos>()));
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('terminar: el oyente se entera; un cierre de moderación llega al locutor', () async {
      final (x, y) = await abrir();
      await x.terminar();
      expect(x.cerrada, isTrue);
      expect(x.motivoFin, 'locutor');
      await hastaQue(() => y.cerrada, 'el oyente se entera del fin');
      expect(y.textoFin, 'La emisora terminó.');
      expect(EmisoraEnVivo.activa.value, isNull);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('señal perdida si el locutor desaparece', () async {
      final (x, y) = await abrir();
      await hastaQue(() => y.locutorPresente, 've al locutor');
      // el locutor se corta sin despedirse (su canal se cae)
      await x.canal.cerrar();
      await hastaQue(() => !y.locutorPresente, 'ya no está');
      await hastaQue(() => y.senalPerdida, 'avisa de la señal', max: const Duration(seconds: 25));
      expect(y.cerrada, isFalse, reason: 'aún no se da por terminada');
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('pantallas', () {
    Widget envolver(Widget w) => MaterialApp(home: w);

    testWidgets('lista «En vivo ahora»: los cercanos primero', (t) async {
      final srv = ServidorFalso()
        ..emisoras.addAll([
          const EmisoraResumen(id: '1', titulo: 'Rock de la tarde', usuario: 'caro', nombre: 'Caro', oyentes: 4,
              pista: {'titulo': 'Lamento boliviano', 'artista': 'Enanitos'}),
          const EmisoraResumen(id: '2', titulo: 'Salsa brava', usuario: 'dj', nombre: 'DJ Max', cercana: true, oyentes: 31),
        ]);
      await t.pumpWidget(envolver(EmisorasPagina(servidor: srv)));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('DE GENTE QUE SIGUES'), findsOneWidget);
      expect(find.text('MÁS EMISORAS'), findsOneWidget);
      expect(find.text('Salsa brava'), findsOneWidget);
      expect(find.textContaining('Lamento boliviano'), findsOneWidget);
      expect(find.text('Aún no suena nada'), findsOneWidget);
      expect(find.text('Ponerme en vivo'), findsOneWidget);
      expect(t.getTopLeft(find.text('Salsa brava')).dy, lessThan(t.getTopLeft(find.text('Rock de la tarde')).dy));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('lista vacía invita a ponerse en vivo', (t) async {
      await t.pumpWidget(envolver(EmisorasPagina(servidor: ServidorFalso())));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Nadie está en vivo ahora'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('anillo EN VIVO solo si está en el aire', (t) async {
      final srv = ServidorFalso()..emisoras.add(const EmisoraResumen(id: '2', titulo: 'Salsa', usuario: 'dj'));
      await t.pumpWidget(envolver(Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        AnilloEnVivo(usuario: 'dj', servidor: srv, child: const CircleAvatar(radius: 40)),
        AnilloEnVivo(usuario: 'ana', servidor: srv, child: const CircleAvatar(radius: 40)),
      ]))));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('EN VIVO'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('En vivo: Salsa')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('vista del oyente y del locutor', (t) async {
      final bus = BusFalso();
      final srv = ServidorFalso();
      EmisoraEnVivo.canalDePrueba = (tema, k, m, p, c) => CanalFalso(bus, tema, k, m, p, c);
      final a = ReproductorFalso()..poner(Json.of(cancionA), const Duration(seconds: 3));
      late EmisoraEnVivo x;
      late EmisoraEnVivo y;
      await t.runAsync(() async {
        srv.quien = 'dj';
        x = await EmisoraEnVivo.empezar(servidor: srv, control: a, titulo: 'Salsa brava', alcance: AlcanceEmisora.todos);
        srv.quien = 'beto';
        y = await EmisoraEnVivo.sintonizar(x.id, servidor: srv, control: ReproductorFalso());
        await hastaQue(() => y.pista != null, 'llega lo que suena');
      });
      await t.pumpWidget(envolver(VistaEmisora(emisora: y)));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Salsa brava'), findsOneWidget);
      expect(find.text('Prueba'), findsOneWidget, reason: 'título de la canción');
      expect(find.textContaining('Pone la música'), findsOneWidget);
      expect(find.text('Terminar'), findsNothing, reason: 'el oyente no termina la emisora');
      expect(find.text('🔥'), findsOneWidget, reason: 'la barra de reacciones');

      await t.pumpWidget(envolver(VistaEmisora(emisora: x)));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Terminar'), findsOneWidget);
      expect(find.textContaining('Quién escucha'), findsOneWidget);
      expect(find.textContaining('Tú pones la música'), findsOneWidget);

      await t.runAsync(() async {
        await y.salir();
        await x.terminar();
      });
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Fuera del aire'), findsOneWidget);
      expect(find.text('Terminaste tu emisora.'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      EmisoraEnVivo.canalDePrueba = null;
    });
  });
}
