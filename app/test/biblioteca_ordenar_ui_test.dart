// Pantallas nuevas de la biblioteca (repetidas, listas inteligentes, búsqueda por ánimo, arreglar
// etiquetas) y lo nuevo de la barra de selección («Ordenar», «Mover»): que se vean sin
// desbordarse a 360 y 412 dp y que lo básico funcione.
import 'dart:typed_data';

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/duplicados.dart';
import 'package:caudal/nucleo/etiquetas_musicbrainz.dart';
import 'package:caudal/nucleo/listas_inteligentes.dart';
import 'package:caudal/nucleo/seleccion.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/comunes.dart';
import 'package:caudal/ui/paginas/busqueda_animo_vista.dart';
import 'package:caudal/ui/paginas/duplicados_pagina.dart';
import 'package:caudal/ui/paginas/etiquetas_pagina.dart';
import 'package:caudal/ui/paginas/lista_inteligente_pagina.dart';
import 'package:caudal/ui/seleccion_barra.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json _p(int n, {String? titulo, String artista = 'Artista con un nombre bastante largo'}) => {
      'tipo': 'pista', 'clave': 'yt:vid$n', 'video_id': 'vid$n',
      'titulo': titulo ?? 'Canción número $n con un título muy largo para ver si se corta bien',
      'artista': artista, 'miniatura': '', 'duracion': 200 + n,
    };

Json _r(Json p, {String animo = '', double? bpm, double? energia, bool meGusta = false}) => {
      'clave': p['clave'], 'titulo': p['titulo'], 'artista': p['artista'], 'me_gusta': meGusta,
      'descargada': false, 'genero': '', 'animo': animo, 'bpm': bpm, 'tonalidad': null, 'energia': energia,
      'reproducciones': 0, 'ultima_escucha': null, 'agregada': null, 'duracion': p['duracion'], 'fuente': 'youtube',
    };

class _R extends ChangeNotifier implements Reproductor {
  @override
  Json? actual;
  @override
  EstadoRepro estado = EstadoRepro.pausa;
  final reproducidas = <List<Json>>[];

  @override
  Future<void> reproducirLista(List<Json> pistas,
      {int inicio = 0, Json? contexto, bool? aleatorio, String? modo, Duration desde = Duration.zero}) async {
    reproducidas.add(pistas);
  }

  @override
  Future<void> agregarACola(List<Json> pistas) async {}

  @override
  Future<void> dispose() async => super.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Col extends ChangeNotifier implements Coleccion {
  final estados = <String, dynamic>{};
  final deLista = <int, List<Json>>{};
  final nombres = <int, String>{};

  @override
  bool meGusta(String? clave) => false;

  @override
  bool estaDescargada(Json pista) => false;

  @override
  Json? copiaLocal(String? videoId, {bool conVideo = false}) => null;

  @override
  Future<dynamic> estado(String clave) async => estados[clave];

  @override
  Future<void> guardarEstado(String clave, Object? valor) async => estados[clave] = valor;

  // «guardados» (desde el 02/12 las listas inteligentes viven aquí para viajar con la cuenta)
  final guardadosMap = <String, Json>{};

  @override
  bool guardado(String tipo, String id) => guardadosMap.containsKey('$tipo|$id');

  @override
  Future<void> guardar(Json el) async {
    guardadosMap['${el['tipo']}|${el['id']}'] = Map.of(el);
    notifyListeners();
  }

  @override
  Future<void> olvidar(String tipo, String id) async {
    guardadosMap.remove('$tipo|$id');
    notifyListeners();
  }

  @override
  Future<List<Json>> guardados([String? tipo]) async =>
      [for (final e in guardadosMap.entries) if (tipo == null || e.key.startsWith('$tipo|')) Map.of(e.value)];

  @override
  Future<List<Json>> listas() async =>
      [for (final e in nombres.entries) {'id': e.key, 'nombre': e.value, 'n': deLista[e.key]?.length ?? 0}];

  @override
  Future<List<Json>> pistasDeLista(int id) async => List.of(deLista[id] ?? const []);

  @override
  Future<List<String>> agregarAListaDetalle(int id, List<Json> nuevas) async {
    final ya = {for (final p in deLista[id] ?? const <Json>[]) '${p['clave']}'};
    final entran = [for (final p in nuevas) if (!ya.contains('${p['clave']}')) p];
    deLista[id] = [...?deLista[id], ...entran];
    return [for (final p in entran) '${p['clave']}'];
  }

  @override
  Future<int> agregarALista(int id, List<Json> nuevas) async => (await agregarAListaDetalle(id, nuevas)).length;

  @override
  Future<void> quitarVariasDeLista(int id, List<String> claves) async {
    deLista[id] = [for (final p in deLista[id] ?? const <Json>[]) if (!claves.contains('${p['clave']}')) p];
  }

  @override
  Future<void> moverEnLista(int id, List<String> claves) async {
    final por = {for (final p in deLista[id] ?? const <Json>[]) '${p['clave']}': p};
    deLista[id] = [for (final c in claves) if (por[c] != null) por[c]!];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Str implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Desc extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Un ffmpeg que no se usa (la búsqueda se finge y no se aplica nada).
class _SinFfmpeg implements HerramientasAudio {
  @override
  Future<bool> ffmpeg(List<String> args) async => false;
  @override
  Future<Json?> sondear(String archivo) async => {
        'format': {'tags': {'title': 'Bohemian Rhapsody (Official Video)', 'artist': 'Queen Official'}, 'duration': '355'},
        'streams': [
          {'codec_type': 'audio'},
        ],
      };
}

late _Col _c;
late _R _rep;
late Servicios _s;

Future<void> _montar(WidgetTester t, double ancho, Widget Function(Servicios) hijo) async {
  SharedPreferences.setMockInitialValues({});
  final ajustes = await Ajustes.cargar('prueba');
  _c = _Col();
  _rep = _R();
  _s = Servicios(
    cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
    ajustes: ajustes,
    coleccion: _c,
    reproductor: _rep,
    streams: _Str(),
    descargas: _Desc(),
    cerrarSesion: () async {},
  );
  t.view.physicalSize = Size(ancho, 780);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: _s,
    child: MaterialApp(
      theme: temaCaudal(),
      scaffoldMessengerKey: _s.mensajero,
      home: Builder(builder: (_) => hijo(_s)),
    ),
  ));
  await t.pump(const Duration(milliseconds: 300));
}

GrupoVista _grupo() => GrupoVista([
      MiembroDuplicado(pista: {..._p(1), 'archivo': '/m/a.mp3'}, accion: 'conservar', parecido: 1, esArchivo: true),
      MiembroDuplicado(pista: _p(2), accion: 'quitar', parecido: 0.97, esArchivo: false),
      MiembroDuplicado(pista: _p(3), accion: 'otra_version', parecido: 0.41, esArchivo: false),
    ], 0.97);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final ancho in [360.0, 412.0]) {
    group('a $ancho dp', () {
      testWidgets('Repetidas: grupos, % y solo la misma grabación marcada', (t) async {
        late BuscadorDuplicados b;
        await _montar(t, ancho, (s) {
          b = BuscadorDuplicados(s.coleccion, analizarEnHilo: false)
            ..grupos = [_grupo()]
            ..analizadas = 3;
          return DuplicadosPagina(buscador: b);
        });
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Suenan 97 % igual'), findsOneWidget);
        expect(find.text('Se conserva'), findsOneWidget);
        expect(find.text('La misma grabación'), findsOneWidget);
        final marcas = t.widgetList<Checkbox>(find.byType(Checkbox)).map((c) => c.value).toList();
        expect(marcas, [false, true, false]);
        // con algo marcado, las acciones de abajo
        expect(find.text('Quitar de listas'), findsOneWidget);
        expect(find.text('Borrar del teléfono'), findsOneWidget);
      });

      testWidgets('Repetidas: avance mientras escucha', (t) async {
        await _montar(t, ancho, (s) {
          final b = BuscadorDuplicados(s.coleccion, analizarEnHilo: false)
            ..trabajando = true
            ..fase = 'Escuchando canciones'
            ..hechas = 12
            ..total = 80;
          return DuplicadosPagina(buscador: b);
        });
        expect(t.takeException(), isNull);
        expect(find.text('Escuchando 12 de 80…'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
      });

      testWidgets('Lista inteligente: se abre, suena y entra en selección', (t) async {
        final pistas = [for (var i = 1; i <= 4; i++) _p(i)];
        final pares = [
          for (final (i, p) in pistas.indexed) (p, _r(p, bpm: 118.0 + i * 2, meGusta: true)),
        ];
        final def = nuevaListaInteligente('Para entrenar con un nombre larguísimo de verdad')
          ..['reglas'] = [
            {'campo': 'bpm', 'op': 'entre', 'valor': [120, 124]},
          ];
        await _montar(t, ancho, (s) {
          _c.estados[claveEstadoListas] = [def];
          return Stack(children: [
            ListaInteligentePagina(id: '${def['id']}', pares: pares),
            const Positioned(left: 0, right: 0, bottom: 0, child: BarraSeleccion()),
          ]);
        });
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('3 canciones'), findsOneWidget);
        expect(find.textContaining('Tempo (BPM) entre 120 y 124'), findsOneWidget);
        await t.tap(find.byTooltip('Seleccionar canciones'));
        await t.pumpAndSettle();
        expect(_s.seleccion.activa, isTrue);
        expect(find.text('Remix DJ'), findsOneWidget);
        expect(find.text('Ordenar'), findsOneWidget);
        expect(t.takeException(), isNull);
        _s.seleccion.salir();
        await t.pumpAndSettle();
      });

      testWidgets('Editor de reglas: cuenta en vivo y plantillas', (t) async {
        final pistas = [for (var i = 1; i <= 5; i++) _p(i)];
        final pares = [for (final (i, p) in pistas.indexed) (p, _r(p, bpm: 100.0 + i * 10, meGusta: i.isEven))];
        await _montar(t, ancho, (s) => EditorListaInteligente(pares: pares));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        // la nueva empieza con «Me gusta es sí»: 3 de las 5 (i = 0, 2, 4)
        expect(find.text('Entran 3 canciones de tu biblioteca'), findsOneWidget);
        await t.tap(find.text('Nunca escuchadas'));
        await t.pumpAndSettle();
        expect(find.text('Entran 5 canciones de tu biblioteca'), findsOneWidget);
        await t.tap(find.text('Añadir regla'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });

      testWidgets('Por ánimo: explicación, motivos y canciones ordenadas', (t) async {
        final a = _p(1, titulo: 'Lluvia'), b = _p(2, titulo: 'Fiesta'), c = _p(3, titulo: 'Gris');
        final pares = [
          (a, _r(a, animo: 'triste', bpm: 104, energia: 0.45)),
          (b, _r(b, animo: 'fiesta', bpm: 124, energia: 0.9)),
          (c, _r(c, animo: 'triste', bpm: 72, energia: 0.2)),
        ];
        await _montar(t, ancho, (s) => Scaffold(
            body: BusquedaAnimoVista(frase: 'noche lluviosa, triste pero no lenta', pares: pares)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('triste · energía media · 95–115 BPM'), findsOneWidget);
        expect(find.textContaining('104 BPM'), findsOneWidget);
        expect(find.text('Descubrir nuevas con este ánimo'), findsOneWidget);
      });

      testWidgets('Por ánimo: si no entiende, propone ejemplos', (t) async {
        String? elegida;
        await _montar(t, ancho, (s) => Scaffold(
            body: BusquedaAnimoVista(frase: 'asdf qwer', pares: const [], alElegirFrase: (f) => elegida = f)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('No entendí qué ánimo buscas'), findsOneWidget);
        await t.tap(find.text('tranquila para estudiar'));
        expect(elegida, 'tranquila para estudiar');
      });

      testWidgets('Arreglar etiquetas: antes y después, con carátula', (t) async {
        final pista = {..._p(1, titulo: 'Bohemian Rhapsody (Official Video)', artista: 'Queen Official'),
          'archivo': '/m/bohemian.mp3', 'descarga_id': 7};
        final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
        await _montar(t, ancho, (s) => EtiquetasPagina(
              pistas: [pista],
              herramientas: _SinFfmpeg(),
              buscar: (_) async => ([
                {'titulo': 'Bohemian Rhapsody', 'artista': 'Queen', 'album': 'A Night at the Opera', 'anio': 1975,
                  'pista': 11, 'pistas': 12, 'confianza': 0.98},
              ], jpeg),
            ));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.tap(find.byTooltip('Buscar en MusicBrainz'));
        await t.pumpAndSettle();
        expect(find.text('Título'), findsOneWidget);
        expect(find.text('Álbum'), findsOneWidget);
        expect(find.text('Carátula'), findsOneWidget);
        expect(find.text('Aplicar'), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('Barra de selección: «Ordenar» por título y «Mover» a otra lista', (t) async {
        final pistas = [_p(3, titulo: 'Cumbia'), _p(1, titulo: 'Árbol'), _p(2, titulo: 'balada')];
        List<Json>? ordenadas;
        late ListaSeleccionable lista;
        await _montar(t, ancho, (s) {
          _c.nombres.addAll({1: 'Mía', 2: 'Para correr'});
          _c.deLista[1] = List.of(pistas);
          lista = ListaSeleccionable(
            visibles: () => pistas,
            reordenar: (n) async => ordenadas = n,
            listaPropia: 1,
          );
          return Scaffold(
            body: Stack(children: [
              ListView(children: [
                for (final p in pistas) FilaPista(pista: p, alPulsar: () {}, listaSel: lista),
              ]),
              const Positioned(left: 0, right: 0, bottom: 0, child: BarraSeleccion()),
            ]),
          );
        });
        _s.seleccion.entrar(pistas.first, lista: lista);
        _s.seleccion.todas();
        await t.pumpAndSettle();
        expect(find.text('Ordenar'), findsOneWidget);
        expect(find.text('Mover'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tap(find.text('Ordenar'));
        await t.pumpAndSettle();
        expect(find.text('Título (A-Z)'), findsOneWidget);
        await t.tap(find.text('Título (A-Z)'));
        await t.pumpAndSettle();
        expect([for (final p in ordenadas!) p['titulo']], ['Árbol', 'balada', 'Cumbia']);
        expect(_s.seleccion.activa, isFalse);

        // mover dos a «Para correr»: salen de «Mía» y «Deshacer» las devuelve en su orden
        _s.seleccion.entrar(pistas[0], lista: lista);
        _s.seleccion.alternar(pistas[2]);
        await t.pumpAndSettle();
        await t.tap(find.text('Mover'));
        await t.pumpAndSettle();
        await t.tap(find.text('Para correr'));
        await t.pumpAndSettle();
        expect([for (final p in _c.deLista[2]!) p['clave']], ['yt:vid3', 'yt:vid2']);
        expect([for (final p in _c.deLista[1]!) p['clave']], ['yt:vid1']);
        await t.tap(find.text('Deshacer'));
        await t.pumpAndSettle();
        expect(_c.deLista[2], isEmpty);
        expect([for (final p in _c.deLista[1]!) p['clave']], ['yt:vid3', 'yt:vid1', 'yt:vid2']);
      });
    });
  }
}
