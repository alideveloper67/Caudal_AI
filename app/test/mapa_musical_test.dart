import 'dart:convert';

import 'package:caudal/nucleo/coleccion.dart' show Json;
import 'package:caudal/nucleo/lista_tu_dia.dart';
import 'package:caudal/nucleo/mapa_musical.dart';
import 'package:caudal/ui/paginas/mapa_musical_pagina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Json cancion(String vid, String titulo, String artista) =>
    {'video_id': vid, 'titulo': titulo, 'artista': artista, 'miniatura': '', 'duracion': 200};

final himno = cancion('AAAAAAAAAAA', 'Himno', 'Grupo 5');
final raro = cancion('BBBBBBBBBBB', 'Raro', 'Bareto');

Json vistaPeru({bool mia = false}) => {
      'pais': 'PE',
      'pais_nombre': 'Perú',
      'oyentes': 15,
      'canciones': [himno, raro],
      'artistas': [
        {'nombre': 'Grupo 5', 'cancion': himno}
      ],
      'ciudades': [
        {'id': 1, 'nombre': 'Lima', 'lat': -12.0, 'lon': -77.0, 'oyentes': 10, 'cancion': himno, 'artista': {'nombre': 'Grupo 5'}, 'mia': mia},
        {'id': 2, 'nombre': 'Arequipa', 'lat': -16.4, 'lon': -71.5, 'oyentes': 5, 'cancion': raro, 'mia': false},
      ],
      'paises': [
        {'pais': 'PE', 'nombre': 'Perú', 'oyentes': 15},
        {'pais': 'MX', 'nombre': 'México', 'oyentes': 5},
      ],
      'mi_ciudad': mia ? {'id': 1, 'nombre': 'Lima', 'pais': 'PE', 'visible': true} : null,
    };

/// El servidor falso: recuerda lo que se le pidió.
class ServidorFalso {
  bool activo = false;
  final llamadas = <(String, Map<String, dynamic>)>[];

  Future<dynamic> llamar(String nombre, Map<String, dynamic> p) async {
    llamadas.add((nombre, p));
    switch (nombre) {
      case 'mapa_mi_ciudad':
        if (p['p_quitar'] == true) activo = false;
        if (p['p_ciudad'] is Map) activo = true;
        return {
          'activo': activo,
          'ciudad': activo ? {'id': 1, 'nombre': 'Lima', 'pais': 'PE', 'pais_nombre': 'Perú', 'lat': -12.0, 'lon': -77.0} : null,
        };
      case 'mapa_ciudades':
        return vistaPeru(mia: activo);
      case 'mapa_ciudad':
        return {
          'id': p['p_ciudad_id'],
          'nombre': 'Lima',
          'pais_nombre': 'Perú',
          'visible': true,
          'oyentes': 10,
          'canciones': [himno, raro],
          'artistas': [
            {'nombre': 'Grupo 5', 'cancion': himno}
          ],
        };
    }
    return null;
  }
}

void main() {
  group('modelos', () {
    test('la vista de un país se lee entera y sin datos de más', () {
      final v = VistaPais.desde(vistaPeru(mia: true));
      expect(v.pais, 'PE');
      expect(v.paisNombre, 'Perú');
      expect(v.canciones.map((c) => c.titulo), ['Himno', 'Raro']);
      expect(v.ciudades.length, 2);
      expect(v.ciudades.first.mia, isTrue);
      expect(v.ciudades.first.cancion!.videoId, 'AAAAAAAAAAA');
      expect(v.paises.map((p) => p.pais), ['PE', 'MX']);
      expect(v.miCiudad!.visible, isTrue);
      expect(v.vacio, isFalse);
    });

    test('lo raro no rompe nada', () {
      expect(VistaPais.desde(null).vacio, isTrue);
      expect(VistaPais.desde({'ciudades': [{'id': 1}, 'x', null], 'paises': [{'pais': 'Perú'}]}).ciudades, isEmpty);
      expect(EstadoMapa.desde('x').activo, isFalse);
      expect(DetalleCiudad.desde({'id': 3, 'visible': false})!.visible, isFalse);
      expect(DetalleCiudad.desde({'id': 3, 'visible': true, 'canciones': [{'video_id': 'malo'}]})!.canciones, isEmpty);
    });

    test('lo que se manda: solo la ciudad, con coordenadas redondeadas a 0,1°', () {
      const l = LugarMapa(nombre: 'Lima', pais: 'PE', paisNombre: 'Perú', latitud: -12.04318, longitud: -77.02824);
      expect(l.aJson(), {'nombre': 'Lima', 'pais': 'PE', 'pais_nombre': 'Perú', 'lat': -12.0, 'lon': -77.0});
      expect(redondearCoordenada(-16.39889), -16.4);
      expect(l.mismaQue(const CiudadGuardada(id: 1, nombre: 'lima', pais: 'PE', latitud: -12, longitud: -77)), isTrue);
      expect(l.mismaQue(const CiudadGuardada(id: 1, nombre: 'Lima', pais: 'US', latitud: 40.7, longitud: -84.1)), isFalse);
    });

    test('oyentes siempre aproximados', () {
      expect(textoOyentes(0), 'Menos de 5 oyentes');
      expect(textoOyentes(5), '5 o más oyentes');
      expect(textoOyentes(40), '40 o más oyentes');
    });

    test('ubicar la ciudad: el país del resultado más cercano', () {
      final j = jsonDecode('''{"results": [
        {"name": "Lima", "latitude": 40.74255, "longitude": -84.10523, "country_code": "US", "country": "Estados Unidos"},
        {"name": "Lima", "latitude": -12.04318, "longitude": -77.02824, "country_code": "PE", "country": "Perú"},
        {"name": "Lima", "latitude": -12.1, "longitude": -77.1}
      ]}''');
      final l = UbicarCiudad.elegir(j, const LugarClima('Lima', -12.0464, -77.0428))!;
      expect(l.pais, 'PE');
      expect(l.paisNombre, 'Perú');
      expect(l.latitud, -12.0);
      expect(l.longitud, -77.0);
      expect(UbicarCiudad.elegir(j, const LugarClima('Lima', 10, 10)), isNull, reason: 'nada cerca');
      expect(UbicarCiudad.elegir({'x': 1}, const LugarClima('Lima', 0, 0)), isNull);
    });

    test('ubicar usa la misma red de «Tu día» y no lanza', () async {
      final antes = ClimaRed.pedir;
      addTearDown(() => ClimaRed.pedir = antes);
      Uri? pedida;
      ClimaRed.pedir = (u) async {
        pedida = u;
        return '{"results":[{"name":"Arequipa","latitude":-16.39889,"longitude":-71.535,"country_code":"pe","country":"Perú"}]}';
      };
      final l = await UbicarCiudad.desde(const LugarClima('Arequipa', -16.4, -71.5));
      expect(pedida!.host, 'geocoding-api.open-meteo.com');
      expect(l!.pais, 'PE');
      ClimaRed.pedir = (u) async => throw Exception('sin red');
      expect(await UbicarCiudad.desde(const LugarClima('Arequipa', -16.4, -71.5)), isNull);
    });

    test('proyección: dentro del lienzo, norte arriba y oeste a la izquierda', () {
      const tam = Size(300, 300);
      final p = proyectarCiudades([(lat: -12.0, lon: -77.0), (lat: -16.4, lon: -71.5), (lat: -5.2, lon: -80.6)], tam, margen: 30);
      for (final o in p) {
        expect(o.dx, inInclusiveRange(30, 270));
        expect(o.dy, inInclusiveRange(30, 270));
      }
      expect(p[2].dy, lessThan(p[0].dy), reason: 'Piura está más al norte que Lima');
      expect(p[1].dx, greaterThan(p[0].dx), reason: 'Arequipa está más al este');
      final uno = proyectarCiudades([(lat: -12.0, lon: -77.0)], tam);
      expect(uno.single, const Offset(150, 150));
      expect(proyectarCiudades(const [], tam), isEmpty);
    });

    test('burbujas: más gente, más grande y late más rápido', () {
      expect(radioBurbuja(40, 40), greaterThan(radioBurbuja(5, 40)));
      expect(radioBurbuja(0, 0), 7);
      expect(latidoDe(40, 40), lessThan(latidoDe(5, 40)));
    });
  });

  group('pantalla', () {
    Future<ServidorFalso> abrir(WidgetTester t, {List<(List<Json>, int, String)>? sonadas, LugarClima? lugar}) async {
      final s = ServidorFalso();
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        home: MapaMusicalPagina(
          api: MapaApi(s.llamar),
          animar: false,
          region: 'PE',
          lugar: () async => lugar ?? const LugarClima('Lima', -12.0464, -77.0428),
          ubicar: (l) async => LugarMapa(nombre: l.nombre, pais: 'PE', paisNombre: 'Perú', latitud: -12.0, longitud: -77.0),
          elegirLugar: (_) async => false,
          reproducir: (p, i, titulo) => sonadas?.add((p, i, titulo)),
        ),
      ));
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('mapa, top del país y ciudades; sin errores', (t) async {
      final sonadas = <(List<Json>, int, String)>[];
      await abrir(t, sonadas: sonadas);
      expect(t.takeException(), isNull);
      expect(find.text('PERÚ'), findsOneWidget);
      expect(find.text('Lo más sonado en Perú'), findsOneWidget);
      expect(find.text('Ciudades'), findsOneWidget);
      expect(find.text('Lima'), findsWidgets);
      expect(find.text('Arequipa'), findsOneWidget);
      expect(find.text('México'), findsOneWidget, reason: 'se puede mirar otro país');
      expect(find.text('Sumar mis escuchas al mapa de mi ciudad'), findsOneWidget);
      expect(find.textContaining('Nadie puede ver lo que escuchaste tú'), findsOneWidget);

      await t.tap(find.byTooltip('Reproducir Raro').first);
      expect(sonadas.single.$2, 1);
      expect(sonadas.single.$1.first['clave'], 'yt:AAAAAAAAAAA');
    });

    testWidgets('sumar pide permiso aparte y manda solo la ciudad', (t) async {
      final s = await abrir(t);
      await t.tap(find.text('Sumar mis escuchas'));
      await t.pumpAndSettle();
      expect(find.text('¿Sumar tus escuchas al mapa de Lima?'), findsOneWidget);
      expect(find.textContaining('Nunca tu ubicación exacta'), findsOneWidget);
      // «Ahora no»: no se manda nada
      await t.tap(find.text('Ahora no'));
      await t.pumpAndSettle();
      expect(s.llamadas.where((l) => l.$2['p_ciudad'] is Map), isEmpty);

      await t.tap(find.text('Sumar mis escuchas'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Sumar mis escuchas').last);
      await t.pumpAndSettle();
      final enviada = s.llamadas.firstWhere((l) => l.$2['p_ciudad'] is Map).$2['p_ciudad'] as Map;
      expect(enviada, {'nombre': 'Lima', 'pais': 'PE', 'pais_nombre': 'Perú', 'lat': -12.0, 'lon': -77.0});
      expect(find.text('Tus escuchas suman en Lima'), findsOneWidget);
      expect(find.text('Tu ciudad'), findsOneWidget);
      expect(t.takeException(), isNull);

      // quitar: confirma y borra
      await t.tap(find.text('Quitar mi ciudad'));
      await t.pumpAndSettle();
      await t.tap(find.text('Quitar').last);
      await t.pumpAndSettle();
      expect(s.llamadas.any((l) => l.$2['p_quitar'] == true), isTrue);
      expect(find.text('Sumar mis escuchas al mapa de mi ciudad'), findsOneWidget);
    });

    testWidgets('tocar una ciudad abre su top con canciones y artistas', (t) async {
      final sonadas = <(List<Json>, int, String)>[];
      final s = await abrir(t, sonadas: sonadas);
      await t.tap(find.text('Arequipa'));
      await t.pumpAndSettle();
      expect(s.llamadas.last.$1, 'mapa_ciudad');
      expect(find.text('LIMA'), findsNothing);
      expect(find.text('Lo que más suena: Himno'), findsNothing);
      await t.tap(find.text('Artistas'));
      await t.pumpAndSettle();
      expect(find.text('Lo que más suena: Himno'), findsOneWidget);
      await t.tap(find.byTooltip('Reproducir Himno').last);
      expect(sonadas.single.$3, 'Lo más sonado en Arequipa');
      expect(t.takeException(), isNull);
    });

    testWidgets('en una ciudad con menos de 5, quien vive allí ve solo su nombre y «Aún somos pocos aquí»', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final vista = vistaPeru()
        ..['mi_ciudad'] = {'id': 9, 'nombre': 'Tacna', 'pais': 'PE', 'visible': false};
      await t.pumpWidget(MaterialApp(
        home: MapaMusicalPagina(
          api: MapaApi((n, p) async => switch (n) {
                'mapa_mi_ciudad' => {
                    'activo': true,
                    'ciudad': {'id': 9, 'nombre': 'Tacna', 'pais': 'PE', 'pais_nombre': 'Perú', 'lat': -18.0, 'lon': -70.3}
                  },
                'mapa_ciudades' => vista,
                _ => {'id': 9, 'visible': false, 'mia': true, 'nombre': 'Tacna', 'pais': 'PE', 'pais_nombre': 'Perú'},
              }),
          animar: false,
          region: 'PE',
          lugar: () async => const LugarClima('Tacna', -18.01, -70.25),
          reproducir: (_, _, _) {},
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('Tus escuchas suman en Tacna'), findsOneWidget);
      expect(find.textContaining('Aún somos pocos aquí'), findsOneWidget);
      expect(find.text('Tu ciudad'), findsNothing, reason: 'no sale en la lista de ciudades');
      expect(find.textContaining('Tacna ·'), findsNothing);
      // y la hoja de su ciudad tampoco enseña top ni cifras
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HojaCiudadMapa(
            cargar: () async => DetalleCiudad.desde({'id': 9, 'visible': false, 'mia': true, 'nombre': 'Tacna'}),
            nombre: 'Tacna',
            sonar: (_, _, _) {},
          ),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('TACNA'), findsOneWidget);
      expect(find.textContaining('Aún somos pocos aquí'), findsOneWidget);
      expect(find.textContaining('oyentes'), findsNothing);
      expect(find.text('Canciones'), findsNothing);
      expect(find.byType(FilaRanking), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('el tope de cambios se explica con la frase del servidor', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final s = ServidorFalso();
      await t.pumpWidget(MaterialApp(
        home: MapaMusicalPagina(
          api: MapaApi((n, p) async {
            if (n == 'mapa_mi_ciudad' && p['p_ciudad'] is Map) {
              throw ErrorMapa(mensajeErrorMapa(400,
                  '{"code":"P0001","message":"Ya cambiaste tu ciudad varias veces hoy. Prueba mañana."}'));
            }
            return s.llamar(n, p);
          }),
          animar: false,
          region: 'PE',
          lugar: () async => const LugarClima('Lima', -12.0464, -77.0428),
          ubicar: (l) async => LugarMapa(nombre: l.nombre, pais: 'PE', paisNombre: 'Perú', latitud: -12.0, longitud: -77.0),
          reproducir: (_, _, _) {},
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('Sumar mis escuchas'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Sumar mis escuchas').last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Ya cambiaste tu ciudad varias veces hoy. Prueba mañana.'), findsOneWidget);
      expect(find.text('Sumar mis escuchas al mapa de mi ciudad'), findsOneWidget, reason: 'sigue sin sumar');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });

    testWidgets('el mapa vacío explica qué falta', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        home: MapaMusicalPagina(
          api: MapaApi((n, p) async => n == 'mapa_ciudades' ? {'pais': null, 'ciudades': [], 'paises': []} : {'activo': false}),
          animar: false,
          region: 'PE',
          lugar: () async => null,
          reproducir: (_, _, _) {},
        ),
      ));
      await t.pumpAndSettle();
      expect(find.textContaining('Todavía no hay ciudades'), findsOneWidget);
      expect(find.textContaining('Aquí se encenderán las ciudades'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('si el servidor falla, lo dice sin jerga', (t) async {
      await t.pumpWidget(MaterialApp(
        home: MapaMusicalPagina(
          api: MapaApi((n, p) async => throw ErrorMapa(mensajeErrorMapa(404, '{"code":"PGRST202"}'))),
          animar: false,
          lugar: () async => null,
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('El mapa musical todavía no está activo en Caudal. Pronto estará listo.'), findsOneWidget);
    });

    testWidgets('el mapa animado late sin errores', (t) async {
      final s = ServidorFalso();
      await t.pumpWidget(MaterialApp(home: MapaMusicalPagina(api: MapaApi(s.llamar), lugar: () async => null, region: 'PE')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      expect(find.byType(CustomPaint), findsWidgets);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });
}
