import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../nucleo/despertador_control.dart';
import '../nucleo/letra_pantalla_bloqueo.dart';
import '../nucleo/pantalla_bloqueo_caudal.dart';
import '../reproduccion/al_conectar_bluetooth.dart';
import '../reproduccion/widget_letra.dart';
import 'paginas/despertador_sonando.dart';
import 'servicios.dart';

VigiaDespertador? _vigia;

/// Engancha el despertador, la letra en la pantalla bloqueada (y en el widget grande) y lo de «Al
/// conectar el Bluetooth» a la cuenta que se acaba de abrir.
/// Se llama una vez por cuenta (main.dart, al final de `_abrir`).
void engancharDespertador(Servicios s, GlobalKey<NavigatorState> navegador) {
  if (!kIsWeb) {
    LetraEnBloqueo.i.enlazar(s.reproductor);
    // Android, donadores: la pantalla de bloqueo de Caudal (solo hace algo si está encendida)
    PantallaBloqueoCaudal.i.enlazar(s.reproductor);
    // Android: el widget grande con la letra y «Al conectar el Bluetooth › Seguir con lo último»
    LetraWidget.i.enlazar(s.reproductor);
    AlConectarBluetooth.enlazar(s.reproductor);
  }
  _vigia?.soltar();
  _vigia = VigiaDespertador(ControlDespertador.i, navegador);
  unawaited(ControlDespertador.i
      .iniciar(PuertoCaudal(s.coleccion, s.reproductor, s.streams))
      .catchError((Object e) => debugPrint('Despertador: $e')));
}

/// Al cerrar la sesión (las alarmas de Android siguen programadas).
void soltarDespertador() {
  if (!kIsWeb) {
    LetraEnBloqueo.i.soltar();
    PantallaBloqueoCaudal.i.soltar();
    LetraWidget.i.soltar();
    AlConectarBluetooth.soltar();
  }
  _vigia?.soltar();
  _vigia = null;
  ControlDespertador.i.soltar();
}
