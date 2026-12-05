import 'dart:async';

import 'package:flutter/foundation.dart';

import 'coleccion.dart';
import 'descargas.dart';
import 'letras_cache.dart';
import 'red.dart';

/// Cómo va la letra de lo descargado: cuántas canciones hay, cuántas tienen la letra guardada y de
/// cuántas no se conoce letra (instrumentales, videos que no son canciones…).
typedef CuentaLetras = ({int descargadas, int conLetra, int sinLetra});

/// Letras sin conexión: toda canción descargada se queda con su letra guardada en el teléfono (la
/// sincronizada si existe; si no, la normal), aparte del tope de las letras vistas
/// ([LetrasCache.fijar]). Así la pantalla de la letra la muestra sin internet.
///
/// * Al terminar una descarga se busca su letra enseguida (con la conexión que haya: se acaba de usar).
/// * Una pasada en segundo plano, solo con wifi, busca la de lo que ya estaba descargado de antes.
/// * Al borrar una descarga se suelta su letra (vuelve a ser una letra vista más).
///
/// Una sola instancia ([LetrasSinConexion.i]) que se engancha a la cuenta activa (main.dart).
class LetrasSinConexion extends ChangeNotifier {
  LetrasSinConexion._();
  static final LetrasSinConexion i = LetrasSinConexion._();

  /// Para pruebas: una instancia suelta con su propio almacén de letras.
  @visibleForTesting
  LetrasSinConexion.prueba({required LetrasCache letras, bool Function()? conWifi})
      : _letrasPrueba = letras,
        _conWifiPrueba = conWifi;

  LetrasCache? _letrasPrueba;
  bool Function()? _conWifiPrueba;
  LetrasCache get _letras => _letrasPrueba ?? LetrasCache.i;

  /// Con wifi (o cable): la pasada de fondo no gasta datos móviles.
  bool get _conWifi => (_conWifiPrueba ?? () => !Red.conDatos && !Red.sinRed)();

  static const _claveSinLetra = 'letras_fijas_sin';

  /// Cuánto se espera para volver a buscar la letra de una canción que no la tenía.
  static const reintentarSinLetra = Duration(days: 14);

  /// Cuántas busca como mucho en cada pasada de fondo (y la pausa entre una y otra).
  static const porPasada = 40;
  static Duration pausaEntreLetras = const Duration(milliseconds: 1500);

  Coleccion? _col;
  Future<List<Json>> Function()? _listar;
  StreamSubscription<Descarga>? _terminadas;
  Timer? _reloj;
  Timer? _espera;
  Timer? _revisarBorradas;
  bool _enPasada = false;
  bool _otraPasada = false;
  bool _pasadaConDatos = false;

  /// clave -> cuándo se buscó sin encontrar letra (ms desde 1970).
  final Map<String, int> _sinLetra = {};

  /// Las claves de lo descargado (lo último que se vio).
  Set<String> _descargadas = {};

  CuentaLetras _cuenta = (descargadas: 0, conLetra: 0, sinLetra: 0);
  CuentaLetras get cuenta => _cuenta;

  /// ¿Está buscando letras ahora mismo?
  bool get buscando => _enPasada;

  /// Se engancha a la cuenta: escucha las descargas que terminan y los cambios de la biblioteca.
  /// [listar] cambia de dónde salen las descargas (pruebas); [demora] es la espera antes de la
  /// primera pasada de fondo, para no estorbar al abrir la app.
  void iniciar(Coleccion coleccion, GestorDescargas? descargas,
      {Future<List<Json>> Function()? listar, Duration demora = const Duration(seconds: 40)}) {
    detener();
    _col = coleccion;
    _listar = listar ?? () => coleccion.descargadas();
    coleccion.addListener(_alCambiarBiblioteca);
    _terminadas = descargas?.alTerminar.listen((_) => _alTerminarDescarga());
    Red.cambios.addListener(_alCambiarRed);
    unawaited(_leerSinLetra(coleccion));
    _espera = Timer(demora, () => unawaited(pasada()));
    _reloj = Timer.periodic(const Duration(minutes: 30), (_) => unawaited(pasada()));
  }

  void detener() {
    _col?.removeListener(_alCambiarBiblioteca);
    _col = null;
    _listar = null;
    unawaited(_terminadas?.cancel());
    _terminadas = null;
    Red.cambios.removeListener(_alCambiarRed);
    _reloj?.cancel();
    _espera?.cancel();
    _revisarBorradas?.cancel();
    _reloj = _espera = _revisarBorradas = null;
    _sinLetra.clear();
    _descargadas = {};
    _cuenta = (descargadas: 0, conLetra: 0, sinLetra: 0);
  }

  // ------------------------------------------------------------ avisos

  void _alTerminarDescarga() {
    // la descarga ya entró en la biblioteca: su letra se busca aunque sea con datos
    _espera?.cancel();
    _espera = Timer(const Duration(seconds: 2), () => unawaited(pasada(conDatos: true, soloNuevas: true)));
  }

  void _alCambiarBiblioteca() {
    // la biblioteca avisa de muchas cosas (me gusta, listas…): se mira lo descargado con calma
    _revisarBorradas?.cancel();
    _revisarBorradas = Timer(const Duration(seconds: 3), () => unawaited(revisar()));
  }

  void _alCambiarRed() {
    if (_conWifi) {
      _espera?.cancel();
      _espera = Timer(const Duration(seconds: 15), () => unawaited(pasada()));
    }
  }

  // ------------------------------------------------------------ guardado

  Future<void> _leerSinLetra(Coleccion c) async {
    try {
      final v = await c.estado(_claveSinLetra);
      if (!identical(_col, c) || v is! Map) return;
      for (final e in v.entries) {
        if (e.value is num) _sinLetra['${e.key}'] = (e.value as num).toInt();
      }
    } catch (_) {}
  }

  Future<void> _guardarSinLetra() async {
    try {
      await _col?.guardarEstado(_claveSinLetra, Map<String, int>.from(_sinLetra));
    } catch (_) {}
  }

  bool _hayQueReintentar(String clave) {
    final t = _sinLetra[clave];
    if (t == null) return true;
    return DateTime.now().millisecondsSinceEpoch - t > reintentarSinLetra.inMilliseconds;
  }

  // ------------------------------------------------------------ trabajo

  static String _claveDe(Json p) => '${p['clave'] ?? ''}';

  /// ¿Vale la pena buscarle letra? Hace falta saber al menos el título.
  static bool _buscable(Json p) => _claveDe(p).isNotEmpty && '${p['titulo'] ?? ''}'.trim().isNotEmpty;

  /// Lo descargado ahora (null si no se pudo leer: entonces no se suelta nada).
  Future<List<Json>?> _descargadasAhora() async {
    final l = _listar;
    if (l == null) return null;
    try {
      return await l();
    } catch (_) {
      return null;
    }
  }

  /// Mira lo descargado: suelta la letra de lo que se borró y pone la cuenta al día.
  Future<void> revisar() async {
    final pistas = await _descargadasAhora();
    if (pistas == null || _listar == null) return;
    await _letras.listo();
    final ahora = {for (final p in pistas) if (_claveDe(p).isNotEmpty) _claveDe(p)};
    // se suelta la letra de lo que ya no está descargado. Si de pronto no se ve ninguna descarga
    // (la tarjeta de memoria sin montar, un permiso quitado) solo se suelta lo que se vio borrar
    for (final c in _letras.clavesFijas) {
      if (!ahora.contains(c) && (ahora.isNotEmpty || _descargadas.contains(c))) _letras.soltar(c);
    }
    var cambio = false;
    for (final c in _sinLetra.keys.toList()) {
      if (!ahora.contains(c)) {
        _sinLetra.remove(c);
        cambio = true;
      }
    }
    if (cambio) unawaited(_guardarSinLetra());
    _descargadas = ahora;
    _contar(ahora);
  }

  void _contar(Set<String> claves) {
    var con = 0, sin = 0;
    for (final c in claves) {
      if (_letras.fijada(c)) {
        con++;
      } else if (_sinLetra.containsKey(c)) {
        sin++;
      }
    }
    final nueva = (descargadas: claves.length, conLetra: con, sinLetra: sin);
    if (nueva != _cuenta) {
      _cuenta = nueva;
      notifyListeners();
    } else {
      _cuenta = nueva;
    }
  }

  /// Busca y guarda la letra de lo descargado que aún no la tiene. Sin [conDatos] solo trabaja con
  /// wifi. [soloNuevas]: solo las que nunca se buscaron (lo que acaba de bajar), sin reintentar
  /// las que no tenían letra. Si ya hay una pasada en marcha, se repite al terminar.
  Future<void> pasada({bool conDatos = false, bool soloNuevas = false}) async {
    if (_listar == null) return;
    if (_enPasada) {
      _otraPasada = true;
      _pasadaConDatos = _pasadaConDatos || conDatos;
      return;
    }
    _enPasada = true;
    notifyListeners();
    try {
      var datos = conDatos;
      var nuevas = soloNuevas;
      do {
        _otraPasada = false;
        await _unaPasada(conDatos: datos, soloNuevas: nuevas);
        datos = _pasadaConDatos;
        nuevas = false;
        _pasadaConDatos = false;
      } while (_otraPasada && _listar != null);
    } finally {
      _enPasada = false;
      notifyListeners();
    }
  }

  Future<void> _unaPasada({required bool conDatos, required bool soloNuevas}) async {
    await revisar();
    final col = _col;
    if (col == null || Red.sinRed) return;
    final pistas = await _descargadasAhora() ?? const <Json>[];
    final vistas = <String>{};
    final faltan = <Json>[
      for (final p in pistas)
        if (_buscable(p) &&
            vistas.add(_claveDe(p)) &&
            !_letras.fijada(_claveDe(p)) &&
            (soloNuevas ? !_sinLetra.containsKey(_claveDe(p)) : _hayQueReintentar(_claveDe(p))))
          p
    ];
    var hechas = 0;
    for (final p in faltan) {
      if (hechas >= porPasada || !identical(_col, col)) break;
      if (!conDatos && !_conWifi) break; // pasó a datos móviles: se sigue con wifi
      // primero lo que ya se vio (no gasta nada); si no, a internet
      var ok = await _letras.fijar(p, red: false);
      if (!ok) {
        hechas++;
        ok = await _letras.fijar(p).catchError((_) => false);
        if (hechas < faltan.length) await Future<void>.delayed(pausaEntreLetras);
      }
      if (!identical(_col, col)) break;
      final c = _claveDe(p);
      if (ok) {
        _sinLetra.remove(c);
      } else if (!Red.sinRed) {
        _sinLetra[c] = DateTime.now().millisecondsSinceEpoch;
      }
      _contar(_descargadas);
    }
    if (identical(_col, col)) await _guardarSinLetra();
  }

  /// Desde la pantalla: buscar ya las que faltan, con la conexión que haya (lo pidió la persona).
  Future<void> buscarAhora() async {
    final ahora = DateTime.now().millisecondsSinceEpoch;
    // las que no tenían letra se vuelven a intentar
    _sinLetra.updateAll((_, _) => ahora - reintentarSinLetra.inMilliseconds - 1);
    await pasada(conDatos: true);
  }
}
