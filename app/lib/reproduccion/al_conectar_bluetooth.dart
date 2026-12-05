import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../coche/coche_bluetooth.dart';
import '../nucleo/plataforma.dart';
import 'reproductor.dart';
import 'salida_audio.dart';

/// Qué hace Caudal cuando se conecta un Bluetooth de audio (audífonos, parlante, coche).
enum AccionBluetooth {
  /// Nada suena solo: es lo de siempre (y lo que pidió la gente a la que se le abría Caudal sola).
  nada,

  /// Sigue con la última canción donde se quedó.
  seguir,

  /// Abre el modo coche (lo de Ajustes › Modo coche › «Que se abra solo»).
  coche,
}

/// «Al conectar el Bluetooth» (solo Android).
///
/// Se guarda en las preferencias del teléfono, porque lo lee también `CocheReceptor.kt` con Caudal
/// cerrado (archivo FlutterSharedPreferences, claves con el prefijo «flutter.»):
///
///  * [claveAccion]: `nada` o `seguir`. «Abrir el modo coche» NO se guarda aquí: es el interruptor
///    de siempre del modo coche (`coche_abrir_solo`), así no hay dos ajustes que digan cosas
///    distintas. Si está encendido, manda él.
///  * [claveMarca]: la hora (ms) en que `CocheReceptor.kt` conectó unos audífonos/coche con Caudal
///    cerrado y pidió seguir. Es el permiso explícito para que el servicio de música, que ignora
///    los botones «en frío», deje pasar ese play. Vale [vigenciaMarca] y se gasta al usarlo.
class AlConectarBluetooth {
  AlConectarBluetooth._();

  static const claveAccion = 'bt_al_conectar';
  static const claveMarca = 'bt_seguir_marca';
  static const vigenciaMarca = Duration(seconds: 20);

  /// Avisa cuando cambia la opción (la pantalla de ajustes lo enseña al volver).
  static final cambios = ValueNotifier<int>(0);

  // ------------------------------------------------------------ la opción

  /// Lo que vale de verdad: el modo coche manda si está encendido.
  static AccionBluetooth efectiva({required bool abrirCocheSolo, String? guardada}) {
    if (abrirCocheSolo) return AccionBluetooth.coche;
    return guardada == AccionBluetooth.seguir.name ? AccionBluetooth.seguir : AccionBluetooth.nada;
  }

  static Future<AccionBluetooth> leer() async {
    try {
      final p = await SharedPreferences.getInstance();
      return efectiva(
        abrirCocheSolo: p.getBool(PreferenciasCoche.claveAbrirSolo) ?? false,
        guardada: p.getString(claveAccion),
      );
    } catch (_) {
      return AccionBluetooth.nada;
    }
  }

  /// Guarda la opción. «Abrir el modo coche» enciende el interruptor del modo coche (y si aún no
  /// hay coche elegido, marca los que Android dice que son de coche); las otras dos lo apagan.
  static Future<void> guardar(AccionBluetooth a, {FuenteBluetooth? bt}) async {
    final prefs = await PreferenciasCoche.cargar();
    prefs.abrirSolo = a == AccionBluetooth.coche;
    if (a == AccionBluetooth.coche && prefs.dispositivos.isEmpty) {
      final fuente = bt ?? const BluetoothNativo();
      for (final d in await fuente.emparejados()) {
        if (d.esCoche) prefs.alternar(d, true);
      }
    }
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(claveAccion, a.name);
      if (a != AccionBluetooth.seguir) await p.remove(claveMarca);
    } catch (_) {}
    await prefs.guardar();
    cambios.value++;
  }

  /// Las opciones que necesitan el permiso de «Dispositivos cercanos» (Android 12+).
  static bool necesitaPermiso(AccionBluetooth a) => a != AccionBluetooth.nada;

  // ------------------------------------------------------------ Caudal cerrado

  /// Mientras se mira la marca (el botón y el respaldo pueden llegar a la vez: solo uno la gasta).
  static bool _mirando = false;

  /// ¿`CocheReceptor.kt` pidió seguir hace menos de [vigenciaMarca]? Si sí, devuelve true UNA sola
  /// vez y borra la marca: el siguiente botón «en frío» vuelve a ignorarse.
  static Future<bool> tomarPermisoEnFrio({DateTime? ahora}) async {
    if (_mirando) return false;
    _mirando = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload(); // la escribió Android, no este proceso de Dart
      final marca = p.getInt(claveMarca);
      if (marca == null) return false;
      await p.remove(claveMarca);
      return marcaVigente(marca, ahora ?? DateTime.now());
    } catch (_) {
      return false;
    } finally {
      _mirando = false;
    }
  }

  static bool marcaVigente(int marcaMs, DateTime ahora) {
    final edad = ahora.millisecondsSinceEpoch - marcaMs;
    return edad >= -2000 && edad < vigenciaMarca.inMilliseconds;
  }

  @visibleForTesting
  static void reiniciar() {
    _mirando = false;
    _vigilado = null;
    _ultimaReanudacion = null;
  }

  // ------------------------------------------------------------ Caudal abierto o de fondo

  static Reproductor? _vigilado;
  static bool _escuchando = false;
  static DateTime? _ultimaReanudacion;

  /// Engancha el reproductor de la cuenta abierta: al pasar el sonido a un Bluetooth, sigue.
  static void enlazar(Reproductor r) {
    if (!Plataforma.esAndroid) return;
    _vigilado = r;
    if (!_escuchando) {
      _escuchando = true;
      SalidaAudio.tipo.addListener(_alCambiarSalida);
    }
    _antes = SalidaAudio.tipo.value;
    // respaldo: si el servicio arrancó por el coche y el botón llegó antes de tener canción
    unawaited(Future<void>.delayed(const Duration(seconds: 3), () async {
      final v = _vigilado;
      if (v == null || v.actual == null || v.estado == EstadoRepro.sonando || v.estado == EstadoRepro.cargando) {
        return;
      }
      if (await tomarPermisoEnFrio()) await _reanudar(v);
    }));
  }

  static void soltar() => _vigilado = null;

  static String? _antes;

  static void _alCambiarSalida() {
    final ahora = SalidaAudio.tipo.value;
    final antes = _antes;
    _antes = ahora;
    final r = _vigilado;
    if (r == null || ahora == null) return;
    unawaited(() async {
      if (!debeSeguir(antes: antes, ahora: ahora, accion: await leer(), estado: r.estado, hayCancion: r.actual != null)) {
        return;
      }
      await _reanudar(r);
    }());
  }

  /// La decisión, sin teléfono de por medio (para las pruebas): solo al PASAR a Bluetooth (no al
  /// abrir la app con los audífonos ya puestos), con la opción «Seguir», y si hay algo en pausa.
  static bool debeSeguir({
    required String? antes,
    required String ahora,
    required AccionBluetooth accion,
    required EstadoRepro estado,
    required bool hayCancion,
  }) {
    if (accion != AccionBluetooth.seguir) return false;
    if (antes == null || antes == 'bluetooth' || ahora != 'bluetooth') return false;
    if (!hayCancion) return false;
    return estado == EstadoRepro.pausa || estado == EstadoRepro.parado;
  }

  static Future<void> _reanudar(Reproductor r) async {
    final ultima = _ultimaReanudacion;
    final ahora = DateTime.now();
    // un mismo aparato puede avisar dos veces seguidas (perfil de audio + llamadas)
    if (ultima != null && ahora.difference(ultima) < const Duration(seconds: 5)) return;
    _ultimaReanudacion = ahora;
    try {
      await r.reanudar();
    } catch (e) {
      debugPrint('Al conectar el Bluetooth: $e');
    }
  }
}
