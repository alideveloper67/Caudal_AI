// Del set a una historia: en el tramo de 15 s elegido manda la canción que más se oye, desde el punto
// donde empieza a oírse; las del teléfono (sin video_id) no sirven para otros teléfonos.
import 'package:caudal/nucleo/set_grabado.dart';
import 'package:caudal/nucleo/set_historia.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _pista(int i, {bool enLinea = true}) => {
      'tipo': 'pista', 'clave': enLinea ? 'yt:id$i' : 'local:$i', if (enLinea) 'video_id': 'id$i',
      'titulo': 'Canción $i', 'artista': 'Artista $i', 'duracion': 240, 'miniatura': 'https://x/$i.jpg',
    };

/// A suena desde el 0 (pos 30); a los 40 s entra B (pos 60) y el crossfader pasa de A a B entre 44 y 46 s.
SetGrabado _set({bool bEnLinea = true}) => SetGrabado(
      creado: DateTime(2026, 12, 5),
      duracion: 90,
      pistas: [
        PistaSet(id: 0, pista: _pista(1), duracion: 240),
        PistaSet(id: 1, pista: _pista(2, enLinea: bEnLinea), duracion: 240),
      ],
      eventos: const [
        EventoSet(0, 'carga', plato: 'a', datos: {'pista': 0}),
        EventoSet(0, 'carga', plato: 'b', datos: {'pista': 1}),
        EventoSet(0, 'volumen', plato: 'a', datos: {'g': 0.75}),
        EventoSet(0, 'volumen', plato: 'b', datos: {'g': 0}),
        EventoSet(0, 'play', plato: 'a', datos: {'pos': 30.0}),
        EventoSet(40, 'play', plato: 'b', datos: {'pos': 60.0}),
        EventoSet(44, 'volumen', plato: 'b', datos: {'g': 0.5}),
        EventoSet(46, 'volumen', plato: 'a', datos: {'g': 0}),
        EventoSet(46, 'volumen', plato: 'b', datos: {'g': 0.75}),
        EventoSet(90, 'fin'),
      ],
    );

void main() {
  test('el tramo sugerido: 3 s antes de que entre la segunda canción', () {
    expect(tramoSugerido(_set()), closeTo(41, 1e-9));
  });

  test('en un tramo de A sola, A desde donde iba', () {
    final c = candidatasHistoria(_set(), 10);
    expect(c.single.pista.titulo, 'Canción 1');
    expect(c.single.inicio, 40);
    expect(c.single.seOye, closeTo(15, 0.11));
  });

  test('en la mezcla manda la que más se oye y empieza donde empieza a oírse', () {
    final c = candidatasHistoria(_set(), 41); // 41–56: A hasta 46 (5 s), B desde 44 (12 s)
    expect(c.first.pista.titulo, 'Canción 2');
    expect(c.first.seOye, closeTo(12, 0.15));
    expect(c.first.inicio, 64, reason: 'B empezó en 60 a los 40 s: a los 44 va por 64');
    expect(c[1].pista.titulo, 'Canción 1');
    final e = elegidaHistoria(c)!;
    expect(e.pistaHistoria['video_id'], 'id2');
    expect(e.pistaHistoria['duracion'], 240);
    expect(textoHistoriaSet.length, lessThanOrEqualTo(80));
  });

  test('si la que más se oye es del teléfono, va la siguiente que esté en el buscador; si no hay, nada', () {
    final c = candidatasHistoria(_set(bEnLinea: false), 41);
    expect(c.first.enLinea, isFalse);
    expect(elegidaHistoria(c)!.pista.titulo, 'Canción 1');
    final soloB = candidatasHistoria(_set(bEnLinea: false), 60);
    expect(elegidaHistoria(soloB), isNull);
    expect(candidatasHistoria(_set(), 200), isEmpty, reason: 'fuera del set no suena nada');
  });
}
