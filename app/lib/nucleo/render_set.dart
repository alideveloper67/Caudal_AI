// Ejecuta el plan de render de un set grabado (set_grabado.dart): escribe los archivos de texto, pasa
// las órdenes a ffmpeg una por una con la barra de avance y se puede cancelar. En el teléfono usa
// ffmpeg_kit; en las pruebas, el ffmpeg de escritorio (mismas órdenes).

import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';

import 'set_grabado.dart';

/// Ejecuta una orden de ffmpeg. [avance] recibe los segundos de audio ya escritos; [cancelar] se completa
/// si hay que parar. Devuelve true si salió bien.
typedef EjecutorFfmpeg = Future<bool> Function(List<String> argumentos,
    {void Function(double segundos)? avance, Future<void>? cancelar});

/// El ffmpeg del teléfono (ffmpeg_kit).
Future<bool> ffmpegDelTelefono(List<String> argumentos,
    {void Function(double segundos)? avance, Future<void>? cancelar}) async {
  final hecho = Completer<bool>();
  final sesion = await FFmpegKit.executeWithArgumentsAsync(
    argumentos,
    (s) async {
      if (!hecho.isCompleted) hecho.complete(ReturnCode.isSuccess(await s.getReturnCode()));
    },
    null,
    (e) => avance?.call(e.getTime() / 1000),
  );
  unawaited(cancelar?.then((_) async {
    final id = sesion.getSessionId();
    if (id != null) await FFmpegKit.cancel(id);
    if (!hecho.isCompleted) hecho.complete(false);
  }));
  return hecho.future;
}

class RenderCancelado implements Exception {
  const RenderCancelado();
  @override
  String toString() => 'Render cancelado';
}

class RenderFallido implements Exception {
  const RenderFallido(this.fase);
  final String fase;
  @override
  String toString() => 'Falló: $fase';
}

/// Renderiza un set paso a paso. [avance] recibe (0–1, texto de la fase).
class RenderSet {
  RenderSet({EjecutorFfmpeg? ejecutor}) : _ejecutar = ejecutor ?? ffmpegDelTelefono;

  final EjecutorFfmpeg _ejecutar;
  final _cancelar = Completer<void>();
  bool get cancelado => _cancelar.isCompleted;

  void cancelar() {
    if (!_cancelar.isCompleted) _cancelar.complete();
  }

  Future<String> ejecutar(PlanRender plan, {void Function(double, String)? avance}) async {
    for (final e in plan.archivos.entries) {
      final f = File(e.key);
      await f.parent.create(recursive: true);
      await f.writeAsString(e.value, flush: true);
    }
    // el último paso (la mezcla) pesa más: lee todo y codifica
    final pesos = [
      for (var i = 0; i < plan.pasos.length; i++)
        (i == plan.pasos.length - 1 ? 1.5 : 1.0) * (plan.pasos[i].segundos <= 0 ? 0.05 : plan.pasos[i].segundos) + 0.05,
    ];
    final total = pesos.fold<double>(0, (a, b) => a + b);
    var hecho = 0.0;
    for (var i = 0; i < plan.pasos.length; i++) {
      if (cancelado) throw const RenderCancelado();
      final p = plan.pasos[i];
      avance?.call(hecho / total, p.fase);
      final ok = await _ejecutar(p.argumentos,
          cancelar: _cancelar.future,
          avance: (seg) {
            if (p.segundos > 0) avance?.call((hecho + pesos[i] * (seg / p.segundos).clamp(0.0, 1.0)) / total, p.fase);
          });
      if (cancelado) throw const RenderCancelado();
      if (!ok) throw RenderFallido(p.fase);
      hecho += pesos[i];
    }
    avance?.call(1, 'Listo');
    return plan.salida;
  }
}
