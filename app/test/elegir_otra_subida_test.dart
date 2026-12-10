// Si YouTube no deja reproducir un video, suena otra subida de LA MISMA canción, nunca otra.
//
// Caso real (09/12): «bastion de lagrimas» → «Solitario - Bastión de lágrimas» (CKsRImLiLIA) está
// restringido por edad; la búsqueda de otra subida tomaba el primer resultado y sonaba otra canción
// («Don't Touch My Hair» de Solange) con la portada y el título de la elegida. Respuestas guardadas
// en test/datos/bastion_de_lagrimas.json (las usa también escritorio/pruebas/test_video_alterno.py).

import 'dart:convert';
import 'dart:io';

import 'package:caudal/nucleo/elegir_letra.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _p(String vid, String titulo, String artista, {num dur = 200}) => {
      'tipo': 'pista', 'video_id': vid, 'titulo': titulo, 'artista': artista,
      'artistas': [{'nombre': artista, 'id': ''}], 'duracion': dur,
    };

void main() {
  final datos = jsonDecode(File('test/datos/bastion_de_lagrimas.json').readAsStringSync()) as Map<String, dynamic>;
  final elegida = Map<String, dynamic>.from(datos['elegida'] as Map);
  List<Map<String, dynamic>> lista(String k) =>
      [for (final x in datos[k] as List) Map<String, dynamic>.from(x as Map)];

  group('Bastión de lágrimas (CKsRImLiLIA, restringido por edad)', () {
    test('ninguna canción de YouTube Music es la misma: no se toma la primera', () {
      expect(ElegirLetra.otraSubida(elegida, lista('canciones_consulta_vieja'), 'CKsRImLiLIA'), isNull);
      expect(ElegirLetra.otraSubida(elegida, lista('canciones'), 'CKsRImLiLIA'), isNull);
    });

    test('suena otra subida de la misma canción, buscada sin repetir el artista', () async {
      final pedidos = <String>[];
      final otro = await ElegirLetra.buscarOtraSubida(elegida, 'CKsRImLiLIA', (texto, filtro) async {
        pedidos.add('$filtro:$texto');
        return lista(filtro);
      });
      expect(pedidos, ['canciones:${datos['consulta']}', 'videos:${datos['consulta']}']);
      expect(otro, '7MpnxGT13-M'); // «Solitario - Bastión de lágrimas (Letra)», 170 s
    });

    test('descarta la instrumental y otras canciones del mismo artista', () {
      final v = {for (final k in ['videos', 'videos_consulta_vieja']) for (final x in lista(k)) x['video_id']: x};
      expect(ElegirLetra.mismaCancion(elegida, v['JPvPwGnZcbQ']!), isFalse); // instrumental
      expect(ElegirLetra.mismaCancion(elegida, v['m8MgU6ZHauU']!), isFalse); // «Doble temporal»
      expect(ElegirLetra.mismaCancion(elegida, v['bH_daOiSlt8']!), isFalse); // «Lágrimas en mi cuaderno»
      expect(ElegirLetra.mismaCancion(elegida, v['9gIPiY-zwjA']!), isTrue); // «... | Letra | AEO»
    });
  });

  test('la versión «canción» de la misma, aunque el video dure algo más', () async {
    final pista = _p('MALO', 'Mon Laferte - Préndele Fuego (Video Oficial)', 'Mon Laferte', dur: 230);
    final otro = await ElegirLetra.buscarOtraSubida(pista, 'MALO', (texto, filtro) async => filtro == 'canciones'
        ? [_p('OTRA', 'Tu Falta de Querer', 'Mon Laferte'), _p('BUENO', 'Préndele Fuego', 'Mon Laferte', dur: 201)]
        : <Map<String, dynamic>>[]);
    expect(otro, 'BUENO');
  });

  test('sin otra subida de la misma canción no suena nada distinto', () async {
    final pista = _p('MALO', 'Préndele Fuego', 'Mon Laferte');
    expect(
        await ElegirLetra.buscarOtraSubida(pista, 'MALO', (t, f) async => [
              _p('MALO', 'Préndele Fuego', 'Mon Laferte'),
              _p('OTRA', 'Tu Falta de Querer', 'Mon Laferte'),
              _p('OTRO', 'Préndele Fuego', 'Banda X'),
              _p('VIVO', 'Préndele Fuego (En Vivo)', 'Mon Laferte'),
            ]),
        isNull);
    // si la búsqueda falla, tampoco
    expect(await ElegirLetra.buscarOtraSubida(pista, 'MALO', (t, f) async => throw Exception('sin red')), isNull);
  });
}
