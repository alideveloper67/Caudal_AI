import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'letra_video.dart' show VideoCancelado;

/// «Tu año en Caudal» en video para estados (edición de donadores): un MP4 vertical de
/// 1080x1920 con un capítulo detrás de otro, cada uno con un acercamiento lento.
///
/// Como en «Letra animada», para que vaya bien hasta en teléfonos viejos la pantalla saca UNA
/// imagen por capítulo (ya dibujada fuera de la pantalla) y ffmpeg las une con su duración, el
/// movimiento y un fundido al principio y al final. Lo que no toca ffmpeg es puro y se prueba.
class GuionVideoAnual {
  const GuionVideoAnual(this.porCapitulo, this.capitulos);

  /// Segundos de cada capítulo (todos iguales).
  final double porCapitulo;
  final int capitulos;

  static const ancho = 1080;
  static const alto = 1920;
  static const fps = 30;
  static const minimo = 15.0;
  static const maximo = 30.0;
  static const ideal = 2.6;

  /// Cuánto se acerca cada capítulo de principio a fin (4 %).
  static const acercamiento = 0.04;

  double get total => porCapitulo * capitulos;
  int get cuadrosPorCapitulo => max(1, (porCapitulo * fps).round());
  List<double> get duraciones => List<double>.filled(capitulos, porCapitulo);

  /// ~2,6 s por capítulo, estirando o apretando para que el total quede entre 15 y 30 s.
  factory GuionVideoAnual.paraCapitulos(int n) {
    final c = max(1, n);
    final total = (c * ideal).clamp(minimo, maximo);
    return GuionVideoAnual(total / c, c);
  }

  /// El archivo del demuxer `concat`. (Quirk de ffmpeg: la última se repite sin duración.)
  String listaConcat(List<String> rutas) {
    assert(rutas.length == capitulos);
    String q(String r) => "file '${r.replaceAll('\\', '/').replaceAll("'", "'\\''")}'";
    final b = StringBuffer('ffconcat version 1.0\n');
    for (final r in rutas) {
      b
        ..writeln(q(r))
        ..writeln('duration ${porCapitulo.toStringAsFixed(3)}');
    }
    b.writeln(q(rutas.last));
    return b.toString();
  }

  /// Los argumentos de ffmpeg, ya separados (sin depender de comillas de una línea de texto).
  List<String> argumentos({required String lista, required String salida}) {
    final f = cuadrosPorCapitulo;
    final paso = (acercamiento / f).toStringAsFixed(6);
    final salidaFundido = max(0.0, total - 0.5).toStringAsFixed(3);
    return [
      '-y',
      '-f', 'concat', '-safe', '0',
      '-i', lista,
      '-vf',
      'fps=$fps,'
          "zoompan=z='1+$paso*mod(on,$f)':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=1:s=${ancho}x$alto:fps=$fps,"
          'fade=t=in:st=0:d=0.4,fade=t=out:st=$salidaFundido:d=0.5,'
          'format=yuv420p',
      '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '23',
      '-profile:v', 'high', '-movflags', '+faststart',
      '-an',
      '-t', total.toStringAsFixed(3),
      salida,
    ];
  }
}

/// Une las imágenes en el video con ffmpeg_kit. [progreso] va de 0 a 1; si [cancelado]
/// devuelve true se corta ffmpeg. Devuelve la ruta del .mp4.
Future<String> crearVideoAnual({
  required List<List<int>> imagenesPng,
  required GuionVideoAnual guion,
  void Function(double)? progreso,
  bool Function()? cancelado,
}) async {
  assert(imagenesPng.length == guion.capitulos);
  final base = await getTemporaryDirectory();
  final marca = DateTime.now().millisecondsSinceEpoch;
  final carpeta = Directory(p.join(base.path, 'anio_video_$marca'));
  await carpeta.create(recursive: true);
  final salida = p.join(base.path, 'caudal_mi_anio_$marca.mp4');
  try {
    final rutas = <String>[];
    for (final (i, png) in imagenesPng.indexed) {
      final f = File(p.join(carpeta.path, 'capitulo_$i.png'));
      await f.writeAsBytes(png, flush: true);
      rutas.add(f.path);
    }
    final lista = File(p.join(carpeta.path, 'lista.txt'));
    await lista.writeAsString(guion.listaConcat(rutas), flush: true);

    final fin = Completer<bool>();
    var salidaFfmpeg = '';
    final totalMs = guion.total * 1000;
    final sesion = await FFmpegKit.executeWithArgumentsAsync(
      guion.argumentos(lista: lista.path, salida: salida),
      (s) async {
        final ok = ReturnCode.isSuccess(await s.getReturnCode());
        if (!ok) salidaFfmpeg = await s.getOutput() ?? '';
        if (!fin.isCompleted) fin.complete(ok);
      },
      null,
      (e) => progreso?.call((e.getTime() / totalMs).clamp(0.0, 1.0).toDouble()),
    );
    while (!fin.isCompleted) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (cancelado?.call() ?? false) {
        await FFmpegKit.cancel(sesion.getSessionId());
        throw VideoCancelado();
      }
    }
    if (!await fin.future) {
      final lineas = salidaFfmpeg.trim().split('\n').where((x) => x.trim().isNotEmpty).toList();
      throw Exception(lineas.isEmpty ? 'no se pudo crear el video' : lineas.last.trim());
    }
    return salida;
  } catch (_) {
    try {
      await File(salida).delete();
    } catch (_) {}
    rethrow;
  } finally {
    try {
      await carpeta.delete(recursive: true);
    } catch (_) {}
  }
}
