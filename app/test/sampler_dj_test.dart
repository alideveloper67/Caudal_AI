// El sampler de los Platos: los sonidos sintetizados (niveles, sin clics, siempre iguales), los sonidos
// propios (recorte y nivel), el WAV, el banco, las voces aparte con motores de mentira (golpes, turnos y
// «al compás») y una mezcla DE VERDAD con el ffmpeg de escritorio: los golpes caen en su sitio y encima de
// una canción a tope se oyen sin saturar.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:caudal/nucleo/platos.dart';
import 'package:caudal/nucleo/render_set.dart';
import 'package:caudal/nucleo/sampler_dj.dart';
import 'package:caudal/nucleo/set_grabado.dart';
import 'package:flutter_test/flutter_test.dart';

import 'platos_test.dart' show MotorFalso;

const ffmpeg = r'C:\Users\USER\Caudal\escritorio\bin\ffmpeg.exe';

double _db(double x) => 20 * log(max(1e-12, x)) / ln10;

double _rms(List<double> x, [int desde = 0, int? hasta]) {
  final h = min(hasta ?? x.length, x.length);
  var s = 0.0;
  for (var i = desde; i < h; i++) {
    s += x[i] * x[i];
  }
  return sqrt(s / max(1, h - desde));
}

void main() {
  group('sonidos de fábrica (sintetizados, sin archivos)', () {
    for (final s in sonidosFabrica) {
      test('${s.nombre}: corto, pico a −6 dBFS, sin clics, con cuerpo y siempre igual', () {
        final x = s.crear();
        final dur = x.length / hzSampler;
        expect(dur, inInclusiveRange(0.3, 2.0));
        var pico = 0.0, media = 0.0;
        for (final v in x) {
          expect(v.isFinite, isTrue);
          pico = max(pico, v.abs());
          media += v;
        }
        expect(pico, closeTo(picoSampler, 1e-4));
        expect((media / x.length).abs(), lessThan(0.01), reason: 'sin continua');
        expect(x.first.abs(), lessThan(1e-3), reason: 'empieza en silencio (sin clic)');
        expect(x.last.abs(), lessThan(1e-3), reason: 'acaba en silencio (sin clic)');
        // lo que se oye mientras suena: ni un susurro ni una pared
        final nivel = _db(_rms(x, 0, (min(dur, 0.6) * hzSampler).round()));
        expect(nivel, inInclusiveRange(-26.0, -9.0), reason: 'nivel ${nivel.toStringAsFixed(1)} dBFS');
        expect(s.crear(), x, reason: 'el ruido lleva semilla fija');
      });
    }

    test('son 8 y distintos entre sí', () {
      expect(sonidosFabrica.length, padsSampler);
      expect({for (final s in sonidosFabrica) s.id}.length, 8);
      final largos = {for (final s in sonidosFabrica) s.crear().length};
      expect(largos.length, greaterThanOrEqualTo(6));
      expect(sonidoFabrica('bocina')!.nombre, 'Bocina');
      expect(sonidoFabrica('nada'), isNull);
    });
  });

  group('sonidos propios', () {
    test('se recorta el silencio, se pasa a 44,1 kHz y se nivela', () {
      const hz = 16000;
      final x = Float32List(hz * 3);
      for (var i = hz; i < hz + hz ~/ 2; i++) {
        x[i] = 0.2 * sin(2 * pi * 440 * i / hz);
      }
      final y = limpiarPropio(x, hz)!;
      final dur = y.length / hzSampler;
      expect(dur, closeTo(0.5 + 0.07, 0.02), reason: 'el tono más 10 ms antes y 60 ms después');
      expect(y.fold<double>(0, (p, v) => max(p, v.abs())), closeTo(picoSampler, 1e-3));
    });

    test('como mucho 4 s; silencio = nada', () {
      const hz = 8000;
      final largo = Float32List.fromList([for (var i = 0; i < hz * 9; i++) 0.3 * sin(i * 0.3)]);
      expect(limpiarPropio(largo, hz)!.length / hzSampler, closeTo(maxPropio, 0.01));
      expect(limpiarPropio(Float32List(hz), hz), isNull);
      expect(limpiarPropio(Float32List(0), hz), isNull);
    });

    test('WAV de ida y vuelta (y el del micrófono, mono o estéreo)', () {
      final x = Float32List.fromList([for (var i = 0; i < 1000; i++) sin(i / 10) * 0.5]);
      final w = leerWav(wavMono16(x, hz: 16000))!;
      expect(w.$2, 16000);
      expect(w.$1.length, 1000);
      for (var i = 0; i < 1000; i++) {
        expect(w.$1[i], closeTo(x[i], 1e-4));
      }
      expect(leerWav(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });

  test('el banco: los sonidos en fila con silencio entre medias', () {
    final a = Float32List.fromList(List.filled(441, 0.5));
    final b = Float32List.fromList(List.filled(882, -0.5));
    final banco = BancoSampler.de([a, b]);
    expect(banco.cortes[0].$1, closeTo(huecoBanco, 1e-9));
    expect(banco.cortes[0].$2 - banco.cortes[0].$1, closeTo(0.01, 1e-9));
    expect(banco.cortes[1].$1, closeTo(huecoBanco * 2 + 0.01, 1e-9));
    expect(banco.audio[(banco.cortes[1].$1 * hzSampler).round()], -0.5);
    expect(banco.audio[(banco.cortes[0].$2 * hzSampler).round() + 10], 0);
    expect(leerWav(banco.wav)!.$1.length, banco.audio.length);
  });

  group('el sampler en vivo (motores aparte, de mentira)', () {
    late List<MotorFalso> voces;
    late List<(String, double, int)> sonados;
    late SamplerPlatos s;
    late BancoSampler banco;
    double? espera;

    setUp(() async {
      voces = [];
      sonados = [];
      espera = null;
      s = SamplerPlatos(
        crearMotor: () {
          final m = MotorFalso();
          voces.add(m);
          return m;
        },
        alSonar: (id, g, v) => sonados.add((id, g, v)),
        esperaPulso: () => espera,
      );
      final pads = [
        for (final f in sonidosFabrica)
          SonidoPad(id: f.id, nombre: f.nombre, audio: Float32List.fromList(List.filled(4410, 0.1))),
      ];
      banco = BancoSampler.de([for (final p in pads) p.audio]);
      await s.preparar(pads, '/tmp/banco.wav', banco);
    });
    tearDown(() => s.cerrar());

    test('abre el banco en sus 3 voces, con el volumen del sampler', () {
      expect(voces.length, vocesSampler);
      for (final v in voces) {
        expect(v.abierto, '/tmp/banco.wav');
        expect(v.volumenes.last, closeTo(volumenMpv(gananciaSampler(0.85)), 1e-9));
      }
      expect(gananciaSampler(1), margenCanal, reason: 'a tope, lo mismo que un canal');
    });

    test('cada golpe salta a su sonido y suena; los seguidos se turnan las voces; se para solo', () async {
      expect(s.tocar(0), 0);
      await Future<void>.delayed(Duration.zero);
      expect(voces[0].saltos.last, closeTo(banco.cortes[0].$1, 1e-9));
      expect(voces[0].sonando, isTrue);
      s.tocar(5);
      await Future<void>.delayed(Duration.zero);
      expect(voces[1].saltos.last, closeTo(banco.cortes[5].$1, 1e-9));
      expect(sonados.map((x) => x.$1), ['bocina', 'sirena']);
      expect(sonados.map((x) => x.$3), [0, 1]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(voces[0].sonando, isFalse, reason: 'se para en el silencio de después');
    });

    test('al compás espera al siguiente pulso; sin nada con ritmo sale al momento', () async {
      s.alCompas = true;
      espera = 0.12;
      expect(s.tocar(2), 0.12);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(sonados, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(sonados.single.$1, 'rebobinar');
      espera = null;
      expect(s.tocar(3), 0);
    });

    test('volumen y callar', () async {
      await s.ponerVolumen(0.5);
      expect(voces[2].volumenes.last, closeTo(volumenMpv(gananciaSampler(0.5)), 1e-9));
      s.tocar(1);
      await Future<void>.delayed(Duration.zero);
      await s.callar();
      expect(voces.every((v) => !v.sonando), isTrue);
      expect(s.tocar(99), isNull);
    });
  });

  group('mezcla de verdad con ffmpeg', () {
    final sinFfmpeg = !File(ffmpeg).existsSync();
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('caudal_sampler_'));
    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    Future<Float64List> decodificar(String archivo) async {
      final r = await Process.run(ffmpeg, ['-v', 'error', '-i', archivo, '-ac', '1', '-ar', '44100', '-f', 's16le', '-'], stdoutEncoding: null);
      final b = r.stdout as List<int>;
      final d = ByteData.sublistView(Uint8List.fromList(b));
      return Float64List.fromList([for (var i = 0; i < b.length ~/ 2; i++) d.getInt16(i * 2, Endian.little) / 32768.0]);
    }

    test('los golpes caen en su sitio y encima de una canción a tope se oyen sin saturar',
        skip: sinFfmpeg ? 'sin ffmpeg de escritorio' : false, () async {
      final base = dir.path.replaceAll(r'\', '/');
      // la «canción»: ruido grave fuerte y continuo (-12 dBFS de media, picos altos), como un tema masterizado
      final cancion = '$base/cancion.flac';
      final p = await Process.run(ffmpeg, ['-y', '-v', 'error', '-f', 'lavfi', '-i', 'anoisesrc=d=12:c=pink:a=0.5:seed=4',
          '-af', 'lowpass=f=3000,volume=1.6', '-ac', '2', cancion]);
      expect(p.exitCode, 0, reason: '${p.stderr}');
      final muestras = <String, String>{};
      for (final id in ['bocina', 'laser', 'bombazo']) {
        final r = '$base/$id.wav';
        File(r).writeAsBytesSync(wavMono16(sonidoFabrica(id)!.crear()));
        muestras[id] = r;
      }
      final g0 = gananciaSampler(0.85);
      SetGrabado set({required bool conSampler}) {
        final eventos = <EventoSet>[
          const EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
          const EventoSet(0, 'volumen', plato: 'a', datos: {'g': margenCanal}),
          const EventoSet(0, 'play', plato: 'a', datos: {'pos': 0.0}),
          if (conSampler) ...[
            EventoSet(2.0, 'muestra', datos: {'sonido': 'laser', 'g': g0, 'voz': 0}),
            EventoSet(4.5, 'muestra', datos: {'sonido': 'bocina', 'g': g0, 'voz': 1}),
            EventoSet(4.75, 'muestra', datos: {'sonido': 'laser', 'g': g0, 'voz': 2}),
            EventoSet(7.25, 'muestra', datos: {'sonido': 'bombazo', 'g': g0, 'voz': 0}),
            EventoSet(9.0, 'muestra', datos: {'sonido': 'propio:no_esta.wav', 'g': g0, 'voz': 0}),
          ],
          const EventoSet(10, 'fin'),
        ];
        return SetGrabado(
          creado: DateTime(2026, 12, 5),
          duracion: 10,
          pistas: [PistaSet(id: 0, pista: const {'clave': 'yt:x', 'titulo': 'Ruido', 'artista': 'Prueba'}, duracion: 12)],
          eventos: eventos,
        );
      }

      Future<Float64List> render(SetGrabado s, String nombre) async {
        final carpeta = '$base/$nombre';
        Directory(carpeta).createSync();
        final plan = planRender(s, origenes: {0: cancion}, carpeta: carpeta, salida: '$carpeta/set.m4a', muestras: muestras);
        await RenderSet(ejecutor: (args, {avance, cancelar}) async => (await Process.run(ffmpeg, args)).exitCode == 0)
            .ejecutar(plan, avance: (_, _) {});
        return decodificar('$carpeta/set.m4a');
      }

      final s = set(conSampler: true);
      final plan = planRender(s, origenes: {0: cancion}, carpeta: base, salida: '$base/x.m4a', muestras: muestras);
      final grafo = plan.pasos.last.argumentos[plan.pasos.last.argumentos.indexOf('-filter_complex') + 1];
      expect(grafo, contains('asplit=2'), reason: 'el láser suena dos veces desde una sola entrada');
      expect(grafo, contains('adelay=delays=88200S'));
      expect(RegExp('volume=').allMatches(grafo).length, greaterThanOrEqualTo(4));

      final con = await render(s, 'con_sampler');
      final sin = await render(set(conSampler: false), 'sin_sampler');
      final pico = con.fold<double>(0, (p, v) => max(p, v.abs()));
      expect(_db(pico), lessThan(-0.05), reason: 'ni con la canción a tope y el sampler encima satura');
      // lo que puso el sampler = con − sin: arranca en cada golpe (±10 ms)
      final dif = Float64List.fromList([for (var i = 0; i < min(con.length, sin.length); i++) con[i] - sin[i]]);
      for (final t in [2.0, 4.5, 7.25]) {
        final i = (t * 44100).round();
        expect(_rms(dif, i - 2205, i - 441), lessThan(0.02), reason: 'antes del golpe de $t s no hay nada');
        expect(_rms(dif, i + 441, i + 4410), greaterThan(0.05), reason: 'el golpe de $t s suena');
      }
      // y se oye claro sin tapar la canción: el golpe queda entre −12 y +6 dB respecto de la canción
      final musica = _rms(sin, 0, 10 * 44100);
      for (final t in [2.0, 4.5, 7.25]) {
        final i = (t * 44100).round();
        final rel = _db(_rms(dif, i, i + 13230) / musica);
        expect(rel, inInclusiveRange(-12.0, 6.0), reason: 'golpe de $t s a ${rel.toStringAsFixed(1)} dB de la canción');
      }
      // el sonido que falta (propio borrado) no rompe el render ni suena
      expect(_rms(dif, (9.05 * 44100).round(), (9.5 * 44100).round()), lessThan(0.02));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
