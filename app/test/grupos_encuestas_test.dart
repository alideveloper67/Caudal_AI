// Encuestas musicales de los grupos (nucleo/grupos.dart + ui/paginas/encuesta_grupo.dart): cómo se leen y
// se mandan, el voto al instante, la tarjeta en la conversación, la hoja para armarlas y que una base sin
// encuestas (o un texto que imita la marca) siga viéndose como texto. Sin red: una sesión falsa que
// responde como supabase/grupos_encuestas.sql.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/grupos.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/encuesta_grupo.dart';
import 'package:caudal/ui/paginas/grupos_pagina.dart';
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
  final puestas = <Json>[];
  @override
  Future<void> reproducirPista(Json pista, {Json? contexto, String? modo, bool conRadio = true}) async {
    puestas.add(pista);
  }

  @override
  Future<void> pausar() async {}
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Coleccion extends ChangeNotifier implements Coleccion {
  final creadas = <String, List<Json>>{};
  @override
  Future<int> crearLista(String nombre, {String descripcion = ''}) async {
    if (creadas.containsKey(nombre)) throw const FormatException('Ya tienes una lista con ese nombre.');
    creadas[nombre] = [];
    return creadas.length;
  }

  @override
  Future<List<String>> agregarAListaDetalle(int id, List<Json> nuevas) async {
    creadas[creadas.keys.elementAt(id - 1)]!.addAll(nuevas);
    return [for (final p in nuevas) '${p['video_id']}'];
  }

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

const _despacito = {'video_id': 'kJQP7kiw5Fk', 'titulo': 'Despacito', 'artista': 'Luis Fonsi', 'miniatura': '', 'duracion': 282};
const _gasolina = {'video_id': 'CCF1_jI8Prk', 'titulo': 'Gasolina', 'artista': 'Daddy Yankee', 'miniatura': '', 'duracion': 192};

Map<String, dynamic> _grupo({String rol = 'miembro'}) => {
      'id': 'g1', 'nombre': 'Reggaetón Lima', 'descripcion': '', 'tipo': 'abierto', 'miembros': 3, 'rol': rol,
      'codigo': null, 'cerrado': false, 'ultimo': '2026-12-05T15:00:00Z', 'sin_leer': 0,
    };

const _textoViejo = '📊 Encuesta: ¿Cuál ponemos?\n1. ♪ Despacito — Luis Fonsi\n2. ♪ Gasolina — Daddy Yankee\n'
    '3. Salsa\nActualiza Caudal para votar.';

Map<String, dynamic> _mensaje(int id, {String autor = 'ana', bool mio = false, String texto = 'hola'}) => {
      'id': id, 'texto': texto, 'pista': null, 'audio': null, 'audio_seg': null, 'fijado': false, 'oculto': false,
      'creado': '2026-12-05T15:0$id:00Z', 'mio': mio,
      'autor': {'id': 'id-$autor', 'usuario': autor, 'nombre': autor.toUpperCase(), 'foto_url': '', 'rol': 'miembro'},
    };

Map<String, dynamic> _opcion(int n, {Map? pista, String texto = '', int votos = 0, bool mio = false, bool ganadora = false,
        List<Map> votantes = const [], int sinNombre = 0}) =>
    {'n': n, 'texto': texto, 'pista': pista, 'votos': votos, 'mio': mio, 'ganadora': ganadora, 'votantes': votantes,
     'sin_nombre': sinNombre};

Map<String, dynamic> _encuesta(int id,
        {bool abierta = true, bool varias = false, bool anonima = false, bool heVotado = false, bool puedoCerrar = false,
        bool mia = false, int votantes = 0, List<Map<String, dynamic>>? opciones, String? cierra}) =>
    {
      'mensaje': id, 'grupo': 'g1', 'pregunta': '¿Cuál ponemos?', 'varias': varias, 'anonima': anonima,
      'cierra': cierra ?? DateTime.now().add(const Duration(hours: 5)).toUtc().toIso8601String(),
      'abierta': abierta, 'cerrada_en': abierta ? null : '2026-12-05T16:00:00Z', 'votantes': votantes,
      'he_votado': heVotado, 'mia': mia, 'puedo_cerrar': puedoCerrar,
      'opciones': opciones ??
          [_opcion(0, pista: _despacito), _opcion(1, pista: _gasolina), _opcion(2, texto: 'Salsa')],
    };

class _Sesion extends Sesion {
  _Sesion() : super('yo', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));
  final llamadas = <(String, Map)>[];
  List<Map> mensajes = [];
  Map<int, Map<String, dynamic>> encuestas = {};
  Object? fallarEncuestasCon;

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    final c = Map<String, dynamic>.from((cuerpo as Map?) ?? const {});
    final nombre = ruta.replaceFirst('rpc/', '');
    llamadas.add((nombre, c));
    switch (nombre) {
      case 'grupo_mensajes':
        return mensajes.reversed.toList();
      case 'grupo_mensajes_desde':
      case 'grupo_fijados':
        return [];
      case 'grupo_encuestas_ver':
        if (fallarEncuestasCon != null) throw fallarEncuestasCon!;
        return [for (final id in (c['p_mensajes'] as List)) if (encuestas[id] != null) encuestas[id]];
      case 'grupo_encuesta_votar':
        final e = Map<String, dynamic>.from(encuestas[c['p_encuesta']]!);
        final elegidas = (c['p_opciones'] as List).cast<int>();
        e['opciones'] = [
          for (final o in (e['opciones'] as List).cast<Map<String, dynamic>>())
            {...o, 'mio': elegidas.contains(o['n']), 'votos': elegidas.contains(o['n']) ? 1 : 0}
        ];
        e['votantes'] = elegidas.isEmpty ? 0 : 1;
        e['he_votado'] = elegidas.isNotEmpty;
        return encuestas[c['p_encuesta'] as int] = e;
      case 'grupo_encuesta_cerrar':
        return encuestas[c['p_encuesta'] as int] = {...encuestas[c['p_encuesta']]!, 'abierta': false, 'puedo_cerrar': false};
      case 'grupo_encuesta_crear':
        final m = _mensaje(77, autor: 'yo', mio: true, texto: '📊 Encuesta: ${c['p_pregunta']}');
        final e = _encuesta(77, mia: true, puedoCerrar: true);
        encuestas[77] = e;
        return {...m, 'encuesta': e};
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

Future<Servicios> _montar(WidgetTester t, Widget hijo, {Servicios? s, Size tam = const Size(411, 900)}) async {
  s ??= await _servicios();
  t.view.physicalSize = tam * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(
    s: s,
    child: MaterialApp(scaffoldMessengerKey: s.mensajero, theme: temaCaudal(), home: Scaffold(body: hijo)),
  ));
  await t.pump(const Duration(milliseconds: 200));
  return s;
}

Future<void> _salir(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 4));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('modelo y servicio', () {
    test('se lee la encuesta: partes, porcentajes, ganadora y canciones por votos', () {
      final e = Encuesta.desde(_encuesta(5, abierta: false, votantes: 4, opciones: [
        _opcion(0, pista: _despacito, votos: 1),
        _opcion(1, pista: _gasolina, votos: 3, ganadora: true, votantes: [{'id': 'a', 'usuario': 'ana', 'nombre': 'Ana'}],
            sinNombre: 2),
        _opcion(2, texto: 'Salsa'),
      ]));
      expect(e.opciones.length, 3);
      expect(e.porcentaje(e.opciones[1]), 75);
      expect(e.parte(e.opciones[2]), 0);
      expect(e.ganadoras.single.titulo, 'Gasolina');
      expect(e.cancionGanadora!['video_id'], 'CCF1_jI8Prk');
      expect(e.canciones.map((p) => p['video_id']), ['CCF1_jI8Prk', 'kJQP7kiw5Fk']); // la más votada primero
      expect(e.opciones[1].votantes.single.visible, 'Ana');
      expect(e.opciones[1].sinNombre, 2);
      expect(e.textoCierre(), 'Cerrada');
    });

    test('empate: «Poner la ganadora» toma la primera canción empatada (no un texto)', () {
      final e = Encuesta.desde(_encuesta(5, abierta: false, opciones: [
        _opcion(0, texto: 'Salsa', votos: 2, ganadora: true),
        _opcion(1, pista: _gasolina, votos: 2, ganadora: true),
      ]));
      expect(e.cancionGanadora!['titulo'], 'Gasolina');
    });

    test('tocar una opción: una respuesta cambia o se quita; varias se suman', () {
      final una = Encuesta.desde(_encuesta(1, heVotado: true, votantes: 1, opciones: [
        _opcion(0, texto: 'a', votos: 1, mio: true), _opcion(1, texto: 'b'),
      ]));
      expect(una.alTocar(1), [1]);
      expect(una.alTocar(0), isEmpty);
      final varias = Encuesta.desde(_encuesta(1, varias: true, opciones: [
        _opcion(0, texto: 'a', mio: true, votos: 1), _opcion(1, texto: 'b'), _opcion(2, texto: 'c', mio: true, votos: 1),
      ]));
      expect(varias.alTocar(1), [0, 1, 2]);
      expect(varias.alTocar(2), [0]);
    });

    test('el voto se ve al instante sin contar dos veces', () {
      final e = Encuesta.desde(_encuesta(1, heVotado: true, votantes: 3, opciones: [
        _opcion(0, texto: 'a', votos: 2, mio: true), _opcion(1, texto: 'b', votos: 1),
      ]));
      final cambiada = e.conVoto([1]);
      expect(cambiada.opciones.map((o) => o.votos), [1, 2]);
      expect(cambiada.votantes, 3);
      expect(cambiada.misVotos, [1]);
      final quitada = e.conVoto([]);
      expect(quitada.votantes, 2);
      expect(quitada.heVotado, isFalse);
    });

    test('cuánto falta para el cierre, en palabras', () {
      expect(Encuesta.tiempoRestante(const Duration(seconds: 20)), 'menos de un minuto');
      expect(Encuesta.tiempoRestante(const Duration(minutes: 25)), '25 min');
      expect(Encuesta.tiempoRestante(const Duration(hours: 3, minutes: 10)), '3 h');
      expect(Encuesta.tiempoRestante(const Duration(hours: 30)), '2 días');
      expect(Encuesta.desde(_encuesta(1, cierra: null)..['cierra'] = null).textoCierre(), 'Sin cierre');
      final vencida = Encuesta.desde(_encuesta(1, cierra: DateTime.now().subtract(const Duration(minutes: 1)).toUtc().toIso8601String()));
      expect(vencida.abiertaAhora(), isFalse);
      expect(vencida.textoCierre(), 'Cerrada');
    });

    test('qué mensajes parecen encuesta (solo texto con la marca)', () {
      expect(Encuesta.pareceEncuesta(MensajeGrupo.desde(_mensaje(1, texto: _textoViejo))), isTrue);
      expect(Encuesta.pareceEncuesta(MensajeGrupo.desde(_mensaje(1, texto: 'Encuesta: no'))), isFalse);
      expect(Encuesta.pareceEncuesta(MensajeGrupo.desde({..._mensaje(1, texto: _textoViejo), 'pista': _despacito})), isFalse);
    });

    test('lo que falta antes de publicar', () {
      const a = OpcionNueva.texto('Rock');
      const b = OpcionNueva.texto('Pop');
      expect(Encuesta.problema('ab', [a, b]), contains('pregunta'));
      expect(Encuesta.problema('¿Cuál?', [a, const OpcionNueva.texto('  ')]), contains('al menos 2'));
      expect(Encuesta.problema('¿Cuál?', [a, const OpcionNueva.texto('rock')]), contains('iguales'));
      expect(Encuesta.problema('¿Cuál?', [const OpcionNueva.cancion(_despacito), const OpcionNueva.cancion(_despacito)]),
          contains('iguales'));
      expect(Encuesta.problema('¿Cuál?', List.filled(7, a)), isNotNull);
      expect(Encuesta.problema('¿Cuál?', [a, b]), isNull);
    });

    test('el fragmento empieza hacia el 30 % (y desde el inicio si es muy corta)', () {
      expect(Encuesta.inicioFragmento(_despacito), 85);
      expect(Encuesta.inicioFragmento({'duracion': 40}), 0);
      expect(Encuesta.inicioFragmento({'duracion': '3000'}), 600);
      expect(Encuesta.inicioFragmento(null), 0);
    });

    test('crear manda la pregunta, las opciones limpias y el cierre en horas', () async {
      final n = _Sesion();
      final (m, e) = await Grupos(n).crearEncuesta('g1',
          pregunta: '  ¿Cuál ponemos?  ',
          opciones: [const OpcionNueva.cancion({..._despacito, 'letra': 'mucho', 'clave': 'yt:x'}), const OpcionNueva.texto(' Salsa '),
            const OpcionNueva.texto('   ')],
          varias: true,
          anonima: true,
          cierre: CierreEncuesta.tresDias);
      final c = n.llamadas.single.$2;
      expect(n.llamadas.single.$1, 'grupo_encuesta_crear');
      expect(c['p_pregunta'], '¿Cuál ponemos?');
      expect(c['p_horas'], 72);
      expect(c['p_varias'], isTrue);
      expect(c['p_anonima'], isTrue);
      expect(c['p_opciones'], [
        {'pista': {'video_id': 'kJQP7kiw5Fk', 'titulo': 'Despacito', 'artista': 'Luis Fonsi', 'miniatura': '', 'duracion': '282'}},
        {'texto': 'Salsa'},
      ]);
      expect(m.id, 77);
      expect(e.mensaje, 77);
      expect(CierreEncuesta.nunca.horas, 0);
      expect(CierreEncuesta.unaHora.horas, 1);
    });

    test('pedir encuestas sin ids no llama a la base; votar y cerrar mandan lo justo', () async {
      final n = _Sesion()..encuestas = {5: _encuesta(5)};
      expect(await Grupos(n).encuestas('g1', const []), isEmpty);
      expect(n.llamadas, isEmpty);
      final r = await Grupos(n).encuestas('g1', [5, 6, 5]);
      expect(r.keys, [5]);
      expect(n.llamadas.last.$2['p_mensajes'], [5, 6]);
      final v = await Grupos(n).votar(5, [1]);
      expect(n.llamadas.last.$2, {'p_encuesta': 5, 'p_opciones': [1]});
      expect(v.misVotos, [1]);
      final cerrada = await Grupos(n).cerrarEncuesta(5);
      expect(cerrada.abierta, isFalse);
    });

    test('los errores de las encuestas salen en lenguaje normal', () {
      expect(Nube.traducirSocial('ya hiciste 10 encuestas hoy; prueba mañana'), contains('10 encuestas hoy'));
      expect(Nube.traducirSocial('esta encuesta ya cerró'), 'Esta encuesta ya cerró. Mira cómo quedó.');
      expect(Nube.traducirSocial('la pregunta es muy corta'), contains('pregunta'));
      expect(Nube.traducirSocial('hay dos opciones iguales'), 'Hay dos opciones iguales. Cambia una.');
      expect(Nube.traducirSocial('en esta encuesta se elige una sola opción'), 'En esta encuesta se elige una sola opción.');
      expect(Nube.traducirSocial('solo quien hizo la encuesta o quien modera el grupo la puede cerrar'), contains('cerrarla'));
      expect(Nube.traducirSocial('esa encuesta no existe'), 'Esa encuesta ya no está disponible.');
    });
  });

  group('pantallas', () {
    testWidgets('la encuesta se ve como tarjeta; antes de votar no hay porcentajes; votar es al instante', (t) async {
      final s = await _servicios();
      _nube.mensajes = [_mensaje(1, texto: 'Hola'), _mensaje(2, texto: _textoViejo)];
      _nube.encuestas = {2: _encuesta(2)};
      await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo())), s: s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('¿Cuál ponemos?'), findsOneWidget);
      expect(find.textContaining('Actualiza Caudal'), findsNothing); // el texto viejo no se ve
      expect(find.text('Encuesta · Una respuesta · Con nombres'), findsOneWidget);
      expect(find.text('Despacito'), findsOneWidget);
      expect(find.text('Salsa'), findsOneWidget);
      expect(find.byTooltip('Escuchar un fragmento'), findsNWidgets(2)); // solo las canciones
      expect(find.textContaining('%'), findsNothing);
      expect(find.textContaining('Cierra en'), findsOneWidget);
      await t.tap(find.text('Gasolina'));
      await t.pump();
      expect(find.text('100 %'), findsOneWidget); // al instante
      await t.pump(const Duration(milliseconds: 800));
      final voto = _nube.llamadas.lastWhere((l) => l.$1 == 'grupo_encuesta_votar').$2;
      expect(voto, {'p_encuesta': 2, 'p_opciones': [1]});
      expect(find.text('1 persona votó'), findsOneWidget);
      expect(find.text('Ver votos'), findsOneWidget);
      await _salir(t);
    });

    testWidgets('si la base no tiene encuestas, se ve el texto de siempre (como en una app vieja)', (t) async {
      final s = await _servicios();
      _nube.mensajes = [_mensaje(2, texto: _textoViejo)];
      _nube.fallarEncuestasCon = const ErrorNube('Could not find the function public.grupo_encuestas_ver');
      await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo())), s: s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Actualiza Caudal para votar.'), findsOneWidget);
      expect(find.text('Encuesta · Una respuesta · Con nombres'), findsNothing);
      await _salir(t);
    });

    testWidgets('un texto que imita la marca sigue siendo texto', (t) async {
      final s = await _servicios();
      _nube.mensajes = [_mensaje(3, texto: '📊 Encuesta: ¿broma?')];
      await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo())), s: s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('📊 Encuesta: ¿broma?'), findsOneWidget);
      expect(_nube.llamadas.where((l) => l.$1 == 'grupo_encuestas_ver').length, 1);
      // no se vuelve a preguntar por él en cada vuelta
      await t.pump(const Duration(seconds: 10));
      expect(_nube.llamadas.where((l) => l.$1 == 'grupo_encuestas_ver').length, 1);
      await _salir(t);
    });

    testWidgets('cerrada: ganadora, poner la ganadora y hacer lista con las opciones', (t) async {
      final s = await _servicios();
      _nube.mensajes = [_mensaje(2, texto: _textoViejo)];
      _nube.encuestas = {
        2: _encuesta(2, abierta: false, votantes: 3, opciones: [
          _opcion(0, pista: _despacito, votos: 1),
          _opcion(1, pista: _gasolina, votos: 2, ganadora: true),
          _opcion(2, texto: 'Salsa'),
        ])
      };
      await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo())), s: s);
      await t.pump(const Duration(milliseconds: 900));
      expect(find.text('Ganadora'), findsOneWidget);
      expect(find.text('Cerrada'), findsOneWidget);
      expect(find.text('67 %'), findsOneWidget);
      await t.ensureVisible(find.text('Poner la ganadora'));
      await t.tap(find.text('Poner la ganadora'));
      await t.pump(const Duration(milliseconds: 100));
      expect((s.reproductor as _Reproductor).puestas.single['video_id'], 'CCF1_jI8Prk');
      await t.ensureVisible(find.text('Hacer lista con las opciones'));
      await t.tap(find.text('Hacer lista con las opciones'));
      await t.pump(const Duration(milliseconds: 100));
      final listas = (s.coleccion as _Coleccion).creadas;
      expect(listas.keys.single, 'Encuesta: ¿Cuál ponemos?');
      expect(listas.values.single.map((p) => p['video_id']), ['CCF1_jI8Prk', 'kJQP7kiw5Fk']);
      // otra vez: no choca con el nombre
      await t.tap(find.text('Hacer lista con las opciones'));
      await t.pump(const Duration(milliseconds: 100));
      expect(listas.keys.last, 'Encuesta: ¿Cuál ponemos? (2)');
      // cerrada: tocar una opción no vota
      await t.tap(find.text('Despacito'));
      await t.pump(const Duration(milliseconds: 100));
      expect(_nube.llamadas.any((l) => l.$1 == 'grupo_encuesta_votar'), isFalse);
      await _salir(t);
    });

    testWidgets('anónima: no hay «Ver votos»; quien puede cerrar la cierra con confirmación', (t) async {
      final s = await _servicios();
      _nube.mensajes = [_mensaje(2, texto: _textoViejo)];
      _nube.encuestas = {2: _encuesta(2, anonima: true, heVotado: true, votantes: 2, puedoCerrar: true, opciones: [
        _opcion(0, texto: 'Rock', votos: 2, mio: true, sinNombre: 2), _opcion(1, texto: 'Pop'),
      ])};
      await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo(rol: 'moderador'))), s: s);
      await t.pump(const Duration(milliseconds: 900));
      expect(find.text('Encuesta · Una respuesta · Anónima'), findsOneWidget);
      expect(find.text('Ver votos'), findsNothing);
      await t.tap(find.text('Cerrar'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('¿Cerrar la encuesta?'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'Cerrar'));
      await t.pump(const Duration(milliseconds: 300));
      expect(_nube.llamadas.any((l) => l.$1 == 'grupo_encuesta_cerrar' && l.$2['p_encuesta'] == 2), isTrue);
      expect(find.text('Cerrada'), findsOneWidget);
      await _salir(t);
    });

    testWidgets('ver votos: nombres y los que no salen con nombre', (t) async {
      final s = await _servicios();
      _nube.mensajes = [_mensaje(2, texto: _textoViejo)];
      _nube.encuestas = {2: _encuesta(2, heVotado: true, votantes: 3, opciones: [
        _opcion(0, pista: _despacito, votos: 3, mio: true, votantes: [{'id': 'b', 'usuario': 'beto', 'nombre': 'Beto'}], sinNombre: 2),
        _opcion(1, pista: _gasolina),
      ])};
      await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo())), s: s);
      await t.pump(const Duration(milliseconds: 900));
      await t.tap(find.text('Ver votos'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Beto'), findsOneWidget);
      expect(find.text('y 2 más'), findsOneWidget);
      expect(find.text('Nadie todavía'), findsOneWidget);
      await _salir(t);
    });

    testWidgets('armar una encuesta: valida, elige cierre y publica', (t) async {
      final s = await _servicios();
      final api = Grupos(_nube);
      (MensajeGrupo, Encuesta)? publicada;
      await _montar(
          t,
          Builder(
              builder: (ctx) => Center(
                    child: FilledButton(
                      onPressed: () async => publicada = await showModalBottomSheet<(MensajeGrupo, Encuesta)>(
                        context: ctx,
                        isScrollControlled: true,
                        builder: (_) => HojaCrearEncuesta(api: api, grupo: 'g1', elegir: (_) async => _despacito),
                      ),
                      child: const Text('abrir'),
                    ),
                  )),
          s: s,
          tam: const Size(411, 1600));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      expect(find.text('Hacer una encuesta'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Pregunta'), '¿Qué ponemos?');
      await t.tap(find.text('Añadir canción'));
      await t.pumpAndSettle();
      expect(find.text('Despacito'), findsOneWidget);
      await t.tap(find.text('Publicar encuesta'));
      await t.pump();
      expect(find.text('Pon al menos 2 opciones.'), findsOneWidget); // con una sola no se publica
      expect(_nube.llamadas.any((l) => l.$1 == 'grupo_encuesta_crear'), isFalse);
      // la misma canción dos veces no entra
      await t.tap(find.text('Añadir canción'));
      await t.pumpAndSettle();
      expect(find.text('Esa canción ya está en la encuesta.'), findsOneWidget);
      await t.tap(find.text('Añadir texto'));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Escribe la opción'), 'Salsa');
      await t.ensureVisible(find.text('Varias respuestas'));
      await t.tap(find.text('Varias respuestas'));
      await t.ensureVisible(find.text('1 hora'));
      await t.tap(find.text('1 hora'));
      await t.pump();
      await t.ensureVisible(find.text('Publicar encuesta'));
      await t.tap(find.text('Publicar encuesta'));
      await t.pumpAndSettle();
      final c = _nube.llamadas.lastWhere((l) => l.$1 == 'grupo_encuesta_crear').$2;
      expect(c['p_pregunta'], '¿Qué ponemos?');
      expect(c['p_horas'], 1);
      expect(c['p_varias'], isTrue);
      expect(c['p_anonima'], isFalse);
      expect((c['p_opciones'] as List).length, 2);
      expect(publicada?.$2.mensaje, 77);
      expect(find.text('Hacer una encuesta'), findsNothing); // la hoja se cerró
    });

    testWidgets('el botón de encuesta está en la conversación y publica en ella', (t) async {
      final s = await _servicios();
      await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo())), s: s);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Hacer una encuesta'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'escribiendo');
      await t.pump();
      expect(find.byTooltip('Hacer una encuesta'), findsNothing); // al escribir deja sitio al texto
      await _salir(t);
    });

    for (final tam in const [Size(320, 568), Size(360, 640)]) {
      testWidgets('la tarjeta no se desborda a ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
        final s = await _servicios();
        _nube.mensajes = [_mensaje(2, texto: _textoViejo), _mensaje(3, autor: 'yo', mio: true, texto: _textoViejo)];
        final largas = [
          _opcion(0, pista: {..._despacito, 'titulo': 'Un título de canción larguísimo ' * 3, 'artista': 'Artista larga ' * 4},
              votos: 3, ganadora: true),
          _opcion(1, texto: 'Una opción de texto también bastante larga para ver', votos: 1),
          _opcion(2, pista: _gasolina),
        ];
        _nube.encuestas = {
          2: _encuesta(2, abierta: false, varias: true, votantes: 4, opciones: largas),
          3: _encuesta(3, heVotado: true, mia: true, puedoCerrar: true, votantes: 4, opciones: largas)
            ..['pregunta'] = '¿Una pregunta muy larga para ver cómo se acomoda en una pantalla chica de verdad?',
        };
        await _montar(t, GrupoPagina(grupo: Grupo.desde(_grupo())), s: s, tam: tam);
        await t.pump(const Duration(milliseconds: 900));
        expect(t.takeException(), isNull);
        await _salir(t);
      });
    }
  });
}
