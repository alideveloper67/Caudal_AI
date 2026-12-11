/// «Letras compartidas»: lo que viaja cuando compartes unos versos dentro de Caudal.
///
/// Sin nada nuevo en el servidor:
///  * al chat va un mensaje con la canción convertida en [Fragmento] (suena justo desde el verso, y la
///    tarjeta del chat ya enseña el verso) y, en el texto, los versos entre comillas («…») para que se lean
///    enteros aunque pasen de lo que cabe en el fragmento;
///  * a tu historia, el compositor de siempre abierto con la canción, el segundo del verso y el verso como
///    texto (las historias admiten hasta [PaletaHistorias.maxTexto] letras).
library;

import 'coleccion.dart' show Json;
import 'fragmento_chat.dart';
import 'historias.dart' show PaletaHistorias;

class VersoCompartido {
  VersoCompartido._();

  /// Lo que admite el texto de un mensaje de chat (la base corta en 2000).
  static const maxChat = 2000;

  static String _limpio(String v) => v.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Los versos sin vacíos, en una línea cada uno.
  static List<String> limpios(List<String> versos) => [for (final v in versos) if (_limpio(v).isNotEmpty) _limpio(v)];

  /// «verso uno / verso dos» entre comillas latinas, recortado a [maximo] con «…».
  static String entreComillas(List<String> versos, {int maximo = maxChat, String union = '\n'}) {
    final l = limpios(versos);
    if (l.isEmpty) return '';
    final cuerpo = l.join(union);
    if (cuerpo.length + 2 <= maximo) return '«$cuerpo»';
    final cabe = (maximo - 3).clamp(1, cuerpo.length);
    return '«${cuerpo.substring(0, cabe).trimRight()}…»';
  }

  /// El texto del mensaje de chat: los versos entre comillas, cada uno en su línea.
  static String textoChat(List<String> versos) => entreComillas(versos);

  /// El texto de la historia: cabe en [PaletaHistorias.maxTexto] y va en una sola línea.
  static String textoHistoria(List<String> versos) =>
      entreComillas(versos, maximo: PaletaHistorias.maxTexto, union: ' / ');

  /// El segundo donde empieza el primer verso elegido: [tiempos] son los ms de cada línea en la canción
  /// (ya con el ajuste de la persona) y [elegidas] los índices. Null si la letra no tiene tiempos.
  static int? segundoDe(List<int>? tiempos, Iterable<int> elegidas) {
    if (tiempos == null || tiempos.isEmpty || elegidas.isEmpty) return null;
    final i = elegidas.reduce((a, b) => a < b ? a : b);
    if (i < 0 || i >= tiempos.length) return null;
    return (tiempos[i] / 1000).floor().clamp(0, Fragmento.maxInicio);
  }

  /// La canción de la historia: sin fragmento ni dedicatoria (el tramo lo elige el compositor).
  static Json pistaHistoria(Json pista) => Fragmento.pistaLimpia(pista);

  /// La pista que viaja al chat: con tiempos, un fragmento que empieza en el verso; sin ellos, la canción.
  static Json pistaChat(Json pista, List<String> versos, int? segundo) {
    if (segundo == null) return Fragmento.pistaLimpia(pista);
    final total = Fragmento.duracionCancion(pista);
    final inicio = Fragmento.ajustarInicio(segundo, Fragmento.porDefecto, total);
    final l = limpios(versos);
    return Fragmento.conFragmento(pista, Fragmento(inicio: inicio, verso: l.isEmpty ? '' : l.join(' / ')));
  }
}
