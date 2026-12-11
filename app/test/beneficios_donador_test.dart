// Beneficios de donador: número (insignia), fondo animado del perfil y fuentes del nombre y las notas.
// Modelos, caché en lote, guardado con la sesión doble y widgets con cada fondo y cada fuente. Sin red.
import 'dart:io';
import 'dart:typed_data';

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/beneficios_donador.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/nucleo/premium.dart';
import 'package:caudal/nucleo/social.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/premium/beneficios_donador_pagina.dart';
import 'package:caudal/ui/premium/distintivos_donador_ui.dart';
import 'package:caudal/ui/premium/fondo_perfil_donador.dart';
import 'package:caudal/ui/premium/fondos_animados.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

class _Sesion extends Sesion {
  _Sesion() : super('11111111-1111-1111-1111-111111111111', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));

  Object? premium = {'premium': true, 'tipo': 'donador', 'vence': null};
  Object? mios = {'tipo': 'donador', 'numero': 12, 'fondo': 'aurora', 'url': null, 'fuente': 'pacifico', 'oculto': false};
  Object? fondoDeOtro;
  bool fallaPatch = false;
  final enviados = <(String, String, Object?)>[];
  final subidos = <(String, String, int, String)>[];

  Iterable<Map> get patches => enviados.where((e) => e.$1 == 'PATCH').map((e) => e.$3 as Map);

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    enviados.add((metodo, ruta, cuerpo));
    if (ruta == 'rpc/mi_premium') return premium;
    if (ruta == 'rpc/mis_beneficios_donador') return mios;
    if (ruta == 'rpc/fondo_perfil_donador') return fondoDeOtro;
    if (metodo == 'PATCH') {
      if (fallaPatch) throw const SinConexion();
      return null;
    }
    if (metodo == 'GET') return [];
    return null;
  }

  @override
  Future<void> subir(String bucket, String ruta, List<int> bytes, String tipo,
      {bool reemplazar = false, void Function(double)? alAvanzar}) async {
    subidos.add((bucket, ruta, bytes.length, tipo));
  }
}

class _Reproductor extends ChangeNotifier implements Reproductor {
  @override
  Future<void> dispose() async => super.dispose();
  @override
  Json? get actual => null;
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

Future<Servicios> _servicios(_Sesion sesion) async => Servicios(
      cuenta: Cuenta(id: 'yo', usuario: 'ana', nombre: 'Ana Luz', sesion: sesion),
      ajustes: await Ajustes.cargar('prueba'),
      coleccion: _Coleccion(),
      reproductor: _Reproductor(),
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    );

Future<void> _montar(WidgetTester t, Servicios s, Widget hijo, {Size tam = const Size(411, 2400)}) async {
  t.view.physicalSize = tam * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(Caudal(s: s, child: MaterialApp(theme: temaCaudal(), home: hijo)));
  await t.pump(const Duration(milliseconds: 200));
}

/// Un GIF de [cuadros] cuadros de [ms] milisegundos cada uno.
Uint8List _gif(int cuadros, int ms) {
  img.Image? a;
  for (var i = 0; i < cuadros; i++) {
    final c = img.Image(width: 24, height: 12)..frameDuration = ms;
    img.fill(c, color: img.ColorRgb8(i * 3 % 255, 40, 90));
    if (a == null) {
      a = c;
    } else {
      a.addFrame(c);
    }
  }
  return Uint8List.fromList(img.encodeGif(a!));
}

/// Las claves de una función `... returns text[] ... select array[...]` del .sql.
List<String> _listaSql(String sql, String funcion) {
  final i = sql.indexOf('function public.$funcion()');
  final ini = sql.indexOf('array[', i);
  final fin = sql.indexOf(']', ini);
  return RegExp(r"'([a-z_]+)'").allMatches(sql.substring(ini, fin)).map((m) => m.group(1)!).toList();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Premium.i.reiniciar();
    MisBeneficiosDonador.i.reiniciar();
    DistintivosDonador.i.reiniciar();
    DistintivosDonador.llamadaPrueba = null;
    DistintivosDonador.espera = const Duration(milliseconds: 60);
    FondoPerfilDonador.olvidar();
  });

  group('Listas y datos', () {
    test('las listas cerradas son las mismas que acepta la base', () {
      final sql = File('../supabase/donadores_beneficios.sql').readAsStringSync();
      expect(_listaSql(sql, 'fondos_animados_validos'), BeneficiosDonador.fondos);
      expect(_listaSql(sql, 'fuentes_perfil_validas'), BeneficiosDonador.clavesFuente);
    });

    test('entre 8 y 12 fuentes además de la de siempre, y sus archivos existen', () {
      final propias = BeneficiosDonador.fuentes.where((f) => f.familia != null).toList();
      expect(propias.length, inInclusiveRange(8, 12));
      for (final f in propias.where((f) => f.archivo != null)) {
        expect(File('assets/fuentes_extra/${f.archivo}').existsSync(), isTrue, reason: f.archivo);
      }
    });

    test('lo desconocido vuelve a lo normal', () {
      expect(BeneficiosDonador.fondo(' Aurora '), 'aurora');
      expect(BeneficiosDonador.fondo('fuego'), 'ninguno');
      expect(BeneficiosDonador.fondo(null), 'ninguno');
      expect(BeneficiosDonador.fuente('PIXEL'), 'pixel');
      expect(BeneficiosDonador.fuente('arial'), 'predeterminada');
    });

    test('lo que dice la insignia', () {
      expect(BeneficiosDonador.etiquetaInsignia('donador', 12), 'Donador #12');
      expect(BeneficiosDonador.etiquetaInsignia('donador', null), 'Donador');
      expect(BeneficiosDonador.etiquetaInsignia('fundador', 3), 'Fundador');
      expect(BeneficiosDonador.etiquetaAccesible('donador', 12), 'Donador número 12 de Caudal');
    });

    test('distintivos: la respuesta se limpia', () {
      final l = DistintivosDonador.leer([
        {'usuario': 'Ana', 'id': 'x', 'tipo': 'donador', 'numero': 7, 'fuente': 'lobster'},
        {'usuario': 'beto', 'tipo': 'prueba', 'numero': null, 'fuente': 'raro'},
        'basura',
        {'tipo': 'donador'},
      ]);
      expect(l.length, 2);
      expect(l[0].usuario, 'ana');
      expect(l[0].etiqueta, 'Donador #7');
      expect(l[1].tieneInsignia, isFalse);
      expect(l[1].fuente, 'predeterminada');
    });

    test('fondo de un perfil: «propio» sin archivo no cuenta', () {
      expect(FondoPerfil.desde({'fondo': 'propio', 'url': null}), isNull);
      expect(FondoPerfil.desde({'fondo': 'ninguno'}), isNull);
      expect(FondoPerfil.desde({'fondo': 'ondas', 'url': 'x/y.gif'})!.url, '');
      final p = FondoPerfil.desde({'fondo': 'propio', 'url': 'u/fondo_animado.gif', 'cambio': '2026-12-01T10:00:00Z'})!;
      expect(p.propio, isTrue);
      expect(p.urlCompleta, contains('/storage/v1/object/public/avatares/u/fondo_animado.gif?v='));
    });
  });

  group('GIF propio', () {
    test('se mide la duración sin decodificar', () {
      expect(BeneficiosDonador.duracionGif(_gif(5, 100)), const Duration(milliseconds: 500));
      expect(BeneficiosDonador.duracionGif(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('hasta 6 segundos pasa; más largo se rechaza con un mensaje claro', () async {
      final corto = await BeneficiosDonador.prepararGif(_gif(10, 500));
      expect(corto.isNotEmpty, isTrue);
      await expectLater(BeneficiosDonador.prepararGif(_gif(14, 500)),
          throwsA(isA<ErrorNube>().having((e) => e.mensaje, 'mensaje', BeneficiosDonador.gifLargo)));
      await expectLater(BeneficiosDonador.prepararGif(Uint8List.fromList(List.filled(40, 7))), throwsA(isA<ErrorNube>()));
    });
  });

  group('Caché en lote', () {
    test('varios nombres en pantalla = una sola pregunta; lo que no tiene nada se recuerda', () async {
      final lotes = <(List<String>, List<String>)>[];
      DistintivosDonador.llamadaPrueba = (u, i) async {
        lotes.add((u, i));
        return [
          {'usuario': 'ana', 'id': '22222222-2222-2222-2222-222222222222', 'tipo': 'donador', 'numero': 4, 'fuente': 'vibes'},
        ];
      };
      DistintivosDonador.i.pedir(null, '@Ana');
      DistintivosDonador.i.pedir(null, 'beto');
      DistintivosDonador.i.pedir(null, 'ana');
      DistintivosDonador.i.pedirId(null, '22222222-2222-2222-2222-222222222222');
      DistintivosDonador.i.pedirId(null, 'no-es-id');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(lotes.length, 1);
      expect(lotes.first.$1, ['ana', 'beto']);
      expect(lotes.first.$2, ['22222222-2222-2222-2222-222222222222']);
      expect(DistintivosDonador.i.de('ANA')!.numero, 4);
      expect(DistintivosDonador.i.deId('22222222-2222-2222-2222-222222222222')!.fuente, 'vibes');
      expect(DistintivosDonador.i.de('beto'), isNull);
      DistintivosDonador.i.pedir(null, 'beto');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(lotes.length, 1, reason: 'quien no tiene nada no se vuelve a preguntar');
    });

    test('si la base aún no tiene la función, no se rompe nada', () async {
      DistintivosDonador.llamadaPrueba = (u, i) async => throw const ErrorNube('no existe');
      DistintivosDonador.i.pedir(null, 'ana');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(DistintivosDonador.i.de('ana'), isNull);
    });
  });

  group('Lo mío', () {
    test('se lee del servidor y se recuerda en el teléfono', () async {
      final s = _Sesion();
      await MisBeneficiosDonador.i.cargar('yo', Social(s));
      expect(MisBeneficiosDonador.i.numero, 12);
      expect(MisBeneficiosDonador.i.fondo, 'aurora');
      expect(MisBeneficiosDonador.i.fuente, 'pacifico');
      MisBeneficiosDonador.i.reiniciar();
      await MisBeneficiosDonador.i.cargar('yo', null);
      expect(MisBeneficiosDonador.i.fuente, 'pacifico', reason: 'sin red vuelve lo guardado');
    });

    test('guardar manda solo lo elegido; si falla, se deshace con un mensaje claro', () async {
      final s = _Sesion();
      await MisBeneficiosDonador.i.cargar('yo', Social(s));
      await MisBeneficiosDonador.i.guardarFondo(Social(s), 'estrellas');
      expect(s.patches.last, {'fondo_animado': 'estrellas'});
      await MisBeneficiosDonador.i.guardarFuente(Social(s), 'monoton');
      expect(s.patches.last, {'fuente_perfil': 'monoton'});
      s.fallaPatch = true;
      await expectLater(MisBeneficiosDonador.i.guardarFondo(Social(s), 'ondas'), throwsA(isA<ErrorNube>()));
      expect(MisBeneficiosDonador.i.fondo, 'estrellas');
    });

    test('subir el GIF lo deja en su carpeta y lo marca como fondo', () async {
      final s = _Sesion();
      await MisBeneficiosDonador.i.subirFondoPropio(Social(s), _gif(3, 100));
      expect(s.subidos.single.$1, 'avatares');
      expect(s.subidos.single.$2, '${s.userId}/fondo_animado.gif');
      expect(s.subidos.single.$4, 'image/gif');
      final p = s.patches.last;
      expect(p['fondo_animado'], 'propio');
      expect(p['fondo_animado_url'], '${s.userId}/fondo_animado.gif');
      expect(p.containsKey('fondo_animado_cambio'), isTrue);
      expect(MisBeneficiosDonador.i.fondoPerfil!.propio, isTrue);
    });

    test('mi insignia solo con beneficios de donador de verdad', () async {
      MisBeneficiosDonador.i.leer({'numero': 9, 'fuente': 'abril'});
      expect(distintivoMio().tieneInsignia, isFalse);
      expect(distintivoMio().fuente, 'predeterminada');
      Premium.i.estado = const EstadoPremium(premium: true, tipo: 'prueba');
      expect(distintivoMio().tieneInsignia, isFalse, reason: 'la prueba no da insignia');
      expect(distintivoMio().fuente, 'abril', reason: 'pero sí la fuente');
      Premium.i.estado = const EstadoPremium(premium: true, tipo: 'donador');
      expect(distintivoMio().etiqueta, 'Donador #9');
    });
  });

  group('Widgets', () {
    testWidgets('cada fondo se dibuja y se anima sin errores', (t) async {
      for (final f in BeneficiosDonador.fondos) {
        await t.pumpWidget(MaterialApp(
          home: SizedBox(
            width: 400,
            height: 200,
            child: FondoAnimado(clave: f, color: const Color(0xFF4DA8FF), bytes: f == 'propio' ? _gif(2, 100) : null),
          ),
        ));
        for (var k = 0; k < 6; k++) {
          await t.pump(const Duration(seconds: 2));
        }
        expect(t.takeException(), isNull, reason: f);
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('con «reducir movimiento» el fondo se queda quieto', (t) async {
      await t.pumpWidget(const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(width: 300, height: 120, child: FondoAnimado(clave: 'notas', color: Color(0xFFFF5C8A))),
        ),
      ));
      await t.pump(const Duration(seconds: 1));
      expect(t.hasRunningAnimations, isFalse);
    });

    testWidgets('la insignia dice su número o «Fundador» y el brillo pasa y se va', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            InsigniaDonador(distintivo: DistintivoDonador(tipo: 'donador', numero: 12)),
            InsigniaDonador(distintivo: DistintivoDonador(tipo: 'fundador')),
            InsigniaDonador(distintivo: DistintivoDonador(tipo: null)),
          ]),
        ),
      ));
      for (var k = 0; k < 8; k++) {
        await t.pump(const Duration(milliseconds: 700));
      }
      expect(t.takeException(), isNull);
      expect(find.text('#12'), findsOneWidget);
      expect(find.text('FUNDADOR'), findsOneWidget);
      expect(find.text('DONADOR'), findsOneWidget);
      expect(find.bySemanticsLabel('Donador número 12 de Caudal'), findsOneWidget);
      expect(posicionBrillo(0.0), isNotNull);
      expect(posicionBrillo(0.5), isNull, reason: 'la mayor parte del ciclo la insignia descansa');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('cada fuente se aplica al nombre sin errores', (t) async {
      await t.pumpWidget(MaterialApp(
        home: ListView(children: [
          for (final f in BeneficiosDonador.fuentes)
            Text('Ana Luz', key: ValueKey(f.clave), style: estiloConFuente(f.clave, const TextStyle(fontSize: 20, height: 1.2))),
        ]),
      ));
      await t.runAsync(() => Future.wait([for (final f in BeneficiosDonador.fuentes) FuentesDonador.i.cargar(f.clave)]));
      await t.pump();
      expect(t.takeException(), isNull);
      for (final f in BeneficiosDonador.fuentes) {
        final estilo = t.widget<Text>(find.byKey(ValueKey(f.clave))).style!;
        expect(estilo.fontFamily, f.familia, reason: f.clave);
        if (f.familia != null) expect(FuentesDonador.i.lista(f.clave), isTrue, reason: f.clave);
      }
    });

    testWidgets('la nota de un donador sale con su fuente cuando llega', (t) async {
      DistintivosDonador.llamadaPrueba = (u, i) async => [
            {'usuario': 'beto', 'tipo': 'donador', 'numero': 3, 'fuente': 'lobster'}
          ];
      final s = await _servicios(_Sesion());
      const nota = NotaMusical(id: 1, cancion: CancionFav(videoId: 'v', titulo: 'T'), texto: 'hola', autor: PersonaBreve(usuario: 'beto'));
      await _montar(t, s, const Scaffold(body: TextoNotaDonador('hola', nota: nota, style: TextStyle(fontSize: 12))));
      await t.pump(const Duration(milliseconds: 150));
      expect(t.widget<Text>(find.text('hola')).style!.fontFamily, 'Lobster');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('la insignia pequeña sale junto al nombre de un donador y no en el de los demás', (t) async {
      DistintivosDonador.llamadaPrueba = (u, i) async => [
            {'usuario': 'beto', 'tipo': 'donador', 'numero': 31, 'fuente': null}
          ];
      final s = await _servicios(_Sesion());
      await _montar(
          t,
          s,
          const Scaffold(
            body: Column(children: [MiniInsigniaDonador(usuario: 'beto'), MiniInsigniaDonador(usuario: 'carla')]),
          ));
      await t.pump(const Duration(milliseconds: 150));
      expect(find.text('31'), findsOneWidget);
      expect(find.byType(Tooltip), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('el perfil muestra la insignia por sus títulos aunque el número aún no llegue', (t) async {
      DistintivosDonador.llamadaPrueba = (u, i) async => throw const SinConexion();
      final s = await _servicios(_Sesion());
      await _montar(
          t,
          s,
          const Scaffold(
            body: InsigniaDonadorPerfil(
                usuario: 'beto', titulos: [TituloEspecial(clave: 'donador_caudal', nombre: 'Donador de Caudal')]),
          ));
      await t.pump(const Duration(milliseconds: 150));
      expect(find.text('DONADOR'), findsOneWidget);
      expect(InsigniaDonadorPerfil.sinTitulosDonador(const [
        TituloEspecial(clave: 'donador_caudal', nombre: 'Donador de Caudal'),
        TituloEspecial(clave: 'rey_de_la_musica', nombre: 'Rey'),
      ]).map((x) => x.clave), ['rey_de_la_musica']);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('el fondo del perfil de otra persona llega del servidor y se puede reportar si es su GIF', (t) async {
      final ses = _Sesion()..fondoDeOtro = {'fondo': 'propio', 'url': 'x/fondo_animado.gif', 'cambio': null};
      final s = await _servicios(ses);
      await _montar(t, s,
          const Scaffold(body: SizedBox(height: 200, child: FondoPerfilDonador(usuario: 'beto', color: Color(0xFF7CFFB2)))));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(FondoAnimado), findsOneWidget);
      expect(find.byTooltip('Reportar este fondo'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('sin donar: vista previa, candados e invitación; nada se guarda', (t) async {
      final ses = _Sesion()
        ..premium = {'premium': false, 'tipo': null, 'vence': null}
        ..mios = {'tipo': null, 'numero': null, 'fondo': 'ninguno', 'fuente': 'predeterminada'};
      final s = await _servicios(ses);
      await _montar(t, s, const BeneficiosDonadorPagina());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Exclusivo para donadores'), findsOneWidget);
      expect(find.text('Donar aquí'), findsOneWidget);
      expect(find.text('Aún sin número'), findsOneWidget);
      await t.tap(find.bySemanticsLabel(RegExp('^Cielo estrellado, bloqueado')));
      await t.pump(const Duration(milliseconds: 300));
      expect(ses.patches, isEmpty);
      // la vista previa sí cambia
      expect(find.byWidgetPredicate((w) => w is FondoAnimado && w.clave == 'estrellas' && w.animar), findsWidgets);
      await t.tap(find.bySemanticsLabel(RegExp('^Monoton, bloqueado')));
      await t.pump(const Duration(milliseconds: 300));
      expect(ses.patches, isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('quien dejó de donar ve su número reservado', (t) async {
      final ses = _Sesion()
        ..premium = {'premium': false, 'tipo': null, 'vence': null}
        ..mios = {'tipo': null, 'numero': 7, 'fondo': 'aurora', 'fuente': 'lobster'};
      final s = await _servicios(ses);
      await _montar(t, s, const BeneficiosDonadorPagina());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Donador #7'), findsOneWidget);
      expect(find.textContaining('sigue reservado'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('donador: ve su número y lo que elige se guarda', (t) async {
      final ses = _Sesion();
      final s = await _servicios(ses);
      await Premium.i.iniciar('yo', Social(ses));
      await _montar(t, s, const BeneficiosDonadorPagina());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Donador #12'), findsOneWidget);
      expect(find.text('#12'), findsWidgets);
      await t.tap(find.bySemanticsLabel('Ondas'));
      await t.pump(const Duration(milliseconds: 300));
      expect(ses.patches.last, {'fondo_animado': 'ondas'});
      await t.tap(find.bySemanticsLabel('Great Vibes'));
      await t.pump(const Duration(milliseconds: 300));
      expect(ses.patches.last, {'fuente_perfil': 'vibes'});
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      Premium.i.reiniciar();
    });
  });
}
