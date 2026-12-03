import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext, IconData;

import 'coleccion.dart' show Json;

/// Una acción extra de la barra de selección que pone la pantalla de donde se eligió
/// (por ejemplo «Quitar de la lista» o «Borrar del teléfono»).
class AccionSel {
  const AccionSel(this.icono, this.etiqueta, this.hacer, {this.peligro = false});

  final IconData icono;
  final String etiqueta;
  final bool peligro;

  /// Hace la acción con lo elegido; devuelve `true` si ocurrió (y entonces la selección termina).
  final Future<bool> Function(BuildContext context, List<Json> pistas) hacer;
}

/// Lo que una pantalla sabe de su lista y la barra necesita: qué canciones se ven (para «Todas»)
/// y qué acciones propias ofrece.
class ListaSeleccionable {
  const ListaSeleccionable({required this.visibles, this.extras = const [], this.reordenar, this.todasEnOrden,
      this.listaPropia});

  final List<Json> Function() visibles;
  final List<AccionSel> extras;

  /// «Ordenar» de la barra: recibe la pantalla entera ya ordenada. En una lista tuya el orden se
  /// guarda; en las demás solo cambia lo que se ve. Null: esta pantalla no se ordena.
  final Future<void> Function(List<Json> nueva)? reordenar;

  /// Todas las canciones de la pantalla en su orden, sin filtrar (por defecto, [visibles]).
  final List<Json> Function()? todasEnOrden;

  /// La lista tuya de donde se eligió: habilita «Mover a otra lista».
  final int? listaPropia;
}

/// El modo selección de toda la app: se entra manteniendo pulsada una canción, cada toque
/// marca o desmarca, y la barra de abajo actúa sobre [elegidas]. Vive en `Servicios`, así que
/// funciona igual en Biblioteca, listas, búsqueda y descargas.
class SeleccionPistas extends ChangeNotifier {
  final Map<String, Json> _marcadas = {};
  ListaSeleccionable? _lista;
  bool _activa = false;

  bool get activa => _activa;
  int get cuenta => _marcadas.length;
  ListaSeleccionable? get lista => _lista;

  /// Las canciones marcadas, en el orden en que se fueron marcando.
  List<Json> get elegidas => List.unmodifiable(_marcadas.values);

  /// Con qué se reconoce una canción: la misma aunque venga de otra pantalla.
  static String clave(Json p) {
    for (final k in const ['clave', 'video_id', 'archivo']) {
      final v = '${p[k] ?? ''}';
      if (v.isNotEmpty) return v;
    }
    return '${p['titulo'] ?? ''}|${p['artista'] ?? ''}';
  }

  bool esta(Json p) => _marcadas.containsKey(clave(p));

  /// Empieza a elegir con [p] ya marcada. [lista] es la pantalla de origen (da «Todas» y sus extras).
  void entrar(Json p, {ListaSeleccionable? lista}) {
    _activa = true;
    _lista = lista;
    _marcadas[clave(p)] = p;
    notifyListeners();
  }

  /// Marca o desmarca. Al desmarcar la última, el modo termina solo.
  void alternar(Json p) {
    final k = clave(p);
    if (_marcadas.remove(k) == null) {
      _marcadas[k] = p;
    }
    if (_marcadas.isEmpty) {
      salir();
      return;
    }
    notifyListeners();
  }

  /// Marca todas las canciones de la pantalla de origen (o quita todas si ya lo estaban).
  void todas() {
    final v = _lista?.visibles() ?? const <Json>[];
    if (v.isEmpty) return;
    final todasMarcadas = v.every(esta);
    if (todasMarcadas) {
      for (final p in v) {
        _marcadas.remove(clave(p));
      }
      if (_marcadas.isEmpty) return salir();
    } else {
      for (final p in v) {
        _marcadas.putIfAbsent(clave(p), () => p);
      }
    }
    notifyListeners();
  }

  bool get estanTodas {
    final v = _lista?.visibles() ?? const <Json>[];
    return v.isNotEmpty && v.every(esta);
  }

  void salir() {
    if (!_activa && _marcadas.isEmpty) return;
    _activa = false;
    _marcadas.clear();
    _lista = null;
    notifyListeners();
  }

  /// La pantalla de origen se cerró: si la selección era suya, termina con ella.
  void salirSiEs(ListaSeleccionable? lista) {
    if (lista != null && identical(_lista, lista)) salir();
  }
}
