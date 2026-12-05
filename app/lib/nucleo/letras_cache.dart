import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier;

import 'catalogo.dart';
import 'coleccion.dart';
import 'cotejo_audio.dart';
import 'palabras_letra.dart' show palabrasDeLetra;

/// Las líneas con tiempo de una letra: `[[ms, texto], ...]` -> `(ms, texto)`.
List<(int, String)> lineasConTiempo(Map<String, dynamic>? l) => [
      for (final x in (l?['lineas'] is List ? l!['lineas'] as List : const []))
        if (x is List && x.length >= 2)
          (x[0] is num ? (x[0] as num).toInt() : int.tryParse('${x[0]}') ?? 0, '${x[1]}')
    ];

/// Las letras que ya se vieron, guardadas en el teléfono (hasta [tope], las más recientes).
///
/// Sirven para tres cosas sin gastar red: buscar en las letras de lo que escuchaste
/// («¿Qué canción era?»), mostrar la línea actual en la pantalla de bloqueo y que la
/// pantalla de la letra abra al instante. Una sola instancia ([LetrasCache.i]).
class LetrasCache {
  LetrasCache._();
  static final LetrasCache i = LetrasCache._();

  /// Para pruebas: una instancia suelta (sin compartir estado con la de la app).
  LetrasCache.prueba();

  static const tope = 250;
  // v2: las de antes podían ser de otra canción (se elegían sin comprobar); se vuelven a pedir
  static const _clave = 'letras_cache_2';
  static const _claveAntes = 'letras_cache';
  static const _claveDesfases = 'letra_desfases';
  static const _claveFijas = 'letras_fijas';

  Coleccion? _col;
  // en orden de uso: la primera es la más antigua
  final Map<String, Map<String, dynamic>> _mem = {};

  /// Las letras de lo descargado (letras_sin_conexion.dart): no cuentan para el [tope] ni se
  /// borran por antiguas; se sueltan al borrar la descarga. Así suenan con letra sin internet.
  final Map<String, Map<String, dynamic>> _fijas = {};

  /// Las que hay que fijar en cuanto llegue su letra (se pidió fijar y aún no estaba).
  final Set<String> _porFijar = {};

  /// Las de antes de la v2: solo se usan si no hay internet para volver a pedirlas.
  final Map<String, Map<String, dynamic>> _antes = {};

  /// Cuánto adelantó (+) o atrasó (-) la persona la letra de cada canción, en ms.
  final Map<String, int> _desfases = {};

  /// La duración de verdad de lo que suena (la pone el reproductor), para no fiarse de la anunciada.
  Duration? Function(String clave)? duracionReal;

  /// Avisa cuando la letra o el desfase de una canción cambian a mano.
  final CambiosDeLetra cambios = CambiosDeLetra();
  Future<void>? _cargando;
  Timer? _guardando;
  final Map<String, Future<Map<String, dynamic>?>> _enVuelo = {};

  /// De dónde salen las letras que faltan (se cambia en las pruebas).
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? cargador;

  Future<Map<String, dynamic>> _pedir(Map<String, dynamic> p) async {
    final propio = cargador;
    if (propio != null) return propio(p);
    final clave = '${p['clave'] ?? ''}';
    var d = duracionReal?.call(clave);
    // sin duración anunciada (un archivo propio): se espera un momento a saber la de verdad
    for (var i = 0; i < 8 && d == Duration.zero; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      d = duracionReal?.call(clave);
    }
    return Catalogo.letras(p, duracion: d);
  }

  int get cuantas => _mem.length;

  /// Enlaza el almacén con la colección de la cuenta activa (al cambiar de cuenta se vacía).
  void vincular(Coleccion? c) {
    if (identical(_col, c)) return;
    _guardando?.cancel();
    _guardando = null;
    // las fijas de la cuenta que sale no se pierden: lo pendiente se escribe ya, en la suya
    if (_guardandoFijas?.isActive ?? false) {
      _col?.guardarEstado(_claveFijas, Map<String, dynamic>.from(_fijas)).catchError((_) {});
    }
    _col = c;
    _guardandoFijas?.cancel();
    _guardandoFijas = null;
    _mem.clear();
    _antes.clear();
    _fijas.clear();
    _porFijar.clear();
    _desfases.clear();
    _cotejadas.clear();
    _enVuelo.clear();
    _cargando = null;
    if (c != null) _cargando = _leer(c);
  }

  Future<void> _leer(Coleccion c) async {
    try {
      final x = await c.estado(_claveDesfases);
      if (identical(_col, c) && x is Map) {
        for (final e in x.entries) {
          if (e.value is num) _desfases.putIfAbsent('${e.key}', () => (e.value as num).toInt());
        }
        if (_desfases.isNotEmpty) cambios.avisar();
      }
    } catch (_) {}
    try {
      final v = await c.estado(_claveAntes);
      if (identical(_col, c) && v is Map) {
        for (final e in v.entries) {
          if (e.value is Map) _antes['${e.key}'] = Map<String, dynamic>.from(e.value as Map);
        }
      }
    } catch (_) {}
    try {
      final f = await c.estado(_claveFijas);
      if (identical(_col, c) && f is Map) {
        for (final e in f.entries) {
          if (e.value is Map) _fijas.putIfAbsent('${e.key}', () => Map<String, dynamic>.from(e.value as Map));
        }
        if (_fijas.isNotEmpty) cambios.avisar();
      }
    } catch (_) {}
    try {
      final d = await c.estado(_clave);
      if (!identical(_col, c) || d is! Map) return;
      for (final e in d.entries) {
        final v = e.value;
        if (v is Map && !_mem.containsKey('${e.key}')) _mem['${e.key}'] = Map<String, dynamic>.from(v);
      }
    } catch (_) {}
    try {
      while (_mem.length > tope) {
        _mem.remove(_mem.keys.first);
      }
    } catch (_) {}
  }

  /// Espera a que se lea lo guardado (para buscar con todo a la vista).
  Future<void> listo() => _cargando ?? Future.value();

  /// Lo que se sabe de una canción, sin pedir nada a la red.
  Map<String, dynamic>? de(String clave) {
    final l = _mem.remove(clave);
    // la copia fija de lo descargado vale aunque ya no esté entre las recientes
    if (l == null) return _fijas[clave];
    _mem[clave] = l; // pasa a ser la más reciente
    return l;
  }

  /// Todas las letras guardadas (clave -> letra), sin cambiar su orden de uso.
  Map<String, Map<String, dynamic>> get todas => Map.unmodifiable({..._antes, ..._fijas, ..._mem});

  // ------------------------------------------------------------ fijas (lo descargado, sin conexión)

  /// ¿Tiene [clave] su letra guardada para siempre (sin conexión)?
  bool fijada(String clave) => _fijas.containsKey(clave);

  /// Cuántas letras hay guardadas sin conexión.
  int get cuantasFijas => _fijas.length;

  /// Las claves con letra guardada sin conexión.
  Set<String> get clavesFijas => Set.unmodifiable(_fijas.keys);

  /// Guarda para siempre la letra de [pista] (la sincronizada si existe; si no, la normal): de lo ya
  /// visto o, si no está y [red], de internet. Devuelve true si quedó guardada.
  Future<bool> fijar(Map<String, dynamic> pista, {bool red = true}) async {
    final clave = '${pista['clave'] ?? ''}';
    if (clave.isEmpty) return false;
    await listo();
    if (_fijas.containsKey(clave)) return true;
    final hecha = _mem[clave] ?? _antes[clave];
    if (hecha != null && !_vacia(hecha)) {
      _fijas[clave] = hecha;
      _programarGuardadoFijas();
      cambios.avisar();
      return true;
    }
    if (!red) return false;
    _porFijar.add(clave);
    try {
      await obtener(pista);
    } finally {
      _porFijar.remove(clave);
    }
    // mientras se pedía, la persona pudo elegir otra (esa no pasa por aquí)
    final l = _mem[clave];
    if (!_fijas.containsKey(clave) && l != null && !_vacia(l)) {
      _fijas[clave] = l;
      _programarGuardadoFijas();
      cambios.avisar();
    }
    return _fijas.containsKey(clave);
  }

  /// Suelta la copia fija de [clave] (se borró la descarga): vuelve a ser una letra vista más.
  void soltar(String clave) {
    _porFijar.remove(clave);
    if (_fijas.remove(clave) == null) return;
    _programarGuardadoFijas();
    cambios.avisar();
  }

  Timer? _guardandoFijas;
  void _programarGuardadoFijas() {
    final c = _col;
    if (c == null) return;
    _guardandoFijas?.cancel();
    _guardandoFijas = Timer(const Duration(seconds: 2), () {
      _guardandoFijas = null;
      if (!identical(_col, c)) return;
      c.guardarEstado(_claveFijas, Map<String, dynamic>.from(_fijas)).catchError((_) {});
    });
  }

  static bool _vacia(Map<String, dynamic> l) =>
      lineasConTiempo(l).isEmpty && '${l['texto'] ?? ''}'.trim().isEmpty;

  /// Guarda una letra (las vacías no: pueden ser un fallo de red y se volverían a intentar).
  void guardar(String clave, Map<String, dynamic> letra) {
    if (clave.isEmpty || _vacia(letra)) return;
    // solo lo que se usa: líneas con tiempo y texto plano
    final lineas = [for (final x in lineasConTiempo(letra)) [x.$1, x.$2]];
    final texto = '${letra['texto'] ?? ''}';
    final ajustables = [for (final x in lineasConTiempo({'lineas': letra['ajustables']})) [x.$1, x.$2]];
    // el tiempo de cada palabra (palabras_letra.dart), solo si es de estas mismas líneas
    final palabras = palabrasDeLetra({'lineas': lineas, 'palabras': letra['palabras']});
    _mem.remove(clave);
    _antes.remove(clave);
    _mem[clave] = {
      'lineas': lineas,
      'texto': texto.isNotEmpty ? texto : [for (final x in lineas) x[1]].join('\n'),
      if (ajustables.isNotEmpty) 'ajustables': ajustables,
      if (palabras != null)
        'palabras': [
          for (final p in palabras) p == null ? null : [for (final (a, b) in p) [a, b]]
        ],
      if (letra['elegida'] == true) 'elegida': true,
      // pendiente de comparar el sonido con la canción oficial
      if ('${letra['ref'] ?? ''}'.isNotEmpty && letra['elegida'] != true) 'ref': '${letra['ref']}',
    };
    // la copia sin conexión sigue a la buena: la elegida a mano o la puesta a tiempo por el sonido
    if (_fijas.containsKey(clave) || _porFijar.contains(clave)) {
      _fijas[clave] = _mem[clave]!;
      _programarGuardadoFijas();
    }
    while (_mem.length > tope) {
      _mem.remove(_mem.keys.first);
    }
    _programarGuardado();
  }

  void _programarGuardado() {
    final c = _col;
    if (c == null) return;
    _guardando?.cancel();
    // se junta lo de varios minutos de escucha en una sola escritura
    _guardando = Timer(const Duration(seconds: 4), () {
      _guardando = null;
      if (!identical(_col, c)) return;
      c.guardarEstado(_clave, Map<String, dynamic>.from(_mem)).catchError((_) {});
    });
  }

  /// La letra de [pista]: de lo guardado y, si no está y [red], de internet.
  /// Devuelve null si no hay (o no se pudo pedir).
  Future<Map<String, dynamic>?> obtener(Map<String, dynamic> pista, {bool red = true}) async {
    final clave = '${pista['clave'] ?? ''}';
    if (clave.isEmpty) return null;
    await listo();
    final hecha = de(clave);
    if (hecha != null) {
      if (red) unawaited(_cotejar(pista));
      return hecha;
    }
    if (!red) return null;
    return _enVuelo[clave] ??= () async {
      try {
        final l = Map<String, dynamic>.from(await _pedir(pista));
        if (_vacia(l)) return l['sin_red'] == true ? _antes[clave] : null;
        // mientras se pedía, la persona pudo elegir otra
        final elegida = de(clave);
        if (elegida != null) return elegida;
        guardar(clave, l);
        unawaited(_cotejar(pista));
        return de(clave);
      } catch (_) {
        return _antes[clave];
      } finally {
        _enVuelo.remove(clave);
      }
    }();
  }

  // ------------------------------------------------------------ ponerla a tiempo por el sonido

  /// Compara el sonido de lo que suena con el de la canción oficial (lo pone el reproductor; null donde no
  /// se puede, como en la web).
  Future<List<TramoCotejo>?> Function(Map<String, dynamic> pista, String ref)? cotejador;

  final Set<String> _cotejadas = {};
  final Set<String> _midiendo = {};

  /// ¿Se está poniendo a tiempo la letra de [clave]?
  bool midiendo(String clave) => _midiendo.contains(clave);

  Future<void> _cotejar(Map<String, dynamic> pista) async {
    final clave = '${pista['clave'] ?? ''}';
    final c = cotejador;
    final l = _mem[clave];
    final ref = '${l?['ref'] ?? ''}';
    final suyas = lineasConTiempo({'lineas': l?['ajustables']});
    if (c == null || l == null || ref.isEmpty || suyas.isEmpty || !_cotejadas.add(clave)) return;
    final col = _col;
    _midiendo.add(clave);
    cambios.avisar();
    try {
      final tramos = await c(pista, ref);
      // mientras tanto pudo cambiar la cuenta o elegirse otra letra
      if (tramos == null || tramos.isEmpty || !identical(col, _col) || !identical(_mem[clave], l)) return;
      guardar(clave, {
        'lineas': [for (final x in CotejoAudio.colocar(suyas, tramos)) [x.$1, x.$2]],
        'texto': l['texto'],
      });
    } catch (_) {
      // no se pudo comparar: se queda como estaba
    } finally {
      _midiendo.remove(clave);
      cambios.avisar();
    }
  }

  // ------------------------------------------------------------ a mano

  /// La letra que eligió la persona para [clave]: manda sobre cualquier otra.
  void elegir(String clave, Map<String, dynamic> letra) {
    guardar(clave, {...letra, 'elegida': true});
    cambios.avisar();
  }

  /// Olvida la letra de [clave]: la próxima vez se vuelve a buscar.
  void olvidar(String clave) {
    _mem.remove(clave);
    _cotejadas.remove(clave);
    _antes.remove(clave);
    final fija = _fijas.remove(clave);
    if (fija != null) {
      // era de una descarga: la nueva que se encuentre queda guardada en su lugar, y sin internet
      // se sigue viendo la de antes
      _antes[clave] = fija;
      _porFijar.add(clave);
      _programarGuardadoFijas();
    }
    if (_desfases.remove(clave) != null) _guardarDesfases();
    _programarGuardado();
    cambios.avisar();
  }

  /// Lo que hay que mover el reloj de la letra de [clave]: lo suyo y lo general.
  int desfase(String clave) => desfasePropio(clave) + desfaseGeneral;

  int desfasePropio(String clave) => _desfases[clave] ?? 0;

  /// Lo que se mueve la letra de todas las canciones (auriculares que suenan con retraso).
  int get desfaseGeneral => _desfases[_todas] ?? 0;
  void ponerDesfaseGeneral(int ms) => ponerDesfase(_todas, ms.clamp(-3000, 3000));
  static const _todas = '*';

  /// Adelanta (+) o atrasa (-) la letra de [clave] y lo recuerda.
  void ponerDesfase(String clave, int ms) {
    if (clave.isEmpty) return;
    _desfases.remove(clave);
    final n = ms.clamp(-topeDesfase, topeDesfase);
    if (n != 0) _desfases[clave] = n;
    while (_desfases.length > 500) {
      _desfases.remove(_desfases.keys.firstWhere((k) => k != _todas));
    }
    _guardarDesfases();
    cambios.avisar();
  }

  /// Hasta cuánto se puede mover (un videoclip puede empezar minutos después).
  static const topeDesfase = 180000;

  Timer? _guardandoDesfases;
  void _guardarDesfases() {
    final c = _col;
    if (c == null) return;
    _guardandoDesfases?.cancel();
    _guardandoDesfases = Timer(const Duration(milliseconds: 800), () {
      if (!identical(_col, c)) return;
      c.guardarEstado(_claveDesfases, Map<String, int>.from(_desfases)).catchError((_) {});
    });
  }
}

class CambiosDeLetra extends ChangeNotifier {
  void avisar() => notifyListeners();
}
