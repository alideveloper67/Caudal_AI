// El aviso que baja desde arriba con la app abierta (responder ahí mismo, +N, se va solo, se descarta
// deslizando) y a dónde lleva el enlace de una etiqueta.

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/notificaciones.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/aviso_arriba.dart';
import 'package:caudal/ui/avisos_enlace.dart';
import 'package:caudal/ui/paginas/perfil_pagina.dart';
import 'package:caudal/ui/servicios.dart';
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

final _chat = AvisoApp.desde({
  'tipo': 'mensaje',
  'titulo': 'Ana',
  'texto': 'hola (+1 más)',
  'enlace': 'caudal://aviso?ir=chat&chat=c1&usuario=ana',
  'nombre': 'Ana',
  'usuario': 'ana',
  'foto_url': '',
  'conv_tipo': 'chat',
  'conv_id': 'c1',
  'es_grupo': false,
  'recientes': [
    {'autor': 'Ana', 'foto_url': '', 'texto': 'hola', 'ms': 1700000000000},
    {'autor': 'Ana', 'foto_url': '', 'texto': '¿vienes?', 'ms': 1700000060000},
  ],
});

final _grupoConFotos = AvisoApp.desde({
  'tipo': 'grupo',
  'titulo': 'Rockeros',
  'texto': 'Dani: temazo',
  'enlace': 'caudal://aviso?ir=grupo&id=g1',
  'nombre': 'Rockeros',
  'conv_tipo': 'grupo',
  'conv_id': 'g1',
  'es_grupo': true,
  'recientes': [
    {'autor': 'Beto', 'foto_url': 'https://x/beto.png', 'texto': 'hola', 'ms': 1},
    {'autor': 'Dani', 'foto_url': 'https://x/dani.png', 'texto': 'temazo', 'ms': 2},
  ],
});

// lo mismo sin fotos (en las pruebas no hay red para bajarlas)
final _grupoSinFotos = AvisoApp(
  tipo: _grupoConFotos.tipo,
  titulo: _grupoConFotos.titulo,
  texto: _grupoConFotos.texto,
  enlace: _grupoConFotos.enlace,
  nombre: _grupoConFotos.nombre,
  convTipo: 'grupo',
  convId: 'g1',
  esGrupo: true,
  recientes: const [
    MensajeReciente(autor: 'Beto', texto: 'hola', ms: 1),
    MensajeReciente(autor: 'Dani', texto: 'temazo', ms: 2),
  ],
);

const _etiqueta = AvisoApp(
  tipo: 'etiqueta',
  titulo: 'Ana te etiquetó en su historia',
  texto: 'Toca para verla',
  enlace: 'caudal://aviso?ir=etiqueta&usuario=ana&tipo=historia',
  nombre: 'Ana',
  usuario: 'ana',
);

Future<Servicios> _montar(WidgetTester t, List<AvisoApp> avisos) async {
  final s = await _servicios();
  late BuildContext ctx;
  await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
    ctx = c;
    return const Scaffold(body: SizedBox.expand());
  })));
  final ok = mostrarAvisosEnApp(s, avisos, capa: () => Overlay.maybeOf(ctx, rootOverlay: true));
  expect(ok, isTrue);
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  return s;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('enlace de una etiqueta', () {
    test('lleva al perfil de quien etiquetó', () async {
      final d = DestinoAviso.leer(_etiqueta.enlace)!;
      final p = await paginaDeAviso(await _servicios(), d);
      expect(p, isA<PerfilPagina>());
      expect((p! as PerfilPagina).usuario, 'ana');
    });
  });

  group('aviso de arriba', () {
    testWidgets('enseña nombre, mensaje y «Responder», y se va solo', (t) async {
      await _montar(t, [_chat]);
      expect(find.text('Ana'), findsOneWidget);
      expect(find.text('¿vienes?'), findsOneWidget);
      expect(find.text('Responder'), findsOneWidget);
      await t.pump(AvisoArriba.duracion);
      await t.pumpAndSettle();
      expect(find.text('¿vienes?'), findsNothing);
    });

    testWidgets('mientras escribes no se cierra; sin sesión dice por qué', (t) async {
      await _montar(t, [_chat]);
      await t.tap(find.text('Responder'));
      await t.pump();
      expect(find.text('Escribe un mensaje'), findsOneWidget);
      await t.pump(const Duration(seconds: 8));
      expect(find.text('¿vienes?'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'ya voy');
      await t.tap(find.byTooltip('Enviar'));
      await t.pump();
      expect(find.text('Inicia sesión para responder.'), findsOneWidget);
      // se descarta deslizando hacia arriba
      await t.drag(find.text('Ana'), const Offset(0, -120));
      await t.pumpAndSettle();
      expect(find.text('¿vienes?'), findsNothing);
    });

    testWidgets('varios a la vez: el último con +N; etiquetas sin «Responder»', (t) async {
      await _montar(t, [_chat, _grupoSinFotos, _etiqueta]);
      expect(find.text('Ana te etiquetó en su historia'), findsOneWidget);
      expect(find.text('+2'), findsOneWidget);
      expect(find.text('Responder'), findsNothing);
      await t.pump(AvisoArriba.duracion);
      await t.pumpAndSettle();
    });

    testWidgets('grupo: «Grupo · Autor»', (t) async {
      await _montar(t, [_grupoSinFotos]);
      expect(find.text('Rockeros · Dani'), findsOneWidget);
      expect(find.text('temazo'), findsOneWidget);
      await t.pump(AvisoArriba.duracion);
      await t.pumpAndSettle();
    });
  });
}
