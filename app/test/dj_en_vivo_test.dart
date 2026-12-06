// «DJ en vivo»: qué se analiza por adelantado y en qué orden (y cómo se reordena al tocar la cola), qué se le
// dice a la persona, y el interruptor en la hoja de la cola a 360 y 412 dp sin desbordes. El controlador no usa
// motores: las funciones de leer/analizar/origen son dobles.
import 'dart:async';

import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/nucleo/transicion_dj.dart';
import 'package:caudal/reproduccion/dj_en_vivo.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/dj_en_vivo_boton.dart';
import 'package:caudal/ui/paginas/cola_hoja.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json _p(int i) => {'tipo': 'pista', 'clave': 'yt:id$i', 'video_id': 'id$i', 'titulo': 'Canción $i', 'duracion': 200};

/// Un análisis completo (rejilla, frases, tonalidad) a [bpm].
AnalisisRitmo _ritmo(double bpm, {String camelot = '8A'}) {
  final p = 60 / bpm;
  final rej = [TramoRejilla(0.5, p, (199 / p).floor())];
  final pulsos = pulsosDeRejilla(rej);
  final frases = [for (var k = 0; k < pulsos.length; k += 32) pulsos[k]];
  return AnalisisRitmo(
    bpm: bpm, primerTiempo: 0.5, version: 3, confianza: 0.9, unoConf: 0.9, rejilla: rej, frases: frases,
    salidaInicio: frases[frases.length - 3], inicioMusica: 0.5, finMusica: 199, duracionAnalizada: 200,
    camelot: camelot, tonoConf: 0.9, energia: 0.6,
  );
}

/// Un analizador de mentira: cada análisis queda pendiente hasta que la prueba lo suelta.
class _Analizador {
  final datos = <String, AnalisisRitmo>{};
  final pedidos = <String>[];
  final _esperando = <String, Completer<AnalisisRitmo?>>{};
  final sinOrigen = <String>{};

  AnalisisRitmo? leer(String c) => datos[c];

  Future<AnalisisRitmo?> analizar(String c, String origen, double duracion) {
    pedidos.add(c);
    return (_esperando[c] = Completer()).future;
  }

  Future<String?> origen(Json p) async => sinOrigen.contains(p['clave']) ? null : 'archivo:${p['clave']}';

  Future<void> terminar(String c, AnalisisRitmo? r) async {
    if (r != null) datos[c] = r;
    _esperando.remove(c)!.complete(r);
    await _vuelta();
  }
}

Future<void> _vuelta() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('lo que se analiza por adelantado', () {
    late _Analizador a;
    late DjEnVivo dj;
    setUp(() {
      a = _Analizador();
      dj = DjEnVivo(leer: a.leer, analizar: a.analizar, origen: a.origen);
    });

    test('apagado no analiza nada', () async {
      dj.alCambiarCola(_p(0), [_p(1), _p(2)]);
      await _vuelta();
      expect(a.pedidos, isEmpty);
      expect(dj.estado, EstadoDjVivo.apagado);
      expect(DjEnVivo.aviso.value, DjEnVivo.textoApagado);
    });

    test('de una en una: la que suena, la siguiente y la otra', () async {
      dj.alCambiarCola(_p(0), [_p(1), _p(2), _p(3)]);
      dj.encender(true);
      await _vuelta();
      expect(a.pedidos, ['yt:id0']);
      expect(dj.estado, EstadoDjVivo.escuchando);
      expect(DjEnVivo.aviso.value, contains('Escuchando la siguiente'));
      await a.terminar('yt:id0', _ritmo(124));
      expect(a.pedidos, ['yt:id0', 'yt:id1']);
      await a.terminar('yt:id1', _ritmo(126));
      expect(a.pedidos, ['yt:id0', 'yt:id1', 'yt:id2']); // adelante = 2: la 3 aún no
      expect(dj.estado, EstadoDjVivo.lista);
      await a.terminar('yt:id2', _ritmo(128));
      await _vuelta();
      expect(a.pedidos.length, 3);
      expect(dj.pendientes, isEmpty);
    });

    test('al saltar o reordenar, lo nuevo pasa delante al momento', () async {
      dj.encender(true);
      dj.alCambiarCola(_p(0), [_p(1), _p(2)]);
      await _vuelta();
      expect(a.pedidos, ['yt:id0']);
      expect(dj.pendientes.map(DjEnVivo.claveDe), ['yt:id1', 'yt:id2']);
      // la persona pone la 7 la siguiente: va antes que la 1 (que ya no viene)
      final cambio = dj.alCambiarCola(_p(0), [_p(7), _p(1)]);
      expect(cambio, isTrue);
      expect(dj.pendientes.map(DjEnVivo.claveDe), ['yt:id7', 'yt:id1']);
      await a.terminar('yt:id0', _ritmo(124));
      expect(a.pedidos.last, 'yt:id7');
      // salta a la 7: la que suena ya está, la siguiente es la 1
      dj.alCambiarCola(_p(7), [_p(1)]);
      expect(dj.pendientes.map(DjEnVivo.claveDe), ['yt:id1']);
    });

    test('lo ya analizado no se repite y la misma cola no reordena nada', () async {
      a.datos['yt:id0'] = _ritmo(120);
      a.datos['yt:id1'] = _ritmo(122);
      dj.encender(true);
      expect(dj.alCambiarCola(_p(0), [_p(1)]), isTrue);
      await _vuelta();
      expect(a.pedidos, isEmpty);
      expect(dj.estado, EstadoDjVivo.lista);
      expect(DjEnVivo.aviso.value, '«Canción 1» está lista para mezclarse.');
      final m0 = _p(0), m1 = _p(1);
      dj.alCambiarCola(m0, [m1]);
      expect(dj.alCambiarCola(m0, [m1]), isFalse);
    });

    test('sin poder escucharla (sin internet) o sin pulso: fundido suave, y lo dice', () async {
      a.sinOrigen.add('yt:id1');
      a.datos['yt:id0'] = _ritmo(120);
      dj.encender(true);
      dj.alCambiarCola(_p(0), [_p(1), _p(2)]);
      await _vuelta();
      expect(dj.estado, EstadoDjVivo.sinAnalisis);
      expect(DjEnVivo.aviso.value, contains('fundido suave'));
      expect(a.pedidos, ['yt:id2']); // no se queda atascada: sigue con la otra
      await a.terminar('yt:id2', const AnalisisRitmo(bpm: 0, version: 3, duracionAnalizada: 200));
      dj.alCambiarCola(_p(0), [_p(2)]);
      expect(dj.estado, EstadoDjVivo.sinAnalisis);
      expect(DjEnVivo.aviso.value, contains('pulso claro'));
    });

    test('el plan del reproductor se cuenta tal cual', () async {
      a.datos['yt:id0'] = _ritmo(124);
      a.datos['yt:id1'] = _ritmo(128, camelot: '9A');
      dj.encender(true);
      final sig = _p(1);
      dj.alCambiarCola(_p(0), [sig]);
      final plan = planificarTransicion(sale: a.datos['yt:id0'], entra: a.datos['yt:id1'], duracionSale: 200);
      dj.ponerPlan(plan, sig);
      expect(DjEnVivo.aviso.value, 'Siguiente, «Canción 1»: ${plan.motivo}');
      expect(plan.motivo, contains('124 → 128'));
      // si la siguiente cambia, el plan viejo ya no se cuenta
      dj.alCambiarCola(_p(0), [_p(5)]);
      expect(DjEnVivo.aviso.value, isNot(contains('Siguiente, «Canción 1»')));
      // con una nota (plantilla o cambio guardado), se añade al final
      dj.alCambiarCola(_p(0), [sig]);
      dj.ponerPlan(plan, sig, nota: ' Con tu plantilla «Corte seco».');
      expect(DjEnVivo.aviso.value, endsWith('Con tu plantilla «Corte seco».'));
      dj.encender(false);
      expect(DjEnVivo.aviso.value, DjEnVivo.textoApagado);
    });
  });

  group('el interruptor', () {
    for (final ancho in [360.0, 412.0]) {
      testWidgets('solo, a $ancho dp: se lee entero y responde', (t) async {
        t.view.physicalSize = Size(ancho * 3, 800 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        var valor = false;
        await t.pumpWidget(MaterialApp(
          theme: temaCaudal().copyWith(splashFactory: NoSplash.splashFactory),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, poner) => InterruptorDjEnVivo(
                encendido: valor,
                aviso: 'Siguiente: Mezcla de 16 compases con cambio de graves, al compás (8A → 9A); 124 → 128 BPM.',
                alCambiar: (v) => poner(() => valor = v),
              ),
            ),
          ),
        ));
        expect(t.takeException(), isNull);
        expect(find.text('DJ en vivo'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('dj-en-vivo')));
        await t.pump();
        expect(valor, isTrue);
        await t.tap(find.byType(Switch));
        await t.pump();
        expect(valor, isFalse);
        expect(t.takeException(), isNull);
      });

      testWidgets('en la hoja de la cola, a $ancho dp: enciende el DJ en vivo y enseña el aviso', (t) async {
        SharedPreferences.setMockInitialValues({});
        final ajustes = await Ajustes.cargar('prueba');
        final r = _ReproductorFalso(ajustes);
        final s = Servicios(
          cuenta: Cuenta(id: 'prueba', usuario: 'prueba', nombre: 'Prueba'),
          ajustes: ajustes,
          coleccion: _ColeccionFalsa(),
          reproductor: r,
          streams: _StreamsFalsos(),
          descargas: _DescargasFalsas(),
          cerrarSesion: () async {},
        );
        t.view.physicalSize = Size(ancho * 2.75, 760 * 2.75);
        t.view.devicePixelRatio = 2.75;
        addTearDown(t.view.reset);
        DjEnVivo.aviso.value = DjEnVivo.textoApagado;
        await t.pumpWidget(Caudal(
          s: s,
          child: MaterialApp(
            theme: temaCaudal().copyWith(splashFactory: NoSplash.splashFactory),
            home: const Scaffold(body: HojaCola()),
          ),
        ));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull);
        // lo de siempre de la hoja sigue arriba, en su sitio; el interruptor va al final de la cola
        expect(find.text('Sonando ahora'), findsOneWidget);
        expect(find.text('Canción 0'), findsOneWidget);
        await t.scrollUntilVisible(find.byKey(const ValueKey('dj-en-vivo')), 120,
            scrollable: find.byType(Scrollable).first);
        await t.pump();
        expect(find.text('DJ en vivo'), findsOneWidget);
        expect(find.text(DjEnVivo.textoApagado), findsOneWidget);
        expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
        await t.tap(find.byKey(const ValueKey('dj-en-vivo')));
        await t.pump();
        expect(r.pedidos, [true]);
        expect(ajustes.sino('dj_en_vivo'), isTrue);
        expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
        // encendido: debajo, la plantilla del próximo cambio, «¿Qué sigue?» y los cambios guardados
        await t.pump();
        expect(find.byKey(const ValueKey('dj-plantilla')), findsOneWidget);
        expect(find.text('Próximo cambio: lo elige el DJ'), findsOneWidget);
        expect(find.byKey(const ValueKey('dj-que-sigue')), findsOneWidget);
        expect(t.takeException(), isNull);
        r.fijarPlantillaDj('corte');
        await t.pump();
        expect(find.text('Próximo cambio: Corte seco'), findsOneWidget);
        // el reproductor cuenta cómo va la siguiente (texto largo: dos líneas como mucho, sin desbordar)
        DjEnVivo.aviso.value = 'Siguiente: Tonos que chocan (8A → 3B): barrido de filtro de 4 compases; 124 → 124 BPM.';
        await t.pump();
        expect(find.textContaining('barrido de filtro'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tap(find.byType(Switch));
        await t.pump();
        expect(r.pedidos, [true, false]);
        expect(find.text(DjEnVivo.textoApagado), findsOneWidget);
      });
    }
  });
}

class _ReproductorFalso extends ChangeNotifier implements Reproductor {
  _ReproductorFalso(this.ajustes);

  @override
  final Ajustes ajustes;
  final pedidos = <bool>[];

  @override
  Json? actual = _p(0);
  @override
  Json? contexto;
  @override
  EstadoRepro estado = EstadoRepro.sonando;
  @override
  int pos = 0;
  @override
  List<Json> proximas = [_p(1)];
  @override
  List<Json> secuencia = [_p(0), _p(2)];
  @override
  List<Json> original = [];
  @override
  List<Json> get siguientesDeContexto => secuencia.sublist(pos + 1);
  @override
  Future<void> alternar() async {}
  @override
  String? plantillaDj;
  final plantillas = <String?>[];
  @override
  void fijarPlantillaDj(String? clave) {
    plantillas.add(clave);
    plantillaDj = clave;
    notifyListeners();
  }

  @override
  Future<void> ponerDjEnVivo(bool v) async {
    pedidos.add(v);
    await ajustes.poner('dj_en_vivo', v);
  }

  @override
  Future<void> dispose() async => super.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ColeccionFalsa extends ChangeNotifier implements Coleccion {
  @override
  bool meGusta(String? clave) => false;
  @override
  bool estaDescargada(Json pista) => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StreamsFalsos implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DescargasFalsas extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
