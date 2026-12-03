/// El tiempo de cada palabra de la letra (para resaltarla palabra a palabra).
///
/// Misma forma que en el escritorio (escritorio/descargador/palabras_letra.py): la letra trae, junto a
/// `lineas` ([[ms, texto], ...]), la clave `palabras`: una lista paralela con, para cada verso, null o
/// `[[desde, hasta], ...]` en ms RELATIVOS al inicio del verso, uno por cada palabra de su texto (separadas
/// por espacios). Relativos, para que sigan valiendo si la letra se corre entera.
///
/// En el teléfono vienen de las letras LRC «mejoradas» (`<mm:ss.xx>` delante de cada palabra). El escritorio
/// además las saca escuchando la canción con su reconocedor local; aquí no hay canal para traerlas.
library;

/// Las palabras de un verso tal como se pintan (separadas por espacios).
List<String> unidadesDe(String texto) => texto.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// Las palabras de una letra si son de ESTA letra: lista paralela a `lineas` (null donde un verso no las
/// tiene), o null si no trae ninguna.
List<List<(int, int)>?>? palabrasDeLetra(Map<String, dynamic>? letra) {
  final pal = letra?['palabras'];
  final lineas = letra?['lineas'];
  if (pal is! List || lineas is! List || pal.isEmpty || pal.length != lineas.length) return null;
  final salida = <List<(int, int)>?>[];
  for (var i = 0; i < pal.length; i++) {
    final l = lineas[i];
    final p = pal[i];
    final texto = l is List && l.length >= 2 ? '${l[1]}' : '';
    salida.add(_pares(p, unidadesDe(texto).length));
  }
  return salida.any((x) => x != null) ? salida : null;
}

List<(int, int)>? _pares(Object? p, int cuantas) {
  if (p is! List || p.isEmpty || p.length != cuantas) return null;
  final salida = <(int, int)>[];
  for (final x in p) {
    if (x is! List || x.length != 2 || x[0] is! num || x[1] is! num) return null;
    salida.add(((x[0] as num).toInt(), (x[1] as num).toInt()));
  }
  return salida;
}

/// De relativos al verso a ms de la canción.
List<(int, int)> absolutas(int ms, List<(int, int)> rel) => [for (final (a, b) in rel) (ms + a, ms + b)];

/// Cuánto del verso se ha cantado (0..1, por letras) en [ms], con los tiempos ABSOLUTOS de sus palabras:
/// lo ya dicho entero, la palabra que suena en proporción a lo que lleva y, entre palabras, quieto.
/// Null si los tiempos no son de este texto.
double? avancePalabras(String texto, List<(int, int)>? palabras, int ms) {
  final us = unidadesDe(texto);
  if (us.isEmpty || palabras == null || palabras.length != us.length) return null;
  final total = us.fold<int>(0, (s, u) => s + u.length) + us.length - 1;
  var hecho = 0.0;
  for (var k = 0; k < us.length; k++) {
    final u = us[k];
    final (a, b) = palabras[k];
    final largo = u.length + (k + 1 < us.length ? 1 : 0);
    if (ms >= b) {
      hecho += largo;
      continue;
    }
    if (ms > a) hecho += u.length * (ms - a) / (b - a < 1 ? 1 : b - a);
    break;
  }
  return (hecho / (total < 1 ? 1 : total)).clamp(0.0, 1.0);
}

/// Hasta cuándo dura un verso: lo de siempre o, si se sabe, hasta su última palabra.
int finConPalabras(int fin, List<(int, int)>? palabras) =>
    palabras == null || palabras.isEmpty || palabras.last.$2 <= fin ? fin : palabras.last.$2;

/// Pasa el avance «por tiempo» (0..1 entre [inicio] y [fin]) a «por palabras» si las hay.
double progresoConPalabras(String texto, List<(int, int)>? palabras, int inicio, int fin, double f) {
  if (palabras == null) return f;
  final ms = inicio + ((fin - inicio) * f).round();
  return avancePalabras(texto, palabras, ms) ?? f;
}

/// Las palabras de un LRC entero, en el mismo orden que `Catalogo.lrcALineas` (una entrada por línea; null
/// donde no hay marcas), o null si el LRC no trae ninguna.
List<List<List<int>>?>? palabrasDeLrc(String? texto) {
  final reVerso = RegExp(r'\[(\d+):(\d+(?:[.:]\d+)?)\]');
  if (texto == null || !_marca.hasMatch(texto)) return null;
  final filas = <(int, List<List<int>>?)>[];
  for (final fila in texto.split(RegExp(r'\r?\n'))) {
    final marcas = reVerso.allMatches(fila).toList();
    for (final m in marcas) {
      // relativas al verso SIN el [offset:] (que corre verso y palabras por igual)
      final ms = ((int.parse(m.group(1)!) * 60 + double.parse(m.group(2)!.replaceAll(':', '.'))) * 1000).round();
      filas.add((ms, deLrcMejorado(fila, ms)));
    }
  }
  // orden estable por tiempo, como lrcALineas (el [offset:] corre todas igual: no cambia el orden)
  final indices = List<int>.generate(filas.length, (i) => i)
    ..sort((a, b) {
      final c = filas[a].$1.compareTo(filas[b].$1);
      return c != 0 ? c : a.compareTo(b);
    });
  final salida = [for (final i in indices) filas[i].$2];
  return salida.any((x) => x != null) ? salida : null;
}

final _marca = RegExp(r'<(\d+):(\d+(?:[.:]\d+)?)>');
final _marcaVerso = RegExp(r'\[\d+:\d+(?:[.:]\d+)?\]');

/// Las palabras de una fila de LRC «mejorado» (`[00:12.00]<00:12.00>Hola <00:12.40>amor <00:13.10>`):
/// `[[desde, hasta], ...]` relativos a [msVerso] para cada palabra de su texto limpio, o null si no trae marcas.
List<List<int>>? deLrcMejorado(String fila, int msVerso) {
  if (!_marca.hasMatch(fila)) return null;
  final cuerpo = fila.replaceAll(_marcaVerso, '');
  final marcas = _marca.allMatches(cuerpo).toList();
  final trozos = <(int, String)>[]; // (ms, texto que sigue a la marca)
  for (var i = 0; i < marcas.length; i++) {
    final m = marcas[i];
    final fin = i + 1 < marcas.length ? marcas[i + 1].start : cuerpo.length;
    final t = ((int.parse(m.group(1)!) * 60 + double.parse(m.group(2)!.replaceAll(':', '.'))) * 1000).toInt();
    trozos.add((t, cuerpo.substring(m.end, fin)));
  }
  final texto = cuerpo.replaceAll(_marca, '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final us = unidadesDe(texto);
  if (us.isEmpty) return null;
  final inicios = <(int, int)>[]; // (posición en el texto, ms)
  final acumulado = StringBuffer();
  for (final (t, tx) in trozos) {
    inicios.add((acumulado.length, t));
    acumulado.write(tx);
  }
  final todo = acumulado.toString();
  if (todo.replaceAll(RegExp(r'\s+'), ' ').trim() != texto) return null;
  final salida = <List<int?>>[];
  var pos = 0;
  for (final u in us) {
    final k = todo.indexOf(u, pos);
    if (k < 0) return null;
    pos = k + u.length;
    int? t0;
    int? t1;
    for (final (p, t) in inicios) {
      if (p <= k) t0 = t0 == null || t > t0 ? t : t0;
      if (p >= pos) t1 = t1 == null || t < t1 ? t : t1;
    }
    salida.add([t0 ?? trozos.first.$1, t1]);
  }
  final ultimo = trozos.last.$1;
  final pares = <List<int>>[];
  for (var k = 0; k < salida.length; k++) {
    final a = salida[k][0]!;
    var b = salida[k][1] ?? (k + 1 < salida.length ? salida[k + 1][0]! : (ultimo > a + 400 ? ultimo : a + 400));
    if (b <= a) b = a + 1;
    pares.add([a - msVerso, b - msVerso]);
  }
  return pares;
}
