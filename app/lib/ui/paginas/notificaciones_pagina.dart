// Ajustes › Notificaciones: qué avisa Caudal y «Avisos al instante» (Android).

import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/notificaciones.dart';
import '../guia_avisos_instante.dart';
import '../tema.dart';

class NotificacionesPagina extends StatefulWidget {
  const NotificacionesPagina({super.key, this.acciones});

  /// Para las pruebas: de dónde sale el estado del teléfono y qué hace «Activar».
  final AccionesGuia? acciones;

  @override
  State<NotificacionesPagina> createState() => _NotificacionesPaginaState();
}

class _NotificacionesPaginaState extends State<NotificacionesPagina> with WidgetsBindingObserver {
  Map<String, bool>? _valores;
  EstadoAvisos? _estado;

  AccionesGuia get _acciones => widget.acciones ?? AccionesGuia.reales();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_leer());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_leer());
  }

  Future<void> _leer() async {
    final v = await AjustesNotificaciones.todos();
    final e = await _acciones.leerEstado();
    if (!mounted) return;
    setState(() {
      _valores = v;
      _estado = e;
    });
  }

  Future<void> _cambiar(String tipo, bool valor) async {
    setState(() => _valores?[tipo] = valor);
    await AjustesNotificaciones.guardar(tipo, valor);
  }

  Future<void> _instante(bool si) async {
    final e = _estado;
    if (!si) {
      setState(() => _valores?[AjustesNotificaciones.instante.clave] = false);
      await Novedades.instante(false);
    } else if (e != null && GuiaInstante.listo(e)) {
      setState(() => _valores?[AjustesNotificaciones.instante.clave] = true);
      await _acciones.activar();
    } else {
      // faltan permisos: la guía explica cada paso y enciende al final
      await mostrarGuiaInstante(context, acciones: _acciones);
    }
    await _leer();
  }

  @override
  Widget build(BuildContext context) {
    final v = _valores;
    final e = _estado;
    final instante = v?[AjustesNotificaciones.instante.clave] ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Notificaciones')),
      body: v == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 30), children: [
              if (e != null && e.disponible) ...[
                SwitchListTile.adaptive(
                  key: const ValueKey('interruptor_instante'),
                  secondary: Icon(Icons.bolt_rounded, color: instante ? C.acento : C.texto2),
                  title: const Text('Avisos al instante'),
                  subtitle: Text(_textoInstante(instante, e), style: estiloSecundario),
                  value: instante,
                  onChanged: _instante,
                ),
                if (instante && !GuiaInstante.listo(e))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(70, 0, 16, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonal(
                        onPressed: () async {
                          await mostrarGuiaInstante(context, soloFaltantes: true, acciones: _acciones);
                          await _leer();
                        },
                        child: const Text('Arreglar'),
                      ),
                    ),
                  ),
              ],
              _titulo('Qué quieres que te avise'),
              for (final t in AjustesNotificaciones.tipos)
                SwitchListTile.adaptive(
                  key: ValueKey('notif_${t.clave}'),
                  title: Text(t.titulo),
                  subtitle: Text(t.detalle, style: estiloSecundario),
                  value: v[t.clave] ?? t.defecto,
                  onChanged: t.clave == 'grupos_solo_menciones' && !(v['grupos'] ?? true)
                      ? null
                      : (x) => _cambiar(t.clave, x),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text(
                  'Con Caudal abierta o con música sonando, los avisos llegan al momento. '
                  '${instante ? 'Con Caudal cerrada, también al momento.' : 'Con Caudal cerrada, en unos 15 minutos.'}',
                  style: estiloSecundario,
                ),
              ),
              if (e != null)
                ListTile(
                  leading: const Icon(Icons.tune_rounded, color: C.texto2),
                  title: const Text('Sonido y estilo de cada aviso'),
                  subtitle: Text(
                      e.notificaciones
                          ? 'En los ajustes del teléfono: Mensajes, Amigos, Tu perfil y Grupos'
                          : 'Las notificaciones de Caudal están apagadas en el teléfono. Toca para encenderlas.',
                      style: estiloSecundario),
                  onTap: () => unawaited(_acciones.pedirNotificaciones()),
                ),
            ]),
    );
  }

  String _textoInstante(bool instante, EstadoAvisos e) {
    if (!instante) return 'Te avisa al momento, aunque Caudal esté cerrada';
    if (!GuiaInstante.listo(e)) return 'Pausado: al teléfono le falta un permiso';
    return e.conectada ? 'Encendido: Caudal está atento' : 'Encendido';
  }

  Widget _titulo(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
        child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: C.acento)),
      );
}
