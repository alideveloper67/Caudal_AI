// Saber si la app se esta viendo, y sondeos que se paran cuando no.
//
// Los sondeos (mensajes, listas compartidas, la sincronizacion...) gastaban
// bateria y datos aunque la app estuviera en segundo plano o la pantalla que
// los pedia estuviera tapada por otra. Aqui se juntan las dos cosas: la app
// en primer plano ([VidaApp.primerPlano]) y la pantalla a la vista
// ([Sondeo.visible], normalmente con el TickerMode de la ruta o la pestana).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// ¿Se esta viendo la app? Con la ventanita flotante o la cortina de
/// notificaciones bajada la app queda «inactive» y cuenta como vista; con la
/// pantalla apagada o en otra app pasa a «hidden»/«paused» y deja de contar.
class VidaApp {
  VidaApp._();

  /// true mientras la app se ve. Arranca en true (las pruebas no lo tocan).
  static final ValueNotifier<bool> primerPlano = ValueNotifier<bool>(true);

  static _Vigia? _vigia;

  /// Empieza a seguir el ciclo de vida de la app (una sola vez).
  static void iniciar() {
    if (_vigia != null) return;
    final b = WidgetsBinding.instance;
    b.addObserver(_vigia = _Vigia());
    final s = b.lifecycleState;
    if (s != null) primerPlano.value = seVe(s);
    if (!esperaVentana) {
      _marcarVentana();
    } else if (s != null && hayVentanaPorEstado(s)) {
      _marcarVentana();
    }
    // Android avisa cuando la pantalla de Caudal vuelve (también si la música seguía sonando sin ella)
    if (defaultTargetPlatform == TargetPlatform.android) {
      const MethodChannel('caudal/vida').setMethodCallHandler((llamada) async {
        switch (llamada.method) {
          case 'repintar':
            // solo lo manda la pantalla de Caudal (MainActivity.onPostResume): ya hay ventana
            _marcarVentana();
            repintar();
            return null;
          case 'estado':
            // la red de seguridad de MainActivity: si el motor nunca llegó a montar la app, no pintará
            return {'montada': appMontada};
        }
        return null;
      });
    }
  }

  // ------------------------------------------------------------ ventana (Android)
  //
  // En Android el motor de Flutter a veces arranca SIN pantalla: lo crea el servicio de música
  // (audio_service) cuando el sistema lo despierta (controles de música de la cortina, el botón del
  // audífono Bluetooth, Android Auto...). Sin pantalla, los mensajes al canal del sistema
  // ('flutter/platform': orientación, barras) no se contestan NUNCA: Flutter los descarta si no hay
  // actividad. Un `await` de esos antes de runApp dejaba el motor colgado para siempre y, al abrir
  // Caudal, la pantalla se enganchaba a ese motor: negra hasta que Android mataba el proceso.

  /// true cuando la app ya está montada (runApp hecho). Lo pregunta MainActivity.
  static bool appMontada = false;

  /// Monta la app (runApp). Lo pone main(): si algo impidió llegar a runApp, al aparecer la pantalla
  /// se monta igual en vez de dejarla negra (red de seguridad, [_revisarMontada]).
  static VoidCallback? montar;

  static void _revisarMontada() {
    if (appMontada) return;
    final f = montar;
    if (f == null) return;
    try {
      f();
      appMontada = true;
    } catch (_) {}
  }

  /// ¿Hay que esperar a la pantalla antes de cargar la cuenta? Solo en Android.
  static bool get esperaVentana => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool _hayVentana = false;
  static Completer<void> _ventana = Completer<void>();
  static final List<VoidCallback> _alHaberVentana = [];

  /// ¿Ya se engancho una pantalla al motor?
  static bool get hayVentana => _hayVentana;

  /// Un estado del ciclo de vida que solo llega con la actividad de Caudal delante.
  @visibleForTesting
  static bool hayVentanaPorEstado(AppLifecycleState s) =>
      s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  /// Se completa cuando hay pantalla (al instante fuera de Android). Sin pantalla no termina nunca:
  /// es lo correcto, porque sin ella no hay nada que mostrar y la cuenta no se debe tocar.
  /// Si [iniciar] no llegó a correr (falló), no se espera: nadie avisaría y se quedaría en el logo.
  static Future<void> ventanaLista() =>
      _hayVentana || _vigia == null ? Future<void>.value() : _ventana.future;

  /// [f] corre cuando hay pantalla y otra vez cada vez que la app vuelve a primer plano (p. ej. la
  /// orientación vertical y el color de las barras: son de la actividad y se pierden si se rehace).
  static void alHaberVentana(VoidCallback f) {
    _alHaberVentana.add(f);
    if (_hayVentana) _llamar(f);
  }

  static void _llamar(VoidCallback f) {
    try {
      f();
    } catch (_) {}
  }

  static void _marcarVentana() {
    final primera = !_hayVentana;
    _hayVentana = true;
    if (!_ventana.isCompleted) _ventana.complete();
    if (primera) {
      for (final f in List.of(_alHaberVentana)) {
        _llamar(f);
      }
      // main() pone appMontada justo tras runApp, sin esperas: si a los 2 s sigue en false, main se
      // cayó antes de llegar y se monta ahora
      Timer(const Duration(seconds: 2), _revisarMontada);
    }
  }

  static void _alVolver() {
    if (!_hayVentana) return _marcarVentana();
    for (final f in List.of(_alHaberVentana)) {
      _llamar(f);
    }
  }

  @visibleForTesting
  static void reiniciarVentanaParaPruebas() {
    _hayVentana = false;
    _ventana = Completer<void>();
    _alHaberVentana.clear();
    appMontada = false;
    montar = null;
  }

  /// Simula lo que llega de Android en las pruebas.
  @visibleForTesting
  static void senalParaPruebas({AppLifecycleState? estado, Size? tamano}) {
    if (estado != null) _vigia?.didChangeAppLifecycleState(estado);
    if (tamano != null && !tamano.isEmpty) _marcarVentana();
  }

  /// Pide cuadros nuevos aunque Flutter crea que no ha cambiado nada. Al abrir Caudal desde el ícono con la
  /// música sonando en segundo plano, la pantalla nueva se engancha al motor que ya estaba en marcha; si el
  /// primer cuadro llega antes que su superficie, se quedaba toda negra hasta tocar algo (o para siempre).
  static void repintar() {
    void ya() {
      try {
        SchedulerBinding.instance.scheduleForcedFrame();
        for (final v in WidgetsBinding.instance.renderViews) {
          v.markNeedsPaint();
        }
      } catch (_) {}
    }
    ya();
    for (final ms in const [120, 400, 1200]) {
      Timer(Duration(milliseconds: ms), ya);
    }
  }

  /// Si con ese estado la app cuenta como vista.
  static bool seVe(AppLifecycleState s) =>
      s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
}

class _Vigia with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    VidaApp.primerPlano.value = VidaApp.seVe(state);
    if (state == AppLifecycleState.resumed) {
      VidaApp._alVolver();
      VidaApp.repintar();
    } else if (VidaApp.hayVentanaPorEstado(state)) {
      VidaApp._marcarVentana();
    }
  }

  // la superficie nueva llega con su tamaño: también se repinta (y un tamaño real = hay pantalla)
  @override
  void didChangeMetrics() {
    try {
      final vistas = WidgetsBinding.instance.platformDispatcher.views;
      if (vistas.any((v) => !v.physicalSize.isEmpty)) VidaApp._marcarVentana();
    } catch (_) {}
    VidaApp.repintar();
  }
}

/// Un sondeo cada [cada] que solo corre con la app en primer plano y la
/// pantalla que lo pidio a la vista. Al volver a verse consulta en el acto
/// (si se paro alguna vez) y sigue con su ritmo.
class Sondeo {
  Sondeo(this.cada, this.accion);

  final Duration cada;
  final FutureOr<void> Function() accion;

  Timer? _reloj;
  bool _encendido = false;
  bool _visible = true;
  bool _seParo = false;
  bool _enMarcha = false;
  ValueListenable<TickerModeData>? _tickers;

  /// ¿Esta corriendo ahora el reloj del sondeo?
  bool get corriendo => _reloj != null;

  /// Empieza a sondear (sin consultar en el acto: eso lo hace quien lo crea).
  void iniciar() {
    if (_encendido) return;
    _encendido = true;
    VidaApp.primerPlano.addListener(_revisar);
    _revisar();
  }

  /// Si la pantalla que lo usa esta a la vista.
  bool get visible => _visible;
  set visible(bool v) {
    if (v == _visible) return;
    _visible = v;
    _revisar();
  }

  /// Sigue la visibilidad del [TickerMode] de [context] (la ruta tapada por
  /// otra o la pestana oculta lo apagan). Se llama en didChangeDependencies.
  void seguirPantalla(BuildContext context) {
    final n = TickerMode.getValuesNotifier(context);
    if (identical(n, _tickers)) return;
    _tickers?.removeListener(_alCambiarTickers);
    _tickers = n..addListener(_alCambiarTickers);
    _alCambiarTickers();
  }

  void _alCambiarTickers() => visible = _tickers?.value.enabled ?? true;

  void _revisar() {
    final debe = _encendido && _visible && VidaApp.primerPlano.value;
    if (debe && _reloj == null) {
      _reloj = Timer.periodic(cada, (_) => _disparar());
      if (_seParo) {
        _seParo = false;
        _disparar();
      }
    } else if (!debe) {
      _reloj?.cancel();
      _reloj = null;
      if (_encendido) _seParo = true;
    }
  }

  Future<void> _disparar() async {
    if (_enMarcha) return; // una consulta lenta no se apila con la siguiente
    _enMarcha = true;
    try {
      await accion();
    } catch (_) {
      // un fallo de red no para el sondeo
    } finally {
      _enMarcha = false;
    }
  }

  /// Lo para del todo (al cerrar la pantalla).
  void detener() {
    _encendido = false;
    VidaApp.primerPlano.removeListener(_revisar);
    _tickers?.removeListener(_alCambiarTickers);
    _tickers = null;
    _reloj?.cancel();
    _reloj = null;
  }
}
