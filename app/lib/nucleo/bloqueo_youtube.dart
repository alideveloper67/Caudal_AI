/// Cuando YouTube no deja abrir un video y en su respuesta dice «inicia sesión».
///
/// Escuchar música en Caudal NUNCA pide cuenta. YouTube contesta «Inicia sesión para
/// confirmar que no eres un bot» cuando frena una conexión (suele pasar con los datos
/// móviles, que comparten IP entre muchos teléfonos) y «Inicia sesión para confirmar tu
/// edad» con algunos videoclips. Antes ese texto llegaba tal cual a la pantalla y parecía
/// que Caudal pedía una cuenta de YouTube. Ahora se reconoce aquí, se resuelve sin cuenta
/// (otra identidad anónima, otra subida de la misma canción, la copia descargada) y, si
/// aun así no se puede, se explica sin mencionar ninguna cuenta.
library;

enum BloqueoYoutube {
  /// YouTube frenó esta conexión un rato («confirma que no eres un bot», 429...).
  bot,

  /// Videoclip con restricción de edad: la versión «canción» de YouTube Music no la tiene.
  edad,
}

final _reEdad = RegExp(
  r'confirm your age|age[- ]?restrict|inappropriate for some users|confirma(r)? tu edad|'
  r'restricci[oó]n de edad|AGE_VERIFICATION_REQUIRED|AGE_CHECK_REQUIRED',
  caseSensitive: false,
);

final _reBot = RegExp(
  r"not a bot|no eres un bot|sign in to confirm|confirm you.re not|inicia(r)? sesi[oó]n|"
  r'sign in|log ?in required|LOGIN_REQUIRED|too many requests|status(code)?:? ?429|contest[oó] 429|'
  r'page needs to be reloaded|rate[- ]?limit',
  caseSensitive: false,
);

/// ¿Es [e] uno de esos bloqueos? `null` si es otro fallo (red, video borrado...).
BloqueoYoutube? bloqueoDeYoutube(Object? e) {
  if (e == null) return null;
  final t = '$e';
  if (_reEdad.hasMatch(t)) return BloqueoYoutube.edad;
  if (_reBot.hasMatch(t)) return BloqueoYoutube.bot;
  return null;
}

/// Lo que se le dice a la persona cuando ni así se pudo. Sin hablar de cuentas.
String avisoBloqueo(BloqueoYoutube b, {String titulo = '', bool sigue = true}) {
  final cual = titulo.trim().isEmpty ? 'esta canción' : '«${titulo.trim()}»';
  final luego = sigue ? ' Sigue la siguiente.' : '';
  return switch (b) {
    BloqueoYoutube.bot => 'YouTube está frenando tu conexión un momento y no dejó abrir $cual.$luego',
    BloqueoYoutube.edad => 'YouTube no deja abrir $cual por aquí y no hay otra versión.$luego',
  };
}
