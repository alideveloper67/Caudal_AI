import 'package:caudal/reproduccion/audio_youtube_web.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la dirección del sonido va a /api/audio con el formato', () {
    expect(urlAudioWeb('dQw4w9WgXcQ', 'opus'), '/api/audio?v=dQw4w9WgXcQ&f=opus');
    expect(urlAudioWeb('a-b_c', 'aac'), '/api/audio?v=a-b_c&f=aac');
  });

  test('Opus solo donde el navegador lo asegura y nunca en Safari', () {
    expect(formatoAudioWeb(apple: false, opus: 'probably'), 'opus');
    expect(formatoAudioWeb(apple: false, opus: 'maybe'), 'aac');
    expect(formatoAudioWeb(apple: false, opus: ''), 'aac');
    expect(formatoAudioWeb(apple: true, opus: 'probably'), 'aac');
  });

  group('qué hacer cuando el <audio> falla', () {
    test('a mitad de canción se retoma donde iba', () {
      for (final c in [2, 3, 4]) {
        expect(decidirFallo(codigo: c, sono: true, reintentos: 0), AccionFallo.reintentar);
      }
    });
    test('al empezar: un corte de red se reintenta una vez', () {
      expect(decidirFallo(codigo: 2, sono: false, reintentos: 0), AccionFallo.reintentar);
      expect(decidirFallo(codigo: 2, sono: false, reintentos: 1), AccionFallo.aIframe);
    });
    test('al empezar, si el servidor no da la canción, va al reproductor de YouTube', () {
      expect(decidirFallo(codigo: 4, sono: false, reintentos: 0), AccionFallo.aIframe);
      expect(decidirFallo(codigo: 1, sono: false, reintentos: 0), AccionFallo.aIframe);
    });
    test('tras varios reintentos no se insiste: reproductor de YouTube', () {
      expect(decidirFallo(codigo: 2, sono: true, reintentos: maxReintentos), AccionFallo.aIframe);
    });
    test('las esperas crecen', () {
      expect(esperaReintento(0) < esperaReintento(1), isTrue);
      expect(esperaReintento(1) < esperaReintento(2), isTrue);
      expect(esperaReintento(9), esperaReintento(2));
    });
  });

  test('el fusible: tras un fallo del servidor, 10 min sin pedirle', () {
    var ahora = DateTime(2026, 12, 9, 20);
    final f = FusibleAudio(reloj: () => ahora);
    expect(f.abierto, isFalse);
    f.saltar();
    expect(f.abierto, isTrue);
    ahora = ahora.add(const Duration(minutes: 9));
    expect(f.abierto, isTrue);
    ahora = ahora.add(const Duration(minutes: 2));
    expect(f.abierto, isFalse);
    f.saltar();
    f.bien();
    expect(f.abierto, isFalse);
  });

  test('fallo del servidor o de la canción', () {
    expect(falloDelServidor(451), isFalse); // de pago, privado, con edad
    expect(falloDelServidor(400), isFalse);
    expect(falloDelServidor(502), isTrue);
    expect(falloDelServidor(403), isTrue);
    expect(falloDelServidor(null), isTrue); // sin respuesta
  });

  test('id de una fuente web', () {
    expect(idDeFuenteWeb('yt:dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(idDeFuenteWeb('https://x/y.mp3'), '');
    expect(idDeFuenteWeb('web:123'), '');
  });
}
