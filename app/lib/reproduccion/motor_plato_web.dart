import '../nucleo/platos_control.dart';

/// En la web no hay libmpv: los Platos no se abren allí.
MotorPlato crearMotorPlato() => throw UnsupportedError('Los Platos son para la app del teléfono.');
