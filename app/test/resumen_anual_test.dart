import 'package:caudal/nucleo/mixes.dart';
import 'package:caudal/nucleo/resumen_anual.dart';
import 'package:caudal/nucleo/resumen_comunidad.dart';
import 'package:flutter_test/flutter_test.dart';

Escucha _e(String titulo, String artista, DateTime f, {int dur = 200, String clave = ''}) => Escucha({
      'clave': clave.isEmpty ? 'yt:$titulo' : clave,
      'video_id': 'v$titulo',
      'titulo': titulo,
      'artista': artista,
      'artistas': [
        {'id': 'id_$artista', 'nombre': artista}
      ],
      'duracion': dur,
      'miniatura': '',
    }, f);

/// Un año normal: 40 escuchas en marzo, de 6 artistas.
List<Escucha> _anioNormal() => [
      for (var i = 0; i < 40; i++)
        _e(i % 3 == 0 ? 'Llorando $i' : 'Tema ${i % 12}', 'Artista ${i % 6}', DateTime(2026, 3, 1 + i % 20, 9 + i % 10)),
    ];

CrudoAnual _crudo({
  int escuchas = 100,
  int canciones = 60,
  int artistas = 10,
  int top = 20,
  int noche = 10,
  int manana = 10,
  int nuevos = 0,
  bool antes = false,
  int dias = 20,
  int span = 40,
  int clasif = 0,
  int triste = 0,
  int fiesta = 0,
  int romantica = 0,
}) =>
    CrudoAnual(
      escuchas: escuchas,
      cancionesDistintas: canciones,
      artistasDistintos: artistas,
      escuchasArtistaTop: top,
      escuchasNoche: noche,
      escuchasManana: manana,
      artistasNuevos: nuevos,
      huboAntes: antes,
      diasConMusica: dias,
      diasSpan: span,
      clasificadas: clasif,
      animoTriste: triste,
      animoFiesta: fiesta,
      animoRomantica: romantica,
    );

void main() {
  group('ResumenAnual.calcular', () {
    test('un historial vacío da un resumen vacío', () {
      final r = ResumenAnual.calcular(const [], anio: 2026);
      expect(r.vacio, isTrue);
      expect(r.suficiente, isFalse);
      expect(r.minutos, 0);
      expect(r.cancionTop, isNull);
      expect(capitulosDe(r, donador: true), isEmpty);
    });

    test('solo cuenta las escuchas del año pedido', () {
      final h = [
        _e('Vieja', 'A', DateTime(2025, 12, 31, 23)),
        _e('Nueva', 'B', DateTime(2026, 1, 1, 8)),
        _e('Nueva', 'B', DateTime(2026, 1, 2, 8)),
      ];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.escuchas, 2);
      expect(r.cancionTop!.nombre, 'Nueva');
      expect(ResumenAnual.calcular(h, anio: 2025).escuchas, 1);
      expect(ResumenAnual.calcular(h, anio: 2024).vacio, isTrue);
    });

    test('canción y artista más oídos, minutos y top 5', () {
      final h = <Escucha>[];
      var dia = 1;
      void poner(String art, String tit, int veces) {
        for (var i = 0; i < veces; i++) {
          h.add(_e(tit, art, DateTime(2026, 3, dia, 10 + (i % 8))));
        }
        dia++;
      }

      poner('A', 'Uno', 6);
      poner('B', 'Dos', 4);
      poner('C', 'Tres', 3);
      poner('D', 'Cuatro', 2);
      poner('E', 'Cinco', 2);
      poner('F', 'Seis', 1);
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.escuchas, 18);
      expect(r.minutos, (18 * 200 / 60).round());
      expect(r.cancionTop!.nombre, 'Uno');
      expect(r.cancionTop!.escuchas, 6);
      expect(r.artistaTop!.nombre, 'A');
      expect(r.topArtistas.map((a) => a.nombre).toList(), ['A', 'B', 'C', 'D', 'E']);
      expect(r.topCanciones.map((c) => c.nombre).toList(), ['Uno', 'Dos', 'Tres', 'Cinco', 'Cuatro']); // empate: por título
      expect(r.topPistas.length, 6);
      expect(r.topPistasVeces, [6, 4, 3, 2, 2, 1]);
      expect(r.artistasDistintos, 6);
      expect(r.cancionesDistintas, 6);
    });

    test('racha más larga y día de más escucha', () {
      final h = [
        for (final d in [1, 2, 3, 10, 11]) _e('T$d', 'A', DateTime(2026, 4, d, 9)),
        for (var i = 0; i < 5; i++) _e('Extra$i', 'A', DateTime(2026, 4, 2, 12 + i)),
      ];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.rachaMasLarga, 3);
      expect(r.diasConMusica, 5);
      expect(r.diaTop, DateTime(2026, 4, 2));
      expect(r.escuchasDiaTop, 6);
      expect(r.minutosDiaTop, (6 * 200 / 60).round());
    });

    test('el cambio de mes o de año no parte la racha', () {
      final h = [
        _e('a', 'A', DateTime(2026, 1, 30, 23, 50)),
        _e('b', 'A', DateTime(2026, 1, 31, 0, 10)),
        _e('c', 'A', DateTime(2026, 2, 1, 7)),
        _e('d', 'A', DateTime(2026, 2, 2, 7)),
      ];
      expect(ResumenAnual.calcular(h, anio: 2026).rachaMasLarga, 4);
    });

    test('el ánimo dominante sale de los títulos', () {
      final h = [
        for (var i = 0; i < 8; i++) _e('Llorando por ti $i', 'A', DateTime(2026, 5, 1 + i, 20)),
        for (var i = 0; i < 2; i++) _e('Fiesta total $i', 'B', DateTime(2026, 5, 20 + i, 20)),
        _e('Sin pista', 'C', DateTime(2026, 5, 25, 20)),
      ];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.animoDominante, 'triste');
      expect(r.animoPorcentaje, 80);
      expect(r.animoTexto, 'melancólico');
      expect(r.animos['fiesta'], 2);
      expect(r.animosMes[4]['triste'], 8);
      expect(r.animoEvolucion, isFalse, reason: 'todo en un solo mes');
    });

    test('con muy pocos títulos con ánimo no se dice nada', () {
      final h = [for (var i = 0; i < 4; i++) _e('Tema $i', 'A', DateTime(2026, 5, 1 + i)), _e('Adiós', 'A', DateTime(2026, 5, 9))];
      expect(ResumenAnual.calcular(h, anio: 2026).animoDominante, '');
    });

    test('«suficiente» pide escuchas y días distintos', () {
      final pocas = [for (var i = 0; i < 25; i++) _e('T', 'A', DateTime(2026, 6, 1, 8 + i % 10))];
      expect(ResumenAnual.calcular(pocas, anio: 2026).suficiente, isFalse); // un solo día
      final bien = [for (var i = 0; i < 25; i++) _e('T$i', 'A', DateTime(2026, 6, 1 + i % 5, 9))];
      expect(ResumenAnual.calcular(bien, anio: 2026).suficiente, isTrue);
    });
  });

  group('el año mes a mes', () {
    test('minutos de cada mes y el mes con más escuchas', () {
      final h = [
        for (var i = 0; i < 3; i++) _e('M$i', 'A', DateTime(2026, 3, 1 + i, 9), dur: 600),
        for (var i = 0; i < 5; i++) _e('J$i', 'A', DateTime(2026, 7, 1 + i, 9), dur: 120),
      ];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.porMes.length, 12);
      expect(r.porMes[2], 30);
      expect(r.porMes[6], 10);
      expect(r.porMes.where((m) => m > 0).length, 2);
      expect(r.mesTop, 7, reason: 'el mes con más escuchas, no con más minutos');
    });

    test('horas por día de la semana (lunes = 0)', () {
      // el 2 de marzo de 2026 es lunes
      final r = ResumenAnual.calcular([_e('X', 'A', DateTime(2026, 3, 2, 21), dur: 600)], anio: 2026);
      expect(r.horasSemana.length, 7);
      expect(r.horasSemana[0][21], 10);
      expect(r.horasSemana[6][21], 0);
    });
  });

  group('estaciones', () {
    final h = [
      for (var i = 0; i < 3; i++) _e('Enero', 'A', DateTime(2026, 1, 5 + i, 9)),
      _e('Otra', 'A', DateTime(2026, 2, 1, 9)),
      for (var i = 0; i < 2; i++) _e('Julio', 'B', DateTime(2026, 7, 5 + i, 9)),
    ];

    test('el hemisferio sale del país; sin país, Perú (sur)', () {
      expect(hemisferio('PE'), 'sur');
      expect(hemisferio('ar'), 'sur');
      expect(hemisferio('CL'), 'sur');
      expect(hemisferio(''), 'sur');
      expect(hemisferio(null), 'sur');
      expect(hemisferio('ES'), 'norte');
      expect(hemisferio('US'), 'norte');
      expect(hemisferio('MX'), 'norte');
      expect(estacionDelMes(1, 'PE'), ('verano', 'Verano'));
      expect(estacionDelMes(1, 'ES'), ('invierno', 'Invierno'));
      expect(estacionDelMes(7, 'AR'), ('invierno', 'Invierno'));
    });

    test('en Perú enero es verano y julio invierno', () {
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.region, 'PE');
      expect(r.estaciones.map((e) => e.clave).toList(), ['verano', 'invierno']);
      expect(r.estaciones.first.cancion.nombre, 'Enero');
      expect(r.estaciones.first.escuchas, 4);
      expect(r.estaciones.last.cancion.nombre, 'Julio');
    });

    test('en España o Estados Unidos es al revés', () {
      for (final pais in ['ES', 'US']) {
        final r = ResumenAnual.calcular(h, anio: 2026, region: pais);
        expect(r.estaciones.map((e) => e.nombre).toList(), ['Invierno', 'Verano'], reason: pais);
        expect(r.estaciones.first.cancion.nombre, 'Enero');
      }
      expect(ResumenAnual.calcular(h, anio: 2026, region: 'AR').estaciones.first.nombre, 'Verano');
    });

    test('las estaciones sin música no salen', () {
      expect(ResumenAnual.calcular(h, anio: 2026).estaciones.any((e) => e.clave == 'primavera'), isFalse);
    });
  });

  group('tipo de oyente', () {
    TipoOyente tipo(CrudoAnual c, [String top = 'Ana']) => tipoDeOyente(c, artistaTop: top);

    test('sin nada destacado: ecléctico', () {
      final t = tipo(_crudo());
      expect(t.clave, 'ecletico');
      expect(t.nombre, 'Ecléctico');
    });

    test('explorador: muchos artistas nuevos', () {
      final t = tipo(_crudo(artistas: 20, antes: true, nuevos: 14));
      expect(t.clave, 'explorador');
      expect(t.senales.first, '70 % de artistas nuevos');
    });

    test('explorador sin años anteriores: por la variedad', () {
      final t = tipo(_crudo(artistas: 40));
      expect(t.clave, 'explorador');
      expect(t.senales.first, '40 artistas distintos');
    });

    test('pocos artistas no hacen explorador aunque sean nuevos', () {
      expect(tipo(_crudo(artistas: 14, antes: true, nuevos: 14)).clave, 'ecletico');
    });

    test('fiel: su artista suena mucho', () {
      final t = tipo(_crudo(top: 40));
      expect(t.clave, 'fiel');
      expect(t.senales.first, '40 % fue Ana');
      expect(tipo(_crudo(top: 40), '').senales.contains('40 % fue '), isFalse);
    });

    test('en bucle: cada canción muchas veces', () {
      final t = tipo(_crudo(canciones: 15));
      expect(t.clave, 'en_bucle');
      expect(t.senales.first, 'Cada canción, 6,7 veces de media');
    });

    test('alma nocturna y madrugador', () {
      expect(tipo(_crudo(noche: 50)).clave, 'nocturno');
      expect(tipo(_crudo(noche: 50)).senales.first, '50 % de noche');
      expect(tipo(_crudo(manana: 50)).clave, 'madrugador');
      expect(tipo(_crudo(manana: 50)).nombre, 'Madrugador');
    });

    test('constante: casi todos los días, y solo con un mes o más', () {
      final t = tipo(_crudo(dias: 36, span: 40));
      expect(t.clave, 'constante');
      expect(t.senales.first, 'Música 9 de cada 10 días');
      expect(tipo(_crudo(dias: 20, span: 20)).clave, 'ecletico');
    });

    test('corazón sensible y alma de la fiesta (con títulos suficientes)', () {
      expect(tipo(_crudo(clasif: 20, triste: 10, romantica: 5, fiesta: 5)).clave, 'sentimental');
      expect(tipo(_crudo(clasif: 20, fiesta: 14, triste: 6)).clave, 'fiestero');
      expect(tipo(_crudo(clasif: 20, fiesta: 14, triste: 6)).nombre, 'Alma de la fiesta');
      // con 7 títulos con ánimo no se afirma nada
      expect(tipo(_crudo(clasif: 7, fiesta: 7)).clave, 'ecletico');
    });

    test('empate: gana el que va antes en la lista', () {
      final t = tipo(_crudo(noche: 48, manana: 48));
      expect(t.clave, 'nocturno');
      expect(t.senales.take(2).toList(), ['48 % de noche', '48 % de mañana']);
      expect(t.senales.length, 3);
    });

    test('los ocho tipos más el de siempre tienen nombre y frase', () {
      expect(tiposOyente.length, 8);
      for (final (clave, nombre, descripcion) in tiposOyente) {
        expect(clave, isNotEmpty);
        expect(nombre, isNotEmpty);
        expect(descripcion.length, greaterThan(20));
      }
    });

    test('redondeos iguales que en escritorio', () {
      expect(porcentajeAnual(0.125), 13);
      expect(porcentajeAnual(0.5), 50);
      expect(unDecimalAnual(1.25), '1,3');
      expect(unDecimalAnual(6.6666), '6,7');
    });

    test('de punta a punta con un historial: escuchas de noche', () {
      final h = [for (var i = 0; i < 30; i++) _e('T${i % 10}', 'A${i % 4}', DateTime(2026, 3, 1 + i % 10, 23))];
      expect(ResumenAnual.calcular(h, anio: 2026).tipo.clave, 'nocturno');
    });
  });

  group('edición de donadores', () {
    test('primera escucha, la más repetida en un día y descubrimientos', () {
      final h = [
        _e('Vieja', 'Ana', DateTime(2025, 6, 1)),
        _e('Primera', 'Beto', DateTime(2026, 1, 1, 0, 5)),
        for (var i = 0; i < 4; i++) _e('Repetida', 'Ana', DateTime(2026, 2, 10, 10 + i)),
        _e('Otra', 'Caro', DateTime(2026, 2, 11)),
      ];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.primera!.cancion.nombre, 'Primera');
      expect(r.primera!.hora, '00:05');
      expect(r.primera!.texto, '1 de enero');
      expect(r.repetidaDia!.cancion.nombre, 'Repetida');
      expect(r.repetidaDia!.cancion.escuchas, 4);
      expect(r.repetidaDia!.fecha, DateTime(2026, 2, 10));
      expect(r.descubiertos.primerAnio, isFalse);
      expect(r.descubiertos.total, 2);
      expect(r.descubiertos.artistas.map((a) => a.nombre).toList(), ['Beto', 'Caro']);
    });

    test('dos veces en un día no es «en repetición»; el primer año todo es nuevo', () {
      final h = [for (var i = 0; i < 2; i++) _e('X', 'A', DateTime(2026, 2, 10, 10 + i)), _e('Y', 'B', DateTime(2026, 3, 1))];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(r.repetidaDia, isNull);
      expect(r.descubiertos.primerAnio, isTrue);
      expect(r.descubiertos.total, 2);
    });
  });

  group('capítulos', () {
    test('todos ven la edición completa; los donadores, seis capítulos más', () {
      final h = [
        ..._anioNormal(),
        for (var i = 0; i < 4; i++) _e('Repetida', 'Artista 1', DateTime(2026, 4, 2, 10 + i)),
        for (var i = 0; i < 6; i++) _e('Amor mio $i', 'Artista 2', DateTime(2026, 8, 1 + i, 20)),
      ];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(capitulosDe(r), ['portada', 'minutos', 'meses', 'canciones', 'artistas', 'estaciones', 'racha', 'tipo', 'cierre']);
      final d = capitulosDe(r, donador: true);
      expect(d, [
        'portada', 'minutos', 'primera', 'meses', 'horas', 'canciones', 'repetida', 'artistas', 'descubiertos',
        'estaciones', 'animos', 'racha', 'tipo', 'mezcla', 'cierre',
      ]);
      expect(d.toSet().difference(capitulosDe(r).toSet()), capitulosDonador);
      expect(capitulosDe(r, comunidad: true), contains('comunidad'));
      expect(capitulosDe(r, comunidad: true).indexOf('comunidad'), capitulosDe(r, comunidad: true).indexOf('tipo') + 1);
    });

    test('el video lleva los capítulos que se entienden de un vistazo', () {
      final r = ResumenAnual.calcular(_anioNormal(), anio: 2026);
      expect(capitulosVideo(capitulosDe(r, donador: true)), ['portada', 'minutos', 'meses', 'canciones', 'artistas', 'tipo', 'cierre']);
    });

    test('«Tu año mezclado» recibe el top 25', () {
      final h = [for (var i = 0; i < 60; i++) _e('T$i', 'A${i % 5}', DateTime(2026, 5, 1 + i % 20, 9))];
      final r = ResumenAnual.calcular(h, anio: 2026);
      expect(pistasParaMezcla(r).length, 25);
    });
  });

  group('El año de Caudal (cliente)', () {
    final r = ResumenAnual.calcular([
      ..._anioNormal(),
      Escucha({'clave': 'local:C:/Users/ana/Música/secreto.mp3', 'titulo': 'Secreto', 'artista': 'Yo', 'duracion': 200},
          DateTime(2026, 3, 3)),
      for (var i = 0; i < 5; i++)
        Escucha({'clave': 'local:otra', 'titulo': 'Local', 'artista': 'Yo', 'duracion': 200}, DateTime(2026, 3, 4 + i)),
    ], anio: 2026);

    test('lo que se manda no lleva archivos del teléfono ni datos de la persona', () {
      final a = aporteDe(r);
      expect(a.keys.toSet(), {'p_anio', 'p_minutos', 'p_artistas', 'p_canciones'});
      final canciones = a['p_canciones'] as List;
      expect(canciones, isNotEmpty);
      expect(canciones.any((c) => '${c['clave']}'.startsWith('local')), isFalse);
      expect(canciones.length, lessThanOrEqualTo(maxCancionesComunidad));
      expect((a['p_artistas'] as List).length, lessThanOrEqualTo(maxArtistasComunidad));
      expect(canciones.first['escuchas'], greaterThanOrEqualTo(1));
      expect(a.toString().contains('ana/Música'), isFalse);
    });

    final top = {
      'suficiente': true,
      'oyentes': 340,
      'artistas': [
        {'nombre': 'Bad Bunny', 'oyentes': 120},
        {'nombre': 'Karol G', 'oyentes': 80},
      ],
      'canciones': [
        {'titulo': 'Tema', 'artista': 'X', 'oyentes': 40},
      ],
    };

    test('si la nube no tiene las funciones (o no hay red) no sale nada', () async {
      expect(await leerComunidad((f, p) async => throw Exception('function not found'), r, compartir: true), isNull);
      expect(await leerComunidad(null, r, compartir: true), isNull);
      expect(await leerComunidad((f, p) async => {'suficiente': false}, r, compartir: false), isNull);
    });

    test('sin elegir compartir solo se lee el top; compartiendo, se suma y se piden tus puestos', () async {
      final llamadas = <String>[];
      Future<dynamic> nube(String f, Map<String, dynamic> p) async {
        llamadas.add(f);
        return switch (f) {
          'resumen_comunidad_top' => top,
          'resumen_comunidad_mis_puestos' => [
              {'artista': 'Bad Bunny', 'top': 5, 'oyentes': 120}
            ],
          _ => {'ok': true},
        };
      }

      final solo = await leerComunidad(nube, r, compartir: false);
      expect(llamadas, ['resumen_comunidad_top']);
      expect(solo!.oyentes, 340);
      expect(solo.artistas.first.nombre, 'Bad Bunny');
      expect(solo.puestos, isEmpty);
      llamadas.clear();
      final con = await leerComunidad(nube, r, compartir: true);
      expect(llamadas, ['resumen_comunidad_top', 'resumen_comunidad_aportar', 'resumen_comunidad_mis_puestos']);
      expect(con!.puestos.first.frase, 'Estás en el 5 % que más escuchó a Bad Bunny');
    });

    test('si falla sumar tu año, el top se ve igual', () async {
      final c = await leerComunidad((f, p) async => f == 'resumen_comunidad_top' ? top : throw Exception('x'), r, compartir: true);
      expect(c, isNotNull);
      expect(c!.puestos, isEmpty);
    });
  });

  group('temporada', () {
    test('diciembre y la primera quincena de enero', () {
      expect(esTemporadaDelResumen(DateTime(2026, 12, 1)), isTrue);
      expect(esTemporadaDelResumen(DateTime(2027, 1, 15)), isTrue);
      expect(esTemporadaDelResumen(DateTime(2027, 1, 16)), isFalse);
      expect(esTemporadaDelResumen(DateTime(2026, 7, 4)), isFalse);
    });

    test('en enero todavía se resume el año que acaba de terminar', () {
      expect(anioDelResumen(DateTime(2027, 1, 5)), 2026);
      expect(anioDelResumen(DateTime(2027, 1, 16)), 2027);
      expect(anioDelResumen(DateTime(2026, 12, 20)), 2026);
    });
  });
}
