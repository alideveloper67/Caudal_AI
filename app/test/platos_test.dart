// Los Platos: las cuentas (rejilla, SYNC y fase, deriva, bucles, CUE, crossfader, volumen de mpv,
// ecualizador y filtro, efectos) y la mesa en vivo con motores de mentira (lo que se manda a mpv y lo
// que se graba).
import 'dart:async';
import 'dart:math';

import 'package:caudal/nucleo/platos.dart';
import 'package:caudal/nucleo/platos_control.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:caudal/nucleo/set_grabado.dart';
import 'package:flutter_test/flutter_test.dart';

class MotorFalso implements MotorPlato {
  final llamadas = <String>[];
  final props = <String, String>{};
  final ordenes = <List<String>>[];
  final velocidades = <double>[];
  final volumenes = <double>[];
  final saltos = <double>[];
  double? posExacta;
  bool sonando = false;
  String? abierto;
  bool rechazarAf = false;
  final _pos = StreamController<double>.broadcast();
  final _dur = StreamController<double>.broadcast();
  final _fin = StreamController<bool>.broadcast();

  @override
  Future<void> abrir(String origen) async {
    abierto = origen;
    llamadas.add('abrir');
  }

  @override
  Future<void> reproducir() async {
    sonando = true;
    llamadas.add('play');
  }

  @override
  Future<void> pausar() async {
    sonando = false;
    llamadas.add('pausa');
  }

  @override
  Future<void> ir(double s) async {
    saltos.add(s);
    llamadas.add('ir');
  }

  @override
  Future<void> velocidad(double v) async => velocidades.add(v);
  @override
  Future<void> volumen(double v) async => volumenes.add(v);

  @override
  Future<void> propiedad(String clave, String valor) async {
    if (clave == 'af' && rechazarAf) throw StateError('sin filtros');
    props[clave] = valor;
  }

  @override
  Future<void> orden(List<String> o) async => ordenes.add(o);
  @override
  Future<double?> posicion() async => posExacta;
  @override
  Stream<double> get posiciones => _pos.stream;
  @override
  Stream<double> get duraciones => _dur.stream;
  @override
  Stream<bool> get terminado => _fin.stream;
  @override
  Future<void> cerrar() async {}
}

class Reloj {
  double t = 0;
  double call() => t;
}

/// Análisis con rejilla: pulsos desde [t0] cada 60/[bpm].
AnalisisRitmo analisis(double bpm, {double t0 = 0.1, double dur = 200, double uno = 0.1}) => AnalisisRitmo(
      bpm: bpm,
      primerTiempo: uno,
      version: 3,
      confianza: 0.9,
      duracionAnalizada: dur,
      rejilla: [TramoRejilla(t0, 60 / bpm, (dur / (60 / bpm)).floor())],
      frases: const [0.1, 16.1],
      camelot: '8A',
      tonoConf: 0.9,
    );

Map<String, dynamic> pista(int i, {double dur = 200}) =>
    {'tipo': 'pista', 'clave': 'yt:id$i', 'video_id': 'id$i', 'titulo': 'Canción $i', 'artista': 'Artista $i', 'duracion': dur};

void main() {
  group('rejilla', () {
    test('pulso ↔ segundo, con dos tramos (el tempo deriva)', () {
      final r = RejillaPlato([const TramoRejilla(1.0, 0.5, 10), const TramoRejilla(6.0, 0.4, 20)], uno: 1.0);
      expect(r.pulsoEn(1.0), 0);
      expect(r.pulsoEn(2.25), 2.5);
      expect(r.pulsoEn(6.0), 10);
      expect(r.pulsoEn(6.6), closeTo(11.5, 1e-9));
      expect(r.tiempoDePulso(11.5), closeTo(6.6, 1e-9));
      expect(r.tiempoDePulso(2.5), closeTo(2.25, 1e-9));
      expect(r.tiempoDePulso(-2), closeTo(0, 1e-9), reason: 'antes del primer tramo sigue con su periodo');
      expect(r.cuantizar(2.4), closeTo(2.5, 1e-9));
      expect(r.bpmEn(2), 120);
      expect(r.bpmEn(7), 150);
      expect(r.esInicioDeCompas(0), isTrue);
      expect(r.esInicioDeCompas(4), isTrue);
      expect(r.esInicioDeCompas(5), isFalse);
      expect([for (final (i, _) in r.pulsosEntre(1.9, 3.1)) i], [2, 3, 4]);
    });

    test('sin rejilla pero con tempo y fase: un tramo desde «uno»; sin fase: vacía', () {
      final a = const AnalisisRitmo(bpm: 120, primerTiempo: 0.3, duracionAnalizada: 100);
      final r = RejillaPlato.de(a, duracion: 100);
      expect(r.valida, isTrue);
      expect(r.cuantizar(0.82), closeTo(0.8, 1e-9));
      expect(RejillaPlato.de(a.copiaCon(sinFase: true)).valida, isFalse);
      expect(RejillaPlato.de(const AnalisisRitmo(bpm: 0)).valida, isFalse);
      expect(RejillaPlato.de(null).valida, isFalse);
    });
  });

  group('SYNC: tempo y fase', () {
    test('velocidad para igualar, contando doble y mitad; null si hace falta más de 16 %', () {
      expect(velocidadSync(128, 120), closeTo(128 / 120, 1e-12));
      expect(multiploSync(128, 64), 2);
      expect(velocidadSync(128, 65), closeTo(128 / 130, 1e-12));
      expect(multiploSync(85, 170), 0.5);
      expect(velocidadSync(140, 100), isNull);
      expect(velocidadSync(0, 120), isNull);
    });

    test('desfase envuelto a medio pulso y la corrección que lo anula', () {
      expect(envolverFase(0.75), -0.25);
      expect(envolverFase(-0.6), closeTo(0.4, 1e-12));
      expect(envolverFase(0.5), -0.5);
      final d = desfasePulsos(10.0, 20.1, 1);
      expect(d, closeTo(0.1, 1e-9));
      expect(correccionFase(d, 0.5, 1), closeTo(-0.05, 1e-12));
      expect(errorFaseMs(d, 0.5, 1), closeTo(50, 1e-9));
      // contando doble: la de 64 BPM tiene un pulso por cada dos del maestro
      expect(desfasePulsos(10.0, 5.05, 2), closeTo(0.1, 1e-9));
      expect(correccionFase(0.1, 0.9375, 2), closeTo(-0.046875, 1e-12));
    });

    test('posición en fase: el pulso del que entra coincide con el del maestro', () {
      final rb = RejillaPlato([const TramoRejilla(0.2, 0.46875, 400)]);
      final pos = posicionEnFase(rb, 4.0, 15.8, 1);
      final f = rb.pulsoEn(pos);
      expect(f - f.floorToDouble(), closeTo(0.8, 1e-9));
      expect((pos - 4.0).abs(), lessThanOrEqualTo(0.46875 / 2 + 1e-9), reason: 'el punto más cercano');
    });

    test('corrección de deriva: nada con poco, suave hasta 70 ms, salto si es más', () {
      expect(CorreccionDeriva.para(8, -0.004).nada, isTrue);
      final suave = CorreccionDeriva.para(30, -0.015);
      expect(suave.salto, 0);
      expect(suave.factor, lessThan(1), reason: 'va adelantado: frena un poco');
      expect(1 - suave.factor, lessThanOrEqualTo(CorreccionDeriva.ajusteMax + 1e-12));
      expect((1 - suave.factor) * suave.segundos * 1000, closeTo(30, 1e-6), reason: 'recupera justo lo que iba');
      expect(CorreccionDeriva.para(-30, 0.015).factor, greaterThan(1));
      final salto = CorreccionDeriva.para(120, -0.06);
      expect(salto.salto, -0.06);
      expect(salto.factor, 1);
    });
  });

  group('bucles y CUE', () {
    final r = RejillaPlato([const TramoRejilla(0.1, 0.5, 400)]);

    test('bucle al pulso más cercano, mitad/doble sin mover el inicio, repetir hacia atrás', () {
      final bu = bucleDesde(r, 5.23, 4)!;
      expect(bu.$1, closeTo(5.1, 1e-9));
      expect(bu.$2, closeTo(7.1, 1e-9));
      expect(bucleConLargo(r, bu.$1, 8)!.$2, closeTo(9.1, 1e-9));
      expect(bucleMitad(1), 1);
      expect(bucleDoble(16), 16);
      expect(bucleDoble(4), 8);
      final rep = bucleRepetir(r, 5.45, 0.5)!;
      expect(rep.$1, closeTo(5.35, 1e-9), reason: 'el último medio pulso que ya sonó');
      expect(rep.$2, closeTo(5.6, 1e-9));
      expect(bucleDesde(RejillaPlato.vacia(), 3, 4), isNull);
    });

    test('CUE como un CDJ', () {
      expect(alPulsarCue(sonando: true, pos: 10, cue: 2), AccionCue.volverYPausar);
      expect(alPulsarCue(sonando: false, pos: 10, cue: 2), AccionCue.fijarAqui);
      expect(alPulsarCue(sonando: false, pos: 2.01, cue: 2), AccionCue.previa);
    });
  });

  group('volumen y crossfader', () {
    test('curva suave: potencia constante en todo el recorrido', () {
      for (var x = -1.0; x <= 1.0; x += 0.1) {
        final (a, b) = gananciasCruce(x, CurvaCruce.suave);
        expect(a * a + b * b, closeTo(1, 1e-9));
      }
      expect(gananciasCruce(-1, CurvaCruce.suave).$1, 1.0);
      expect(gananciasCruce(-1, CurvaCruce.suave).$2, closeTo(0, 1e-12));
    });

    test('curva mezcla: las dos a tope en el medio; corte: casi en seco en la punta', () {
      expect(gananciasCruce(0, CurvaCruce.mezcla), (1.0, 1.0));
      expect(gananciasCruce(0.5, CurvaCruce.mezcla), (0.5, 1.0));
      expect(gananciasCruce(0.85, CurvaCruce.corte), (1.0, 1.0));
      final (a, b) = gananciasCruce(0.95, CurvaCruce.corte);
      expect(a, closeTo(0.5, 1e-9));
      expect(b, 1);
      expect(gananciasCruce(1, CurvaCruce.corte).$1, 0);
    });

    test('el volumen de mpv es cúbico: ida y vuelta', () {
      expect(volumenMpv(1), 100);
      expect(volumenMpv(0), 0);
      expect(volumenMpv(0.125), closeTo(50, 1e-9));
      for (final g in [0.05, 0.3, 0.75, 1.2]) {
        expect(gananciaDeVolumenMpv(volumenMpv(g)), closeTo(g, 1e-9));
      }
      expect(gananciaCanal(0.5), 0.25);
    });
  });

  group('ecualizador y filtro con solo `equalizer`', () {
    test('perillas: +6 dB arriba, −26 dB abajo; el filtro apagado en el medio', () {
      expect(dbPerilla(1), 6);
      expect(dbPerilla(-1), -26);
      expect(dbPerilla(0), 0);
      expect(dbPerilla(-0.5), closeTo(-26 * pow(0.5, 1.5), 1e-9));
      expect(dbFiltro(0).values.every((v) => v == 0), isTrue);
      final bajo = dbFiltro(-1);
      expect(bajo['f9'], -24, reason: 'paso bajo a fondo: fuera los agudos');
      expect(bajo['f1'], 0, reason: 'y quedan los graves');
      final alto = dbFiltro(1);
      expect(alto['f1'], -24);
      expect(alto['f9'], 0);
      expect(corteFiltroHz(-1), closeTo(150, 1e-6));
      expect(corteFiltroHz(1), closeTo(3000, 1e-6));
    });

    test('la cadena de mpv y las órdenes solo de lo que cambia', () {
      final c = cadenaPlato('a', const EqPlato());
      expect(c, startsWith('@platoa:lavfi=[equalizer@ag1=f=45:t=o:w=1.8:g=0.00,'));
      expect('equalizer@'.allMatches(c).length, bandasEqPlato.length + bandasFiltroPlato.length);
      final o = ordenesEqPlato('b', const EqPlato(), const EqPlato(graves: -1));
      expect(o, [('g', '-26.00', 'equalizer@bg1'), ('g', '-26.00', 'equalizer@bg2')]);
      expect(ordenesEqPlato('a', const EqPlato(medios: 0.5), const EqPlato(medios: 0.5)), isEmpty);
      final j = const EqPlato(graves: -0.4, filtro: 0.3).aJson();
      expect(EqPlato.deJson(j).graves, -0.4);
      expect(EqPlato.deJson(j).filtro, 0.3);
    });
  });

  group('efectos', () {
    test('corte: abierto la primera mitad de cada ¼ de pulso', () {
      expect(corteAbierto(0.0), isTrue);
      expect(corteAbierto(0.1), isTrue);
      expect(corteAbierto(0.13), isFalse);
      expect(corteAbierto(0.25), isTrue);
      expect(cambiosCorte(0, 0.5), [(0.0, true), (0.125, false), (0.25, true), (0.375, false), (0.5, true)]);
    });

    test('freno: baja sin subir nunca hasta la mínima de mpv', () {
      final p = pasosFreno(1.02, 0.5);
      expect(p.length, closeTo(17, 1));
      for (var i = 1; i < p.length; i++) {
        expect(p[i], lessThanOrEqualTo(p[i - 1]));
      }
      expect(p.last, 0.01);
      expect(p.first, lessThan(1.02));
    });

    test('barrido: del filtro de partida hasta el paso bajo en 4 pulsos', () {
      expect(filtroBarrido(0, 0), 0);
      expect(filtroBarrido(0, 4), closeTo(-0.85, 1e-12));
      expect(filtroBarrido(0, 8), closeTo(-0.85, 1e-12));
      expect(filtroBarrido(0, 2), lessThan(-0.5), reason: 'baja rápido al principio');
    });

    test('texto del pitch', () {
      expect(textoPitch(1), '±0,0 %');
      expect(textoPitch(1.024), '+2,4 %');
      expect(textoPitch(0.9375), '−6,3 %');
    });
  });

  group('la mesa en vivo (motores de mentira)', () {
    late Reloj reloj;
    late List<MotorFalso> motores;
    late MesaPlatos mesa;
    final guardados = <String, (double, List<double?>)>{};
    final colores = <String, List<int?>>{};

    setUp(() {
      reloj = Reloj();
      motores = [];
      guardados.clear();
      mesa = MesaPlatos(
        crearMotor: () {
          final m = MotorFalso();
          motores.add(m);
          return m;
        },
        reloj: reloj.call,
        vigilar: false,
        guardarCues: (c, q, l, k) {
          guardados[c] = (q, l);
          colores[c] = k;
        },
      );
    });
    tearDown(() => mesa.dispose());

    test('cargar: abre en pausa con su ecualizador, tono fijo y el volumen del crossfader', () async {
      expect(await mesa.cargar('a', pista(1), '/m/uno.m4a', ritmo: analisis(120)), isTrue);
      final m = motores.single;
      expect(m.abierto, '/m/uno.m4a');
      expect(m.props['af'], cadenaPlato('a', const EqPlato()));
      expect(m.props['audio-pitch-correction'], 'yes');
      expect(m.props['ab-loop-a'], 'no');
      final (ga, _) = gananciasCruce(0, CurvaCruce.suave);
      expect(m.volumenes.last, closeTo(volumenMpv(margenCanal * ga), 1e-9));
      expect(m.velocidades.last, 1);
      // el CUE queda en el primer tiempo fuerte desde que empieza la música
      expect(mesa.a.cue, closeTo(0.1, 1e-9));
      expect(mesa.a.bpmOido, 120);
      expect(mesa.a.ritmo!.camelotFiable, '8A');
    });

    test('si mpv no acepta el ecualizador, suena sin él y lo dice', () async {
      mesa = MesaPlatos(crearMotor: () => MotorFalso()..rechazarAf = true, reloj: reloj.call, vigilar: false);
      await mesa.cargar('a', pista(1), '/m/uno.m4a');
      expect(mesa.a.sinEq, isTrue);
      expect(mesa.a.cargado, isTrue);
    });

    test('crossfader y fader de canal → volumen de mpv', () async {
      await mesa.cargar('a', pista(1), '/a');
      await mesa.cargar('b', pista(2), '/b');
      await mesa.ponerCruce(-1);
      expect(motores[0].volumenes.last, closeTo(volumenMpv(margenCanal), 1e-9));
      expect(motores[1].volumenes.last, closeTo(0, 1e-9));
      await mesa.ponerVolumen('a', 0.5);
      expect(gananciaDeVolumenMpv(motores[0].volumenes.last), closeTo(margenCanal * 0.25, 1e-9));
      await mesa.ponerCurva(CurvaCruce.mezcla);
      await mesa.ponerCruce(0);
      expect(gananciaDeVolumenMpv(motores[1].volumenes.last), closeTo(margenCanal, 1e-9));
    });

    test('SYNC iguala el tempo y entra en fase al darle play', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120, t0: 0.1));
      await mesa.cargar('b', pista(2), '/b', ritmo: analisis(128, t0: 0.2, uno: 0.2));
      await mesa.alternarPlay('a');
      await mesa.alternarSync('b');
      expect(mesa.b.sync, isTrue);
      expect(motores[1].velocidades.last, closeTo(0.9375, 1e-12));
      expect(mesa.b.bpmOido, closeTo(120, 1e-9));
      reloj.t = 8.0; // A va por 8,1 s
      await mesa.irA('b', 4.0);
      await mesa.alternarPlay('b');
      final pos = motores[1].saltos.last;
      final fb = mesa.b.rejilla.pulsoEn(pos);
      final fa = mesa.a.rejilla.pulsoEn(mesa.posicion(mesa.a));
      expect(envolverFase(fb - fa), closeTo(0, 1e-9), reason: 'B entra en el mismo punto del pulso que A');
      expect(motores[1].llamadas.last, 'play');
      // mover el tempo del maestro arrastra al que sigue
      await mesa.ponerPitch('a', 0.02);
      expect(mesa.b.bpmOido, closeTo(120 * 1.02, 1e-9));
      // mover el tempo del que sigue suelta el SYNC
      await mesa.ponerPitch('b', 0);
      expect(mesa.b.sync, isFalse);
    });

    test('SYNC sin ritmo o con tempos lejanos lo explica y no se enciende', () async {
      final avisos = <String>[];
      final sub = mesa.avisos.stream.listen(avisos.add);
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120));
      await mesa.cargar('b', pista(2), '/b');
      await mesa.alternarSync('b');
      expect(mesa.b.sync, isFalse);
      mesa.ponerRitmo('b', analisis(150));
      await mesa.alternarSync('b');
      expect(mesa.b.sync, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(avisos[0], contains('Falta el ritmo'));
      expect(avisos[1], contains('demasiado lejos'));
      await sub.cancel();
    });

    test('deriva: con poco error acelera o frena apenas; con mucho salta', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120, t0: 0.1));
      await mesa.cargar('b', pista(2), '/b', ritmo: analisis(120, t0: 0.1));
      await mesa.alternarPlay('a');
      await mesa.alternarSync('b');
      await mesa.alternarPlay('b');
      // B va 30 ms adelantado
      motores[0].posExacta = 10.1;
      motores[1].posExacta = 20.13;
      for (var i = 0; i < 3; i++) {
        await mesa.vigilarFase();
      }
      expect(mesa.b.ajusteDeriva, lessThan(1));
      expect(motores[1].velocidades.last, closeTo(mesa.b.ajusteDeriva, 1e-12));
      // un desfase grande: salto
      mesa.b.ajusteDeriva = 1;
      reloj.t = 100;
      motores[1].posExacta = 20.2;
      for (var i = 0; i < 3; i++) {
        await mesa.vigilarFase();
      }
      expect(motores[1].saltos.last, closeTo(20.1, 1e-9));
    });

    test('CUE: fija al pulso en pausa, mantener lo hace sonar y al soltar vuelve; sonando vuelve y para', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120));
      await mesa.irA('a', 5.23);
      expect(await mesa.pulsarCue('a'), AccionCue.fijarAqui);
      expect(mesa.a.cue, closeTo(5.1, 1e-9));
      expect(guardados['yt:id1']!.$1, closeTo(5.1, 1e-9));
      expect(await mesa.pulsarCue('a'), AccionCue.previa);
      expect(mesa.a.sonando, isTrue);
      reloj.t = 1;
      await mesa.soltarCue('a');
      expect(mesa.a.sonando, isFalse);
      expect(motores[0].saltos.last, closeTo(5.1, 1e-9));
      await mesa.alternarPlay('a');
      reloj.t = 5;
      expect(await mesa.pulsarCue('a'), AccionCue.volverYPausar);
      expect(mesa.a.sonando, isFalse);
      expect(mesa.posicion(mesa.a), closeTo(5.1, 1e-9));
    });

    test('puntos rápidos: guardar al pulso, saltar conservando la fase, borrar', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120));
      await mesa.irA('a', 30.32);
      await mesa.tocarCue('a', 0);
      expect(mesa.a.cues[0], closeTo(30.1, 1e-9));
      await mesa.irA('a', 10.0);
      await mesa.alternarPlay('a');
      reloj.t = 0.2; // pos 10,2: fase 0,2 de pulso
      await mesa.tocarCue('a', 0);
      expect(motores[0].saltos.last, closeTo(30.2, 1e-9), reason: 'mismo punto del pulso: la mezcla no se descuadra');
      mesa.borrarCue('a', 0);
      expect(mesa.a.cues[0], isNull);
    });

    test('8 pads: guardar en el 8, borrar y reponer, color propio y vuelta al de siempre', () async {
      expect(cuantosCues, 8);
      expect(coloresPuntos.length, 8);
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120), cues: [null, null, null, null, null, null, null, 12.1]);
      expect(mesa.a.cues[7], 12.1);
      await mesa.irA('a', 40.3);
      await mesa.tocarCue('a', 6);
      expect(mesa.a.cues[6], closeTo(40.1, 1e-9));
      expect(guardados['yt:id1']!.$2.length, 8);
      mesa.borrarCue('a', 6);
      expect(mesa.a.cues[6], isNull);
      expect(mesa.a.borrados[6], closeTo(40.1, 1e-9));
      mesa.reponerCue('a', 6);
      expect(mesa.a.cues[6], closeTo(40.1, 1e-9), reason: 'vacío y con uno borrado: vuelve el borrado');
      await mesa.irA('a', 50.2);
      mesa.reponerCue('a', 6);
      expect(mesa.a.cues[6], closeTo(50.1, 1e-9), reason: 'lleno: se mueve a donde va la canción (al pulso)');
      mesa.pintarCue('a', 2, coloresPuntos[5]);
      expect(mesa.a.colorCue(2), coloresPuntos[5]);
      expect(colores['yt:id1']![2], coloresPuntos[5]);
      mesa.pintarCue('a', 2, coloresPuntos[2]);
      expect(mesa.a.coloresCues[2], isNull, reason: 'su color de siempre no se guarda');
    });

    test('Q: sin cuantizar salta justo al punto; con SYNC siempre al pulso', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120), cues: [30.1]);
      await mesa.cargar('b', pista(2), '/b', ritmo: analisis(120));
      await mesa.irA('a', 10.0);
      await mesa.alternarPlay('a');
      mesa.alternarCuantizar('a');
      expect(mesa.a.cuantizar, isFalse);
      reloj.t = 0.2;
      await mesa.tocarCue('a', 0);
      expect(motores[0].saltos.last, closeTo(30.1, 1e-9));
      await mesa.alternarPlay('b');
      await mesa.alternarSync('a');
      expect(mesa.a.sync, isTrue);
      reloj.t = 0.45;
      final fase = mesa.a.rejilla.pulsoEn(mesa.posicion(mesa.a));
      await mesa.tocarCue('a', 0);
      expect(envolverFase(mesa.a.rejilla.pulsoEn(motores[0].saltos.last) - fase), closeTo(0, 1e-9));
    });

    test('modo práctica: SYNC no se enciende (y lo dice); al empezar suelta el que estaba', () async {
      final avisos = <String>[];
      final sub = mesa.avisos.stream.listen(avisos.add);
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120));
      await mesa.cargar('b', pista(2), '/b', ritmo: analisis(124));
      await mesa.alternarSync('b');
      expect(mesa.b.sync, isTrue);
      mesa.ponerPractica(true);
      expect(mesa.b.sync, isFalse);
      await mesa.alternarSync('b');
      expect(mesa.b.sync, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(avisos.last, contains('a oído'));
      mesa.ponerPractica(false);
      await mesa.alternarSync('b');
      expect(mesa.b.sync, isTrue);
      await sub.cancel();
    });

    test('el pulso para el sampler y la medida de la mezcla para la práctica', () async {
      expect(mesa.hastaElPulso(), isNull, reason: 'sin nada sonando');
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120, t0: 0.1));
      await mesa.cargar('b', pista(2), '/b', ritmo: analisis(120, t0: 0.1));
      await mesa.irA('a', 10.0);
      await mesa.alternarPlay('a');
      reloj.t = 0.2; // pos 10,2: el siguiente pulso cae en 10,6
      expect(mesa.platoQueMarca, same(mesa.a));
      expect(mesa.hastaElPulso(), closeTo(0.4, 1e-9));
      expect(mesa.hastaElPulso(fraccion: 0.5), closeTo(0.15, 1e-9));
      expect(await mesa.medirMezcla(), isNull, reason: 'solo suena uno');
      await mesa.alternarPlay('b');
      motores[0].posExacta = 10.1;
      motores[1].posExacta = 20.12; // B 20 ms adelantado
      final m = (await mesa.medirMezcla())!;
      expect(m.$1, closeTo(20, 1e-6));
      expect(m.$2, closeTo(0, 1e-9));
      await mesa.ponerPitch('b', 0.01);
      final m2 = (await mesa.medirMezcla())!;
      expect(m2.$2, closeTo(0.01, 1e-9));
    });

    test('los golpes del sampler se anotan en la grabación (sin plato)', () async {
      await mesa.cargar('a', pista(1), '/a');
      await mesa.alternarPlay('a');
      mesa.empezarGrabacion();
      reloj.t = 2;
      mesa.anotarMuestra('bocina', 0.5, voz: 1);
      reloj.t = 5;
      final set = mesa.pararGrabacion()!;
      final e = set.eventos.firstWhere((e) => e.tipo == 'muestra');
      expect(e.t, 2);
      expect(e.plato, '');
      expect(e.datos, {'sonido': 'bocina', 'g': 0.5, 'voz': 1});
      expect(muestrasDe(set), [(2.0, 'bocina', 0.5)]);
      expect(tramosDe(set, 'a').single.hasta, 5, reason: 'los golpes no cambian lo que suena en los platos');
    });

    test('bucles: poner, doble y quitar (propiedades ab-loop de mpv)', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120));
      await mesa.irA('a', 5.23);
      await mesa.alternarBucle('a');
      expect(motores[0].props['ab-loop-a'], '5.1000');
      expect(motores[0].props['ab-loop-b'], '7.1000');
      await mesa.largoBucle('a', doble: true);
      expect(mesa.a.pulsosBucle, 8);
      expect(motores[0].props['ab-loop-b'], '9.1000');
      await mesa.alternarBucle('a');
      expect(motores[0].props['ab-loop-a'], 'no');
      expect(mesa.a.bucle, isNull);
    });

    test('ecualizador por af-command sin rehacer la cadena', () async {
      await mesa.cargar('a', pista(1), '/a');
      final afAntes = motores[0].props['af'];
      await mesa.ponerEq('a', 'graves', -1);
      expect(motores[0].ordenes, [
        ['af-command', 'platoa', 'g', '-26.00', 'equalizer@ag1'],
        ['af-command', 'platoa', 'g', '-26.00', 'equalizer@ag2'],
      ]);
      expect(motores[0].props['af'], afAntes);
    });

    test('corte: cierra el volumen en la segunda mitad de cada ¼ de pulso, con la latencia adelantada', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120, t0: 0));
      await mesa.ponerCruce(-1);
      await mesa.irA('a', 10.0);
      await mesa.alternarPlay('a');
      await mesa.ponerFx('a', FxPlato.corte, true);
      final abierto = volumenMpv(margenCanal);
      // pulso 0,5 s: cada paso de ¼ dura 0,125 s y la mitad cerrada empieza a 0,0625
      reloj.t = 0.0;
      mesa.tickFx();
      expect(motores[0].volumenes.last, closeTo(abierto, 1e-9));
      reloj.t = 0.0625 - mesa.latenciaSalida + 0.001;
      mesa.tickFx();
      expect(motores[0].volumenes.last, 0, reason: 'se cierra antes, lo que tarda en oírse');
      reloj.t = 0.125 - mesa.latenciaSalida + 0.001;
      mesa.tickFx();
      expect(motores[0].volumenes.last, closeTo(abierto, 1e-9));
      reloj.t = 0.19 - mesa.latenciaSalida;
      mesa.tickFx();
      await mesa.ponerFx('a', FxPlato.corte, false);
      expect(motores[0].volumenes.last, closeTo(abierto, 1e-9), reason: 'al soltar queda abierto');
    });

    test('freno: la velocidad cae como un vinilo y el plato queda en pausa con su tempo', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120));
      await mesa.alternarPlay('a');
      await mesa.ponerFx('a', FxPlato.freno, true);
      for (var i = 0; i < 60 && mesa.a.fx.contains(FxPlato.freno); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(mesa.a.sonando, isFalse);
      expect(motores[0].velocidades, contains(0.01));
      expect(motores[0].velocidades.last, 1);
      expect(motores[0].props['audio-pitch-correction'], 'yes', reason: 'vuelve el tono fijo');
    });

    test('repetir: bucle de ½ pulso mientras se mantiene y al soltar sigue donde iría', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120, t0: 0));
      await mesa.irA('a', 10.3);
      await mesa.alternarPlay('a');
      await mesa.ponerFx('a', FxPlato.repetir, true);
      // pulso de 0,5 s: va por 10,3 → repite el medio pulso que empezó en 10,25
      expect(motores[0].props['ab-loop-a'], '10.2500');
      expect(motores[0].props['ab-loop-b'], '10.5000');
      reloj.t = 1.0;
      await mesa.ponerFx('a', FxPlato.repetir, false);
      expect(motores[0].props['ab-loop-a'], 'no');
      expect(motores[0].saltos.last, closeTo(11.3, 1e-9));
    });

    test('grabar: el estado inicial en t=0, lo que se toca y un set que se puede renderizar', () async {
      await mesa.cargar('a', pista(1), '/a', ritmo: analisis(120));
      await mesa.cargar('b', pista(2), '/b', ritmo: analisis(124));
      await mesa.ponerCruce(-1);
      await mesa.alternarPlay('a');
      reloj.t = 2;
      mesa.empezarGrabacion();
      expect(mesa.grabando, isTrue);
      reloj.t = 4;
      await mesa.alternarSync('b');
      await mesa.alternarPlay('b');
      reloj.t = 6;
      await mesa.ponerCruce(0);
      await mesa.ponerEq('a', 'graves', -1);
      reloj.t = 10;
      await mesa.ponerCruce(1);
      reloj.t = 12;
      final s = mesa.pararGrabacion()!;
      expect(mesa.grabando, isFalse);
      expect(s.duracion, closeTo(10, 1e-9));
      final enCero = [for (final e in s.eventos.where((e) => e.t == 0)) '${e.plato}:${e.tipo}'];
      expect(enCero, containsAll(['a:carga', 'a:velocidad', 'a:eq', 'a:volumen', 'a:play', 'b:carga', 'b:volumen']));
      expect(s.eventos.any((e) => e.tipo == 'velocidad' && e.plato == 'b' && (e.num_('v')! - 120 / 124).abs() < 1e-9), isTrue);
      expect(s.eventos.any((e) => e.tipo == 'eq' && e.plato == 'a' && e.datos['graves'] == -1), isTrue);
      // A sonaba desde antes de grabar: en el set empieza en t = 0 donde iba (2 s)
      final ta = tramosDe(s, 'a');
      expect(ta.first.desde, 0);
      expect(ta.first.pos, closeTo(2.1, 1e-9), reason: 'cargó en el CUE (0,1) y sonó 2 s');
      expect(tramosDe(s, 'b').first.desde, closeTo(2, 1e-9));
      final caps = capitulosDe(s);
      expect(caps.map((c) => c.pista.titulo), ['Canción 1', 'Canción 2']);
      expect(caps[1].inicio, closeTo(4, 1e-9), reason: 'B se oye cuando el crossfader llega al medio');
      // y JSON de ida y vuelta
      expect(SetGrabado.deJson(s.aTexto())!.eventos.length, s.eventos.length);
    });
  });
}
