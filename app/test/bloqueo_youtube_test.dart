import 'package:caudal/nucleo/bloqueo_youtube.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bloqueoDeYoutube', () {
    test('el frenazo de YouTube («no eres un bot») en inglés, español y por estado', () {
      for (final t in [
        "Exception: LOGIN_REQUIRED: Sign in to confirm you're not a bot",
        'Exception: LOGIN_REQUIRED: Inicia sesión para confirmar que no eres un bot',
        'Exception: LOGIN_REQUIRED: Video no disponible',
        'VideoUnplayableException: Video is unplayable. Reason: Sign in to confirm you’re not a bot',
        'Exception: YouTube contestó 429.',
      ]) {
        expect(bloqueoDeYoutube(t), BloqueoYoutube.bot, reason: t);
      }
    });

    test('la restricción de edad', () {
      for (final t in [
        'Exception: LOGIN_REQUIRED: Sign in to confirm your age',
        'Exception: LOGIN_REQUIRED: Inicia sesión para confirmar tu edad',
        'This video may be inappropriate for some users.',
        'AGE_CHECK_REQUIRED',
      ]) {
        expect(bloqueoDeYoutube(t), BloqueoYoutube.edad, reason: t);
      }
    });

    test('otros fallos NO son bloqueos (antes «page» o «message» culpaban a la cuenta)', () {
      for (final t in [
        'Exception: UNPLAYABLE: Video unavailable',
        'SocketException: Failed host lookup',
        'Could not parse the page message',
        'image too large',
        null,
      ]) {
        expect(bloqueoDeYoutube(t), isNull, reason: '$t');
      }
    });
  });

  test('el aviso nunca menciona cuentas ni iniciar sesión', () {
    for (final b in BloqueoYoutube.values) {
      for (final sigue in [true, false]) {
        final t = avisoBloqueo(b, titulo: 'Canción', sigue: sigue).toLowerCase();
        expect(t, isNot(contains('sesión')));
        expect(t, isNot(contains('cuenta')));
        expect(t, contains('«canción»'));
      }
    }
  });
}
