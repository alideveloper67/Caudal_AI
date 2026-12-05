// Menos memoria con Caudal en segundo plano (pantalla apagada u otra app delante).
//
// Los informes de cierres (herramientas/ver_errores.py) muestran a Android cerrando Caudal por
// memoria con la música sonando en segundo plano. Lo que más ocupa del lado de Flutter y no sirve
// para nada sin pantalla es la caché de imágenes ya decodificadas: portadas, fondos, mascotas...
// (hasta 100 MB, 48 MB en modo ligero). Al pasar [esperaFondo] fuera de la app se vacía y se deja
// con un tope pequeño; al volver recupera su tope (las portadas se vuelven a leer del disco, que
// tiene la caché de cached_network_image).
//
// Si Android avisa de que le falta memoria (onTrimMemory → didHaveMemoryPressure), lo mismo al
// momento. El motor de video que ya no se usa lo libera el reproductor (Reproductor._cambiarMotorLibre).

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'vida_app.dart';

/// Cuánto esperar fuera de la app antes de vaciar (salir un momento no cuesta volver a decodificar).
const esperaFondo = Duration(seconds: 20);

/// Tope de la caché de imágenes de Flutter: (bytes, cuántas).
(int, int) topeImagenes({required bool ligero, required bool fondo}) {
  if (fondo) return (12 << 20, 80);
  if (ligero) return (48 << 20, 400);
  return (100 << 20, 1000);
}

class MemoriaFondo with WidgetsBindingObserver {
  MemoriaFondo._();
  static final MemoriaFondo _i = MemoriaFondo._();

  static bool Function() _ligero = () => false;
  static bool _iniciada = false;
  static bool _enFondo = false;
  static Timer? _espera;

  /// Bytes que había en la caché de imágenes la última vez que se vació (para el registro).
  static int ultimoVaciado = 0;

  /// [ligero]: si va el modo ligero (o el ahorro), que usa un tope menor con la app a la vista.
  static void iniciar(bool Function() ligero) {
    _ligero = ligero;
    aplicar();
    if (_iniciada) return;
    _iniciada = true;
    VidaApp.primerPlano.addListener(_alCambiar);
    WidgetsBinding.instance.addObserver(_i);
  }

  /// Pone el tope que toca ahora (también al cambiar el modo ligero).
  static void aplicar() {
    final cache = PaintingBinding.instance.imageCache;
    final (bytes, cuantas) = topeImagenes(ligero: _ligero(), fondo: _enFondo);
    cache.maximumSizeBytes = bytes;
    cache.maximumSize = cuantas;
  }

  static void _alCambiar() {
    _espera?.cancel();
    if (VidaApp.primerPlano.value) {
      if (_enFondo) {
        _enFondo = false;
        aplicar();
      }
      return;
    }
    _espera = Timer(esperaFondo, () {
      if (VidaApp.primerPlano.value) return;
      _enFondo = true;
      vaciar();
    });
  }

  /// Suelta las imágenes decodificadas y deja el tope de segundo plano.
  static void vaciar() {
    final cache = PaintingBinding.instance.imageCache;
    ultimoVaciado = cache.currentSizeBytes;
    cache.clear();
    cache.clearLiveImages();
    aplicar();
  }

  @override
  void didHaveMemoryPressure() {
    // PaintingBinding ya vacía la caché; aquí además se baja el tope si no se ve la app
    if (!VidaApp.primerPlano.value) {
      _enFondo = true;
      vaciar();
    }
  }
}
