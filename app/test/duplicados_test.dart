// «Repetidas por su sonido»: el buscador escucha (con un decodificador de mentira), guarda las
// huellas en su caché, agrupa y propone con cuál quedarse.
import 'dart:typed_data';

import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/duplicados.dart';
import 'package:caudal/nucleo/huella_acustica.dart' show DatosHuella;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'huella_acustica_test.dart' show cancion, recodificar;

Json _p(int i, String titulo) => {
      'tipo': 'pista', 'clave': 'yt:v${'$i'.padLeft(10, '0')}', 'video_id': 'v${'$i'.padLeft(10, '0')}',
      'titulo': titulo, 'artista': 'Alguien', 'duracion': 40,
    };

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('junta la misma grabación aunque se llame distinto y deja aparte otra canción', () async {
    final col = await Coleccion.abrirEn(inMemoryDatabasePath);
    final a = _p(1, 'Mi canción'), b = _p(2, 'Mi cancion (Official Audio)'), c = _p(3, 'Otra cosa');
    for (final p in [a, b, c]) {
      await col.alternarMeGusta(p);
    }
    final original = cancion(11, segundos: 40);
    final senales = <String, Float64List>{
      'v1': original,
      'v2': recodificar(original),
      'v3': cancion(99, segundos: 40),
    };
    final cache = await CacheHuellas.abrir(inMemoryDatabasePath);
    var escuchadas = 0;
    final buscador = BuscadorDuplicados(
      col,
      analizarEnHilo: false,
      abrirCache: () async => _SinCerrar(cache),
      decodificar: (origen) async {
        escuchadas++;
        return senales[origen];
      },
    );
    final avances = <int>[];
    buscador.addListener(() => avances.add(buscador.hechas));

    // sin «incluir las de internet» no se escucha nada (todas son de internet aquí)
    await buscador.buscar();
    expect(escuchadas, 0);
    expect(buscador.soloInternet, 3);
    expect(buscador.grupos, isEmpty);

    await buscador.buscar(origenInternet: (p) async => '${p['video_id']}'.replaceAll(RegExp(r'^v0+'), 'v'));
    expect(escuchadas, 3);
    expect(buscador.total, 3);
    expect(buscador.fallidas, 0);
    expect(buscador.analizadas, 3);
    expect(buscador.trabajando, isFalse);
    expect(avances, contains(3));
    final grupos = buscador.grupos!;
    expect(grupos, hasLength(1));
    final g = grupos.single;
    expect({for (final m in g.miembros) m.clave}, {a['clave'], b['clave']});
    expect(g.miembros.first.conservar, isTrue);
    expect(g.miembros.last.mismaGrabacion, isTrue);
    expect(g.mejorParecido, greaterThan(0.62));
    expect(g.miembros.every((m) => !m.esArchivo), isTrue);

    // la segunda vez usa la caché: no vuelve a escuchar
    await buscador.buscar(origenInternet: (p) async => 'v1');
    expect(escuchadas, 3);
    expect(buscador.grupos, hasLength(1));
    await cache.db.close();
    await col.db.close();
  });

  test('si no se puede escuchar una, cuenta como fallida y sigue; «Detener» corta', () async {
    final col = await Coleccion.abrirEn(inMemoryDatabasePath);
    for (var i = 1; i <= 4; i++) {
      await col.alternarMeGusta(_p(i, 'Tema $i'));
    }
    final cache = await CacheHuellas.abrir(inMemoryDatabasePath);
    late BuscadorDuplicados b;
    var llamadas = 0;
    b = BuscadorDuplicados(col, analizarEnHilo: false, abrirCache: () async => _SinCerrar(cache),
        decodificar: (o) async {
      llamadas++;
      if (llamadas == 2) b.cancelar();
      return null; // no se pudo decodificar
    });
    await b.buscar(origenInternet: (p) async => 'x');
    expect(llamadas, 2);
    expect(b.fallidas, 2);
    expect(b.grupos, isEmpty);
    expect(b.trabajando, isFalse);
    await cache.db.close();
    await col.db.close();
  });

  test('la caché guarda y lee huellas por versión', () async {
    final cache = await CacheHuellas.abrir(inMemoryDatabasePath);
    final h = Uint32List.fromList([1, 2, 0xFFFFFFFF]);
    await cache.guardar('yt:x', 200, [
      [0.1, 0.2],
    ], h, 'archivo');
    final l = (await cache.leer('yt:x'))!;
    expect(l.duracion, 200);
    expect(l.origen, 'archivo');
    expect(l.datos.huella, h);
    expect(await cache.claves(), {'yt:x'});
    await cache.olvidar('yt:x');
    expect(await cache.leer('yt:x'), isNull);
    await cache.cerrar();
  });
}

/// La caché compartida entre búsquedas de la prueba (el buscador cierra la suya al terminar).
class _SinCerrar implements CacheHuellas {
  _SinCerrar(this._c);
  final CacheHuellas _c;
  @override
  Database get db => _c.db;
  @override
  Future<void> cerrar() async {}
  @override
  Future<void> guardar(String clave, double duracion, List<List<double>> contorno, Uint32List huella,
          String origen) =>
      _c.guardar(clave, duracion, contorno, huella, origen);
  @override
  Future<({double duracion, DatosHuella datos, String origen})?> leer(String clave) => _c.leer(clave);
  @override
  Future<Set<String>> claves() => _c.claves();
  @override
  Future<void> olvidar(String clave) => _c.olvidar(clave);
}
