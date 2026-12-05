// Letras sin conexión: lo descargado se queda con su letra (aparte del tope de las vistas), se ve sin
// internet, la pasada de fondo solo gasta wifi y al borrar la descarga se suelta.
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/letras_cache.dart';
import 'package:caudal/nucleo/letras_sin_conexion.dart';
import 'package:caudal/ui/paginas/letras_sin_conexion_tarjeta.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> _letra(String t) => {
      'lineas': [
        [1000, t],
        [4000, '$t otra vez'],
      ],
      'texto': '$t\n$t otra vez',
    };

Json _pista(String clave, [String titulo = 'Canción']) =>
    {'tipo': 'pista', 'clave': clave, 'titulo': titulo, 'artista': 'Alguien'};

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LetrasSinConexion.pausaEntreLetras = Duration.zero;
  });

  group('LetrasCache: copias fijas', () {
    test('la letra fijada sobrevive al tope de las vistas y se ve sin internet', () async {
      final c = LetrasCache.prueba();
      var red = true;
      c.cargador = (p) async {
        if (!red) return {'lineas': [], 'texto': '', 'sin_red': true};
        return _letra('de ${p['clave']}');
      };
      expect(await c.fijar(_pista('yt:fija')), isTrue);
      expect(c.fijada('yt:fija'), isTrue);
      // se ven muchas otras canciones: la fija ya no está entre las recientes
      for (var i = 0; i < LetrasCache.tope + 20; i++) {
        await c.obtener(_pista('yt:otra$i'));
      }
      expect(c.cuantas, LetrasCache.tope);
      red = false;
      final sinRed = await c.obtener(_pista('yt:fija'));
      expect(lineasConTiempo(sinRed), [(1000, 'de yt:fija'), (4000, 'de yt:fija otra vez')],
          reason: 'la letra sincronizada sigue ahí sin internet');
      expect(c.todas.containsKey('yt:fija'), isTrue);
    });

    test('sin letra sincronizada guarda la normal; vacía no se fija', () async {
      final c = LetrasCache.prueba();
      c.cargador = (p) async =>
          p['clave'] == 'yt:texto' ? {'lineas': [], 'texto': 'solo texto'} : {'lineas': [], 'texto': ''};
      expect(await c.fijar(_pista('yt:texto')), isTrue);
      expect(c.de('yt:texto')!['texto'], 'solo texto');
      expect(await c.fijar(_pista('yt:nada')), isFalse);
      expect(c.cuantasFijas, 1);
    });

    test('lo ya visto se fija sin pedir nada a internet', () async {
      final c = LetrasCache.prueba();
      var pedidas = 0;
      c.cargador = (p) async {
        pedidas++;
        return _letra('x');
      };
      await c.obtener(_pista('yt:a'));
      expect(await c.fijar(_pista('yt:a'), red: false), isTrue);
      expect(pedidas, 1);
    });

    test('elegir otra letra a mano también cambia la copia fija; soltar la libera', () async {
      final c = LetrasCache.prueba();
      c.cargador = (_) async => _letra('buscada');
      await c.fijar(_pista('yt:a'));
      c.elegir('yt:a', {'lineas': [[500, 'la mía']], 'texto': 'la mía'});
      // aunque se olvide de las recientes, la fija ya es la elegida
      for (var i = 0; i < LetrasCache.tope + 1; i++) {
        c.guardar('yt:r$i', _letra('r$i'));
      }
      expect(c.de('yt:a')!['texto'], 'la mía');
      c.soltar('yt:a');
      expect(c.fijada('yt:a'), isFalse);
      expect(c.de('yt:a'), isNull);
    });

    test('«buscar de nuevo» (olvidar) vuelve a pedir y la nueva queda fija', () async {
      final c = LetrasCache.prueba();
      var n = 0;
      c.cargador = (_) async => _letra('versión ${++n}');
      await c.fijar(_pista('yt:a'));
      c.olvidar('yt:a');
      final nueva = await c.obtener(_pista('yt:a'));
      expect(nueva!['texto'], startsWith('versión 2'));
      expect(c.fijada('yt:a'), isTrue);
      expect(c.de('yt:a')!['texto'], startsWith('versión 2'));
    });

    test('se guarda en la biblioteca y se lee al volver a la cuenta', () async {
      final col = await Coleccion.abrirEn(inMemoryDatabasePath);
      await col.guardarEstado('letras_fijas', null);
      final c = LetrasCache.prueba()..cargador = (_) async => _letra('guardada');
      c.vincular(col);
      await c.fijar(_pista('yt:a'));
      c.vincular(null); // se cambia de cuenta: lo pendiente se escribe ya
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final otra = LetrasCache.prueba()..cargador = (_) async => throw Exception('sin internet');
      otra.vincular(col);
      await otra.listo();
      expect(otra.fijada('yt:a'), isTrue);
      expect((await otra.obtener(_pista('yt:a')))!['texto'], startsWith('guardada'));
    });
  });

  group('LetrasSinConexion', () {
    late Coleccion col;
    late LetrasCache letras;
    late List<Json> descargadas;
    var wifi = true;
    late LetrasSinConexion l;

    setUp(() async {
      col = await Coleccion.abrirEn(inMemoryDatabasePath);
      // la base en memoria es la misma en todas las pruebas: se empieza de cero
      await col.guardarEstado('letras_fijas_sin', null);
      letras = LetrasCache.prueba()
        ..cargador = (p) async =>
            '${p['titulo']}'.contains('Instrumental') ? {'lineas': [], 'texto': ''} : _letra('${p['titulo']}');
      descargadas = [_pista('yt:1', 'Una'), _pista('yt:2', 'Dos'), _pista('yt:3', 'Instrumental')];
      wifi = true;
      l = LetrasSinConexion.prueba(letras: letras, conWifi: () => wifi)
        ..iniciar(col, null, listar: () async => descargadas, demora: const Duration(hours: 1));
    });

    tearDown(() => l.detener());

    test('la pasada con wifi guarda la letra de lo descargado y cuenta las que no tienen', () async {
      await l.pasada();
      expect(letras.fijada('yt:1'), isTrue);
      expect(letras.fijada('yt:2'), isTrue);
      expect(letras.fijada('yt:3'), isFalse);
      expect(l.cuenta, (descargadas: 3, conLetra: 2, sinLetra: 1));
    });

    test('con datos móviles la pasada de fondo no gasta nada; lo recién descargado sí se busca', () async {
      wifi = false;
      await l.pasada();
      expect(letras.cuantasFijas, 0);
      await l.pasada(conDatos: true, soloNuevas: true);
      expect(letras.cuantasFijas, 2);
    });

    test('al borrar una descarga se suelta su letra', () async {
      await l.pasada();
      descargadas.removeWhere((p) => p['clave'] == 'yt:1');
      await l.revisar();
      expect(letras.fijada('yt:1'), isFalse);
      expect(letras.fijada('yt:2'), isTrue);
      expect(l.cuenta.descargadas, 2);
    });

    test('si de pronto no se ve ninguna descarga (memoria sin montar) no se suelta nada', () async {
      await l.pasada();
      final antes = List.of(descargadas);
      descargadas = [];
      final otra = LetrasSinConexion.prueba(letras: letras, conWifi: () => true)
        ..iniciar(col, null, listar: () async => descargadas, demora: const Duration(hours: 1));
      await otra.revisar();
      expect(letras.cuantasFijas, 2);
      otra.detener();
      descargadas = antes;
    });

    test('las que no tenían letra no se reintentan en cada pasada', () async {
      var pedidas = 0;
      letras.cargador = (p) async {
        pedidas++;
        return {'lineas': [], 'texto': ''};
      };
      await l.pasada();
      final primera = pedidas;
      await l.pasada();
      expect(pedidas, primera, reason: 'se esperan ${LetrasSinConexion.reintentarSinLetra.inDays} días');
      await l.buscarAhora();
      expect(pedidas, greaterThan(primera), reason: 'si la persona lo pide, se vuelve a intentar');
    });

    testWidgets('la tarjeta de Ajustes › Letra cuenta las guardadas', (t) async {
      await t.runAsync(() => l.pasada());
      await t.pumpWidget(MaterialApp(home: Scaffold(body: TarjetaLetrasSinConexion(letras: l))));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      expect(find.text('Letras sin conexión'), findsOneWidget);
      expect(find.textContaining('2 de 3 descargas tienen su letra guardada'), findsOneWidget);
      expect(find.textContaining('1 no tiene letra conocida'), findsOneWidget);
    });
  });
}
