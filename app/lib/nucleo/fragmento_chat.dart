import 'dart:math' as math;

import 'catalogo.dart';
import 'coleccion.dart' show Json;
import 'dedicatorias.dart';

/// Un FRAGMENTO de canción en el chat: «escucha esto desde el coro». Viaja como un mensaje con canción
/// (`pista`) que lleva dentro la clave `fragmento` con el segundo donde empieza, cuánto dura (hasta 30 s)
/// y, si la canción tiene letra sincronizada, el verso con el que empieza. No hace falta nada nuevo en el
/// servidor: las versiones de antes ven una canción normal (la clave de más se ignora) y la tocan entera.
class Fragmento {
  const Fragmento({required this.inicio, this.duracion = porDefecto, this.verso = ''});

  /// La clave dentro de la pista del mensaje.
  static const clave = 'fragmento';

  static const minimo = 5;
  static const maximo = 30;
  static const porDefecto = 15;

  /// Hasta dónde se puede elegir el inicio (1 hora: sesiones y mezclas largas).
  static const maxInicio = 3600;

  /// Letras que admite el verso que acompaña a la tarjeta.
  static const maxVerso = 160;

  /// Las duraciones que se ofrecen en el selector.
  static const duraciones = [10, 15, 20, 30];

  /// Segundo de la canción donde empieza.
  final int inicio;

  /// Segundos que suena (entre [minimo] y [maximo]).
  final int duracion;

  /// La línea de la letra con la que empieza (vacía si no hay letra sincronizada).
  final String verso;

  int get fin => inicio + duracion;

  static int _entero(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}'.trim()) ?? 0;

  static int inicioValido(Object? v) => _entero(v).clamp(0, maxInicio);

  static int duracionValida(Object? v) {
    final n = _entero(v);
    return n <= 0 ? porDefecto : n.clamp(minimo, maximo);
  }

  static String versoValido(Object? v) {
    final t = '${v ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= maxVerso ? t : '${t.substring(0, maxVerso - 1).trimRight()}…';
  }

  /// Nulo si la pista no trae un fragmento (o si es una dedicatoria: esas mandan su propia tarjeta).
  static Fragmento? de(Json? pista) {
    final d = pista?[clave];
    if (d is! Map || Dedicatoria.esDedicatoria(pista)) return null;
    return Fragmento(inicio: inicioValido(d['inicio']), duracion: duracionValida(d['duracion']), verso: versoValido(d['verso']));
  }

  static bool esFragmento(Json? pista) => de(pista) != null;

  Map<String, Object?> aJson() => {'inicio': inicio, 'duracion': duracion, if (verso.isNotEmpty) 'verso': verso};

  /// La pista lista para mandar por el chat, con el fragmento dentro (sin dedicatoria ni otro fragmento).
  static Json conFragmento(Json pista, Fragmento f) => {
        ...pistaLimpia(pista),
        clave: Fragmento(inicio: inicioValido(f.inicio), duracion: duracionValida(f.duracion), verso: versoValido(f.verso))
            .aJson(),
      };

  /// La misma canción sin el fragmento: lo que se guarda en listas o se manda a otro lado.
  static Json pistaLimpia(Json pista) => {
        for (final e in Dedicatoria.pistaLimpia(pista).entries)
          if (e.key != clave) e.key: e.value,
      };

  /// Solo canciones que suenan en línea (un archivo del teléfono no le sirve a nadie más).
  static bool sePuedeMandar(Json? pista) => pista != null && '${pista['video_id'] ?? ''}'.isNotEmpty;

  /// 0:45, 1:05, 1:02:03.
  static String tiempo(int segundos) {
    final s = math.max(0, segundos);
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, r = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$r' : '$m:$r';
  }

  /// «0:45 – 1:00».
  String get tramo => '${tiempo(inicio)} – ${tiempo(fin)}';

  /// «🎵 Fragmento · Título (0:45)»: la vista previa en la lista de chats.
  static String vistaPrevia(Json pista) {
    final f = de(pista);
    final t = '${pista['titulo'] ?? ''}'.trim();
    final cuando = f == null ? '' : ' (${tiempo(f.inicio)})';
    return t.isEmpty ? '🎵 Un fragmento$cuando' : '🎵 Fragmento · $t$cuando';
  }

  /// Lo que dura la canción en segundos (0 si no se sabe).
  static int duracionCancion(Json? pista) => Catalogo.segundos(pista?['duracion']);

  /// El inicio que cabe en la canción: si dura [total] segundos, el tramo entero debe caber dentro.
  static int ajustarInicio(int inicio, int duracion, int total) {
    final i = inicio.clamp(0, maxInicio);
    if (total <= 0) return i;
    return i.clamp(0, math.max(0, total - duracion));
  }

  /// La línea de letra que suena en [segundo] (la última que empezó), o '' si no hay.
  /// [lineas] son (ms, texto) como las de letras_cache.dart; [desfaseMs] el ajuste de la persona.
  static String versoEn(List<(int, String)> lineas, int segundo, {int desfaseMs = 0}) {
    final ms = segundo * 1000 + desfaseMs; // como en la letra: lo que suena + el ajuste de la persona
    var verso = '';
    for (final (t, texto) in lineas) {
      if (t > ms + 400) break; // un respiro: si el verso entra justo en ese segundo, cuenta
      if (texto.trim().isNotEmpty) verso = texto.trim();
    }
    return versoValido(verso);
  }

  /// Los versos que se pueden tocar para fijar el inicio: (segundo, texto), sin vacíos ni repetidos seguidos.
  static List<(int, String)> versosTocables(List<(int, String)> lineas, {int desfaseMs = 0}) {
    final r = <(int, String)>[];
    for (final (t, texto) in lineas) {
      final limpio = texto.trim();
      if (limpio.isEmpty) continue;
      if (r.isNotEmpty && r.last.$2 == limpio) continue;
      r.add((math.max(0, ((t - desfaseMs) / 1000).floor()), versoValido(limpio)));
    }
    return r;
  }

  /// Una forma de onda de adorno, siempre la misma para la misma canción (no hace falta analizar el
  /// audio: es la «huella» del selector). [n] barras entre 0.18 y 1.
  static List<double> formaDeOnda(String semilla, int n) {
    var h = 2166136261;
    for (final c in semilla.codeUnits) {
      h = ((h ^ c) * 16777619) & 0xFFFFFFFF;
    }
    final azar = math.Random(h);
    final r = <double>[];
    var previo = 0.5;
    for (var i = 0; i < n; i++) {
      // curva suave: estrofas más bajas, coros más altos, con su temblor
      final ola = 0.55 + 0.3 * math.sin(i / n * math.pi * 3 + (h % 7));
      previo = (previo * 0.45 + (ola + (azar.nextDouble() - 0.5) * 0.5) * 0.55).clamp(0.18, 1.0);
      r.add(previo);
    }
    return r;
  }
}
