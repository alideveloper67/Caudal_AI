// «Tu mes en Caudal»: la cuenta con un historial falso y las pantallas sin desbordes en teléfonos pequeños.
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/mixes.dart';
import 'package:caudal/nucleo/premium_letras.dart';
import 'package:caudal/nucleo/resumen_mensual.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/premium/tu_mes_pagina.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json _p(String id, String artista, {String genero = '', int duracion = 240, String? titulo}) => {
      'clave': 'yt:$id',
      'video_id': 'v$id',
      'titulo': titulo ?? 'Canción $id',
      'artista': artista,
      'artistas': [
        {'id': 'id_$artista', 'nombre': artista}
      ],
      'miniatura': '',
      'duracion': duracion,
      if (genero.isNotEmpty) 'genero': genero,
    };

/// [n] escuchas de [p] el [dia] del mes a la [hora].
List<Escucha> _veces(Json p, DateTime dia, int n, {int hora = 20}) =>
    [for (var i = 0; i < n; i++) Escucha(p, DateTime(dia.year, dia.month, dia.day, hora, i))];

/// Noviembre de 2026 (y un poco de octubre y de antes) con cifras redondas.
List<Escucha> historialFalso() {
  final a = _p('a', 'Ana', genero: 'rock'); // 4 min
  final b = _p('b', 'Beto', genero: 'salsa');
  final c = _p('c', 'Ana', genero: 'rock');
  final d = _p('d', 'Dora', genero: 'pop');
  final e = _p('e', 'Eli', genero: 'cumbia');
  final f = _p('f', 'Fede');
  final vieja = _p('v', 'Viejo', genero: 'rock');
  return [
    // antes de octubre: «a» y Ana ya se conocían
    ..._veces(a, DateTime(2026, 9, 3), 2),
    ..._veces(vieja, DateTime(2026, 9, 4), 1),
    // octubre: 20 escuchas de 4 min = 80 min
    for (var d = 1; d <= 20; d++) ..._veces(vieja, DateTime(2026, 10, d), 1),
    // noviembre: racha del 3 al 12 (10 días), luego sueltos el 20 y el 25
    for (var d = 3; d <= 12; d++) ..._veces(a, DateTime(2026, 11, d), 1, hora: 22),
    ..._veces(b, DateTime(2026, 11, 20), 6, hora: 8),
    ..._veces(c, DateTime(2026, 11, 20), 4, hora: 22),
    ..._veces(d, DateTime(2026, 11, 25), 3, hora: 22),
    ..._veces(e, DateTime(2026, 11, 25), 2, hora: 15),
    ..._veces(f, DateTime(2026, 11, 25), 1, hora: 15),
    // diciembre (el mes en curso): no cuenta
    ..._veces(f, DateTime(2026, 12, 2), 30),
  ];
}

class _Repro extends ChangeNotifier implements Reproductor {
  _Repro(this.ajustes, this.coleccion);
  @override
  final Ajustes ajustes;
  @override
  final Coleccion coleccion;
  @override
  Json? actual;
  @override
  EstadoRepro estado = EstadoRepro.parado;
  @override
  final ValueNotifier<Duration> posicion = ValueNotifier(Duration.zero);
  @override
  final ValueNotifier<Duration> duracion = ValueNotifier(Duration.zero);
  @override
  Future<void> dispose() async => super.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Col extends ChangeNotifier implements Coleccion {
  final datos = <String, Object?>{};
  @override
  Future<dynamic> estado(String clave) async => datos[clave];
  @override
  Future<void> guardarEstado(String clave, Object? valor) async => datos[clave] = valor;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Streams implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Descargas extends ChangeNotifier implements GestorDescargas {
  @override
  List<Descarga> get lista => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<(Servicios, _Col)> _servicios() async {
  SharedPreferences.setMockInitialValues({});
  final ajustes = await Ajustes.cargar('prueba');
  final col = _Col();
  return (
    Servicios(
      cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
      ajustes: ajustes,
      coleccion: col,
      reproductor: _Repro(ajustes, col),
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    ),
    col
  );
}

/// Monta [pagina] y devuelve lo que se rompió (los desbordes incluidos).
Future<List<String>> _montar(WidgetTester t, Servicios s, Widget pagina,
    {Size tam = const Size(320, 568), double escala = 1.0, Future<void> Function(WidgetTester)? despues}) async {
  final errores = <String>[];
  final anterior = FlutterError.onError;
  FlutterError.onError = (d) => errores.add(d.toString().split('\n').take(40).join('\n'));
  t.view.physicalSize = tam * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  try {
    await t.pumpWidget(Caudal(
      s: s,
      child: MaterialApp(
        theme: temaCaudal().copyWith(splashFactory: InkRipple.splashFactory),
        builder: (ctx, hijo) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(escala)),
          child: hijo!,
        ),
        home: pagina,
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    if (despues != null) await despues(t);
    await t.pump(const Duration(milliseconds: 300));
    final ex = t.takeException();
    if (ex != null) errores.add('$ex'.split('\n').first);
  } finally {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 100));
    t.takeException();
    FlutterError.onError = anterior;
  }
  return errores;
}

void main() {
  const noviembre = MesCalendario(2026, 11);

  group('la cuenta del mes', () {
    final r = ResumenMensual.calcular(historialFalso(), noviembre);

    test('minutos, escuchas y días', () {
      expect(r.escuchas, 26);
      expect(r.minutos, 26 * 4);
      expect(r.diasConMusica, 12);
      expect(r.suficiente, isTrue);
    });

    test('top de canciones y artistas', () {
      expect([for (final c in r.topCanciones) c.nombre],
          ['Canción a', 'Canción b', 'Canción c', 'Canción d', 'Canción e']);
      expect(r.topCanciones.first.escuchas, 10);
      expect(r.topPistas.first['video_id'], 'va');
      // Ana suma «a» y «c»
      expect(r.topArtistas.first.nombre, 'Ana');
      expect(r.topArtistas.first.escuchas, 14);
      expect([for (final a in r.topArtistas) a.nombre], ['Ana', 'Beto', 'Dora', 'Eli', 'Fede']);
    });

    test('la racha más larga es de días seguidos dentro del mes', () {
      expect(r.rachaMasLarga, 10);
    });

    test('la hora y el día de más música', () {
      expect(r.horaTop, 22);
      expect(r.minutosPorHora[22], (10 + 4 + 3) * 4);
      expect(r.minutosPorHora.length, 24);
      // el 20 de noviembre de 2026 es viernes: 10 escuchas, más que cualquier otro día
      expect(r.diaTop, DateTime(2026, 11, 20).weekday - 1);
    });

    test('géneros de más a menos, con su parte', () {
      expect(r.generos.first.clave, 'rock');
      expect(r.generos.first.porcentaje, 56); // 14 de 25 con género
      expect([for (final g in r.generos) g.clave], ['rock', 'salsa', 'pop', 'cumbia']);
      expect(r.generos.fold<int>(0, (a, g) => a + g.porcentaje), inInclusiveRange(99, 101));
    });

    test('descubrimientos: lo que sonó por primera vez este mes', () {
      // «a» ya sonaba en septiembre; b, c, d, e, f son nuevas
      expect(r.cancionesNuevas, 5);
      // Ana ya se conocía: Beto, Dora, Eli, Fede
      expect(r.artistasNuevos, 4);
      expect(r.artistasDescubiertos.first, 'Beto');
      expect(r.primerMes, isFalse);
    });

    test('comparación con el mes anterior', () {
      expect(r.minutosMesAnterior, 80);
      expect(r.variacion, 30); // 104 contra 80
    });

    test('la frase tiene personalidad y es estable', () {
      expect(r.frase, isNotEmpty);
      expect(ResumenMensual.calcular(historialFalso(), noviembre).frase, r.frase);
      // Ana sonó en 14 de 26 escuchas (más del 45 %)
      expect(r.frase, contains('Ana'));
    });

    test('la frase cambia con lo que pasó en el mes', () {
      final a = _p('a', 'Ana');
      final todos = [for (var d = 1; d <= 30; d++) ..._veces(_p('x$d', 'Art$d'), DateTime(2026, 11, d), 1)];
      expect(ResumenMensual.calcular(todos, noviembre).frase, contains('ni un solo día'));
      final subio = [
        ..._veces(a, DateTime(2026, 10, 5), 2),
        for (var i = 0; i < 12; i++) ..._veces(_p('n$i', 'N$i'), DateTime(2026, 11, 2 + i * 2), 1),
      ];
      expect(ResumenMensual.calcular(subio, noviembre).frase, contains('más música que octubre'));
      final noche = [for (var i = 0; i < 12; i++) ..._veces(_p('m$i', 'M$i'), DateTime(2026, 11, 1 + i * 2), 1, hora: 2)];
      expect(ResumenMensual.calcular(noche, noviembre).frase, contains('madrugada'));
    });

    test('un mes vacío y el primer mes', () {
      final vacio = ResumenMensual.calcular(historialFalso(), const MesCalendario(2026, 6));
      expect(vacio.escuchas, 0);
      expect(vacio.suficiente, isFalse);
      final primero = ResumenMensual.calcular(historialFalso(), const MesCalendario(2026, 9));
      expect(primero.primerMes, isTrue);
      expect(primero.cancionesNuevas, 0); // sin nada antes, «nuevo» no dice nada
    });

    test('el mes del resumen es el anterior, también en enero', () {
      expect(MesCalendario.delResumen(DateTime(2026, 12, 1)), noviembre);
      expect(MesCalendario.delResumen(DateTime(2027, 1, 1)), const MesCalendario(2026, 12));
      expect(const MesCalendario(2027, 1).anterior, const MesCalendario(2026, 12));
    });

    test('el archivo: meses con música suficiente, sin el mes en curso', () {
      final meses = ResumenMensual.mesesConResumen(historialFalso(), ahora: DateTime(2026, 12, 11));
      expect(meses, [noviembre, const MesCalendario(2026, 10)]);
    });

    test('variación: más, menos, igual y sin datos', () {
      ResumenMensual con(int a, int b) => ResumenMensual(mes: noviembre, escuchas: 20, minutos: a, minutosMesAnterior: b);
      expect(con(150, 100).variacion, 50);
      expect(con(50, 100).variacion, -50);
      expect(con(100, 100).variacion, 0);
      expect(con(100, 0).variacion, isNull);
    });
  });

  group('el aviso del día 1', () {
    test('sale desde el día 1, una vez por mes', () async {
      final col = _Col();
      expect(await ResumenMensual.tocaAviso(col, ahora: DateTime(2026, 12, 1)), isTrue);
      expect(await ResumenMensual.tocaAviso(col, ahora: DateTime(2026, 12, 3)), isTrue);
      expect(await ResumenMensual.tocaAviso(col, ahora: DateTime(2026, 12, 15)), isFalse);
      await ResumenMensual.marcarAviso(col, ahora: DateTime(2026, 12, 1));
      expect(await ResumenMensual.tocaAviso(col, ahora: DateTime(2026, 12, 2)), isFalse);
      // el mes siguiente vuelve
      expect(await ResumenMensual.tocaAviso(col, ahora: DateTime(2027, 1, 1)), isTrue);
    });
  });

  group('pantallas', () {
    setUp(() => esPremiumLetras = () => true);
    tearDown(() => esPremiumLetras = () => false);

    final hoy = DateTime(2026, 12, 1, 10);

    for (final (tam, escala) in [
      (const Size(320, 568), 1.0),
      (const Size(320, 568), 1.2),
      (const Size(360, 640), 1.0),
      (const Size(412, 915), 1.2),
    ]) {
      testWidgets('el mes completo sin desbordes a ${tam.width.toInt()}x${tam.height.toInt()} letra $escala', (t) async {
        final (s, _) = await _servicios();
        final e = await _montar(t, s, TuMesPagina(historial: historialFalso(), ahora: hoy), tam: tam, escala: escala,
            despues: (t) async {
          expect(find.text('Noviembre'), findsWidgets);
          expect(find.text('Tu reloj'), findsOneWidget);
          // recorre toda la página (las secciones se construyen al verse)
          await t.drag(find.byType(ListView).first, const Offset(0, -3000));
          await t.pump(const Duration(milliseconds: 200));
          expect(find.text('Comparte tu mes'), findsOneWidget);
          expect(find.text('Publicar en mi historia'), findsOneWidget);
          await t.ensureVisible(find.text('Cuadrada'));
          await t.pump();
          await t.tap(find.text('Cuadrada'));
          await t.pump(const Duration(milliseconds: 200));
          expect(find.text('Mi artista: Ana'), findsOneWidget);
        });
        expect(e, isEmpty);
      });
    }

    testWidgets('las tarjetas para compartir aguantan nombres larguísimos', (t) async {
      final (s, _) = await _servicios();
      final largo = 'Una canción con un título larguísimo que no cabría nunca en una sola línea de la tarjeta';
      final h = [
        ..._veces(_p('a', 'Ana'), DateTime(2026, 10, 1), 2),
        for (var i = 0; i < 6; i++)
          ..._veces(_p('l$i', 'Artista con un nombre también muy muy largo número $i', titulo: '$largo $i'),
              DateTime(2026, 11, 1 + i), 3),
      ];
      final r = ResumenMensual.calcular(h, noviembre);
      for (final f in FormatoTarjeta.values) {
        final e = await _montar(t, s, Scaffold(body: Center(child: SizedBox(width: 300, child: TarjetaTuMes(resumen: r, formato: f)))));
        expect(e, isEmpty, reason: f.name);
      }
    });

    testWidgets('sin datos suficientes lo dice sin romperse', (t) async {
      final (s, _) = await _servicios();
      final e = await _montar(t, s, TuMesPagina(historial: const [], ahora: hoy), despues: (t) async {
        expect(find.text('Tu primer mes está en camino'), findsOneWidget);
      });
      expect(e, isEmpty);
    });

    testWidgets('el archivo deja ver meses anteriores', (t) async {
      final (s, _) = await _servicios();
      final e = await _montar(t, s, TuMesPagina(historial: historialFalso(), ahora: DateTime(2026, 12, 11)),
          tam: const Size(360, 800), despues: (t) async {
        expect(find.widgetWithText(ChoiceChip, 'Octubre'), findsOneWidget);
        await t.tap(find.widgetWithText(ChoiceChip, 'Octubre'));
        await t.pump(const Duration(milliseconds: 200));
        expect(find.text('Octubre'), findsWidgets);
      });
      expect(e, isEmpty);
    });

    testWidgets('quien no es donador ve la vista previa con la invitación', (t) async {
      esPremiumLetras = () => false;
      final (s, _) = await _servicios();
      final e = await _montar(t, s, TuMesPagina(historial: historialFalso(), ahora: hoy), despues: (t) async {
        expect(find.byType(VistaPreviaTuMes), findsOneWidget);
        expect(find.text('Donar aquí'), findsOneWidget);
        expect(find.byType(ImageFiltered), findsOneWidget);
        expect(find.text('Publicar en mi historia'), findsNothing);
      });
      expect(e, isEmpty);
    });

    testWidgets('el aviso en Inicio sale, abre y al cerrarlo no vuelve', (t) async {
      final (s, col) = await _servicios();
      final r = ResumenMensual.calcular(historialFalso(), noviembre);
      final e = await _montar(t, s,
          Scaffold(body: AvisoTuMes(cargar: (_) async => r, ahora: hoy)), despues: (t) async {
        expect(find.text('Tu noviembre en Caudal'), findsOneWidget);
        await t.tap(find.byTooltip('Cerrar'));
        await t.pump();
        expect(find.text('Tu noviembre en Caudal'), findsNothing);
        expect(await ResumenMensual.tocaAviso(col, ahora: hoy), isFalse);
      });
      expect(e, isEmpty);
    });

    testWidgets('el texto de la historia cabe en el límite', (t) async {
      final r = ResumenMensual.calcular(historialFalso(), noviembre);
      expect(TuMesTextos.historia(r), 'Mi canción de noviembre · 2 h de música');
      expect(TuMesTextos.historia(r).length, lessThanOrEqualTo(80));
    });
  });
}
