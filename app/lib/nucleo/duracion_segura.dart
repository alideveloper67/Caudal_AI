// La duración de una canción puede llegar como número (215), como texto de número («215», como la
// mandan los grupos y «Escuchando ahora») o como «m:ss». Leerla con `as num?` rompía la pantalla de
// la lista y la carga de la canción (TypeError en la 2.11.0). Todo lo que lea `duracion` de una
// pista que pudo venir de fuera usa esto.

/// Segundos de una duración en cualquiera de sus formas; 0 si no se entiende.
int segundosDe(Object? v) {
  if (v is num) return v.isFinite ? v.toInt() : 0;
  final t = '${v ?? ''}'.trim();
  if (t.isEmpty) return 0;
  final n = num.tryParse(t);
  if (n != null) return n.isFinite ? n.toInt() : 0;
  var total = 0;
  final partes = t.split(':');
  if (partes.length > 3) return 0;
  for (final parte in partes) {
    final x = int.tryParse(parte.trim());
    if (x == null || x < 0) return 0;
    total = total * 60 + x;
  }
  return total;
}

/// Lo mismo con decimales (para el DJ y los platos).
double segundosDeDouble(Object? v) {
  if (v is num) return v.isFinite ? v.toDouble() : 0;
  final n = num.tryParse('${v ?? ''}'.trim());
  if (n != null) return n.isFinite ? n.toDouble() : 0;
  return segundosDe(v).toDouble();
}

/// La pista con `duracion` como número (si venía como texto). Devuelve la misma si ya estaba bien.
Map<String, dynamic> conDuracionNumerica(Map<String, dynamic> p) {
  final d = p['duracion'];
  if (d == null || d is num) return p;
  return {...p, 'duracion': segundosDe(d)};
}
