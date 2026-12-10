import 'package:caudal/ui/imagen_candidatos_web.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('primero la original y luego por el servidor', () {
    const u = 'https://yt3.googleusercontent.com/abc=w300-h300-l90-rj';
    expect(candidatosImagen(u), [u, porServidor(u)]);
  });

  test('un sitio que ya falló va primero por el servidor', () {
    const u = 'https://yt3.googleusercontent.com/abc=w300';
    expect(candidatosImagen(u, hostDificil: true).first, porServidor(u));
    expect(candidatosImagen(u, hostDificil: true), contains(u));
  });

  test('http:// se pide por https (la página es https)', () {
    final c = candidatosImagen('http://i1.sndcdn.com/a-t500x500.jpg');
    expect(c.first, 'https://i1.sndcdn.com/a-t500x500.jpg');
    expect(c.any((x) => x.startsWith('http://')), isFalse);
  });

  test('miniaturas de YouTube: si la grande no existe, hqdefault', () {
    final c = candidatosImagen('https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg');
    expect(c.first, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg');
    expect(c, contains('https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'));
    expect(c.indexOf('https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'),
        lessThan(c.indexOf(porServidor('https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'))));
    final w = miniaturasYoutube('https://i.ytimg.com/vi_webp/dQw4w9WgXcQ/sddefault.webp');
    expect(w.first, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/sddefault.jpg');
    expect(miniaturasYoutube('https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'),
        isNot(contains('https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg')));
  });

  test('carátulas de Audius: sus espejos', () {
    const u = 'https://v.monophonic.digital/content/baeaaaiqseb7/480x480.jpg';
    final c = candidatosImagen(u);
    expect(c, contains('https://audius-content-13.figment.io/content/baeaaaiqseb7/480x480.jpg'));
    expect(espejosDe('https://audius-content-13.figment.io/content/baeaaaiqseb7/480x480.jpg'),
        isNot(contains('https://audius-content-13.figment.io/content/baeaaaiqseb7/480x480.jpg')));
    expect(espejosDe('https://otra.com/foto.jpg'), isEmpty);
  });

  test('las alternativas apuntadas (espejos de la API) van antes que las de reserva', () {
    const u = 'https://cn0.mainnet.audiusindex.org/content/baeX/480x480.jpg';
    AlternativasImagen.apuntar(u, ['https://espejo.ejemplo/content/baeX/480x480.jpg', u, '']);
    final c = candidatosImagen(u);
    expect(c.indexOf('https://espejo.ejemplo/content/baeX/480x480.jpg'),
        lessThan(c.indexOf('https://audius-content-13.figment.io/content/baeX/480x480.jpg')));
    expect(c.where((x) => x == u).length, 1);
  });

  test('sin repetidos ni servidor para lo que no es de internet', () {
    expect(candidatosImagen('assets/logo.png'), ['assets/logo.png']);
    expect(sirvePorServidor('https://127.0.0.1/x.jpg'), isFalse);
    expect(sirvePorServidor('https://localhost/x.jpg'), isFalse);
    expect(sirvePorServidor('https://i.ytimg.com/vi/x/hq.jpg'), isTrue);
    final c = candidatosImagen('https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg');
    expect(c.toSet().length, c.length);
  });

  test('porServidor codifica la dirección', () {
    expect(porServidor('https://a.com/x?y=1&z=2'), '/api/imagen?u=https%3A%2F%2Fa.com%2Fx%3Fy%3D1%26z%3D2');
  });
}
