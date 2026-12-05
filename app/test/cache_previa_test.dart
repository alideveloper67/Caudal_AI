import 'dart:io';
import 'dart:typed_data';

import 'package:caudal/nucleo/cache_previa.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Descarga previa con wifi (nucleo/cache_previa.dart): qué baja, cuándo no, el tope y los fallos.
void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('caudal_previa_'));
  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  final t0 = DateTime(2026, 12, 5, 10);

  /// [total] bytes en trozos de hasta 1 MB (el mismo trozo reutilizado: no gasta memoria).
  Stream<List<int>> trozos(int total) async* {
    final mega = Uint8List(1 << 20);
    var queda = total;
    while (queda > 0) {
      final n = queda < mega.length ? queda : mega.length;
      yield n == mega.length ? mega : Uint8List.sublistView(mega, 0, n);
      queda -= n;
    }
  }

  group('lógica pura', () {
    test('solo con wifi, con red y con el ajuste puesto', () {
      expect(puedeBajarPrevia(activa: true, conDatos: false, sinRed: false), isTrue);
      expect(puedeBajarPrevia(activa: true, conDatos: true, sinRed: false), isFalse);
      expect(puedeBajarPrevia(activa: true, conDatos: false, sinRed: true), isFalse);
      expect(puedeBajarPrevia(activa: false, conDatos: false, sinRed: false), isFalse);
    });

    test('las 3 próximas, sin las que ya están ni las que fallaron', () {
      expect(elegirPrevias(['a', 'b', 'c', 'd'], yaEstan: {}), ['a', 'b', 'c']);
      expect(elegirPrevias(['a', 'b', 'c', 'd'], yaEstan: {'b'}), ['a', 'c']);
      expect(elegirPrevias(['a', '', 'a', 'c'], yaEstan: {}, evitar: {'c'}), ['a']);
    });

    test('el tope borra lo que hace más que no suena, nunca lo protegido', () {
      final l = [
        ArchivoPrevio('viejo', 'x', 100, t0),
        ArchivoPrevio('medio', 'y', 100, t0.add(const Duration(minutes: 1))),
        ArchivoPrevio('nuevo', 'z', 100, t0.add(const Duration(minutes: 2))),
      ];
      expect(sobrantesPrevia(l, 300), isEmpty);
      expect(sobrantesPrevia(l, 250).map((a) => a.videoId), ['viejo']);
      expect(sobrantesPrevia(l, 250, proteger: {'viejo'}).map((a) => a.videoId), ['medio']);
      // sitio para una más de 120
      expect(sobrantesPrevia(l, 300, hueco: 120).map((a) => a.videoId), ['viejo', 'medio']);
    });

    test('una copia adelantada se ve como tal (no «en el teléfono»)', () {
      expect(Fuente.archivo('/c/a.webm', videoId: 'a', previa: true).insignia, 'PRECARGADA');
      expect(Fuente.archivo('/c/a.mp3', videoId: 'a').insignia, 'EN EL TELÉFONO');
      expect(Fuente.archivo('/c/a.webm', previa: true).local, isTrue);
    });
  });

  group('CachePrevia', () {
    late bool datos;
    late DateTime ahora;
    late List<String> pedidas;
    late Map<String, Object> fallar; // video → error que lanza
    late int tamano;

    CachePrevia nueva({int topeMb = 300}) => CachePrevia(
          activa: () => true,
          topeMb: () => topeMb,
          carpeta: () async => dir,
          conDatos: () => datos,
          sinRed: () => false,
          reloj: () => ahora,
          escucharRed: false,
          bajar: (vid) async {
            pedidas.add(vid);
            final e = fallar[vid];
            if (e != null) throw e;
            return (datos: trozos(tamano), extension: 'webm', bytes: tamano);
          },
        );

    setUp(() {
      datos = false;
      ahora = t0;
      pedidas = [];
      fallar = {};
      tamano = 1000;
    });

    test('con wifi baja las 3 próximas y luego suenan desde el teléfono', () async {
      final c = nueva();
      c.pedir(['a', 'b', 'c', 'd'], sonando: 'x');
      await c.esperar();
      expect(pedidas, ['a', 'b', 'c']);
      expect(c.cuantas, 3);
      expect(c.bytesUsados, 3000);
      final r = c.ruta('a', usar: true);
      expect(r, isNotNull);
      expect(File(r!).lengthSync(), 1000);
      expect(p.basename(r), 'a.webm');
      expect(c.esSuya(r), isTrue);
      expect(c.esSuya('/otro/sitio/a.webm'), isFalse);
      // no queda nada a medias
      expect(dir.listSync().where((e) => e.path.endsWith('.part')), isEmpty);
      // pedir lo mismo otra vez no baja nada
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(pedidas, hasLength(3));
    });

    test('con datos móviles no baja nada', () async {
      datos = true;
      final c = nueva();
      c.pedir(['a', 'b']);
      await c.esperar();
      expect(pedidas, isEmpty);
      expect(c.cuantas, 0);
    });

    test('YouTube frena la conexión: se para un rato, sin reintentar en bucle', () async {
      fallar['a'] = Exception("LOGIN_REQUIRED: Sign in to confirm you're not a bot");
      final c = nueva();
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(pedidas, ['a']); // ni b ni c: se para todo
      expect(c.frenada, isTrue);
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(pedidas, ['a']);
      // pasado el freno vuelve a probar
      ahora = ahora.add(CachePrevia.esperaTrasBloqueo + const Duration(seconds: 1));
      fallar.clear();
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(pedidas, ['a', 'a', 'b', 'c']);
    });

    test('una que falla por otra cosa no se reintenta en media hora; las demás sí bajan', () async {
      fallar['b'] = Exception('Video unavailable');
      final c = nueva();
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(pedidas, ['a', 'b', 'c']);
      expect(c.fallidas, {'b'});
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(pedidas, ['a', 'b', 'c']);
      ahora = ahora.add(CachePrevia.esperaTrasFallo + const Duration(minutes: 1));
      fallar.clear();
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(pedidas.last, 'b');
      expect(c.tiene('b'), isTrue);
    });

    test('respeta el tope: se borra lo que hace más que no suena', () async {
      tamano = 30 << 20; // 30 MB por canción, tope de 100 MB
      final c = nueva(topeMb: 100);
      c.pedir(['a', 'b', 'c']);
      await c.esperar();
      expect(c.cuantas, 3);
      ahora = ahora.add(const Duration(minutes: 5));
      c.ruta('b', usar: true); // b sonó hace poco
      ahora = ahora.add(const Duration(minutes: 5));
      c.pedir(['d', 'e'], sonando: 'c');
      await c.esperar();
      expect(c.bytesUsados, lessThanOrEqualTo(100 << 20));
      // fuera la más vieja (a); la que suena (c) y las pedidas se quedan
      expect(c.tiene('a'), isFalse);
      expect(c.tiene('c'), isTrue);
      expect(c.tiene('d'), isTrue);
      expect(File(p.join(dir.path, 'a.webm')).existsSync(), isFalse);
    });

    test('una pista enorme (un set de horas) no se adelanta', () async {
      tamano = maximoPorPistaBytes + 1;
      final c = nueva(topeMb: 1000);
      c.pedir(['set']);
      await c.esperar();
      expect(c.tiene('set'), isFalse);
      expect(c.fallidas, contains('set'));
    });

    test('al abrir otra vez recuerda lo bajado y limpia lo que quedó a medias', () async {
      final c = nueva();
      c.pedir(['a', 'b']);
      await c.esperar();
      File(p.join(dir.path, 'z.part')).writeAsStringSync('medio');
      final otra = nueva();
      await otra.abrir();
      expect(otra.tiene('a') && otra.tiene('b'), isTrue);
      expect(File(p.join(dir.path, 'z.part')).existsSync(), isFalse);
    });

    test('descartar una copia que no abre y vaciar todo', () async {
      final c = nueva();
      c.pedir(['a', 'b']);
      await c.esperar();
      c.descartar('a');
      expect(c.ruta('a'), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(File(p.join(dir.path, 'a.webm')).existsSync(), isFalse);
      // y no se vuelve a bajar en seguida
      c.pedir(['a']);
      await c.esperar();
      expect(pedidas.where((v) => v == 'a'), hasLength(1));
      await c.vaciar();
      expect(c.cuantas, 0);
      expect(dir.listSync(), isEmpty);
    });

    test('si el sistema vació la caché, la copia ya no cuenta', () async {
      final c = nueva();
      c.pedir(['a']);
      await c.esperar();
      File(c.ruta('a')!).deleteSync();
      expect(c.ruta('a'), isNull);
      expect(c.tiene('a'), isFalse);
    });
  });
}
