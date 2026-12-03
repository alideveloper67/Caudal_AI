// La línea de tiempo de un set de los Platos (`set_grabado` v1): formato, simulación de tramos (velocidad,
// bucles, fin de la canción), capítulos, las órdenes de ffmpeg y un render DE VERDAD con el ffmpeg de
// escritorio (duración, capítulos, golpes alineados, corte de graves y sin saturar).
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:caudal/nucleo/platos.dart';
import 'package:caudal/nucleo/render_set.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:caudal/nucleo/set_grabado.dart';
import 'package:flutter_test/flutter_test.dart';

const ffmpeg = r'C:\Users\USER\Caudal\escritorio\bin\ffmpeg.exe';
const ffprobe = r'C:\Users\USER\Caudal\escritorio\bin\ffprobe.exe';

Map<String, dynamic> pista(int i, {double dur = 30}) =>
    {'tipo': 'pista', 'clave': 'yt:id$i', 'video_id': 'id$i', 'titulo': 'Canción $i', 'artista': 'Artista $i', 'duracion': dur};

/// Un grabador con reloj a mano.
class _Reloj {
  double t = 0;
  double call() => t;
}

/// Ejecuta las órdenes con el ffmpeg de escritorio.
Future<bool> _ffmpegEscritorio(List<String> args, {void Function(double)? avance, Future<void>? cancelar}) async {
  final r = await Process.run(ffmpeg, args);
  if (r.exitCode != 0) {
    // ignore: avoid_print
    print('ffmpeg falló: ${args.join(' ')}\n${r.stderr}');
  }
  return r.exitCode == 0;
}

Future<Float64List> _decodificar(String archivo, {int hz = 44100}) async {
  final r = await Process.run(ffmpeg, ['-v', 'error', '-i', archivo, '-ac', '1', '-ar', '$hz', '-f', 's16le', '-'],
      stdoutEncoding: null);
  final b = r.stdout as List<int>;
  final d = ByteData.sublistView(Uint8List.fromList(b));
  return Float64List.fromList([for (var i = 0; i < b.length ~/ 2; i++) d.getInt16(i * 2, Endian.little) / 32768.0]);
}

/// Los inicios de golpe (segundos) de una señal de clics.
List<double> _golpes(Float64List x, int hz, {double umbral = 0.08, double desde = 0, double hasta = 1e9}) {
  final salida = <double>[];
  var ultimo = -1.0;
  for (var i = (desde * hz).round(); i < min(x.length, (hasta * hz).round()); i++) {
    if (x[i].abs() > umbral) {
      final t = i / hz;
      if (t - ultimo > 0.15) salida.add(t);
      ultimo = t;
    }
  }
  return salida;
}

/// Nivel (amplitud) de la frecuencia [f] en un trozo (Goertzel).
double _nivel(Float64List x, int hz, double f, double desde, double hasta) {
  final a = (desde * hz).round(), b = min(x.length, (hasta * hz).round());
  final w = 2 * pi * f / hz;
  final c = 2 * cos(w);
  var s1 = 0.0, s2 = 0.0;
  for (var i = a; i < b; i++) {
    final s = x[i] + c * s1 - s2;
    s2 = s1;
    s1 = s;
  }
  final p = s1 * s1 + s2 * s2 - c * s1 * s2;
  return sqrt(max(0.0, p)) * 2 / (b - a);
}

double _db(double r) => 20 * log(r) / ln10;

void main() {
  group('formato set_grabado v1', () {
    test('ida y vuelta por JSON con pistas, eventos y orden por tiempo', () {
      final reloj = _Reloj();
      final g = GrabadorSet(reloj: reloj.call, creado: DateTime(2026, 12, 2, 16, 30));
      final id = g.pista(pista(1), duracion: 30, bpm: 120, camelot: '8A');
      expect(g.pista(pista(1)), id, reason: 'la misma clave reutiliza el número');
      g.anotar('carga', plato: 'a', datos: {'pista': id});
      reloj.t = 1.5;
      g.anotar('play', plato: 'a', datos: {'pos': 0.0});
      reloj.t = 3;
      g.anotar('eq', plato: 'a', datos: const EqPlato(graves: -1).aJson());
      reloj.t = 4;
      final s = g.terminar();
      expect(s.duracion, 4);
      final texto = s.aTexto();
      final otra = SetGrabado.deJson(texto)!;
      expect(otra.pistas.single.titulo, 'Canción 1');
      expect(otra.pistas.single.bpm, 120);
      expect(otra.pistas.single.camelot, '8A');
      expect(otra.pistas.single.pista['video_id'], 'id1');
      expect([for (final e in otra.eventos) e.tipo], ['carga', 'play', 'eq', 'fin']);
      expect(otra.eventos[1].num_('pos'), 0);
      expect(otra.eventos[2].datos['graves'], -1);
      expect(otra.eventos[0].plato, 'a');
      final j = otra.aJson();
      expect(j['formato'], 'set_grabado');
      expect(j['version'], 1);
      expect(j['platos'], ['a', 'b']);
      expect(SetGrabado.deJson({'formato': 'otro', 'version': 1}), isNull);
      expect(SetGrabado.deJson({'formato': 'set_grabado', 'version': 9}), isNull, reason: 'una versión futura no se lee a medias');
    });
  });

  group('tramos (lo que suena en cada plato)', () {
    SetGrabado armar(List<EventoSet> ev, double dur, {double durPista = 30}) => SetGrabado(
        creado: DateTime(2026), duracion: dur,
        pistas: [PistaSet(id: 0, pista: pista(0), duracion: durPista)], eventos: ev);

    test('play, cambio de velocidad y pausa', () {
      final s = armar([
        const EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
        const EventoSet(1, 'play', plato: 'a', datos: {'pos': 2.0}),
        const EventoSet(5, 'velocidad', plato: 'a', datos: {'v': 1.05, 'tono_fijo': true}),
        const EventoSet(9, 'pausa', plato: 'a', datos: {'pos': 99.0}),
        const EventoSet(12, 'fin'),
      ], 12);
      final t = tramosDe(s, 'a');
      expect(t.length, 2);
      expect(t[0].desde, 1);
      expect(t[0].hasta, 5);
      expect(t[0].pos, 2);
      expect(t[0].v, 1);
      expect(t[1].pos, closeTo(6, 1e-9));
      expect(t[1].v, 1.05);
      expect(t[1].hasta, 9);
      expect(t[1].posFin, closeTo(6 + 4 * 1.05, 1e-9));
      expect(tramosDe(s, 'b'), isEmpty);
    });

    test('el bucle da la vuelta de B a A como mpv, y al quitarlo sigue', () {
      final s = armar([
        const EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
        const EventoSet(0, 'play', plato: 'a', datos: {'pos': 0.0}),
        const EventoSet(1, 'bucle', plato: 'a', datos: {'a': 2.0, 'b': 4.0}),
        const EventoSet(7.5, 'bucle', plato: 'a', datos: {'a': null, 'b': null}),
        const EventoSet(10, 'fin'),
      ], 10);
      final t = tramosDe(s, 'a');
      // 0–4 llega a B, 4–6 vuelta, 6–7,5 vuelta y al quitar el bucle (pos 3,5) sigue sin cortar hasta 10
      expect([for (final x in t) x.desde], [0, 4, 6]);
      expect([for (final x in t) x.pos], [0, 2, 2]);
      expect(t.last.hasta, 10);
      expect(t.last.posFin, closeTo(6, 1e-9));
      expect(avanzarConBucle(3, 3, 2, 4), closeTo(2, 1e-9));
      expect(avanzarConBucle(1, 0.5, 2, 4), 1.5, reason: 'antes de A no hay vuelta');
    });

    test('al acabar la canción el plato se calla (no da la vuelta ni sigue)', () {
      final s = armar([
        const EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
        const EventoSet(0, 'play', plato: 'a', datos: {'pos': 25.0}),
        const EventoSet(20, 'fin'),
      ], 20);
      final t = tramosDe(s, 'a');
      expect(t.single.hasta, closeTo(5, 1e-9));
    });

    test('el freno: muchas velocidades seguidas sin tono fijo', () {
      final pasos = pasosFreno(1, 0.6);
      final ev = <EventoSet>[
        const EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
        const EventoSet(0, 'play', plato: 'a', datos: {'pos': 0.0}),
        for (final (i, v) in pasos.indexed) EventoSet(2 + i * 0.03, 'velocidad', plato: 'a', datos: {'v': v, 'tono_fijo': false}),
        EventoSet(2 + pasos.length * 0.03, 'pausa', plato: 'a'),
        const EventoSet(4, 'fin'),
      ];
      final t = tramosDe(armar(ev, 4), 'a');
      var iguales = 0;
      for (var i = 1; i < pasos.length; i++) {
        if (pasos[i] == pasos[i - 1]) iguales++;
      }
      expect(t.length, pasos.length + 1 - iguales, reason: 'velocidades iguales seguidas son un solo tramo');
      expect(t.skip(1).every((x) => !x.tonoFijo), isTrue);
      expect(t.last.v, pasos.last);
      expect(t.last.hasta, closeTo(2 + pasos.length * 0.03, 1e-9));
    });
  });

  group('capítulos y lista de temas', () {
    test('cada canción desde que se oye; el primero desde 0', () {
      final s = SetGrabado(
        creado: DateTime(2026), duracion: 60,
        pistas: [
          PistaSet(id: 0, pista: pista(1), duracion: 100),
          PistaSet(id: 1, pista: pista(2), duracion: 100),
        ],
        eventos: const [
          EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
          EventoSet(0, 'volumen', plato: 'a', datos: {'g': 0.75}),
          EventoSet(0, 'carga', plato: 'b', datos: {'pista': 1}),
          EventoSet(0, 'volumen', plato: 'b', datos: {'g': 0}),
          EventoSet(2, 'play', plato: 'a', datos: {'pos': 0.0}),
          // B suena calladita (preescucha con el crossfader del lado de A) y entra a los 30 s
          EventoSet(20, 'play', plato: 'b', datos: {'pos': 0.0}),
          EventoSet(25, 'volumen', plato: 'b', datos: {'g': 0.1}),
          EventoSet(30, 'volumen', plato: 'b', datos: {'g': 0.5}),
          EventoSet(40, 'volumen', plato: 'a', datos: {'g': 0}),
          EventoSet(60, 'fin'),
        ],
      );
      final c = capitulosDe(s);
      expect(c.length, 2);
      expect(c[0].inicio, 0);
      expect(c[0].fin, 30);
      expect(c[1].inicio, 30);
      expect(c[1].fin, 60);
      expect(listaDeTemas(s), '00:00 Artista 1 – Canción 1\n00:30 Artista 2 – Canción 2');
      final meta = metadatosFfmpeg(s, titulo: 'Mi set');
      expect(meta, startsWith(';FFMETADATA1'));
      expect(meta, contains('title=Mi set'));
      expect('[CHAPTER]'.allMatches(meta).length, 2);
      expect(meta, contains('START=30000'));
      expect(meta, contains('title=Artista 2 – Canción 2'));
    });
  });

  group('órdenes de ffmpeg', () {
    test('tempo: tono fijo con atempo, sin tono fijo como un vinilo', () {
      expect(filtroTempo(1, true), '');
      expect(filtroTempo(1.04, true), 'atempo=1.040000');
      expect(filtroTempo(1.04, false), 'asetrate=45864,aresample=44100');
      expect(filtroTempo(0.2, true), startsWith('asetrate='), reason: 'atempo no baja de 0,5');
    });

    test('el plan: un archivo por tramo con su silencio, volumen y eq con asendcmd, capítulos', () {
      final s = SetGrabado(
        creado: DateTime(2026), duracion: 10,
        pistas: [PistaSet(id: 0, pista: pista(1), duracion: 100), PistaSet(id: 1, pista: pista(2), duracion: 100)],
        eventos: [
          const EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
          const EventoSet(0, 'volumen', plato: 'a', datos: {'g': 0.75}),
          EventoSet(0, 'eq', plato: 'a', datos: const EqPlato().aJson()),
          const EventoSet(1, 'play', plato: 'a', datos: {'pos': 5.0}),
          const EventoSet(4, 'velocidad', plato: 'a', datos: {'v': 1.02, 'tono_fijo': true}),
          EventoSet(6, 'eq', plato: 'a', datos: const EqPlato(graves: -1).aJson()),
          const EventoSet(7, 'volumen', plato: 'a', datos: {'g': 0.3}),
          const EventoSet(0, 'carga', plato: 'b', datos: {'pista': 1}),
          const EventoSet(2, 'play', plato: 'b', datos: {'pos': 0.0}),
          const EventoSet(10, 'fin'),
        ]..sort((a, b) => a.t.compareTo(b.t)),
      );
      final plan = planRender(s,
          origenes: {0: '/datos/uno.m4a', 1: 'https://ejemplo/dos'}, carpeta: '/tmp/r', salida: '/tmp/r/set.m4a');
      // la que viene por internet se baja antes
      expect(plan.pasos.first.argumentos, containsAllInOrder(['-i', 'https://ejemplo/dos']));
      expect(plan.pasos.first.argumentos.last, '/tmp/r/pista_1.flac');
      final a0 = plan.pasos.firstWhere((p) => p.argumentos.last == '/tmp/r/a_0.flac').argumentos;
      expect(a0, containsAllInOrder(['-ss', '5.000000', '-t']));
      expect(a0.join(' '), contains('adelay=delays=44100S:all=1'), reason: '1 s de silencio antes');
      final a1 = plan.pasos.firstWhere((p) => p.argumentos.last == '/tmp/r/a_1.flac').argumentos.join(' ');
      expect(a1, contains('atempo=1.020000'));
      expect(a1, isNot(contains('adelay')), reason: 'sigue sin hueco');
      final b0 = plan.pasos.firstWhere((p) => p.argumentos.last == '/tmp/r/b_0.flac').argumentos;
      expect(b0, containsAllInOrder(['-i', '/tmp/r/pista_1.flac']));
      final ordenesA = plan.archivos['/tmp/r/ordenes_a.txt']!;
      expect(ordenesA, contains('6.0000 equalizer@ag1 g -26.00, equalizer@ag2 g -26.00;'));
      expect(ordenesA, contains('7.0000 volume@va volume 0.300000;'));
      expect(plan.archivos['/tmp/r/plato_a.txt'], contains("file '/tmp/r/a_0.flac'"));
      final ultimo = plan.pasos.last.argumentos;
      final grafo = ultimo[ultimo.indexOf('-filter_complex') + 1];
      expect(grafo, contains('volume@va=volume=0.750000'));
      expect(grafo, contains('equalizer@ag1=f=45:t=o:w=1.8:g=0.00'));
      expect(grafo, contains('amix=inputs=2:normalize=0'));
      expect(ultimo, containsAllInOrder(['-map_chapters', '2']));
      expect(ultimo.last, '/tmp/r/set.m4a');
      expect(plan.archivos['/tmp/r/metadatos.txt'], contains('[CHAPTER]'));
    });

    test('para la comunidad (15 MB) el bitrate se ajusta al largo del set', () {
      expect(kbpsParaTope(10 * 60, 15 * 1024 * 1024), 192);
      expect(kbpsParaTope(30 * 60, 15 * 1024 * 1024), 64);
      expect(kbpsParaTope(60 * 60, 15 * 1024 * 1024), isNull);
    });

    test('escapar rutas dentro del grafo de filtros', () {
      expect(escaparEnFiltro('/data/x/ordenes_a.txt'), '/data/x/ordenes_a.txt');
      expect(escaparEnFiltro('C:/x/o.txt'), r'C\\:/x/o.txt');
    });
  });

  final sinFfmpeg = !File(ffmpeg).existsSync() || !File(ffprobe).existsSync();
  group('render de verdad con ffmpeg', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('caudal_set_'));
    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    Future<String> senal(String nombre, String expr, double dur) async {
      final r = '${dir.path.replaceAll(r'\', '/')}/$nombre.flac';
      final p = await Process.run(ffmpeg, ['-y', '-v', 'error', '-f', 'lavfi', '-i', "aevalsrc='$expr':s=44100:d=$dur", '-ac', '2', r]);
      expect(p.exitCode, 0, reason: '${p.stderr}');
      return r;
    }

    test('dos platos en SYNC: duración, capítulos, golpes alineados, sin saturar', skip: sinFfmpeg ? 'sin ffmpeg de escritorio' : false,
        () async {
      // A: clics a 120 BPM (desde 0,1 s); B: clics a 128 BPM (desde 0,2 s), más agudos
      final a = await senal('a', '0.9*sin(2*PI*1000*t)*exp(-mod(t-0.1+10,0.5)*80)*gte(t,0.1)', 40);
      final b = await senal('b', '0.9*sin(2*PI*2500*t)*exp(-mod(t-0.2+14.0625,0.46875)*80)*gte(t,0.2)', 40);
      final ra = RejillaPlato([const TramoRejilla(0.1, 0.5, 80)]);
      final rb = RejillaPlato([const TramoRejilla(0.2, 0.46875, 80)]);

      final reloj = _Reloj();
      final g = GrabadorSet(reloj: reloj.call);
      final ia = g.pista({...pista(1), 'titulo': 'Clics 120'}, duracion: 40, bpm: 120);
      final ib = g.pista({...pista(2), 'titulo': 'Clics 128'}, duracion: 40, bpm: 128);
      final (ga, gb) = gananciasCruce(-1, CurvaCruce.suave);
      g
        ..anotar('carga', plato: 'a', datos: {'pista': ia})
        ..anotar('carga', plato: 'b', datos: {'pista': ib})
        ..anotar('volumen', plato: 'a', datos: {'g': ga * margenCanal})
        ..anotar('volumen', plato: 'b', datos: {'g': gb * margenCanal})
        ..anotar('play', plato: 'a', datos: {'pos': 0.0});
      // a los 8 s B entra en SYNC: velocidad 120/128 con tono fijo y en fase con A
      reloj.t = 8;
      final v = velocidadSync(120, 128)!;
      expect(v, closeTo(0.9375, 1e-9));
      final posA = 8.0;
      final m = multiploSync(120, 128 * v);
      final posB = posicionEnFase(rb, 4.0, ra.pulsoEn(posA), m);
      g
        ..anotar('velocidad', plato: 'b', datos: {'v': v, 'tono_fijo': true})
        ..anotar('play', plato: 'b', datos: {'pos': posB});
      // de 10 a 16 s, crossfader de A a B en 12 pasos
      for (var k = 1; k <= 12; k++) {
        reloj.t = 10 + k * 0.5;
        final (x, y) = gananciasCruce(-1 + k / 6, CurvaCruce.suave);
        g
          ..anotar('volumen', plato: 'a', datos: {'g': x * margenCanal})
          ..anotar('volumen', plato: 'b', datos: {'g': y * margenCanal});
      }
      reloj.t = 18;
      g.anotar('pausa', plato: 'a', datos: {'pos': 18.0});
      reloj.t = 24;
      final s = g.terminar();

      final salida = '${dir.path.replaceAll(r'\', '/')}/set.m4a';
      final plan = planRender(s, origenes: {ia: a, ib: b}, carpeta: dir.path.replaceAll(r'\', '/'), salida: salida, titulo: 'Prueba');
      final avances = <double>[];
      await RenderSet(ejecutor: _ffmpegEscritorio).ejecutar(plan, avance: (f, _) => avances.add(f));
      expect(avances.last, 1);
      for (var i = 1; i < avances.length; i++) {
        expect(avances[i], greaterThanOrEqualTo(avances[i - 1] - 1e-9), reason: 'la barra solo avanza');
      }

      final probe = await Process.run(ffprobe, ['-v', 'error', '-show_entries', 'format=duration:chapter=start_time,end_time:chapter_tags=title',
          '-of', 'default=nw=1', salida], stdoutEncoding: utf8);
      final txt = '${probe.stdout}';
      final dur = double.parse(RegExp(r'duration=([\d.]+)').firstMatch(txt)!.group(1)!);
      expect(dur, closeTo(24, 0.1));
      final titulos = RegExp(r'TAG:title=(.+)').allMatches(txt).map((m) => m.group(1)!.trim()).toList();
      expect(titulos, ['Artista 1 – Clics 120', 'Artista 2 – Clics 128']);
      final inicios = RegExp(r'start_time=([\d.]+)').allMatches(txt).map((m) => double.parse(m.group(1)!)).toList();
      expect(inicios[0], 0);
      expect(inicios[1], closeTo(11.0, 0.6), reason: 'B se oye (≥ 0,2) cuando el crossfader pasa de un cuarto');

      final x = await _decodificar(salida);
      final pico = x.fold<double>(0, (p, e) => max(p, e.abs()));
      expect(pico, lessThanOrEqualTo(1.0));
      expect(_db(pico), lessThan(-0.1), reason: 'el limitador deja margen (sin recorte)');

      // A sola (2–8 s): un golpe cada 0,5 s exactos
      final solaA = _golpes(x, 44100, desde: 2, hasta: 7.9);
      for (var i = 1; i < solaA.length; i++) {
        expect(solaA[i] - solaA[i - 1], closeTo(0.5, 0.004));
      }
      // las dos juntas (10–16 s) en fase: siguen saliendo golpes cada 0,5 s, no dobles
      final juntas = _golpes(x, 44100, desde: 10, hasta: 16);
      expect(juntas.length, inInclusiveRange(11, 13));
      // y caen donde caen los de A (en fase con la rejilla de A). Tope 12 ms: el estirador con tono fijo
      // (atempo, WSOLA) mueve cada golpe ±8 ms por su cuenta (medido); por debajo de ~15 ms no se oye doble
      for (final t in juntas) {
        final k = ((t - 0.1) / 0.5).round();
        expect((t - (0.1 + k * 0.5)).abs() * 1000, lessThan(12), reason: 'golpe desfasado en $t');
      }
      // B sola (19–24 s) a 120 BPM aunque la canción es de 128, sin derivar de la rejilla de A
      final solaB = _golpes(x, 44100, desde: 19, hasta: 23.9);
      expect(solaB.length, greaterThanOrEqualTo(9));
      for (final t in solaB) {
        final k = ((t - 0.1) / 0.5).round();
        expect((t - (0.1 + k * 0.5)).abs() * 1000, lessThan(12), reason: 'B se fue de tempo en $t');
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('el ecualizador del render quita los graves (≥ 20 dB) y deja los medios; MP3 con capítulos',
        skip: sinFfmpeg ? 'sin ffmpeg de escritorio' : false, () async {
      final tono = await senal('tono', '0.4*sin(2*PI*60*t)+0.4*sin(2*PI*1000*t)', 20);
      final reloj = _Reloj();
      final g = GrabadorSet(reloj: reloj.call);
      final id = g.pista(pista(1), duracion: 20);
      g
        ..anotar('carga', plato: 'a', datos: {'pista': id})
        ..anotar('volumen', plato: 'a', datos: {'g': 1.0})
        ..anotar('eq', plato: 'a', datos: const EqPlato().aJson())
        ..anotar('play', plato: 'a', datos: {'pos': 0.0});
      reloj.t = 5;
      g.anotar('eq', plato: 'a', datos: const EqPlato(graves: -1).aJson());
      reloj.t = 10;
      g.anotar('eq', plato: 'a', datos: const EqPlato(filtro: -1).aJson());
      reloj.t = 15;
      final s = g.terminar();
      final salida = '${dir.path.replaceAll(r'\', '/')}/set.mp3';
      final plan = planRender(s, origenes: {id: tono}, carpeta: dir.path.replaceAll(r'\', '/'), salida: salida,
          formato: FormatoSet.mp3);
      await RenderSet(ejecutor: _ffmpegEscritorio).ejecutar(plan);
      final x = await _decodificar(salida);
      final graves0 = _nivel(x, 44100, 60, 1, 4.5), medios0 = _nivel(x, 44100, 1000, 1, 4.5);
      final graves1 = _nivel(x, 44100, 60, 5.5, 9.5), medios1 = _nivel(x, 44100, 1000, 5.5, 9.5);
      final medios2 = _nivel(x, 44100, 1000, 10.5, 14.5), graves2 = _nivel(x, 44100, 60, 10.5, 14.5);
      expect(_db(graves1 / graves0), lessThan(-20), reason: 'corte de graves');
      expect(_db(medios1 / medios0).abs(), lessThan(3), reason: 'los medios casi no cambian');
      expect(_db(medios2 / medios0), lessThan(-20), reason: 'el filtro paso bajo a fondo quita el 1 kHz');
      expect(_db(graves2 / graves0).abs(), lessThan(4), reason: 'y deja los graves');
      final probe = await Process.run(ffprobe, ['-v', 'error', '-show_chapters', '-of', 'csv=p=0', salida]);
      expect('${probe.stdout}'.trim().split('\n').length, 1);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('cancelar para el render y no deja el archivo final', skip: sinFfmpeg ? 'sin ffmpeg de escritorio' : false, () async {
      final tono = await senal('t', '0.3*sin(2*PI*440*t)', 10);
      final reloj = _Reloj();
      final g = GrabadorSet(reloj: reloj.call);
      final id = g.pista(pista(1), duracion: 10);
      g
        ..anotar('carga', plato: 'a', datos: {'pista': id})
        ..anotar('volumen', plato: 'a', datos: {'g': 1.0})
        ..anotar('play', plato: 'a', datos: {'pos': 0.0});
      for (var k = 1; k < 20; k++) {
        reloj.t = k * 0.4;
        g.anotar('velocidad', plato: 'a', datos: {'v': 1 + k / 1000, 'tono_fijo': true});
      }
      reloj.t = 9;
      final s = g.terminar();
      final salida = '${dir.path.replaceAll(r'\', '/')}/set.m4a';
      final r = RenderSet(ejecutor: _ffmpegEscritorio);
      final plan = planRender(s, origenes: {id: tono}, carpeta: dir.path.replaceAll(r'\', '/'), salida: salida);
      var pasos = 0;
      await expectLater(
          r.ejecutar(plan, avance: (f, fase) {
            if (++pasos == 3) r.cancelar();
          }),
          throwsA(isA<RenderCancelado>()));
      expect(File(salida).existsSync(), isFalse);
    });
  }, skip: sinFfmpeg ? 'sin ffmpeg de escritorio' : false);
}
