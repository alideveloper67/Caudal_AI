import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../reproduccion/reproductor.dart';
import 'letra_bloqueo.dart';
import 'letras_cache.dart';
import 'plataforma.dart';
import 'premium.dart';

/// «Letra en la pantalla de bloqueo» (beneficio de donador, solo Android): la PANTALLA DE BLOQUEO DE CAUDAL.
///
/// Cuando la persona enciende la pantalla con el teléfono bloqueado y hay música sonando, encima del bloqueo
/// aparece la pantalla de Caudal: la carátula, un fondo con sus colores, la letra en vivo verso a verso y los
/// controles. No desbloquea nada: al deslizarla se cierra (y si se quiere entrar, el teléfono pide su PIN o
/// su huella como siempre).
///
/// POR QUÉ ES NATIVA (PantallaBloqueoActivity.kt) y no una pantalla de Flutter: un segundo motor de Flutter
/// pesaría decenas de MB y tardaría en arrancar justo al encender la pantalla; y reusar el motor de la app
/// arrastraría toda la app encima del bloqueo. Una Activity de Android con unas pocas vistas abre al instante,
/// gasta casi nada y, si una marca de teléfono no deja abrirla, la app sigue igual (la letra sigue en la
/// notificación de siempre).
///
/// Lo de aquí decide QUÉ se enseña: la misma letra sincronizada y el mismo desfase que usa el reproductor
/// ([LetrasCache]). Android solo recibe mensajes cuando algo cambia (la canción, sonando o en pausa, el verso);
/// nunca a cada tic. Con la pantalla apagada no se dibuja ni se anima nada: la Activity ni existe.
class PantallaBloqueoCaudal {
  PantallaBloqueoCaudal({PuentePantallaBloqueo? puente, this.cargarLetra = _deLaCache, this.soloAndroid = true})
      : puente = puente ?? PuentePantallaBloqueo();

  static final PantallaBloqueoCaudal i = PantallaBloqueoCaudal();

  /// Clave del interruptor (en el teléfono). Apagado por defecto.
  static const clavePref = 'pantalla_bloqueo_caudal';
  static const _claveBloqueada = 'pantalla_bloqueo_caudal_bloqueada';

  final PuentePantallaBloqueo puente;
  final Future<Map<String, dynamic>?> Function(Map<String, dynamic> pista) cargarLetra;

  /// false en las pruebas: deja funcionar fuera de Android.
  final bool soloAndroid;

  static Future<Map<String, dynamic>?> _deLaCache(Map<String, dynamic> p) => LetrasCache.i.obtener(p);

  /// Lo que eligió la persona en «Beneficios de donador».
  final ValueNotifier<bool> elegida = ValueNotifier(false);

  /// El teléfono no dejó abrir la pantalla sola (algunas marcas lo bloquean): se explica en la pantalla de
  /// beneficios. Se borra en cuanto se abre bien una vez.
  final ValueNotifier<bool> bloqueadaPorTelefono = ValueNotifier(false);

  bool get disponible => !soloAndroid || Plataforma.esAndroid;

  /// ¿Va de verdad? Lo elegido, con beneficios vigentes y en Android.
  bool get activa => disponible && elegida.value && Premium.i.activo;

  bool _leida = false;

  Future<void> leerAjuste() async {
    try {
      final p = await SharedPreferences.getInstance();
      elegida.value = p.getBool(clavePref) ?? false;
      bloqueadaPorTelefono.value = p.getBool(_claveBloqueada) ?? false;
    } catch (_) {}
    _leida = true;
  }

  /// Encender o apagar (y guardarlo). Encender sin beneficios no hace nada: lo decide la pantalla.
  Future<void> poner(bool si) async {
    elegida.value = si;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(clavePref, si);
    } catch (_) {}
    _actualizar();
  }

  Future<void> _marcarBloqueada(bool si) async {
    if (bloqueadaPorTelefono.value == si) return;
    bloqueadaPorTelefono.value = si;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_claveBloqueada, si);
    } catch (_) {}
  }

  // ------------------------------------------------------------ enganche

  Listenable? _cambios;
  ValueListenable<Duration>? _posicion;
  Map<String, dynamic>? Function()? _actual;
  bool Function()? _sonando;
  bool Function()? _parado;
  bool _premiumAntes = false;

  void enlazar(Reproductor r) => enlazarCon(
        cambios: r,
        posicion: r.posicion,
        actual: () => r.actual,
        sonando: () => r.estado == EstadoRepro.sonando || r.estado == EstadoRepro.cargando,
        parado: () => r.estado == EstadoRepro.parado,
      );

  void enlazarCon({
    required Listenable cambios,
    required ValueListenable<Duration> posicion,
    required Map<String, dynamic>? Function() actual,
    required bool Function() sonando,
    required bool Function() parado,
  }) {
    soltar();
    if (!disponible) return;
    _cambios = cambios..addListener(_actualizar);
    _posicion = posicion..addListener(_alMoverse);
    _actual = actual;
    _sonando = sonando;
    _parado = parado;
    elegida.addListener(_actualizar);
    _premiumAntes = Premium.i.activo;
    Premium.i.addListener(_alCambiarPremium);
    puente.alAvisar = _alAvisar;
    if (!_leida) {
      unawaited(leerAjuste().then((_) => _actualizar()));
    } else {
      _actualizar();
    }
  }

  void soltar() {
    _cambios?.removeListener(_actualizar);
    _posicion?.removeListener(_alMoverse);
    elegida.removeListener(_actualizar);
    Premium.i.removeListener(_alCambiarPremium);
    _cambios = null;
    _posicion = null;
    _actual = null;
    _apagarNativo();
  }

  /// Si se pierden los beneficios, el interruptor se apaga solo (y no vuelve a encenderse sin que la persona
  /// lo pida). Solo cuenta una pérdida de verdad (de vigente a no vigente), no el arranque.
  void _alCambiarPremium() {
    final ahora = Premium.i.activo;
    if (_premiumAntes && !ahora && elegida.value) unawaited(poner(false));
    _premiumAntes = ahora;
    _actualizar();
  }

  void _alAvisar(String que) {
    if (que == 'bloqueada') unawaited(_marcarBloqueada(true));
    if (que == 'abierta') unawaited(_marcarBloqueada(false));
  }

  // ------------------------------------------------------------ estado

  bool _encendida = false;
  String _clave = '';
  String _pedida = '';
  List<(int, String)> _lineas = const [];
  int _indice = -2;
  bool? _ultimoSonando;
  Map<String, Object?>? _ultimaCancion;

  /// Lo último que se mandó de cada cosa (para las pruebas y para no repetir).
  @visibleForTesting
  Map<String, Object?>? ultimoVerso;
  @visibleForTesting
  Map<String, Object?>? get ultimaCancion => _ultimaCancion;
  @visibleForTesting
  bool get encendida => _encendida;

  void _actualizar() {
    final actual = _actual?.call();
    if (!activa || _cambios == null) {
      _apagarNativo();
      return;
    }
    if (!_encendida) {
      _encendida = true;
      unawaited(puente.configurar(true));
    }
    if (actual == null || (_parado?.call() ?? true)) {
      if (_ultimaCancion != null) {
        _ultimaCancion = null;
        ultimoVerso = null;
        _ultimoSonando = null;
        _clave = '';
        unawaited(puente.quitar());
      }
      return;
    }
    final clave = '${actual['clave'] ?? ''}';
    if (clave != _clave) {
      _clave = clave;
      _lineas = const [];
      _indice = -2;
      ultimoVerso = null;
      _mandarCancion(actual);
    }
    if (_pedida != clave && clave.isNotEmpty) {
      _pedida = clave;
      unawaited(_cargar(Map<String, dynamic>.from(actual)));
    }
    final sonando = _sonando?.call() ?? false;
    if (sonando != _ultimoSonando) {
      _ultimoSonando = sonando;
      unawaited(puente.estado(sonando));
    }
    _alMoverse();
  }

  void _mandarCancion(Map<String, dynamic> actual) {
    final datos = <String, Object?>{
      'clave': _clave,
      'titulo': '${actual['titulo'] ?? ''}',
      'artista': '${actual['artista'] ?? ''}',
      // la misma imagen que usa la notificación: una dirección de internet o un archivo del teléfono
      'caratula': '${actual['miniatura'] ?? ''}',
      'hay_letra': _lineas.isNotEmpty,
    };
    if (mapEquals(datos, _ultimaCancion)) return;
    _ultimaCancion = datos;
    unawaited(puente.cancion(datos));
  }

  Future<void> _cargar(Map<String, dynamic> pista) async {
    final clave = '${pista['clave'] ?? ''}';
    try {
      final l = await cargarLetra(pista);
      if (clave != _clave) return;
      _lineas = l == null ? const [] : (lineasConTiempo(l)..sort((a, b) => a.$1.compareTo(b.$1)));
      _indice = -2;
      final actual = _actual?.call();
      if (actual != null && activa) _mandarCancion(actual);
      _alMoverse();
    } catch (_) {
      // sin letra: la pantalla enseña la carátula y los controles
    }
  }

  void _alMoverse() {
    if (!_encendida || _lineas.isEmpty || _ultimaCancion == null) return;
    final ms = (_posicion?.value.inMilliseconds ?? 0) + LetrasCache.i.desfase(_clave);
    final i = LetraBloqueo.indiceEn(_lineas, ms);
    if (i == _indice) return;
    _indice = i;
    String linea(int k) => k >= 0 && k < _lineas.length ? _lineas[k].$2.trim() : '';
    final datos = <String, Object?>{
      'anterior': linea(i - 1),
      // antes del primer verso: una nota, y el que viene debajo
      'linea': i < 0 ? '♪' : (linea(i).isEmpty ? '♪' : linea(i)),
      'siguiente': linea(i + 1),
    };
    if (mapEquals(datos, ultimoVerso)) return;
    ultimoVerso = datos;
    unawaited(puente.verso(datos));
  }

  void _apagarNativo() {
    if (!_encendida) return;
    _encendida = false;
    _ultimaCancion = null;
    ultimoVerso = null;
    _ultimoSonando = null;
    _clave = '';
    _pedida = '';
    _lineas = const [];
    unawaited(puente.quitar());
    unawaited(puente.configurar(false));
  }
}

/// El puente con PantallaBloqueoCaudal.kt (solo Android). Nunca lanza: si el lado nativo no está (otra
/// plataforma, una versión vieja), no pasa nada.
class PuentePantallaBloqueo {
  PuentePantallaBloqueo();

  static const _canal = MethodChannel('caudal/pantalla_bloqueo');

  /// Android avisa: 'bloqueada' (el teléfono no la dejó abrir) o 'abierta'.
  void Function(String que)? alAvisar;
  bool _escuchando = false;

  void _escuchar() {
    if (_escuchando) return;
    _escuchando = true;
    try {
      _canal.setMethodCallHandler((llamada) async {
        if (llamada.method == 'aviso') alAvisar?.call('${llamada.arguments ?? ''}');
        return null;
      });
    } catch (_) {}
  }

  Future<void> _llamar(String metodo, [Object? datos]) async {
    if (!Plataforma.esAndroid) return;
    _escuchar();
    try {
      await _canal.invokeMethod(metodo, datos);
    } catch (_) {}
  }

  /// Encender o apagar la escucha de «se encendió la pantalla».
  Future<void> configurar(bool activa) => _llamar('configurar', {'activa': activa});
  Future<void> cancion(Map<String, Object?> datos) => _llamar('cancion', datos);
  Future<void> verso(Map<String, Object?> datos) => _llamar('verso', datos);
  Future<void> estado(bool sonando) => _llamar('estado', {'sonando': sonando});

  /// No suena nada: si la pantalla de Caudal está abierta, se cierra.
  Future<void> quitar() => _llamar('quitar');

  /// Abre los ajustes de Caudal en Android (para dar el permiso que pida la marca del teléfono).
  Future<void> abrirAjustes() => _llamar('abrir_ajustes');
}
