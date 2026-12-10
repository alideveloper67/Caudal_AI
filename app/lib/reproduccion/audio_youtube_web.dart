// Las decisiones del sonido de YouTube en la versión web, sin nada del navegador
// (para poder probarlas): jugador_web.dart las usa con el <audio> de verdad.
//
// En la web, las canciones de YouTube suenan con un <audio> que pide el sonido a
// /api/audio (netlify/functions/audio.mjs). A diferencia del reproductor oficial
// incrustado (un iframe), ese <audio> sigue sonando con el teléfono bloqueado y
// lleva sus controles a la pantalla de bloqueo. El iframe queda de respaldo: si
// /api/audio no puede con una canción, esa canción suena como antes.

/// La dirección del sonido de un video en la función de Netlify.
String urlAudioWeb(String videoId, String formato) =>
    '/api/audio?v=${Uri.encodeQueryComponent(videoId)}&f=$formato';

/// Qué pista pedir: Opus (mejor sonido) solo donde el navegador lo asegura; en
/// Safari (iPhone, iPad, Mac) siempre AAC/m4a, que abre sin sorpresas.
String formatoAudioWeb({required bool apple, required String opus}) =>
    !apple && opus == 'probably' ? 'opus' : 'aac';

enum AccionFallo {
  /// Se vuelve a pedir el mismo sonido (enlace nuevo en el servidor) donde iba.
  reintentar,

  /// Esta canción pasa al reproductor oficial de YouTube, en el mismo punto.
  aIframe,
}

/// Qué hacer cuando el `<audio>` de una canción de YouTube falla.
///
/// [codigo]: el de `MediaError` (1 abortado, 2 red, 3 dañado, 4 no se pudo abrir:
/// es lo que da un 451/502 del servidor). [sono]: ya había sonado algo de esta
/// canción. [reintentos]: los que lleva esta canción.
AccionFallo decidirFallo({required int codigo, required bool sono, required int reintentos}) {
  if (reintentos >= maxReintentos) return AccionFallo.aIframe;
  // a mitad de canción un corte de red o un trozo que llegó mal: se sigue donde iba
  if (sono && (codigo == 2 || codigo == 3 || codigo == 4)) return AccionFallo.reintentar;
  // al empezar, un corte de red puede ser pasajero: una vez más
  if (!sono && codigo == 2 && reintentos == 0) return AccionFallo.reintentar;
  return AccionFallo.aIframe;
}

const maxReintentos = 3;

/// La espera antes de cada reintento (crece para no insistir en una red caída).
Duration esperaReintento(int reintentos) =>
    Duration(milliseconds: const [400, 1500, 4000][reintentos.clamp(0, 2)]);

/// Si /api/audio no contesta como debe (Netlify caído, YouTube frenando al
/// servidor), se deja de intentar un rato: las canciones van directo al iframe
/// en vez de esperar a fallar una por una.
class FusibleAudio {
  FusibleAudio({DateTime Function()? reloj, this.pausa = const Duration(minutes: 10)})
      : _reloj = reloj ?? DateTime.now;

  final DateTime Function() _reloj;
  final Duration pausa;
  DateTime? _hasta;

  bool get abierto {
    final h = _hasta;
    return h != null && _reloj().isBefore(h);
  }

  /// El servidor falló (no la canción): un rato sin usarlo.
  void saltar() => _hasta = _reloj().add(pausa);

  /// Sonó bien: se olvida cualquier fallo anterior.
  void bien() => _hasta = null;
}

/// ¿El fallo de /api/audio es del servidor (se salta el fusible) o solo de esa
/// canción? 451: YouTube no da pistas de ese video sin cuenta (de pago, privado,
/// con edad); 400: id no válido. Lo demás (403, 5xx, sin respuesta) es del servidor.
bool falloDelServidor(int? estado) => estado != 451 && estado != 400 && estado != 416;

/// Un video de YouTube del reproductor web (`yt:<id>`), o '' si no lo es.
String idDeFuenteWeb(String url) => url.startsWith('yt:') ? url.substring(3) : '';
