// Arreglar etiquetas con MusicBrainz: respuestas grabadas (sin red), qué se pregunta y la
// escritura segura (con un ffmpeg de mentira: el audio no cambia y el original se recupera).
// Mismos casos que escritorio/pruebas/test_etiquetas_musicbrainz.py.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/etiquetas_musicbrainz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Object? _fixture(String nombre) =>
    jsonDecode(File('test/datos/musicbrainz/$nombre.json').readAsStringSync());

/// Un ffmpeg de mentira: los «archivos de audio» son JSON {audio, tags, dur, pic}.
class FfmpegFalso implements HerramientasAudio {
  final llamadas = <List<String>>[];
  bool cambiarAudio = false; // el archivo nuevo «sale» con otro audio
  bool fallar = false;

  @override
  Future<bool> ffmpeg(List<String> args) async {
    llamadas.add(args);
    if (fallar) return false;
    final entrada = jsonDecode(File(args[args.indexOf('-i') + 1]).readAsStringSync()) as Map;
    final salida = File(args.last);
    if (args.contains('md5')) {
      salida.writeAsStringSync('MD5=${md5Falso(entrada['audio'])}');
      return true;
    }
    final tags = Map<String, dynamic>.from(entrada['tags'] as Map);
    for (var i = 0; i < args.length - 1; i++) {
      if (args[i] == '-metadata' || args[i] == '-metadata:s:a:0') {
        final kv = args[i + 1];
        final j = kv.indexOf('=');
        tags[kv.substring(0, j)] = kv.substring(j + 1);
      }
    }
    final conTapa = args.contains('attached_pic');
    salida.writeAsStringSync(jsonEncode({
      'audio': cambiarAudio ? '${entrada['audio']}x' : entrada['audio'],
      'tags': tags,
      'dur': entrada['dur'],
      'pic': conTapa || entrada['pic'] == true,
    }));
    return true;
  }

  static String md5Falso(Object? a) => base64Encode(utf8.encode('$a'));

  @override
  Future<Json?> sondear(String archivo) async {
    final d = jsonDecode(File(archivo).readAsStringSync()) as Map;
    return {
      'format': {'tags': d['tags'], 'duration': '${d['dur']}'},
      'streams': [
        {'codec_type': 'audio', 'codec_name': 'mp3', 'sample_rate': '44100', 'channels': 2},
        if (d['pic'] == true) {'codec_type': 'video', 'disposition': {'attached_pic': 1}},
      ],
    };
  }
}

const cambios = <String, dynamic>{
  'titulo': 'Bohemian Rhapsody', 'artista': 'Queen', 'album': 'A Night at the Opera',
  'artista_album': 'Queen', 'anio': 1975, 'pista': 11, 'pistas': 12,
};

void main() {
  group('qué se pregunta', () {
    test('limpiar títulos de YouTube', () {
      expect(limpiar('Queen - Bohemian Rhapsody (Official Video Remastered)', 'Queen Official'),
          ('Bohemian Rhapsody', 'Queen'));
      expect(limpiar('Despacito ft. Daddy Yankee', 'Luis Fonsi - Topic'), ('Despacito', 'Luis Fonsi'));
      expect(limpiar('Tusa (Official Video)', 'KAROLGVEVO'), ('Tusa', 'KAROLG'));
      expect(limpiar('Bad Bunny - Monaco', ''), ('Monaco', 'Bad Bunny'));
      expect(limpiar('Song [feat. Someone]', 'Art'), ('Song', 'Art'));
    });

    test('la consulta solo lleva título, artista y duración', () {
      expect(consulta('Despacito (Official Video)', 'Luis Fonsi', 229),
          'recording:"Despacito" AND artist:"Luis Fonsi" AND dur:[225000 TO 233000]');
      final url = urlBusqueda('AC/DC: Back', 'AC/DC', 0).toString();
      expect(url, startsWith('https://musicbrainz.org/ws/2/recording?query='));
      expect(url, contains('fmt=json'));
      expect(url, isNot(contains('dur')));
      expect(consulta('Hola "x"', ''), r'recording:"Hola \"x\""');
    });

    test('el User-Agent dice quiénes somos', () {
      expect(userAgentMusicBrainz, 'Caudal/1.0 ( https://github.com/alideveloper67/Caudal_AI )');
    });

    test('una petición por segundo', () async {
      TurnoMusicBrainz.reiniciar();
      final marcas = <DateTime>[];
      for (var i = 0; i < 3; i++) {
        await TurnoMusicBrainz.esperar(const Duration(milliseconds: 200));
        marcas.add(DateTime.now());
      }
      expect(marcas[1].difference(marcas[0]).inMilliseconds, greaterThanOrEqualTo(190));
      expect(marcas[2].difference(marcas[1]).inMilliseconds, greaterThanOrEqualTo(190));
    });
  });

  group('respuestas grabadas', () {
    test('Bohemian Rhapsody elige el álbum original', () {
      final p = interpretar(_fixture('bohemian_rhapsody'), 355,
          'Queen - Bohemian Rhapsody (Official Video Remastered)', 'Queen Official');
      expect(p, isNotEmpty);
      final mejor = p.first;
      expect(mejor['titulo'], 'Bohemian Rhapsody');
      expect(mejor['artista'], 'Queen');
      expect(mejor['album'], 'A Night at the Opera');
      expect(mejor['anio'], 1975);
      expect(mejor['pista'], 11);
      expect(mejor['pistas'], 12);
      expect(mejor['confianza'], greaterThanOrEqualTo(0.95));
      expect(esFiable(mejor), isTrue);
      expect(mejor['portada'], 'https://coverartarchive.org/release/${mejor['lanzamiento']}/front-1200');
      expect('${mejor['portada_grupo']}', startsWith('https://coverartarchive.org/release-group/'));
      expect(p.take(2).every((x) => !'${x['album']}'.contains('Karaoke')), isTrue);
    });

    test('Despacito', () {
      final p = interpretar(_fixture('despacito'), 229, 'Despacito', 'Luis Fonsi');
      expect(p.first['titulo'], 'Despacito');
      expect('${p.first['artista']}', contains('Luis Fonsi'));
      expect(p.first['album'], 'VIDA');
      expect(p.first['anio'], 2019);
      final pop = p.where((x) => '${x['titulo']}'.contains('Pop')).toList();
      expect(pop, isNotEmpty);
      expect(pop.first['confianza'], lessThan(0.75));
    });

    test('sin resultados y basura', () {
      expect(interpretar(_fixture('sin_resultados'), 200, 'x', 'y'), isEmpty);
      expect(interpretar(<String, dynamic>{}, 0), isEmpty);
      expect(interpretar(null, 0), isEmpty);
    });

    test('una duración muy distinta se descarta', () {
      final datos = {
        'recordings': [
          {'id': 'r1', 'score': 100, 'title': 'A', 'length': 100000, 'artist-credit': [{'name': 'X'}], 'releases': []},
          {
            'id': 'r2', 'score': 90, 'title': 'A', 'length': 201000,
            'artist-credit': [{'name': 'X', 'joinphrase': ' & '}, {'name': 'Y'}],
            'releases': [
              {
                'id': 'rel', 'title': 'Disco', 'status': 'Official', 'date': '1999-02-01',
                'release-group': {'id': 'g', 'primary-type': 'Album'},
                'media': [
                  {'track-count': 10, 'track': [{'number': 'B2'}], 'track-offset': 6},
                ],
              },
            ],
          },
        ],
      };
      final p = interpretar(datos, 200, 'A', 'X');
      expect([for (final x in p) x['mbid']], ['r2']);
      expect(p.first['artista'], 'X & Y');
      expect(p.first['anio'], 1999);
      expect(p.first['pista'], 7);
    });

    test('cambios propuestos: solo lo distinto', () {
      final antes = {'titulo': 'Bohemian Rhapsody (Official Video)', 'artista': 'Queen Official', 'album': '',
        'anio': null, 'pista': null};
      final prop = {'titulo': 'Bohemian Rhapsody', 'artista': 'Queen', 'album': 'A Night at the Opera',
        'anio': 1975, 'pista': 11};
      final c = cambiosPropuestos(antes, prop);
      expect(c['titulo'], ('Bohemian Rhapsody (Official Video)', 'Bohemian Rhapsody'));
      expect(c.keys.toSet(), {'titulo', 'artista', 'album', 'anio', 'pista'});
      expect(cambiosPropuestos(prop, prop), isEmpty);
    });

    test('buscar reintenta si MusicBrainz está ocupado y solo manda título, artista y duración', () async {
      final pedidas = <Uri>[];
      final respuestas = [
        (503, Uint8List(0)),
        (200, Uint8List.fromList(File('test/datos/musicbrainz/despacito.json').readAsBytesSync())),
      ];
      final p = await buscarEnMusicBrainz('Despacito', 'Luis Fonsi', 229,
          pedir: (u) async {
            pedidas.add(u);
            return respuestas.removeAt(0);
          },
          esperarTurno: () async {},
          dormir: (_) async {});
      expect(pedidas, hasLength(2));
      expect(p.first['album'], 'VIDA');
      final q = pedidas.first.queryParameters;
      expect(q.keys.toSet(), {'query', 'fmt', 'limit'});
      expect(q['query'], contains('Despacito'));
      expect(q['query'], contains('Fonsi'));
      expect(q['query'], contains('225000'));
    });

    test('la portada solo se acepta si es JPEG o PNG', () async {
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);
      final b = await bajarPortada({'portada': 'https://x/1', 'portada_grupo': 'https://x/2'},
          pedir: (u) async => u.path.endsWith('1') ? (200, Uint8List.fromList(utf8.encode('<html>'))) : (200, jpeg),
          esperarTurno: () async {});
      expect(b, jpeg);
    });
  });

  group('escribir (ffmpeg de mentira)', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('caudal_etiquetas_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    String generar(String ext) {
      final f = File('${tmp.path}/prueba$ext');
      f.writeAsStringSync(jsonEncode({
        'audio': 'SONIDO', 'tags': {'title': 'Viejo (Official Video)', 'artist': 'Canal VEVO'}, 'dur': 3.0, 'pic': false,
      }));
      return f.path;
    }

    final tapa = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDB, 0, 0]);

    for (final ext in ['.mp3', '.m4a', '.flac']) {
      test('ida y vuelta con portada $ext', () async {
        final h = FfmpegFalso();
        final archivo = generar(ext);
        final bytesAntes = File(archivo).readAsBytesSync();
        final antes = await huellaAudio(archivo, h);
        final respaldo = await aplicarEtiquetas(archivo, cambios, h,
            portadaBytes: tapa, carpetaRespaldos: '${tmp.path}/respaldos');
        expect(await huellaAudio(archivo, h), antes);
        final e = await etiquetasActuales(archivo, h);
        expect([e['titulo'], e['artista'], e['album'], e['anio'], e['pista']],
            ['Bohemian Rhapsody', 'Queen', 'A Night at the Opera', 1975, 11]);
        expect(e['portada'], isTrue);
        // el audio se copió sin recomprimir
        final orden = h.llamadas.firstWhere((a) => a.contains('attached_pic'));
        expect(orden[orden.indexOf('-c') + 1], 'copy');
        expect(File(respaldo).existsSync(), isTrue);
        expect(File(respaldo).readAsBytesSync(), bytesAntes);
        await deshacerEtiquetas(archivo, respaldo);
        expect((await etiquetasActuales(archivo, h))['titulo'], 'Viejo (Official Video)');
        expect(File(respaldo).existsSync(), isFalse);
        // no quedan archivos a medias
        final nombres = tmp.listSync().map((x) => x.path.split(RegExp(r'[\\/]')).last).toList()..sort();
        expect(nombres, ['prueba$ext', 'respaldos']);
      });
    }

    for (final ext in ['.ogg', '.opus']) {
      test('$ext: sin portada y etiquetas también en la pista', () async {
        final h = FfmpegFalso();
        final archivo = generar(ext);
        await aplicarEtiquetas(archivo, cambios, h, portadaBytes: tapa, carpetaRespaldos: '${tmp.path}/r');
        final orden = h.llamadas.firstWhere((a) => a.contains('-map_metadata'));
        expect(orden, isNot(contains('attached_pic')));
        expect(orden, contains('-metadata:s:a:0'));
        final e = await etiquetasActuales(archivo, h);
        expect(e['titulo'], 'Bohemian Rhapsody');
        expect(e['portada'], isFalse);
      });
    }

    test('sin portada nueva se conserva la que había', () async {
      final h = FfmpegFalso();
      final archivo = generar('.mp3');
      await aplicarEtiquetas(archivo, {'titulo': 'Uno'}, h, portadaBytes: tapa, carpetaRespaldos: '${tmp.path}/r');
      await aplicarEtiquetas(archivo, {'titulo': 'Dos'}, h, carpetaRespaldos: '${tmp.path}/r');
      final e = await etiquetasActuales(archivo, h);
      expect(e['titulo'], 'Dos');
      expect(e['portada'], isTrue);
      expect(h.llamadas.last.contains('0:v?') || h.llamadas.any((a) => a.contains('0:v?')), isTrue);
    });

    test('si el audio nuevo no es idéntico, el original no se toca', () async {
      final h = FfmpegFalso()..cambiarAudio = true;
      final archivo = generar('.mp3');
      final antes = File(archivo).readAsBytesSync();
      await expectLater(aplicarEtiquetas(archivo, cambios, h, carpetaRespaldos: '${tmp.path}/r'),
          throwsA(isA<ErrorEtiquetas>()));
      expect(File(archivo).readAsBytesSync(), antes);
      expect(tmp.listSync().where((x) => x.path.contains('caudal-nuevo')), isEmpty);
      final r = Directory('${tmp.path}/r');
      expect(!r.existsSync() || r.listSync().isEmpty, isTrue);
    });

    test('si ffmpeg falla, el original no se toca', () async {
      final h = FfmpegFalso()..fallar = true;
      final archivo = generar('.m4a');
      final antes = File(archivo).readAsBytesSync();
      await expectLater(aplicarEtiquetas(archivo, cambios, h), throwsA(isA<ErrorEtiquetas>()));
      expect(File(archivo).readAsBytesSync(), antes);
      expect(tmp.listSync(), hasLength(1));
    });

    test('AAC suelto no guarda etiquetas', () async {
      final f = File('${tmp.path}/x.aac')..writeAsBytesSync([0xFF, 0xF1, 0, 0]);
      await expectLater(aplicarEtiquetas(f.path, cambios, FfmpegFalso()), throwsA(isA<ErrorEtiquetas>()));
    });
  });

  test('el comando copia el audio sin recomprimir', () {
    var cmd = comando('a.mp3', 'b.mp3', cambios, 't.jpg');
    expect(cmd[cmd.indexOf('-c') + 1], 'copy');
    expect(cmd, containsAll(['attached_pic', '-id3v2_version']));
    expect(cmd, containsAll(['title=Bohemian Rhapsody', 'track=11/12', 'date=1975']));
    expect(cmd.last, 'b.mp3');
    cmd = comando('a.ogg', 'b.ogg', cambios, 't.jpg');
    expect(cmd, isNot(contains('attached_pic')));
    expect(cmd, contains('-metadata:s:a:0'));
    cmd = comando('a.m4a', 'b.m4a', cambios);
    expect(cmd, containsAll(['0:v?', '+faststart']));
  });

  test('respaldos en la colección', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final col = await Coleccion.abrirEn(inMemoryDatabasePath);
    final tmp = Directory.systemTemp.createTempSync('caudal_resp_');
    final r = File('${tmp.path}/copia.mp3')..writeAsBytesSync([1, 2, 3]);
    await anotarRespaldo(col, '${tmp.path}/a.mp3', r.path, 4, {'titulo': 'viejo'});
    expect(await respaldos(col), hasLength(1));
    expect(await vaciarRespaldos(col), 3);
    expect(await respaldos(col), isEmpty);
    expect(r.existsSync(), isFalse);
    final id = await col.db.insert('descargas', {'url': 'u', 'titulo': 'a', 'artista': 'b', 'archivo': ''});
    await ponerEnColeccion(col, id, titulo: 'Nuevo', artista: 'Artista');
    final f = (await col.db.query('descargas', where: 'id = ?', whereArgs: [id])).first;
    expect([f['titulo'], f['artista']], ['Nuevo', 'Artista']);
    await col.cerrar();
    tmp.deleteSync(recursive: true);
  });

  test('las copias se borran solas a los 30 días', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final col = await Coleccion.abrirEn(inMemoryDatabasePath);
    final tmp = Directory.systemTemp.createTempSync('caudal_cad_');
    final vieja = File('${tmp.path}/vieja.mp3')..writeAsBytesSync([1]);
    final nueva = File('${tmp.path}/nueva.mp3')..writeAsBytesSync([2]);
    await anotarRespaldo(col, 'a.mp3', vieja.path, 1, {});
    await anotarRespaldo(col, 'b.mp3', nueva.path, 2, {});
    final ahora = DateTime.now();
    final lista = await col.estado(claveRespaldos) as List;
    (lista[0] as Map)['fecha'] = ahora.subtract(const Duration(days: 31)).millisecondsSinceEpoch / 1000.0;
    (lista[1] as Map)['fecha'] = ahora.subtract(const Duration(days: 29)).millisecondsSinceEpoch / 1000.0;
    await col.guardarEstado(claveRespaldos, lista);
    expect(await caducarRespaldos(col, ahora: ahora), 1);
    expect(vieja.existsSync(), isFalse);
    expect(nueva.existsSync(), isTrue);
    expect([for (final r in await respaldos(col)) r['respaldo']], [nueva.path]);
    expect(await caducarRespaldos(col, ahora: ahora), 0);
    await col.cerrar();
    tmp.deleteSync(recursive: true);
  });
}
