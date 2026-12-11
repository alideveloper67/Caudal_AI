// Los GIF del perfil (foto y portada de donadores) se mueven aunque la app esté con «quitar animaciones»
// (modo ligero, ahorro de batería y datos, o el ajuste del sistema). Causa del fallo: el widget Image de
// Flutter pausa las imágenes de varios cuadros cuando MediaQuery.disableAnimations está encendido.
import 'dart:typed_data';

import 'package:caudal/ui/paginas/perfil_comun.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Un GIF de 3 cuadros (rojo, verde, azul) de 100 ms que se repite siempre.
Uint8List _gif() {
  img.Image cuadro(int r, int g, int b) =>
      img.Image(width: 8, height: 8)..clear(img.ColorRgb8(r, g, b))..frameDuration = 100;
  final a = cuadro(255, 0, 0)..loopCount = 0;
  a.addFrame(cuadro(0, 255, 0));
  a.addFrame(cuadro(0, 0, 255));
  return Uint8List.fromList(img.encodeGif(a));
}

void main() {
  final bytes = _gif();

  /// Pinta el GIF con «quitar animaciones» encendido y devuelve los cuadros que llegó a mostrar.
  Future<Set<int>> cuadros(WidgetTester t, {required bool siempre, bool ticker = true}) async {
    final vistos = <int>{};
    final imagen = Image.memory(bytes, width: 40, height: 40, gaplessPlayback: true,
        frameBuilder: (_, hijo, cuadro, _) {
      if (cuadro != null) vistos.add(cuadro);
      return hijo;
    });
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(enabled: ticker, child: siempre ? GifSiempreAnimado(child: imagen) : imagen),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 110));
    }
    await t.pumpWidget(const SizedBox());
    return vistos;
  }

  testWidgets('sin el arreglo, «quitar animaciones» deja el GIF en su primer cuadro (la causa)', (t) async {
    final v = await cuadros(t, siempre: false);
    expect(v, {0});
  });

  testWidgets('con GifSiempreAnimado el GIF avanza de cuadro aunque la app quite animaciones', (t) async {
    final v = await cuadros(t, siempre: true);
    expect(v.length, greaterThan(1), reason: 'cuadros vistos: $v');
  });

  testWidgets('una pantalla tapada o en otra pestaña (TickerMode apagado) lo sigue pausando: no gasta de más', (t) async {
    final v = await cuadros(t, siempre: true, ticker: false);
    expect(v.length, lessThanOrEqualTo(1), reason: 'cuadros vistos: $v');
  });

  testWidgets('apagado (listas) no cambia nada: manda el ajuste de la app', (t) async {
    late bool quieto;
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: GifSiempreAnimado(
        activo: false,
        child: Builder(builder: (c) {
          quieto = MediaQuery.disableAnimationsOf(c);
          return const SizedBox();
        }),
      ),
    ));
    expect(quieto, isTrue);
  });
}
