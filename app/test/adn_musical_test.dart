// «Tu ADN musical»: la cuenta con escuchas inventadas (las mismas que en escritorio/pruebas/test_adn_musical.py)
// y la tarjeta dibujada, sin desbordes a 360 y 412 dp.
import 'package:caudal/nucleo/adn_musical.dart';
import 'package:caudal/nucleo/mixes.dart' show Escucha;
import 'package:caudal/ui/paginas/adn_musical_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _ahora = DateTime(2026, 12, 5, 12);

Map<String, dynamic> _p(int n, String titulo, String artista, {int dur = 200, int? anio}) => {
      'clave': 'yt:$n', 'video_id': 'id$n', 'titulo': titulo, 'artista': artista, 'duracion': dur, 'miniatura': '',
      'artistas': [
        {'id': 'UC$artista', 'nombre': artista}
      ],
      'anio': ?anio,
    };

final _bad = _p(1, 'Tití Me Preguntó', 'Bad Bunny', anio: 2022);
final _karol = _p(2, 'Provenza', 'Karol G', anio: 2022);
final _queen = _p(3, 'Bohemian Rhapsody', 'Queen', anio: 1975);
final _luis = _p(4, 'La Incondicional', 'Luis Miguel', anio: 1989);
final _rara = _p(5, 'Algo sin pistas', 'Nadie Conocido');

Escucha _e(Map<String, dynamic> p, int dias, int hora) {
  final d = _ahora.subtract(Duration(days: dias));
  return Escucha(p, DateTime(d.year, d.month, d.day, hora));
}

List<Escucha> _historial() => [
      for (var i = 1; i < 9; i++) ...[_e(_bad, i, 22), _e(_karol, i, 23)],
      _e(_queen, 2, 9), _e(_queen, 3, 9), _e(_luis, 4, 15), _e(_rara, 5, 15),
      _e(_bad, 200, 22), // fuera de los 90 días
    ];

void main() {
  test('géneros, energía, horas, artistas y época', () {
    final a = AdnMusical.calcular(_historial(), ahora: _ahora);
    expect(a.suficiente, isTrue);
    expect(a.escuchas, 20);
    expect(a.generos.first.clave, 'urbano');
    expect(a.generos.map((g) => g.clave).toSet(), {'urbano', 'rock', 'balada'});
    expect(a.generoConocido, 95);
    expect(a.franja, 'noche');
    expect(a.horaPico, 22);
    expect(a.horas.length, 24);
    expect(a.artistas.take(2).map((x) => x.nombre), ['Bad Bunny', 'Karol G']);
    expect(a.artistas.first.escuchas, 8);
    expect(a.epoca!.nombre, 'Años 2020');
    expect(a.decadas.map((d) => d.nombre), ['Años 2020', 'Años 70', 'Años 80']);
    expect(a.energia, inInclusiveRange(70, 85));
    expect(a.energiaNombre, 'A tope');
    expect(a.titular, 'Urbano de noche, a tope');
    expect(a.variedadNombre, 'Entre lo tuyo y lo nuevo');
    expect(a.artistasDistintos, 5);
  });

  test('la energía medida manda sobre la estimada', () {
    final a = AdnMusical.calcular(_historial(), energias: {'yt:1': 0.1, 'id2': 0.1}, ahora: _ahora);
    expect(a.energia, lessThan(35));
    expect(a.energiaNombre, 'Tranquila');
    expect(a.energiaMedida, 80);
  });

  test('energía estimada por género y ánimo', () {
    expect(energiaDe({'titulo': 'Algo', 'artista': 'Bad Bunny'}), closeTo(0.82, 1e-9));
    expect(energiaDe({'titulo': 'Lágrimas', 'artista': 'Luis Miguel'}), closeTo(0.34 - 0.15, 1e-9));
    expect(energiaDe({'titulo': 'x', 'artista': 'y'}), closeTo(0.55, 1e-9));
    expect(energiaDe({'titulo': 'x'}, 0.9), 0.9);
  });

  test('sin años no inventa época y con pocas escuchas no alcanza', () {
    final a = AdnMusical.calcular([_e(_rara, 1, 3), _e(_rara, 2, 4)], ahora: _ahora);
    expect(a.suficiente, isFalse);
    expect(a.epoca, isNull);
    expect(a.generos, isEmpty);
    expect(a.franja, 'madrugada');
    expect(a.titular, startsWith('Tu música de madrugada'));
    expect(AdnMusical.calcular(const [], ahora: _ahora).energia, 0);
  });

  test('el año de una canción', () {
    expect(anioDe({'anio': 1999}), 1999);
    expect(anioDe({'album': {'anio': '2004'}}), 2004);
    expect(anioDe({'titulo': 'Canción (Remaster 2011)'}), 2011);
    expect(anioDe({'titulo': 'Sin año'}), isNull);
    expect(nombreDecada(1980), 'Años 80');
    expect(nombreDecada(2010), 'Años 2010');
  });

  for (final ancho in [360.0, 412.0]) {
    testWidgets('la tarjeta se ve entera a $ancho dp', (t) async {
      t.view.physicalSize = Size(ancho, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme: temaCaudal(), home: AdnMusicalPagina(historial: _historial(), ahora: _ahora)));
      await t.pump(const Duration(milliseconds: 1200));
      expect(find.text('Urbano de noche, a tope'), findsOneWidget);
      expect(find.text('Compartir'), findsOneWidget);
      expect(find.text('Bad Bunny'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('con pocas escuchas lo explica', (t) async {
    await t.pumpWidget(MaterialApp(
        theme: temaCaudal(), home: AdnMusicalPagina(historial: [_e(_rara, 1, 3)], ahora: _ahora)));
    await t.pump();
    expect(find.text('Tu ADN aún se está formando'), findsOneWidget);
  });

  testWidgets('la tarjeta aguanta nombres larguísimos y sin géneros', (t) async {
    final largo = _p(9, 'x', 'Un artista con un nombre larguísimo que de ninguna manera cabe en la tarjeta');
    final a = AdnMusical.calcular([for (var i = 1; i < 13; i++) _e(largo, i, 8)], ahora: _ahora);
    await t.pumpWidget(MaterialApp(home: Center(child: SizedBox(width: 360, height: 640, child: TarjetaAdn(adn: a)))));
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
