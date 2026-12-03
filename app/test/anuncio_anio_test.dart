// Al abrir solo salen «Tu año en Caudal» (en temporada, una vez por año) y «Gracias, donador».
import 'dart:io';

import 'package:caudal/nucleo/mixes.dart';
import 'package:caudal/nucleo/resumen_anual.dart';
import 'package:caudal/ui/novedades/anuncio_anio.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Escucha _e(int k) => Escucha({
      'clave': 'yt:t$k',
      'video_id': 'v$k',
      'titulo': 'Tema ${k % 7}',
      'artista': 'Artista ${k % 3}',
      'artistas': [
        {'id': 'a${k % 3}', 'nombre': 'Artista ${k % 3}'}
      ],
      'duracion': 210,
    }, DateTime(2026, 1 + k % 11, 1 + k % 27, 20));

void main() {
  test('solo en temporada y una vez por año', () {
    expect(tocaAnuncioAnio(0, DateTime(2026, 12, 2)), isTrue);
    expect(tocaAnuncioAnio(0, DateTime(2027, 1, 10)), isTrue);
    expect(tocaAnuncioAnio(0, DateTime(2026, 11, 30)), isFalse);
    expect(tocaAnuncioAnio(0, DateTime(2027, 1, 16)), isFalse);
    expect(tocaAnuncioAnio(2026, DateTime(2026, 12, 20)), isFalse);
    expect(tocaAnuncioAnio(2026, DateTime(2027, 1, 3)), isFalse);
    expect(tocaAnuncioAnio(2026, DateTime(2027, 12, 1)), isTrue);
  });

  test('horas como en la PC', () {
    expect(textoHorasAnual(95), '95 min');
    expect(textoHorasAnual(1500), '25 h');
    expect(textoHorasAnual(1234), '20 h 34 min');
  });

  for (final ancho in [360.0, 412.0]) {
    testWidgets('la hoja se ve sin desbordes a $ancho dp y «Verlo ahora» devuelve true', (t) async {
      t.view.physicalSize = Size(ancho, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final r = ResumenAnual.calcular([for (var k = 0; k < 120; k++) _e(k)], anio: 2026, ahora: DateTime(2026, 12, 2));
      expect(r.suficiente, isTrue);
      bool? resultado;
      await t.pumpWidget(MaterialApp(
        theme: temaCaudal(),
        home: Builder(
          builder: (c) => Center(
            child: TextButton(onPressed: () async => resultado = await mostrarAnuncioAnio(c, r), child: const Text('abrir')),
          ),
        ),
      ));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      expect(find.text('Tu año en Caudal ya está listo'), findsOneWidget);
      expect(find.text('2026'), findsOneWidget);
      expect(find.textContaining('tu artista'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Verlo ahora'));
      await t.pumpAndSettle();
      expect(resultado, isTrue);
    });
  }

  test('al abrir ya no se piden «Somos 100», los avisos de la nube ni el de regalar códigos', () {
    final main = File('lib/main.dart').readAsStringSync();
    final armazon = File('lib/ui/armazon.dart').readAsStringSync();
    expect(main.contains('Presentacion100.revisar'), isFalse);
    expect(main.contains('unawaited(_buscarAvisos())'), isFalse);
    expect(main.contains('AnuncioAnio.revisar('), isTrue);
    expect(armazon.contains('await _avisoPasesRegalo();'), isFalse);
    expect(armazon.contains('addPostFrameCallback((_) => _avisoWebEnTelefono())'), isFalse);
  });
}
