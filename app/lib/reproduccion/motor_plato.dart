// El motor de un plato de los Platos: un libmpv propio (media_kit) por plato, aparte de los dos del
// reproductor. En la web no hay (allí los Platos explican que son para la app).

import '../nucleo/platos_control.dart';
import 'motor_plato_io.dart' if (dart.library.js_interop) 'motor_plato_web.dart' as plataforma;

/// Un motor mpv nuevo para un plato.
MotorPlato crearMotorPlatoMpv() => plataforma.crearMotorPlato();
