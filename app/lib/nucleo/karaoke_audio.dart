// Las cuentas del karaoke del teléfono. Mismos nombres y reglas que `escritorio/descargador/karaoke_audio.py`
// (VOCES, tono_valido, nivel, nota_de, Puntaje) y que `repartir_palabras` de `escritorio/descargador/ui/escena/letra.py`.
//
// - Voz: casi todas las canciones llevan la voz en el centro del estéreo. En el teléfono la libmpv solo trae
//   `equalizer`, `aresample` y los filtros propios de mpv (`format`, `scaletempo`), así que se hace con ellos
//   (medido con la libmpv de la PC, y comprobado que la de Android 1.1.7 trae FFmpeg 6.0 con `ochl`,
//   `matrix_encoding` y `lfe_mix_level`, y mpv con `out-channels`):
//     1. los dos canales se renombran como «centro» y «centro trasero» (`format=out-channels=fc-bc`);
//     2. `aresample` los pasa a estéreo con la matriz Dolby: un lado queda L−R (lo que NO está en el centro) y
//        el otro L+R (el centro);
//     3. al canal del centro se le quitan los agudos con siete `equalizer` (deja bombo y bajo, quita la voz);
//     4. se renombran como «centro» y «graves» (`fc-lfe`) y `aresample` los junta en los dos altavoces.
//   Sale igual por los dos lados (en el altavoz del teléfono, que mezcla los dos, no se anula nada).
//   No es magia: con la voz abierta o grabada en mono queda algo de voz.
// - Tono: de −6 a +6 semitonos sin cambiar el tempo (velocidad de mpv = factor del tono y `scaletempo` en
//   modo `speed=pitch`, como el modo ensayo).
// - Puntaje: si cantas cuando toca, por el volumen del micrófono (no si afinas). Nada se graba ni se guarda.

import 'dart:math' as math;
import 'dart:typed_data';

/// clave → (nombre, cuánto se quita del centro).
const vocesKaraoke = <String, (String, double)>{
  'original': ('Voz original', 0.0),
  'baja': ('Voz baja', 0.72),
  'sin': ('Sin voz', 1.0),
};

/// Nombres cortos para los botones del teléfono.
const vocesKaraokeCortas = {'original': 'Original', 'baja': 'Voz baja', 'sin': 'Sin voz'};

const tonoKaraokeMax = 6;

String vozValida(String? v) => vocesKaraoke.containsKey(v) ? v! : 'original';

int tonoKaraokeValido(Object? n) {
  if (n is num && n.isFinite) return n.toInt().clamp(-tonoKaraokeMax, tonoKaraokeMax);
  if (n is String) return tonoKaraokeValido(int.tryParse(n.trim()));
  return 0;
}

String textoTonoKaraoke(int n) => n == 0 ? 'Tono 0' : 'Tono ${n > 0 ? '+' : ''}$n';

/// Las bandas que quitan el centro por encima de ~150 Hz (la voz), dejando bombo y bajo.
const _cortesVoz = [300, 600, 1200, 2400, 4800, 9600, 16000];

/// dB que se quitan al centro: «Voz baja» ≈ el 28 % que deja el escritorio; «Sin voz», todo.
double _dbVoz(String voz) => switch (vozValida(voz)) { 'sin' => -30, 'baja' => -12, _ => 0 };

/// La cadena de mpv que baja o quita la voz ('' con la voz original).
String filtroVozTelefono(String voz) {
  final g = _dbVoz(voz);
  if (g == 0) return '';
  final eq = [for (final f in _cortesVoz) 'equalizer=f=$f:t=o:w=1:g=${g.toStringAsFixed(0)}:c=FR'].join(',');
  return 'format=channels=stereo,format=out-channels=fc-bc,'
      'lavfi=[aresample=ochl=stereo:matrix_encoding=dolby,$eq],'
      'format=out-channels=fc-lfe,'
      'lavfi=[aresample=ochl=stereo:lfe_mix_level=1.6:rematrix_volume=2.2]';
}

/// Lo que se le pide al reproductor para una voz y un tono con la canción a [tempo] (su velocidad de antes):
/// (velocidad de mpv, filtros, sin la corrección de tono de mpv).
(double, String, bool) sonidoKaraokeTelefono(String voz, int tono, {double tempo = 1}) {
  final v = filtroVozTelefono(voz);
  final t = tonoKaraokeValido(tono);
  if (t == 0) return (tempo, v, false);
  final p = math.pow(2.0, t / 12.0).toDouble();
  final tono_ = '@karaoketono:scaletempo=scale=${(tempo / p).toStringAsFixed(6)}:speed=pitch';
  return (p, v.isEmpty ? tono_ : '$v,$tono_', true);
}

// ------------------------------------------------------------------ micrófono

const tasaMicrofono = 16000;

/// Volumen (0..1) de un trozo PCM de 16 bits mono (little endian), como `nivel` del escritorio:
/// se mira una muestra de cada dos y se quita la media.
double nivelPcm16(Uint8List pcm) {
  final n = pcm.length ~/ 2;
  if (n == 0) return 0;
  final d = ByteData.sublistView(pcm, 0, n * 2);
  final m = <int>[for (var i = 0; i < n; i += 2) d.getInt16(i * 2, Endian.little)];
  final media = m.fold<int>(0, (a, b) => a + b) / m.length;
  var suma = 0.0;
  for (final x in m) {
    suma += (x - media) * (x - media);
  }
  return math.min(1.0, math.sqrt(suma / m.length) / 32768.0);
}

// ------------------------------------------------------------------ puntaje

const notasKaraoke = [(0.72, '¡Perfecto!', 100), (0.50, '¡Muy bien!', 70), (0.25, 'Bien', 40)];

/// (texto, puntos) de un verso según la parte que se cantó.
(String, int) notaDe(double parte) {
  for (final (minimo, texto, puntos) in notasKaraoke) {
    if (parte >= minimo) return (texto, puntos);
  }
  return ('', 0);
}

/// Si cantas cuando toca. Aprende solo el ruido de fondo (la música que entra por el micrófono).
class PuntajeKaraoke {
  PuntajeKaraoke() {
    empezar();
  }

  static const suelo = 0.006;

  int puntos = 0, combo = 0, mejorCombo = 0, versos = 0;
  double suma = 0, fondo = suelo;
  bool cantando = false;
  Object? _verso;
  double _canto = 0, _total = 0;

  void empezar() {
    puntos = combo = mejorCombo = versos = 0;
    suma = 0;
    fondo = suelo;
    _verso = null;
    _canto = _total = 0;
    cantando = false;
  }

  double umbral() => math.max(suelo, fondo * 1.9);

  /// Un instante: volumen del micrófono, qué verso suena (o null) y si ahora toca cantar.
  /// Devuelve (texto, puntos) al acabar un verso, o null.
  (String, int)? oir(double vol, Object? verso, bool toca, double dt) {
    (String, int)? aviso;
    if (verso != _verso) {
      aviso = _cerrar();
      _verso = verso;
    }
    cantando = vol > umbral();
    if (!toca) {
      // con la música sola se aprende cuánto se cuela por el micrófono
      fondo += (math.max(suelo, math.min(0.2, vol)) - fondo) * math.min(1.0, dt * 1.5);
      return aviso;
    }
    if (verso != null) {
      _total += dt;
      if (cantando) _canto += dt;
    }
    return aviso;
  }

  /// Cierra el verso que estaba a medias (al terminar la canción).
  (String, int)? terminar() {
    final a = _cerrar();
    _verso = null;
    return a;
  }

  (String, int)? _cerrar() {
    final total = _total, canto = _canto;
    _total = _canto = 0;
    if (_verso == null || total < 0.4) return null;
    final parte = math.min(1.0, canto / (total * 0.85)); // entre palabra y palabra se respira
    final (texto, pts) = notaDe(parte);
    versos += 1;
    suma += parte;
    if (pts >= 70) {
      combo += 1;
      mejorCombo = math.max(mejorCombo, combo);
    } else {
      combo = 0;
    }
    puntos += pts > 0 ? pts + math.min(50, math.max(0, combo - 1) * 10) : 0;
    return (texto, pts);
  }

  int porcentaje() => versos == 0 ? 0 : (100 * suma / versos).round();

  int estrellas() {
    final p = porcentaje();
    return p >= 85 ? 5 : p >= 70 ? 4 : p >= 50 ? 3 : p >= 30 ? 2 : 1;
  }

  /// ¿Hay bastante para dar un resultado? (como el escritorio: al menos cuatro versos)
  bool get hayResultado => versos >= 4;
}

/// El nivel que se gana con las estrellas (para la tarjeta del resultado).
String nivelKaraoke(int estrellas) => switch (estrellas) {
      >= 5 => 'Estrella del escenario',
      4 => 'Gran voz',
      3 => 'Vas muy bien',
      2 => 'Calentando la voz',
      _ => 'Sigue practicando',
    };

/// El resultado de una canción cantada.
class ResultadoKaraoke {
  const ResultadoKaraoke({required this.estrellas, required this.puntos, required this.porcentaje,
      required this.mejorRacha, this.titulo = '', this.artista = ''});
  final int estrellas, puntos, porcentaje, mejorRacha;
  final String titulo, artista;

  String get nivel => nivelKaraoke(estrellas);

  factory ResultadoKaraoke.de(PuntajeKaraoke p, {String titulo = '', String artista = ''}) => ResultadoKaraoke(
      estrellas: p.estrellas(), puntos: p.puntos, porcentaje: p.porcentaje(), mejorRacha: p.mejorCombo,
      titulo: titulo, artista: artista);
}

// ------------------------------------------------------------------ palabras

const cantoPorDefecto = 1800;

final _letra = RegExp(r'\p{L}', unicode: true);

/// Peso para repartir el tiempo: letras de la palabra (como `isalpha`), mínimo 1.
int _pesoPalabra(String w) => math.max(1, _letra.allMatches(w).length);

/// Cada palabra con el ms en que aparece: la primera en [inicio] y el resto reparte [canto] (1800 si falta)
/// en proporción a las letras de las palabras anteriores.
List<(String, int)> repartirPalabras(String texto, int inicio, [int? canto]) {
  final palabras = texto.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (palabras.isEmpty) return const [];
  final c = canto != null && canto > 0 ? canto : cantoPorDefecto;
  final pesos = [for (final w in palabras) _pesoPalabra(w)];
  final total = pesos.fold<int>(0, (a, b) => a + b);
  final salida = <(String, int)>[];
  var acumulado = 0;
  for (var i = 0; i < palabras.length; i++) {
    salida.add((palabras[i], inicio + (c * acumulado / total).floor()));
    acumulado += pesos[i];
  }
  return salida;
}

/// (desde, hasta) de cada palabra de un verso que va de [inicio] a [fin]: los tiempos reales si la letra
/// los trae ([reales], absolutos y de este mismo texto); si no, repartidos por letras.
List<(int, int)> tiemposDePalabras(String texto, int inicio, int fin, {List<(int, int)>? reales}) {
  final rep = repartirPalabras(texto, inicio, fin - inicio);
  if (reales != null && reales.length == rep.length) {
    return [for (var i = 0; i < reales.length; i++) (reales[i].$1, math.max(reales[i].$1 + 60, i + 1 < reales.length ? reales[i + 1].$1 : math.max(reales[i].$2, fin)))];
  }
  return [
    for (var i = 0; i < rep.length; i++) (rep[i].$2, math.max(rep[i].$2 + 60, i + 1 < rep.length ? rep[i + 1].$2 : fin)),
  ];
}
