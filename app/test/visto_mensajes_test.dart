// «Visto» en los mensajes (supabase/visto_mensajes.sql): lo que se pide a la base, cómo se leen sus
// respuestas y las pantallas (chat privado en vivo, «Visto por N» e «Info del mensaje» en grupos, el
// interruptor de privacidad). Sin red: una sesión falsa que responde como la base.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/chat.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/grupos.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/grupos_pagina.dart';
import 'package:caudal/ui/paginas/mensajes_pagina.dart';
import 'package:caudal/ui/paginas/visto_ui.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  Future<void> pausar() async {}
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

/// Hoy a las [h]:[m] (hora local), en el formato de la base.
String _hoy(int h, int m) {
  final a = DateTime.now();
  return DateTime(a.year, a.month, a.day, h, m).toUtc().toIso8601String();
}

Map<String, dynamic> _mensajeGrupo(int id, {String autor = 'ana', bool mio = false, String texto = 'hola'}) => {
      'id': id, 'texto': texto, 'pista': null, 'audio': null, 'audio_seg': null, 'fijado': false, 'oculto': false,
      'creado': _hoy(0, id), 'mio': mio,
      'autor': {'id': 'id-$autor', 'usuario': autor, 'nombre': autor.toUpperCase(), 'foto_url': '', 'rol': 'miembro'},
    };

class _Sesion extends Sesion {
  _Sesion() : super('yo', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));
  final llamadas = <(String, Map)>[];
  List<Map> mensajesChat = [];
  List<Map> mensajesGrupo = [];
  Object? visto;
  List<Map> vistosGrupo = [];
  bool confirmaciones = true;
  bool sinVisto = false;

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    final c = Map<String, dynamic>.from((cuerpo as Map?) ?? const {});
    final nombre = ruta.replaceFirst('rpc/', '');
    llamadas.add((nombre, c));
    if (nombre.startsWith('mensajes?')) return nombre.contains('id=gt.') ? [] : mensajesChat.reversed.toList();
    if (sinVisto && {'chat_visto', 'grupo_vistos', 'mis_chats_v2', 'mi_ajuste_confirmaciones'}.contains(nombre)) {
      throw const ErrorNube('No se encontró la función.');
    }
    switch (nombre) {
      case 'chat_visto':
        return visto;
      case 'mi_ajuste_confirmaciones':
        return confirmaciones;
      case 'ajustar_confirmaciones':
        confirmaciones = c['p_activar'] == true;
        return confirmaciones;
      case 'grupo_mensajes':
        return mensajesGrupo.reversed.toList();
      case 'grupo_mensajes_desde':
      case 'grupo_fijados':
        return [];
      case 'grupo_vistos':
        return vistosGrupo;
      case 'grupo_visto_mensaje':
        return {
          'id': c['p_mensaje'], 'total': 3,
          'vistos': [
            {'id': 'id-beto', 'usuario': 'beto', 'nombre': 'Beto', 'foto_url': '', 'cuando': _hoy(14, 32)},
            {'id': 'id-caro', 'usuario': 'caro', 'nombre': 'Caro', 'foto_url': '', 'cuando': _hoy(14, 30)},
          ],
          'faltan': [{'id': 'id-eva', 'usuario': 'eva', 'nombre': 'Eva', 'foto_url': ''}],
        };
    }
    return null;
  }
}

late _Sesion _nube;

Future<Servicios> _servicios() async {
  _nube = _Sesion();
  return Servicios(
    cuenta: Cuenta(id: 'yo', usuario: 'yo', nombre: 'Yo', sesion: _nube),
    ajustes: await Ajustes.cargar('prueba'),
    coleccion: _Coleccion(),
    reproductor: _Reproductor(),
    streams: _Streams(),
    descargas: _Descargas(),
    cerrarSesion: () async {},
  );
}

Future<void> _montar(WidgetTester t, Widget hijo, Servicios s, {Size tam = const Size(411, 900)}) async {
  t.view.physicalSize = tam * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: s,
    child: MaterialApp(scaffoldMessengerKey: s.mensajero, theme: temaCaudal(), home: Scaffold(body: hijo)),
  ));
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _desmontar(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 4));
}

final _chat = ResumenChat(id: 'c1', otro: 'id-ana', usuario: 'ana', nombre: 'Ana', ultimo: DateTime.now());

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Chat.volverAProbarVisto();
  });

  group('servicio', () {
    test('el visto se lee de la base y solo cuenta mensajes anteriores a esa hora', () {
      final v = EstadoVisto.desde({'activo': true, 'mias': true, 'visto': '2026-12-11T19:32:00Z', 'ultimo_mio': 7,
        'ultimo_mio_visto': true})!;
      final antes = Mensaje(id: 1, autor: 'yo', texto: 'a', creado: DateTime.utc(2026, 12, 11, 19, 30).toLocal());
      final despues = Mensaje(id: 2, autor: 'yo', texto: 'b', creado: DateTime.utc(2026, 12, 11, 19, 40).toLocal());
      expect(v.vio(antes), isTrue);
      expect(v.vio(despues), isFalse);
      final apagado = EstadoVisto.desde({'activo': false, 'mias': false, 'visto': null})!;
      expect(apagado.vio(antes), isFalse);
      expect(apagado.mias, isFalse);
      expect(EstadoVisto.desde(null), isNull);
    });

    test('la lista trae el check (y sin él con una base vieja)', () {
      final c = ResumenChat.desde({'id': '1', 'otro': '2', 'usuario': 'ana', 'ultimo': '2026-12-11T10:00:00Z',
        'ultimo_autor': 'yo', 'ultimo_visto': true, 'confirmaciones': true}, 'yo');
      expect(c.ultimoMio && c.ultimoVisto && c.confirmaciones, isTrue);
      final viejo = ResumenChat.desde({'id': '1', 'otro': '2', 'usuario': 'ana', 'ultimo': '2026-12-11T10:00:00Z',
        'ultimo_autor': 'yo'}, 'yo');
      expect(viejo.ultimoVisto || viejo.confirmaciones, isFalse);
    });

    test('textos de la hora', () {
      final ahora = DateTime(2026, 12, 11, 20);
      expect(textoVisto(DateTime(2026, 12, 11, 14, 32), ahora: ahora), 'Visto 14:32');
      expect(textoVisto(DateTime(2026, 12, 10, 9, 5), ahora: ahora), 'Visto ayer a las 09:05');
      expect(textoVisto(DateTime(2026, 12, 7, 9, 5), ahora: ahora), 'Visto el lunes a las 09:05');
      expect(textoVisto(DateTime(2026, 12, 1, 9, 5), ahora: ahora), 'Visto el 1/12 a las 09:05');
      expect(cuandoCorto(DateTime(2026, 12, 10, 9, 5), ahora: ahora), 'ayer, 09:05');
    });

    test('«Visto por N» de grupos', () {
      expect(const VistosGrupo(0, 3).texto, '');
      expect(const VistosGrupo(2, 3).texto, 'Visto por 2');
      expect(const VistosGrupo(3, 3).texto, 'Visto por todos');
      expect(const VistosGrupo(1, 1).texto, 'Visto por 1');
    });

    test('grupos: se piden solo mis ids (los 100 más nuevos) y una base vieja no rompe', () async {
      final n = _Sesion()..vistosGrupo = [{'id': 5, 'vistos': 2, 'total': 3}];
      final api = Grupos(n);
      final r = await api.vistos('g1', [5, 3, -1]);
      expect(r[5], const VistosGrupo(2, 3));
      expect(n.llamadas.last.$2, {'p_grupo': 'g1', 'p_ids': [5, 3]});
      final vieja = Grupos(_Sesion()..sinVisto = true);
      expect(await vieja.vistos('g1', [1]), isEmpty);
      expect(await vieja.vistos('g1', [1]), isEmpty);
    });

    test('chat: con una base vieja la lista usa mis_chats de siempre', () async {
      final n = _Sesion()..sinVisto = true;
      await Chat(n).misChats();
      expect(n.llamadas.map((l) => l.$1), ['mis_chats_v2', 'mis_chats']);
      expect(await Chat(n).visto('c1'), isNull);
    });
  });

  group('pantallas', () {
    testWidgets('chat privado: «Enviado» y pasa a «Visto 14:32» en vivo, sin recargar', (t) async {
      final s = await _servicios();
      _nube.mensajesChat = [
        {'id': 1, 'autor': 'id-ana', 'texto': 'Hola', 'creado': _hoy(13, 0)},
        {'id': 2, 'autor': 'yo', 'texto': 'Qué tal', 'creado': _hoy(14, 0)},
      ];
      _nube.visto = {'activo': true, 'mias': true, 'visto': _hoy(13, 1), 'ultimo_mio': 2, 'ultimo_mio_visto': false};
      await _montar(t, ConversacionPagina(chat: _chat), s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Enviado'), findsOneWidget);
      expect(find.byIcon(Icons.done_rounded), findsWidgets);
      // Ana abre el chat: en el siguiente sondeo (3 s) cambia solo
      _nube.visto = {'activo': true, 'mias': true, 'visto': _hoy(14, 32), 'ultimo_mio': 2, 'ultimo_mio_visto': true};
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Visto 14:32'), findsOneWidget);
      expect(find.text('Enviado'), findsNothing);
      expect(find.byIcon(Icons.done_all_rounded), findsWidgets);
      await _desmontar(t);
    });

    testWidgets('chat privado con las confirmaciones apagadas: «Enviado» y al tocarlo se explica', (t) async {
      final s = await _servicios();
      _nube.mensajesChat = [{'id': 2, 'autor': 'yo', 'texto': 'Qué tal', 'creado': _hoy(14, 0)}];
      _nube.visto = {'activo': false, 'mias': false, 'visto': null, 'ultimo_mio': 2, 'ultimo_mio_visto': false};
      await _montar(t, ConversacionPagina(chat: _chat), s);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Enviado'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Apagaste las confirmaciones de lectura'), findsOneWidget);
      await _desmontar(t);
    });

    testWidgets('chat privado con una base vieja: nada nuevo', (t) async {
      final s = await _servicios();
      _nube.sinVisto = true;
      _nube.mensajesChat = [{'id': 2, 'autor': 'yo', 'texto': 'Qué tal', 'creado': _hoy(14, 0)}];
      await _montar(t, ConversacionPagina(chat: _chat), s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Enviado'), findsNothing);
      expect(find.byIcon(Icons.done_rounded), findsNothing);
      await _desmontar(t);
    });

    testWidgets('grupo: «Visto por 2» en mis mensajes y la hoja «Info del mensaje»', (t) async {
      final s = await _servicios();
      _nube.mensajesGrupo = [_mensajeGrupo(1, texto: 'Hola gente'), _mensajeGrupo(2, autor: 'yo', mio: true, texto: 'Yo voy')];
      _nube.vistosGrupo = [{'id': 2, 'vistos': 2, 'total': 3}];
      await _montar(t, GrupoPagina(grupo: Grupo.desde({'id': 'g1', 'nombre': 'Los panas', 'tipo': 'abierto', 'miembros': 4,
        'rol': 'miembro'})), s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Visto por 2'), findsOneWidget);
      // ajenos: nunca se piden
      expect(_nube.llamadas.firstWhere((l) => l.$1 == 'grupo_vistos').$2['p_ids'], [2]);
      await t.longPress(find.text('Yo voy'));
      await t.pumpAndSettle();
      await t.tap(find.text('Info del mensaje'));
      await t.pumpAndSettle();
      expect(find.text('Visto por 2'), findsWidgets);
      expect(find.text('Beto'), findsOneWidget);
      expect(find.text('14:32'), findsOneWidget);
      expect(find.text('Aún no lo ven (1)'), findsOneWidget);
      expect(find.text('Eva'), findsOneWidget);
      await _desmontar(t);
    });

    testWidgets('grupo: el mensaje ajeno no ofrece «Info del mensaje»', (t) async {
      final s = await _servicios();
      _nube.mensajesGrupo = [_mensajeGrupo(1, texto: 'Hola gente')];
      await _montar(t, GrupoPagina(grupo: Grupo.desde({'id': 'g1', 'nombre': 'Los panas', 'tipo': 'abierto', 'miembros': 4,
        'rol': 'miembro'})), s);
      await t.pump(const Duration(milliseconds: 300));
      await t.longPress(find.text('Hola gente'));
      await t.pumpAndSettle();
      expect(find.text('Info del mensaje'), findsNothing);
      await _desmontar(t);
    });

    testWidgets('el interruptor «Confirmaciones de lectura» se guarda en la nube', (t) async {
      final s = await _servicios();
      await _montar(t, const SingleChildScrollView(child: InterruptorConfirmacionesLectura()), s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Confirmaciones de lectura'), findsOneWidget);
      await t.tap(find.byType(Switch));
      await t.pump(const Duration(milliseconds: 300));
      expect(_nube.llamadas.last.$1, 'ajustar_confirmaciones');
      expect(_nube.llamadas.last.$2, {'p_activar': false});
      expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
      await _desmontar(t);
    });

    testWidgets('el interruptor no aparece con una base vieja', (t) async {
      final s = await _servicios();
      _nube.sinVisto = true;
      await _montar(t, const InterruptorConfirmacionesLectura(), s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Confirmaciones de lectura'), findsNothing);
      await _desmontar(t);
    });
  });
}
