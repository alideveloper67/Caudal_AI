// Capturas del perfil (propio, de un amigo, de alguien que no es amigo, de un donador con fondo y en una
// pantalla estrecha) para revisarlo a ojo. Pinta la página de verdad ([PerfilPagina]) con un servidor falso.
// Solo escribe archivos si se define CAPTURAS (carpeta); sin eso solo comprueba que no hay errores:
//   $env:CAPTURAS='C:\Users\USER\Caudal\capturas\perfil2'; flutter test --no-pub test/perfil_capturas_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/escuchando_ahora.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/premium.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/paginas/chat_musical_ui.dart' show EscuchandoAmigos;
import 'package:caudal/ui/paginas/perfil_pagina.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _material = r'C:\Users\USER\FlutterSDK\flutter\bin\cache\artifacts\material_fonts';

Future<void> _fuente(String familia, List<String> archivos, {String carpeta = _material}) async {
  final f = FontLoader(familia);
  for (final a in archivos) {
    final archivo = File('$carpeta${Platform.pathSeparator}$a');
    if (!archivo.existsSync()) return;
    f.addFont(Future.value(ByteData.view(Uint8List.fromList(archivo.readAsBytesSync()).buffer)));
  }
  await f.load();
}

/// Un servidor falso: cada función responde lo que diga [respuestas] (lo demás, nada).
class _Sesion extends Sesion {
  _Sesion(this.respuestas) : super('yo', 'token', 'r', DateTime.now().add(const Duration(hours: 1)));
  final Map<String, Object?> respuestas;
  final llamadas = <String>[];

  @override
  Future<dynamic> pedir(String metodo, String ruta, {Object? cuerpo, Map<String, String> cabeceras = const {}}) async {
    llamadas.add(ruta);
    if (ruta.startsWith('rpc/')) return respuestas[ruta.substring(4)];
    return null;
  }
}

class _Reproductor extends ChangeNotifier implements Reproductor {
  @override
  Json? actual;
  @override
  EstadoRepro estado = EstadoRepro.parado;
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Coleccion extends ChangeNotifier implements Coleccion {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Streams implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Descargas extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

String _hace(Duration d) => DateTime.now().subtract(d).toUtc().toIso8601String();

Map<String, dynamic> _perfil(String usuario, String nombre,
        {String relacion = 'ninguna', bool mio = false, int likes = 0, bool diLike = false, String color = ''}) =>
    {
      'id': 'id-$usuario',
      'usuario': usuario,
      'nombre': nombre,
      'foto_url': '',
      'banner_url': '',
      'relacion': mio ? 'yo' : relacion,
      'es_mio': mio,
      'privado': false,
      'publico': true,
      'mostrar_top': true,
      'bio': 'Bajista los fines de semana. Salsa dura, rock en español y lo que suene en la combi.',
      'frase': '',
      'generos': ['Salsa', 'Rock en español', 'Lo-fi'],
      'color_perfil': color,
      'creado': _hace(const Duration(days: 420)),
      'likes': likes,
      'di_like': diLike,
      'num_subidas': 0,
      'subidas': const [],
      'insignias': const [],
      'top_artistas': const [],
      'top_canciones': const [],
      'titulos': const [],
      'marco': 'ninguno',
      'efecto_nombre': 'ninguno',
    };

Map<String, dynamic> _social({bool mio = false, bool premium = false, int amigos = 0, bool presentacion = true}) => {
      'es_mio': mio,
      'nota': null,
      'presentacion': presentacion
          ? {'video_id': 'abc123', 'titulo': 'Lamento boliviano', 'artista': 'Enanitos Verdes', 'miniatura': '', 'inicio': 30}
          : null,
      'racha': {'actual': 12, 'record': 30},
      'animo': null,
      'vitrina': const [],
      'mural_abierto': true,
      'puedo_escribir_mural': false,
      'cumple_hoy': false,
      'completo': true,
      'aro': false,
      'amigos': amigos,
      'dueno_premium': premium,
      'suena_sola': premium,
      if (mio) 'pasos': {'foto': true, 'descripcion': true, 'nota': true, 'vitrina': true, 'presentacion': true, 'animo': true},
    };

Map<String, dynamic> _seguimiento(int seguidores, int seguidos, {bool loSigo = false, bool meSigue = false}) => {
      'seguidores': seguidores,
      'seguidos': seguidos,
      'lo_sigo': loSigo,
      'me_sigue': meSigue,
      'puedo_seguir': true,
    };

Map<String, dynamic> _historia(int id, String titulo, String artista) => {
      'id': id,
      'cancion': {'video_id': 'v$id', 'titulo': titulo, 'artista': artista, 'miniatura': ''},
      'inicio': 30,
      'texto': '',
      'estilo': 'medianoche',
      'creado': _hace(const Duration(days: 20)),
      'vence': _hace(const Duration(days: 19)),
      'es_mia': false,
      'vista': true,
    };

Map<String, dynamic> _destacadas(String usuario) => {
      'usuario': usuario,
      'nombre': 'Mateo Rivas',
      'foto_url': '',
      'es_mio': false,
      'activas': true,
      'maximo': 10,
      'maximo_historias': 50,
      'colecciones': [
        for (final (i, n) in ['Conciertos', 'Verano', 'Ruta', 'Salsa'].indexed)
          {
            'id': i + 1,
            'nombre': n,
            'total': 2,
            'historias': [_historia(i * 10 + 1, 'Canción ${i + 1}', 'Artista'), _historia(i * 10 + 2, 'Otra', 'Artista')],
          },
      ],
    };

/// El tema real, con Roboto en todos los textos (los botones heredan la fuente de las pruebas, que pinta bloques).
ThemeData _temaConRoboto() {
  final t = temaCaudal();
  return t.copyWith(textTheme: t.textTheme.apply(fontFamily: 'Roboto'), primaryTextTheme: t.primaryTextTheme.apply(fontFamily: 'Roboto'));
}

void main() {
  final carpeta = Platform.environment['CAPTURAS'];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
    await _fuente('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf', 'roboto-italic.ttf']);
    // lo que no dice su fuente sale con la de las pruebas (cuadritos): que sea Roboto también
    await _fuente('FlutterTest', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']);
    await _fuente('MaterialIcons', ['materialicons-regular.otf']);
    if (carpeta != null) Directory(carpeta).createSync(recursive: true);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Premium.i.reiniciar();
    EscuchandoAmigos.i.value = const {};
  });

  Future<void> pantalla(WidgetTester t, String nombre, Map<String, Object?> respuestas,
      {String? usuario, Size tam = const Size(390, 1500), Json? sonandoAqui}) async {
    final ses = _Sesion(respuestas);
    final repro = _Reproductor();
    if (sonandoAqui != null) {
      repro.actual = sonandoAqui;
      repro.estado = EstadoRepro.sonando;
    }
    final s = Servicios(
      cuenta: Cuenta(id: 'id-ana', usuario: 'ana', nombre: 'Ana', sesion: ses),
      ajustes: await t.runAsync(() => Ajustes.cargar('prueba')) as Ajustes,
      coleccion: _Coleccion(),
      reproductor: repro,
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    );
    t.view.physicalSize = tam * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final clave = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: clave,
      child: Caudal(
        s: s,
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: _temaConRoboto(), home: PerfilPagina(usuario: usuario)),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 200));
    }
    // ya cargó: lo que suena el amigo se pone a mano (la lista real se pide como mucho cada 45 s)
    final escuchando = respuestas['escuchando_amigos'];
    if (escuchando is List) {
      final mapa = <String, Escuchando>{};
      for (final d in escuchando) {
        final e = Escuchando.desde(d);
        if (e != null) mapa[e.id] = e;
      }
      EscuchandoAmigos.i.value = mapa;
    }
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    final error = t.takeException();
    if (carpeta != null) {
      await t.runAsync(() async {
        final ro = clave.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await ro.toImage(pixelRatio: 2);
        final datos = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$carpeta${Platform.pathSeparator}$nombre.png').writeAsBytesSync(datos!.buffer.asUint8List());
      });
    }
    expect(error, isNull, reason: nombre);
    await t.pumpWidget(const SizedBox());
    // la caché de imágenes deja un reloj de limpieza de 10 s
    await t.pump(const Duration(seconds: 12));
  }

  final escuchandoLuis = [
    {
      'id': 'id-luis',
      'usuario': 'luis',
      'nombre': 'Luis Quispe',
      'pista': {'video_id': 'dQw4w9WgXcQ', 'titulo': 'Vivir mi vida', 'artista': 'Marc Anthony', 'miniatura': ''},
      'sala': null,
      'actualizado': DateTime.now().toUtc().toIso8601String(),
    },
  ];

  testWidgets('mi perfil', (t) => pantalla(t, '1_propio', {
        'ver_perfil': _perfil('ana', 'Ana Torres', mio: true, likes: 48),
        'perfil_social': _social(mio: true, amigos: 23),
        'perfil_seguimiento': _seguimiento(312, 87),
      }, sonandoAqui: {'video_id': 'x1', 'titulo': 'Flor de lis', 'artista': 'Djavan', 'miniatura': ''}));

  testWidgets('perfil de un amigo', (t) => pantalla(t, '2_amigo', {
        'ver_perfil': _perfil('luis', 'Luis Quispe', relacion: 'amigo', likes: 129, diLike: true, color: '#F59E0B'),
        'perfil_social': _social(amigos: 41),
        'perfil_seguimiento': _seguimiento(1240, 310, loSigo: true, meSigue: true),
        'escuchando_amigos': escuchandoLuis,
      }, usuario: 'luis'));

  testWidgets('perfil de alguien que no es amigo', (t) => pantalla(t, '3_no_amigo', {
        'ver_perfil': _perfil('sofi', 'Sofía Mendoza', likes: 7, color: '#EC4899'),
        'perfil_social': _social(amigos: 5),
        'perfil_seguimiento': _seguimiento(58, 64),
      }, usuario: 'sofi'));

  testWidgets('perfil de un donador con fondo', (t) => pantalla(t, '4_donador', {
        'ver_perfil': _perfil('mateo', 'Mateo Rivas', likes: 2400, color: '#8B5CF6')
          ..['titulos'] = [
            {'clave': 'donador', 'nombre': 'Donador'}
          ],
        'perfil_social': _social(premium: true, amigos: 87),
        'perfil_seguimiento': _seguimiento(15800, 120, meSigue: true),
        'fondo_perfil_donador': {'fondo': 'aurora', 'url': ''},
        'destacadas_de': _destacadas('mateo'),
      }, usuario: 'mateo'));

  testWidgets('pantalla estrecha (320)', (t) => pantalla(t, '5_estrecha_320', {
        'ver_perfil': _perfil('valentina_rodriguez', 'Valentina Rodríguez Salazar', relacion: 'enviada', likes: 99999),
        'perfil_social': _social(amigos: 1203),
        'perfil_seguimiento': _seguimiento(1234567, 999),
      }, usuario: 'valentina_rodriguez', tam: const Size(320, 1400)));

  testWidgets('tablet o escritorio (820)', (t) => pantalla(t, '6_tablet_820', {
        'ver_perfil': _perfil('mateo', 'Mateo Rivas', likes: 2400, color: '#8B5CF6'),
        'perfil_social': _social(premium: true, amigos: 87),
        'perfil_seguimiento': _seguimiento(15800, 120, loSigo: true),
        'fondo_perfil_donador': {'fondo': 'aurora', 'url': ''},
        'destacadas_de': _destacadas('mateo'),
      }, usuario: 'mateo', tam: const Size(820, 1300)));}
