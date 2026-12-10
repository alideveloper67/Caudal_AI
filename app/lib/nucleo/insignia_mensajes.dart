/// La insignia roja del botón de mensajes de Inicio: cuántos mensajes hay sin leer.
///
/// La regla es la misma que la del escritorio (escritorio/descargador/insignia_mensajes.py):
///   * 0 o menos: no se enseña (null),
///   * de 1 a 99: el número,
///   * 100 o más: «+99».
String? textoInsignia(int sinLeer) {
  if (sinLeer <= 0) return null;
  if (sinLeer >= 100) return '+99';
  return '$sinLeer';
}

/// Lo que dice el lector de pantalla: «Mensajes», «Mensajes, 1 sin leer», «Mensajes, más de 99 sin leer».
String descripcionInsignia(int sinLeer) {
  if (sinLeer <= 0) return 'Mensajes';
  if (sinLeer >= 100) return 'Mensajes, más de 99 sin leer';
  return 'Mensajes, $sinLeer sin leer';
}

/// Suma lo sin leer de los chats privados y de los grupos. Un número que no se pudo saber (null) no
/// cuenta; los negativos tampoco.
int totalSinLeer(int? chats, int? grupos) => (chats ?? 0).clamp(0, 1 << 30) + (grupos ?? 0).clamp(0, 1 << 30);
