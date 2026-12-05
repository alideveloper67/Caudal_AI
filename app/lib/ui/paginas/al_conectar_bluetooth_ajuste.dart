import 'package:flutter/material.dart';

import '../../coche/coche_bluetooth.dart';
import '../../coche/modo_coche_ajustes_pagina.dart';
import '../../nucleo/plataforma.dart';
import '../../reproduccion/al_conectar_bluetooth.dart';
import '../tema.dart';

/// Ajustes › Sonido › «Al conectar el Bluetooth»: no hacer nada (lo de siempre), seguir con lo
/// último o abrir el modo coche. Solo Android. La lógica está en al_conectar_bluetooth.dart.
class AjusteAlConectarBluetooth extends StatefulWidget {
  const AjusteAlConectarBluetooth({super.key, this.fuente});

  /// El Bluetooth (en las pruebas, uno de mentira).
  final FuenteBluetooth? fuente;

  static const textos = {
    AccionBluetooth.nada: ('No hacer nada', 'Caudal no suena ni se abre solo'),
    AccionBluetooth.seguir: ('Seguir con lo último', 'La canción en pausa sigue en tus audífonos o en el coche'),
    AccionBluetooth.coche: ('Abrir el modo coche', 'Con el Bluetooth de tu coche, botones grandes al momento'),
  };

  @override
  State<AjusteAlConectarBluetooth> createState() => _AjusteAlConectarBluetoothState();
}

class _AjusteAlConectarBluetoothState extends State<AjusteAlConectarBluetooth> with WidgetsBindingObserver {
  late final FuenteBluetooth _bt = widget.fuente ?? const BluetoothNativo();
  AccionBluetooth _accion = AccionBluetooth.nada;
  bool _sinPermiso = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AlConectarBluetooth.cambios.addListener(_leer);
    PreferenciasCoche.cambios.addListener(_leer);
    _leer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AlConectarBluetooth.cambios.removeListener(_leer);
    PreferenciasCoche.cambios.removeListener(_leer);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState estado) {
    if (estado == AppLifecycleState.resumed) _leer(); // al volver de dar el permiso en el sistema
  }

  Future<void> _leer() async {
    final a = await AlConectarBluetooth.leer();
    final falta = AlConectarBluetooth.necesitaPermiso(a) && !await _bt.hayPermiso();
    if (!mounted) return;
    setState(() {
      _accion = a;
      _sinPermiso = falta;
    });
  }

  Future<void> _elegir() async {
    final elegida = await showModalBottomSheet<AccionBluetooth>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text('Al conectar el Bluetooth', style: estiloTituloSeccion),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text('Audífonos, parlantes o la radio del coche.', style: estiloSecundario),
          ),
          for (final a in AccionBluetooth.values)
            ListTile(
              title: Text(AjusteAlConectarBluetooth.textos[a]!.$1),
              subtitle: Text(AjusteAlConectarBluetooth.textos[a]!.$2, style: estiloSecundario),
              trailing: a == _accion ? Icon(Icons.check_rounded, color: C.acento) : null,
              onTap: () => Navigator.pop(ctx, a),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (elegida == null || !mounted) return;
    if (AlConectarBluetooth.necesitaPermiso(elegida) && !await _bt.pedirPermiso()) {
      if (!mounted) return;
      // sin el permiso de «Dispositivos cercanos» Caudal no se entera de que se conectó nada
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: const Text('Para esto, Caudal necesita el permiso de dispositivos cercanos.'),
        action: SnackBarAction(label: 'Dar permiso', onPressed: _bt.abrirAjustesDeLaApp),
      ));
      await _leer();
      return;
    }
    await AlConectarBluetooth.guardar(elegida, bt: _bt);
    await _leer();
    if (!mounted || elegida != AccionBluetooth.coche) return;
    // el modo coche se abre solo con los aparatos elegidos: si aún no hay ninguno, a elegirlo
    final prefs = await PreferenciasCoche.cargar();
    if (!mounted || prefs.dispositivos.isNotEmpty) return;
    await ModoCocheAjustesPagina.abrir(context);
  }

  @override
  Widget build(BuildContext context) {
    if (!Plataforma.esAndroid) return const SizedBox.shrink();
    final (titulo, detalle) = AjusteAlConectarBluetooth.textos[_accion]!;
    return ListTile(
      leading: Icon(
        _accion == AccionBluetooth.nada ? Icons.bluetooth_rounded : Icons.bluetooth_connected_rounded,
        color: _accion == AccionBluetooth.nada ? C.texto2 : C.acento,
      ),
      title: const Text('Al conectar el Bluetooth'),
      subtitle: Text(
        _sinPermiso ? '$titulo · falta el permiso de dispositivos cercanos: toca para darlo' : '$titulo · $detalle',
        style: estiloSecundario,
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: C.texto3),
      onTap: _elegir,
    );
  }
}

